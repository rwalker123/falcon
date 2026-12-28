use serde::{Deserialize, Serialize};
use std::cmp::min;
use std::collections::{BTreeMap, BTreeSet};

use bevy::{math::UVec2, prelude::*};
use sim_runtime::{
    KnownTechFragment as ContractKnowledgeFragment, RiverChannel, RiverClass, TerrainTags,
    TerrainType,
};

use crate::ladder_ids::BranchId;
pub use crate::ladder_ids::VerbId;
use crate::{
    generations::GenerationId,
    grid_utils::{HEX_CORNER_COUNT, HEX_DIRECTION_COUNT},
    intensification::NO_CREW_ON_THIS_ACTIVITY,
    ladder_ids::RungId,
    mapgen::MountainType,
    orders::FactionId,
    power::PowerNodeId,
    scalar::{scalar_from_f32, scalar_zero, Scalar},
};

/// Represents a discrete tile in the simulation grid.
#[derive(Component, Debug, Clone, Serialize, Deserialize)]
pub struct Tile {
    pub position: UVec2,
    pub element: ElementKind,
    pub temperature: Scalar,
    pub terrain: TerrainType,
    pub terrain_tags: TerrainTags,
    /// The biome this tile's RESOURCE yields are read from when it is not `terrain` itself.
    ///
    /// Set **only** on a `NavigableRiver` hex, at the hydrology stamp, to the biome the channel was
    /// cut through (`hydrology.rs`). A navigable river stays *mechanically* water — impassable to
    /// land, sailable, bisecting — but a giant river running through a valley still yields the
    /// valley's forage/graze, not open water. `None` everywhere else (the tile just is its
    /// `terrain`). Read through [`Tile::resource_terrain`]; movement/logistics/attrition keep
    /// keying on `terrain`.
    pub underlying_terrain: Option<TerrainType>,
    pub mountain: Option<MountainMetadata>,
    /// Packed per-side river classes — 2 bits per odd-r direction (see `RiverClass`). Populated
    /// by `generate_hydrology` for **both** hexes flanking every traced river edge, so a hex
    /// always agrees with its neighbour about the river between them.
    ///
    /// This is the gameplay primitive a future movement system reads: entering this hex across
    /// direction `d` crosses `river_class_on_side(d)`. Nothing consumes it yet — by design.
    pub river_edges: u16,
    /// Packed per-**corner** river inflow — the same 2-bits-per-slot layout as `river_edges`, but
    /// keyed by hex *corner* (`grid_utils::HEX_CORNER_COUNT`, the client's screen-space vertex
    /// order) instead of by side.
    ///
    /// `generate_hydrology` sets it on the **first hex of a `NavigableRiver` chain** only, at the
    /// corner where the edge-river chain terminated, with the class of the last edge that chain
    /// emitted. An edge river runs corner-to-corner *along* a side, so it ends at a **vertex** —
    /// this field is that vertex. `river_edges` records which sides carry a river and cannot say
    /// this: a trunk hex can flank three river edges, which have two candidate chain-ends between
    /// them, so the renderer would be guessing where the tributary actually arrives.
    ///
    /// Zero on every other tile, and zero for a river that was navigable from its first step (no
    /// edge chain, so no inflow to name).
    pub river_inflow: u16,
    /// Packed per-side **channel exits** — 1 bit per odd-r direction (see `RiverChannel`): does
    /// this hex's navigable channel flow out through side `dir`?
    ///
    /// A navigable river is a chain of water hexes, and a chain is a **path**: a hex connects to its
    /// upstream and downstream neighbours and to nothing else. Terrain alone cannot say which those
    /// are — a renderer that arms every navigable/water neighbour cross-links adjacent chains into a
    /// **web**. Only the tracer knows the chain, so `generate_hydrology` writes it here, symmetric
    /// across each shared side (both hexes of a consecutive pair agree), plus one exit on the final
    /// hex pointing at the water body/delta the river drains into — otherwise the drawn river stops
    /// one hex short of the sea. A confluence hex carries the **union** of the chains through it.
    pub river_channel: u8,
    /// **The plants a scenario's `tiles` section says grow here** (`docs/plan_scenarios.md` section
    /// 2.6): sorted, deduplicated species keys, `None` everywhere worldgen does not set it. When set,
    /// [`crate::forage::tile_flora_composition`] realizes the biome's affinity rows restricted to
    /// these keys instead of the seeded subset, so the override is read through the one seam every
    /// flora caller already uses. It never changes the tile's capacity: the land owns `K`.
    pub flora_override: Option<Vec<String>>,
}

impl Tile {
    /// Terrain that drives this tile's RESOURCE yields. A navigable river yields the
    /// valley it cut, not open water; everywhere else it is just `terrain`.
    pub fn resource_terrain(&self) -> TerrainType {
        self.underlying_terrain.unwrap_or(self.terrain)
    }

    /// The class of river running along side `dir` (odd-r direction, `0..6`). An out-of-range
    /// direction reads `None` — this is a lookup, not an assertion site.
    pub fn river_class_on_side(&self, dir: u8) -> RiverClass {
        if usize::from(dir) >= HEX_DIRECTION_COUNT {
            return RiverClass::None;
        }
        RiverClass::from_bits(self.river_edges >> (u32::from(dir) * RiverClass::BITS_PER_DIR))
    }

    /// Set the class of river running along side `dir`. Out-of-range directions are ignored.
    pub fn set_river_class_on_side(&mut self, dir: u8, class: RiverClass) {
        if usize::from(dir) >= HEX_DIRECTION_COUNT {
            return;
        }
        let shift = u32::from(dir) * RiverClass::BITS_PER_DIR;
        self.river_edges &= !(RiverClass::SLOT_MASK << shift);
        self.river_edges |= class.bits() << shift;
    }

    /// Whether any of the six sides carries a river.
    pub fn has_any_river_edge(&self) -> bool {
        self.river_edges != 0
    }

    /// The class of the edge river arriving at hex corner `corner` (`0..6`, see
    /// `grid_utils::HEX_CORNER_COUNT`). An out-of-range corner reads `None` — this is a lookup,
    /// not an assertion site.
    pub fn river_class_at_corner(&self, corner: u8) -> RiverClass {
        if usize::from(corner) >= HEX_CORNER_COUNT {
            return RiverClass::None;
        }
        RiverClass::from_bits(
            self.river_inflow >> (u32::from(corner) * RiverClass::BITS_PER_CORNER),
        )
    }

    /// Set the class of the edge river arriving at hex corner `corner`. Out-of-range corners are
    /// ignored.
    pub fn set_river_class_at_corner(&mut self, corner: u8, class: RiverClass) {
        if usize::from(corner) >= HEX_CORNER_COUNT {
            return;
        }
        let shift = u32::from(corner) * RiverClass::BITS_PER_CORNER;
        self.river_inflow &= !(RiverClass::SLOT_MASK << shift);
        self.river_inflow |= class.bits() << shift;
    }

    /// Whether any of the six corners takes an edge river's inflow.
    pub fn has_any_river_inflow(&self) -> bool {
        self.river_inflow != 0
    }

    /// Whether this hex's navigable channel flows out through side `dir` (odd-r direction, `0..6`).
    /// An out-of-range direction reads `false` — this is a lookup, not an assertion site.
    pub fn channel_exits(&self, dir: u8) -> bool {
        if usize::from(dir) >= HEX_DIRECTION_COUNT {
            return false;
        }
        (self.river_channel >> (u32::from(dir) * RiverChannel::BITS_PER_DIR))
            & RiverChannel::SLOT_MASK
            != 0
    }

    /// Record a channel exit through side `dir`. Out-of-range directions are ignored. Bits are
    /// **OR-ed**: a hex where two chains meet carries the union of their exits, never the last one
    /// written.
    pub fn set_channel_exit(&mut self, dir: u8) {
        if usize::from(dir) >= HEX_DIRECTION_COUNT {
            return;
        }
        self.river_channel |=
            RiverChannel::SLOT_MASK << (u32::from(dir) * RiverChannel::BITS_PER_DIR);
    }

    /// Whether this hex carries a navigable channel at all.
    pub fn has_any_channel_exit(&self) -> bool {
        self.river_channel != 0
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct MountainMetadata {
    pub kind: MountainType,
    pub relief: f32,
}

/// Procedural element categories used to vary material behavior.
#[repr(u8)]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum ElementKind {
    Ferrite,
    Arborite,
    Zephyrite,
    Lumina,
}

impl ElementKind {
    pub fn thermal_bias(self) -> Scalar {
        match self {
            ElementKind::Ferrite => scalar_from_f32(-6.0),
            ElementKind::Arborite => scalar_from_f32(-2.5),
            ElementKind::Zephyrite => scalar_from_f32(1.5),
            ElementKind::Lumina => scalar_from_f32(4.0),
        }
    }

    pub fn conductivity(self) -> Scalar {
        match self {
            ElementKind::Ferrite => scalar_from_f32(0.35),
            ElementKind::Arborite => scalar_from_f32(0.2),
            ElementKind::Zephyrite => scalar_from_f32(0.65),
            ElementKind::Lumina => scalar_from_f32(0.5),
        }
    }

    pub fn power_profile(self) -> (Scalar, Scalar, Scalar) {
        match self {
            ElementKind::Ferrite => (
                scalar_from_f32(8.0),
                scalar_from_f32(6.0),
                scalar_from_f32(0.95),
            ),
            ElementKind::Arborite => (
                scalar_from_f32(4.0),
                scalar_from_f32(3.5),
                scalar_from_f32(1.05),
            ),
            ElementKind::Zephyrite => (
                scalar_from_f32(6.5),
                scalar_from_f32(4.0),
                scalar_from_f32(1.1),
            ),
            ElementKind::Lumina => (
                scalar_from_f32(10.0),
                scalar_from_f32(7.0),
                scalar_from_f32(0.9),
            ),
        }
    }

    pub fn from_grid(position: UVec2) -> Self {
        match (position.x + position.y) % 4 {
            0 => ElementKind::Ferrite,
            1 => ElementKind::Arborite,
            2 => ElementKind::Zephyrite,
            _ => ElementKind::Lumina,
        }
    }

    pub fn from_u8(value: u8) -> Option<Self> {
        match value {
            0 => Some(ElementKind::Ferrite),
            1 => Some(ElementKind::Arborite),
            2 => Some(ElementKind::Zephyrite),
            3 => Some(ElementKind::Lumina),
            _ => None,
        }
    }
}

impl From<ElementKind> for u8 {
    fn from(value: ElementKind) -> Self {
        value as u8
    }
}

/// Commodity key for a band's food larder. `"provisions"` is the reward name foraging, hunt, and
/// husbandry income deposit into the band's local `stores` — provisions left `FactionInventory`
/// entirely; kept as a stable constant.
pub const FOOD: &str = "provisions";

/// Commodity key for a band's **fodder** larder — the storable hay a fodder crop grows (Flora Roster
/// F3, `docs/plan_flora_roster.md` §5). A second key on the *same* [`LocalStore`] as [`FOOD`], so it
/// round-trips through the snapshot for free and the supply network can already balance it. Hay is
/// animal feed, not human food: a fodder Field credits this key, every pen and tamed herd the band keeps draws it,
/// and the two stores **never convert** — feeding a pen bread ([`FOOD`]) stays as lossy as ever.
pub const FODDER: &str = "fodder";

// **`TRADE_GOODS` is RETIRED** (arc #527). It was a third commodity key on this store — pelts, hides,
// ivory, "the tradeable half of every yield vector" — and every producer wrote it while **no consumer
// ever read it**: there was no `take(TRADE_GOODS)` anywhere in the workspace. Beside every one of
// those credits sat a `credit_material_yield` banking the *same* take's concrete hide, bone and fibre
// as [`MaterialBatch`]es, which is the real resource model. A flat scalar collapses exactly the
// distinction the crafting arc exists to preserve — a mammoth hide and a hare pelt are both `hide`
// and are not the same thing — so the duplicate went and the vector-valued account stayed.
//
// The three luxury crops that paid the scalar and nothing else (tobacco, tea, grapevine) carry
// materials of their own now; see `materials.json`'s `_comment_roster`.

/// **One pile of a material at one rating** — a quantity plus the exact reading it stands for.
///
/// The reading is the batch's **amount-weighted average** per axis, in the material's declared axis
/// order, and it is what crafting reads. **Never the band alone**: the band is what decides whether
/// two arrivals merge, and it is derived for display; storing only the band would make two `good`
/// hides interchangeable, which is the whole thing the characteristic vector exists to prevent.
///
/// See `docs/plan_crafting_and_materials.md` §1 → "Bands: categories on screen, exact numbers
/// underneath".
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct MaterialBatch {
    /// How much of the material this batch holds. Fixed-point, so a fractional per-turn arrival
    /// accumulates toward a whole unit instead of rounding away.
    pub amount: Scalar,
    /// The batch's **exact** amount-weighted-average reading per axis. See the type doc.
    pub characteristics: BTreeMap<String, f32>,
}

/// One batch's contribution to a withdrawal — what came out, and the reading it came out at.
///
/// A partial take leaves the source batch's readings untouched (an average does not move when a
/// uniform part of it is removed), so this reports the batch's reading verbatim.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct MaterialDraw {
    /// Which batch it came from.
    pub band: crate::materials_config::BandKey,
    /// How much came out of that batch.
    pub amount: Scalar,
    /// That batch's exact reading per axis.
    pub characteristics: BTreeMap<String, f32>,
}

impl MaterialDraw {
    /// **THE STANDARD PANELS THIS DRAW COVERS** on `axis` — `amount x max(reading, floor) / standard`,
    /// the same per-unit cover [`LocalStore::material_cover`] sums, so a draw and the store it came
    /// from always agree on what was bought.
    pub fn cover(&self, axis: &str, standard: f32, floor: f32) -> Scalar {
        let reading = self.characteristics.get(axis).copied().unwrap_or(floor);
        self.amount * (scalar_from_f32(reading.max(floor)) / scalar_from_f32(standard))
    }
}

/// **One lot of one keeping class, and how long it has been keeping** — the unit food rots in.
/// `age` counts the rot passes the lot has survived (plus any walk it was carried on), so it expires
/// the turn its age reaches the class's shelf life; see [`FoodMix`].
///
/// **`age` and `stored` are two clocks.** `age` is the SPOILAGE clock: it starts at the walk a
/// caravan pack was carried on, so meat rots on the way home. `stored` is the LARDER clock: it
/// starts at `0` the turn the lot enters a band's larder (a home harvest and a landing pack alike)
/// and advances one per rot pass while it sits there. Food counts as KEPT (#708) by `stored`, never
/// by `age`, so a far hunt's meat does not arrive already "kept".
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct FoodBatch {
    /// Turns this lot has been keeping (walk included).
    pub age: u32,
    /// Turns this lot has sat in the band's own larder.
    pub stored: u32,
    /// How much of it there is (never zero in a held mix).
    pub amount: Scalar,
}

/// The larder time of a lot that has just entered a band's larder.
pub const JUST_STORED: u32 = 0;

/// `batches` scaled to total exactly `target`, every batch by the same factor (in exact fixed-point:
/// each share floors, and the micro-units the floors drop go one at a time to the oldest batches
/// with room — any batch when `target` exceeds what is held). The lots keep both clocks.
fn scale_batches(batches: &[FoodBatch], target: Scalar) -> Vec<FoodBatch> {
    let held: i128 = batches.iter().map(|b| i128::from(b.amount.raw())).sum();
    if held <= 0 || target <= scalar_zero() {
        return Vec::new();
    }
    if i128::from(target.raw()) == held {
        return batches.to_vec();
    }
    let target_raw = i128::from(target.raw());
    let mut shares: Vec<i64> = batches
        .iter()
        .map(|b| (i128::from(b.amount.raw()) * target_raw / held) as i64)
        .collect();
    let mut short = target.raw() - shares.iter().sum::<i64>();
    let may_exceed = target_raw > held;
    while short > 0 {
        let before = short;
        for (share, batch) in shares.iter_mut().zip(batches) {
            if short > 0 && (may_exceed || *share < batch.amount.raw()) {
                *share += 1;
                short -= 1;
            }
        }
        if short == before {
            break;
        }
    }
    batches
        .iter()
        .zip(shares)
        .filter(|(_, share)| *share > 0)
        .map(|(batch, share)| FoodBatch {
            age: batch.age,
            stored: batch.stored,
            amount: Scalar::from_raw(share),
        })
        .collect()
}

/// **Food, by keeping class AND BY AGE** (#706) — `class id → lots`. The class is how the food keeps
/// (`demographics_config.json` → `keeping.classes`); a larder, a party's pack, a shipment and every
/// move between them carry it, so a band's flesh stays flesh wherever it travels. **Each class is a
/// list of [`FoodBatch`]es, oldest first**, so food rots at the END of its shelf life
/// ([`crate::spoilage`]) rather than being cut down to a line up front:
///
/// - [`Self::add`] lands a lot at age 0; [`Self::add_aged`] lands one that has been travelling.
///   Both land with larder time `0`. Lots of equal age AND equal larder time in a class merge.
/// - **Every take removes the oldest lot first** within a class ([`Self::remove`]).
/// - **A proportional move** ([`Self::proportional`], [`Self::split`]) scales every lot by the same
///   factor, so the share that moves keeps its ages and both halves expire on the same turn.
/// - [`Self::merge`] keeps the incoming lots' ages.
/// - A class the keeping table does not carry is never aged ([`Self::age_and_expire`] skips it), so
///   it stays one ageless lot.
///
/// A `BTreeMap` for the reason [`LocalStore`] uses one (deterministic iteration); a zero class is
/// pruned, so two mixes holding the same food compare equal.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct FoodMix {
    classes: BTreeMap<String, Vec<FoodBatch>>,
}

impl FoodMix {
    /// `amount` of one class.
    pub fn single(class: &str, amount: Scalar) -> Self {
        let mut mix = Self::default();
        mix.add(class, amount);
        mix
    }

    /// **`total` split across classes in proportion to `weights`** — how a scalar take whose
    /// composition is known only as weights (a basket's per-species shares, a pack's carried classes)
    /// becomes food. The parts sum to `total` exactly. Weights that sum to nothing put the whole
    /// total in `fallback`. Every lot lands at age 0.
    pub fn from_weights<'a>(
        total: Scalar,
        weights: impl IntoIterator<Item = (&'a str, f32)>,
        fallback: &str,
    ) -> Self {
        Self::from_aged_weights(
            total,
            weights
                .into_iter()
                .map(|(class, weight)| (class, 0, weight)),
            fallback,
        )
    }

    /// [`Self::from_weights`] with each weight carrying the age its lot has already kept — a
    /// delivery of caravan packs, each walked a different distance.
    pub fn from_aged_weights<'a>(
        total: Scalar,
        weights: impl IntoIterator<Item = (&'a str, u32, f32)>,
        fallback: &str,
    ) -> Self {
        let mut stocks = Self::default();
        for (class, age, weight) in weights {
            if weight.is_finite() && weight > 0.0 {
                stocks.add_aged(class, Scalar::from_f32(weight), age);
            }
        }
        if stocks.total() <= scalar_zero() {
            return Self::single(fallback, total);
        }
        stocks.split(total)
    }

    /// Add `amount` of `class`, fresh (age 0). A non-positive amount is a no-op.
    pub fn add(&mut self, class: &str, amount: Scalar) {
        self.add_aged(class, amount, 0);
    }

    /// Add `amount` of `class` that has already kept `age` turns (a pack that was walked home).
    /// A non-positive amount is a no-op; a lot of the same age merges.
    pub fn add_aged(&mut self, class: &str, amount: Scalar, age: u32) {
        self.add_lot(
            class,
            FoodBatch {
                age,
                stored: JUST_STORED,
                amount,
            },
        );
    }

    /// Add one whole lot, both clocks as given; a lot of the same age and larder time merges. Lots
    /// stay oldest first (by `age`, then by `stored`).
    fn add_lot(&mut self, class: &str, lot: FoodBatch) {
        if lot.amount <= scalar_zero() {
            return;
        }
        let key = (lot.age, lot.stored);
        let batches = self.classes.entry(class.to_string()).or_default();
        match batches.iter().position(|b| (b.age, b.stored) <= key) {
            Some(i) if (batches[i].age, batches[i].stored) == key => {
                batches[i].amount += lot.amount;
            }
            Some(i) => batches.insert(i, lot),
            None => batches.push(lot),
        }
    }

    /// Add every lot of `other`, ages and larder times kept.
    pub fn merge(&mut self, other: &FoodMix) {
        for (class, lots) in &other.classes {
            for lot in lots {
                self.add_lot(class, *lot);
            }
        }
    }

    /// Remove up to `amount` of `class`, **oldest lot first**, returning what was removed; an
    /// emptied class is pruned.
    pub fn remove(&mut self, class: &str, amount: Scalar) -> Scalar {
        let Some(batches) = self.classes.get_mut(class) else {
            return scalar_zero();
        };
        let mut want = amount.max(scalar_zero());
        let mut taken = scalar_zero();
        for batch in batches.iter_mut() {
            if want <= scalar_zero() {
                break;
            }
            let part = min(want, batch.amount);
            batch.amount -= part;
            want -= part;
            taken += part;
        }
        batches.retain(|b| b.amount > scalar_zero());
        if batches.is_empty() {
            self.classes.remove(class);
        }
        taken
    }

    /// Remove up to `amount` from the one just-landed lot of `class` aged `age` (larder time
    /// [`JUST_STORED`]) — the debit for a pack that rotted on its walk. Returns what was removed.
    pub fn remove_batch(&mut self, class: &str, age: u32, amount: Scalar) -> Scalar {
        let Some(batches) = self.classes.get_mut(class) else {
            return scalar_zero();
        };
        let mut taken = scalar_zero();
        if let Some(batch) = batches
            .iter_mut()
            .find(|b| b.age == age && b.stored == JUST_STORED)
        {
            taken = min(amount.max(scalar_zero()), batch.amount);
            batch.amount -= taken;
        }
        batches.retain(|b| b.amount > scalar_zero());
        if batches.is_empty() {
            self.classes.remove(class);
        }
        taken
    }

    /// **The meal** — eat up to `amount`, **fastest-rotting class first** (`order` is the class ids
    /// by ascending shelf life), oldest lot first within a class. A class the order does not name is
    /// eaten last, in id order. Returns what was eaten.
    pub fn eat(&mut self, amount: Scalar, order: &[String]) -> Scalar {
        let mut remaining = amount.max(scalar_zero());
        let mut eaten = scalar_zero();
        let unnamed: Vec<String> = self
            .classes
            .keys()
            .filter(|class| !order.contains(class))
            .cloned()
            .collect();
        for class in order.iter().chain(unnamed.iter()) {
            if remaining <= scalar_zero() {
                break;
            }
            let taken = self.remove(class, remaining);
            remaining -= taken;
            eaten += taken;
        }
        eaten
    }

    /// **The meal, measuring the KEPT share** - [`Self::eat`], also returning how much of what was
    /// eaten came from lots that had sat in the larder at least `kept_from_stored` turns (the lot's
    /// `stored` clock, NOT its spoilage `age`: a pack landed after a long walk is not yet kept).
    /// The clock is read BEFORE the meal's rot pass advances it, so a lot landed on turn `T` has
    /// `stored` `0` at meal `T+1`; callers map "kept N turns" to `kept_from_stored = N - 1`.
    pub fn eat_measuring_kept(
        &mut self,
        amount: Scalar,
        order: &[String],
        kept_from_stored: u32,
    ) -> (Scalar, Scalar) {
        let mut kept = scalar_zero();
        let mut remaining = amount.max(scalar_zero());
        let mut eaten = scalar_zero();
        let unnamed: Vec<String> = self
            .classes
            .keys()
            .filter(|class| !order.contains(class))
            .cloned()
            .collect();
        for class in order.iter().chain(unnamed.iter()) {
            if remaining <= scalar_zero() {
                break;
            }
            // Oldest lot first, as `remove` takes them, so the kept share is read off the same lots.
            if let Some(batches) = self.classes.get(class) {
                let mut want = remaining;
                for batch in batches {
                    if want <= scalar_zero() {
                        break;
                    }
                    let part = min(want, batch.amount);
                    want -= part;
                    if batch.stored >= kept_from_stored {
                        kept += part;
                    }
                }
            }
            let taken = self.remove(class, remaining);
            remaining -= taken;
            eaten += taken;
        }
        (eaten, kept)
    }

    /// **One rot pass** — every lot of a class `shelf_life` knows ages by one turn, and a lot whose
    /// age has reached its class's shelf life rots **whole**. Returns what rotted. A class with no
    /// shelf life never ages or rots.
    pub fn age_and_expire(&mut self, shelf_life: impl Fn(&str) -> Option<f32>) -> Scalar {
        let mut rotted = scalar_zero();
        for (class, batches) in self.classes.iter_mut() {
            let Some(life) = shelf_life(class) else {
                continue;
            };
            for batch in batches.iter_mut() {
                batch.age += 1;
                batch.stored += 1;
            }
            batches.retain(|batch| {
                let expired = batch.age as f32 >= life;
                if expired {
                    rotted += batch.amount;
                }
                !expired
            });
        }
        self.classes.retain(|_, batches| !batches.is_empty());
        rotted
    }

    /// **Every lot, as `(class, lot)`** - both clocks - in class-id order and oldest first within a
    /// class. What a meal plans over (`crate::spoilage::plan_meal`).
    pub fn lots(&self) -> Vec<(String, FoodBatch)> {
        self.classes
            .iter()
            .flat_map(|(class, batches)| batches.iter().map(move |batch| (class.clone(), *batch)))
            .collect()
    }

    /// **Take up to `amount` from ONE named lot** (`class`, spoilage `age`, larder time `stored`),
    /// both clocks kept on what comes out; an absent lot gives nothing.
    pub fn take_exact_lot(
        &mut self,
        class: &str,
        age: u32,
        stored: u32,
        amount: Scalar,
    ) -> FoodMix {
        let lot = FoodBatch {
            age,
            stored,
            amount,
        };
        self.take_from_lots(vec![(class.to_string(), lot)], amount)
    }

    /// **Take up to `limit` from the lots `pick` accepts**, oldest first (#709) - the deposit: the
    /// lots of the larder that entered it this turn and are of a class a store holds. Both clocks
    /// are kept on what comes out.
    pub fn take_lots_where(
        &mut self,
        pick: impl Fn(&str, &FoodBatch) -> bool,
        limit: Scalar,
    ) -> FoodMix {
        let mut lots: Vec<(String, FoodBatch)> = self
            .classes
            .iter()
            .flat_map(|(class, batches)| batches.iter().map(move |batch| (class.clone(), *batch)))
            .filter(|(class, batch)| pick(class, batch))
            .collect();
        lots.sort_by(|a, b| b.1.age.cmp(&a.1.age).then_with(|| a.0.cmp(&b.0)));
        self.take_from_lots(lots, limit)
    }

    /// Remove up to `limit` from the named lots in the order given, returning what came out.
    fn take_from_lots(&mut self, lots: Vec<(String, FoodBatch)>, limit: Scalar) -> FoodMix {
        let mut want = limit.max(scalar_zero());
        let mut taken = FoodMix::default();
        for (class, lot) in lots {
            if want <= scalar_zero() {
                break;
            }
            let Some(batches) = self.classes.get_mut(&class) else {
                continue;
            };
            let Some(batch) = batches
                .iter_mut()
                .find(|b| b.age == lot.age && b.stored == lot.stored)
            else {
                continue;
            };
            let part = min(want, batch.amount);
            batch.amount -= part;
            want -= part;
            taken.add_lot(
                &class,
                FoodBatch {
                    age: lot.age,
                    stored: lot.stored,
                    amount: part,
                },
            );
            batches.retain(|b| b.amount > scalar_zero());
            if batches.is_empty() {
                self.classes.remove(&class);
            }
        }
        taken
    }

    /// The amount of one class, every age (zero if absent).
    pub fn get(&self, class: &str) -> Scalar {
        self.classes.get(class).map_or_else(scalar_zero, |batches| {
            batches.iter().fold(scalar_zero(), |sum, b| sum + b.amount)
        })
    }

    /// Every class's amount summed.
    pub fn total(&self) -> Scalar {
        self.classes
            .values()
            .flatten()
            .fold(scalar_zero(), |total, batch| total + batch.amount)
    }

    pub fn is_empty(&self) -> bool {
        self.classes.is_empty()
    }

    /// **A copy holding only the classes `keep` accepts**, every lot and its age intact — the slice of
    /// a larder one question is about (`snapshot::kill_food_terms`: the food a kill replaces).
    pub fn retaining(&self, keep: impl Fn(&str) -> bool) -> FoodMix {
        FoodMix {
            classes: self
                .classes
                .iter()
                .filter(|(class, _)| keep(class.as_str()))
                .map(|(class, batches)| (class.clone(), batches.clone()))
                .collect(),
        }
    }

    /// `(class, amount)` in class-id order, each class's lots summed.
    pub fn iter(&self) -> impl Iterator<Item = (&str, Scalar)> {
        self.classes.iter().map(|(class, batches)| {
            (
                class.as_str(),
                batches.iter().fold(scalar_zero(), |sum, b| sum + b.amount),
            )
        })
    }

    /// `(class, age, amount)` for every lot, in class-id order and oldest first within a class.
    pub fn batches(&self) -> impl Iterator<Item = (&str, u32, Scalar)> {
        self.classes.iter().flat_map(|(class, batches)| {
            batches
                .iter()
                .map(move |batch| (class.as_str(), batch.age, batch.amount))
        })
    }

    /// **The share of this mix `amount` would be, taken in proportion** — without taking it.
    /// `min(amount, total)` split by each class's share, in exact fixed-point: each part floors, and
    /// the few micro-units the floors drop go one at a time to the classes with room, in id order, so
    /// the parts sum to the requested amount and no class gives more than it holds. **Within a class
    /// every lot is scaled by the same factor**, so the share keeps its ages.
    pub fn proportional(&self, amount: Scalar) -> FoodMix {
        let total = self.total();
        let want = min(amount.max(scalar_zero()), total);
        if want <= scalar_zero() {
            return FoodMix::default();
        }
        if want == total {
            return self.clone();
        }
        let (total_raw, want_raw) = (i128::from(total.raw()), i128::from(want.raw()));
        let mut parts: Vec<(&String, i64, i64)> = self
            .classes
            .keys()
            .map(|class| {
                let held = self.get(class).raw();
                let share = (i128::from(held) * want_raw / total_raw) as i64;
                (class, share, held)
            })
            .collect();
        let mut short = want.raw() - parts.iter().map(|(_, share, _)| share).sum::<i64>();
        while short > 0 {
            let before = short;
            for (_, share, held) in parts.iter_mut() {
                if short > 0 && *share < *held {
                    *share += 1;
                    short -= 1;
                }
            }
            if short == before {
                break;
            }
        }
        self.scaled_to_class_parts(parts.into_iter().map(|(class, share, _)| (class, share)))
    }

    /// **`total` in this mix's proportions** — the same split [`Self::proportional`] makes, scaled
    /// to an arbitrary total (which may exceed what this mix holds): what a delivery's receipt is made of
    /// when its senders shipped this mix. Every lot keeps its age.
    pub fn split(&self, total: Scalar) -> FoodMix {
        let held = self.total();
        if total <= scalar_zero() || held <= scalar_zero() {
            return FoodMix::default();
        }
        let (held_raw, total_raw) = (i128::from(held.raw()), i128::from(total.raw()));
        let mut parts: Vec<(&String, i64)> = self
            .classes
            .keys()
            .map(|class| {
                let share = (i128::from(self.get(class).raw()) * total_raw / held_raw) as i64;
                (class, share)
            })
            .collect();
        let short = total.raw() - parts.iter().map(|(_, share)| share).sum::<i64>();
        // The floors drop at most one micro-unit per class; they land on the largest part, which
        // can always carry them.
        if let Some(largest) = parts.iter_mut().max_by_key(|(_, share)| *share) {
            largest.1 += short;
        }
        self.scaled_to_class_parts(parts.into_iter())
    }

    /// This mix's classes, each scaled (lot by lot) to the raw total named for it.
    fn scaled_to_class_parts<'a>(&self, parts: impl Iterator<Item = (&'a String, i64)>) -> FoodMix {
        let mut mix = FoodMix::default();
        for (class, share) in parts {
            let scaled = scale_batches(&self.classes[class], Scalar::from_raw(share));
            if !scaled.is_empty() {
                mix.classes.insert(class.clone(), scaled);
            }
        }
        mix
    }
}

/// **THE LEAST A MATERIAL BATCH MAY BE LEFT HOLDING AFTER A DEBIT** (units). A store is fixed-point
/// micro-units, so a debit rounded through `f32` can leave one micro-unit (`0.000001`) behind, and the
/// supply network's delivery then parks that residue on a band; the build settlement read it as
/// "the store can pay a sliver", coverage became `1e-6 / wanted` and a head build published a date
/// millions of turns out instead of "no hurdles". A debit that leaves a batch under this is taken
/// whole, and `systems::labor::settle_scarce_material_store` treats a holding or a payment under it
/// as nothing. Ten micro-units: above the rounding residue, far below any real yield (the smallest
/// authored per-turn material rate is `0.0000455`, and a deposit is never swept).
pub const MATERIAL_DUST_UNITS: f32 = 0.00001;

/// A location-local store of goods held by a band (and, later, a populated tile or storage pit).
/// Keyed by commodity so the supply network can balance *any* good; a `BTreeMap` keeps iteration
/// deterministic for balancing and snapshotting. Quantities are fixed-point (`Scalar`) so small
/// per-turn flows accumulate without rounding to zero. An absent key reads as zero, and setting a
/// key to zero prunes it, so two stores with the same goods always compare equal.
///
/// # Materials are a SECOND map, and `goods` is untouched
///
/// Provisions, fodder and trade goods are interchangeable scalars: two units of grain are two units
/// of grain. **A material is not** — a mammoth hide and a hare pelt are both `hide` and are not the
/// same thing — so materials are held as [`MaterialBatch`]es keyed by their per-axis
/// [`crate::materials_config::BandKey`], and a single pooled average would silently drag the one
/// down to the other the moment they met.
///
/// **This store stores; it does not interpret.** Deriving a band from a reading needs the material's
/// axis list, so that lives on [`crate::materials_config::MaterialsConfig`] and the key arrives here
/// already resolved.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct LocalStore {
    /// Every commodity **except food** — fodder and any future scalar good. Food is held by keeping
    /// class in [`Self::food`], and the generic [`Self::add`] / [`Self::set`] / [`Self::take`] refuse
    /// the [`FOOD`] key so no site can put food back in here.
    goods: BTreeMap<String, Scalar>,
    /// **The larder, by keeping class** (#706). [`Self::get`]`(FOOD)` reads its total, so every
    /// read-only site is unchanged; every write goes through the class API.
    food: FoodMix,
    /// `material id → band key → batch`. `BTreeMap` on both levels so the checkpoint and any
    /// published readout iterate in a stable order — the same reason `BandEquipment` is one.
    materials: BTreeMap<String, BTreeMap<crate::materials_config::BandKey, MaterialBatch>>,
}

impl LocalStore {
    pub fn new() -> Self {
        Self::default()
    }

    /// Current quantity of `item` (zero if absent). **[`FOOD`] reads the larder's total** across
    /// every keeping class.
    pub fn get(&self, item: &str) -> Scalar {
        if item == FOOD {
            return self.food.total();
        }
        self.goods.get(item).copied().unwrap_or_else(scalar_zero)
    }

    /// ⛔ **Food is not a scalar good.** It moves by keeping class, so a generic write naming
    /// [`FOOD`] is a site that forgot what kind of food it is moving — and that is a panic, never a
    /// silent pile of classless food. Use [`Self::add_food`], [`Self::add_food_mix`],
    /// [`Self::eat_food`] or [`Self::take_food_mix`].
    fn refuse_food(item: &str) {
        assert!(
            item != FOOD,
            "LocalStore: '{FOOD}' moves by keeping class — use add_food / add_food_mix / \
             eat_food / take_food_mix, never the generic add/set/take"
        );
    }

    /// Add `amount` (may be negative) to `item`, flooring the result at zero. Panics on [`FOOD`].
    pub fn add(&mut self, item: &str, amount: Scalar) {
        Self::refuse_food(item);
        let updated = self.get(item) + amount;
        self.set(item, updated);
    }

    /// Set `item` to `amount` (floored at zero; a zero value prunes the key). Panics on [`FOOD`].
    pub fn set(&mut self, item: &str, amount: Scalar) {
        Self::refuse_food(item);
        if amount > scalar_zero() {
            self.goods.insert(item.to_string(), amount);
        } else {
            self.goods.remove(item);
        }
    }

    /// Remove up to `amount` of `item`, returning how much was actually taken. Panics on [`FOOD`].
    pub fn take(&mut self, item: &str, amount: Scalar) -> Scalar {
        Self::refuse_food(item);
        let taken = min(amount.max(scalar_zero()), self.get(item));
        self.add(item, -taken);
        taken
    }

    /// `(item, quantity)` pairs in deterministic (sorted-key) order — **food included, as one
    /// [`FOOD`] row carrying the larder's total**, so a read-only walk (the snapshot's `stores`
    /// list) sees provisions as it always did. A site that MOVES what it walks must not feed a food
    /// row back through [`Self::add`] (it panics): food moves through [`Self::take_food_mix`].
    pub fn iter(&self) -> impl Iterator<Item = (&str, Scalar)> {
        let food = self.food.total();
        let mut rows: Vec<(&str, Scalar)> = self
            .goods
            .iter()
            .map(|(k, v)| (k.as_str(), *v))
            .chain((food > scalar_zero()).then_some((FOOD, food)))
            .collect();
        rows.sort_by(|a, b| a.0.cmp(b.0));
        rows.into_iter()
    }

    /// **The larder, by keeping class** — read-only.
    pub fn food(&self) -> &FoodMix {
        &self.food
    }

    /// Put `amount` of food of keeping class `class` in the larder. A non-positive amount is a no-op.
    pub fn add_food(&mut self, class: &str, amount: Scalar) {
        self.food.add(class, amount);
    }

    /// Put every class of `mix` in the larder.
    pub fn add_food_mix(&mut self, mix: &FoodMix) {
        self.food.merge(mix);
    }

    /// **The meal** — eat up to `amount`, **fastest-rotting class first** (`order` is the class ids
    /// by ascending shelf life, [`crate::demographics_config::KeepingConfig::eat_order`]). A class
    /// the order does not name is eaten last, in id order. Returns what was eaten.
    pub fn eat_food(&mut self, amount: Scalar, order: &[String]) -> Scalar {
        self.food.eat(amount, order)
    }

    /// **Take up to `amount` of food IN PROPORTION TO WHAT THE LARDER HOLDS** — the move every food
    /// transfer makes (a fission dowry, a delivery, a party's launch larder, trade cargo, a raid's
    /// forfeit), so the composition that leaves is the composition that was there and what stays
    /// keeps its own. Returns the mix taken; its total is `min(amount, held)` exactly.
    pub fn take_food_mix(&mut self, amount: Scalar) -> FoodMix {
        let taken = self.food.proportional(amount);
        for (class, qty) in taken.iter() {
            self.food.remove(class, qty);
        }
        taken
    }

    /// **The meal, measuring the kept share** - see [`FoodMix::eat_measuring_kept`].
    pub fn eat_food_measuring_kept(
        &mut self,
        amount: Scalar,
        order: &[String],
        kept_from_stored: u32,
    ) -> (Scalar, Scalar) {
        self.food
            .eat_measuring_kept(amount, order, kept_from_stored)
    }

    /// **Take up to `amount` from one named lot** - see [`FoodMix::take_exact_lot`].
    pub fn take_food_lot(&mut self, class: &str, age: u32, stored: u32, amount: Scalar) -> FoodMix {
        self.food.take_exact_lot(class, age, stored, amount)
    }

    /// **Take up to `limit` of the lots `pick` accepts** - see [`FoodMix::take_lots_where`].
    pub fn take_food_lots_where(
        &mut self,
        pick: impl Fn(&str, &FoodBatch) -> bool,
        limit: Scalar,
    ) -> FoodMix {
        self.food.take_lots_where(pick, limit)
    }

    /// **One rot pass over the larder** — see [`FoodMix::age_and_expire`]. Returns what rotted.
    pub fn age_food(&mut self, shelf_life: impl Fn(&str) -> Option<f32>) -> Scalar {
        self.food.age_and_expire(shelf_life)
    }

    /// Remove up to `amount` from the one lot of `class` aged `age` — a pack that rotted on its
    /// walk. Returns what was removed.
    pub fn take_food_batch(&mut self, class: &str, age: u32, amount: Scalar) -> Scalar {
        self.food.remove_batch(class, age, amount)
    }

    /// Put `amount` of food of keeping class `class` in the larder having already kept `age` turns.
    pub fn add_food_aged(&mut self, class: &str, amount: Scalar, age: u32) {
        self.food.add_aged(class, amount, age);
    }

    /// **Replace the whole larder with `amount` of one class** — a band's opening reserve, and the
    /// fixture seam for a test that states a larder. Never a transfer: it discards what was held.
    pub fn reset_food(&mut self, class: &str, amount: Scalar) {
        self.food = FoodMix::default();
        self.food.add(class, amount);
    }

    /// **THE MERGE RULE.** Add `amount` of `material` at `band`, merging into the batch already
    /// standing at that key: the amounts add, and **each axis's reading becomes the amount-weighted
    /// average of the two**.
    ///
    /// Without the merge a band hunting deer for two hundred turns would hold two hundred piles of
    /// hide; without the *weighted average* the merged pile would claim one of the two arrivals'
    /// readings and quietly re-grade the other. A non-positive amount is a no-op, so a degenerate
    /// take cannot invent a batch with no material in it.
    pub fn deposit_material(
        &mut self,
        material: &str,
        band: crate::materials_config::BandKey,
        amount: Scalar,
        characteristics: &BTreeMap<String, f32>,
    ) {
        if amount <= scalar_zero() {
            return;
        }
        let batch = self
            .materials
            .entry(material.to_string())
            .or_default()
            .entry(band)
            .or_default();
        let existing = batch.amount;
        let total = existing + amount;
        // The blend weights, taken once: `total > 0` because `amount > 0` and `existing >= 0`.
        let (existing_share, arriving_share) = (
            existing.to_f32() / total.to_f32(),
            amount.to_f32() / total.to_f32(),
        );
        // Every axis EITHER side names, so an arrival can neither drop an axis the batch carries nor
        // silently ignore one it brings.
        let axes: BTreeSet<&String> = batch
            .characteristics
            .keys()
            .chain(characteristics.keys())
            .collect();
        let blended: BTreeMap<String, f32> = axes
            .into_iter()
            .map(|axis| {
                let held = batch.characteristics.get(axis).copied().unwrap_or_default();
                let arriving = characteristics.get(axis).copied().unwrap_or_default();
                // **Two equal readings blend to themselves exactly**, so a set-aside batch returned at
                // its own reading restores the store to the bit rather than to an ulp.
                let reading = if held == arriving {
                    held
                } else {
                    held * existing_share + arriving * arriving_share
                };
                (axis.clone(), reading)
            })
            .collect();
        batch.amount = total;
        batch.characteristics = blended;
    }

    /// Every batch of `material`, in band-key order. Empty for a material the store holds none of.
    pub fn material_batches(
        &self,
        material: &str,
    ) -> impl Iterator<Item = (&crate::materials_config::BandKey, &MaterialBatch)> {
        self.materials
            .get(material)
            .into_iter()
            .flat_map(|batches| batches.iter())
    }

    /// **A batch a debit leaves under [`MATERIAL_DUST_UNITS`] is gone** - see the constant. Applied
    /// to the batch a take just drew from and to nothing else, so a deposit that is still
    /// accumulating toward a whole unit is never swept.
    fn is_dust(amount: Scalar) -> bool {
        amount <= scalar_zero() || amount < scalar_from_f32(MATERIAL_DUST_UNITS)
    }

    /// **How much of `material` the store holds in total** — the sum over its batches, which is the
    /// shortfall readout's number. Never stored beside the batches: a cached total is a second
    /// statement of one fact.
    pub fn material_total(&self, material: &str) -> Scalar {
        self.material_batches(material)
            .fold(scalar_zero(), |total, (_, batch)| total + batch.amount)
    }

    /// Does the store hold no food, no hay and no material? (Other keys do not count: a shipment
    /// carries only goods.)
    pub fn is_empty_of_goods(&self) -> bool {
        self.get(FOOD) <= scalar_zero()
            && self.get(FODDER) <= scalar_zero()
            && self
                .materials()
                .all(|(material, _)| self.material_total(material) <= scalar_zero())
    }

    /// **WEATHER `material` by `lost` units** (#1077): every batch loses its proportional share, at
    /// its own reading (a reading is an average and does not move when a batch shrinks). Returns the
    /// amount really removed, never more than the stock.
    pub fn weather_material(&mut self, material: &str, lost: f32) -> f32 {
        let total = self.material_total(material).to_f32();
        if !lost.is_finite() || lost <= 0.0 || total <= 0.0 {
            return 0.0;
        }
        let lost = lost.min(total);
        let keep = 1.0 - lost / total;
        if let Some(batches) = self.materials.get_mut(material) {
            for batch in batches.values_mut() {
                batch.amount = Scalar::from_f32(batch.amount.to_f32() * keep);
            }
            batches.retain(|_, batch| batch.amount > scalar_zero());
            if batches.is_empty() {
                self.materials.remove(material);
            }
        }
        lost
    }

    /// Every material the store holds, in id order.
    pub fn materials(
        &self,
    ) -> impl Iterator<
        Item = (
            &str,
            &BTreeMap<crate::materials_config::BandKey, MaterialBatch>,
        ),
    > {
        self.materials
            .iter()
            .map(|(id, batches)| (id.as_str(), batches))
    }

    /// **Discard every material batch, leaving the COMMODITY account untouched.**
    ///
    /// A `LocalStore` is two accounts that share one component: `goods`, the commodity bag the
    /// larder's food and fodder live in, and `materials`, the per-rating batch store. This clears the
    /// second and only the second, which is what makes it safe for a caller that means *"forget the
    /// materials"* and would destroy a band's food by saying `LocalStore::new()`.
    ///
    /// **It exists for the opening loadout, whose allocation is a REPLACEMENT** — the outfitting
    /// window stays open for the whole of turn one, so a player may revise their pick as often as
    /// they like, and each apply must leave the band holding exactly what the *latest* allocation
    /// describes rather than the sum of every draft (`crate::starting_loadout`). Expressing that as
    /// "clear the material account, then deposit" keeps the account distinction inside the store: the
    /// alternative is a call site that names `FOOD` and `FODDER` to preserve them, which is a list
    /// that goes stale the day a third commodity lands.
    ///
    /// ⛔ **Not a general withdrawal.** Materials leave a store through
    /// [`Self::take_material`], which returns what was drawn and from which batch; this destroys
    /// them and reports nothing, so nothing that has to *account* for a material may use it.
    pub fn clear_materials(&mut self) {
        self.materials.clear();
    }

    /// **Withdraw up to `amount` of `material`, WORST-FIRST on `axis`** — you spend the poor hide
    /// before the excellent one, which is the only ordering that does not silently burn the player's
    /// best stock on the first thing they make.
    ///
    /// Returns what came out of each batch, so the caller can resolve the drawn reading (the
    /// amount-weighted average of the draws) without the store having to know what a recipe is. A
    /// partial take leaves the batch's readings untouched; an emptied batch is pruned, so two stores
    /// holding the same materials always compare equal.
    ///
    /// A batch that does not carry `axis` sorts **last** — it cannot occur (a source's yield row is
    /// validated to name exactly the material's axes), and spending it last means a mis-named axis
    /// burns the cheap stock rather than the good.
    pub fn take_material(
        &mut self,
        material: &str,
        axis: &str,
        amount: Scalar,
    ) -> Vec<MaterialDraw> {
        let mut remaining = amount.max(scalar_zero());
        let mut drawn = Vec::new();
        if remaining <= scalar_zero() {
            return drawn;
        }
        let Some(batches) = self.materials.get_mut(material) else {
            return drawn;
        };
        let order = spend_order(batches, axis);
        for key in order {
            if remaining <= scalar_zero() {
                break;
            }
            let batch = batches.get_mut(&key).expect("key came from this map");
            let taken = min(remaining, batch.amount);
            if taken <= scalar_zero() {
                continue;
            }
            batch.amount -= taken;
            remaining -= taken;
            drawn.push(MaterialDraw {
                band: key.clone(),
                amount: taken,
                characteristics: batch.characteristics.clone(),
            });
            if Self::is_dust(batch.amount) {
                batches.remove(&key);
            }
        }
        if batches.is_empty() {
            self.materials.remove(material);
        }
        drawn
    }

    /// **Move every material batch out of this store and into `into`**, keeping each batch's exact
    /// readings — an expedition's homecoming, the material twin of the leftover pack.
    ///
    /// **Batch by batch rather than pooled**, for the same reason a delivery moves materials per
    /// rating: one averaged arrival would drag a mammoth hide down to a hare pelt on the walk home.
    /// The destination's ordinary merge rule then runs per batch, which is where merging belongs.
    ///
    /// **Returns what moved, per `(material, batch)`**, at the reading each batch carried — the
    /// shape [`LaborAllocation::book_material_draws`] books a route crossing from, so an arrival is
    /// booked per rating exactly as it moved.
    pub fn drain_materials_into(&mut self, into: &mut LocalStore) -> Vec<(String, MaterialDraw)> {
        let moving = std::mem::take(&mut self.materials);
        let mut moved = Vec::new();
        for (material, batches) in moving {
            for (band, batch) in batches {
                into.deposit_material(
                    &material,
                    band.clone(),
                    batch.amount,
                    &batch.characteristics,
                );
                moved.push((
                    material.clone(),
                    MaterialDraw {
                        band,
                        amount: batch.amount,
                        characteristics: batch.characteristics,
                    },
                ));
            }
        }
        moved
    }

    /// **Peel `amount` of `material` off the store IN ITS OWN ORDER, splitting the last batch** —
    /// the shipper's draw, and the twin of [`Self::drain_materials_into`] for a *partial* move.
    ///
    /// It is deliberately **not** [`Self::take_material`]: that one sorts worst-first on a named
    /// **axis**, which is the crafting bench's question (*"spend the poor hide before the good
    /// one"*). A shipment names no axis — a trader says *"four hide"*, not *"four hide by
    /// suppleness"* — so the order here is the store's own band-key order, which is deterministic by
    /// construction ([`BTreeMap`]) and the same order the checkpoint and every readout already walk.
    ///
    /// **A SPLIT IS NOT A MERGE.** A batch is a quantity of one identical material, so half of it is
    /// still that material at exactly that rating: each draw carries the source batch's readings
    /// verbatim, and the amounts a caller re-deposits keep every rating that left. Averaging enters
    /// only where two *different* batches meet, which is [`Self::deposit_material`]'s job.
    ///
    /// Returns what actually came out, which is short of `amount` when the store is short — the
    /// availability question is the caller's, asked with [`Self::material_total`].
    pub fn take_material_batches(&mut self, material: &str, amount: Scalar) -> Vec<MaterialDraw> {
        let mut remaining = amount.max(scalar_zero());
        let mut drawn = Vec::new();
        if remaining <= scalar_zero() {
            return drawn;
        }
        let Some(batches) = self.materials.get_mut(material) else {
            return drawn;
        };
        let order: Vec<crate::materials_config::BandKey> = batches.keys().cloned().collect();
        for key in order {
            if remaining <= scalar_zero() {
                break;
            }
            let batch = batches.get_mut(&key).expect("key came from this map");
            let taken = min(remaining, batch.amount);
            if taken <= scalar_zero() {
                continue;
            }
            batch.amount -= taken;
            remaining -= taken;
            drawn.push(MaterialDraw {
                band: key.clone(),
                amount: taken,
                characteristics: batch.characteristics.clone(),
            });
            if Self::is_dust(batch.amount) {
                batches.remove(&key);
            }
        }
        if batches.is_empty() {
            self.materials.remove(material);
        }
        drawn
    }

    /// **Withdraw from ONE named batch** — the supply network's move, which knows exactly which
    /// rating it is shipping and must not re-sort by anything. Returns what was actually taken.
    pub fn take_material_batch(
        &mut self,
        material: &str,
        band: &crate::materials_config::BandKey,
        amount: Scalar,
    ) -> Scalar {
        let Some(batches) = self.materials.get_mut(material) else {
            return scalar_zero();
        };
        let Some(batch) = batches.get_mut(band) else {
            return scalar_zero();
        };
        let taken = min(amount.max(scalar_zero()), batch.amount);
        batch.amount -= taken;
        if Self::is_dust(batch.amount) {
            batches.remove(band);
        }
        if batches.is_empty() {
            self.materials.remove(material);
        }
        taken
    }

    /// **What [`Self::take_material`] WOULD draw, without drawing it** — the readout's twin.
    ///
    /// The published craft offer has to state the grade a pass would come out at, and the grade is a
    /// function of *which piles the draw would spend*: worst-first on the read axis, so a band with
    /// one poor hide and one excellent one makes the poor sled first. Re-deriving that client-side is
    /// impossible (the ordering is the store's) and re-deriving it here with a second walk is how the
    /// preview and the draw come to disagree — so both run [`spend_order`].
    ///
    /// A short store previews what it *has*; the availability test is a separate question the caller
    /// asks with [`Self::material_total`].
    pub fn preview_take_material(
        &self,
        material: &str,
        axis: &str,
        amount: Scalar,
    ) -> Vec<MaterialDraw> {
        let mut remaining = amount.max(scalar_zero());
        let mut drawn = Vec::new();
        let Some(batches) = self.materials.get(material) else {
            return drawn;
        };
        for key in spend_order(batches, axis) {
            if remaining <= scalar_zero() {
                break;
            }
            let batch = &batches[&key];
            let taken = min(remaining, batch.amount);
            if taken <= scalar_zero() {
                continue;
            }
            remaining -= taken;
            drawn.push(MaterialDraw {
                band: key,
                amount: taken,
                characteristics: batch.characteristics.clone(),
            });
        }
        drawn
    }

    /// **HOW MANY STANDARD PANELS ONE UNIT OF A BATCH COVERS** — `max(reading, floor) / standard`, in
    /// fixed point so a reading equal to the standard is exactly one. A batch that does not carry
    /// `axis` counts at the floor (it cannot occur: a batch carries every axis its material
    /// declares), the cheap end rather than a free pass.
    fn cover_per_unit(batch: &MaterialBatch, axis: &str, standard: f32, floor: f32) -> Scalar {
        let reading = batch.characteristics.get(axis).copied().unwrap_or(floor);
        scalar_from_f32(reading.max(floor)) / scalar_from_f32(standard)
    }

    /// **WHAT THE STORE'S BATCHES OF `material` COVER, in standard panels**, counted by `axis`
    /// (`intensification.md` -> "Counting a material by its quality"): the sum over batches of
    /// `amount x max(reading, floor) / standard`. A store whose units all read `standard` covers
    /// exactly [`Self::material_total`].
    pub fn material_cover(&self, material: &str, axis: &str, standard: f32, floor: f32) -> Scalar {
        self.materials
            .get(material)
            .map(|batches| {
                batches
                    .values()
                    .map(|batch| batch.amount * Self::cover_per_unit(batch, axis, standard, floor))
                    .fold(scalar_zero(), |sum, cover| sum + cover)
            })
            .unwrap_or_else(scalar_zero)
    }

    /// **THE AMOUNT-WEIGHTED READING OF `axis` over every batch of `material`**, `None` when the store
    /// holds none — what a bench's copied output axis will read when its draw is the whole pile.
    pub fn material_average_reading(&self, material: &str, axis: &str) -> Option<f32> {
        let batches = self.materials.get(material)?;
        let total = self.material_total(material);
        if total <= scalar_zero() {
            return None;
        }
        let weighted = batches
            .values()
            .map(|batch| {
                batch.amount.to_f32() * batch.characteristics.get(axis).copied().unwrap_or(0.0)
            })
            .sum::<f32>();
        Some(weighted / total.to_f32())
    }

    /// **WHAT THE STORE HOLDS OF `material` IN THE CURRENCY A WANT IS STATED IN** — standard panels
    /// when the want counts by `axis` ([`Self::material_cover`]), the plain unit count when it does
    /// not (`None`). The ONE rule every on-hand-against-a-want comparison goes through, so a stock of
    /// stout hurdles is not judged short against a bill a poor stock would miss.
    pub fn material_on_hand(
        &self,
        material: &str,
        axis: Option<&str>,
        standard: f32,
        floor: f32,
    ) -> Scalar {
        match axis {
            Some(axis) => self.material_cover(material, axis, standard, floor),
            None => self.material_total(material),
        }
    }

    /// **TAKE `panels` STANDARD PANELS OF `material`, worst-first on `axis`**, the axis that counts
    /// them — the draw twin of [`Self::material_cover`] and of [`Self::take_material`], whose dust
    /// rule it keeps (a batch left under the line is removed, an emptied material is pruned). A unit
    /// reading `r` covers `max(r, floor) / standard` panels, so the batch that finishes the draw is
    /// taken in part. A short store gives what it holds. Returns the batches drawn, per band key,
    /// at the units each gave up.
    pub fn take_material_cover(
        &mut self,
        material: &str,
        axis: &str,
        panels: Scalar,
        standard: f32,
        floor: f32,
    ) -> Vec<MaterialDraw> {
        let mut remaining = panels.max(scalar_zero());
        let mut drawn = Vec::new();
        if remaining <= scalar_zero() {
            return drawn;
        }
        let Some(batches) = self.materials.get_mut(material) else {
            return drawn;
        };
        for key in spend_order(batches, axis) {
            if remaining <= scalar_zero() {
                break;
            }
            let batch = batches.get_mut(&key).expect("key came from this map");
            let per_unit = Self::cover_per_unit(batch, axis, standard, floor);
            let units = min(remaining / per_unit, batch.amount);
            if units <= scalar_zero() {
                continue;
            }
            batch.amount -= units;
            remaining -= units * per_unit;
            drawn.push(MaterialDraw {
                band: key.clone(),
                amount: units,
                characteristics: batch.characteristics.clone(),
            });
            if Self::is_dust(batch.amount) {
                batches.remove(&key);
            }
        }
        if batches.is_empty() {
            self.materials.remove(material);
        }
        drawn
    }
}

/// **Worst-first on `axis`, ties broken by the band key** — the one spend order, shared by
/// [`LocalStore::take_material`] and [`LocalStore::preview_take_material`] so a published grade
/// cannot disagree with the grade the bench then fixes.
///
/// A batch that does not carry `axis` sorts **last**: it cannot occur (a yield row is validated to
/// name exactly the material's axes), and spending it last means a mis-named axis burns the cheap
/// stock rather than the good.
fn spend_order(
    batches: &BTreeMap<crate::materials_config::BandKey, MaterialBatch>,
    axis: &str,
) -> Vec<crate::materials_config::BandKey> {
    let mut order: Vec<crate::materials_config::BandKey> = batches.keys().cloned().collect();
    order.sort_by(|a, b| {
        let reading = |key: &crate::materials_config::BandKey| {
            batches[key]
                .characteristics
                .get(axis)
                .copied()
                .unwrap_or(f32::INFINITY)
        };
        reading(a)
            .partial_cmp(&reading(b))
            .unwrap_or(std::cmp::Ordering::Equal)
            .then_with(|| a.cmp(b))
    });
    order
}

/// **What an `Entity` field decodes to: nothing.**
///
/// Rule 1 of the checkpoint format is that no `Entity` crosses it
/// (`.claude/rules/core_sim/checkpoints.md`) — a handle is an ECS allocation detail that the very
/// restore reading it has already renumbered. `capture_sim_state` sets the three `Entity` fields in
/// this module to [`Entity::PLACEHOLDER`] for that reason, and the serde derives must not quietly
/// reintroduce what capture deliberately threw away: `bevy_ecs` implements `Serialize` for `Entity`
/// unconditionally, so a plain derive **compiles and encodes a stale handle** rather than failing.
///
/// So each of those fields is `#[serde(skip, default = "entity_placeholder")]`, and a decoded value
/// lands exactly where a capture leaves it. `Entity` has no `Default`, which is why the path is
/// spelled out rather than left to `skip`'s implicit one.
fn entity_placeholder() -> Entity {
    Entity::PLACEHOLDER
}

/// **WHICH MECHANISM CARRIED THE GOODS BETWEEN TWO LARDERS** — the split every transfer figure in
/// this crate is taken on (issue #548), and the whole vocabulary a player is offered for *why my
/// store moved and my own workers did not move it*.
///
/// **`Local`** — a crossing between bands that are **standing together**, with nothing travelling:
/// a `logistics_pass` delivery between linked camps (the retired per-capita pooling wrote this arm too), and the dowry
/// `systems::fission` hands a splinter that is camped where its parent is.
///
/// **`Route`** — a crossing an **expedition party carried**: a shipment's draw at launch and its
/// delivery on arrival, a hunting party's drop-off, and the pack a party folds back on its way home.
/// The **party is the vehicle**, whatever its mission, which is why a homecoming is a `Route`
/// crossing rather than a third kind.
///
/// ⛔ **THE TWO ARE EXHAUSTIVE, AND THAT IS AN INVARIANT AND NOT AN OBSERVATION.** Every writer books
/// through [`TransferLedger`], which has no third arm and no unclassified total, so
/// `local + route == the whole crossing` in each direction by construction — the identity
/// `integration_tests/tests/transfer_food_ledger.rs` pins against real turns. A future mechanism that
/// is neither carries no default: it picks the arm it belongs to, or this enum grows and the wire
/// grows with it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum TransferLink {
    /// Bands standing together — a logistics delivery, a fission dowry.
    Local,
    /// An expedition party carried it — a shipment, a drop-off, a fold-back.
    Route,
}

impl TransferLink {
    /// The wire's `ubyte` — `0 = local`, `1 = route`, as `TransferCrossingState.link` documents.
    pub fn wire_code(self) -> u8 {
        match self {
            TransferLink::Local => 0,
            TransferLink::Route => 1,
        }
    }
}

/// **WHICH WAY A CROSSING WENT, from the booking band's side.** A signed amount would do, but the
/// ledger this refines states four magnitudes rather than a net for its own reason (a band that
/// both sends and receives is doing something), and the crossings list keeps that shape.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum TransferDirection {
    /// Into this band's store.
    In,
    /// Out of this band's store.
    Out,
}

impl TransferDirection {
    /// The wire's `ubyte` — `0 = in`, `1 = out`, as `TransferCrossingState.direction` documents.
    pub fn wire_code(self) -> u8 {
        match self {
            TransferDirection::In => 0,
            TransferDirection::Out => 1,
        }
    }
}

/// ⛔ **WHY GOODS CROSSED — THE PRODUCER OF A CROSSING, one per ledger writer, and finer than
/// [`TransferLink`]** (`docs/band_trade_tab_ux_proposal.html` §05, issue #731).
///
/// The link answers *what carried it*; the cause answers *what happened*, and the two diverge
/// exactly where a player cares: a hunting party's drop-off and a shipment from a neighbour both
/// ride the [`TransferLink::Route`] arm, but only one of them is trade. **Every cause has exactly one
/// link** ([`Self::link`]), so a crossing's link is derived rather than chosen and the two cannot
/// disagree.
///
/// | cause | link | writer |
/// |---|---|---|
/// | `Pooled` | local | retired (L1, #1075): the per-capita pooling no longer runs; the variant stays for the wire and old saves |
/// | `Delivered` | local | `logistics_pass::advance_logistics` — a move between two bands in reach, **with the counterparty named** |
/// | `DowryOut` / `DowryIn` | local | `systems::fission` — the parent's share handed to a splinter |
/// | `ShipmentOut` | route | `send_trade_expedition` — the **cargo** only |
/// | `ShipmentIn` | route | `advance_expeditions` — a shipment landing |
/// | `PartyHome` | route | a party's **own pack** coming home — a hunting party's drop-off, the `Returning` fold-back, a cancel in camp |
/// | `PartyProvisions` | route | a party's **launch larder** — a scout's, and a shipment party's |
/// | `ShipmentReturned` | route | a trade party's **undelivered cargo** coming home — the `Returning` fold-back, a cancel in camp |
/// | `ExchangeOut` | route | the receiving band paying the return on an accepted offer (`dealings::answer_dealing`) |
/// | `ExchangeIn` | route | that return landing in the party's home band on the fold-back |
/// | `Plunder` | route | a winning unit's raid taking goods out of the camp it won (`army::victory`) |
///
/// **`PartyHome`, `PartyProvisions` and the dowry are not trade**: they are the band's own people
/// and the band's own split. The ledger still books them (they cross the larder through neither
/// income nor consumption, so the food identity needs them); the cause is what lets a reader leave
/// them off a trade readout.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum TransferCause {
    /// Retired supply-network pooling (nothing writes it since L1); kept so the wire code and old
    /// saves still decode. It was anonymous by construction — the pot had no counterparty.
    Pooled,
    /// The parent's side of a split: the share of its stores that walked out with the splinter.
    DowryOut,
    /// The splinter's side of a split: what it opened its life holding.
    DowryIn,
    /// A trade shipment's cargo, leaving the sender at launch.
    ShipmentOut,
    /// A trade shipment's cargo, landing in the destination's store.
    ShipmentIn,
    /// A band's own party handing its take or its unspent pack back — a drop-off or a fold-back.
    /// **The pack only**: a trade party's undelivered cargo is [`Self::ShipmentReturned`].
    PartyHome,
    /// The walking larder a party is outfitted with at launch — its own rations, not a shipment.
    PartyProvisions,
    /// **A shipment's cargo coming back undelivered** — the destination could not be resolved, or
    /// the party was cancelled in camp. It answers the launch's [`Self::ShipmentOut`]: the same
    /// counterparty (the destination it was bound for) and the same party, so a reader can net the
    /// two. Never [`Self::PartyHome`], which is the band's own pack and not a shipment at all.
    ShipmentReturned,
    /// **Another people's detached party joined this band, bringing what it carried** — its pack
    /// and any shipment aboard (`systems::advance_party_defection`). Never [`Self::PartyHome`],
    /// which means *our own* party came home: these are strangers who arrived. The counterparty is
    /// the band the party was sent out from, with its people, so the row says where they came from.
    PartyDefected,
    /// **The receiver paying the return on an accepted offer** — goods leaving the receiving band
    /// into the waiting party's cargo (`dealings::answer_dealing`). The counterparty is the band
    /// that sent the offer, with its people. The food it books on the route arm is the receiver's
    /// `transferSent`, which is what keeps its larder identity closed when it pays out of the larder.
    ExchangeOut,
    /// **The return coming home** — the party's cargo after an accepted offer landing in its home
    /// band on the fold-back ([`ExpeditionMission::returning_cargo_cause`]). It answers the
    /// receiver's [`Self::ExchangeOut`]: the same party, and the destination as counterparty.
    ExchangeIn,
    /// **A winning unit's raid taking goods out of the camp it won** (`army::victory`) - booked on
    /// the camp band as sent; the counterparty is the raiding unit's home band. The goods ride the
    /// party's pack and land home as [`Self::PartyHome`].
    Plunder,
    /// **A delivery between two bands of one people in reach** (`logistics_pass`, #1075) — a queued
    /// move, a chief's filled ask or an answered one. The counterparty is named on both sides.
    Delivered,
    /// **A long move putting real goods away in a store** (`goods_cache`, #1077) - gear and
    /// materials leaving the band's own stock into a storehouse in reach of the tile it leaves.
    /// Local, no counterparty. Food put away is the larder ledger's `foodIntoStore`, not a crossing.
    IntoStore,
    /// **The goods a store holds coming home** to the band that owns it, once it is back in reach.
    /// Answers [`Self::IntoStore`]; local, no counterparty.
    FromStore,
}

impl TransferCause {
    /// **The one link this cause crosses on** — derived, so a writer cannot book a local move on
    /// the route arm.
    pub fn link(self) -> TransferLink {
        match self {
            TransferCause::Pooled
            | TransferCause::Delivered
            | TransferCause::IntoStore
            | TransferCause::FromStore
            | TransferCause::DowryOut
            | TransferCause::DowryIn => TransferLink::Local,
            TransferCause::ShipmentOut
            | TransferCause::ShipmentIn
            | TransferCause::PartyHome
            | TransferCause::PartyProvisions
            | TransferCause::ShipmentReturned
            | TransferCause::PartyDefected
            | TransferCause::ExchangeOut
            | TransferCause::ExchangeIn
            | TransferCause::Plunder => TransferLink::Route,
        }
    }

    /// The wire's `ubyte`, in declaration order — the table `TransferCrossingState.cause` documents.
    /// Append-only, like the schema it rides.
    pub fn wire_code(self) -> u8 {
        match self {
            TransferCause::Pooled => 0,
            TransferCause::DowryOut => 1,
            TransferCause::DowryIn => 2,
            TransferCause::ShipmentOut => 3,
            TransferCause::ShipmentIn => 4,
            TransferCause::PartyHome => 5,
            TransferCause::PartyProvisions => 6,
            TransferCause::ShipmentReturned => 7,
            TransferCause::PartyDefected => 8,
            TransferCause::ExchangeOut => 9,
            TransferCause::ExchangeIn => 10,
            TransferCause::Plunder => 11,
            TransferCause::Delivered => 12,
            TransferCause::IntoStore => 13,
            TransferCause::FromStore => 14,
        }
    }
}

/// **THE OTHER BAND ON A CROSSING** — its durable id and the people it belongs to.
///
/// The faction rides here, fixed at booking, because the counterparty of a shipment may be a
/// foreign band the viewer's client has no row for (fog, or another faction's camp), and a band that
/// has since died has no component left to read it off. The **name** is resolved at capture instead:
/// it is minted once and never changes, and an unresolvable one publishes empty, which a client
/// renders as its `Band #<id>` fallback.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct TransferCounterparty {
    pub band: BandId,
    pub faction: FactionId,
}

/// ⛔ **ONE GOOD THAT CROSSED THIS BAND'S STORE, BY CAUSE** — a row of
/// [`LaborAllocation::last_transfer_crossings`], and the detail beneath [`TransferLedger`]'s four
/// arms.
///
/// **Additive, never a replacement.** The ledger remains the ledger: the food identity closes over
/// its arms, and for `FOOD` / `FODDER` the crossings summed per `(link, direction)` equal those arms
/// exactly, because both are written by one call ([`LaborAllocation::book_crossing`]).
///
/// **A material is booked per RATING**, never summed across ratings or materials — the rule every
/// material readout on this wire keeps. `rating` is the merge key the store itself uses and
/// `readings` the amount-weighted exact reading of what moved; both are empty for food and fodder.
///
/// **Merged by key.** Two crossings that agree on everything but `amount` are one row: a band pools
/// every turn and a window can hold several passes, and a list that appended would grow a duplicate
/// row per pass.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct TransferCrossing {
    /// `FOOD`, `FODDER`, a `materials.json` material id, or an `equipment.json` item id (a delivered
    /// kit; the two id sets are disjoint).
    pub commodity: String,
    /// The material pile's per-axis band — the store's merge key. Empty for food and fodder.
    pub rating: crate::materials_config::BandKey,
    /// The exact amount-weighted reading of what crossed, per axis. Empty for food and fodder.
    pub readings: BTreeMap<String, f32>,
    pub direction: TransferDirection,
    /// Always `cause.link()` — stored so a reader need not know the table.
    pub link: TransferLink,
    pub cause: TransferCause,
    /// **The other band, where there is one.** `Some` on a shipment (the destination on
    /// `ShipmentOut` and `ShipmentReturned`, the sender on `ShipmentIn`) and on a dowry (the other
    /// half of the split).
    ///
    /// (Always `None` on the retired [`TransferCause::Pooled`], which paid every receiver out of one
    /// pot; a [`TransferCause::Delivered`] names both ends.) `PartyHome` / `PartyProvisions` have none
    /// either: the other end is the band's own party, named by [`Self::party`].
    pub counterparty: Option<TransferCounterparty>,
    /// **The shipping party's [`BandId`]** — the key a client groups one shipment's goods into one
    /// row by, and the `bandId` that party's own cohort row carries while it is on the map. Two
    /// parties from one band landing in one turn are two ids and therefore two shipments. `None` for
    /// a crossing no party carried (a delivery, a dowry).
    pub party: Option<BandId>,
    /// **The store's tile `(x, y)`** when the goods crossed to or from a fixed store
    /// ([`TransferCause::IntoStore`] / [`TransferCause::FromStore`]), `None` otherwise.
    pub store: Option<(u32, u32)>,
    /// A positive magnitude; [`Self::direction`] carries the sign.
    pub amount: f32,
}

impl TransferCrossing {
    /// A **commodity** crossing — `FOOD`, `FODDER` or an equipment item — with no counterparty or
    /// party yet. An item carries no rating: its condition rides its batches.
    pub fn goods(
        commodity: &str,
        direction: TransferDirection,
        cause: TransferCause,
        amount: f32,
    ) -> Self {
        Self {
            commodity: commodity.to_string(),
            rating: crate::materials_config::BandKey::default(),
            readings: BTreeMap::new(),
            direction,
            link: cause.link(),
            cause,
            counterparty: None,
            party: None,
            store: None,
            amount,
        }
    }

    /// A **material** crossing — one pile at one rating, carrying the reading it moved at.
    pub fn material(
        material: &str,
        rating: crate::materials_config::BandKey,
        readings: BTreeMap<String, f32>,
        direction: TransferDirection,
        cause: TransferCause,
        amount: f32,
    ) -> Self {
        Self {
            rating,
            readings,
            ..Self::goods(material, direction, cause, amount)
        }
    }

    /// Name the other band.
    pub fn with_counterparty(mut self, counterparty: Option<TransferCounterparty>) -> Self {
        self.counterparty = counterparty;
        self
    }

    /// Name the party that carried it.
    pub fn with_party(mut self, party: Option<BandId>) -> Self {
        self.party = party;
        self
    }

    /// Name the store's tile the goods crossed to or from.
    pub fn with_store(mut self, tile: bevy::prelude::UVec2) -> Self {
        self.store = Some((tile.x, tile.y));
        self
    }

    /// **The merge key** — everything but the amount and the exact reading.
    fn same_row(&self, other: &Self) -> bool {
        self.commodity == other.commodity
            && self.rating == other.rating
            && self.direction == other.direction
            && self.link == other.link
            && self.cause == other.cause
            && self.counterparty == other.counterparty
            && self.party == other.party
            && self.store == other.store
    }

    /// Fold `other` (a crossing on the same row) into this one: the amounts add and each axis's
    /// reading becomes the amount-weighted average — the store's own merge rule
    /// ([`LocalStore::deposit_material`]), so a row's reading is the reading of everything it counts.
    fn absorb(&mut self, other: &Self) {
        let total = self.amount + other.amount;
        if total > 0.0 {
            let (held_share, arriving_share) = (self.amount / total, other.amount / total);
            let axes: BTreeSet<String> = self
                .readings
                .keys()
                .chain(other.readings.keys())
                .cloned()
                .collect();
            self.readings = axes
                .into_iter()
                .map(|axis| {
                    let held = self.readings.get(&axis).copied().unwrap_or_default();
                    let arriving = other.readings.get(&axis).copied().unwrap_or_default();
                    (axis, held * held_share + arriving * arriving_share)
                })
                .collect();
        }
        self.amount = total;
    }
}

/// **GOODS THAT CROSSED BETWEEN THIS BAND'S LARDER AND SOMEBODY ELSE'S, SPLIT BY [`TransferLink`]** —
/// four magnitudes for one account, and the shape **both** the food and the fodder accounts carry.
///
/// **Four magnitudes rather than one signed net**, matching the style of the pair it replaced: a band
/// that both sends and receives in one turn is *doing something*, and a signed net renders that as
/// nothing happening. There is no net here: no runway reads a crossing, because a delivery lands
/// as stock.
///
/// **The totals are DERIVED, never stored** ([`Self::received`] / [`Self::sent`]). The published
/// `transferReceived` / `transferSent` pair is exactly `local + route`, and a stored total beside its
/// parts is a third number to drift: every writer goes through [`Self::credit`] / [`Self::debit`],
/// which is the only way an amount enters this struct at all.
///
/// **Added, never assigned.** A band can receive from two neighbours, ship, and split inside one
/// window, and on `LaborAllocation` the window is the SNAPSHOT window rather than the turn — see
/// [`LaborAllocation::last_food_transfers`].
#[derive(Debug, Clone, Copy, Default, Serialize, Deserialize)]
pub struct TransferLedger {
    /// Received from a band standing alongside — [`TransferLink::Local`].
    pub local_received: f32,
    /// Given up to a band standing alongside — [`TransferLink::Local`].
    pub local_sent: f32,
    /// Received off a party that carried it — [`TransferLink::Route`].
    pub route_received: f32,
    /// Given up to a party that carried it away — [`TransferLink::Route`].
    pub route_sent: f32,
}

impl TransferLedger {
    /// Book an **arrival** on `link`. Adds — see the struct's note on why.
    pub fn credit(&mut self, link: TransferLink, amount: f32) {
        match link {
            TransferLink::Local => self.local_received += amount,
            TransferLink::Route => self.route_received += amount,
        }
    }

    /// Book a **departure** on `link`, as a positive magnitude.
    pub fn debit(&mut self, link: TransferLink, amount: f32) {
        match link {
            TransferLink::Local => self.local_sent += amount,
            TransferLink::Route => self.route_sent += amount,
        }
    }

    /// Everything that crossed **in**, both links — the published `transferReceived`.
    pub fn received(&self) -> f32 {
        self.local_received + self.route_received
    }

    /// Everything that crossed **out**, both links — the published `transferSent`.
    pub fn sent(&self) -> f32 {
        self.local_sent + self.route_sent
    }

    /// Clear every arm — the reset half of the accumulate/reset discipline.
    pub fn clear(&mut self) {
        *self = Self::default();
    }
}

/// **What the band's last camp battle cost it** (`PopulationCohort::last_camp_battle`): the camp
/// side's whole count - the Army and Militia groups' ledgers plus the hidden people the strays reached -
/// the same figure the battle panel's "yours" line shows. The same battle id accumulates across rounds
/// and turns; a new id replaces the record.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct LastCampBattle {
    /// The battle's id (`BattleId.0`, never 0).
    pub battle: u64,
    /// The simulation tick of its latest round (the turn the event feed labels).
    pub turn: u64,
    /// The camp side's dead and wounded over the battle, whole.
    pub killed: u32,
    pub wounded: u32,
    /// Of those, the Militia group's alone.
    pub militia_killed: u32,
    pub militia_wounded: u32,
    /// The turn this battle's latest wounded are back at work (`wound_clock` from the latest wounding).
    pub heal_turn: u64,
}

/// Population representation bound to a home tile.
#[derive(Component, Debug, Clone, Serialize, Deserialize)]
pub struct PopulationCohort {
    #[serde(skip, default = "entity_placeholder")]
    pub home: Entity,
    /// Current position during travel (equals home when stationary).
    #[serde(skip, default = "entity_placeholder")]
    pub current_tile: Entity,
    /// Cached total head-count (`= round(children + working + elders)`), kept in sync by
    /// `simulate_population` so the many `.size` readers stay valid.
    pub size: u32,
    /// Dependents — fed and housed, no labor. Fractional (fixed-point) so small per-turn flows
    /// accumulate without rounding to zero on a small band.
    pub children: Scalar,
    /// Working-age — the labor pool (the only bracket that produces).
    pub working: Scalar,
    /// Elders — dependents again, then mortality.
    pub elders: Scalar,
    /// The band's carried goods store (food under the `FOOD` key, plus any future commodity).
    /// Filled by this band's foraging, drawn down per-capita each turn, and rebalanced with nearby
    /// bands by the supply network. Local from day one — the same store a settlement/storage-pit
    /// will hold later at larger scale (`docs/plan_settlement_population.md`).
    pub stores: LocalStore,
    pub morale: Scalar,
    /// The food the band's people **actually ate** this turn (`min(food_demand, larder)` at the
    /// turn's *opening* brackets — the real `stores` debit `advance_demographics` took, before the
    /// same turn's births/aging change the head-count). This — not a re-derived `food_demand` on the
    /// *post*-turn brackets — is the consumption term of the larder ledger identity
    /// `larder_delta == food_income − food_consumption − spoiled − left_behind + received − sent`,
    /// so it holds by construction whether the band is fully fed or starving. Recomputed each turn
    /// by `simulate_population`; on the client wire as `PopulationCohortState.food_consumption`.
    pub last_food_consumption: f32,
    /// **What the band's people NEEDED to eat this turn** — the `food_demand` `advance_demographics`
    /// computed on the opening brackets, the same number `last_food_consumption` is the `min` of
    /// against the larder. `need − eaten` is this turn's **hunger** (published as
    /// `PopulationCohortState.food_shortfall`), and it is non-zero exactly when the larder was short
    /// at meal time — which, because the meal comes BEFORE the turn's take lands, a band living
    /// hand-to-mouth hits every turn even when its income covers its need on average. Set each turn
    /// by `simulate_population`; `0.0` before a band's first turn. On the wire as `foodNeed`.
    pub last_food_need: f32,
    /// **Working-age people this band is feeding out in the field** — the stationed parties it sent
    /// out ([`ExpeditionMission::fed_by_home_band`]), as `simulate_population` counted them into this
    /// turn's meal. Their rations are inside [`Self::last_food_need`]; this is what the FORWARD
    /// readings (the runway, the hunting need clock) add to the band's own brackets so they count the
    /// same mouths the meal does. Rewritten every turn (zero when none); one turn stale across a
    /// launch or a fold-back, for the reason `last_food_need` is.
    pub fed_party_workers: Scalar,
    /// **The food that ROTTED this turn** (#706) — the larder rot `systems::rot_band_larders` struck
    /// right after the meal (which also resets it each turn), plus the transit rot of any caravan
    /// pack that landed home after a walk longer than its class keeps (`systems::labor`). One term,
    /// the ledger identity's `spoiled`:
    /// `larder_delta == income − consumption − spoiled − left_behind + received − sent`. A rotten
    /// pack is credited as income when it lands and debited here the same turn, so income stays the
    /// one producer it always was. On the wire as `PopulationCohortState.foodSpoiled`.
    pub last_food_spoiled: f32,
    /// **The food this band's larder gave to its own storage pits this turn** (#709) - the dry food
    /// that entered the larder this turn and moved into an owned pit within reach
    /// (`fixed_store::deposit_into_stores`). The ledger identity's `into_store` term:
    /// `larder_delta == income - consumption - spoiled - left_behind + received - sent
    /// - into_store + from_store`. Reset each turn by `fixed_store::draw_from_stores`; on the wire as
    /// `PopulationCohortState.foodIntoStore`.
    pub last_food_into_store: f32,
    /// **The food the BOOKS lost this turn** (#712): the share of a food delivery this band
    /// sent that went missing (charged to the sender) plus the share of a deposit into a granary
    /// on the books that never arrived. Food only, and a term of its own in the larder identity:
    /// `larder_delta == ... - into_store + from_store - miscounted`. Reset each turn by
    /// `supply::balance_supply_networks`; on the wire as `PopulationCohortState.foodMiscounted`.
    pub last_food_miscounted: f32,
    /// **The food this band's larder drew from its own storage pits this turn** (#709) - the pit
    /// lots the meal eats, chosen by least shelf life left across the larder and the owned pits
    /// in reach, drawn before the meal (`fixed_store::draw_from_stores`). Non-zero even when the
    /// larder alone would have covered the meal. The identity's `from_store` term; on the wire as
    /// `PopulationCohortState.foodFromStore`.
    pub last_food_from_store: f32,
    /// **The food the band's meal ate from lots it had KEPT a while** (#708) - what
    /// `spoilage::rot_band_larders` reads, right after the meal that wrote it, to pay the storage
    /// lesson's kept half (`spoilage::storage_practice`). Rewritten every turn by
    /// `simulate_population`; a caravan pack and a party's own meals never write it.
    pub last_food_kept: f32,
    /// **THE FOOD THAT CROSSED BETWEEN THIS BAND AND ANOTHER, AS OF THIS TURN'S FRAME** — the
    /// per-turn twin of the accumulator [`LaborAllocation::last_food_transfers`], split by
    /// [`TransferLink`], and the reading a client renders.
    ///
    /// Copied off that accumulator by `systems::publish_turn_transfers`, in the Snapshot stage
    /// immediately before the turn's `capture_snapshot`. **The copy exists because the accumulator
    /// resets and this does not.** `systems::reset_transfer_ledger` clears the accumulator *after*
    /// the capture has read it, so a **recapture** — `snapshot::recapture_snapshot_in_place`, which
    /// re-runs the capture against live components after every dispatched command — would republish
    /// the band with the counters already zeroed and blank the rows it had just shown. The
    /// sibling ledger terms (`food_income`, [`Self::last_food_consumption`]) are
    /// per-turn values re-read unchanged on a recapture, and this is what joins them in that.
    ///
    /// **It neither replaces the accumulator nor changes its window.** At the moment it is copied
    /// the accumulator holds *(command-time draws since the last turn capture) + (this turn's
    /// transfers)* — exactly the interval the ledger identity
    /// `larder_delta == income − consumption − spoiled − left_behind + received − sent` measures —
    /// so the two readings cannot disagree on a turn frame. On the wire as
    /// `PopulationCohortState.transfer_{local,route}_{received,sent}_turn`, beside the accumulator's
    /// own summed `transfer_received` / `transfer_sent`.
    pub last_turn_food_transfers: TransferLedger,
    /// **THE FODDER THAT CROSSED BETWEEN THIS BAND AND ANOTHER, AS OF THIS TURN'S FRAME** — the hay
    /// twin of [`Self::last_turn_food_transfers`], copied on the same pass and for the same reason.
    ///
    /// **Hay moves between camps by delivery** (`logistics_pass`) and `FODDER` is an ordinary key in
    /// the store, so a crossing lands as stock. The account names the link kind the hay crossed; the
    /// fodder runway reads no crossing (`snapshot::population`) — a delivery is a one-off, never a
    /// per-turn rate.
    ///
    /// **The [`TransferLink::Route`] arm is live**: `send_trade_expedition` takes a `fodder
    /// <amount>` line beside its food and material ones, so a party genuinely walks bales between
    /// camps — debited on the sender at launch, credited on the destination when the shipment lands,
    /// and credited back home if it never does. The arm was wired before the verb could fill it, on
    /// the bet that both accounts have one shape and the wire is append-only; the bet paid.
    pub last_turn_fodder_transfers: TransferLedger,
    /// **EVERY GOOD THAT CROSSED THIS BAND'S STORE, BY CAUSE, AS OF THIS TURN'S FRAME** — the
    /// per-turn twin of [`LaborAllocation::last_transfer_crossings`], copied on the same pass as the
    /// two ledgers above and for their reason: the accumulator resets after the capture reads it, and
    /// a recapture must not blank the rows. On the wire as `PopulationCohortState.transferCrossings`.
    pub last_turn_transfer_crossings: Vec<TransferCrossing>,
    /// This turn's signed morale delta (before clamping into `[0, 1]`). Recomputed each turn by
    /// `simulate_population`; on the client wire as `PopulationCohortState.morale_delta`, which the
    /// client renders as a rising/falling trend arrow.
    pub last_morale_delta: Scalar,
    /// The dominant *negative* driver behind `last_morale_delta` when morale fell this turn
    /// (`None` when it rose or held), so the client can name *why* — e.g. "harsh terrain".
    /// Recomputed each turn alongside `last_morale_delta`; on the client wire as
    /// `PopulationCohortState.morale_cause`.
    pub last_morale_cause: MoraleCause,
    /// The Layer-1 named morale contributors whose signed sum IS `last_morale_delta` (the wellbeing
    /// model's per-band morale breakdown — see `docs/plan_civ_wellbeing.md`). Recomputed each turn by
    /// `simulate_population`; on the client wire as `PopulationCohortState.morale_{settling,terrain,
    /// climate,unrest,culture}`.
    pub last_morale_contributions: MoraleContributions,
    /// **The kin-relay hop count the culture term was priced from this turn** — the reading off the
    /// one relay search `simulate_population` ran (`crate::belief_relay`), in the wire's encoding:
    /// `0` direct or no anchor, `n` hops of kin, `sim_schema::BELIEF_RELAY_UNREACHED` (`255`) for an
    /// anchor no chain reaches, a longer chain capped at `sim_schema::BELIEF_RELAY_MAX_HOPS`.
    /// Recomputed each turn beside `last_morale_contributions` and published as
    /// `PopulationCohortState.beliefRelayHops`, so the hop count a frame shows is the one its
    /// `moraleCulture` was priced from — not a recount on positions the turn's movement changed.
    pub last_belief_relay_hops: u8,
    /// **HOW MANY WILD PREDATOR PACKS THIS BAND'S WATCHED RING KEPT OFF THIS TURN** (#875): the
    /// distinct packs whose move `advance_herds` changed because of this band's ring - pushed out of
    /// it, a step into it refused, or a prey target inside it excluded. Reset to `0` and rewritten by
    /// the movement system every turn; `0` without scouts (no ring). Stored on the cohort so a
    /// recapture after a command republishes the same value, and it rides the checkpoint with it.
    pub predators_kept_off: u32,
    /// **The band size and ceiling the cohesion term was priced from this turn** (see
    /// [`CohesionReading`]). Recomputed each turn beside `last_morale_contributions` and published as
    /// `PopulationCohortState.cohesionHeadcount` / `cohesionCeiling`.
    pub last_cohesion: CohesionReading,
    /// **A one-off morale shock from war, waiting to land** (`>= 0`): set when the camp is taken
    /// (`war.camp_taken_morale_shock`) and per warrior lost (`war.warrior_lost_morale_shock`), spent by
    /// `simulate_population` as the `war` morale contribution on its next pass and then zeroed.
    pub pending_war_shock: Scalar,
    /// **The band's last camp battle and what it cost** (#975): `None` until a battle has been fought
    /// at this camp. Written by the battle systems every turn a round is fought, so the band page
    /// still says "6 fell at the gates (T2)" once the settled battle has left the wire.
    pub last_camp_battle: Option<LastCampBattle>,
    /// **The band's wounded and what wounds left behind** (`crate::wounds`): the wounded by turns
    /// to heal, and the people who can never fight or never work again. Wounded people stay in the
    /// working bracket (they eat); the pools staffing, labor and the muster read are
    /// `work_pool` / `fight_pool`.
    pub wounds: crate::wounds::WoundLedger,
    /// **What the band's leader was judged on this turn** (see [`LeadershipReading`]). Recomputed each
    /// turn beside `last_morale_contributions`; read by the delivery-drift system and the Telling's
    /// `leadership.*` signals, so nothing recounts the orders after the turn changed them.
    pub last_leadership: LeadershipReading,
    /// The three named fertility factors behind this turn's births — `hunger` (did we eat) ×
    /// `reserve` (is there a cushion) × `trend` (is the cushion growing or shrinking), the
    /// `birth_rate` multiplier from `docs/plan_population_growth_model.md`. The birth path's
    /// equivalent of `last_morale_contributions`: growth slows for named reasons, and this is what
    /// lets the client itemize them instead of leaving the player with only the inputs (larder,
    /// Food /turn) and the effect (population). Recomputed each turn by `simulate_population`; on the
    /// client wire as `PopulationCohortState.fertility_{hunger,reserve,trend}`. A cohort that has not
    /// yet been through a turn carries the all-zero **not-projected** default (see
    /// [`FertilityFactors`]).
    pub last_fertility_factors: FertilityFactors,
    /// Layer 2 — the share of the band that is unhappy this turn, `g(morale)` (working-weighted at
    /// the migration/grievance stage). `0` = content, `1` = fully discontented. Drives the
    /// productivity modifier stack and migration. Recomputed each turn by `simulate_population`; on
    /// the client wire as `PopulationCohortState.discontent_fraction`.
    pub discontent_fraction: Scalar,
    /// Layer 2 — the severity × duration grievance accumulator: rises with sustained discontent
    /// (faster when trapped with nowhere to migrate), decays while content. Read by independence: a cut-off group whose
    /// people-weighted grievance reaches the threshold breaks away (`systems::independence`), which
    /// resets it to zero. Accumulated
    /// by `advance_population_migration`; on the client wire as `PopulationCohortState.grievance`.
    pub grievance: Scalar,
    /// How many people emigrated **from** this band last turn via discontent-driven migration
    /// (relocated to a happier same-faction band). `0` = none. Recomputed each turn by
    /// `advance_population_migration`; on the client wire as `PopulationCohortState.last_emigrated`.
    pub last_emigrated: u32,
    /// How many people immigrated **into** this band last turn (a high-morale band is a magnet).
    /// `0` = none. Recomputed each turn by `advance_population_migration`; on the client wire as
    /// `PopulationCohortState.last_immigrated`.
    pub last_immigrated: u32,
    /// Turns this band has been simulated. Incremented each turn by `simulate_population`; on the
    /// client wire as `PopulationCohortState.age_turns`.
    pub age_turns: u32,
    pub generation: GenerationId,
    pub faction: FactionId,
    pub knowledge: Vec<KnowledgeFragment>,
    /// **The unrelated families this band descends from** — the relatedness proxy
    /// (`crate::lineage`). Founded on a starting band, partitioned by a split, and carried through
    /// the checkpoint with the rest of the cohort. A detached expedition is a clone of its home
    /// band's cohort and carries the same set: it is those same people walking somewhere. On the
    /// client wire as `PopulationCohortState.founding_lines` (the count).
    pub founding_lines: crate::lineage::FoundingLines,
    /// **This band's breeding population and the ceiling its births stop at** (issue #688,
    /// `crate::lineage::BreedingReading`). Rewritten every turn by `simulate_population`, the same
    /// per-turn telemetry idiom as [`Self::last_fertility_factors`]; on the client wire as
    /// `PopulationCohortState.breedingPopulation` / `breedingCeiling`.
    pub last_breeding: crate::lineage::BreedingReading,
    /// **The one place this band remembers as its ancestors'** — the culture morale term's anchor
    /// (`docs/plan_civilization_steps.md` §"What belief does, through seams that exist";
    /// `.claude/rules/core_sim/belief.md` → "The culture morale term"). The strongest belief tile the
    /// band has ever stood within walking reach of; `None` until it has stood within reach of any.
    /// Re-chosen each turn by `simulate_population` before morale is computed, and only ever moved
    /// to a tile holding strictly more belief than the anchor now holds.
    ///
    /// **Band state, not the registry's**: belief stays a place's, ownerless; which place a band
    /// counts as its own is a fact about the band. A tile POSITION, not an `Entity`, so the
    /// checkpoint carries it with the rest of the cohort and no restore has to remap it. A fission
    /// daughter inherits it (same people, same dead); a migrant joins its destination's anchor.
    pub belief_anchor: Option<UVec2>,
}

/// The dominant negative driver of a cohort's morale on a given turn, surfaced so the client can
/// name *why* morale (and thus population) is falling instead of reporting a vague "low morale".
/// Starvation is deliberately excluded — it is surfaced through the days-of-food path, not morale.
///
/// Snapshot wire encoding (see [`MoraleCause::as_u8`]): `0 = None, 1 = Terrain, 2 = Cold,
/// 3 = Unrest, 4 = Culture, 5 = Cohesion, 6 = Leadership`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub enum MoraleCause {
    /// Morale rose or held this turn — no dominant negative driver.
    #[default]
    None,
    /// Terrain attrition + logistics hardness dominated — the hex is harsh to live on.
    Terrain,
    /// The temperature-difference penalty dominated.
    Cold,
    /// Crisis impacts + cultural sentiment (unrest) dominated.
    Unrest,
    /// The culture term's away side dominated: the band is not tied in to its ancestors' place (its
    /// `belief_anchor`) at full strength — beyond its own walking reach and reached only weakly (or
    /// not at all) through its kin.
    Culture,
    /// The cohesion term dominated: the band itself is over its
    /// cohesion ceiling.
    Cohesion,
    /// The leadership term dominated: the band's leader is failing to deliver (falling orders, or the
    /// people going short at the meal).
    Leadership,
    /// A one-off war shock dominated: the camp was taken, or warriors were lost.
    War,
}

/// Which mortality term did most of the killing in one age bracket on one turn.
///
/// The demographic model kills through a starvation term (scaled by the food deficit and the
/// bracket's vulnerability), a uniform temperature term — which has **two independent tails**, so
/// the same fraction means [`DeathCause::Cold`] below the cold onset and [`DeathCause::Heat`] above
/// the heat one — and, for elders only, the flat `elder_mortality_rate` of simply growing old. Once a death is *reported*, the turn that
/// produced it is gone — post-turn brackets and a refilled larder cannot say what emptied them —
/// so the cause is recorded when the deaths accrue and carried on
/// [`DemographicFlowAccumulator`] until the whole-person event fires.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub enum DeathCause {
    /// The food deficit dominated (or the terms tied — a starving band is the louder reading).
    #[default]
    Hunger,
    /// The temperature term dominated on a tile **below** `cold.onset_temp`.
    Cold,
    /// The temperature term dominated on a tile **above** `heat.onset_temp`. Freezing and baking
    /// are one arithmetic term with two tails, and reporting the hot one as `Cold` would print
    /// "died of cold" over a desert. Which tail is active is decided in exactly one place —
    /// `active_temperature_tail` in `systems::population` — and carried here.
    Heat,
    /// Old age dominated — the `elder_mortality_rate` term, which only the elder bracket carries.
    /// A band with a full larder in fair weather still buries its elders, and reporting that as
    /// `Hunger` would tell the player a falsehood about their food every few turns.
    Age,
}

impl DeathCause {
    /// The `cause=` token on a `died` event's detail string. One word, lowercase, stable — the
    /// client keys off it, so it is a wire contract and not prose.
    pub fn as_str(self) -> &'static str {
        match self {
            DeathCause::Hunger => "hunger",
            DeathCause::Cold => "cold",
            DeathCause::Heat => "heat",
            DeathCause::Age => "age",
        }
    }

    /// The phrase inside "died of …" in the event's **label**, which is prose and free to read
    /// better than the token: "died of old age", not "died of age".
    pub fn label_phrase(self) -> &'static str {
        match self {
            DeathCause::Hunger => "hunger",
            DeathCause::Cold => "cold",
            DeathCause::Heat => "heat",
            DeathCause::Age => "old age",
        }
    }
}

/// The fractional carry that turns a demographic **rate** into whole-person **events**.
///
/// `births = working × fertility` is a `Scalar`: a band of thirty earns a fraction of a birth per
/// turn. Rounding that per turn either invents a birth in a band too small to have had one, or
/// reports none for the whole game. So each flow accrues here, and an event fires only when the
/// carry crosses a whole person — the remainder staying put is what makes a small band's births
/// *late* rather than *absent*.
///
/// One per band, alongside the cohort. Checkpointed with it (`sim_state::BandRecord`): the carry is
/// real state, and a rollback that dropped it would re-time every event after the restore.
#[derive(Component, Debug, Clone, Copy, Default, PartialEq, Serialize, Deserialize)]
pub struct DemographicFlowAccumulator {
    /// Fractional births not yet reported.
    pub births: Scalar,
    /// Fractional children→working transitions not yet reported.
    pub maturations: Scalar,
    /// Fractional working→elder transitions not yet reported. A bracket **move**, not a loss — the
    /// band's head-count is unchanged — but it is the other end of the same working life, and a
    /// workforce that shrinks with the feed silent about why is the same bug `maturations` exists
    /// to prevent at the young end.
    pub agings: Scalar,
    /// Fractional deaths not yet reported — **one carry for all three brackets**, so every whole
    /// person the band loses is announced exactly once however the loss was spread.
    ///
    /// Three per-bracket carries is the intuitive shape and it is wrong: each one keeps its own
    /// sub-person remainder, and **a remainder is stranded the moment its flow stops**. A cold snap
    /// that kills 0.4 of a bracket and then ends leaves 0.4 of a person carried forever, with
    /// nothing further accruing to push it over — three brackets, three permanent leaks. Pooled,
    /// any later death from any bracket pays the remainder off.
    pub deaths: Scalar,
    /// Each bracket's share of the deaths accrued **since the last crossing**. Pure labelling: the
    /// largest contributor names the row (`bracket=`) and supplies its `cause=`. Reset when a
    /// crossing reports, so the label describes the deaths that event is actually announcing.
    pub child_death_contribution: Scalar,
    pub working_death_contribution: Scalar,
    pub elder_death_contribution: Scalar,
    /// The cause recorded on the last turn that killed anyone in each bracket — read at the
    /// crossing, never re-derived afterwards.
    pub child_death_cause: DeathCause,
    pub working_death_cause: DeathCause,
    pub elder_death_cause: DeathCause,
}

impl DemographicFlowAccumulator {
    /// Add one turn's fractional `flow` to `carry` and hand back the **whole people** it now owes,
    /// leaving the remainder in place.
    ///
    /// This is the whole honesty of the model in three lines: the returned count is `floor` of the
    /// carry, and what is subtracted is exactly that count — so nothing is invented and nothing is
    /// lost, however many turns a crossing takes.
    pub fn accrue(carry: &mut Scalar, flow: Scalar) -> u32 {
        *carry += flow;
        let whole = carry.raw().div_euclid(Scalar::SCALE);
        if whole <= 0 {
            return 0;
        }
        *carry -= Scalar::from_i64(whole);
        whole as u32
    }
}

impl MoraleCause {
    /// Encode for the snapshot's `moraleCause:ubyte` field: `0=None, 1=Terrain, 2=Cold, 3=Unrest,
    /// 4=Culture, 5=Cohesion, 6=Leadership, 7=War`.
    pub fn as_u8(self) -> u8 {
        match self {
            MoraleCause::None => 0,
            MoraleCause::Terrain => 1,
            MoraleCause::Cold => 2,
            MoraleCause::Unrest => 3,
            MoraleCause::Culture => 4,
            MoraleCause::Cohesion => 5,
            MoraleCause::Leadership => 6,
            MoraleCause::War => 7,
        }
    }
}

/// Layer 1 of the Civilization Wellbeing model (`docs/plan_civ_wellbeing.md`): the named factors
/// that converge into a band's morale. Morale trends by the **signed sum** of the active
/// contributions each turn; adding a future factor (nutrition/education/technology/government/…)
/// is a new variant plus one contribution — the morale update itself never gets rewritten. The
/// contribution set *is* the per-band morale breakdown the client can itemize.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MoraleFactor {
    /// Base settling growth (`+population_growth_rate`) — always non-negative.
    Settling,
    /// Terrain attrition + logistics hardness drain (≤ 0).
    Terrain,
    /// Temperature-vs-tolerance climate drain (≤ 0).
    Climate,
    /// Crisis impacts + cultural sentiment (signed).
    Unrest,
    /// Near (`+`) or far (`−`) from the band's ancestors — its `belief_anchor` (signed).
    Culture,
    /// The band is too big to hold together: its own size over its cohesion ceiling
    /// (≤ 0).
    Cohesion,
    /// The band's leader delivers (`+`) or fails to (`−`) — signed.
    Leadership,
    /// A camp taken or warriors lost in a battle (`<= 0`; `combat_config.json` -> `war`).
    War,
    /// The band stands on fresh-watered ground (`>= 0`; never a cause, causes are negative).
    FreshWater,
}

/// The Phase-1 named morale contributions for a cohort this turn (each signed; their sum IS
/// `last_morale_delta`). A fixed struct rather than a `Vec` to stay allocation-free; a future
/// factor adds a field + a `MoraleFactor` variant. Surfaced in the snapshot so the client can
/// itemize *why* morale is moving.
#[derive(Debug, Clone, Copy, Default, Serialize, Deserialize)]
pub struct MoraleContributions {
    /// `+population_growth_rate` (base settling growth).
    pub settling: Scalar,
    /// `−terrain pressure` (≤ 0).
    pub terrain: Scalar,
    /// `−climate/cold pressure` (≤ 0).
    pub climate: Scalar,
    /// crisis impacts + cultural sentiment bias (signed).
    pub unrest: Scalar,
    /// near / far from the ancestors: `s × (r × near_bonus − (1 − r) × away_drag)` for the band's
    /// `belief_anchor`, `r` its kin-relay strength — `1` within its own walking reach
    /// (`+near_bonus × s`), `relay_per_hop ^ n` tied in through `n` bands of kin, `0` unreached
    /// (`−away_drag × s`); `0` with no anchor (signed; `wellbeing_config.json` → `culture`).
    pub culture: Scalar,
    /// cohesion: `−drag × max(0, size − ceiling) / ceiling` for the band's own size
    /// (≤ 0; `wellbeing_config.json` → `cohesion`). Another band on the same tile does not count.
    pub cohesion: Scalar,
    /// leadership: the band judges its leader by what he delivers — `+popularity` per met order,
    /// `−strain × patience` per falling order and for going short at the meal; `0` with no leader
    /// (signed; `wellbeing_config.json` → `leadership`, `.claude/rules/core_sim/leadership.md`).
    pub leadership: Scalar,
    /// war: the one-off shock of a camp taken (`war.camp_taken_morale_shock`) and of warriors lost
    /// (`war.warrior_lost_morale_shock` each), `<= 0`; the reason a client tooltip shows is
    /// "The camp was taken" / "Warriors were lost".
    pub war: Scalar,
    /// fresh water: `+fresh_water_morale_bonus` while the band's current tile is fresh-watered
    /// (`forage::tile_is_fresh_watered`), else `0` (>= 0; `turn_pipeline_config.json` -> `population`).
    pub fresh_water: Scalar,
}

/// **The head-count and ceiling a band's cohesion term was priced from** — the band's
/// opening head-count and its cohesion ceiling, each rounded to whole people. Parked on the cohort
/// (`last_cohesion`) beside `last_morale_contributions` and published as
/// `PopulationCohortState.cohesionHeadcount` / `cohesionCeiling`, so the frame says what was priced and
/// never recounts on positions the turn's movement changed. `0 / 0` is the not-priced default (a
/// party, a fresh splinter, a cohort no turn has run).
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct CohesionReading {
    /// The band's head-count at the turn's opening (before the turn's births and deaths), rounded once.
    pub headcount: u32,
    /// The band's cohesion ceiling, in whole people.
    pub ceiling: u32,
}

/// **What a band's leader was judged on this turn** (`.claude/rules/core_sim/leadership.md` → "The
/// band judges its leader by what he delivers"): how many of the band's orders were met and how many
/// were falling, and whether its people went short at the meal. All zero / false for a band with no
/// leader.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct LeadershipReading {
    /// Orders whose stock stood at or above their target.
    pub met_orders: u32,
    /// Orders below their target whose take was below their draw.
    pub falling_orders: u32,
    /// The people went short at this turn's meal (the starvation deficit was above zero).
    pub hungry: bool,
}

/// The three named fertility factors behind a cohort's births this turn — the `birth_rate`
/// multiplier `hunger × reserve × trend` (`docs/plan_population_growth_model.md`). It lives here
/// beside [`MoraleContributions`] and for the same reason: growth, like morale, moves for named
/// reasons, and a fixed allocation-free struct makes a future driver one more field rather than a
/// rewrite of the birth path. Surfaced in the snapshot so the client can itemize *why* growth is
/// slow.
///
/// **`Default` is all-zero, and that is the NOT-PROJECTED sentinel** — what a cohort carries until
/// its first `simulate_population` tick writes a real reading.
/// It is unambiguous because a *computed* set can never carry `reserve == 0`: `reserve` is
/// `1 + bonus × ramp` with both terms ≥ 0, so it is ≥ 1 by construction. `hunger` and `trend` both
/// legitimately reach 0 (an empty larder, a `deficit_penalty` of 1.0), so neither could serve.
#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize, Deserialize)]
pub struct FertilityFactors {
    /// **Gate** — did the band eat this turn (`consumed / demand`).
    pub hunger: Scalar,
    /// **Stock** — how deep is the larder.
    pub reserve: Scalar,
    /// **Flow** — is the larder growing or shrinking.
    pub trend: Scalar,
    /// **Lines** — the share of the would-be births the band's breeding population still has room
    /// for under its inbreeding ceiling (issue #688, `crate::lineage`). `1` with headroom to spare,
    /// `0` at or above the ceiling, between where the room is short of the births.
    pub ceiling: Scalar,
}

impl FertilityFactors {
    /// The `birth_rate` multiplier: the product of the four factors.
    ///
    /// `hunger` and `ceiling` can reach 0 — the two gates: an empty larder, and a breeding
    /// population at its ceiling, each yield zero births. `reserve` and `trend` are modifiers
    /// bracketing 1.0 (`[1, 1.5]` and `[0.25, 1.25]` at shipped defaults), so neither can zero the
    /// product alone and the stack needs no floor lever; how far a collapsed income may damp growth
    /// is `trend.deficit_penalty`'s job.
    pub fn multiplier(&self) -> Scalar {
        self.food_multiplier() * self.ceiling
    }

    /// The three food factors' product, `hunger × reserve × trend` — the multiplier before the
    /// ceiling. The would-be births the ceiling is sized against are priced on this.
    pub fn food_multiplier(&self) -> Scalar {
        self.hunger * self.reserve * self.trend
    }
}

impl MoraleContributions {
    /// The active contributions as `(factor, signed value)` pairs — the itemized breakdown the
    /// client can render and the single source both `total` and cause attribution iterate. Ordered
    /// by the tie-break priority (Terrain ≥ Climate ≥ Unrest ≥ Culture ≥ Cohesion ≥ Leadership) so the dominant-cause scan
    /// is a stable first-max.
    pub fn contributions(&self) -> [(MoraleFactor, Scalar); 9] {
        [
            (MoraleFactor::Terrain, self.terrain),
            (MoraleFactor::Climate, self.climate),
            (MoraleFactor::Unrest, self.unrest),
            (MoraleFactor::Culture, self.culture),
            (MoraleFactor::Cohesion, self.cohesion),
            (MoraleFactor::Leadership, self.leadership),
            (MoraleFactor::War, self.war),
            (MoraleFactor::FreshWater, self.fresh_water),
            (MoraleFactor::Settling, self.settling),
        ]
    }

    /// The signed morale delta this turn — the sum of every contribution.
    pub fn total(&self) -> Scalar {
        self.contributions()
            .iter()
            .fold(scalar_zero(), |acc, (_, value)| acc + *value)
    }

    /// The dominant *negative* contributor as a [`MoraleCause`] (the "why morale fell" label). The
    /// most-negative labeled contribution wins; `Settling` is base growth (never a negative cause),
    /// and ties resolve by `contributions()` order (Terrain ≥ Climate ≥ Unrest ≥ Culture ≥ Cohesion ≥ Leadership).
    pub fn dominant_negative_cause(&self) -> MoraleCause {
        let mut best: Option<(MoraleFactor, Scalar)> = None;
        for (factor, value) in self.contributions() {
            if matches!(factor, MoraleFactor::Settling) || value >= scalar_zero() {
                continue;
            }
            if best.is_none_or(|(_, worst)| value < worst) {
                best = Some((factor, value));
            }
        }
        match best {
            Some((MoraleFactor::Terrain, _)) => MoraleCause::Terrain,
            Some((MoraleFactor::Climate, _)) => MoraleCause::Cold,
            Some((MoraleFactor::Unrest, _)) => MoraleCause::Unrest,
            Some((MoraleFactor::Culture, _)) => MoraleCause::Culture,
            Some((MoraleFactor::Cohesion, _)) => MoraleCause::Cohesion,
            Some((MoraleFactor::Leadership, _)) => MoraleCause::Leadership,
            Some((MoraleFactor::War, _)) => MoraleCause::War,
            _ => MoraleCause::None,
        }
    }
}

impl PopulationCohort {
    /// Fixed-point sum of the three age brackets (the authoritative head-count; `size` is its
    /// rounded `u32` cache).
    pub fn total(&self) -> Scalar {
        self.children + self.working + self.elders
    }

    /// Split a head-count into the three brackets by the configured fractions and resync `size`.
    /// Used when spawning a fresh cohort (rehydration restores exact brackets from the snapshot).
    pub fn set_brackets_from_size(&mut self, size: u32, children: f32, working: f32, elders: f32) {
        let total = Scalar::from_u32(size);
        self.children = total * scalar_from_f32(children);
        self.working = total * scalar_from_f32(working);
        self.elders = total * scalar_from_f32(elders);
        self.size = self.total().to_u32();
    }

    /// Recompute the `size` cache from the current brackets.
    pub fn sync_size(&mut self) {
        self.size = self.total().to_u32();
    }

    /// **Remove combat dead from the working-age bracket** (Predators Phase 0 — the new casualty
    /// mortality path, `docs/plan_predators.md`). Hunters and warriors are working-age, so a dangerous
    /// hunt's `killed` come out of `working` (floored at 0), and `size` is resynced. This is the
    /// `death_fraction` seam's combat twin — a net-new way people die, beside starvation, cold and
    /// elder mortality. Casualties are working-age only in Phase 0.
    ///
    /// Returns the people **actually** removed — `killed` floored at the working-age bracket that
    /// was there — so a caller crediting the dead elsewhere (belief on the place, `crate::belief`)
    /// counts the dead the band lost rather than the casualties the fight asked for.
    pub fn apply_combat_casualties(&mut self, killed: Scalar) -> Scalar {
        if killed <= scalar_zero() {
            return scalar_zero();
        }
        let before = self.working;
        self.working = (self.working - killed).max(scalar_zero());
        self.sync_size();
        before - self.working
    }
}

/// Power node metadata bound to a tile entity.
#[derive(Component, Debug, Clone, Serialize, Deserialize)]
pub struct PowerNode {
    pub id: PowerNodeId,
    pub base_generation: Scalar,
    pub base_demand: Scalar,
    pub generation: Scalar,
    pub demand: Scalar,
    pub efficiency: Scalar,
    pub storage_capacity: Scalar,
    pub storage_level: Scalar,
    pub stability: Scalar,
    pub surplus: Scalar,
    pub deficit: Scalar,
    pub incident_count: u32,
}

/// Marks a starting population cohort spawned from a scenario profile.
#[derive(Component, Debug, Clone, Serialize, Deserialize)]
pub struct StartingUnit {
    pub kind: String,
    pub tags: Vec<String>,
}

impl StartingUnit {
    pub fn new(kind: String, tags: Vec<String>) -> Self {
        Self { kind, tags }
    }
}

/// Positive marker for a **real** band — one that participates in the population/settlement arc
/// (demographics, migration, sedentarization, startup seeding, supply networks, default-band
/// command pickers). Attached to every band spawned by worldgen. A detached [`Expedition`]
/// deliberately **lacks** this marker, so it is excluded from those systems *by construction* — the
/// safe default survives new systems added to the settlement arc.
///
/// **It is a membership switch, not a label.** Gaining it puts a band into every one of those
/// systems at once, which is what makes band fission cheap: `split_band` divides a resident band in
/// two on the tile it stands on, and the half that leaves is spawned carrying this marker from its
/// first turn ([`crate::systems::split_band_from_parent`], `docs/plan_band_fission.md`). The other
/// two places it is inserted are worldgen and checkpoint restore.
#[derive(Component, Debug, Clone, Copy, Default)]
pub struct ResidentBand;

/// A band's durable identity, stable across a checkpoint restore.
///
/// **`Entity` is not an identity.** Restoring a checkpoint despawns and respawns every cohort, and
/// bevy hands back a fresh generation, so `Entity::to_bits()` names a different band before and
/// after — which is why anything that stored one (an expedition's `home_band`, the visibility
/// sweep tracker's previous positions) could not survive a rollback. Every other durable thing in
/// the sim already has an id of its own — [`PowerNodeId`], `InfluentialId`, `GreatDiscoveryId` —
/// and a band is the one that did not.
///
/// Bands are the only entity class with **no natural key**: tiles are `(x, y)`, logistics links are
/// their endpoint pair, power nodes are `y * width + x`, but a band splits, merges, migrates and
/// dies, and several can stand on one hex. So the id is explicit and allocated from
/// [`crate::resources::BandIdAllocator`], which is itself checkpoint state — restoring the counter
/// is what stops a replay from re-issuing an id that is already in use.
///
/// It is also the key a band's **culture layer** is filed under
/// (`CultureOwner::from_band`) — which only works because the id survives a restore; an entity-bit
/// key would orphan every band's culture on a rollback, exactly as it did for tiles.
#[derive(
    Component, Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize,
)]
pub struct BandId(pub u64);

/// A band's **name** — the words a player calls it by, minted once at founding and never derived.
///
/// **It is IDENTITY, not presentation.** Nothing about the name is a function of where the band
/// sits in a list, which is exactly the property the client could not supply for itself: two
/// screens counting different rows (one filtered to resident bands, one over the raw wire array)
/// named the same band differently, and a band dying renumbered every band after it. A name minted
/// at founding cannot move when somebody else dies.
///
/// Minted from [`crate::resources::BandNameAllocator`] at the two places a band is **founded** —
/// worldgen and a fission splinter — and **inherited** at the two places a band is *detached*: an
/// expedition party is the same people as its home band walking somewhere, so it carries the home
/// band's name rather than consuming a name slot of its own.
///
/// **It sits beside [`BandId`] rather than on [`PopulationCohort`] deliberately.** Identity
/// components live together, and the cohort is a hot struct cloned per checkpoint capture and per
/// expedition spawn — it does not need a heap allocation added to it.
#[derive(Component, Debug, Clone, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct BandName(pub String);

/// **What a shipment is on offer as** — the one thing a `send_trade_expedition` order says beyond
/// what it carries (`docs/plan_early_diplomacy.md` §1).
///
/// A shipment is an offer. The receiving people's **standing answer** resolves it the turn the party
/// arrives (a gift to one's own people, with that people's standing answer on); every offer no
/// standing answer covers becomes a pending [`crate::dealings::Dealing`] the receiver answers.
/// Which of the two a shipment is does not depend on this enum alone: [`Self::Gift`] to another
/// people is pending too, and the standing answer is what [`crate::dealings::standing_answer_covers`]
/// reads.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub enum ShipmentTerms {
    /// Asks nothing back. The default — the shipment verb's behaviour before offers existed.
    #[default]
    Gift,
    /// Always pending: the receiver names the return, or refuses.
    Offer,
    /// **Both legs were agreed before the party left** (stage 4, `docs/plan_early_diplomacy.md` §1):
    /// the cargo is the sender's agreed give and `agreed_return` is what the receiver pays. It is
    /// never pending — the exchange settles the turn the party arrives
    /// (`systems::expeditions`' `Arrived` arm), or fails there if the receiver no longer holds the
    /// return. Set at launch, by an accepted proposal or counter.
    Agreed {
        agreed_return: crate::dealings::GoodsLines,
        /// The proposal or counter this trade came from — the id its settlement's feed lines name.
        dealing: crate::dealings::DealingId,
    },
    /// **An envoy's errand** (`docs/plan_early_diplomacy.md` §3): the party carries no cargo, only
    /// the terms it will post as a treaty proposal on arrival. `outcome` is the answer, set when the
    /// receiving people answers; the envoy's own people learn it when the party folds home and not
    /// before.
    Envoy {
        proposed: crate::treaties::TreatyTerms,
        outcome: Option<crate::treaties::EnvoyOutcome>,
    },
    /// **The receiver accepted, and what the party carries now is the receiver's return.** Set by
    /// the answer, never at launch. It exists so the fold-back books the cargo as the exchange's
    /// return ([`TransferCause::ExchangeIn`]) rather than as a shipment that never arrived
    /// ([`TransferCause::ShipmentReturned`]).
    Returned,
}

/// What an expedition was sent to do: `Scout` (explore + report the map), `Deny` (erase a herd) or
/// `Trade` (carry a shipment to another band) — three verbs on one traveling-party system. A far
/// *hunt* is not a mission: it is a work party (`crate::work_party`), posted by a band's own labour.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub enum ExpeditionMission {
    /// **A drafted unit sent against another band** (`.claude/rules/core_sim/battles.md` -> "War
    /// between peoples"): the party IS the unit. `advance_war` steers it, and
    /// `advance_expeditions` only folds it back once it is `Returning`.
    Attack {
        /// What it marches on: a band by durable id, or a sighted army it chases.
        target: crate::army::MarchTarget,
        /// The unit that is away (`army::OrderOfBattle`), the key a unit's party is found by.
        unit: crate::army::UnitId,
        /// The target's name as the sender knew it at launch, carried for `destination_name`'s reason.
        target_name: String,
    },
    /// Explore toward a target and report the map + any Wondrous Sites it uncovers.
    Scout,
    /// **Erase the herd `fauna_id`** — the denial raid (`docs/plan_denial_raid.md` §1). The party
    /// works the herd until it is past the point of no return
    /// ([`crate::fauna::herd_past_recovery`]) and then walks away. `fauna_id` keys
    /// `HerdRegistry::find`.
    ///
    /// **It carries no floor and no rate, and that is the whole reason it is a mission** rather than
    /// a number on the assign dialog. There is nothing to tune: you choose a herd and a party size.
    /// [`Self::raid_orders`] reports [`STRIP_IT_BARE`] for it — the escapement ceiling is the herd's
    /// whole standing stock — and `floor` never appears in its command text or its UI.
    ///
    /// **It never stops engaging** ([`crate::fauna::EngagementStop::Never`]): a full pack does not
    /// end the slaughter. `carried` is still bounded by the pack, so the raid banks whatever it can
    /// haul on the way home — a rounding error against what it killed, which is the point
    /// ([`crate::fauna::AnimalTake`] models kill ≠ carry).
    ///
    /// **No target faction** (§2). Denial is aimed at a herd, not at a player.
    Deny {
        fauna_id: String,
        /// **The quarry's species display name, resolved ONCE at launch** — what the client names
        /// this party's target on screen (`Red Deer`), never the `fauna_id` beside it.
        ///
        /// **It is carried rather than looked up because the herd is the one thing a party outlives**
        /// (issue #378). Herd telemetry is fog-filtered to tiles the viewer can see *right now* and
        /// pruned at local extinction, and a detached party is deliberately **not** a vision source
        /// ([`crate::visibility_systems::calculate_visibility`], `Without<Expedition>`) — so a
        /// party's own quarry routinely leaves the published herd list while the party is still bound
        /// to it. A denial raid's whole purpose is to drive the herd past recovery, so its target is
        /// pruned from the herd list by the raid succeeding.
        ///
        /// **Launch is the moment the name is reliable**: the herd is in [`crate::fauna::HerdRegistry`]
        /// by construction there (the command resolved it to forecast the raid), and it can never be
        /// again once the herd is gone.
        target_species: String,
    },
    /// **Carry a shipment to another band** — the first rider on the connection primitive
    /// (`docs/plan_contact_and_logistics.md` §Q5, arc #527, slice #517).
    ///
    /// **A shipment is a party that walks it.** There is deliberately no persistent link component
    /// underneath: what maintains a link is a *route*, the route ladder holds that state, and
    /// building link state before any route exists to hold it would be inventing the ladder's model
    /// in advance. So the rider is an expedition verb, and the cargo is [`Expedition::cargo`].
    ///
    /// **It is one-way.** The party carries goods out, deposits them, and walks home empty; a priced
    /// return flow is a later slice, not an omission here.
    ///
    /// **There is no same-faction branch anywhere it is read.** Faction is a property of the
    /// endpoint (`.claude/rules/core_sim/connections.md`), so a shipment to another people works by
    /// construction rather than by a clause. The destination's faction rides here only as half of
    /// the shipment's ledger identity — see [`Self::consignee`].
    Trade {
        /// **The destination band's durable id** — the key, never rendered. A [`BandId`] rather than
        /// an `Entity` for the reason every other durable handle in this file is one: the band
        /// outlives any entity index, and the party must still name it after a rollback.
        destination_band: BandId,
        /// **The destination's faction, fixed at launch** — the other half of the
        /// [`TransferCounterparty`] the launch's `ShipmentOut` names. Carried rather than re-read
        /// because the cargo can come home *because* the destination is gone
        /// ([`TransferCause::ShipmentReturned`]), and a dead band has no component left to read it
        /// off. **Never branched on.**
        destination_faction: FactionId,
        /// **The destination's display name, resolved ONCE at launch — and EMPTY today, because
        /// bands have no names in this game.**
        ///
        /// The field exists for the reason [`ExpeditionMission::Deny::target_species`] does: the
        /// party outlives its target's presence in the viewer's world, so a name that can only be
        /// resolved at launch has to be *carried*. The moment a second faction lands (#513) a
        /// foreign band's name must come from here, because the client has no roster to resolve one
        /// from.
        ///
        /// **It is empty rather than guessed.** It was briefly filled from `StartingUnit.kind`,
        /// which is the unit *archetype* (`"BandForager"`) and not a name at all: every band in the
        /// game published the same string, and it disagreed with the positional label
        /// ("Band 2") the rest of the HUD uses for the same band. Empty means **"no name"** — the
        /// same *"empty is no row, never a zero"* contract this arc's material readouts use — and a
        /// client falls back to whatever it calls that band everywhere else. Inventing a naming
        /// scheme to fill it is a separate piece of design, not a field default.
        destination_name: String,
        /// **What the cargo is on offer as** — see [`ShipmentTerms`]. Fixed at launch (`Returned`
        /// is the one value the party itself moves to, when its receiver accepts an offer and the
        /// cargo aboard becomes the receiver's return).
        terms: ShipmentTerms,
    },
    /// **Post part of a band at another band it holds a live tie with** — a stationed party
    /// (`docs/plan_contact_and_logistics.md` "Settled by #774", `.claude/rules/core_sim/expeditions.md`
    /// → "A stationed party").
    ///
    /// The party walks to the host, **stays and follows it** ([`ExpeditionPhase::Stationed`]), keeps
    /// the home band's tie toward the host alive for as long as it stays, and sends what it sees home
    /// as reports that land a runner's walk behind ([`Expedition::station_reports`]). It carries no
    /// larder: the home band's ordinary consumption feeds it.
    ///
    /// Like [`Self::Trade`], **it names its host by [`BandId`]** and follows that id (fission keeps the
    /// id with one half), and **the only faction comparison on its path** is
    /// [`crate::resources::FactionHospitality::admits`].
    Station {
        /// The host band's durable id — the key, never rendered.
        host_band: BandId,
        /// The host's display name, resolved ONCE at launch off its [`BandName`] (empty when the band
        /// carries none). Carried for [`ExpeditionMission::Trade::destination_name`]'s reason: the
        /// party outlives the host's presence in the viewer's world.
        host_name: String,
    },
}

/// **The orders a party works a herd under** — [`ExpeditionMission::Deny`]'s, resolved once so the
/// `Hunting` phase arm reads the raid's terms as data rather than re-matching the mission.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct RaidOrders<'a> {
    /// The herd the party named — keys `HerdRegistry::find`.
    pub fauna_id: &'a str,
    /// Where the raid stops, as a fraction of `K`. [`STRIP_IT_BARE`] for a denial raid.
    pub floor: f32,
    /// **The one line that differs** — whether a full pack stops the party engaging.
    pub stop: crate::fauna::EngagementStop,
}

impl ExpeditionMission {
    /// Stable wire/snapshot key for the mission (client discriminator).
    pub fn as_str(&self) -> &'static str {
        match self {
            ExpeditionMission::Attack { .. } => "attack",
            ExpeditionMission::Scout => "scout",
            ExpeditionMission::Deny { .. } => "deny",
            ExpeditionMission::Trade {
                terms: ShipmentTerms::Envoy { .. },
                ..
            } => "envoy",
            ExpeditionMission::Trade { .. } => "trade",
            ExpeditionMission::Station { .. } => "station",
        }
    }

    /// **What kind of party this is, as the player calls it** — *"scouting"* in *"Your scouting
    /// party has left your control."* A denial raid is a *raiding* party: it is not out to hunt.
    pub fn party_noun(&self) -> &'static str {
        match self {
            ExpeditionMission::Attack { .. } => "marching",
            ExpeditionMission::Scout => "scouting",
            ExpeditionMission::Deny { .. } => "raiding",
            ExpeditionMission::Trade {
                terms: ShipmentTerms::Envoy { .. },
                ..
            } => "diplomatic",
            ExpeditionMission::Trade { .. } => "trading",
            ExpeditionMission::Station { .. } => "stationed",
        }
    }

    /// Parse a mission from its wire keys (snapshot restore). `"deny"` reconstructs
    /// `Deny { fauna_id, target_species }` from the two strings alone — it carries no number;
    /// `"trade"` reconstructs `Trade { destination_band, destination_faction,
    /// destination_name }` from the destination triple, which shares nothing with the herd pair (a
    /// shipment names a *people*); anything else is `Scout`.
    pub fn from_wire(
        kind: &str,
        target_herd: &str,
        target_species: &str,
        destination_band: u64,
        destination_faction: u32,
        destination_name: &str,
    ) -> Self {
        match kind {
            "deny" => ExpeditionMission::Deny {
                fauna_id: target_herd.to_string(),
                target_species: target_species.to_string(),
            },
            "trade" => ExpeditionMission::Trade {
                destination_band: BandId(destination_band),
                destination_faction: FactionId(destination_faction),
                destination_name: destination_name.to_string(),
                terms: ShipmentTerms::default(),
            },
            "station" => ExpeditionMission::Station {
                host_band: BandId(destination_band),
                host_name: destination_name.to_string(),
            },
            _ => ExpeditionMission::Scout,
        }
    }

    /// **The band a shipment is bound for**, for the one mission that names one — `None` for every
    /// other verb. The key the command addresses and the connection gate is keyed on; its display
    /// twin is [`Self::destination_display`].
    pub fn destination_band(&self) -> Option<BandId> {
        match self {
            ExpeditionMission::Trade {
                destination_band, ..
            } => Some(*destination_band),
            _ => None,
        }
    }

    /// **What a shipment is on offer as**, for the one mission that carries goods to another band
    /// — `None` for every other verb.
    pub fn shipment_terms(&self) -> Option<&ShipmentTerms> {
        match self {
            ExpeditionMission::Trade { terms, .. } => Some(terms),
            _ => None,
        }
    }

    /// **The cause the cargo books under when it comes home** — a return the receiver paid
    /// ([`TransferCause::ExchangeIn`]) or a shipment that never landed
    /// ([`TransferCause::ShipmentReturned`]). The one place the two are told apart, so the
    /// fold-back's two sites cannot disagree.
    pub fn returning_cargo_cause(&self) -> TransferCause {
        match self.shipment_terms() {
            Some(ShipmentTerms::Returned) => TransferCause::ExchangeIn,
            _ => TransferCause::ShipmentReturned,
        }
    }

    /// **Who a shipment's cargo is addressed to** — the [`TransferCounterparty`] its launch books
    /// `ShipmentOut` against and an undelivered homecoming books `ShipmentReturned` against, read
    /// from this one place so the two rows cannot name different bands. `None` for every other verb.
    pub fn consignee(&self) -> Option<TransferCounterparty> {
        match self {
            ExpeditionMission::Trade {
                destination_band,
                destination_faction,
                ..
            } => Some(TransferCounterparty {
                band: *destination_band,
                faction: *destination_faction,
            }),
            _ => None,
        }
    }

    /// **The destination's name as it will be PUBLISHED** — [`Self::destination_band`]'s display
    /// twin, and empty when there is none. `""` for every non-`Trade` mission.
    ///
    /// **This is what crosses the wire, and it is deliberately not
    /// [`Self::destination_display`].** The display form falls back to the band's raw id so the
    /// sim's own event feed always has *something* to print; a wire field must not, because the
    /// client already has a label for a band and an id-shaped string would fight it. Empty means
    /// "no name", and the client uses whatever it calls that band everywhere else.
    pub fn destination_name(&self) -> &str {
        match self {
            ExpeditionMission::Trade {
                destination_name, ..
            } => destination_name,
            _ => "",
        }
    }

    /// **The band a stationed party is posted at**, for the one mission that names one — `None`
    /// for every other verb. Deliberately NOT folded into [`Self::destination_band`]: that one is a
    /// shipment's, and the trade arm's guards and its consignee read it.
    pub fn host_band(&self) -> Option<BandId> {
        match self {
            ExpeditionMission::Station { host_band, .. } => Some(*host_band),
            _ => None,
        }
    }

    /// **The band this party is bound for, whichever verb sent it** — a shipment's destination or a
    /// post's host. What the wire's `expeditionDestinationBand` publishes.
    pub fn bound_for_band(&self) -> Option<BandId> {
        self.destination_band().or_else(|| self.host_band())
    }

    /// The display name of [`Self::bound_for_band`] as it is PUBLISHED: the destination's name for a
    /// shipment, the host's for a post, `""` for everything else (and for a band with no name — the
    /// same *"empty is no name"* contract as [`Self::destination_name`]).
    pub fn bound_for_name(&self) -> &str {
        match self {
            ExpeditionMission::Station { host_name, .. } => host_name,
            _ => self.destination_name(),
        }
    }

    /// The host's name for the sim's OWN feed prose: the name when there is one, `band <id>`
    /// otherwise. Empty for every other mission. Never published — see [`Self::destination_display`].
    pub fn host_display(&self) -> String {
        match self {
            ExpeditionMission::Station {
                host_band,
                host_name,
            } => {
                if host_name.is_empty() {
                    format!("band {}", host_band.0)
                } else {
                    host_name.clone()
                }
            }
            _ => String::new(),
        }
    }

    /// **The string the SIM'S OWN EVENT FEED prints for a shipment's destination** — the name when
    /// there is one, the band's id as a last resort, exactly as [`Self::target_display`] falls back
    /// for a quarry. Empty for every non-`Trade` mission.
    ///
    /// **The id tier is the normal path today**, not an edge case: bands have no names, so every
    /// live shipment prints `band <id>`. That is the honest floor for a line the sim has to be able
    /// to write on its own — and the `detail` token beside it carries `destination=<id>`, so a
    /// client that would rather print its own label for that band has the key to do it with.
    /// **Never published**: the wire takes [`Self::destination_name`].
    pub fn destination_display(&self) -> String {
        match self {
            ExpeditionMission::Trade {
                destination_band,
                destination_name,
                ..
            } => {
                if destination_name.is_empty() {
                    format!("band {}", destination_band.0)
                } else {
                    destination_name.clone()
                }
            }
            _ => String::new(),
        }
    }

    /// The target herd id for a `Deny` mission (empty otherwise) — the snapshot
    /// `expeditionTargetHerd`.
    pub fn target_herd(&self) -> &str {
        match self {
            ExpeditionMission::Deny { fauna_id, .. } => fauna_id,
            ExpeditionMission::Scout
            | ExpeditionMission::Attack { .. }
            | ExpeditionMission::Trade { .. }
            | ExpeditionMission::Station { .. } => "",
        }
    }

    /// The target herd's species display name for a `Deny` mission (empty otherwise) — the
    /// snapshot `expeditionTargetSpecies`. **This is the name the client renders**; `target_herd` is
    /// the key it addresses commands by, and the two are not interchangeable.
    ///
    /// Empty is possible and means only "launched against a herd the registry could not resolve" —
    /// the client keeps its own herd-list join for that, so an empty string here costs nothing that
    /// was not already missing.
    pub fn target_species(&self) -> &str {
        match self {
            ExpeditionMission::Deny { target_species, .. } => target_species,
            ExpeditionMission::Scout
            | ExpeditionMission::Attack { .. }
            | ExpeditionMission::Trade { .. }
            | ExpeditionMission::Station { .. } => "",
        }
    }

    /// **The string a player is shown for this mission's quarry** — [`Self::target_species`] when it
    /// resolved, else [`Self::target_herd`]. Every player-facing line about the target goes through
    /// here (the sim's own event-feed prose included), so no call site re-implements the fallback and
    /// none of them can reach for the raw id by accident.
    ///
    /// **The id tier is a last resort, not a normal path.** A launch resolves the species name from
    /// [`crate::fauna::HerdRegistry`] before it builds the mission (`outfit_raiding_party`), so every
    /// real party carries one; what falls through to the key is a mission hand-built without it — a
    /// test fixture, or a snapshot restored from a frame that carried no species. That mirrors the
    /// client's own last tier, which renders the id when neither the mission's name nor its herd-list
    /// join has anything to show.
    pub fn target_display(&self) -> &str {
        let species = self.target_species();
        if species.is_empty() {
            self.target_herd()
        } else {
            species
        }
    }

    /// **The orders a party works a herd under**, for the one mission that works one — `None` for a
    /// `Scout` or a `Trade`, which raid nothing.
    ///
    /// **A denial raid's floor is [`STRIP_IT_BARE`]** (`docs/plan_denial_raid.md` §1) — its ceiling
    /// is the herd's whole standing stock, and it carries no floor of its own. It is a *derived*
    /// number, never a lever. **And it never stops engaging**: a full pack does not end the
    /// slaughter ([`crate::fauna::EngagementStop::Never`]).
    pub fn raid_orders(&self) -> Option<RaidOrders<'_>> {
        match self {
            ExpeditionMission::Deny { fauna_id, .. } => Some(RaidOrders {
                fauna_id,
                floor: STRIP_IT_BARE,
                stop: crate::fauna::EngagementStop::Never,
            }),
            ExpeditionMission::Scout
            | ExpeditionMission::Attack { .. }
            | ExpeditionMission::Trade { .. }
            | ExpeditionMission::Station { .. } => None,
        }
    }

    /// **Does the home band feed this party out of its own larder?** A stationed party carries no
    /// larder of its own — its rations are part of the home band's ordinary consumption from launch
    /// until fold-back (`.claude/rules/core_sim/work-party.md` → "The home band feeds its party").
    pub fn fed_by_home_band(&self) -> bool {
        matches!(self, ExpeditionMission::Station { .. })
    }
}

/// The expedition's lifecycle phase. Scout: `Outbound` toward a target; `AwaitingOrders` parked at
/// the target (the decision point — chain a `move_band` waypoint or `recall_expedition`). Denial raid:
/// `Hunting` (chase the herd + work it). Shared: `Returning` chasing the home band's live tile to fold
/// back on recall or completion.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum ExpeditionPhase {
    Outbound,
    AwaitingOrders,
    Returning,
    Hunting,
    /// **A stationed party standing at its host** ([`ExpeditionMission::Station`]) — it stays, follows
    /// the host's live tile every turn. It credits the home band's tie
    /// only through the reports it sends home: the tie rises when a `StationReport` lands, never
    /// while the party merely stands there (`.claude/rules/core_sim/connections.md`, "There is no
    /// live credit"). Genuinely new state: no other phase both stays and moves.
    Stationed,
}

impl ExpeditionPhase {
    /// Stable wire/snapshot key for the phase (client marker state discriminator).
    pub fn as_str(&self) -> &'static str {
        match self {
            ExpeditionPhase::Outbound => "outbound",
            ExpeditionPhase::AwaitingOrders => "awaiting",
            ExpeditionPhase::Returning => "returning",
            ExpeditionPhase::Hunting => "hunting",
            ExpeditionPhase::Stationed => "stationed",
        }
    }

    /// Parse a phase from its wire key (snapshot restore). Unknown keys default to `Outbound`.
    pub fn from_wire(s: &str) -> Self {
        match s {
            "awaiting" => ExpeditionPhase::AwaitingOrders,
            "returning" => ExpeditionPhase::Returning,
            "hunting" => ExpeditionPhase::Hunting,
            "stationed" => ExpeditionPhase::Stationed,
            _ => ExpeditionPhase::Outbound,
        }
    }
}

/// **One report a stationed party has sent home and not yet landed** — everything its observe pass
/// found on one turn, bundled and carried by a runner who is walking it home
/// (`.claude/rules/core_sim/connections.md` → "A stationed party's reports").
///
/// The tiles and sightings carry their OBSERVED turn (a [`Sighting`](crate::connections::Sighting) stamps it), so landing the report
/// late never rewrites when something was seen: the home ledger's clock 1 reads the observation turn
/// and clocks 2 and 3 read the turn the report landed.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct StationReport {
    /// The first turn this report lands on: dispatch turn + the runner's walk (`0` inside the
    /// effective comm range, where it lands the turn it leaves).
    pub land_turn: u64,
    /// The tiles the party's sight found, landed as `Discovered` — never `Active`.
    pub tiles: Vec<UVec2>,
    /// The peoples it found, subject band → where and when it saw them.
    pub sightings: std::collections::BTreeMap<BandId, crate::connections::Sighting>,
    /// **What the peoples it stood among thought of its people when it saw them** — the news a
    /// stationed party carries beside its sightings (`crate::goodwill::KnownGoodwill`), landing where
    /// the sightings land.
    pub goodwill: std::collections::BTreeMap<FactionId, crate::goodwill::GoodwillNews>,
}

/// Marks a detached traveling party (a scout, a denial raid or a shipment). Reuses `PopulationCohort` +
/// `BandTravel` + `LaborAllocation` + `StartingUnit` machinery, but is excluded from the
/// population/settlement arc (it lacks [`ResidentBand`]) and from live faction fog reveal
/// (`Without<Expedition>` in `calculate_visibility`). Discovery is **communication-range gated**: it
/// buffers the tiles it observes in `pending_reveal` and `advance_expeditions` flushes them to the
/// faction map as `Discovered` only while within comm range of the home band. Snapshot-persisted so
/// a rollback preserves an in-flight expedition and its unreported findings.
#[derive(Component, Debug, Clone, Serialize, Deserialize)]
pub struct Expedition {
    /// The real band that outfitted this party. `Returning` chases this band's **live** tile (bands
    /// are nomadic), and fold-back deposits the party's workers + leftover provisions here.
    #[serde(skip, default = "entity_placeholder")]
    pub home_band: Entity,
    pub mission: ExpeditionMission,
    pub phase: ExpeditionPhase,
    /// Whether the arrival ("reached X — awaiting orders") feed line has fired for the current
    /// `AwaitingOrders` latch; reset to `false` when a new `move_band` order relaunches the party.
    pub announced: bool,
    /// Observed-but-unreported tile coordinates (deduped). Flushed to the faction map as
    /// `Discovered` when the party is within comm range of its home band, then cleared.
    pub pending_reveal: Vec<UVec2>,
    /// **Peoples the party has found and not yet reported** — subject band →
    /// [`crate::connections::Sighting`]: where it was seen, the turn, and the name it answered to
    /// then (read off its [`BandName`] at sight, so the report carries what the party saw, not what
    /// the band is called by the time it lands). Comm-gated exactly like [`Self::pending_reveal`]
    /// beside it: a scouting party extends its home band's range, and what it finds reaches the
    /// faction through the same flush.
    ///
    /// **Most-recent observation per subject wins** (re-observing overwrites), and the flush
    /// credits the **home band** with *one* contact per subject however many turns the party
    /// watched them — a report that comes home is one report, and crediting thirty turns of
    /// retroactive contact would let a stale report peg a tie at full strength.
    ///
    /// A `BTreeMap` for the reason [`crate::connections::ConnectionLedger`] is one: the flush order
    /// reaches a checkpointed ledger, so it must be an order rather than an accident.
    pub pending_contacts: std::collections::BTreeMap<BandId, crate::connections::Sighting>,
    // **`carried_trade` is RETIRED** (arc #527) with the trade-goods axis it banked. What a raid
    // physically carries home is provisions in `stores[FOOD]` and **material batches** in that same
    // `LocalStore`, moved by `LocalStore::drain_materials_into` batch by batch — so a mammoth hide
    // is never averaged into a hare pelt on the walk home. There is nothing left to flatten onto a
    // scalar. `PopulationCohortState.expedition_carried_trade` went with it.
    /// **The kit this party was SENT OUT WITH**, resolved from the roster at launch and carried for
    /// the party's whole life (`equipment.json`'s `kits`).
    ///
    /// **It is never re-resolved against the home band's stock.** A party sent out with `none` is
    /// bare-handed until it folds back — re-reading the band's spears each turn would silently
    /// re-arm it, and a bare-handed comparison that quietly re-arms is not a comparison. The party's
    /// own [`BandEquipment`] wear still moves under it, so a `big_game` party still steps down when
    /// its spears run out; what is fixed is *which components it reaches for*.
    ///
    /// **A provisioned party — a scout or a shipment — carries a [`crate::equipment_config::KitJob::Expedition`] kit**
    /// (`equipment.json`'s `ranging` by default, or the one the launch verb named). That job exists
    /// because such a party has to replace what it eats while out of contact with its band, and it
    /// has two ways to do so: it **gathers** off a stand in reach, and only if that was not enough
    /// does it **hunt** what it meets. One kit arms both.
    ///
    /// **A raid still carries a `hunt` kit** — it lives off its kills, pays no provisions upkeep,
    /// and resolves its default off the *quarry* ([`crate::fauna::quarry_default_hunt_kit`]).
    pub kit: crate::equipment_config::KitChoice,
    /// **The shipment this party is carrying**, for an [`ExpeditionMission::Trade`] party (empty for
    /// every other verb) — food under the [`FOOD`] key and materials as batches, exactly as a band's
    /// store holds them.
    ///
    /// **It is a SECOND store, not the party's own `stores`, and that separation is the whole
    /// point.** A party eats out of `cohort.stores` — the scout upkeep drains it every turn — so a
    /// shipment parked there would be quietly eaten by the people hauling it, one turn at a time,
    /// with nothing to notice until it arrived short.
    ///
    /// **Materials ride as batches with their exact readings.** Drawing the cargo off the sending
    /// band peels whole batches in the store's own order and splits only the last one
    /// ([`LocalStore::take_material_batches`]), so two ratings of one material leave as two batches
    /// and land as two batches — a mammoth hide is never averaged into a hare pelt by being shipped.
    ///
    /// **It rides the checkpoint whole**, like every other field here: `capture_sim_state` clones
    /// the entire `Expedition` into `ExpeditionRecord` and restore clones it back, so a rollback
    /// cannot silently zero a shipment in flight.
    ///
    /// **An undeliverable shipment comes home in it.** If the destination cannot be resolved the
    /// party turns for home still carrying the cargo, and [`crate::systems::fold_party_into_band`]
    /// settles it into the home band beside the party's own pack.
    pub cargo: LocalStore,
    /// **How far this party has drifted toward joining another people** (`docs/plan_band_fission.md`
    /// §"Scouts: a party goes whole"). `0` for a party with no reason to leave.
    ///
    /// Each turn its home band is below the wellbeing push threshold **and** it saw, on its own
    /// sweep this turn, a foreign band that passes the pull test and belongs to an open people,
    /// `advance_party_defection` adds `migration_move_fraction(home morale)`; any other turn resets
    /// it to `0`. At `expedition_config.json` → `defection.party_pull_threshold` the whole party
    /// joins that band.
    ///
    /// **Checkpointed with the rest of the party** (it rides `ExpeditionRecord` whole), because it
    /// is accrued across turns: a rollback that zeroed it would silently delay a defection the
    /// discarded future had already made inevitable.
    pub defection_pull: Scalar,
    /// **A stationed party's reports in transit** ([`ExpeditionMission::Station`] only; empty for every
    /// other verb). Dispatched one per turn the party has anything to report, each with the turn it
    /// lands; landed in `advance_expeditions` the turn it falls due, and every one still in transit
    /// lands when the party folds back — it carries its own news home. Rides the checkpoint whole
    /// with the rest of the `Expedition`.
    pub station_reports: Vec<StationReport>,
    /// **What other peoples think of this party's people, as this party last saw it** — one entry
    /// per people it has been in contact with, valued at the turn it was in contact
    /// (`docs/plan_early_diplomacy.md` §2, "Who knows it"). **News is carried**: it lands in
    /// [`crate::goodwill::KnownGoodwill`] exactly where the party's other news lands — a scout or
    /// trade party at its comm flush, a stationed party when its [`StationReport`] lands — and never
    /// before. Rides the checkpoint with the rest of the `Expedition`.
    pub goodwill_news: std::collections::BTreeMap<FactionId, crate::goodwill::GoodwillNews>,
    /// **Goods the party walks home whatever becomes of its cargo's dealing** — the return an
    /// agreed-trade bundle paid on arrival (`docs/plan_early_diplomacy.md` §3), and the part of a
    /// cargo a bundle covered when the receiver could not pay it. Kept apart from
    /// [`Self::cargo`] because the cargo is what a pending dealing's answer lands in the receiving
    /// band: an accepted offer for the remainder must not land the bundle's return with it. Booked
    /// `ExchangeIn` on the fold-back ([`TransferCause::ExchangeIn`]); checkpointed with the party.
    pub exchange_return: crate::LocalStore,
    /// **Goods a bundle covered that the receiver could not pay for** — they never changed hands, so
    /// they walk home as an undelivered shipment ([`TransferCause::ShipmentReturned`]), not as an
    /// exchange. Kept apart from [`Self::exchange_return`] for the ledger's cause.
    pub unpaid_return: crate::LocalStore,
    /// **The tile a Station / Trade party is walking toward** — what its people KNOW about where the
    /// target band is, not where it is (`.claude/rules/core_sim/connections.md`). Set at launch to
    /// the target's live tile when the sender knows it (own people, or visible) and otherwise to the
    /// connection edge's `last_seen_position`; refreshed each `Outbound` turn only when the target is
    /// the sender's own people or the party sees it. `None` for every other verb. Rides the
    /// checkpoint with the rest of the `Expedition`.
    pub aim: Option<UVec2>,
    /// **A scout's pack and what it is to do with it** — stage 1 of early diplomacy
    /// (`docs/plan_early_diplomacy.md` §1). Inert (the default) for every party that carries no
    /// pack order. Rides the checkpoint with the rest of the `Expedition`.
    pub scout_pack: ScoutPack,
    /// **The tile the party left from** - its home band's standing tile at launch, `None` for a
    /// hand-built party that was never launched. A delivery between kin reads it: the messengers
    /// lesson is paid per tile walked, launch tile to arrival tile
    /// ([`crate::messengers::credit_trip_lesson`]). Rides the checkpoint with the rest of the
    /// `Expedition`.
    pub launch_tile: Option<UVec2>,
}

/// **The standing order a scouting party holds for the first stranger it sights** — `keep` (the
/// default) leaves its pack alone; `give` and `offer` hand the pack to that stranger.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub enum StrangersOrder {
    /// Carry the pack, hand it to nobody. The default.
    #[default]
    Keep,
    /// Hand the pack over as a gift: the receiver may accept it as it stands.
    Give,
    /// Hand the pack over as an offer: the receiver names a return from its own holdings, or refuses.
    Offer,
}

impl StrangersOrder {
    /// The wire / command word.
    pub fn as_str(self) -> &'static str {
        match self {
            StrangersOrder::Keep => "keep",
            StrangersOrder::Give => "give",
            StrangersOrder::Offer => "offer",
        }
    }

    /// The order a command word names (`keep`, `give`, `offer`).
    pub fn parse(word: &str) -> Option<Self> {
        [
            StrangersOrder::Keep,
            StrangersOrder::Give,
            StrangersOrder::Offer,
        ]
        .into_iter()
        .find(|order| order.as_str() == word)
    }
}

/// **A scouting party's pack order and the state of its one handover.** The pack itself is
/// [`Expedition::cargo`]; this is the order, the stranger it picked and the way back to the scouting
/// the party interrupted.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct ScoutPack {
    /// What to do with the pack when a stranger turns up.
    pub order: StrangersOrder,
    /// **The stranger the party has turned toward** — set when the first one is sighted while the
    /// order is live, cleared when the handover posts, or when the stranger is lost before arrival
    /// (the order is then NOT spent).
    pub target: Option<BandId>,
    /// **The scouting destination the party was walking to when it turned** (or the tile it stood on
    /// while waiting), recorded so it can resume. Consumed by the `Outbound` arm.
    pub resume: Option<UVec2>,
    /// **The one handover has been made.** Set when the pending dealing posts; the order is spent
    /// whether the receiver accepts, refuses or lets it lapse.
    pub spent: bool,
    /// **The receiving band of the handover**, with its people — the counterparty a return that
    /// comes home books against.
    pub handover: Option<TransferCounterparty>,
    /// **The cargo aboard now is the receiver's return**, so the fold-back books it
    /// [`TransferCause::ExchangeIn`] rather than [`TransferCause::ShipmentReturned`].
    pub returned: bool,
    /// **The enemy army this scout shadows** (`send_expedition ... follow <unit>`): each turn it
    /// walks toward where its people last saw that army, and normal sighting keeps the army in
    /// sight. `None` for an ordinary scout.
    pub follow: Option<ScoutFollow>,
}

/// **A scout shadowing an enemy army.** It ends (the scout turns home) when the army is gone,
/// went home, or has stayed out of sight for `war.scout_follow_lose_turns` turns running.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct ScoutFollow {
    pub unit: crate::army::UnitId,
    /// Consecutive turns the army has not been in the scout's people's sight.
    pub lost_turns: u32,
}

impl ScoutPack {
    /// **Is the order live** — a handover is wanted, has not been made, and has not yet picked a
    /// stranger.
    pub fn is_seeking(&self) -> bool {
        self.order != StrangersOrder::Keep && !self.spent && self.target.is_none()
    }
}

impl Expedition {
    /// **The cause the cargo books under when it comes home** — a return the receiver paid
    /// ([`TransferCause::ExchangeIn`]) or goods that never landed
    /// ([`TransferCause::ShipmentReturned`]). The one place the two are told apart for a party of
    /// any mission, so the fold-back's two sites cannot disagree.
    pub fn returning_cargo_cause(&self) -> TransferCause {
        if self.scout_pack.returned {
            TransferCause::ExchangeIn
        } else {
            self.mission.returning_cargo_cause()
        }
    }

    /// **Who the cargo coming home is booked against** — the receiver that paid a scout's return,
    /// else the shipment's consignee.
    pub fn cargo_counterparty(&self) -> Option<TransferCounterparty> {
        if self.scout_pack.returned {
            self.scout_pack.handover
        } else {
            self.mission.consignee()
        }
    }

    /// **Where a party goes when its pending dealing is over** (accepted, refused or lapsed): a
    /// shipment turns for home; a scout picks its scouting back up — `Outbound`, with the resume
    /// tile still recorded for the `Outbound` arm to walk to.
    pub fn after_dealing(&mut self) {
        self.phase = if matches!(self.mission, ExpeditionMission::Scout) {
            ExpeditionPhase::Outbound
        } else {
            ExpeditionPhase::Returning
        };
    }
}

/// Whole assignable workers a band's working-age bracket supplies this turn. Only *whole*
/// people can be staffed onto a source, so this floors the fractional `working` Scalar (which
/// otherwise carries sub-person demographic precision). The `Σ assignments ≤ available` invariant
/// on [`LaborAllocation`] is enforced against this count.
pub fn available_workers(working: Scalar) -> u32 {
    (working.raw().max(0) / Scalar::SCALE) as u32
}

/// **WHICH PLANTS A GATHERING CREW CARRIES HOME** — the take selection a `Forage` assignment rides
/// (`docs/plan_flora_roster.md`; the selective-gather slice). A tile's basket mixes food with fibre,
/// so *what am I here for* is a decision beside *how hard do I press* (the harvest floor).
///
/// **Empty means take EVERYTHING**, which is the default and is exactly today's behaviour — a crew
/// that names nothing fills its baskets from the whole stand. Naming one or more species leaves the
/// rest standing: only the named plants' share of the biomass is available, and only their rows are
/// converted and drawn down.
///
/// **Sorted and deduplicated by construction, not by presentation.** The selection reaches the
/// snapshot, and a set whose iteration order varies between two builds has already cost this repo a
/// ~50%-of-runs determinism flake (`flora.md` → the share-denominator note). A `BTreeSet` makes the
/// unsorted state unrepresentable rather than merely unusual, so no call site has to remember to
/// sort. Blank keys are dropped at construction for the same reason a blank
/// [`LaborTarget::Forage::species`] is: `""` is not a plant.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct TakeSelection {
    /// Private so the ordered, blank-free invariant has exactly one enforcing constructor.
    species: BTreeSet<String>,
}

impl TakeSelection {
    /// **The whole basket** — what a crew that named nothing carries home, and the default. Named
    /// so a quote that is deliberately about the *land* rather than about one crew says which of the
    /// two it means, instead of passing an anonymous empty set.
    pub const EVERYTHING: Self = Self {
        species: BTreeSet::new(),
    };

    /// Build a selection from whatever the player named, trimming blanks and folding duplicates.
    pub fn from_keys<I, S>(keys: I) -> Self
    where
        I: IntoIterator<Item = S>,
        S: AsRef<str>,
    {
        Self {
            species: keys
                .into_iter()
                .map(|key| key.as_ref().trim().to_string())
                .filter(|key| !key.is_empty())
                .collect(),
        }
    }

    /// **Is this the whole basket?** — the empty selection, and the only reading `is_empty` has.
    pub fn is_everything(&self) -> bool {
        self.species.is_empty()
    }

    /// Whether a named species is one this crew carries home. Always `true` on the whole basket.
    pub fn takes(&self, species: &str) -> bool {
        self.is_everything() || self.species.contains(species)
    }

    /// The named keys, in the collection's own ascending order — what the wire publishes.
    pub fn keys(&self) -> impl Iterator<Item = &str> {
        self.species.iter().map(String::as_str)
    }

    /// **THE SELECTION A NEW COMMITMENT LEAVES THIS CREW** — the one repair path for a stale
    /// selection, and the reason this type needs anything beyond [`Self::from_keys`].
    ///
    /// A `Cultivate`/`Sow` reweights the ground out from under whatever the crew named: the crop's
    /// share climbs and the plants it displaces fall away. Nothing pruned this, so a crew that had
    /// named those plants went on asking for a share that had gone to zero — and a zero share is a
    /// zero take ceiling, in **every** account at once: food, fodder and materials alike. That is a
    /// tile paying `+0.00 /turn` with a full crew on it and no readout saying why.
    ///
    /// - `stands` — is this species still in the patch's mix? Passed as a predicate so this type
    ///   stays free of the plant web's basket (`forage::patch_composition` is the caller's).
    /// - `crop` — the plant just committed to, **added**, because it is what the ground is becoming.
    ///
    /// **It prunes; it does not overwrite.** A `planted` basket keeps whatever stands outside the
    /// worked ground (a kelp bed, a river's fish), so a sown tile with a fishery still has fish in
    /// it — and blanket-resetting to the whole basket would start carrying home the very plants a
    /// player had deliberately unticked, overriding a stated preference in the other direction.
    ///
    /// **Nothing surviving the prune falls back to the whole basket** ([`Self::EVERYTHING`]) rather
    /// than to the crop alone: the player's stated preference is entirely gone, and inventing a
    /// narrower one for them out of the commitment is a decision this seam has no standing to make.
    ///
    /// The whole basket prunes to itself — it names no plant to go stale.
    pub fn pruned_for_commitment<F>(&self, stands: F, crop: &str) -> Self
    where
        F: Fn(&str) -> bool,
    {
        let pruned = self.pruned_to(stands);
        if pruned.is_everything() {
            return Self::EVERYTHING;
        }
        Self::from_keys(pruned.keys().chain(std::iter::once(crop)))
    }

    /// **THE SELECTION NARROWED TO WHAT ACTUALLY STANDS HERE** — the one definition of that
    /// narrowing, and the reason [`Self::pruned_for_commitment`] is a thin wrapper over it.
    ///
    /// A stale name can be found in two places and they must answer alike: the **turn**, where a
    /// commitment has just reweighted the ground under a running crew, and the **command**, where an
    /// `assign_labor` restates a selection the player made before that reweight. Two pruners would
    /// be two definitions of *"it grows there"*, which is exactly the drift `species_stands_in`
    /// exists to prevent one layer down.
    ///
    /// `stands` is the predicate, passed in so this type stays free of the plant web's basket.
    ///
    /// **Nothing surviving falls back to the whole basket** ([`Self::EVERYTHING`]): the player's
    /// stated preference is entirely gone, and a selection of nothing is a take of nothing in every
    /// account at once — the silent `+0.00` this prune exists to end. The whole basket prunes to
    /// itself, naming no plant that could go stale.
    pub fn pruned_to<F>(&self, stands: F) -> Self
    where
        F: Fn(&str) -> bool,
    {
        if self.is_everything() {
            return Self::EVERYTHING;
        }
        let surviving: Vec<&str> = self.keys().filter(|species| stands(species)).collect();
        if surviving.is_empty() {
            return Self::EVERYTHING;
        }
        Self::from_keys(surviving)
    }
}

/// A single labor demand a band can staff from its working-age pool (Early-Game Labor, slice 3a):
/// an in-range food source (Forage tile / Hunt herd) or a band-wide role (Scout / Warrior).
/// The band is a labor pool drawing subsistence from many sources at once
/// (`docs/plan_early_game_labor.md`).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub enum LaborTarget {
    /// Gather food from a food-module tile, stopping at a **floor**. Stored as coordinates (not an
    /// entity) so a moving band re-resolves the tile each turn — and a tile that re-resolves past
    /// `band_work_range` posts a **work party** ([`crate::work_party::WorkParty`],
    /// `docs/plan_civilization_steps.md` §One work party) rather than being abandoned: the
    /// gatherers stand on the patch, a share of them carries the take home, and the row states its
    /// travel instead of a `+0.00`. A patch inside the range takes no party and is worked exactly
    /// as it always was.
    Forage {
        tile: UVec2,
        /// **WHERE THE GATHER STOPS, as a fraction of the patch's `K`** — the whole of what the
        /// player decides about pressure (`docs/plan_harvest_floor.md` §1). The take is
        /// `min(crew throughput, max(0, B − floor·K) × build dip)`, so this one number replaced the
        /// four-stance axis: `0.5` holds the patch on its most productive biomass, `0` strips it.
        /// [`DEFAULT_ESCAPEMENT_FLOOR`] when the player named none; validated `0.0..=1.0` at the
        /// command boundary ([`floor_is_valid`]) and never clamped silently.
        floor: f32,
        /// **Which named plant a `Cultivate`/`Sow` on this tile should commit the patch to** — a
        /// `flora_config.json` species key, or `None` for *"pick the tile's dominant legal plant"*
        /// (`docs/plan_flora_roster.md` §4.3). It rides the *target*, beside the floor, because it
        /// is the same kind of thing: a mutable property of the same source, replaced rather than
        /// duplicated by a re-assignment (see [`LaborTarget::same_source`]).
        ///
        /// Inert at every floor — the patch records the commitment, so changing the selection after
        /// the ground is committed does nothing until the patch goes feral.
        species: Option<String>,
        /// **WHICH PLANTS THIS CREW CARRIES HOME** — see [`TakeSelection`]. Empty (the default)
        /// takes the whole basket, exactly as every assignment did before the selective gather.
        ///
        /// **It is NOT [`LaborTarget::Forage::species`]**, which is the *commit* crop a
        /// `Cultivate`/`Sow` names and which is inert until an improvement completes. This one is
        /// live at rung 1, on the take itself. Like the floor, it is a mutable property of the same
        /// source: changing it on the same tile replaces the assignment rather than adding a second
        /// (see [`LaborTarget::same_source`]).
        take_species: TakeSelection,
    },
    /// Hunt a fauna group by id, stopping at a **floor**. Past
    /// [`crate::work_party::party_begins_past`] the hunters become a **work party**
    /// ([`crate::work_party::WorkParty`]) and follow the herd wherever it goes — a party's position
    /// *is* its source's, so there is no follow order and no pathfinding. The row lapses only if
    /// the herd is gone or the band can no longer supply the party.
    Hunt {
        fauna_id: String,
        /// **WHERE THE HUNT STOPS, as a fraction of the herd's `K`** — see
        /// [`LaborTarget::Forage::floor`]. `0.5` settles the herd on `K/2`; `0` takes it under
        /// `extinction_floor` and the herd is gone.
        floor: f32,
        /// **MIGRATION MODE** (`docs/plan_roaming_bands.md`) — while set (and the row has workers),
        /// the band's camp moves toward this herd every turn
        /// ([`crate::systems::follow_hunted_herds`]), so a band camped in the herd stays
        /// in it. Only a **migratory** herd can be followed (checked at the command boundary).
        /// Like the floor it is a mutable property of the row, **not part of its identity**
        /// ([`LaborTarget::same_source`] keys a hunt row on the herd id alone).
        move_with_herd: bool,
    },
    /// Reveal fog outward from the band (band-wide role, no food yield).
    Scout,
    /// Guard the band (band-wide role). Inert until the predator slice consumes it — it only
    /// occupies workers against the Σ invariant.
    Warrior,
    /// **KEEP THE ROADS THIS BAND STANDS ON** — the roadwork standing role, the route branch's
    /// third keeping pool (`docs/plan_standing_upkeep.md` §4.13). One pool against the summed
    /// [`crate::routes::road_upkeep_demand`] of every road under the band's own tile.
    ///
    /// # ⛔ IT KEEPS GROUND THE BAND DOES NOT OWN
    ///
    /// A road is a **shared public good** with no owner ([`crate::routes`] — rule 3), so unlike the
    /// two food webs' pools there is no *source row* naming what this one funds. What it funds is
    /// resolved from where the band is standing ([`crate::routes::RoadRegistry::road`] —
    /// rule 2, and there is no radius): step one tile off your own road and you stop paying for it,
    /// which is the legible half of *a road is a reason to stay*.
    ///
    /// **Several bands may pay one road**, and each pays a part — the same `+=` accumulation §2.5
    /// already requires of a source two bands work.
    Roadwork,
    /// **TAKE A MATERIAL OUT OF THE GROUND** — the two deposit branches' take row
    /// (`docs/plan_extraction.md` §6), and **the only row in the game that pays no food**.
    ///
    /// ⛔ **THAT IS THE WHOLE COST MODEL, AND IT IS WHY THIS IS A ROW AT ALL.** *A woodcutter is a
    /// mouth that is not gathering.* Every hand here comes out of the same finite pool `assign_labor`
    /// spends on Forage and Hunt, so the price of wood is measured in the food those hands did not
    /// bring home — not in a walk, not in a fee. It pays **no food and no fodder**: not a zero-valued
    /// food term, no food term at all.
    ///
    /// Stored as `(tile, material)` rather than as an entity, on `Forage`'s reasoning: a deposit is
    /// fixed, so the band re-resolves it each turn and a row that resolves out of range is
    /// **abandoned**. The material is part of the key because **one tile can hold two deposits** — a
    /// wooded highland holds timber *and* rock — and working one is not working the other.
    ///
    /// **AND IT CARRIES A FLOOR, WHICH DOES NOT CONTRADICT THE RUNG'S** (issue #650). A deposit has
    /// two floors and they are the same kind of quantity — *an amount left standing* — so they
    /// compose as a **maximum**, never as two clamps and never as a sum: you stop at whichever is
    /// higher of what the rung's reach cannot get at and what the player told the crew to leave —
    /// **and the crew's half participates only where the deposit renews**.
    /// `extraction::deposit_effective_floor` is the one place both of those are said.
    Extract {
        tile: UVec2,
        /// The `extraction.json` deposit this crew works — `wood`, `stone`, and whatever the minerals
        /// arc adds. **Which ladder that is, is the deposit's** (`DepositDef::branch`), never the
        /// row's, which is what lets one row kind serve both branches.
        material: String,
        /// **WHERE THIS CREW STOPS**, as a fraction of the deposit's capacity — [`Self::Forage`]'s
        /// own field, on a third and fourth branch.
        ///
        /// Validated `0.0..=1.0` at the command boundary ([`floor_is_valid`]) and never clamped
        /// silently.
        ///
        /// ⛔ **WHEN THE PLAYER NAMED NONE IT DEPENDS ON THE GROUND, AND ONLY ON THIS BRANCH**
        /// (issue #650, `server::unnamed_deposit_floor`): [`DEFAULT_ESCAPEMENT_FLOOR`] where the
        /// deposit renews, [`STRIP_IT_BARE`] at `NEVER_RENEWS`. A [`Self::Forage`] or [`Self::Hunt`]
        /// row keeps resolving absence to [`DEFAULT_ESCAPEMENT_FLOOR`] unconditionally — their
        /// sources always renew. The client offers the dial only on renewing ground, so silence on a
        /// quarry is *"nobody chose"*, and reading it as a chosen `0.5` is what misled four separate
        /// readers of this field.
        ///
        /// **THE GRAMMAR ACCEPTS IT ON BOTH DEPOSIT BRANCHES, AND ON A FINITE ONE IT IS STORED,
        /// PUBLISHED AND INERT** (issue #650) — an **explicitly sent** floor is kept exactly as sent
        /// on a rock body, which is why every reader below still asks about the rate itself. An escapement floor protects **regrowth**, so at
        /// `NEVER_RENEWS` there is no future for it to protect and
        /// `extraction::deposit_effective_floor` drops it: it caps no take and shortens no runway.
        ///
        /// ⛔ **THE RULE IS THE SIM'S, NOT THE COMMAND BOUNDARY'S AND NOT THE CLIENT'S.** *Whether
        /// to offer the dial* is a client decision through the `regrowth_rate > 0` fork it already
        /// makes for every other deposit readout — but a script or a raw command line can send
        /// `assign_labor … extract … 0.5 3` too, and the sim is what knows the rate. Refusing the
        /// token here instead would make the two branches' commands differ in shape for a value that
        /// simply has no effect, so it is accepted uniformly and applied conditionally.
        floor: f32,
    },
    /// **KEEP AN IMPROVEMENT ON A TILE-KIND BRANCH** - the tile kind's crew row
    /// (`core_sim/src/tile_improvement.rs`), modelled on [`Self::Extract`] and **paying nothing**:
    /// a tile improvement has no yield, so the crew's whole job is to keep the site.
    ///
    /// **The crew is the keeper.** The hands on this row keep the improvement first
    /// (`keep_hands = min(crew, bill / keep_rate)`, the same site-keeping claims a working's crew
    /// makes), through the keeping tools the improvement's rung derives. Hands beyond the bill do no
    /// work: a build is raised by the build's own crew, exactly as it is on a working, and a
    /// take has nothing to take. **A far crew is a work party, as a far working's is** - the row
    /// posts one past `band_work_range` like every other source row.
    ///
    /// Stored as `(tile, branch)`, the registry's own key: one tile can carry an improvement of
    /// several tile branches, and working one is not working another. It names no floor - there is
    /// no stock to leave standing.
    Tile { tile: UVec2, branch: BranchId },
    /// **KEEP AN IMPROVEMENT THE BAND ITSELF HOLDS** - the band kind's crew row
    /// (`core_sim/src/band_improvement.rs`), the tile row's twin with the tile taken away: the
    /// improvement stands at the band's camp and moves with it, so there is no position, no
    /// distance and never a work party.
    ///
    /// Stored as `(band, branch)`, the registry's own key. **The row carries its own band's id**,
    /// redundant with the allocation it sits in, so a row is a pure value: [`BuildSource::of`],
    /// [`Self::same_source`] and every registry lookup need no band argument, and two bands' racks
    /// are two distinct sources in every map keyed by one. It names no floor - there is no stock.
    Band { band: BandId, branch: BranchId },
}

/// The stable role key a **Forage** row publishes, and the one a plant-web build declared build names
/// its source with. One constant rather than two literals, so [`LaborTarget::kind`] and
/// [`BuildSource::kind`] cannot drift apart — a client joins a band's queue to its labor rows on
/// this spelling.
pub const FORAGE_ROLE_KEY: &str = "forage";
/// The **Hunt** twin of [`FORAGE_ROLE_KEY`].
pub const HUNT_ROLE_KEY: &str = "hunt";
/// The **Roadwork** twin of [`FORAGE_ROLE_KEY`] — the band-wide keeping role, and the row a road's
/// declared build names its web with. A road carries no *take* row of its own, so the keeping role
/// is what a client joins a queued `grade` to.
pub const ROADWORK_ROLE_KEY: &str = "roadwork";
/// The **Extract** twin of [`FORAGE_ROLE_KEY`] — the take row on a deposit, and the row a
/// forestry/extraction declared build names its branch with. **One key for both ladders**, for
/// the same reason there is one row kind: what a crew is doing is *taking a material out of the
/// ground*, and which of the two skills that is, is the deposit's.
pub const EXTRACT_ROLE_KEY: &str = "extract";
/// The **Tile** twin of [`EXTRACT_ROLE_KEY`] - the crew row on a tile-kind improvement, and the row a
/// tile declared build names its source with. One key for every tile-kind branch, for the reason
/// there is one row kind: which branch it is, is the improvement's.
pub const TILE_ROLE_KEY: &str = "tile";
/// The **Band** twin of [`TILE_ROLE_KEY`] - the crew row on a band-kind improvement, and the row a
/// band declared build names its source with. One key for every band-kind branch.
pub const BAND_ROLE_KEY: &str = "band";

impl LaborTarget {
    /// The stable role key (also the snapshot `kind` string and the `activity` summary).
    pub fn kind(&self) -> &'static str {
        match self {
            LaborTarget::Forage { .. } => FORAGE_ROLE_KEY,
            LaborTarget::Hunt { .. } => HUNT_ROLE_KEY,
            LaborTarget::Scout => "scout",
            LaborTarget::Warrior => "warrior",
            LaborTarget::Roadwork => ROADWORK_ROLE_KEY,
            LaborTarget::Extract { .. } => EXTRACT_ROLE_KEY,
            LaborTarget::Tile { .. } => TILE_ROLE_KEY,
            LaborTarget::Band { .. } => BAND_ROLE_KEY,
        }
    }

    /// **Which TOE job this target draws a tier from.** The one mapping between a labor role and
    /// `equipment.json`'s `jobs` list, so the command's refusal and the turn's pricing agree.
    ///
    /// **Every role answers `Some` now.** It used to be `None` for the two band-wide roles, on the
    /// grounds that they consumed no component — but scouts have posted forward-observer vantages
    /// (`calculate_visibility`) and warriors have been the band's defending contingent
    /// (`advance_predator_raids`) for some time, so that was a fact about the shipped roster rather
    /// than about the sim. It stopped being true when the roster gained gear for them.
    pub fn kit_job(&self) -> crate::equipment_config::KitJob {
        match self {
            LaborTarget::Forage { .. } => crate::equipment_config::KitJob::Forage,
            LaborTarget::Hunt { .. } => crate::equipment_config::KitJob::Hunt,
            LaborTarget::Scout => crate::equipment_config::KitJob::Scout,
            LaborTarget::Warrior => crate::equipment_config::KitJob::Warrior,
            LaborTarget::Roadwork => crate::equipment_config::KitJob::Roadwork,
            // **The shipped roster declares no take gear for either deposit branch**, so this job's
            // default is the empty `none` kit — exactly the opening `roadwork` has, and for the same
            // kind of reason. Forestry's natural tool is an axe and it would be bone-hafted while
            // stone tools are out of scope (`docs/plan_extraction.md` §9); the two quarry tools that
            // *do* ship (`earthmoving`, `stone_dressing`) declare `build_work`, which lands on the
            // build crew that RAISES a working rather than on the crew that takes from it.
            LaborTarget::Extract { .. } => crate::equipment_config::KitJob::Extraction,
            // **A tile crew takes nothing, so it has no take kit to choose**: its keeping tools
            // follow from the improvement's rung (`EquipmentConfig::pool_toe`), exactly as a
            // pool's do, and the command refuses a `kit` token on the row. `roadwork` is the job
            // whose default kit is the empty `none`, which is what a row that carries nothing wants.
            LaborTarget::Tile { .. } | LaborTarget::Band { .. } => {
                crate::equipment_config::KitJob::Roadwork
            }
        }
    }

    /// Whether two targets name the **same source** (so re-assigning replaces rather than
    /// duplicates). Forage is keyed by tile and Hunt by herd id — for both, the **floor** is a
    /// mutable property of the same source (dragging the floor on the same tile/herd replaces the
    /// assignment rather than adding a second one) — and the band-wide roles are singletons.
    pub fn same_source(&self, other: &LaborTarget) -> bool {
        match (self, other) {
            (LaborTarget::Forage { tile: a, .. }, LaborTarget::Forage { tile: b, .. }) => a == b,
            (LaborTarget::Hunt { fauna_id: a, .. }, LaborTarget::Hunt { fauna_id: b, .. }) => {
                a == b
            }
            (LaborTarget::Scout, LaborTarget::Scout) => true,
            (LaborTarget::Warrior, LaborTarget::Warrior) => true,
            (LaborTarget::Roadwork, LaborTarget::Roadwork) => true,
            // **Keyed by tile AND material**, because a wooded highland holds two deposits and
            // working the timber is not working the rock — so the two are different sources on one
            // tile, not one source restated.
            (
                LaborTarget::Extract {
                    tile: a,
                    material: left,
                    ..
                },
                LaborTarget::Extract {
                    tile: b,
                    material: right,
                    ..
                },
            ) => a == b && left == right,
            // **Keyed by tile AND branch**, the registry's own key.
            (
                LaborTarget::Tile {
                    tile: a,
                    branch: left,
                },
                LaborTarget::Tile {
                    tile: b,
                    branch: right,
                },
            ) => a == b && left == right,
            // **Keyed by band AND branch**, the registry's own key.
            (
                LaborTarget::Band {
                    band: a,
                    branch: left,
                },
                LaborTarget::Band {
                    band: b,
                    branch: right,
                },
            ) => a == b && left == right,
            _ => false,
        }
    }

    /// **Is this a SOURCE on the map, or a band-wide standing role?** — the split that decides
    /// whether a row survives losing its take crew (`docs/plan_standing_upkeep.md` §2.2).
    ///
    /// A **role** *is* its head count: `assign_labor … scout 0` says *stop scouting*, and there is
    /// nothing else for the row to carry. A **source** row is the band's **holding** of a patch or a
    /// herd, and the take crew is only one of the three allocations on it — so zeroing the gatherers
    /// is *"stop gathering here"*, never *"this band has nothing here"*. Dropping the row on that
    /// edge is what made a finished Field ineligible for its own web's keeping pool: no row, no
    /// demand, no share, and no command the player could issue to fix it.
    ///
    /// Stated exhaustively so a new target has to answer the question rather than inherit a default.
    /// **A NEED ROW** — a hunt row in migration mode (`move_with_herd`), which holds no standing
    /// workers and is crewed from the band's own hands only on the turns it needs meat
    /// (`docs/plan_roaming_bands.md` §Hunting by need).
    pub fn is_need_row(&self) -> bool {
        matches!(
            self,
            LaborTarget::Hunt {
                move_with_herd: true,
                ..
            }
        )
    }

    /// **IS THIS ROW STAFFED BY THE SIM, FROM THE PLAYER'S FLOOR** (#871,
    /// `docs/plan_labor_at_scale.md`) — the player states the source, its floor, its kit and an
    /// optional Max, and [`crate::staffing::staff_band`] decides the crew every turn. A wild or kept
    /// patch, a hunt that is not a need row, a working, a tile improvement, a band improvement (the
    /// tile kind's reading, at the camp) and the Roadwork pool are; Warrior and Builders keep
    /// the crew the player set, and a need row keeps its own muster sizing. (The Scout row's crew is
    /// the sim's too, but from a range rather than a Max: [`Self::is_sim_staffed`].)
    ///
    /// Stated exhaustively so a new target has to answer the question rather than inherit a default.
    pub fn is_staffed(&self) -> bool {
        match self {
            LaborTarget::Forage { .. }
            | LaborTarget::Extract { .. }
            | LaborTarget::Tile { .. }
            | LaborTarget::Band { .. }
            | LaborTarget::Roadwork
            // A tribe's levy row for its guard's soldiers: the sim deals it from the levy budget.
            | LaborTarget::Warrior => true,
            LaborTarget::Hunt { move_with_herd, .. } => !move_with_herd,
            LaborTarget::Scout => false,
        }
    }

    /// **IS THIS ROW'S CREW THE SIM'S TO DECIDE EACH TURN** - [`Self::is_staffed`]'s rows and the
    /// **Scout** row (#875): the player states a scouting range in tiles and the passes place the
    /// scouts that reach it, so the row is zeroed with the staffed rows before the shed, restaffed
    /// after it, never trimmed by it and never counted as a hand the player set. It has no Max, no
    /// floor and no site, which is why it is not [`Self::is_staffed`].
    pub fn is_sim_staffed(&self) -> bool {
        self.is_staffed() || matches!(self, LaborTarget::Scout)
    }

    pub fn is_source(&self) -> bool {
        match self {
            LaborTarget::Forage { .. }
            | LaborTarget::Hunt { .. }
            // **A deposit is ground the band holds**, exactly as a patch is: zeroing the crew is
            // *stop cutting here*, never *this band has nothing here*, and the row has to survive it
            // or the working loses its place in the declared builds — and a row held at zero is a site
            // with no crew, so nothing keeps it.
            | LaborTarget::Extract { .. }
            // **A tile improvement is ground the band holds**, a working's reading exactly - and a
            // band improvement is a thing the band holds, so zeroing its crew is *stop keeping it*.
            | LaborTarget::Tile { .. }
            | LaborTarget::Band { .. } => true,
            LaborTarget::Scout
            | LaborTarget::Warrior
            | LaborTarget::Roadwork
            => false,
        }
    }

    /// **Is this row one of the two STANDING POOLS — Roadwork and Builders?** — the rows whose tools
    /// are derived per site from the rung each site stands on and settled band-wide by priority
    /// (`docs/plan_pool_toe.md`, narrowed by `docs/plan_site_crews.md`), rather than chosen off the
    /// roster and rationed on the take-gear budget. A site crew's **keeping** tools are settled the
    /// same way, but the crew is a take row and its take kit stays on the budget.
    ///
    /// It is **not** `!is_source()`: Scout and Warrior are band-wide roles too, and they keep the
    /// kit the player picks and the item budget that goes with it. What separates a pool is
    /// that it works **many sites out of one stock of tools**, which is the thing one kit cannot
    /// describe.
    ///
    /// Stated exhaustively so a new target has to answer the question rather than inherit a default.
    pub fn is_standing_pool(&self) -> bool {
        match self {
            LaborTarget::Roadwork => true,
            LaborTarget::Forage { .. }
            | LaborTarget::Hunt { .. }
            | LaborTarget::Extract { .. }
            | LaborTarget::Tile { .. }
            | LaborTarget::Band { .. }
            | LaborTarget::Scout
            | LaborTarget::Warrior => false,
        }
    }
}

/// **HOW THE PLAYER RANKS ONE WORKED ROW AGAINST ANOTHER WHEN THE BAND CANNOT COVER EVERYTHING**
/// (`docs/plan_standing_upkeep.md` §4.9 item 9b).
///
/// **It is a STATED VALUE on the row, and it is never a list position.** The rank the scarcity
/// handlers read has to survive an edit, and [`LaborAllocation::set_assignment`] removes the row it
/// edits and re-pushes it at the **end** — so a rank derived from a vector index would reset itself
/// on the `−`/`+` the player just pressed, which is the exact defect
/// [`LaborAllocation::normalize`]'s own callout was written for. Nothing anywhere may derive one of
/// these from `assignments`' iteration order.
///
/// # ⛔ THE VARIANT ORDER IS THE SHEDDING ORDER, AND THE DERIVED `Ord` IS WHAT READS IT
///
/// Declared **lowest-served first**, so `Low < Normal < High` and a `min_by` over rows lands on the
/// row the player marked as the one to give up. Re-ordering the variants silently inverts every
/// scarcity handler; add a variant only at the end that keeps that reading true.
///
/// **The wire numbering is deliberately NOT this order** (`snapshot.fbs`: `Normal = 0`, so the
/// default costs no bytes), which is why the codec maps the two rather than casting.
#[derive(
    Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Default, Serialize, Deserialize,
)]
pub enum SourcePriority {
    /// **Give this up first.** The row a scarcity handler reaches for before any other candidate in
    /// the same step.
    Low,
    /// The default, and where the overwhelming majority of rows sit — which is what makes an
    /// explicit rank a rule that fires only on a deliberate pick and leaves everything else exactly
    /// where the shipped ordering put it.
    #[default]
    Normal,
    /// **Serve this first, take from it last.**
    High,
}

impl SourcePriority {
    /// **THE ORDER A SCARCE STORE IS HANDED OUT IN** — the reverse of the shedding order, which is
    /// the same statement read from the other end: the row you would take a worker from last is the
    /// row you feed first.
    ///
    /// Spelled as an array rather than as `Self::ALL.rev()` so a reader of the pen-feed split sees
    /// the tiers in the order they are actually served.
    pub const SERVED_FIRST_TO_LAST: [SourcePriority; 3] = [
        SourcePriority::High,
        SourcePriority::Normal,
        SourcePriority::Low,
    ];

    /// Stable command/wire token — the [`crate::intensification::UpkeepFundMode::as_str`]
    /// convention, so the two band-level dials read the same way in a command line and a log.
    pub fn as_str(self) -> &'static str {
        match self {
            SourcePriority::Low => "low",
            SourcePriority::Normal => "normal",
            SourcePriority::High => "high",
        }
    }

    /// Parse a command/wire token. `None` for anything else, which the caller reports **by name**
    /// rather than guessing at — `upkeep_mode`'s discipline, for the same reason: a rank the player
    /// mistyped must not silently become the default.
    pub fn from_token(token: &str) -> Option<Self> {
        match token {
            "low" => Some(SourcePriority::Low),
            "normal" => Some(SourcePriority::Normal),
            "high" => Some(SourcePriority::High),
            _ => None,
        }
    }
}

/// One staffed labor demand: a target and the whole-worker head-count assigned to it.
///
/// **The build is not one of its axes any more** (`docs/plan_standing_upkeep.md` §2.5). A row used
/// to carry the improvement the crew was building and that build's own crew; both retired with the
/// per-source build crew. What a band is building is its **declared builds**
/// ([`LaborAllocation::builds`]), each staffed with its own crew — so
/// there is exactly one authority for *"what is being raised here"*, and a row states only the
/// **take**.
///
/// The *pressure* — where the crew stops — still rides the target as its **floor**, and **the sim
/// never writes it**.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct LaborAssignment {
    pub target: LaborTarget,
    pub workers: u32,
    /// **The kit this crew works under** (`equipment.json`'s roster), chosen at assign time and
    /// re-resolved from *here* every turn — never from whatever the band happens to hold.
    ///
    /// `None` = **no kit was named**, which reads as the job's default
    /// ([`crate::equipment_config::EquipmentConfig::default_kit`]) and is the only reading for the
    /// band-wide roles: Scout and Warrior consume no component, so they have no kit axis to choose
    /// along. `assign_labor` stores the *resolved* choice for a Forage/Hunt row, so a replayed
    /// command lands on the kit it named rather than on whatever the default is today.
    pub kit: Option<crate::equipment_config::KitChoice>,
    /// **WHERE THE PLAYER PUT THIS ROW WHEN THE BAND RUNS SHORT** — see [`SourcePriority`].
    ///
    /// It is **intent**, so it is inside this type's `PartialEq` (unlike `LaborAllocation`'s
    /// `last_yields`, which is derived telemetry and deliberately outside it): two allocations that
    /// differ only in which row is marked `High` are two different orders, and a rollback record or
    /// a command no-op guard that could not tell them apart would report *nothing changed* on the
    /// one input the scarcity handlers read.
    ///
    /// **It survives an edit to the row.** [`LaborAllocation::set_assignment`] carries it across the
    /// remove-and-re-push, exactly as it carries a standing kit — a `−`/`+` on a marked row is not a
    /// statement about priority, and a rank that reset itself on a stepper press is the positional
    /// defect this property replaces.
    pub priority: SourcePriority,
    /// **WHERE THIS ROW'S WORKERS ARE STANDING, WHEN IT IS NOT WHERE THE BAND IS** — the work party
    /// (`docs/plan_civilization_steps.md` §One work party, [`crate::work_party::WorkParty`]).
    ///
    /// `None` is the ordinary local row and is what every command constructs: a party is **posted
    /// by the turn**, not by an order. A source past the distance the band's own hands reach used
    /// to have its row destroyed; it now grows one of these instead, and the row that staffed it is
    /// the row that reports it. There is no second entity, no `ResidentBand`-less cohort and no
    /// merge — the workers never stopped being the band's.
    ///
    /// ⛔ **IT IS OUTSIDE THIS TYPE'S EQUALITY** (see the hand-written `PartialEq` below), unlike
    /// [`Self::priority`] beside it. A rank is **intent** — two allocations that differ in one are
    /// two different orders. A party is a **fact about the world**, restamped every turn from the
    /// source's live position, so a rollback record or a command no-op guard that compared it would
    /// report *nothing changed* as a change on every turn the herd moved.
    pub party: Option<crate::work_party::WorkParty>,
    /// **HUNTING BY NEED — THE HANDS THIS ROW SENDS NEXT TURN** (`docs/plan_roaming_bands.md`
    /// §Hunting by need). Only a *need row* (a hunt row with `move_with_herd`) ever carries a
    /// non-zero value: it holds no standing workers, so the labor pass decides at its foot whether a
    /// crew goes out next turn and writes the crew size here; `0` is *waiting*.
    ///
    /// The crew is **mustered from the band's own hands for that one turn**
    /// ([`LaborAllocation::muster_donors`]) and handed back at the end of the pass, so the donors
    /// are never stored — they are chosen at application time against what the band holds then.
    ///
    /// ⛔ **IT IS OUTSIDE THIS TYPE'S EQUALITY**, for [`Self::party`]'s reason: it is a fact the turn
    /// restamps, not an order, and a rollback record or command no-op guard that compared it would
    /// report *nothing changed* as a change every turn. It does ride the save checkpoint.
    pub muster_crew: u32,
    /// **HUNTING BY NEED - THE CREW THE ROW WOULD SEND, whether or not it sends yet.** The meal-sized
    /// crew `assess_need` priced at the same foot-of-pass decision that writes [`Self::muster_crew`]
    /// (`0` when no crew can be raised, the herd is gone or out of camp range). A waiting row has
    /// `muster_crew == 0` and a planned crew: the craft suggestions and auto-craft read it
    /// (`snapshot::population::hunt_turn_lines`) so the kit that crew would claim is flagged and made
    /// AHEAD of the hunt, not on the turn it goes out.
    ///
    /// ⛔ **OUTSIDE THIS TYPE'S EQUALITY**, for [`Self::muster_crew`]'s reason, and it rides the save.
    pub planned_crew: u32,
    /// **THE PLAYER'S MAX — THE MOST WORKERS THE SIM MAY PUT ON THIS ROW** (#871,
    /// `docs/plan_labor_at_scale.md` "The crew stepper is retired; a MAX replaces it"). `None` is no
    /// max: the sim staffs the row to whatever the three passes allow
    /// ([`crate::staffing::staff_band`]). Only a **staffed** row ([`LaborTarget::is_staffed`])
    /// reads it; on Scout, Warrior and Builders the crew is still what the player set.
    ///
    /// It is **intent**, so it is inside this type's equality, and it caps **every** pass: no pass
    /// puts the row's total (keepers + kitted + bare) above it.
    pub max_workers: Option<u32>,
    /// **THE BAND'S SCOUTING RANGE - TILES PAST ITS LOCAL RANGE** (#875,
    /// `docs/plan_labor_at_scale.md` "Scouts: a range, not a count"). Only the Scout row carries a
    /// non-zero value, and the row exists exactly while this is above zero: the player states how far
    /// past `supply_network_config.reach_tiles` the band should see, and the sim staffs the scouts
    /// that reach it ([`crate::staffing`]). `0` on every other row.
    ///
    /// It is **intent**, so it is inside this type's equality.
    pub scouting_range: u32,
    /// **THE TILES PAST THE LOCAL RANGE THE STAFFED SCOUTS ACTUALLY REACH THIS STAFFING** - at most
    /// [`Self::scouting_range`], less when the band ran out of people. `0` on every other row.
    ///
    /// ⛔ **OUTSIDE THIS TYPE'S EQUALITY**, for [`Self::staffing`]'s reason: a fact the staffing
    /// restamps, and it rides the save because the visibility sweep reads it.
    pub scouting_reach: u32,
    /// **THIS ROW IS A LEVY ROW OF THE BAND'S TRIBE** (#862): the tribe pass put it here from one of
    /// the tribe's works (or, on the Scout row, the tribe owns the range it carries). The levy step
    /// of the staffing passes deals it from the band's levy budget, never from a keep-up head.
    ///
    /// It is **intent**, so it is inside this type's equality.
    pub for_tribe: Option<crate::tribe::TribeId>,
    /// **A TRIBE MEMBER'S SHARE OF THE TRIBE'S SCOUTING EDGE** (`tribe_levy::scouting_stretches`):
    /// `1.0` for a lone band's whole ring (every band in no tribe), `0` for a member enclosed by the
    /// others. Meaningful on the Scout row only.
    ///
    /// ⛔ **OUTSIDE THIS TYPE'S EQUALITY**, for [`Self::scouting_reach`]'s reason: the tribe pass
    /// restamps it. It rides the save because the staffing reads it.
    pub scouting_stretch: f32,
    /// **WHO THE SIM PUT ON THIS ROW THIS TURN, AND WHY** — the keepers, the kitted heads, the bare
    /// heads and the two published crew targets. Meaningful only on a staffed row; `workers` is
    /// their sum there.
    ///
    /// ⛔ **OUTSIDE THIS TYPE'S EQUALITY**, for [`Self::muster_crew`]'s reason: it is a fact the
    /// turn (or the command that just changed an input) restamps, and it rides the save because the
    /// take-kit claim is struck from it ([`crate::take_claims::row_claims`]).
    pub staffing: StaffedCrew,
}

/// The scouting stretch of a band in no tribe: its whole ring.
pub const UNSTRETCHED: f32 = 1.0;

/// **THE SIM'S STAFFING OF ONE ROW** — what [`crate::staffing::staff_band`] decided, kept on the
/// row it decided it for so the walk, the take-kit claim and the wire all read one answer.
///
/// `keepers + kitted + bare` is the row's `workers`. `hold_crew` and `reach_crew` are the two crew
/// sizes the passes aim at (after the row's Max), published for the client's tooltips.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct StaffedCrew {
    /// Hands the row owes its site's keeping — staffed first, whether or not the band has gear.
    pub keepers: u32,
    /// Heads armed with the row's whole take kit out of the band's pooled units.
    pub kitted: u32,
    /// Heads working bare-handed where a bare hand still helps.
    pub bare: u32,
    /// The crew that takes what regrows at the floor (keepers included), after the row's Max.
    pub hold_crew: u32,
    /// The crew that draws the stock down toward the floor (keepers included), after the row's Max.
    pub reach_crew: u32,
    /// The crew past which the take stops rising - pass 3's ceiling (keepers included), after the
    /// row's Max.
    pub useful_crew: u32,
    /// **THIS HUNT ROW IS A CAMP KILL** - its herd stood within `band_work_range` of the camp when
    /// the staffing ran (`work_party::party_begins_past`), so no party posts and the row is held
    /// to the kit items that bind a kill ([`crate::components::LaborAssignment::binding_kit`]). Stamped by the
    /// staffing beside the crew it decided, and read only while that stamp is current.
    pub camp_kill: bool,
    /// **AN UNARMED HAND ADDS NOTHING ON THIS ROW** - the staffing's `bare_can_work` read false on
    /// a source row (a hunt whose quarry bare hands cannot wound), so pass 3 adds no bare heads and
    /// the row's kit ask is its hold crew, not the hands present
    /// ([`crate::take_claims::wanted_ask_crew`]). Default `false` keeps the hands-present ask.
    pub bare_idle: bool,
}

impl StaffedCrew {
    /// Every head the sim staffed on the row.
    pub fn total(&self) -> u32 {
        self.keepers + self.kitted + self.bare
    }
}

/// ⛔ **EQUALITY IS THE ORDER THE PLAYER GAVE, AND THE PARTY IS NOT PART OF IT.**
///
/// Everything here is intent — the source, the crew, the kit, the rank — and
/// [`LaborAssignment::party`] is derived per-turn telemetry, excluded for exactly the reason
/// [`LaborAllocation::last_yields`] is excluded one level up. A `#[derive]` would have folded a
/// herd's position into the comparison a rollback record and the command no-op guard both make.
impl PartialEq for LaborAssignment {
    fn eq(&self, other: &Self) -> bool {
        self.target == other.target
            && self.workers == other.workers
            && self.kit == other.kit
            && self.priority == other.priority
            && self.max_workers == other.max_workers
            && self.scouting_range == other.scouting_range
            && self.for_tribe == other.for_tribe
    }
}

// **RETIRED: `ActivityCrew` / `LaborAssignment::improvement_workers` / `LaborAllocation::idle_for`**
// — the per-source BUILD crew and the axis a command gave back before counting what was free.
//
// **The build left the tile too** (`docs/plan_standing_upkeep.md` §2.5), for the reason the keeping
// did one slice earlier: the hands stand on [`LaborTarget::Builders`], one band-level pool, and a
// verb names no crew at all — it appends a [`BuildDeclaration`]. With nothing per-source to restate
// there is no "which of this row's crews am I overwriting" question left to answer, so the enum, the
// `idle_for` it parameterised and the five verbs' affordability gate all go together. A role's
// stepper clamps on idle exactly as scout's and warrior's do, and `assign_labor` is the one
// enforcement.
//
// **RETIRED: `ActivityCrew::Maintain` / `LaborAssignment::maintain_workers`** — the per-source
// keeper crew (`maintain <faction> <source…> <workers>`), which left the tile one slice before the
// build did, for the same waste-of-an-indivisible-supplier reason.

/// **WHO A NEED ROW'S CREW IS MADE OF FOR ONE TURN** — [`LaborAllocation::muster_donors`]'s answer.
/// Never stored: it is chosen against what the donors hold when it is applied.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct MusterPlan {
    /// Hands taken from the band's idle ones — they go first.
    pub from_idle: u32,
    /// `(row index, hands)` taken from donor rows, in the order they gave them up.
    pub from_rows: Vec<(usize, u32)>,
    /// Hands taken from the crafting bench's crew - the sum of [`Self::from_bench_orders`]. The bench
    /// is a donor beside the rows ([`MusterBench`]), so its share is part of the one plan every
    /// reader asks.
    pub from_bench: u32,
    /// `(bench order index, hands)` taken from each order, in the order they gave them up.
    pub from_bench_orders: Vec<(usize, u32)>,
}

/// **THE CRAFTING BENCH AS A MUSTER DONOR** — what [`LaborAllocation::muster_donors`] needs of it: one
/// candidate per staffed order, each with the order's own rank and its crew. The bench is not a
/// [`LaborTarget`] row, so it is handed in beside the allocation rather than found in it. Each order
/// lends like a worked row does — ranked by its own [`BenchOrder::priority`] among the source rows,
/// and **before that tier's rows** (a bench pays into no account, the famine shed's own tie-break).
/// It stands at camp, so it is always local. It carries no hunt take kit, so it never joins the
/// kit-carrying pass.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MusterBench {
    /// `(order index, the order's rank, the order's crew)` for every staffed order.
    pub orders: Vec<(usize, SourcePriority, u32)>,
}

impl MusterBench {
    /// The bench as donors, or `None` when nobody is at it (nothing to lend).
    pub fn of(bench: &BandBench) -> Option<Self> {
        let orders: Vec<(usize, SourcePriority, u32)> = bench
            .orders
            .iter()
            .enumerate()
            .filter(|(_, order)| order.crew.total() > NO_CREW_ON_THIS_ACTIVITY)
            .map(|(index, order)| (index, order.priority, order.crew.total()))
            .collect();
        (!orders.is_empty()).then_some(Self { orders })
    }

    fn hands_of(&self, order: usize) -> u32 {
        self.orders
            .iter()
            .find(|(index, _, _)| *index == order)
            .map_or(NO_CREW_ON_THIS_ACTIVITY, |(_, _, hands)| *hands)
    }

    fn priority_of(&self, order: usize) -> SourcePriority {
        self.orders
            .iter()
            .find(|(index, _, _)| *index == order)
            .map_or(SourcePriority::default(), |(_, priority, _)| *priority)
    }

    /// Every hand the bench could lend.
    pub fn total(&self) -> u32 {
        self.orders.iter().map(|(_, _, hands)| *hands).sum()
    }
}

/// One candidate in the muster's donor order: a worked source row, or one crafting-bench order.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
enum MusterDonor {
    Row(usize),
    Bench(usize),
}

/// **HOW SHORT THE HUNT'S TAKE KIT IS, AND WHO IS HOLDING IT** — what [`LaborAllocation::muster_donors`]
/// reads to put kit-carrying donors ahead of the bare idle hands. Struck by `hunt_by_need::muster_kit` from the band's
/// own item budget (`BandItemBudget`, the claims the turn settles on), never from a parallel count.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct MusterKit {
    /// Hands of the crew the band cannot arm from units no row is claiming — `0` when the kit is
    /// not short, and then the muster is idle hands, then Priority alone.
    pub shortfall: u32,
    /// Per assignment index: the hands on that row holding a unit of a **short** item of the hunt
    /// kit (the row carries the item and was settled units of it). Lending these frees their kit for
    /// the crew; lending any other hand frees nothing.
    pub carried: Vec<u32>,
}

impl MusterKit {
    /// The hands on row `idx` whose lending frees a unit of the short kit.
    pub fn carried_by(&self, idx: usize) -> u32 {
        self.carried.get(idx).copied().unwrap_or(0)
    }
}

impl MusterPlan {
    /// The crew this plan raises — it may be short of the one asked for.
    pub fn total(&self) -> u32 {
        self.from_idle
            + self.from_rows.iter().map(|(_, hands)| hands).sum::<u32>()
            + self.from_bench
    }

    /// What donor row `idx` gives up under this plan.
    pub fn lent_by(&self, idx: usize) -> u32 {
        self.from_rows
            .iter()
            .find(|(row, _)| *row == idx)
            .map_or(0, |(_, hands)| *hands)
    }
}

impl LaborAssignment {
    /// **EVERY HAND THIS ROW HOLDS** — the take crew, and nothing else.
    ///
    /// **Neither standing commitment is a term here.** A site's keeping is paid out of this very
    /// crew (`docs/plan_site_crews.md` §2.1), and the building is a declared build with a crew
    /// of its own, counted by the same sum one level up
    /// ([`LaborAllocation::assigned_total`]). It survives as a named seam rather than collapsing
    /// into `workers` because *"every hand this row holds"* is the question `assigned_total` asks,
    /// and a future third allocation on a source would answer it here.
    pub fn staffed_total(&self) -> u32 {
        self.workers
    }

    /// Whether this row is a need row ([`LaborTarget::is_need_row`]).
    pub fn is_need_row(&self) -> bool {
        self.target.is_need_row()
    }

    /// **THE KIT THIS ROW NEEDS, CLAIMS AND ASKS FOR** - [`Self::kit_choice`], narrowed for a camp-kill
    /// hunt row ([`StaffedCrew::camp_kill`]) to the items that bind a kill
    /// ([`crate::equipment_config::EquipmentConfig::camp_kill_kit`]). The one seam the staffing's
    /// kitted heads, the budget's claims and the published `kitToe` all read; a far hunt (a party
    /// hauls on the sled) and every other row keep the whole kit.
    pub fn binding_kit(
        &self,
        config: &crate::equipment_config::EquipmentConfig,
    ) -> crate::equipment_config::KitChoice {
        let kit = self.kit_choice(config);
        if self.staffing.camp_kill {
            config.camp_kill_kit(&kit)
        } else {
            kit
        }
    }

    /// **The kit this row is priced at** — its own choice, or the job's default when it named none.
    /// The one seam the resolved take, the assign-time seed and the wire all read, so a row cannot
    /// be quoted at one tier and paid at another. Infallible now that every role has a job.
    pub fn kit_choice(
        &self,
        config: &crate::equipment_config::EquipmentConfig,
    ) -> crate::equipment_config::KitChoice {
        self.kit
            .clone()
            .unwrap_or_else(|| config.default_kit(self.target.kit_job()))
    }
}

/// **WHAT A SHED TOOK HANDS OFF** - a labor row. (The crafting bench is the sim's to staff, zeroed
/// before the shed and refilled after it, so the shed never takes a bench hand.)
#[derive(Debug, Clone, PartialEq)]
pub enum ShedSubject {
    /// A source or a band-wide standing role.
    Row(LaborTarget),
}

impl ShedSubject {
    /// Whether two subjects name the same thing — the dedup [`LaborAllocation::normalize`] does so
    /// three hands off one crew read as one loss rather than three.
    pub fn same_subject(&self, other: &Self) -> bool {
        match (self, other) {
            (ShedSubject::Row(left), ShedSubject::Row(right)) => left.same_source(right),
        }
    }

    /// The labor target this subject names.
    pub fn row(&self) -> Option<&LaborTarget> {
        match self {
            ShedSubject::Row(target) => Some(target),
        }
    }
}

/// **HANDS ONE `normalize` TOOK OFF A ROW** — what [`LaborAllocation::normalize`] hands its caller
/// so the caller can say so (`docs/plan_standing_upkeep.md` §2.2).
///
/// The band could not field what it was holding, so the shedding pass took `lost` workers off
/// `subject` and left `remaining` there. **[`Self::remaining`] is the whole of the difference
/// between a trim and a lapse**: above zero the source is still worked by a smaller crew, at
/// [`NO_CREW_ON_THIS_ACTIVITY`] the row is gone and its declared build goes with it on the next prune.
///
/// It carries the subject by value rather than the whole [`LaborAssignment`] because a trimmed row
/// is **still in the allocation** — handing back a copy of a live row would put a second, instantly
/// stale reading of its crew in the caller's hands, and the caller's one job is to name the crew
/// this pass left.
#[derive(Debug, Clone, PartialEq)]
pub struct ShedCrew {
    /// The source, role or bench the hands came off.
    pub subject: ShedSubject,
    /// How many workers this pass took — the whole crew, on a row it dropped outright.
    pub lost: u32,
    /// What is still staffed there, [`NO_CREW_ON_THIS_ACTIVITY`] when the row did not survive.
    pub remaining: u32,
}

impl ShedCrew {
    /// **Did the crew survive with a hand on it?** — the one test that decides which feed line this
    /// shed gets, named so neither caller re-spells the comparison.
    ///
    /// **Its two readings differ by subject, and the caller must not collapse them.** A row at zero
    /// is **gone**, its declared build with it; a bench at zero is **stalled** — the recipe, the
    /// progress and the drawn pile all stand, and re-staffing resumes. Nothing is destroyed, so the
    /// two states cannot share a status token.
    pub fn row_survived(&self) -> bool {
        self.remaining > NO_CREW_ON_THIS_ACTIVITY
    }
}

/// **HOW MANY SPARE KEEPERS IS NONE** — the value [`ShedFacts::spare_roadwork_keepers`] is tested
/// against, named so step 3 reads as *"is there a keeper the bill does not need"* rather than as an
/// arbitrary comparison with zero.
const NO_SPARE_KEEPERS: u32 = 0;

/// **A SITE THAT OWES NO KEEPING** — [`SourceShedFacts::keeping_need`]'s zero, named so step 8 reads
/// as *"does this row keep anything"*.
const NO_KEEPING_NEED: f32 = 0.0;

/// **IS THE NEXT HAND OFF THIS ROW ONE ITS KEEPING DOES NOT NEED?** — `workers − 1 >= keeping_need`,
/// with no rounding of the need (`docs/plan_site_crews.md` §2.6). A crew of 5 on a site needing 4.0
/// has one hand above the line; the same crew on a site needing 4.2 has none, because the hand that
/// would go is part of the keeping.
fn hands_above_keeping(workers: u32, keeping_need: f32) -> bool {
    workers.saturating_sub(ONE_WORKER) as f32 >= keeping_need
}

/// **THE SMALLEST CREW A ROW CAN BE THINNED FROM.** Step 5 never empties a row, so a row of one has
/// nothing it can give: taking that hand is step 6 or lower, where *something ends*.
const SMALLEST_THINNABLE_CREW: u32 = 2;

/// **THE HAND ONE PASS OF THE SHEDDING WALK TAKES.** The walk re-runs after every hand, because the
/// picture changes with each one, so every step takes exactly this many — named at the one site that
/// spells it as a subtraction rather than as a loop bound.
const ONE_WORKER: u32 = 1;

/// **NO LESSON IS AT STAKE ON THIS ROW** — the reading every step but the fifth hands
/// [`LaborAllocation::least_productive_row_ordered_by`], which makes that level constant and leaves
/// those steps the **three**-level comparison `priority → pays → yield`, ties to the earliest row.
/// (Four levels is step 5's own ordering; it is the only step that asks about a lesson.)
///
/// **The priority level is new, so this is not the ordering those steps used to run**: until the
/// player's mark reached the shedding walk they compared `pays_any_account → yield_per_worker` alone.
///
/// Named rather than a bare `false` at the call site because the literal there would read as *"this
/// row is not learning"* — a claim about the row — when what it says is *"this step does not ask"*.
const NO_LESSON_AT_STAKE: bool = false;

/// **A ROW WITH NOBODY ON IT BRINGS NOTHING HOME PER HEAD** — what
/// [`LaborAllocation::yield_per_worker`] answers for an unstaffed row instead of dividing by zero.
/// No step of the shedding order names such a row, and a `NaN` would poison every comparison it
/// entered.
const NOTHING_PER_WORKER: f32 = 0.0;

/// **THE AMOUNT A ROW HAS TO EXCEED TO COUNT AS PAYING AN ACCOUNT** — the bar
/// [`LaborAllocation::pays_any_account`] holds each of the three published accounts to. Strictly
/// greater, so a row credited exactly nothing is a row that pays nothing, in every account alike.
const PAYS_NOTHING: f32 = 0.0;

/// **WHAT THE SHEDDING ORDER ASKS ABOUT THE GROUND UNDER ONE ROW** — the facts a row's *source*
/// carries that [`LaborAllocation`] does not hold and cannot derive. Resolved by
/// `systems::labor::advance_labor_allocation`, which has the world, and handed to
/// [`LaborAllocation::normalize`] index-aligned to [`LaborAllocation::assignments`].
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct SourceShedFacts {
    /// **This source is still teaching the faction something** — the rung it stands on names a
    /// knowledge the faction has not completed, and the row's floor leaves a lesson to be earned
    /// (`intensification::learn_multiplier`). The progress a thinned crew gives up there is
    /// invisible to the yield figure the choice is otherwise made on, so step 5 passes such a row
    /// over.
    ///
    /// **It is a LEVEL of step 5's ordering, not a filter on its candidates**
    /// ([`LaborAllocation::least_productive_row_passing_over_lessons`]) — a learner ranks last among
    /// equals, and when every candidate is learning the level is constant and one of them still
    /// gives. It sits **beneath** the player's own [`SourcePriority`], so a row marked `Low` gives
    /// even while it is learning; above the rank it silenced the mark outright.
    pub accruing_knowledge: bool,
    /// **This source carries work on its ladder** — an improvement finished or in flight, i.e.
    /// `forage::patch_at_risk_cost` / `fauna::herd_at_risk_cost` above
    /// [`crate::intensification::RUNG_UNSTARTED`]. It is the whole line between step 6 (*nothing was
    /// invested here*) and step 9 (*something was*).
    pub improved: bool,
    /// **THE HANDS THIS ROW'S OWN CREW SPENDS KEEPING ITS SITE** — the site's keeping need in hands
    /// (`docs/plan_site_crews.md` §2.1, §2.6): its share of the bill over what one of its hands
    /// delivers keeping. Fractional, and **not** capped at the crew — a crew short of its need is
    /// the row's `⚠`, not a smaller need.
    ///
    /// It is the line the shed splits the row at. Step 5 thins only a hand **above** it
    /// (`workers − 1 >= keeping_need`), so thinning never causes rot; a hand below it goes at step 8,
    /// after every Roadwork keeper below demand. `0` on a site that owes nothing — a wild patch, a
    /// free-floor working, a role row.
    ///
    /// ⛔ **STRUCK AT THE RATE THE BAND CAN ACTUALLY ARM, NEVER AN OPTIMISTIC ONE.** The shed runs
    /// before the band's tools are settled, so the rate is the as-if-equipped one only where the
    /// band's own stock covers the site's whole claim at it, and the bare rate otherwise — the
    /// retired spare-keeper gate's conservative direction: it may keep a hand the site could spare,
    /// and never thins one the keeping needs.
    pub keeping_need: f32,
}

/// **WHAT THE SHEDDING ORDER NEEDS AND THE ALLOCATION DOES NOT HOLD** — the keeping demand, a threat
/// reading and the per-source facts above, resolved once per band per turn by
/// `systems::labor::advance_labor_allocation` and handed to [`LaborAllocation::normalize`].
///
/// **The caller resolves the facts; `normalize` decides the order.** One place walks the eleven
/// steps, so the order cannot be half-known at two seams — which is why this is a bag of readings
/// rather than a policy the caller hands in.
///
/// [`Self::default`] is *"a band nothing threatens, with no spare keepers and neither improvement nor
/// lesson on any row"* — the state a hand-rolled fixture is in.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct ShedFacts {
    /// One entry per row, **index-aligned to [`LaborAllocation::assignments`]**. A short vector reads
    /// as [`SourceShedFacts::default`] for the rows it does not cover, so a fixture may state only
    /// the rows it is about.
    pub sources: Vec<SourceShedFacts>,
    /// **Hands on [`LaborTarget::Roadwork`] the band's road keeping bill does not need** — what
    /// step 3 spends before anything that costs output. Measured against the allocation as the
    /// player left it, before a single hand is shed. Roadwork is the one keeping **pool** left
    /// (`docs/plan_site_crews.md` §1); a site's keeping hands sit inside its own row and are split
    /// at [`SourceShedFacts::keeping_need`] instead.
    pub spare_roadwork_keepers: u32,
}

impl ShedFacts {
    /// This row's source facts, or [`SourceShedFacts::default`] where the caller stated none.
    fn source(&self, index: usize) -> SourceShedFacts {
        self.sources.get(index).copied().unwrap_or_default()
    }

    /// Keep the vector aligned when [`LaborAllocation::normalize`] drops a row out of the middle of
    /// `assignments` — the same removal `last_yields` takes, for the same reason.
    fn forget_row(&mut self, index: usize) {
        if index < self.sources.len() {
            self.sources.remove(index);
        }
    }
}

/// **WHAT THE WALK PICKED** — a row of `assignments` by index.
///
/// Separate from [`ShedSubject`] on purpose: this is an *index into a vector the walk is about to
/// mutate*, which must not escape [`LaborAllocation::normalize`], while `ShedSubject` is what the
/// caller is told afterwards and outlives the row it names.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum ShedPick {
    Row(usize),
}

/// **THE KEY EVERY *LEAST PRODUCTIVE* STEP ORDERS ON**, in one place so a row and the bench cannot be
/// ranked by two different rules.
///
/// Lexicographic, top to bottom. Each level is a `bool` or an enum rather than a term in a sum: see
/// the ban on combined scores on [`LaborAllocation::least_productive_row`].
struct ShedRank {
    /// The player's own mark. **Outermost, always** — see [`SourcePriority`].
    priority: SourcePriority,
    /// Is there a lesson here to lose? A learner ranks **last** among equals, so it is passed over.
    /// [`NO_LESSON_AT_STAKE`] for every step but the fifth.
    learning: bool,
    /// Does this candidate pay into any account at all — food, fodder or materials?
    pays_any_account: bool,
    /// What one hand here is bringing home.
    yield_per_worker: f32,
}

impl ShedRank {
    fn cmp_key(&self, other: &Self) -> std::cmp::Ordering {
        self.priority
            .cmp(&other.priority)
            // **A LESSON RANKS LAST**, so `false < true` is the passing-over: a candidate with
            // nothing left to teach gives before one that still does.
            .then_with(|| self.learning.cmp(&other.learning))
            .then_with(|| self.pays_any_account.cmp(&other.pays_any_account))
            .then_with(|| self.yield_per_worker.total_cmp(&other.yield_per_worker))
    }
}

/// **A SCOUTING RANGE OF NOTHING** - no tiles past the band's local range, so no Scout row.
pub const NO_SCOUTING_RANGE: u32 = 0;

/// **THE SHEDDING ORDER** — which row gives when a band cannot field what it is holding. One variant
/// per step, declared in the order they are walked, so the whole list can be read top to bottom in
/// one place (`docs/plan_standing_upkeep.md` §2.9).
///
/// **It fires only at zero slack.** Idle hands absorb a shrinking pool by themselves, so this is an
/// edge-case handler for a band that is fully committed — not a standing policy, which is why the
/// order is decided here and there is no config lever competing with it.
///
/// # THE THREE BANDS, AND THE SHARP LINE IS BETWEEN THE SECOND AND THE THIRD
///
/// - **Nothing is lost** (2–4): a role stops, or a pool loses a hand it was not spending.
/// - **Output falls, nothing ends** (5): a crew thins. The row, its improvement and its declared build
///   all stand.
/// - **Something ends** (6–11): a row is emptied and dropped, or the keeping goes short.
///
/// **Thinning beats emptying, and that line is the whole design.** The builders have been a
/// band-level pool since `docs/plan_standing_upkeep.md` §2.5, so taking a hand off a source
/// mid-build does not slow that build at all — only **emptying** the row does, because an entry
/// requires a row (§3.2) and dropping the row drops the entry. The cliff is emptying, never
/// building.
///
/// # ⛔ THE STEP THAT USED TO FIRE WAS "WHATEVER THE PLAYER TOUCHED LAST"
///
/// [`LaborAllocation::set_assignment`] removes the row it edits and re-pushes it at the **end** of
/// `assignments`, and this pass used to trim from the end — so the crew a player had just raised was
/// always first to be cut. Raising a Field's tenders `2 → 3` on the turn an elder died took the
/// worker straight back off the row the player had just chosen, which reads as the game ignoring the
/// order. Nothing in the list below is positional, and that is deliberate: **list position must
/// never be the shedding order again**, because the position a player controls is silently
/// overwritten by the act of editing the row.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ShedStep {
    /// **3 — a Roadwork keeper above the keeping demand.** The bill is still met in full, so nothing
    /// rots. Roadwork is the only keeping **pool**: a site's own keeping hands sit inside its row,
    /// and a hand above that line is step 5's (`docs/plan_site_crews.md` §2.6).
    SpareKeeper,
    /// **5 — thin the least-productive worked source that has two or more hands**, on the player's
    /// rank, then the lesson, then least yield *per worker*. A source still accruing knowledge is
    /// passed over — a **level** of that ordering rather than a filter on it, so a row the player
    /// marked `Low` gives even while it is learning. This never empties a row, and it takes only a
    /// hand **above that site's keeping need** ([`SourceShedFacts::keeping_need`]), so it never
    /// causes rot.
    ///
    /// **THE CRAFTING BENCH IS A CANDIDATE HERE TOO**, on the same levels, whenever it holds
    /// [`SMALLEST_THINNABLE_CREW`] or more. It is not a row and not a [`LaborTarget`], but it spends
    /// the same pool — so it is ranked, never given a step of its own above or below the rows. A step
    /// boundary sits **above** the player's rank by construction, and a bench in its own step would
    /// mean a `Low`-marked bench outliving a `High`-marked source purely by step order.
    ThinLeastProductive,
    /// **6 — empty the least-productive source carrying no improvement and no declared build.** The row
    /// ends, and nothing invested ends with it.
    EmptyUnimproved,
    /// **8 — a keeper below the demand.** Improvements begin to rot, which is gradual and
    /// recoverable. A **Roadwork** keeper first — a lost road is re-earned by traffic alone, with no
    /// command typed and no crew staffed, where a feral patch wants a `Cultivate` and a shed herd is
    /// gone — **then a site hand below its keeping need**, least-productive improved site first
    /// (`docs/plan_site_crews.md` §2.6).
    ///
    /// ⛔ **A SITE HAND HERE NEVER EMPTIES ITS ROW.** Only a row with two or more hands is a
    /// candidate: its last hand is the row itself, and emptying an improved row is step 9's (or
    /// step 10's, with a declared build) — thinning beats emptying, at the keeping line as everywhere.
    NeededKeeper,
    /// **9 — empty the least-productive improved source with no declared build.** Worse than step 8:
    /// an improved source with no take crew still owes its upkeep and now pays nothing, where rot is
    /// gradual and recoverable.
    EmptyImproved,
    /// **10 — empty a source carrying a declared build.** The row drops and the declaration goes with
    /// it on the next [`LaborAllocation::prune_builds`].
    EmptyQueued,
    /// **Terminal — the band is down to a single worker on a single row.** Take it; the row ends.
    ///
    /// Steps 6, 9 and 10 partition every staffed *source* row between them and steps 1–4, 7, 8 and
    /// 11 name every staffed *role* row, so the walk above is already total. This arm says so out
    /// loud rather than looping forever if it ever stops being.
    LastHand,
}

/// Retained per-source food-yield telemetry for one labor assignment this turn (derived, not
/// persisted). `actual` = the provisions the source actually produced this turn; `sustainable` =
/// the provisions it could yield *without drawing down its stock*. Forage is inexhaustible in
/// today's model so its `sustainable` is defined equal to `actual`; a Hunt's `sustainable` is the
/// herd's net regrowth this turn (`net_biomass_delta(..).max(0) × provisions_per_biomass`, scaled
/// by the same output multiplier). A per-turn `actual > sustainable` is the (client-derived)
/// overhunting signal — a *leading* flow indicator, distinct from the stock-based `ecology_phase`.
///
/// `workers_needed` = the **minimum** assigned workers that would have produced the same take — the
/// **overstaffing** signal. A source's take is `min(production, workers × per_worker_capacity)`; when
/// the binding constraint is NOT labor, the extra workers were idle. It is
/// `ceil(actual / per_worker_capacity)` clamped into `[1, assigned]` when anything was taken, else
/// `0`. `workers_needed < assigned` ⇒ the source is overstaffed (client flags the wasted labor).
/// **Derived at every rung** since slice 7 — the hardcoded `1` a managed source used to report
/// (`TENDED_SOURCE_WORKERS_NEEDED`) claimed one worker could carry home whatever the land offered, so
/// "max N useful here" read `1` on a Field paying ten workers' worth.
///
/// `wasted` = **the understaffing signal, the exact mirror of `workers_needed`'s overstaffing one**:
/// `production − actual`, the food this source offered that the crew could not collect (`0` when
/// collection was not the binding constraint). *Production* is what the source hands over this turn —
/// the policy ceiling at rungs 1–2, the managed rate at rung 3 — and *collection* is
/// `workers × per_worker_capacity`, so the two signals answer the two halves of "is this source
/// correctly staffed?": `workers_needed < workers` ⇒ drop some, `wasted > 0` ⇒ add some. Derived
/// per-turn; on rung 3 (a Field) it is genuinely food left standing, on the drawn-down plant rungs it
/// stays in the stock and regrows, and **on any animal rung it is `0`** — a hunt kills *whole
/// animals* (slice 8) and keeps every one, so nothing it kills is left to rot. On an animal source
/// *production* is the biomass of the animals **killed**, not the escapement the herd could have
/// spared: an animal you didn't kill was never produced, it is still alive
/// (`fauna::forecast_production_and_take`).
///
/// `overdraws` = **does this take draw the stock below what it sustains** — THE ⚠ ([`take_overdraws`]),
/// answered by the sim
/// rather than derived by the client from `actual > sustainable`. That comparison stopped working when
/// the hunt began taking whole animals (slice 8): a Sustain hunt is **escapement to `K/2`**, so it
/// lands the herd exactly on its most-productive biomass and is *sustainable by construction* — but it
/// pays in **lumps** (nothing for 6 turns, then a whole mammoth), so `actual > sustainable` fires on
/// every kill turn. A ⚠ on the turn you correctly harvest a mammoth trains the player to ignore the
/// one signal that matters. So `sustainable` keeps reporting the honest **long-run MSY rate** ("this
/// herd sustains ~0.78/turn on average"), `actual` swings — that swing is *true*, and it is the
/// mechanic — and this flag says whether the take overdraws at all. It is false at any floor on or
/// above the food peak and for every managed rung-3 source; below the peak it is **also** a question
/// about the crew, because a floor these hands cannot reach is a floor nothing is drawn below. See
/// [`take_overdraws`], which is the only thing that may write this field.
///
/// `realized` = **the steady headline yield**, a **FORWARD PROJECTION**: the average food/turn this
/// source will deliver over the next `labor_config.yield_average_horizon_turns` turns, computed by
/// simulating the herd/patch forward from its CURRENT state under the assignment's policy + worker
/// count ([`crate::fauna::project_realized_hunt`] / [`crate::forage::project_realized_forage`]). A
/// **pure function of state** — no history, no persistence — so the assign-time seed and the
/// resolved row compute the identical number (exact forecast == actual, true no-jump). It is
/// simulated **rate-based, without the kill-credit bank**: the bank only quantises *when* whole
/// animals arrive, never the N-turn total, so projecting the smooth policy rate gives the smooth
/// average directly. That is the whole point — the lumpy bank-quantised take is what `actual`
/// already reports, and averaging the instantaneous `sustainable_yield(current biomass)` instead
/// would *sawtooth* with the biomass (drops one body per kill, regrows between). So on a mammoth's
/// six wait turns `actual` is `0` and on the seventh it spikes, while `realized` reads flat ≈
/// `MSY`. A self-terminating policy (Eradicate/Deplete) breaks the projection early and divides by
/// the turns actually simulated, so it reads the rate it delivers *while the source lasts* rather
/// than a horizon-diluted average. On a **continuous** source (forage patch / Field) the projection
/// reuses `forage_take` directly. `actual` and the ledger identity are unchanged — this is a
/// parallel steady value, added beside them, never replacing them.
///
/// `arrivals` = **when the food actually lands** — the other half of the same question `realized`
/// answers, from the same forward simulation run **WITH** the kill-credit bank
/// ([`crate::fauna::project_arrivals_hunt`] / [`crate::forage::project_arrivals_forage`]). Index
/// `i` is the food delivered `i + 1` turns from now, over `labor_config.arrivals_horizon_turns`
/// turns; `0.0` where nothing lands. `realized` deliberately *omits* the bank because the bank
/// decides **when** a whole animal arrives and not **how much** arrives over the window; this is
/// the value that keeps the timing. So a big-game Sustain hunt reads a lumpy schedule (six zeros,
/// then a mammoth) whose total is ≈ `realized × horizon`, while a forage patch — or fast game whose
/// MSY clears a body every turn — is positive in every slot, which is a **continuous** source
/// correctly rendered as a solid run. Projected from the source's **post-take** state, so slot 0 is
/// genuinely the *next* delivery and not the one this turn already paid.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SourceYield {
    pub actual: f32,
    pub sustainable: f32,
    pub wasted: f32,
    pub workers_needed: u32,
    pub overdraws: bool,
    /// The steady headline per-turn yield — the forward-projected average food/turn over the next
    /// `labor_config.yield_average_horizon_turns` turns, a pure function of the source's current state.
    /// See the struct-level doc above.
    pub realized: f32,
    /// **The share of [`Self::realized`] (and of `arrivals`) the home band can EAT before it spoils** -
    /// `1` unless a far hunt's aged packs outrun the band's meals ([`crate::work_party::CaravanForecast::eaten_fraction`]).
    /// `realized` is the row's DISPLAY figure and carries the walk's rot alone; everything that VALUES
    /// the source (the runway, the need clock, the shed order, a seat's herd pricing) reads
    /// [`Self::eaten_realized`] and [`Self::eaten_arrival`].
    pub eaten_fraction: f32,
    /// **The discrete arrival schedule** — `arrivals[i]` = the food landing `i + 1` turns from now,
    /// `labor_config.arrivals_horizon_turns` entries long, `0.0` on a turn nothing lands. See the
    /// struct-level doc above.
    ///
    /// **There is deliberately NO fodder arrivals schedule.** `arrivals` is a *larder* concept — it
    /// answers *"when does food land so my people eat"*, a question with a consumption clock ticking
    /// against it. Nothing consumes the fodder store on a per-turn clock the way people eat, so a
    /// per-turn arrival timetable for it would answer a question nobody is asking. The omission is
    /// a decision, not an oversight (`docs/plan_hunt_yield_model.md` §9).
    pub arrivals: Vec<f32>,
    /// **Fodder this source produced this turn** — the feed-currency twin of [`SourceYield::actual`],
    /// and *literally* the `min(production, collection)` the band's
    /// `FODDER` [`LocalStore`] was credited with on this turn's resolution (issue #449). Reported,
    /// never recomputed: a readout that re-derived its own number would drift from what the band was
    /// actually paid, and the credit is part of
    /// what it was paid.
    ///
    /// **Plant-only, and that is structural rather than a gap**: no animal pays fodder
    /// ([`crate::fauna_config::YieldAccounts`] carries the component, the roster never populates it),
    /// so every hunt row reports an honest `0.0`. What this field exists for is the opposite case — a
    /// **sown hay Field** (`flora_config.json`'s `hay_grass`: no provisions, positive fodder) whose
    /// compact readout said `+0.00` while it fed the band's herds every turn.
    ///
    /// **It is NOT food income.** `PopulationCohortState.food_income` stays `Σ actual` and must never
    /// include this — fodder credits the band's `FODDER` store and never touches the larder, so
    /// folding it in would break the larder identity
    /// `larder_delta == food_income − food_consumption − spoiled − left_behind + received − sent`.
    ///
    /// **There is deliberately NO `realized_fodder` twin.** The plant web's forward projection is
    /// food-only (`forage::plant_food_only`) and fodder is paid by the plant web **alone**,
    /// so a projected-fodder field would be a constant zero on the only web that can pay it — dead
    /// weight the client would have to fall back off anyway. The client reads the actual.
    ///
    /// **No [`YieldRange`] fodder bounds either**, for a sharper reason: every forage row reports
    /// [`YieldRange::certain`] — no engagement, no retreat, no fight, nothing stochastic anywhere on
    /// the plant web — so a fodder band would be a point at every source that could ever carry one.
    pub fodder: f32,
    /// **The MATERIALS this source credited this turn**, one entry per material id (arc #527) — the
    /// account a cash crop and an inedible quarry are paid *entirely* in, and the third thing a
    /// harvest of `B` biomass pays.
    ///
    /// **Reported, never recomputed.** It is exactly what
    /// [`crate::materials_config::credit_material_yield`] returned at the credit site, so a readout
    /// states the deposit rather than re-deriving it — the same discipline [`Self::fodder`] carries,
    /// and it matters more here: the credit skips a sub-quantum amount and an unknown material, and
    /// neither skip is visible to a second derivation.
    ///
    /// **EMPTY IS "NO ROW", NOT ZERO.** Most sources pay no material at all, and a client renders one
    /// row per entry — a published `0` would read as a source that pays badly rather than one that
    /// pays in something else. It is why this is a vector of named amounts and not a scalar.
    ///
    /// **Never summed into one number**, on any surface: that is the retired trade-goods axis under a
    /// new name. And never into `food_income` — a material is not food, exactly as [`Self::fodder`]
    /// is not.
    pub materials: Vec<crate::materials_config::MaterialPayoff>,
    /// **The band around [`SourceYield::actual`]** — *"6–11, likely 9"*
    /// (`docs/plan_hunt_through_combat.md` §6.4). See [`YieldRange`].
    pub range: YieldRange,
    /// **THE MEAT HALF of [`Self::actual`]** — provisions this source paid by *killing something*
    /// (`docs/plan_pen_standing_yield.md` §5).
    ///
    /// # ⛔ ONE ROW PER HERD, SPLIT ON THE ROW
    ///
    /// A kept herd pays in two ways at once — the cull, and the milk it gives for standing there —
    /// and both land in the same larder from the same source. **They do not get a second
    /// [`SourceYield`] row**: a herd is one source, and a second row would double-count in
    /// `PopulationCohortState::food_income`, which is `Σ actual` and one side of the pinned larder
    /// identity. So `actual` stays the total and this pair states what it is made of.
    ///
    /// It is deliberately a **published split rather than a subtraction the client performs**: the
    /// itemized readout renders `meat` and `standing` as two lines, and a reader that derived one of
    /// them as `actual − other` would be re-implementing an accounting rule in a language with no
    /// tests over it. `meat + standing == actual` is an invariant of the arms that write them.
    ///
    /// Every plant row and every wild hunt row reports the whole of `actual` here, because nothing
    /// but a *kept* herd can pay the other way.
    pub meat: f32,
    /// **THE STANDING HALF of [`Self::actual`]** — provisions this source paid **without anything
    /// being killed**: milk and eggs, at the species' `standing_yield.provisions_per_head`
    /// (`docs/plan_pen_standing_yield.md`). See [`Self::meat`] for why the split is published rather
    /// than derived.
    ///
    /// **The material half of the same standing yield is in [`Self::materials`]**, merged with the
    /// take's own rows exactly as the food halves are merged into `actual` — a fleece and a hide are
    /// both *fibre this band was credited this turn*, and splitting the material account by which
    /// half paid it would be a second axis nothing renders.
    ///
    /// `0.0` on every source that is not a kept herd committed to standing output, which is every
    /// source until a player pays for a `set_herd_output`.
    pub standing: f32,
    /// **THE HANDS THIS ROW'S CREW SPENT KEEPING ITS SITE** (`docs/plan_site_crews.md` §2.1) —
    /// fractional, this row's own share of the site's bill, never the site's total across bands
    /// (that is the source's `upkeep_hands`). The resolved turn writes the settled split
    /// (`site_keeping`); a pre-commit seed writes the prospective one. `0` on a row that keeps
    /// nothing.
    #[serde(default)]
    pub keep_hands: f32,
}

/// **The distribution a [`SourceYield`]'s `actual` sits in the middle of**, in the same currency and
/// the same units (`docs/plan_hunt_through_combat.md` §6.4).
///
/// A hunt has two stochastic stages — the quarry's retreat (`fauna::animals_that_stay`) and the
/// fight's per-unit attack rolls — so a **pre-commit** row states an expectation, not a promise, and
/// this is the band the sim will actually pay inside. A **resolved** row is a fact rather than a
/// forecast, so it reports [`YieldRange::certain`]: the take has happened and there is no
/// distribution left.
///
/// **It is an ANSWER, not a term the client composes**, and that follows the boundary rule
/// `.claude/rules/core_sim/yield-forecast.md` already draws: the take goes through
/// `fauna::quantise_animal_take`'s `floor()`, so a band on the animals brought down is **not** a band
/// on the food — on a slow breeder both bounds routinely land on the same whole animal and the range
/// is a point at a staffing where the underlying draw genuinely varies. Publishing `wariness` and
/// the blow roll as terms instead would put a second, non-linear copy of the model in a language with
/// no tests over it, which is the same reason `regrowthSamples` ships sampled.
#[derive(Debug, Clone, Copy, PartialEq, Default, Serialize, Deserialize)]
pub struct YieldRange {
    /// The pessimistic bound on the provisions component.
    pub low: f32,
    /// The optimistic bound on the provisions component.
    pub high: f32,
}

impl YieldRange {
    /// A row that produced nothing.
    pub const ZERO: Self = Self {
        low: 0.0,
        high: 0.0,
    };

    /// **A range that is a point** — what a *resolved* row reports (the take happened; there is
    /// nothing left to be uncertain about), and what a *forecast* row reports wherever no stage is
    /// stochastic: the whole plant web (no engagement, no retreat, no fight), a pen, and a species
    /// held at `wariness 0`. Since slice 7 authored the roster's wariness
    /// (`docs/plan_hunt_through_combat.md` §3.1) a **wild hunt's** forecast is no longer one of
    /// them.
    pub fn certain(provisions: f32) -> Self {
        Self {
            low: provisions,
            high: provisions,
        }
    }
}

impl SourceYield {
    /// The steady yield the band can actually EAT - [`Self::realized`] less the aged packs it cannot
    /// eat before they spoil. What every reader that values the source reads.
    pub fn eaten_realized(&self) -> f32 {
        self.realized * self.eaten_fraction
    }

    /// What lands `slot + 1` turns from now, as the band can eat it ([`Self::eaten_realized`]'s twin).
    pub fn eaten_arrival(&self, slot: usize) -> f32 {
        self.arrivals.get(slot).copied().unwrap_or(0.0) * self.eaten_fraction
    }

    /// A source that has produced nothing: the row every assignment starts each turn's resolution
    /// with (so an arm that bails — out of range, module lost, herd gone — leaves a correct 0-yield
    /// row), and the row a freshly-staffed assignment carries until it is seeded from its pre-commit
    /// forecast (`set_source_yield`) or resolved by a turn.
    pub const ZERO: Self = Self {
        actual: 0.0,
        sustainable: 0.0,
        wasted: 0.0,
        workers_needed: 0,
        // Nothing was taken, so nothing was overdrawn.
        overdraws: false,
        // Nothing was taken, so the steady average is zero too.
        realized: 0.0,
        // Nothing is capped by what the band eats where nothing lands.
        eaten_fraction: 1.0,
        // …nor in the feed currency: nothing was harvested, so nothing was foddered.
        fodder: 0.0,
        // Nothing was harvested, so nothing was made of anything. An **empty** list, not a row of
        // zeros — see [`SourceYield::materials`]. `Vec::new` allocates nothing, so this stays a
        // `const`.
        materials: Vec::new(),
        // Nothing is coming either. An **empty** schedule, not a run of zeros: a source with no row
        // has not been projected at all, and the client renders "no data" rather than "famine".
        // `Vec::new` allocates nothing, so this stays a `const`.
        arrivals: Vec::new(),
        // Nothing was taken, so there is nothing to be uncertain about either.
        range: YieldRange::ZERO,
        // Nothing was killed and nothing was milked — the two halves of the nothing above.
        meat: 0.0,
        standing: 0.0,
        // Nobody kept anything.
        keep_hands: crate::fauna::NO_HANDS,
    };
}

/// **The craft quality one batch came out at** — the grade the bench selected, and the absolutes it
/// declared.
///
/// **The effects are resolved at CRAFT TIME and carried, not looked up later**, which is what makes
/// *"the grade is fixed at craft time and never moves"* structural rather than remembered: a recipe
/// retuned under a running world cannot re-grade a sled already in the band's hands, and neither can
/// the recipe being swapped off the bench. It is the same reason [`DrawnInputs`] carries its reading.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct BatchGrade {
    /// The grade id the draw selected — a `characteristic_bands` name (`poor` / `fair` / `good` /
    /// `excellent`), because there is **one quality ladder for the whole game**: the same four words
    /// rate the hide and the sled made out of it. The readout's word.
    pub id: String,
    /// The absolutes this grade declares, copied from the recipe at the moment of the craft.
    pub effects: Vec<crate::equipment_config::EquipmentEffect>,
}

/// **One batch of an item a band owns** — a count of interchangeable units, what they were made at,
/// and the condition spent on the one currently in hand.
///
/// **Ten spears made together wear together**: the batch carries **one** wear number, and it is the
/// unit in use that is spending it. A batch of `count` therefore holds `count ×
/// starting_durability` of life, spent one unit at a time — crossing the durability retires a unit
/// and starts the next, exactly as a fractional flow becomes an event on a whole-unit crossing.
///
/// **Idle stock wears only in the open** (#1077). Work charges a batch that went out; a unit nobody
/// holds lies spare and weathers at `logistics_config.json` -> `weathering.gear_open_life_turns`
/// ([`BandEquipment::weather_open`], `crate::weathering`), unless a storehouse's roof is over it - so
/// a stockpile ahead of a hard season is a real strategy that wants a store.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct EquipmentBatch {
    /// Whole units left in this batch, the one in hand included. A batch that reaches `0` is
    /// removed rather than kept at zero, so *"does the band own one"* is a question about presence.
    pub count: u32,
    /// The [`crate::equipment_config::EquipmentTier`] id these units were made at.
    pub tier: String,
    /// The craft grade, or `None` for a **start-stocked** unit: a shipped kit has a tier but was
    /// never on anyone's bench, so it has no grade to carry.
    pub grade: Option<BatchGrade>,
    /// Condition spent on the unit currently in hand, on the config's 0–100 scale. Kept strictly
    /// below the tier's `starting_durability` while `count > 0`.
    pub wear: f32,
}

/// **A band's TOE, as BATCHES** — what it owns of each consumable item and how worn the unit in hand
/// is (the TOE, `docs/plan_early_game_labor.md` → "Equipment / TOE",
/// `docs/plan_hunt_through_combat.md` §4.8). What each item does, how long each tier lasts and what
/// wears it are config ([`crate::equipment_config::EquipmentConfig`]).
///
/// > **AN ABSENT ENTRY IS *NOT OWNED*.** It used to read as a *full* item, which was correct for
/// > exactly as long as nothing could make a second spear: crafting can introduce an item a band has
/// > never had, and the old reading made that state unrepresentable. Every spawn and restore path
/// > therefore **inserts explicitly** — `spawn_profile_population`, both expedition-outfitting paths
/// > in `bin/server.rs`, and `sim_state.rs` — and
/// > [`crate::equipment_config::EquipmentConfig::start_stocked_items`] is what they stock.
///
/// **A spawn inserts `count: 1` per item, at the tier that ships known, and that is what preserves
/// the shipped opening exactly**: one unit is one item's `starting_durability`, which is the life
/// the game has always had. A count above 1 is something crafting bought — counts do **not**
/// multiply the shipped kit's life.
///
/// An item is **equipped while some batch's wear is strictly below its tier's
/// `starting_durability`**; with none left the role steps down to its unequipped tier and stays
/// there until a bench makes another.
///
/// **Wear is charged for USE, never for turns elapsed** (`docs/plan_denial_raid.md` §1.2) — a turn
/// clock would charge an idle march the same as a slaughter and make denial free. **Each item has its
/// own quantum** ([`crate::equipment_config::WearQuantum`]): spears and traps wear per **animal
/// killed**, the sled per **biomass hauled home from a hunt**, baskets per **biomass gathered**. The
/// ledgers are independent by construction, so a band that only hunts wears no baskets and one that
/// only gathers wears no sled.
///
/// **Persisted** (`SimState`'s `BandRecord::equipment`) — a checkpoint that forgot how worn your
/// spears were would silently re-stock them on rollback.
#[derive(Component, Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct BandEquipment {
    /// Batches per item id. A `BTreeMap` rather than a `HashMap` so the checkpoint and the wire
    /// serialize in a stable order — a rollback that reordered this would diff as a change every
    /// frame — and a `Vec` inside it because batch order is insertion order, which is what makes
    /// *"the most worn first, earliest batch on a tie"* a deterministic rule.
    batches: std::collections::BTreeMap<String, Vec<EquipmentBatch>>,
    /// **Whole units this band has WORN OUT, per item and PER TIER**, ever. Monotonic; only
    /// [`Self::wear_item`] raises it, and that seam already holds the tier of the unit it is
    /// destroying, so the key costs nothing to record.
    ///
    /// **It exists because a batch that runs out of units is REMOVED**, so *"the sled broke"* and
    /// *"we have never had a sled"* are the same empty ledger — and they are not the same sentence to
    /// a player. Without this the panel's `Worn out` wording is unrepresentable and every count of
    /// zero has to read as *never made*, which is wrong for exactly the item the player just lost.
    ///
    /// **The TIER is part of the key because it is the fact `wear_item` actually holds**, and a
    /// per-tier record can always be summed where an item-wide one could never be split again. The
    /// one reader, [`Self::retired_of`], sums it: the `Worn out` / `Never made` split asks only
    /// *whether* anything broke. The saved shape is this map, so it rides `BandRecord::equipment`.
    ///
    /// An item with no entry has retired none. **Not gameplay**: nothing in the sim branches on it,
    /// and it must not become a repair discount or a durability bonus — it is the readout's memory.
    retired: std::collections::BTreeMap<String, std::collections::BTreeMap<String, u32>>,
    /// **THE CONDITION EACH ITEM WAS CHARGED, PER TURN, over the last `wear_forecast.window_turns`
    /// turns** (#778) - the rate behind the "coming up" craft suggestions. One slot per turn, oldest
    /// first; [`Self::wear_item`] writes the condition it charged into the newest slot, and
    /// [`Self::open_wear_slot`] (the per-turn system) opens the next and drops the slots beyond the
    /// window.
    ///
    /// **Recorded at the one seam every wear charge passes through**, so it is exactly what the
    /// ledger was charged and cannot drift from it. **Not gameplay**: only the suggestion forecast
    /// reads it, through [`Self::wear_rate`]. It rides `BandRecord::equipment` with the rest of the
    /// ledger; a splinter's ledger is built empty and so measures its own.
    wear_window: std::collections::VecDeque<std::collections::BTreeMap<String, f32>>,
    /// **THE PART OF [`Self::wear_window`] CHARGED IN BATTLE**, slot for slot: opened and trimmed with
    /// it, written only by [`Self::wear_item_in_battle`]. Read through [`Self::battle_wear_rate`], it
    /// splits an item's shown use into fighting and work. A battle charge is in both windows, so the
    /// total is still `wear_window`'s.
    battle_wear_window: std::collections::VecDeque<std::collections::BTreeMap<String, f32>>,
}

/// Add `charged` condition on `item` to the newest slot of a wear window.
fn add_to_newest_slot(
    window: &mut std::collections::VecDeque<std::collections::BTreeMap<String, f32>>,
    item: &str,
    charged: f32,
) {
    if let Some(slot) = window.back_mut() {
        *slot.entry(item.to_string()).or_default() += charged;
    }
}

/// **Which units a removal takes first** — the two answers to two different questions:
/// *which unit is handed over* ([`BandEquipment::take_units`], freshest first) and *which unit is
/// left behind* ([`BandEquipment::shed_units`], most worn first).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum UnitOrder {
    FreshestFirst,
    MostWornFirst,
}

impl BandEquipment {
    /// **A fully start-stocked band** — one unit of every item some kit carries, at that item's
    /// default tier and unworn.
    ///
    /// It is what a spawn inserts, and it is also the **fresh reference ledger** every
    /// quarry-scoring and roster-quoting surface resolves against (`kit_supplying`,
    /// `quarry_default_hunt_kit`, the published kit roster, a launch forecast): *which* kit supplies
    /// a stat is a property of quarry × roster and must not move as one band wears its gear down.
    ///
    /// **`Default` is an EMPTY ledger and now means "owns nothing"**, so a site that wants the fresh
    /// tier has to say so with this — which is precisely the flip, made impossible to miss.
    ///
    /// **A SPAWN wants [`Self::start_stocked_owned`]** — this one leaves every batch *ungraded*,
    /// which is right for a reference (a scoring pass reads stats, and a grade name is a label) and
    /// wrong for gear a band actually owns and a ledger names out loud.
    pub fn start_stocked(config: &crate::equipment_config::EquipmentConfig) -> Self {
        let mut stocked = Self::default();
        for (id, item) in config.start_stocked_items() {
            stocked.stock(id, ONE_UNIT, &item.default_tier().id, None);
        }
        stocked
    }

    /// **This ledger, plus one fresh unit of every item of `kit` it holds no live unit of.**
    ///
    /// What a row's kit ASK is priced on: the ask states the kit a crew would need, and pricing it
    /// on the band's own empty shelf made it zero precisely when the kit was missing (bare hands
    /// are no use against a quarry they cannot wound, so no hand was "useful", so the row named
    /// nothing). An item the band does hold live keeps its own batches and tiers, so a row the band
    /// can arm asks exactly what it did. The unit is the default tier, ungraded, as
    /// [`Self::start_stocked`] stocks it.
    pub fn with_kit_stocked(
        &self,
        config: &crate::equipment_config::EquipmentConfig,
        kit: &crate::equipment_config::KitChoice,
    ) -> Self {
        let mut stocked = self.clone();
        for id in kit.uses() {
            if stocked.live_units(id, config) > NO_LIVE_UNITS {
                continue;
            }
            if let Some(item) = config.item(id) {
                stocked.stock(id, ONE_UNIT, &item.default_tier().id, None);
            }
        }
        stocked
    }

    /// **What an ABSENT COMPONENT reads as** — [`Self::start_stocked`] sized to a party of
    /// `workers`, ungraded.
    ///
    /// A band with no `BandEquipment` at all has no ledger rather than an empty one, and the four
    /// readers of that state (`advance_labor_allocation`, `advance_expeditions`,
    /// `snapshot/capture.rs`, `snapshot/population.rs`) agree it reads as *outfitted* — **what every
    /// spawn path inserts**. Since [`Self::start_stocked_owned`] began stocking a party's worth,
    /// one unit each no longer says that: under
    /// [`crate::equipment_config::EquipmentConfig::coverage`] it arms one person and sends the rest
    /// of a hand-rolled fixture's band out bare-handed. This keeps the four fallbacks meaning what
    /// they say.
    ///
    /// **The grades are still absent, and that is the split with `start_stocked_owned`**: a band
    /// that never had a ledger has no craft history to name, so the fallback states the stock and
    /// nothing about its quality.
    pub fn start_stocked_for(
        config: &crate::equipment_config::EquipmentConfig,
        workers: f32,
    ) -> Self {
        let mut stocked = Self::default();
        for (id, item) in config.start_stocked_items() {
            stocked.stock(
                id,
                config.start_stock_units(item, workers),
                &item.default_tier().id,
                None,
            );
        }
        stocked
    }

    /// **What a band or a detached party actually OWNS at spawn** — [`Self::start_stocked`] with
    /// every batch stamped with the grade a bare-handed craft of that item comes out at
    /// ([`crate::recipes_config::RecipesConfig::anchor_grade_for_item`]).
    ///
    /// **A start-stocked unit IS an anchor-grade craft, so it says so.** A spawn stocks the item's
    /// default tier (`equipment.md` → *"every item's opening tier is `plain`"*) and `validate`
    /// requires the anchor grade to agree with the tier each recipe makes — the two perform
    /// identically, and the ledger simply was not saying which. An unstamped batch published a bare
    /// `×1` beside rows reading `×3 good`, which is indistinguishable from a panel that failed to
    /// draw something.
    ///
    /// **The NAME only; the effects payload stays empty.** A start-stocked unit's stats come from
    /// the tier and must keep coming from there — the grade name is a label `validate` already ties
    /// to those numbers, not a second home for them. An empty grade payload resolves through
    /// [`crate::equipment_config::LiveItem::effect_entry`] exactly as `None` does, so the shipped
    /// opening is unchanged by construction.
    ///
    /// An item no recipe makes keeps `None`: there is no crafted equivalent to claim. Every shipped
    /// start-stocked item has a recipe, so that is unreachable today.
    ///
    /// # A PARTY'S WORTH, not one unit — and that is why this one takes a head count
    ///
    /// A unit arms `workers_per_unit` people
    /// ([`crate::equipment_config::EquipmentConfig::coverage`]), so one unit of everything is one
    /// armed hunter and sixteen bare hands on the shipped band. It stocks
    /// `ceil(workers × start_stock_fraction / workers_per_unit)`
    /// ([`crate::equipment_config::EquipmentConfig::start_stock_units`]) — a party's worth plus the
    /// opening reserve that keeps the first break from disarming anyone.
    ///
    /// **[`Self::start_stocked`] takes no head count and still stocks one unit each**, deliberately:
    /// it is the fresh *reference* ledger every quarry-scoring and roster-quoting surface resolves
    /// against, where only liveness is read and a count would be noise.
    pub fn start_stocked_owned(
        equipment: &crate::equipment_config::EquipmentConfig,
        recipes: &crate::recipes_config::RecipesConfig,
        materials: &crate::materials_config::MaterialsConfig,
        // **The party's WORKERS, not its head count.** Children and elders hold nothing; the people
        // a kit has to reach are the ones who go out on a job.
        workers: f32,
    ) -> Self {
        let mut stocked = Self::default();
        for (id, item) in equipment.start_stocked_items() {
            let grade = Self::anchor_grade(recipes, materials, id);
            stocked.stock(
                id,
                equipment.start_stock_units(item, workers),
                &item.default_tier().id,
                grade,
            );
        }
        stocked
    }

    /// **The grade a batch nobody crafted is stamped with** — the band a bare-handed craft of this
    /// item comes out at ([`crate::recipes_config::RecipesConfig::anchor_grade_for_item`]), NAME
    /// only, with an empty effects payload.
    ///
    /// One home, because two paths hand a band gear it did not make: a spawn
    /// ([`Self::start_stocked_owned`]) and the player's opening loadout
    /// ([`crate::starting_loadout`]). A second copy of this resolution is a second answer to *"what
    /// quality is a thing that was never crafted"*, free to drift from the one `validate` ties to
    /// the shipped tier's numbers.
    ///
    /// `None` for an item no recipe makes: there is no crafted equivalent to claim.
    pub fn anchor_grade(
        recipes: &crate::recipes_config::RecipesConfig,
        materials: &crate::materials_config::MaterialsConfig,
        item: &str,
    ) -> Option<BatchGrade> {
        recipes
            .anchor_grade_for_item(item, materials)
            .map(|band| BatchGrade {
                id: band.to_string(),
                effects: Vec::new(),
            })
    }

    /// **Add a batch of `count` units** — a spawn's start kit, or the bench delivering a finished
    /// craft. Unworn, because nothing has used it yet.
    ///
    /// This is the **one** seam in the sim that adds condition, and it is what ends *"start-stocked
    /// and NOT craftable"*: running dry stopped being a one-way door the moment a bench could
    /// replace the thing. It never touches an existing batch — *"the next ten are their own batch"*
    /// is what keeps a fresh craft from averaging into a half-spent pile.
    pub fn stock(&mut self, item: &str, count: u32, tier: &str, grade: Option<BatchGrade>) {
        self.stock_worn(item, count, tier, grade, 0.0);
    }

    /// [`Self::stock`] with condition already spent on the unit in hand (the config's 0-100 scale,
    /// kept below the tier's `starting_durability` by the caller): how a scenario opens a band
    /// holding gear near the end of its life.
    pub fn stock_worn(
        &mut self,
        item: &str,
        count: u32,
        tier: &str,
        grade: Option<BatchGrade>,
        wear: f32,
    ) {
        if count == 0 {
            return;
        }
        self.batches
            .entry(item.to_string())
            .or_default()
            .push(EquipmentBatch {
                count,
                tier: tier.to_string(),
                grade,
                wear,
            });
    }

    /// Every batch this band holds, item by item in id order — the checkpoint's and the wire's
    /// iteration.
    pub fn batches(&self) -> impl Iterator<Item = (&str, &[EquipmentBatch])> {
        self.batches
            .iter()
            .map(|(id, batches)| (id.as_str(), batches.as_slice()))
    }

    /// **This item's batches**, in insertion order — empty for one the band does not own. The
    /// direct lookup beside [`Self::batches`]'s full walk, so a per-item readout does not scan the
    /// whole ledger once per item.
    pub fn batches_of(&self, item: &str) -> &[EquipmentBatch] {
        self.batches
            .get(item)
            .map(Vec::as_slice)
            .unwrap_or_default()
    }

    /// **Take a detached party's kit off this ledger** — for every item the party's kit uses,
    /// `ceil(party_workers ÷ workers_per_unit)` units, freshest first ([`Self::take_units`]), and
    /// return them as the party's own ledger, worn as they are. A ledger short of an item gives what
    /// it holds; **nothing is minted**. The one rule for how a party is equipped: the launch takes
    /// it, and every forecast that quotes a party before launch previews it ([`Self::party_issue`]),
    /// so the quote and the party that leaves cannot disagree.
    pub fn take_party_issue(
        &mut self,
        equipment: &crate::equipment_config::EquipmentConfig,
        kit: &crate::equipment_config::KitChoice,
        party_workers: u32,
    ) -> BandEquipment {
        let mut party = BandEquipment::default();
        for item in kit.uses() {
            let workers_per_unit = equipment
                .item(item)
                .map_or(1, |definition| definition.workers_per_unit.max(1));
            let wanted = party_workers.div_ceil(workers_per_unit);
            self.issue_item_to(item, wanted, &mut party);
        }
        party
    }

    /// **Hand `units` whole units of one `item` to a detached party's ledger, freshest first,
    /// worn as they are** - the per-item seam under both a kit's issue ([`Self::take_party_issue`])
    /// and a marching unit's requested weapons (`army::march`). Short stays short: nothing is
    /// minted. Returns the units that actually left.
    pub fn issue_item_to(&mut self, item: &str, units: u32, party: &mut BandEquipment) -> u32 {
        let batches = self.take_units(item, units);
        let issued = batches.iter().map(|batch| batch.count).sum();
        party.place_batches(item, batches);
        issued
    }

    /// **The kit a detached party would be issued from this ledger**, without taking it — the
    /// preview [`Self::take_party_issue`] answers on a copy.
    pub fn party_issue(
        &self,
        equipment: &crate::equipment_config::EquipmentConfig,
        kit: &crate::equipment_config::KitChoice,
        party_workers: u32,
    ) -> BandEquipment {
        self.clone().take_party_issue(equipment, kit, party_workers)
    }

    /// **Take `count` whole units of `item` OUT of this ledger, FRESHEST FIRST** — the moving half
    /// of a band split and of a splinter's outfitting take ([`crate::starting_loadout`]).
    ///
    /// # ⛔ FRESHEST FIRST — the best units leave, and that is the OPPOSITE of the wear order
    ///
    /// [`Self::wear_item`] spends the **most worn** batch first, because a band uses up the thing
    /// nearest the end of its life before opening a fresh one. This removal deliberately inverts
    /// that: a new venture is outfitted properly, so the splinter walks out with the best gear the
    /// band has and the parent keeps the worn stock. Two different questions — *which unit is being
    /// used* and *which unit is being handed over* — so they get two different answers rather than
    /// one shared "order" that happens to serve neither.
    ///
    /// Batches leave in ascending `wear`, ties broken by **earliest insertion index**, so the rule
    /// is deterministic against a ledger holding two equally-fresh batches. The last batch is
    /// **split** when `count` falls inside it: the returned batch carries that batch's `tier`,
    /// `grade` and `wear` verbatim, because a batch is a quantity of interchangeable units and half
    /// of it is still those units at exactly that condition.
    ///
    /// Emptied batches are pruned and the item key is removed when its vec empties, matching
    /// [`Self::restore_batches`]' convention — *"does the band own one"* stays a question about
    /// presence.
    ///
    /// Returns **what actually left**, which is short of `count` when the ledger is short: the
    /// availability question is the caller's, asked with [`Self::count_of`].
    pub fn take_units(&mut self, item: &str, count: u32) -> Vec<EquipmentBatch> {
        self.remove_units(item, count, UnitOrder::FreshestFirst)
    }

    /// **Remove `count` whole units of `item`, MOST WORN FIRST** — what a band LEAVES BEHIND when it
    /// walks farther than it can ferry and its packs are full (`crate::band_carry`). The band carries
    /// its best gear, so the units nearest the end of their life are the ones dropped: the
    /// [`Self::wear_item`] order (descending `wear`, earliest insertion index on a tie), and the exact
    /// inverse of [`Self::take_units`]. Same split-the-last-batch and pruning rules; returns what
    /// actually left.
    pub fn shed_units(&mut self, item: &str, count: u32) -> Vec<EquipmentBatch> {
        self.remove_units(item, count, UnitOrder::MostWornFirst)
    }

    /// **Every whole unit the band holds**, across every item and batch — bench tools included.
    pub fn total_units(&self) -> u32 {
        self.batches
            .values()
            .flat_map(|batches| batches.iter().map(|batch| batch.count))
            .sum()
    }

    fn remove_units(&mut self, item: &str, count: u32, order_by: UnitOrder) -> Vec<EquipmentBatch> {
        let mut taken = Vec::new();
        if count == 0 {
            return taken;
        }
        let Some(batches) = self.batches.get_mut(item) else {
            return taken;
        };
        let mut order: Vec<usize> = (0..batches.len()).collect();
        // `total_cmp` rather than `partial_cmp().unwrap()`: a NaN wear is unrepresentable today
        // (`wear_item` refuses a non-finite charge) and a total order keeps it that way without a
        // panic seam. Ties break on the earliest insertion index in BOTH orders.
        order.sort_by(|left, right| {
            let by_wear = batches[*left].wear.total_cmp(&batches[*right].wear);
            let by_wear = match order_by {
                UnitOrder::FreshestFirst => by_wear,
                UnitOrder::MostWornFirst => by_wear.reverse(),
            };
            by_wear.then(left.cmp(right))
        });
        let mut remaining = count;
        for index in order {
            if remaining == 0 {
                break;
            }
            let batch = &mut batches[index];
            let units = remaining.min(batch.count);
            if units == 0 {
                continue;
            }
            batch.count -= units;
            remaining -= units;
            taken.push(EquipmentBatch {
                count: units,
                tier: batch.tier.clone(),
                grade: batch.grade.clone(),
                wear: batch.wear,
            });
        }
        batches.retain(|batch| batch.count > 0);
        if batches.is_empty() {
            self.batches.remove(item);
        }
        taken
    }

    /// **The receiving half of [`Self::take_units`]** — append `batches` to what this band already
    /// owns of `item`, verbatim.
    ///
    /// **Appended, never merged**, on [`Self::stock`]'s rule and for its reason: a batch carries one
    /// wear number, so folding an arriving batch into a standing one would re-condition both. An
    /// empty vec is a no-op, and a zero-count batch is dropped rather than stored as a husk.
    pub fn place_batches(&mut self, item: &str, batches: Vec<EquipmentBatch>) {
        let arriving: Vec<EquipmentBatch> = batches
            .into_iter()
            .filter(|batch| batch.count > 0)
            .collect();
        if arriving.is_empty() {
            return;
        }
        self.batches
            .entry(item.to_string())
            .or_default()
            .extend(arriving);
    }

    /// Restore an item's batches verbatim — the checkpoint's setter. Not for gameplay: the only
    /// gameplay-side mutations are [`Self::wear_item`], which can never *reduce* wear, and
    /// [`Self::stock`], which is a spawn or the bench delivering a finished item.
    pub fn restore_batches(&mut self, item: &str, batches: Vec<EquipmentBatch>) {
        if batches.is_empty() {
            self.batches.remove(item);
        } else {
            self.batches.insert(item.to_string(), batches);
        }
    }

    /// **Condition spent on the units the band still holds** — the sum of every batch's `wear`.
    ///
    /// **A retired unit is not counted**, because a batch that ran out of units is gone: this reads
    /// what is *in hand*, which is what a wear-charge assertion over a single unbroken batch wants
    /// and what the *"how much of this quantum was charged"* arithmetic divides.
    pub fn wear_of(&self, item: &str) -> f32 {
        self.batches
            .get(item)
            .map(|batches| batches.iter().map(|batch| batch.wear).sum())
            .unwrap_or(0.0)
    }

    /// **Whole units of `item` the band owns**, across every batch — the count a *"turns left"*
    /// readout and a stockpiling decision both need.
    pub fn count_of(&self, item: &str) -> u32 {
        self.batches
            .get(item)
            .map(|batches| batches.iter().map(|batch| batch.count).sum())
            .unwrap_or(0)
    }

    /// **Whole units of `item` a party could actually be handed** — [`Self::count_of`] restricted to
    /// batches with condition left.
    ///
    /// **This is what COVERAGE counts** ([`crate::equipment_config::EquipmentConfig::coverage`]):
    /// how many people the band can arm is a question about units in usable condition, not about
    /// units owned. The two agree for every batch the sim can currently produce — [`Self::wear_item`]
    /// retires a unit the moment its condition is spent, so a batch with `count > 0` always has wear
    /// left — and they are still written apart, because the predicate is the claim being made and a
    /// future repair or salvage state that parked a spent unit in the ledger would silently arm
    /// somebody with it.
    pub fn live_units(&self, item: &str, config: &crate::equipment_config::EquipmentConfig) -> u32 {
        let Some(def) = config.item(item) else {
            return 0;
        };
        self.batches
            .get(item)
            .map(|batches| {
                batches
                    .iter()
                    .filter(|batch| {
                        batch.wear < def.tier_or_default(&batch.tier).starting_durability
                    })
                    .map(|batch| batch.count)
                    .sum()
            })
            .unwrap_or(0)
    }

    /// **Whole units of `item` that BREAK over `turns` turns of `wear_per_turn` condition** — the
    /// items a band will actually lose over a look-ahead, as opposed to the fractional wear every
    /// unit in hand carries. A worn unit is still in hand until its durability runs out.
    ///
    /// It is read off the ledger's own consumption step ([`Self::charge_condition`]) run on a
    /// clone, one turn's wear at a time, so the units counted are exactly the ones real wear would retire: the most worn
    /// batch first, a crossing retiring a unit and starting the next. The real ledger is untouched.
    pub fn breaking_within(
        &self,
        item: &str,
        wear_per_turn: f32,
        turns: u32,
        config: &crate::equipment_config::EquipmentConfig,
    ) -> u32 {
        let mut after = self.clone();
        for _ in 0..turns {
            after.charge_condition(config, item, wear_per_turn);
        }
        self.count_of(item).saturating_sub(after.count_of(item))
    }

    /// **The batch actually in use** — the **most worn** one that still has condition, earliest on a
    /// tie.
    ///
    /// Worst-first is what makes the stock run out **one batch at a time** rather than all at once,
    /// which is what makes *"turns left"* a real readout; and because the same batch answers for the
    /// party's tier ([`crate::equipment_config::EquipmentConfig::live_item`]), what the party is
    /// priced at is always what the party is spending.
    ///
    /// **An item the config does not carry has no serving batch**, rather than an immortal one: a
    /// kit cannot reference one (validate rejects it), so this arm is reachable only by a band
    /// restored from a checkpoint written against a config that has since dropped the item.
    pub(crate) fn serving_batch(
        &self,
        item: &str,
        config: &crate::equipment_config::EquipmentConfig,
    ) -> Option<&EquipmentBatch> {
        let def = config.item(item)?;
        self.serving_index(item, def)
            .map(|index| &self.batches[item][index])
    }

    /// The index of [`Self::serving_batch`] within the item's own `Vec`.
    fn serving_index(
        &self,
        item: &str,
        def: &crate::equipment_config::ItemDefinition,
    ) -> Option<usize> {
        let batches = self.batches.get(item)?;
        batches
            .iter()
            .enumerate()
            .filter(|(_, batch)| {
                batch.count > 0 && batch.wear < def.tier_or_default(&batch.tier).starting_durability
            })
            // The greatest wear wins; `>` rather than `>=` keeps the earliest batch on a tie, the
            // same tie-break the kit roster's file order uses.
            .max_by(|(_, a), (_, b)| {
                a.wear
                    .partial_cmp(&b.wear)
                    .unwrap_or(std::cmp::Ordering::Equal)
            })
            .map(|(index, _)| index)
    }

    /// **Does the band still have condition in this item?** — half of the effective predicate, never
    /// the whole of it. **Strictly below** the tier's `starting_durability`, so a unit worn exactly
    /// to its limit is spent: the cliff lands on the turn the last charge is used, not one turn
    /// later.
    ///
    /// **Crate-private on purpose.** Whether that condition is *serving* also depends on whether the
    /// party's chosen kit reaches for the item at all, and
    /// [`crate::equipment_config::KitChoice::item_live`] is the one place the two halves are joined. A
    /// caller that could ask this directly would be a second way to ask the question — and the one
    /// that silently re-arms a party sent out with no kit.
    pub(crate) fn has_condition(
        &self,
        item: &str,
        config: &crate::equipment_config::EquipmentConfig,
    ) -> bool {
        self.serving_batch(item, config).is_some()
    }

    /// Remaining condition on the unit in hand, clamped at `0` — the wire readout, and the number a
    /// player watches run down. **`0` for an item the band does not own**, which is the flip: an
    /// absent entry is not a fresh item.
    pub fn remaining(&self, item: &str, config: &crate::equipment_config::EquipmentConfig) -> f32 {
        let Some(def) = config.item(item) else {
            return 0.0;
        };
        self.serving_batch(item, config).map_or(0.0, |batch| {
            (def.tier_or_default(&batch.tier).starting_durability - batch.wear).max(0.0)
        })
    }

    /// **Charge `item` for `uses` of its own quantum**, against the batch in hand. One entry point
    /// for every item, so no item can grow a private flooring rule: a non-finite or negative `uses`
    /// reads as **no use**, because a degenerate take must never *restore* a kit.
    ///
    /// **A crossing retires a unit rather than the batch.** Wear past the tier's durability consumes
    /// the unit in hand and carries the remainder onto the next one, so ten spears really are ten
    /// spears' worth of life; a batch that runs out of units is dropped, and the charge stops there
    /// rather than spilling onto stock that never went out.
    ///
    /// A no-op for an item the band does not own or the config does not carry — there is no rate to
    /// bill at, and inventing one would be a silent second source for a number that lives in config.
    pub fn wear_item(
        &mut self,
        config: &crate::equipment_config::EquipmentConfig,
        item: &str,
        quantum: crate::equipment_config::WearQuantum,
        uses: f32,
    ) -> &mut Self {
        self.charge_wear(config, item, quantum, uses);
        self
    }

    /// [`Self::wear_item`] for a strike landed in battle: the same charge, recorded in
    /// [`Self::battle_wear_window`] as well, so the readout can tell fighting from work (hunting spends
    /// the same quantum).
    pub fn wear_item_in_battle(
        &mut self,
        config: &crate::equipment_config::EquipmentConfig,
        item: &str,
        quantum: crate::equipment_config::WearQuantum,
        uses: f32,
    ) -> &mut Self {
        if let Some(charged) = self.charge_wear(config, item, quantum, uses) {
            add_to_newest_slot(&mut self.battle_wear_window, item, charged);
        }
        self
    }

    /// The body both charges share: spend the condition, keep the `retired` memory and record the
    /// wear window. Returns the condition charged, `None` when nothing was.
    fn charge_wear(
        &mut self,
        config: &crate::equipment_config::EquipmentConfig,
        item: &str,
        quantum: crate::equipment_config::WearQuantum,
        uses: f32,
    ) -> Option<f32> {
        let def = config.item(item)?;
        // **THE CALLER NAMES WHAT IT IS PAYING FOR, and an item not worn by it pays nothing.** An
        // item may declare several quanta ([`crate::equipment_config::ItemDefinition::wear`]), so
        // the amount is no longer a property of the item alone — reading a single rate off the
        // definition would bill a `Tame` at the butchering rate the moment handling gear grew its
        // second entry. `None` is the same no-op as an item the band does not own.
        let wear = def.wear_for(quantum)?;
        let charged = usable_uses(uses) * wear.amount;
        if charged <= 0.0 {
            return None;
        }
        let consumed = self.consume_condition(def, item, charged)?;
        // **The readout's memory, written on the one seam that destroys a unit.** See the field's
        // docs: an emptied batch is removed, so without this the panel could not say *"worn out"*.
        if consumed.retired > 0 {
            *self
                .retired
                .entry(item.to_string())
                .or_default()
                .entry(consumed.tier)
                .or_default() += consumed.retired;
        }
        self.record_wear(item, charged);
        Some(charged)
    }

    /// **CHARGE `charged` CONDITION TO THE BATCH IN HAND** - the consumption step `wear_item` and
    /// the wear forecast share ([`Self::charge_condition`]). Wear past the tier's durability
    /// consumes the unit in hand and carries the remainder onto the next one; a batch that runs out
    /// of units is dropped and the charge stops there rather than spilling onto stock that never
    /// went out. `None` when the band has no batch in condition to charge.
    ///
    /// **Touches neither the readout's `retired` memory nor the wear window** - those are
    /// `wear_item`'s, so the forecast can run this on a clone without recording anything.
    fn consume_condition(
        &mut self,
        def: &crate::equipment_config::ItemDefinition,
        item: &str,
        charged: f32,
    ) -> Option<ConsumedCondition> {
        let index = self.serving_index(item, def)?;
        let batches = self.batches.get_mut(item)?;
        let batch = &mut batches[index];
        let durability = def.tier_or_default(&batch.tier).starting_durability;
        batch.wear += charged;
        let mut retired = 0u32;
        while batch.count > 0 && batch.wear >= durability {
            batch.count -= 1;
            batch.wear -= durability;
            retired += 1;
        }
        // **The tier is read off the batch being spent**, before it can be dropped - this seam knows
        // which tier it is destroying, so the readout never has to guess one later.
        let tier = batch.tier.clone();
        if batch.count == 0 {
            batches.remove(index);
            if batches.is_empty() {
                self.batches.remove(item);
            }
        }
        Some(ConsumedCondition { retired, tier })
    }

    /// **WEATHER THE `open` UNITS OF `item` THE ISSUE ORDER LEAVES OVER** (#1077): gear lying spare
    /// in the open wears out without being used, `durability / life` per unit per turn at the
    /// durability of the tier really lying there. The ledger issues the most worn batch first
    /// ([`Self::serving_index`]), so the units left over are the tail of that order - the least
    /// worn batch is charged first. A batch that wears past its tier's durability retires a unit and
    /// carries the remainder, the consumption step wear uses, and the retirement is remembered for the
    /// readout. **Not the wear window**: weather is no work, so the wear rate a forecast reads and a
    /// bench's cost never see it. Returns the units' worth of condition lost (whole units retired
    /// and the fraction of the one in hand).
    pub fn weather_open(
        &mut self,
        config: &crate::equipment_config::EquipmentConfig,
        item: &str,
        open: u32,
        life: f32,
    ) -> f32 {
        let Some(def) = config.item(item) else {
            return 0.0;
        };
        if open == 0 || !life.is_finite() || life <= 0.0 {
            return 0.0;
        }
        let Some(batches) = self.batches.get_mut(item) else {
            return 0.0;
        };
        let mut order: Vec<usize> = (0..batches.len())
            .filter(|&index| {
                batches[index].count > 0
                    && batches[index].wear
                        < def
                            .tier_or_default(&batches[index].tier)
                            .starting_durability
            })
            .collect();
        // Issue order: the most worn first (ties to the earlier batch); the tail is spare.
        order.sort_by(|&a, &b| {
            batches[b]
                .wear
                .partial_cmp(&batches[a].wear)
                .unwrap_or(std::cmp::Ordering::Equal)
        });
        let mut remaining = open;
        let mut lost = 0.0_f32;
        let mut retired: Vec<(String, u32)> = Vec::new();
        for &index in order.iter().rev() {
            if remaining == 0 {
                break;
            }
            let batch = &mut batches[index];
            let durability = def.tier_or_default(&batch.tier).starting_durability;
            if durability <= 0.0 {
                continue;
            }
            let units = remaining.min(batch.count);
            remaining -= units;
            let charged = units as f32 * durability / life;
            lost += charged / durability;
            batch.wear += charged;
            let mut gone = 0u32;
            while batch.count > 0 && batch.wear >= durability {
                batch.count -= 1;
                batch.wear -= durability;
                gone += 1;
            }
            if gone > 0 {
                retired.push((batch.tier.clone(), gone));
            }
        }
        batches.retain(|batch| batch.count > 0);
        if batches.is_empty() {
            self.batches.remove(item);
        }
        for (tier, gone) in retired {
            *self
                .retired
                .entry(item.to_string())
                .or_default()
                .entry(tier)
                .or_default() += gone;
        }
        lost
    }

    /// **THE KIT AS NEXT TURN OPENS**: a clone of the ledger charged each item the condition it lost per turn over the wear
    /// window ([`Self::wear_rate`]), through the ledger's own consumption step, so a shelf read off it holds the units the
    /// turn's wear leaves live. The real ledger is never touched.
    pub fn after_a_turns_wear(&self, config: &crate::equipment_config::EquipmentConfig) -> Self {
        let mut after = self.clone();
        for item in self.batches.keys() {
            let rate = self.wear_rate(item);
            if rate > 0.0 {
                after.charge_condition(config, item, rate);
            }
        }
        after
    }

    /// **CHARGE `item` a raw amount of CONDITION through the ledger's own consumption step** - the
    /// forecast's spend ([`crate::craft_suggestions`]), run on a clone. Records nothing: no
    /// `retired` memory, no wear window.
    pub(crate) fn charge_condition(
        &mut self,
        config: &crate::equipment_config::EquipmentConfig,
        item: &str,
        charged: f32,
    ) {
        let Some(def) = config.item(item) else {
            return;
        };
        if charged.is_finite() && charged > 0.0 {
            self.consume_condition(def, item, charged);
        }
    }

    /// Add `charged` condition to `item` in the newest wear slot, opening one when the window is
    /// empty (a ledger no turn system has touched yet).
    fn record_wear(&mut self, item: &str, charged: f32) {
        if self.wear_window.is_empty() {
            self.push_wear_slot();
        }
        add_to_newest_slot(&mut self.wear_window, item, charged);
    }

    /// One new slot in the wear window and its battle twin.
    fn push_wear_slot(&mut self) {
        self.wear_window.push_back(Default::default());
        self.battle_wear_window.push_back(Default::default());
    }

    /// **OPEN THE NEXT TURN'S WEAR SLOT** and drop the oldest beyond `window_turns` - the per-turn
    /// system's one call. Every band calls it once a turn, so the slot count is the turns recorded.
    pub fn open_wear_slot(&mut self, window_turns: u32) {
        self.push_wear_slot();
        while self.wear_window.len() > window_turns as usize {
            self.wear_window.pop_front();
            self.battle_wear_window.pop_front();
        }
    }

    /// **THE CONDITION `item` LOSES PER TURN**, averaged over the turns the window has recorded
    /// (never more than `window_turns`). `0` for an item never charged in the window - and for a
    /// ledger with no slot at all, which forecasts nothing.
    pub fn wear_rate(&self, item: &str) -> f32 {
        self.rate_over_window(&self.wear_window, item)
    }

    /// **THE PART OF [`Self::wear_rate`] CHARGED IN BATTLE**, over the same turns.
    pub fn battle_wear_rate(&self, item: &str) -> f32 {
        self.rate_over_window(&self.battle_wear_window, item)
    }

    /// `item`'s charge in `window`, per turn of the recorded wear window.
    fn rate_over_window(
        &self,
        window: &std::collections::VecDeque<std::collections::BTreeMap<String, f32>>,
        item: &str,
    ) -> f32 {
        if self.wear_window.is_empty() {
            return 0.0;
        }
        let charged: f32 = window.iter().filter_map(|slot| slot.get(item)).sum();
        charged / self.wear_window.len() as f32
    }

    /// How many turns the wear window has recorded (never more than `window_turns`).
    pub fn wear_turns_recorded(&self) -> usize {
        self.wear_window.len()
    }

    /// **Whole units of `item` this band has worn out**, ever, across every tier. `0` for an item it
    /// has never retired — including one it has never owned.
    ///
    /// Paired with [`Self::count_of`] it separates the two states a count of zero collapses:
    /// `count 0, retired > 0` is **worn out**, `count 0, retired 0` is **never made**.
    ///
    /// **The checkpoint carries it for free**: `SimState`'s `BandRecord::equipment` clones the whole
    /// [`BandEquipment`], so there is no restore setter beside [`Self::restore_batches`] to forget.
    pub fn retired_of(&self, item: &str) -> u32 {
        self.retired
            .get(item)
            .map(|tiers| tiers.values().sum())
            .unwrap_or(0)
    }

    /// **Charge every item in `kit` whose quantum is `quantum`.** The seam every wear site calls, and
    /// the reason a site cannot forget an item: it names the *quantum* it just spent, not the items,
    /// so an item added to a kit is charged without editing a single call site.
    ///
    /// **Only items the kit actually USES are charged**, which is the pairing that makes the
    /// bare-handed comparison free to run — otherwise running the comparison would consume the very
    /// kit it is being compared against.
    pub fn wear_kit(
        &mut self,
        config: &crate::equipment_config::EquipmentConfig,
        kit: &crate::equipment_config::KitChoice,
        quantum: crate::equipment_config::WearQuantum,
        uses: f32,
    ) -> &mut Self {
        // **The collect is a BORROW break, not a copy** — the filter reads `self.has_condition` and
        // the loop below needs `&mut self`, so the immutable borrow has to end first. The items
        // themselves are borrowed from `kit`, which the loop never touches, so nothing needs owning:
        // an earlier `.map(str::to_string)` here allocated a `String` per charged item purely to
        // satisfy a borrow that `&str` already satisfies.
        let items: Vec<&str> = kit
            .uses()
            .filter(|item| {
                config
                    .item(item)
                    .is_some_and(|def| def.wears_on(quantum))
                    // **WEAR RIDES THE SAME PREDICATE THAT CHOSE THE TIER.** A spent item is already
                    // paying its cost — the role has stepped down — so charging it again would let a
                    // ledger run arbitrarily far past its own durability, and any future
                    // repair/crafting would then have to buy back that invisible overdraft before the
                    // item came back at all. Pinned by
                    // `kit_selection::a_kitted_partys_own_wear_still_steps_it_down`.
                    && self.has_condition(item, config)
            })
            .collect();
        for item in items {
            self.wear_item(config, item, quantum, uses);
        }
        self
    }
}

/// What [`BandEquipment::consume_condition`] spent: the units it retired and the tier of the batch
/// it charged.
struct ConsumedCondition {
    retired: u32,
    tier: String,
}

/// **What a spawn stocks of each start-kit item: one.** One unit is one item's
/// `starting_durability`, which is the life the shipped game has always had — so the opening is
/// preserved exactly and a count above `1` is something crafting bought.
const ONE_UNIT: u32 = 1;

/// No live unit of an item held.
const NO_LIVE_UNITS: u32 = 0;

/// The uses a wear charge may actually bill for: non-finite or negative input reads as **no use**.
/// One helper for every item and every quantum, so none can grow its own flooring rule — a negative
/// take must never *restore* a kit, because nothing in this slice replenishes one.
fn usable_uses(uses: f32) -> f32 {
    if uses.is_finite() {
        uses.max(0.0)
    } else {
        0.0
    }
}

/// **What one draw of a recipe's inputs came out at** — fixed when the materials leave the store and
/// never touched again.
///
/// **The grade is resolved HERE, at draw time, and never moves.** It is not a taper: an item made
/// from the last good hide in the pile is that good however poor the pile gets while it is being
/// made, and a tool that runs dry mid-craft does not retroactively coarsen the thing on the bench.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct DrawnInputs {
    /// The amount-weighted average reading of everything drawn on the recipe's `reads` axis.
    /// `None` for a recipe that reads nothing (an alloy).
    pub reading: Option<f32>,
    /// The grade that reading selected, **after** the tool's quality ceiling. `None` for a recipe
    /// that declares no grades.
    pub grade: Option<String>,
    /// **What actually came out of the store**, one row per input material in the recipe's own input
    /// order — the pile a clear or a swap destroys.
    ///
    /// It is the **withdrawn** amount rather than the recipe's stated one, because a bench tool's
    /// `craft_material_efficiency` sits between them, and the readout that names what will be lost
    /// has to name what was really taken.
    pub withdrawn: Vec<DrawnMaterial>,
    /// **WHETHER THE ITEM WAS SET ASIDE WITH A BENCH TOOL IN HAND** - the tool's tier, quality ceiling
    /// and `craft_material_efficiency` applied. What the wear charge on completion is gated on.
    pub at_tool: bool,
    /// **The quality ceiling the item was worked under** - the bench tool's `quality_ceiling` when
    /// `at_tool`, else the bench material's bare-hand one. A copied output axis is capped by it,
    /// exactly as the grade's reading is.
    pub quality_ceiling: f32,
}

/// **One material's share of a draw** — a row of [`DrawnInputs::withdrawn`].
///
/// Distinct from [`MaterialDraw`], which is one *batch* of one material: a draw walks the store
/// worst-first and may take from several batches, and what the bench holds afterwards is the total.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct DrawnMaterial {
    /// The `materials.json` id — **generic**, `hide` and never `deer_hide`.
    pub material: String,
    /// What the store actually lost on this row, summed over every batch the draw touched.
    pub amount: Scalar,
    /// **The batches actually withdrawn**, each at its exact reading - what cancelling the order
    /// hands back to the store ([`LocalStore::deposit_material`]). `amount` is their total.
    pub batches: Vec<MaterialDraw>,
}

/// **ONE ITEM OF AN ORDER THAT HAS BEEN STARTED AND NOT FINISHED** - [`BenchOrder::items`].
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ItemInFlight {
    /// Worker-turns accrued toward the recipe's `work`. Fixed-point, so a slow bench accumulates.
    pub progress: Scalar,
    /// What was set aside for THIS item, its grade fixed at set-aside.
    pub drawn: DrawnInputs,
}

/// **WHO THE SIM STAFFED ON ONE ORDER** - the crafters holding the bench tool and the ones working by
/// hand. Restamped by every staffing; outside any intent equality.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct BenchCrew {
    pub at_tool: u32,
    pub by_hand: u32,
}

/// **WHERE THE STAFFABLE HANDS WENT BEFORE PASS 2 OPENED** - only a High order's first crafter is
/// staffed before pass 2, so this is what a crewless workable order was waiting behind. Restamped by every
/// staffing ([`crate::staffing::StaffedBand::apply_bench`]); persisted with the bench so a restored
/// world publishes the reason an uninterrupted one would.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct FirstCall {
    /// Scouts placed off the top of the pool.
    pub scouting: u32,
    /// Hands keeping ground the band already has (pass 1a).
    pub keeping: u32,
    /// Declared builds' first builders (pass 1b).
    pub building: u32,
    /// Hold crews of the take rows (pass 1b kitted, pass 1c bare): the hands that keep taking what
    /// regrows at the row's floor.
    pub holding: u32,
    /// High bench orders' first crafters (dealt after the builders, before any hold crew).
    pub crafting: u32,
    /// The staffable pool the passes dealt from.
    pub pool: u32,
}

impl FirstCall {
    /// Every hand dealt before pass 2.
    pub fn dealt(&self) -> u32 {
        self.scouting + self.keeping + self.building + self.holding + self.crafting
    }
}

/// **HANDS A TAKE ROW'S HOLD CREW GAVE UP TO ONE HIGH BENCH ORDER** - the row's pass-1 hold heads
/// without that order's first crafter less the row's with it. Restamped by every staffing
/// ([`crate::staffing::StaffedBand::apply_bench`]); the snapshot resolves the order's name.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct HoldLoss {
    /// The row whose hold crew came up short.
    pub target: LaborTarget,
    /// The bench order (queue index) that took the hands.
    pub order: usize,
    /// How many hands.
    pub hands: u32,
}

impl BenchCrew {
    /// Every crafter on the order.
    pub fn total(&self) -> u32 {
        self.at_tool + self.by_hand
    }
}

/// **A finished equipment batch waiting for the top of the next turn** — one row of
/// [`BandBench::finished`].
///
/// **Fully resolved when the bench finishes it**: the tier the faction could reach then, and the
/// grade's absolutes copied off the recipe then. Delivery
/// ([`crate::systems::deliver_bench_output`]) does no recipe or config lookup, so a recipe retuned
/// or a bench re-tasked between turns cannot change what arrives.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct FinishedBatch {
    /// The `equipment.json` item id.
    pub item: String,
    /// Whole units the pass made — the recipe output row's `amount`.
    pub count: u32,
    /// The tier the batch was made at.
    pub tier: String,
    /// The grade the draw fixed, its effects already copied — see [`BatchGrade`].
    pub grade: Option<BatchGrade>,
}

/// **ONE ORDER ON A BENCH'S QUEUE** — `recipe × count` (`docs/plan_crafting_and_materials.md` §7,
/// "The queue").
///
/// **Every order has a count.** The repeat-until-cleared job is retired: *"keep making cordage"* is
/// an order with a number on it, which is also what lets the craft suggestions net out what is
/// already coming ([`crate::craft_suggestions`]).
///
/// **The pass in flight belongs to the ORDER, not to the bench** — its progress and the pile it drew.
/// Every workable order on the bench is worked in the same turn, each staffed in the staffing passes
/// up to its own cap (`crafters_per_item` × the items it can work) and ranked by its own priority.
/// An order that is not workable — short of inputs, or its recipe or material is unusable — holds
/// its progress and pile at rest. Both live on the order rather than the bench so they travel with
/// it when the queue is reordered, and cancelling the order hands its set-aside batches back to the
/// store ([`BenchOrder::return_set_aside`]).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct BenchOrder {
    /// The recipe this order makes — an id from `recipes.json`, resolved at the command boundary.
    pub recipe_id: String,
    /// **How many items this order asks for** — finished passes, the same unit [`Self::made`]
    /// counts. Never below [`MIN_ORDER_COUNT`]: the command refuses a zero.
    pub count: u32,
    /// **How many items this order has finished** — the same count the bench tool's wear and the
    /// craft's lesson were charged, so a readout of one is a readout of the others. When it reaches
    /// [`Self::count`] the order leaves the queue.
    pub made: u32,
    /// **EVERY ITEM OF THIS ORDER STARTED AND NOT FINISHED**, oldest first. An item's inputs are set
    /// aside the turn a crafter starts it, all or nothing; cancelling the order returns them.
    pub items: Vec<ItemInFlight>,
    /// **THE ORDER'S OWN RANK** - default Normal for every new order. The parts of a kit order share
    /// one (setting it on any part sets the whole kit block).
    pub priority: SourcePriority,
    /// **THE CREW THE SIM STAFFED ON THIS ORDER**, restamped by every staffing. Outside intent
    /// equality (a fact), saved.
    pub crew: BenchCrew,
    /// **THE CAP THE STAFFING USED** - `crafters_per_item x items it could work`. Restamped with
    /// [`Self::crew`].
    pub crew_cap: u32,
    /// **THE HANDS THIS ORDER HAS LENT TO A HUNTING-BY-NEED CREW THIS TURN** - `0` at every turn
    /// boundary (`advance_crafting` clears it), so never persisted.
    #[serde(skip)]
    pub lent_to_hunt: u32,
    /// **WHETHER THE BAND'S OWN SIMS QUEUED THIS ORDER** rather than the player: auto-craft
    /// (`auto_craft::auto_craft_fill`, gated by [`BandBench::auto`]) or the chief queueing the gear
    /// his crews lack (`auto_craft::ensure_gear_order`, which runs with the band's switch off too;
    /// [`Self::by_chief`] tells the two apart). Every player-queued order (a suggestion's Queue, the
    /// ledger's Make, `bench_enqueue`) is `false`. It is what makes an order skippable
    /// (`bench_auto_skip` is valid only on an auto head) and sorts it behind the player's; it is
    /// otherwise an ordinary order, raised and moved like any other. Its count is the sims' to set
    /// ([`BenchQueueError::AutoOrder`]), and it can be removed unless it is the chief's
    /// ([`Self::by_chief`]).
    pub auto: bool,
    /// **WHETHER THE CHIEF QUEUED THIS ORDER**: set only where `ensure_gear_order` creates one, and
    /// always with [`Self::auto`] true. An order keeps the origin it was created with - the fill
    /// topping up a chief's order leaves it his, the chief resizing a fill's order leaves it the
    /// fill's. The player cannot change its count or remove it ([`BenchQueueError::ChiefsOrder`]):
    /// the chief re-sizes and re-queues it on every restaff. Its priority and place are the player's.
    pub by_chief: bool,
    /// **WHY THE CHIEF HOLDS THIS ORDER** ([`ChiefOrderPurpose`]): `Need` for every order that is not
    /// one of his two stock-keeping orders (a neighbour's gear, spare kit to his goal). The chief's
    /// sizing sets it ([`crate::staffing::chief_gear_sizings`]); an order the Auto switch queued for
    /// a real shortage never leaves `Need`. Saved with the order.
    pub purpose: ChiefOrderPurpose,
    /// **THE KIT ORDER THIS ORDER IS A PART OF** ([`KitOrder::id`]); [`NOT_A_KIT_PART`] (`0`) for a
    /// plain order. The parts of one kit order stay contiguous on the queue
    /// ([`BandBench::enqueue_kit`]); every queue editor that moves or removes orders keeps that, and
    /// drops the [`KitOrder`] once nothing carries its id.
    pub kit_order: u32,
}

/// **WHY THE CHIEF HOLDS A GEAR ORDER** (`docs/plan_logistics.md` §3.2, #1079): the gear his own people
/// lack, the gear a neighbour's chief asked his bench to make, or spare kit made up to his goal. Need
/// orders open at the Normal priority; the other two open at Low and are worked by spare hands only
/// ([`BenchOrder::is_spare_hands_only`]).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub enum ChiefOrderPurpose {
    /// Gear his own jobs' people go without, and every order that is not the chief's stock-keeping.
    #[default]
    Need,
    /// Gear made for a neighbour band that asked (`BenchBrief::make_for`).
    Neighbour,
    /// Kit made up to the chief's goal for it, nobody lacking it yet.
    Spare,
}

impl ChiefOrderPurpose {
    /// The wire code of `BenchOrder.purpose`: `0` need (ordinary), `1` neighbour, `2` spare.
    pub fn wire_code(self) -> u8 {
        match self {
            ChiefOrderPurpose::Need => 0,
            ChiefOrderPurpose::Neighbour => 1,
            ChiefOrderPurpose::Spare => 2,
        }
    }
}

/// **THE `kit_order` OF AN ORDER THAT BELONGS TO NO KIT ORDER.** Kit order ids start at `1`.
pub const NOT_A_KIT_PART: u32 = 0;

/// **ONE WHOLE-KIT ORDER** — what the player asked for with *Make* on a kit row: a **count of
/// kits**, one unit of each item of the kit per kit, queued together as one group (issue #780). The
/// count is the player's number and is never netted against who already has a kit. It owns no queue state itself — the parts
/// are ordinary [`BenchOrder`]s tagged with [`Self::id`] — it holds the facts the grouped box
/// shows: which kit, for how many kits, and how many items its finished parts made.
///
/// **Persisted** with the bench (`BandRecord::bench`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct KitOrder {
    /// This kit order's id, from [`BandBench::next_kit_order`]; never [`NOT_A_KIT_PART`].
    pub id: u32,
    /// The `equipment.json` kit id the order outfits.
    pub kit_id: String,
    /// How many kits the player ordered (one unit of each item of the kit per kit).
    pub kits: u32,
    /// **The kit's parts**, in the order they stand on the queue, one per item of the kit. A part
    /// removed with `bench_remove` leaves this list, so a later count change never brings it back.
    pub parts: Vec<KitPart>,
}

impl KitOrder {
    /// **Items the order's FINISHED parts made** - the wire's `BenchKitOrder.done`. A part still on
    /// the queue reports its own [`BenchOrder::made`].
    pub fn done(&self) -> u32 {
        self.parts.iter().map(|part| part.finished_made).sum()
    }
}

/// **ONE PART OF A [`KitOrder`]**: the recipe that makes the item, and what the part made once it
/// finished and left the queue. A part still on the queue holds `0` here (its own
/// [`BenchOrder::made`] is the count); a finished part is off the queue and holds its tally, so a
/// raised kit count can put it back with that `made` carried over and never double count it.
///
/// **Persisted** with its [`KitOrder`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct KitPart {
    /// The recipe the part's [`BenchOrder`] runs; one per part, since two parts never make one item.
    pub recipe_id: String,
    /// What the part made when it finished and left the queue; `0` while it is on the queue.
    pub finished_made: u32,
}

/// **THE SMALLEST COUNT AN ORDER MAY CARRY** — one item. An order of zero is not an order.
pub const MIN_ORDER_COUNT: u32 = 1;

/// **THE HEAD OF THE QUEUE** — index `0`. Named because the queue's index `0`
/// is a statement (*"the order being made"*), not a magnitude.
pub const HEAD_ORDER: usize = 0;

/// **ONE FINISHED ITEM**, counted against an order's [`BenchOrder::made`].
const ONE_ITEM_MADE: u32 = 1;

/// **ONE PLACE UP THE QUEUE** — what [`BandBench::raise_order`] moves an order by.
const ONE_PLACE: usize = 1;

/// **THE FIRST PLACE OF A PRIORITY GROUP** — index `0` among its units.
const RANK_FIRST: usize = 0;

/// **ONE KIT ORDER** — what [`BandBench::enqueue_kit`] adds to the issue counter.
const ONE_KIT_ORDER: u32 = 1;

/// **AN ORDER THAT HAS MADE NOTHING YET** — the `made` a fresh order starts at.
const NOTHING_MADE: u32 = 0;

impl BenchOrder {
    /// A fresh order: nothing made, nothing drawn, no progress.
    pub fn new(recipe_id: &str, count: u32) -> Self {
        Self {
            recipe_id: recipe_id.to_string(),
            count,
            made: NOTHING_MADE,
            items: Vec::new(),
            priority: SourcePriority::default(),
            crew: BenchCrew::default(),
            crew_cap: 0,
            lent_to_hunt: 0,
            auto: false,
            by_chief: false,
            purpose: ChiefOrderPurpose::Need,
            kit_order: NOT_A_KIT_PART,
        }
    }

    /// **WHETHER ONLY HANDS WITH NOTHING ELSE TO DO MAY WORK THIS ORDER**: a Neighbour or Spare order
    /// still at the Low priority it opened at. Both staffings deal it after every other site, from
    /// the hands left over; the player raising it to Normal or High makes it an ordinary order.
    pub fn is_spare_hands_only(&self) -> bool {
        self.purpose != ChiefOrderPurpose::Need && self.priority == SourcePriority::Low
    }

    /// **Items this order still owes** — `count − made`, never below zero.
    pub fn remaining(&self) -> u32 {
        self.count.saturating_sub(self.made)
    }

    /// **Worker-turns accrued across every item in flight.**
    pub fn progress_total(&self) -> Scalar {
        self.items
            .iter()
            .fold(scalar_zero(), |total, item| total + item.progress)
    }

    /// Whether the order has made everything it asked for.
    pub fn is_done(&self) -> bool {
        self.made >= self.count
    }

    /// **GIVE BACK EVERYTHING THE ORDER HAS SET ASIDE** - every in-flight item's withdrawn batches go
    /// into `store` at their exact readings ([`LocalStore::deposit_material`]), and the items are
    /// dropped. What cancelling an order does with its piles.
    pub fn return_set_aside(&mut self, store: &mut LocalStore) {
        for item in self.items.drain(..) {
            for row in item.drawn.withdrawn {
                for batch in row.batches {
                    store.deposit_material(
                        &row.material,
                        batch.band,
                        batch.amount,
                        &batch.characteristics,
                    );
                }
            }
        }
    }
}

/// **WHY A QUEUE EDIT WAS REFUSED** — the reasons [`BandBench`]'s queue editors give, so the command
/// handler can name the number rather than a bare "no".
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BenchQueueError {
    /// No order stands at that index. Carries the queue's length.
    NoSuchOrder { len: usize },
    /// A count below [`MIN_ORDER_COUNT`].
    CountTooSmall,
    /// A count at or below what the order has already made — the edit would finish the order.
    /// Carries `made`. Removing the order is how an order is stopped.
    CountAtOrBelowMade { made: u32 },
    /// The order is first in the High group and cannot move up.
    AlreadyAtHead,
    /// A single part of a kit order cannot be moved or raised on its own — the kit's parts stay
    /// together; the whole kit moves with [`BandBench::move_kit`] / [`BandBench::raise_kit`].
    KitPartCannotMove,
    /// No kit order has that id.
    NoSuchKitOrder { id: u32 },
    /// A kit order with no part to queue (every count was zero, or none were given).
    EmptyKitOrder,
    /// A kit count at or below the whole kits already made (the lowest `made` across the parts,
    /// finished ones included) - the edit would finish the order. Carries those kits made.
    KitCountAtOrBelowMade { made: u32 },
    /// A kit part's own count cannot be changed - the kit's count rules its parts.
    KitPartCountLocked,
    /// The order is the chief's ([`BenchOrder::by_chief`]): he sizes it to the gear his jobs lack, so
    /// its count and its removal are not the player's.
    ChiefsOrder,
    /// The order is the Auto fill's ([`BenchOrder::auto`]): the fill and the chief re-size it, so its
    /// count is not the player's. It can be removed.
    AutoOrder,
}

/// **A band's crafting bench — ONE BENCH, ONE QUEUE, every workable order worked in parallel.**
///
/// Design: `docs/plan_crafting_and_materials.md` §5/§7. **Make IS the assignment**: queueing a recipe
/// is what a band crafts, so there is no Crafter role card and no [`LaborTarget`] variant. Crafting
/// always has a subject, so it is staffed like a worked source rather than like a standing role.
///
/// **The bench holds an ordered queue of [`BenchOrder`]s and works every workable one a turn.** Each
/// order is staffed in the staffing passes up to its own cap (`crafters_per_item` × the items it can
/// work) and carries its own [`SourcePriority`], which sets the order crafters are dealt in. An order
/// short of inputs keeps its place and is not staffed until its inputs are there. Each finished item
/// counts against its order, and when the count is met the order leaves the queue. An empty queue
/// has no crafters.
///
/// **Crafters come out of the same pool `assign_labor` spends**, so a band cannot staff the bench and
/// the range with the same people.
///
/// **Persisted** (`SimState`'s `BandRecord::bench`) — a checkpoint that forgot a half-finished craft
/// would silently hand back the materials it had already drawn.
#[derive(Component, Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct BandBench {
    /// **The queue, head first.** Empty = an idle bench (with its crew, if any, still standing).
    /// Every id is from `recipes.json`, resolved at the command boundary so an unknown one is a
    /// command failure rather than a bench that quietly does nothing.
    pub orders: Vec<BenchOrder>,
    /// The grade of the last item this bench finished, whichever order made it.
    pub last_output_grade: Option<String>,
    /// **WHICH RECIPE THIS BAND LAST QUEUED, PER THING IT MAKES** — row key
    /// ([`crate::recipes_config::RecipeDef::row_key`], the item or material id) → recipe id.
    ///
    /// It is what the crafting ledger **suggests** on an item's row when the item has more than one
    /// recipe: the one this band chose last time, if it can still be made
    /// (`snapshot::crafting`'s suggestion rule). A band that knaps its spears keeps being offered the
    /// knapped recipe, and one that points them with bone keeps being offered bone, without the
    /// player re-choosing every time.
    ///
    /// ⛔ **Written ONLY when an order is queued** ([`Self::record_started`], called by
    /// `bench_enqueue`) and **never by a readout** — the capture reads it and must not decide it, or
    /// the panel would be choosing on the player's behalf. It **outlives the order**: removing it
    /// does not clear this, because *"what did I last make spears from"* is a standing fact about the
    /// band rather than about the queue now.
    ///
    /// **Persisted** with the rest of the bench (`BandRecord::bench`). `BTreeMap` so the checkpoint
    /// and any readout iterate in a stable order.
    pub last_started: BTreeMap<String, String>,
    /// **FINISHED EQUIPMENT NOT YET IN THE STORE** — batches this bench completed during the turn
    /// just resolved, in completion order, waiting for [`crate::systems::deliver_bench_output`] to
    /// stock them into [`BandEquipment`] at the top of the next turn.
    ///
    /// The bench runs after the labour pass that settles the band's tools, so a tool finished on
    /// turn N cannot be issued until turn N+1. Stocking it at completion left the store holding a
    /// tool that turn's settlement never saw: the pool cards and keeping rows read short beside a
    /// ledger that already held the hoe. Parking it here keeps the one-turn lag (the tool did not
    /// exist while that turn's work was done) and makes the store and the issue agree.
    ///
    /// ⛔ **A queue edit never touches it** — the items are already made. **Persisted** with the
    /// rest of the bench (`BandRecord::bench`), so a save taken between the finishing turn and the
    /// next keeps them.
    pub finished: Vec<FinishedBatch>,
    /// **AUTO-CRAFT** — while on, whenever the queue is empty the bench queues the top craft
    /// suggestion at its whole count, tagged [`BenchOrder::auto`]
    /// (`auto_craft::auto_craft_fill`). A property of the bench: it survives every queue edit and
    /// is flipped only by `bench_auto`. **Persisted** (`BandRecord::bench`).
    pub auto: bool,
    /// **THE ITEMS THE PLAYER SKIPPED** while auto-craft waited on them (`bench_auto_skip`), by
    /// `equipment.json` item id. A skipped item is passed over until one of it can be drawn from
    /// stock; it is then dropped from the set the next time auto-craft fills an empty queue (it
    /// never preempts a running order). Switching auto off clears it. `BTreeSet` so the checkpoint
    /// and the wire iterate in a stable order. **Persisted** with the rest of the bench.
    pub auto_skipped: BTreeSet<String>,
    /// **THE LIVE KIT ORDERS** ([`KitOrder`]), oldest first. An entry exists exactly while some
    /// order on [`Self::orders`] carries its id: the one helper that drops them
    /// ([`Self::prune_kit_orders`]) runs from every path that removes an order. **Persisted.**
    pub kit_orders: Vec<KitOrder>,
    /// **HOW MANY KIT ORDERS THIS BENCH HAS EVER ISSUED** — the next id is this plus one, so ids
    /// start at `1` and are never reused. **Persisted.**
    pub next_kit_order: u32,
    /// **WHERE THE HANDS WENT BEFORE THE BENCH WAS DEALT ANY** ([`FirstCall`]) - what the published
    /// `blockedReason` of a crewless workable order names. Restamped by every staffing. **Persisted.**
    pub first_call: FirstCall,
    /// **WHICH HIGH BENCH ORDER TOOK A ROW'S HOLD-CREW HANDS** ([`HoldLoss`]), in bench order.
    /// Restamped by every staffing. **Persisted.**
    pub hold_losses: Vec<HoldLoss>,
}

impl BandBench {
    /// **Remember that this band queued `recipe_id` for `row`** — see [`Self::last_started`].
    /// Overwrites the previous choice for that row; every other row is untouched.
    pub fn record_started(&mut self, row: &str, recipe_id: &str) {
        self.last_started
            .insert(row.to_string(), recipe_id.to_string());
    }

    /// The recipe this band last queued for `row`, if it has queued one.
    pub fn last_started_for(&self, row: &str) -> Option<&str> {
        self.last_started.get(row).map(String::as_str)
    }

    /// **Add an order to the BACK of the queue.** Onto an empty bench it is the head at once. The
    /// crew is untouched — naming no number is not an order to send anyone home.
    ///
    /// **No count check here** — the command boundary refuses a count below [`MIN_ORDER_COUNT`]
    /// with a reason.
    pub fn enqueue(&mut self, recipe_id: &str, count: u32) {
        self.orders.push(BenchOrder::new(recipe_id, count));
    }

    /// **Add an order that AUTO-CRAFT chose** to the back of the queue — [`Self::enqueue`] with the
    /// order tagged [`BenchOrder::auto`]. Writes no [`Self::last_started`]: that records what the
    /// *player* picked.
    pub fn enqueue_auto(&mut self, recipe_id: &str, count: u32) {
        let mut order = BenchOrder::new(recipe_id, count);
        order.auto = true;
        self.orders.push(order);
    }

    /// **Add the order THE CHIEF chose** (the gear his crews lack): [`Self::enqueue_auto`] with the
    /// order also tagged [`BenchOrder::by_chief`].
    pub fn enqueue_by_chief(&mut self, recipe_id: &str, count: u32) {
        let mut order = BenchOrder::new(recipe_id, count);
        order.auto = true;
        order.by_chief = true;
        self.orders.push(order);
    }

    /// **Move every order the band's own sims queued (auto-craft, the chief's gear) behind the player's**, each group in its
    /// own order. A scenario's bench section states the queue the player wrote; a restaff in between must not put an order
    /// of the chief's ahead of it.
    pub fn queue_player_orders_first(&mut self) {
        self.orders.sort_by_key(|order| order.auto);
    }

    /// **Change one order's count.** Refused below [`MIN_ORDER_COUNT`], and at or below what the
    /// order has already made — an edit that would finish the order is a removal, which has its own
    /// verb (and its own warning about the pile). Refused on an order the
    /// band's own sims queued (the chief's, the Auto fill's): they size it.
    pub fn set_order_count(&mut self, index: usize, count: u32) -> Result<(), BenchQueueError> {
        let len = self.orders.len();
        let order = self
            .orders
            .get_mut(index)
            .ok_or(BenchQueueError::NoSuchOrder { len })?;
        if count < MIN_ORDER_COUNT {
            return Err(BenchQueueError::CountTooSmall);
        }
        if order.kit_order != NOT_A_KIT_PART {
            return Err(BenchQueueError::KitPartCountLocked);
        }
        if order.by_chief {
            return Err(BenchQueueError::ChiefsOrder);
        }
        if order.auto {
            return Err(BenchQueueError::AutoOrder);
        }
        if count <= order.made {
            return Err(BenchQueueError::CountAtOrBelowMade { made: order.made });
        }
        order.count = count;
        Ok(())
    }

    /// **Take one order off the queue** and return it, still holding its items in flight: the caller
    /// hands it to [`BenchOrder::return_set_aside`] so every set-aside batch goes back into the
    /// store at its exact readings. What is returned is stated on the wire beforehand
    /// (`BenchOrder.drawnInputs`).
    ///
    /// **[`Self::last_started`] and [`Self::finished`] survive it**: the choice is the band's, and
    /// finished items are already made. Refused on the chief's order, which he would queue again.
    pub fn remove_order(&mut self, index: usize) -> Result<BenchOrder, BenchQueueError> {
        let len = self.orders.len();
        let order = self
            .orders
            .get(index)
            .ok_or(BenchQueueError::NoSuchOrder { len })?;
        if order.by_chief {
            return Err(BenchQueueError::ChiefsOrder);
        }
        let removed = self.orders.remove(index);
        if removed.kit_order != NOT_A_KIT_PART {
            if let Some(kit) = self
                .kit_orders
                .iter_mut()
                .find(|kit| kit.id == removed.kit_order)
            {
                kit.parts.retain(|part| part.recipe_id != removed.recipe_id);
            }
        }
        self.prune_kit_orders();
        Ok(removed)
    }

    /// **Queue a whole kit as ONE GROUPED ORDER** (issue #780): every `(recipe_id, count)` part is
    /// appended contiguously at the back, tagged with a fresh kit-order id, and a [`KitOrder`] is
    /// recorded. Parts with a zero count are omitted; none left is [`BenchQueueError::EmptyKitOrder`].
    /// Returns the new kit order's id. The crew is untouched.
    pub fn enqueue_kit(
        &mut self,
        kit_id: &str,
        kits: u32,
        parts: Vec<(String, u32)>,
    ) -> Result<u32, BenchQueueError> {
        let parts: Vec<(String, u32)> = parts
            .into_iter()
            .filter(|(_, count)| *count >= MIN_ORDER_COUNT)
            .collect();
        if parts.is_empty() {
            return Err(BenchQueueError::EmptyKitOrder);
        }
        self.next_kit_order = self.next_kit_order.saturating_add(ONE_KIT_ORDER);
        let id = self.next_kit_order;
        let mut kit_parts = Vec::with_capacity(parts.len());
        for (recipe_id, count) in parts {
            let mut order = BenchOrder::new(&recipe_id, count);
            order.kit_order = id;
            self.orders.push(order);
            kit_parts.push(KitPart {
                recipe_id,
                finished_made: NOTHING_MADE,
            });
        }
        self.kit_orders.push(KitOrder {
            id,
            kit_id: kit_id.to_string(),
            kits,
            parts: kit_parts,
        });
        Ok(id)
    }

    /// **WHOLE KITS A KIT ORDER HAS MADE**: the lowest `made` across its parts, a finished part
    /// counting what it made. `None` when no kit order has that id.
    pub fn kits_made(&self, id: u32) -> Option<u32> {
        let kit = self.kit_orders.iter().find(|kit| kit.id == id)?;
        kit.parts
            .iter()
            .map(|part| {
                self.orders
                    .iter()
                    .find(|order| order.kit_order == id && order.recipe_id == part.recipe_id)
                    .map_or(part.finished_made, |order| order.made)
            })
            .min()
    }

    /// **CHANGE A KIT ORDER'S COUNT AS A WHOLE**: `kits` and every part's target become `count`.
    ///
    /// - A part on the queue with `made < count` takes `count`.
    /// - A part on the queue with `made >= count` is finished: it leaves the queue (returned, still
    ///   holding its items in flight, for the caller to hand to [`BenchOrder::return_set_aside`]) and
    ///   its `made` stays on the kit.
    /// - A part that finished earlier with `made < count` goes back on the queue inside the kit's
    ///   block, in the kit's part order, with its `made` carried over and the block's priority.
    ///
    /// Refused below [`MIN_ORDER_COUNT`], and at or below the whole kits already made (that would
    /// finish the order - removing it is how an order is stopped).
    pub fn set_kit_count(
        &mut self,
        id: u32,
        count: u32,
    ) -> Result<Vec<BenchOrder>, BenchQueueError> {
        let (start, end) = self
            .kit_block(id)
            .ok_or(BenchQueueError::NoSuchKitOrder { id })?;
        if count < MIN_ORDER_COUNT {
            return Err(BenchQueueError::CountTooSmall);
        }
        let made = self.kits_made(id).unwrap_or(NOTHING_MADE);
        if count <= made {
            return Err(BenchQueueError::KitCountAtOrBelowMade { made });
        }
        let priority = self.orders[start].priority;
        let mut block: Vec<BenchOrder> = self.orders.drain(start..end).collect();
        let kit_index = self
            .kit_orders
            .iter()
            .position(|kit| kit.id == id)
            .ok_or(BenchQueueError::NoSuchKitOrder { id })?;
        let mut rebuilt = Vec::with_capacity(block.len());
        let mut finished = Vec::new();
        for part in &mut self.kit_orders[kit_index].parts {
            let queued = block
                .iter()
                .position(|order| order.recipe_id == part.recipe_id)
                .map(|at| block.remove(at));
            let was_queued = queued.is_some();
            let mut order = queued.unwrap_or_else(|| {
                let mut order = BenchOrder::new(&part.recipe_id, count);
                order.made = part.finished_made;
                order.kit_order = id;
                order.priority = priority;
                order
            });
            if order.made >= count {
                part.finished_made = order.made;
                if was_queued {
                    finished.push(order);
                }
                continue;
            }
            part.finished_made = NOTHING_MADE;
            order.count = count;
            rebuilt.push(order);
        }
        self.orders.splice(start..start, rebuilt);
        self.kit_orders[kit_index].kits = count;
        Ok(finished)
    }

    /// **Drop every [`KitOrder`] no order carries any more** (finished or removed). The one helper
    /// every order-removing path calls.
    fn prune_kit_orders(&mut self) {
        let orders = &self.orders;
        self.kit_orders
            .retain(|kit| orders.iter().any(|order| order.kit_order == kit.id));
    }

    /// The queue indices `[start, end)` of the contiguous block of the kit order `id`, if any part
    /// is queued.
    fn kit_block(&self, id: u32) -> Option<(usize, usize)> {
        let start = self.orders.iter().position(|order| order.kit_order == id)?;
        let len = self.orders[start..]
            .iter()
            .take_while(|order| order.kit_order == id)
            .count();
        Some((start, start + len))
    }

    /// The queue indices `[start, end)` of the **unit** holding the order at `index`: its whole kit
    /// block when it is a kit part, else just itself.
    fn unit_at(&self, index: usize) -> (usize, usize) {
        match self.orders[index].kit_order {
            NOT_A_KIT_PART => (index, index + ONE_PLACE),
            id => self.kit_block(id).unwrap_or((index, index + ONE_PLACE)),
        }
    }

    /// **Remove every part of a kit order** — each part leaves the queue exactly as a single
    /// [`Self::remove_order`] takes it, still holding its items in flight; the caller hands each to
    /// [`BenchOrder::return_set_aside`] so the set-aside batches go back to the store (items already
    /// made stay in the store). Returns the removed orders.
    pub fn remove_kit(&mut self, id: u32) -> Result<Vec<BenchOrder>, BenchQueueError> {
        let (start, end) = self
            .kit_block(id)
            .ok_or(BenchQueueError::NoSuchKitOrder { id })?;
        let removed: Vec<BenchOrder> = self.orders.drain(start..end).collect();
        self.prune_kit_orders();
        Ok(removed)
    }

    /// **Every unit of the queue as its `[start, end)` range**, in stored order: a single order, or
    /// a whole kit block.
    fn unit_ranges(&self) -> Vec<(usize, usize)> {
        let mut ranges = Vec::new();
        let mut index = 0;
        while index < self.orders.len() {
            let (start, end) = self.unit_at(index);
            ranges.push((start, end));
            index = end;
        }
        ranges
    }

    /// **Put the unit at `[start, end)` at `priority`, as the `place`-th unit (0-based) of that
    /// priority group**, counted with the moved unit taken out first. A `place` past the group's end
    /// means its end; an empty group puts the unit at the back of the stored queue. The unit lands
    /// only between units, so a kit block is never split; piles, items in flight and `made` ride the
    /// orders untouched. Rank order is [`Self::ranked`]: priority, then stored order, so the unit's
    /// rank place is what is stated here whatever the other groups' units sit around it.
    fn place_unit(&mut self, start: usize, end: usize, priority: SourcePriority, place: usize) {
        let mut block: Vec<BenchOrder> = self.orders.drain(start..end).collect();
        for order in &mut block {
            order.priority = priority;
        }
        let group: Vec<(usize, usize)> = self
            .unit_ranges()
            .into_iter()
            .filter(|(first, _)| self.orders[*first].priority == priority)
            .collect();
        let at = match group.get(place) {
            Some((first, _)) => *first,
            None => group
                .last()
                .map_or(self.orders.len(), |(_, last_end)| *last_end),
        };
        self.orders.splice(at..at, block);
    }

    /// **Move the unit at `[start, end)` one place up in RANK ORDER**: above the unit ahead of it in
    /// its own priority group; first in its group, it takes the next priority up (Low to Normal,
    /// Normal to High, even when that group is empty) and becomes the LAST of that group. Refused
    /// ([`BenchQueueError::AlreadyAtHead`]) only when it is first in High.
    fn raise_unit(&mut self, start: usize, end: usize) -> Result<(), BenchQueueError> {
        let priority = self.orders[start].priority;
        let place = self
            .unit_ranges()
            .into_iter()
            .take_while(|(first, _)| *first < start)
            .filter(|(first, _)| self.orders[*first].priority == priority)
            .count();
        if place > RANK_FIRST {
            self.place_unit(start, end, priority, place - ONE_PLACE);
            return Ok(());
        }
        let next = match priority {
            SourcePriority::Low => SourcePriority::Normal,
            SourcePriority::Normal => SourcePriority::High,
            SourcePriority::High => return Err(BenchQueueError::AlreadyAtHead),
        };
        self.place_unit(start, end, next, usize::MAX);
        Ok(())
    }

    /// **Raise a whole kit order one place in rank order** - see [`Self::raise_unit`].
    pub fn raise_kit(&mut self, id: u32) -> Result<(), BenchQueueError> {
        let (start, end) = self
            .kit_block(id)
            .ok_or(BenchQueueError::NoSuchKitOrder { id })?;
        self.raise_unit(start, end)
    }

    /// **Move a whole kit order to `priority`, as the `place`-th unit of that group** - see
    /// [`Self::place_unit`].
    pub fn move_kit(
        &mut self,
        id: u32,
        priority: SourcePriority,
        place: usize,
    ) -> Result<(), BenchQueueError> {
        let (start, end) = self
            .kit_block(id)
            .ok_or(BenchQueueError::NoSuchKitOrder { id })?;
        self.place_unit(start, end, priority, place);
        Ok(())
    }

    /// **Move one single order to `priority`, as the `place`-th unit of that group.** A kit part is
    /// refused ([`BenchQueueError::KitPartCannotMove`]): the kit moves whole, with [`Self::move_kit`].
    pub fn move_order(
        &mut self,
        index: usize,
        priority: SourcePriority,
        place: usize,
    ) -> Result<(), BenchQueueError> {
        let len = self.orders.len();
        let order = self
            .orders
            .get(index)
            .ok_or(BenchQueueError::NoSuchOrder { len })?;
        if order.kit_order != NOT_A_KIT_PART {
            return Err(BenchQueueError::KitPartCannotMove);
        }
        self.place_unit(index, index + ONE_PLACE, priority, place);
        Ok(())
    }

    /// **Move one order up one place in rank order** (see [`Self::raise_unit`]): above the unit ahead
    /// of it in its priority group, or - first in its group - into the next priority up as the last of
    /// it. The order it passes keeps its progress and its pile. **A kit part is refused**
    /// ([`BenchQueueError::KitPartCannotMove`]); [`Self::raise_kit`] raises the whole kit.
    pub fn raise_order(&mut self, index: usize) -> Result<(), BenchQueueError> {
        if index >= self.orders.len() {
            return Err(BenchQueueError::NoSuchOrder {
                len: self.orders.len(),
            });
        }
        if self.orders[index].kit_order != NOT_A_KIT_PART {
            return Err(BenchQueueError::KitPartCannotMove);
        }
        self.raise_unit(index, index + ONE_PLACE)
    }

    /// **AN ITEM OF THE ORDER AT `index` IS FINISHED** - count it against the order and take it out of
    /// the order's items in flight. The order is NOT removed here: a turn finishes several items of
    /// several orders, so [`Self::retire_done_orders`] runs once after them and the indices a turn is
    /// walking stay valid. An index or item with nothing there is a no-op.
    ///
    /// **The overflow past `work` is dropped, not carried.**
    pub fn finish_item(&mut self, index: usize, item: usize) {
        let Some(order) = self.orders.get_mut(index) else {
            return;
        };
        if item >= order.items.len() {
            return;
        }
        order.items.remove(item);
        order.made = order.made.saturating_add(ONE_ITEM_MADE);
    }

    /// **TAKE EVERY ORDER THAT HAS MADE EVERYTHING IT ASKED FOR OFF THE QUEUE**, with the kit-order
    /// bookkeeping a finished part owes its kit.
    pub fn retire_done_orders(&mut self) {
        let mut index = 0;
        while index < self.orders.len() {
            if !self.orders[index].is_done() {
                index += 1;
                continue;
            }
            let finished = self.orders.remove(index);
            if let Some(part) = self
                .kit_orders
                .iter_mut()
                .filter(|kit| finished.kit_order != NOT_A_KIT_PART && kit.id == finished.kit_order)
                .flat_map(|kit| kit.parts.iter_mut())
                .find(|part| part.recipe_id == finished.recipe_id)
            {
                part.finished_made = finished.made;
            }
        }
        self.prune_kit_orders();
    }

    /// **Hand every parked batch to the band's store, in the order the bench finished them** —
    /// [`Self::finished`] drained into [`BandEquipment::stock`]. Each lands as its own new batch,
    /// exactly as a same-turn stock did.
    pub fn deliver_finished(&mut self, wear: &mut BandEquipment) {
        for batch in self.finished.drain(..) {
            wear.stock(&batch.item, batch.count, &batch.tier, batch.grade);
        }
    }

    /// **EVERY CRAFTER THE SIM STAFFED ON THE BENCH** - the sum of the orders' crews. The one authority
    /// for "how many hands are at the bench"; there is no separate crew field.
    pub fn crew_total(&self) -> u32 {
        self.orders.iter().map(|order| order.crew.total()).sum()
    }

    /// **THE HANDS THE BENCH CLAIMS FROM THE BAND'S POOL** - the crews the deal seated on its
    /// orders. The chief's listing budget reads it.
    pub fn claimed_total(&self) -> u32 {
        self.orders
            .iter()
            .filter(|order| !order.is_spare_hands_only())
            .map(|order| order.crew.total())
            .sum()
    }

    /// **THE HANDS AT SPARE-ONLY ORDERS** ([`BenchOrder::is_spare_hands_only`]): crafters that are
    /// free for any other work the moment it appears, so the idle trigger counts them as idle.
    pub fn spare_crew_total(&self) -> u32 {
        self.crew_total() - self.claimed_total()
    }

    /// **THE HANDS THE BENCH HAS LENT TO A HUNTING-BY-NEED CREW THIS TURN** - the sum of the orders'
    /// shares ([`BenchOrder::lent_to_hunt`]).
    pub fn lent_total(&self) -> u32 {
        self.orders.iter().map(|order| order.lent_to_hunt).sum()
    }

    /// **THE ORDERS IN RANK ORDER** - priority High to Low, then queue order. Every per-order walk
    /// (staffing inputs, set-aside, shortfall forecasts, the bench's material income) goes this way.
    pub fn ranked(&self) -> Vec<usize> {
        let mut order: Vec<usize> = (0..self.orders.len()).collect();
        order.sort_by_key(|&index| std::cmp::Reverse(self.orders[index].priority));
        order
    }

    /// **Set one order's priority** - and the whole kit block's when it is a kit part.
    pub fn set_priority(
        &mut self,
        index: usize,
        priority: SourcePriority,
    ) -> Result<(), BenchQueueError> {
        let len = self.orders.len();
        if index >= len {
            return Err(BenchQueueError::NoSuchOrder { len });
        }
        let (start, end) = self.unit_at(index);
        for order in &mut self.orders[start..end] {
            order.priority = priority;
        }
        Ok(())
    }

    /// Whether anything is queued on the bench at all.
    pub fn is_running(&self) -> bool {
        !self.orders.is_empty()
    }
}

/// **A band's head-count, resolved in ONE place for every reader of it.**
///
/// A band's working-age people are spent on exactly two things — the [`LaborAllocation`]'s
/// assignments and the [`BandBench`]'s crew — and every question anyone asks about staffing is one
/// of the three differences below. They live together because they are the same arithmetic read
/// three ways: the command clamps, the published `idleWorkers`, and the client readouts that size a
/// stepper must agree by construction.
///
/// **The bench is netted out exactly once, here.** It used to be subtracted at each command site
/// and *not* at the publish site, so a band with four hands at the bench published them as idle —
/// and it over-reported in the reassuring direction, telling the player it had hands free that were
/// already busy. Two authorities over one number is how they drift; this is the one authority.
pub struct BandWorkforce {
    /// Every whole working-age person the band has, before anything is staffed
    /// ([`available_workers`] of the cohort's `working` bracket).
    pub pool: u32,
    /// What the labor allocation already staffs across all its sources and roles.
    pub assigned: u32,
    /// What the sim staffed at the bench ([`BandBench::crew_total`]). Not a [`LaborTarget`] — a bench
    /// is not an in-range source, and giving it one would put a fictitious row on every yield readout
    /// in the game — so it is never part of `assigned` and has to be subtracted on its own.
    pub benched: u32,
    /// **Hands of a stood-down work party still walking home** ([`LaborAllocation::homeward`]) —
    /// on no row and at no bench, but not with the band either, so they are netted out of every
    /// ceiling until their walk ends.
    pub walking_home: u32,
    /// **Hands the sim staffed onto sources** (a forage, hunt, extraction, tile or Roadwork row's
    /// `workers`) - the part of `assigned` that is what is left after the player's own orders, so it
    /// never blocks one.
    pub sim_staffed: u32,
}

impl BandWorkforce {
    /// Read the three numbers off a band's components. Each is optional because a hand-rolled
    /// fixture (and a band spawned before a component existed) may carry none of them; an absent
    /// component reads as zero, which is the same fallback the rest of the band pass takes.
    pub fn resolve(
        cohort: Option<&PopulationCohort>,
        allocation: Option<&LaborAllocation>,
        bench: Option<&BandBench>,
    ) -> Self {
        Self {
            pool: cohort.map(|c| c.work_pool()).unwrap_or(0),
            // **Every committed hand, not just the take crews** — a band's builders and keepers
            // are as unavailable as its gatherers, and `idle()` would lie about a band mid-Cultivate
            // if it counted only the take (`docs/plan_standing_upkeep.md` §2.2).
            assigned: allocation.map(|a| a.assigned_total()).unwrap_or(0),
            benched: bench.map(BandBench::crew_total).unwrap_or(0),
            walking_home: allocation.map(|a| a.walking_home()).unwrap_or(0),
            sim_staffed: allocation.map_or(0, |a| {
                a.assignments
                    .iter()
                    .filter(|row| row.target.is_sim_staffed())
                    .map(|row| row.staffed_total())
                    .sum::<u32>()
                    + a.builders_total()
            }),
        }
    }

    /// **Free hands: staffed on neither the range nor the bench.** The published
    /// `PopulationCohortState.idleWorkers`, and the number every "n idle of m" readout in the game
    /// shows.
    pub fn idle(&self) -> u32 {
        self.pool
            .saturating_sub(self.assigned)
            .saturating_sub(self.benched)
            .saturating_sub(self.walking_home)
    }

    /// **The ceiling an `assign_labor` clamps against** - the pool the *range* may spend. The bench's
    /// crew is the sim's (it staffs the bench in the same passes as the rows), so it does not block a
    /// player-set crew. Passed to [`LaborAllocation::set_assignment`], which nets out the other
    /// assignments itself, so this must NOT have `assigned` taken off it.
    pub fn assignable(&self) -> u32 {
        self.pool.saturating_sub(self.walking_home)
    }

    /// **The most hands a detached party may draw** - the pool less every player-set crew and the
    /// walkers. Sim-staffed source rows and the bench count as available: they are what is left after
    /// the player's orders and give the hands up at once.
    pub fn partyable(&self) -> u32 {
        self.pool
            .saturating_sub(self.assigned.saturating_sub(self.sim_staffed))
            .saturating_sub(self.walking_home)
    }
}

/// **WHAT BECOMES OF A ROW'S REJOINING WALKS THE ROW NO LONGER HOLDS HANDS FOR**
/// ([`LaborAllocation::settle_rejoining`]).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ExcessRejoining {
    /// The row ended or was cut by the player or the turn: the excess hands become ordinary
    /// walkers going home, counted in [`LaborAllocation::walking_home`] and landing into idle.
    WalkHomePlain,
    /// The starvation shed trimmed the row: the excess hands are people the band no longer has,
    /// so they leave **without walking home**, as every other hand the shed removes does.
    Discard,
}

/// **WHO WORKS AN ORDERED KIND** (`docs/plan_labor_at_scale.md` -> "Band orders - the chief"): the
/// band's leader, who places the rows and staffs them to keep the target, or the player, who crews
/// the kind by hand exactly as a leaderless band does.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub enum OrderOwner {
    #[default]
    Chief,
    Player,
}

/// **A BAND'S ORDER FOR ONE KIND** (#860): the stock it wants kept and the priority its work ranks
/// at. There is no "none" - a target of zero is refused - so who works the kind is [`Self::owner`].
/// `target` is in units for a material and in turns for food and fodder.
#[derive(Debug, Clone, Copy, PartialEq, Default, Serialize, Deserialize)]
pub struct BandOrder {
    pub target: u32,
    pub priority: SourcePriority,
    pub owner: OrderOwner,
}

/// **WHAT AN ORDER'S SITES CAN GIVE, AGAINST WHAT IT WANTS** (per turn, in the order's units): `gives`
/// is the sum of every site the chief may work, each at its cap (regrowth at the floor plus its stock
/// above the floor over the refill turns), `None` when a deposit that never renews is among them (it
/// gives without bound); `want` is the order's want net of what the player's own rows bring in.
/// `gives < want` means even every hand could not cover the order from the land near camp.
#[derive(Debug, Clone, Copy, PartialEq, Default, Serialize, Deserialize)]
pub struct KeepReach {
    pub gives: Option<f32>,
    pub want: f32,
}

/// **ONE SITE'S SHARE OF A CHIEF'S ORDER** (#860): what the managing pass
/// (`keep_on_hand::manage_dig_rows`) set aside for the row on `tile` this turn - `take` is the per-turn
/// take the row is staffed for (its part of the want, at most what the site gives at the order's floor
/// without drawing it down) and `hold` the part of the band's draw it keeps up with. Derived by that pass
/// before every staffing; outside equality.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct KeepShare {
    /// The site's tile for a deposit or a patch; a hunt row's herd stands elsewhere every turn, so
    /// it is named by [`Self::herd`] instead and this reads the tile it stood on when ranked.
    pub tile: UVec2,
    /// The herd's id for a hunt row, empty for every tile-bound source.
    pub herd: String,
    /// The part of the draw the row keeps up with, in the **row's own take unit**: material units for
    /// a deposit, biomass for a patch or a herd.
    pub hold: f32,
    /// The per-turn take the row is staffed for, in the same unit.
    pub take: f32,
}

impl LaborAllocation {
    /// The share the chief set aside for the row on `tile` of `kind`, `None` where the row is not on
    /// a site of the order's set (a pinned row left standing for its cargo).
    pub fn keep_share(&self, kind: &str, tile: UVec2) -> Option<KeepShare> {
        self.keep_shares
            .iter()
            .find(|(held, share)| held == kind && share.herd.is_empty() && share.tile == tile)
            .map(|(_, share)| share.clone())
    }

    /// The share the chief set aside for the hunt row on herd `id`, under whichever order lists it.
    pub fn keep_share_of_herd(&self, id: &str) -> Option<KeepShare> {
        self.keep_shares
            .iter()
            .find(|(_, share)| share.herd == id)
            .map(|(_, share)| share.clone())
    }

    /// **THE ORDER THAT LISTS A ROW**: the order `order_rows` names for a forage, hunt or dig row, a
    /// player-crewed row under none.
    pub fn order_of_row(&self, target: &LaborTarget) -> Option<String> {
        self.row_order(target).map(str::to_string)
    }

    /// **A ROW THE CHIEF'S FOOD ORDER KEEPS UP**: a forage or hunt row the `food` order lists while
    /// the chief owns it. Its steady crew is what `staffing::committed_gear_lacks` sizes the chief's gear order to.
    pub fn keeps_food_up(&self, target: &LaborTarget) -> bool {
        matches!(
            target,
            LaborTarget::Forage { .. } | LaborTarget::Hunt { .. }
        ) && self.chief_owns(crate::keep_on_hand::FOOD_KIND)
            && self.row_order(target) == Some(crate::keep_on_hand::FOOD_KIND)
    }

    /// **THE ORDER'S CREW THIS TURN, from the staffing's own numbers**: `(hold heads, hold wanted,
    /// refill heads, refill wanted)` summed over the order's rows. A row's `hold_crew` / `reach_crew`
    /// are the heads the passes aimed at (pass 1 and pass 2, keepers included); the heads staffed fill
    /// pass 1 first, then pass 2.
    pub fn order_crew(&self, kind: &str) -> (u32, u32, u32, u32) {
        let mut crew = (0, 0, 0, 0);
        for row in &self.assignments {
            if self.order_of_row(&row.target).as_deref() != Some(kind) {
                continue;
            }
            let staffed = row.staffing.total();
            let hold_wanted = row.staffing.hold_crew;
            let refill_wanted = row.staffing.reach_crew.saturating_sub(hold_wanted);
            let hold_heads = staffed.min(hold_wanted);
            let refill_heads = (staffed - hold_heads).min(refill_wanted);
            crew.0 += hold_heads;
            crew.1 += hold_wanted;
            crew.2 += refill_heads;
            crew.3 += refill_wanted;
        }
        crew
    }

    /// **WHAT THE ORDER'S ROWS BROUGHT IN LAST TURN**, in the order's units: food provisions, hay or
    /// the material (`last_yields`, the same one-turn lag as [`Self::material_draw`]).
    pub fn order_take(&self, kind: &str) -> f32 {
        self.assignments
            .iter()
            .enumerate()
            .filter(|(_, row)| self.order_of_row(&row.target).as_deref() == Some(kind))
            .filter_map(|(index, _)| self.last_yields.get(index))
            .map(|yields| match kind {
                crate::keep_on_hand::FOOD_KIND => yields.actual,
                crate::keep_on_hand::FODDER_KIND => yields.fodder,
                material => yields
                    .materials
                    .iter()
                    .filter(|payoff| payoff.material == material)
                    .map(|payoff| payoff.amount)
                    .sum(),
            })
            .sum()
    }

    /// The order a forage, hunt or dig row is listed under, `None` for a player-owned row.
    pub fn row_order(&self, target: &LaborTarget) -> Option<&str> {
        let key = crate::keep_on_hand::source_key(target)?;
        self.order_rows.get(&key).map(String::as_str)
    }

    /// The order this band holds for `kind`, whoever owns it.
    pub fn order_for(&self, kind: &str) -> Option<&BandOrder> {
        self.orders.get(kind)
    }

    /// Whether the leader works `kind`: the band holds an order for it and the chief owns it.
    pub fn chief_owns(&self, kind: &str) -> bool {
        self.orders
            .get(kind)
            .is_some_and(|order| order.owner == OrderOwner::Chief)
    }

    /// **THE BAND'S PER-TURN DRAW ON `material`** - the sum of the three seams that spend it: the
    /// standing upkeep need of its holdings, the road keeping it is billed and its builds' draw. Last
    /// turn's figures (a one-turn lag).
    pub fn material_draw(&self, material: &str) -> f32 {
        [
            &self.last_material_need,
            &self.last_road_material_bill,
            &self.last_build_material_draw,
        ]
        .iter()
        .map(|seam| seam.get(material).copied().unwrap_or_default())
        .sum()
    }
}

/// A band's partition of its working-age pool across labor demands. Replaces the retired
/// single-task model (`HarvestAssignment`/`ScoutAssignment`/`FaunaPursuit`): a band now draws from
/// many sources at once, with the invariant `Σ assignments.workers ≤ available_workers(working)`.
/// Unassigned workers are **idle** — they eat but produce nothing (no auto-forage).
#[derive(Component, Debug, Clone, Default, Serialize, Deserialize)]
pub struct LaborAllocation {
    pub assignments: Vec<LaborAssignment>,
    /// Per-turn, per-source yield telemetry — one entry per `assignments` in the **same iteration
    /// order** (so the snapshot zips by index). Rebuilt from scratch each turn in
    /// `advance_labor_allocation`, and on the client wire as the per-row yield fields of
    /// `LaborAssignmentState`. **Excluded from equality** (see the manual `PartialEq` below) so
    /// telemetry can never perturb a comparison of two allocations' intent.
    pub last_yields: Vec<SourceYield>,
    // **RETIRED: `last_pen_feed_upkeep`** — the `FOOD` a band's pens drew from its larder in a turn,
    // exported as `PopulationCohortState.pen_feed_upkeep` and a negative row in the food ledger. A pen
    // is fed grass and hay now; **human food is not animal feed**, so there is no such debit to
    // report, and the identity it was minted to close loses its term:
    //
    //   larder_delta == food_income − food_consumption
    //
    // pinned against a real turn by `core_sim/tests/fauna_husbandry.rs` and
    // `integration_tests/tests/pen_food_ledger.rs`.
    /// **THE FOOD THIS BAND LEFT BEHIND ON A LONG MOVE THIS WINDOW** (#732) — a band ordered farther
    /// than it can ferry sheds down to what its workers can carry as it departs
    /// (`crate::band_carry`), and what it drops is **lost**: it passes through neither income,
    /// consumption, rot nor a transfer. So it is its own term of the food identity:
    ///
    /// ```text
    /// larder_delta == food_income − food_consumption − spoiled − left_behind
    ///                 + transfer_received − transfer_sent
    /// ```
    ///
    /// **The window is the SNAPSHOT window**, exactly as [`Self::last_food_transfers`]'s is, and for
    /// its reason: a move is a command, applied between two captures. Every shed **adds**, and
    /// `systems::reset_transfer_ledger` clears it after the turn capture has published it.
    /// Exported as `PopulationCohortState.food_left_behind`; **excluded from equality** below.
    ///
    /// **Fodder has no twin**: the fodder ledger closes no identity (it has no spoil or forfeit
    /// term), so dropped hay needs no booking to keep anything true.
    pub last_food_left_behind: f32,
    /// **THE FOOD THAT CROSSED BETWEEN THIS BAND'S LARDER AND ANOTHER'S THIS WINDOW** — supply-network
    /// balancing, an arriving trade shipment, an expedition of its own handing its pack back, or a
    /// party drawn off it walking away with cargo and provisions. Split by [`TransferLink`]; the
    /// published `transfer_received` / `transfer_sent` are its summed [`TransferLedger::received`] /
    /// [`TransferLedger::sent`].
    ///
    /// # It closes a hole the two terms above left open
    ///
    /// Food that crosses between two larders passes through **neither** `food_income` (Σ per-source
    /// `actual`, which is what this band's own workers produced) nor `food_consumption` (what its
    /// people ate) — so it is its own term of the identity, which is
    /// therefore
    ///
    /// ```text
    /// larder_delta == food_income − food_consumption − spoiled − left_behind
    ///                 + transfer_received − transfer_sent
    /// ```
    ///
    /// pinned against real turns by `integration_tests/tests/transfer_food_ledger.rs`.
    ///
    /// **ONE LEDGER FOR EVERY BAND-TO-BAND MOVEMENT, NOT ONE PER PRODUCER.** A supply-network
    /// transfer and a trade shipment are the same fact — *food that crossed between bands outside
    /// income and consumption* — and minting a term per mechanism is how a ledger acquires five
    /// fields that answer one question. What the player asked for is coarser than the mechanism list
    /// and finer than one number: **by what link**, which is the two arms of [`TransferLink`] and
    /// nothing else.
    ///
    /// # The window is the SNAPSHOT window, not the turn
    ///
    /// Unlike its two siblings, this has writers **outside** `run_turn`: a `send_trade_expedition`
    /// (or `send_expedition`) command debits the larder when it is applied, which is between one
    /// capture and the next. So it accumulates — every writer **adds** — and
    /// `systems::reset_transfer_ledger` clears it in the Snapshot stage *after* the capture has read
    /// it. That makes the window exactly the interval a client sees between two published frames,
    /// which is the interval its `larder_delta` measures.
    ///
    /// Excluded from equality below, like the rest of the per-turn telemetry.
    pub last_food_transfers: TransferLedger,
    /// **THE FODDER THAT CROSSED BETWEEN THIS BAND'S LARDER AND ANOTHER'S THIS WINDOW** — the hay twin
    /// of [`Self::last_food_transfers`], on the same window, the same accumulate/reset discipline and
    /// the same [`TransferLink`] split.
    ///
    /// **It closes no identity**, and deliberately: the reconciliation identity above is the food
    /// one. What this is for is the two things hay was silent about — the rows that say a neighbour's
    /// camp is where the hay went, and the fodder runway, which counts a store down and must know
    /// that the store is being topped up (`snapshot::population`).
    ///
    /// Both arms are live: the `local` one is a logistics delivery of hay between two camps,
    /// the `route` one is a shipment carrying bales — see
    /// [`PopulationCohort::last_turn_fodder_transfers`].
    pub last_fodder_transfers: TransferLedger,
    /// **THE SAME WINDOW'S CROSSINGS, ONE ROW PER (good, rating, direction, cause, counterparty,
    /// party)** — the cause detail beneath the two ledgers above, and the one account materials have.
    /// See [`TransferCrossing`].
    ///
    /// Written only through [`Self::book_crossing`], which books a food or fodder crossing into its
    /// ledger in the same call, so the crossings and the ledger arms cannot drift. The same
    /// accumulate/reset discipline and the same snapshot window as [`Self::last_food_transfers`];
    /// copied to [`PopulationCohort::last_turn_transfer_crossings`] before the turn capture.
    /// Excluded from equality below, like the rest of the per-turn telemetry.
    pub last_transfer_crossings: Vec<TransferCrossing>,
    /// **THE HAY THIS BAND'S PENS ARE SHORT, PER TURN** — `Σ max(0, demand_grass − footprint_intake)`
    /// over every pen the band kept this turn, in fodder units. Written by
    /// `advance_labor_allocation` once its assignment loop has seen every row, and exported as
    /// `PopulationCohortState.fodder_need`.
    ///
    /// **It is the GAP, not the gross demand.** Grazing is free; hay is the thing the player has to
    /// grow, so the roll-up states what the land does not cover. A pen's own share is not published:
    /// a pen row states how much MORE it needs (`Herd::pen_fodder_shortfall`), which is that pen's
    /// share of this less the hay its keeper actually carried in.
    ///
    /// ⛔ **The sim sums it, not the client** — the standing rule the retired `pen_feed_upkeep` was
    /// minted under. A client cannot sum pen rows anyway: a herd row is fog-filtered, so a pen out of
    /// sight would silently drop out of a total the band certainly still owes.
    ///
    /// A band with no hay still keeps herds that are short for exactly this much.
    ///
    /// Reset then re-summed every turn, and **excluded from equality** below, like the rest of the
    /// per-turn telemetry.
    pub last_fodder_need: f32,
    /// **THE HAY THIS BAND GREW THIS TURN, PER TURN** — the `FODDER` its fodder Fields harvested,
    /// summed across the band's Forage rows (the same total the pens' `K_pen` flow term is split
    /// from). Exported as `PopulationCohortState.fodder_income`, the fodder twin of
    /// `food_income`, and the income term of the fodder runway.
    ///
    /// **The RAW harvest, deliberately** — not the per-herd rate stamped onto
    /// `Herd::fodder_delivery_rate`. What was grown is a fact about the Fields, and a readout that conflated the two would tell a
    /// band its hay had failed when its herds had merely not yet drawn it.
    ///
    /// Reset then re-summed every turn, and **excluded from equality** below.
    pub last_fodder_inflow: f32,
    /// **THE HAY THIS BAND'S PENS WILL ACTUALLY DRAW, PER TURN** — [`Self::last_fodder_need`] as
    /// asked of the store, summed over the same pens and tamed herds, in fodder units.
    ///
    /// **It is the rate the fodder runway counts down** (`PopulationCohortState::turns_of_fodder`),
    /// and it is a second number rather than a use of the need beside it because the two answer
    /// different questions: the need is what the pens are *missing* — the alarm — while this is what leaves the `FODDER` store. A runway taken on the need would count
    /// a store nothing draws down to empty and then go on reading full, which is the defect this
    /// field exists to close.
    ///
    /// **Not published itself.** The client renders the need, the income and the runway; the drain is
    /// the runway's own input.
    ///
    /// Reset then re-summed every turn, and **excluded from equality** below.
    pub last_fodder_drain: f32,
    /// **THE PART OF [`Self::last_fodder_need`] OWED BY PENNED HERDS** — the hay gap of the pens alone
    /// (`Herd::is_corralled`), per turn. A tamed herd that roams is never starved by its gap
    /// (`pen_fed_fraction` is not written for it), so only this part can leave a herd going without:
    /// the logistics fodder row reads it to tell a shortage from hay that merely helps a herd grow.
    ///
    /// Reset then re-summed every turn, and **excluded from equality** below.
    pub last_pen_fodder_need: f32,
    /// **THE STANDING MATERIAL BILL THIS BAND'S HOLDINGS RAN UP THIS TURN**, per material id — the
    /// material twin of [`Self::last_fodder_need`] (`docs/plan_standing_upkeep.md` §2.7), summed
    /// across **both** webs' rows by `advance_labor_allocation`.
    ///
    /// ⛔ **The sim sums it, not the client** — [`Self::last_fodder_need`]'s own rule, and
    /// load-bearing for its own reason: herd rows are **fog-filtered**, so a client-side total
    /// silently drops a pen out of sight the band still owes for.
    ///
    /// Reset then re-summed every turn, and **excluded from equality** below, like the rest of the
    /// per-turn telemetry.
    pub last_material_need: std::collections::BTreeMap<String, f32>,
    /// **WHAT THE ROADS THIS BAND KEEPS WERE BILLED IN MATERIAL THIS TURN**, per material id - the
    /// road twin of [`Self::last_material_need`], written by `bill_and_stock_roads`. One of the three
    /// seams [`Self::material_draw`] sums. Last turn's figure is what staffing reads (a one-turn lag).
    pub last_road_material_bill: std::collections::BTreeMap<String, f32>,
    /// **WHAT THE BAND'S FUNDED BUILDS DREW IN MATERIAL THIS TURN**, per material id - the third seam
    /// of [`Self::material_draw`], written by `advance_labor_allocation` from the builds' wants.
    pub last_build_material_draw: std::collections::BTreeMap<String, f32>,
    /// **THE BAND'S ORDERS** (#860), per kind id (`"food"`, `"fodder"` or a material id): the target,
    /// the priority and who works the kind. Intent: inside equality, saved. A kind absent here has
    /// no order and is crewed by hand.
    pub orders: std::collections::BTreeMap<String, BandOrder>,
    /// **A LEADER BAND'S GOALS FOR THE GOODS WITH NO ORDER** (#1075, `docs/plan_logistics.md` §3.1),
    /// keyed by good id (a material id or an equipment item id): how much of it the leader wants held,
    /// in whole units. A good with a [`BandOrder`] keeps its goal in the order's `target` instead
    /// (turns for food and fodder), so a good is never in both. Only a band with a leader has goals
    /// (`logistics::apply_band_goal` refuses the rest); an unset good reads the config default
    /// (`logistics::goal_units`). Intent: inside equality, saved.
    pub goals: std::collections::BTreeMap<String, u32>,
    /// **THE KINDS THE CHIEF TOOK OVER THAT THE EVENT FEED HAS NOT SAID YET**: written by
    /// `keep_on_hand::manage_dig_rows` when the leader's arrival creates orders, drained by
    /// `leadership::announce_chief_takeover` into one line per band. Saved: the announcement can
    /// span a command.
    pub unannounced_takeover: Vec<String>,
    /// **WHICH ORDER LISTS EACH FORAGE OR HUNT ROW** (#860): source key (`keep_on_hand::source_key`)
    /// -> the order kind (`"food"` or `"fodder"`) whose chief works the row. A row absent here is the
    /// player's, whoever owns the kind: the chief never touches it, hand commands on it work, and the
    /// order counts what it brings in. Intent: inside equality, saved.
    pub order_rows: std::collections::BTreeMap<String, String>,
    /// **KINDS WHOSE EXISTING ROWS THE CHIEF MUST ADOPT ON THE NEXT PASS**: set by his arrival and by
    /// a whole-kind claim, drained by `food_orders::manage_food_orders` (which lists every forage and
    /// hunt row the band holds under the order its product belongs to). Saved.
    pub adopt_pending: std::collections::BTreeSet<String>,
    /// **ROWS THE PLAYER HANDED TO THE CHIEF ONE AT A TIME** (`keep_on_hand::claim_row`): a subset of
    /// `order_rows`' keys. The managing passes never retire such a row; outside the chief's chosen set
    /// it stays listed under the order at zero hands ("in reserve"). A row the chief listed himself is
    /// not here and is retired when he drops it. Cleared by `release_row`. Intent: inside equality, saved.
    pub handed_rows: std::collections::BTreeSet<String>,
    /// **EACH CHIEF ROW'S SHARE OF ITS ORDER**, per `(kind, site)` - see [`KeepShare`]. A row with no
    /// entry is staffed to nobody. Derived by `keep_on_hand::manage_dig_rows` each pass; outside equality.
    pub keep_shares: Vec<(String, KeepShare)>,
    /// **WHAT THE ORDER'S CANDIDATE SITES GIVE A TURN AT ITS FLOOR**, per kind: the total of every
    /// candidate site's take without drawing any down. For a material that never regrows it is the
    /// larger of the order's want and the band's draw, so it never reads short. Published beside the
    /// order; derived, outside equality.
    pub keep_sustainable: std::collections::BTreeMap<String, f32>,
    /// **THE HEADS THE ORDER'S WANT STILL ASKS FOR PAST THE ROWS THE CHIEF LISTED**, per kind: the
    /// chief lists sources only while the hands he can deal last
    /// (`food_orders::manage_food_orders`), and the sources he left off would have taken this many
    /// more. The order line adds it to the wanted refill crew so "N hands short" reads the whole
    /// want. Published beside the order; derived, outside equality.
    pub keep_unlisted_heads: std::collections::BTreeMap<String, u32>,
    /// **THE HARVEST CREW THE CHIEF WANTS ON EACH FORAGEABLE SITE WITH A BUILD UNDERWAY**, by source key
    /// (`f:x,y`): the heads the site's full harvest crew takes at the probe's per-hand rate
    /// (`food_orders::manage_food_orders`, listed or not). A proposal waits until every such site holds
    /// its crew. Derived each pass, outside equality.
    #[serde(skip)]
    pub keep_build_sites: std::collections::BTreeMap<String, u32>,
    /// **THE BAND IS SHORT OF FOOD** (the food order reads Falling, or the food want exceeds what the
    /// sites the band already works bring in): the deal then funds the chief's new food sites BEFORE
    /// the builds. Derived each pass by `food_orders::manage_food_orders`, outside equality.
    #[serde(skip)]
    pub food_short: bool,
    /// **WHAT THE ORDER'S CHIEF-AVAILABLE SITES CAN GIVE A TURN AGAINST WHAT IT WANTS**, per kind - see
    /// [`KeepReach`]. Published beside the order as its `limit`; derived, outside equality.
    pub keep_reach: std::collections::BTreeMap<String, KeepReach>,
    /// **THE HANDS THE SIM MAY STAFF** (`staffing::staffable_pool`) as the last managing pass read
    /// them - the ceiling on any one order's hands wanted. Derived, outside equality.
    pub order_pool: u32,
    /// **THE TURNS OF FOOD A FOOD-FOCUS WARD KEEPS ON HAND ABOVE ITS ORDER** (`crate::city`,
    /// `leadership_config.specialization_food_extra_turns`); `0` for every other band. Stamped each
    /// turn by `city::advance_ward_focus` at the end of Population, but READ earlier in the turn (the
    /// labor pass's food order target) and by the first frame after a load, before anything restamps
    /// it, so it is saved: dropped, a loaded focus ward would read 0 and run 10 turns short.
    /// Outside equality.
    pub food_focus_turns: u32,
    /// **WHERE THE GAME PICKED TO DIG**, per mined material - the best-ranked site this turn's
    /// management found, whether or not a row stands on it. Published beside the order; derived
    /// telemetry outside equality.
    pub last_keep_site: std::collections::BTreeMap<String, UVec2>,
    /// **THE MATERIALS THIS BAND'S OWN SOURCES CREDITED THIS TURN**, per material id — the take
    /// side of the same ledger, and the twin of [`Self::last_fodder_inflow`].
    ///
    /// It is **reported, never recomputed**: the amounts `credit_material_yield` actually deposited,
    /// which is the same discipline `SourceYield::materials` carries. What a **bench** adds is not
    /// here — a bench is not a source row and it deposits nothing until its meter crosses — so this
    /// is only *half* the band's inflow. ⛔ **Never read it as the whole**: read
    /// [`Self::material_income`], which is the figure the wire publishes and the shortfall Alert
    /// judges against.
    pub last_material_income: std::collections::BTreeMap<String, f32>,
    /// **WHAT THE ROADS THIS BAND STANDS ON WERE BILLED THIS TURN**, in work units — the summed
    /// **stamped** keeping of every road under the band's own tile (the route arc's rule 2, and
    /// there is no radius). Written by [`crate::systems::settle_bands_roadwork`] and exported as
    /// `PopulationCohortState.roadwork_demand`.
    ///
    /// ⛔ **The sim sums it, not the client** — [`Self::last_fodder_need`]'s rule, and load-bearing
    /// for its own reason: **route rows are fog-filtered**, so a road out of sight would silently
    /// drop out of a client-side total while the band certainly still owes its keeping.
    ///
    /// **Published whether or not the band staffs the role**, exactly as the hay need is: a band
    /// that has nobody on `roadwork` still owes exactly this much, and this is the field that says
    /// so.
    ///
    /// Reset then re-summed every turn, and **excluded from equality** below, like the rest of the
    /// per-turn telemetry.
    pub last_roadwork_demand: f32,
    /// **WHAT THIS BAND'S ROAD KEEPERS PAID INTO THOSE ROADS THIS TURN**, in work units — the
    /// supply half of [`Self::last_roadwork_demand`], and this band's **own contribution** rather
    /// than the roads' totals: several bands may stand on one road and each pays a part
    /// (`docs/plan_standing_upkeep.md` §2.5).
    ///
    /// Reset then re-summed every turn, and **excluded from equality** below.
    pub last_roadwork_supplied: f32,
    /// **WHAT EACH STANDING POOL'S SITES REQUIRED THIS TURN AND WHAT THE SETTLEMENT GAVE THEM** —
    /// the two pools' (Roadwork and Builders) tables of equipment, one line per `(pool, item)`
    /// (`docs/plan_pool_toe.md` §4, narrowed by `docs/plan_site_crews.md` §4). Exported as
    /// `PopulationCohortState.pool_toe`.
    ///
    /// ⛔ **IT IS REPORTED, NEVER RECOMPUTED** — [`Self::last_material_income`]'s discipline. The
    /// figures are the ones `systems::labor::plan_pool_tools` actually settled this turn, read
    /// straight off that plan, because a capture that struck the requirement a second time would be
    /// a second answer free to disagree with the hands that worked.
    ///
    /// **A line exists only where the pool required something.** A pool that wants nothing of an
    /// item has no line; a pool whose requirement was met keeps its line with `filled >= required`
    /// — ⛔ *covering* the requirement rather than equalling it, see [`PoolToeLine::filled`] — which
    /// is what lets a reader tell *satisfied* from *not applicable*.
    ///
    /// Cleared before every early exit out of the band's turn and rewritten from the settled plan,
    /// on [`Self::last_fodder_need`]'s rule and for its reason — a band that sheds its last hand
    /// must stop republishing last turn's tools. **Excluded from equality** below, like the rest of
    /// the per-turn telemetry.
    pub last_pool_toe: Vec<PoolToeLine>,
    /// **THE TOOLS EACH DECLARED BUILD'S BUILDERS ASKED FOR THIS TURN, AND WHAT THEY WERE GIVEN**,
    /// one line per `(build, item)` — exported on each source row as `buildToe`, and read by the
    /// craft suggestions (`craft_suggestions::band_tool_shortfall_lines`) so a tool a build is short
    /// of is suggested. Struck from the settled plan (`systems::labor::plan_pool_tools`), cleared
    /// before every early exit of the band's turn on [`Self::last_pool_toe`]'s rule. **Excluded from
    /// equality** below.
    pub last_build_toe: Vec<BuildToeLine>,
    /// **THE KEEPING TOOLS THIS BAND'S SITE CREWS WERE ISSUED THIS TURN**, one line per `(site, item)`
    /// — the units the band-wide settlement handed each site crew for its keeping hands
    /// (`docs/plan_site_crews.md` §2.3).
    ///
    /// It is not on the wire as a line: a site crew is not a pool, and what the row shows is its own
    /// `upkeepToolsShort`. It exists because **one unit arms one person per turn across both
    /// accounts** — the take crews' per-head item budget is struck less what the settlement already
    /// issued ([`Self::pool_issued`]), and a keeping axe is as issued as a Roadwork one. **It is per
    /// site** so a quote for one site can strike every *other* site's issue and price its own at the
    /// crew it is asked about ([`Self::issued_excluding_site`]).
    ///
    /// Reported, never recomputed, and cleared before every early exit of the band's turn on
    /// [`Self::last_pool_toe`]'s rule. **Excluded from equality** below.
    pub last_keeping_issued: Vec<KeepingIssue>,
    /// **HOW MANY OF EACH KEEPING POOL'S KEEPERS THE TURN'S BILL DID NOT CONSUME** (issue #715) —
    /// one line per **keeping** pool, exported as `PopulationCohortState.pool_crew`.
    ///
    /// ⛔ **REPORTED, NEVER RECOMPUTED** — [`Self::last_pool_toe`]'s discipline. The figure is the
    /// one `systems::labor::pool_rates` struck for this pool this turn, *after* the bare-hand
    /// top-up spent what it could, so it says *"these people did nothing at all"* and not *"the
    /// geared plan had no use for them"*. A client re-deriving it from the pool's published TOE
    /// would report hands the sim has working (issue #714's own case).
    ///
    /// ⛔ **ONE POOL, `roadwork`, AND `builders` IS NOT ONE.** Roadwork is the only keeping pool
    /// left (`docs/plan_site_crews.md` §1). Staffing deals each build its
    /// own builders up to the rung's cap, so no builder is ever left standing by a plan that
    /// wanted fewer; builders have no line here.
    ///
    /// **A pool with a head count and no roads states its whole head count**, which is the common
    /// case. A cohort with no [`BandId`] keeps no roads (`settle_bands_roadwork` runs under one,
    /// because a road's keeper *is* a band) and states no line.
    ///
    /// Held in pool-token order, cleared before every early exit out of the band's turn and
    /// rewritten from the turn that settled, on [`Self::last_pool_toe`]'s rule. **Excluded from
    /// equality** below, like the rest of the per-turn telemetry.
    pub last_pool_crew: Vec<PoolCrewLine>,
    /// **THE MATERIALS THIS BAND HAS ALREADY BEEN WARNED ABOUT**, in id order — the edge gate on the
    /// `material_shortfall` alert, so a standing famine pushes one line rather than one a turn.
    ///
    /// **Transient and deliberately NOT checkpointed**, exactly as `Herd::pen_starving` is: a
    /// rollback may re-announce once, which is cheaper than a second persisted flag and is the
    /// concession that mechanic already makes. Excluded from equality below with the rest of the
    /// per-turn telemetry — a warning already given is not *intent*.
    pub material_shortfall_warned: Vec<String>,
    /// **THE MATERIALS THE BENCH'S QUEUE HAS ALREADY WARNED THIS BAND IT WILL RUN SHORT OF**, in id
    /// order — the edge gate on the `bench_material_short` notice, replaced each turn so a material
    /// that recovers and then runs short again re-announces. Transient and excluded from equality
    /// exactly as [`Self::material_shortfall_warned`] is.
    pub bench_short_warned: Vec<String>,
    /// **HOW THIS BAND SPLITS A MAINTENANCE POOL IT CANNOT STRETCH** — the player's own choice
    /// between *everything degrades a little* and *the biggest investments stay whole*
    /// ([`crate::intensification::UpkeepFundMode`], `docs/plan_standing_upkeep.md` §2.5).
    ///
    /// **It is intent, not telemetry**, so — unlike every field above it — it is part of this
    /// allocation's *identity* and rides the manual `PartialEq` below. It is `SimState` by the same
    /// route the assignments are: `capture_sim_state` clones the whole component.
    pub upkeep_fund_mode: crate::intensification::UpkeepFundMode,
    /// **THE BUILDS THIS BAND HAS DECLARED** (`docs/plan_labor_at_scale.md` → "Builds join the site's
    /// crew"). There is no queue and no order: every declared build is worked every turn by the
    /// builders staffing puts on it ([`Self::build_crews`]), in parallel with the others, and ranked by
    /// its site's one Priority. Insertion order is kept only so iteration is deterministic.
    ///
    /// # THE DECLARATION IS THE INTENT
    ///
    /// It replaces the retired per-row `improvement`, and there is exactly **one** authority
    /// (§2.4): two would drift, and the meter would go on creating entries nobody asked for. What
    /// stays derived is *which rung* an entry names — `forage::patch_build_verb` /
    /// `fauna::herd_build_verb` read the meters, so an entry on ground that has moved on is **dead
    /// rather than stalled**, and the declaration answers only for a meter at zero.
    ///
    /// **Nothing enrols itself, and a rung that erodes back below its cost is not re-adopted.**
    /// Repairing it is a fresh decision the player makes by declaring it again.
    ///
    /// **It is intent, not telemetry**, so it rides the manual `PartialEq` below beside the
    /// assignments and the fund mode, and it is `SimState` by the same route they are
    /// (`capture_sim_state` clones the whole component).
    pub builds: Vec<BuildDeclaration>,
    /// **The band's militia**: how many of its workers answer the call when its camp is attacked
    /// or a war party is raised. A count, clamped to the working-age workers in camp at use; a
    /// new band opens at `battle.militia_opening_share` of its workers.
    pub militia: u32,
    /// **The band's skill levels** - the army's and the militia's ([`crate::battle::BandSkill`]).
    /// State, not intent: it rides the save with the component and is outside the equality.
    pub skill: crate::battle::BandSkill,
    /// **The militia a carried-over battle has pulled out of this turn's labor pool** — the workers
    /// [`crate::battle::muster_carried_battles`] stamped before labor ran, so
    /// `advance_labor_allocation` staffs from the pool less these hands (the battle outranks the
    /// hunt). Per-turn, never saved, outside the equality: `resolve_battles` clears it every turn.
    #[serde(skip)]
    pub militia_in_battle: u32,
    /// **THE BUILDERS STAFFING PUT ON EACH DECLARED BUILD THIS TURN**, keyed by source — a road has
    /// no labor row to carry a crew, which is why this is not a field of [`LaborAssignment`].
    /// Restated whole by every staffing run ([`Self::apply_build_crews`]); **excluded from equality**
    /// below, like the rest of the per-turn staffing telemetry.
    pub build_crews: Vec<(BuildSource, BuildCrew)>,
    /// ⛔ **THIS BAND'S STOOD-DOWN WORK PARTIES, STILL WALKING HOME** (#706) — what
    /// [`crate::work_party::WorkParty::walk_home`] turned each ended posting into. It lives here, not
    /// on a row, because it outlives the row: an unassign, a lapse or `cancel_order` ends the row
    /// that very command, while its porters and its load are still days from home. Each group lands
    /// (and rots by its walk) the turn its walk ends, and its hands are away from the band's pool
    /// until then ([`Self::walking_home`], [`BandWorkforce::walking_home`]).
    ///
    /// **State, not intent**: where the band's people are standing is a fact about the world, so
    /// — like a row's party — it is outside the manual `PartialEq` below.
    pub homeward: Vec<crate::work_party::HomewardWalk>,
    /// **THE BAND'S SCOUTS LENT AND BORROWED, AND WHAT IT HAS LEFT TO LEND** (a tribe member's
    /// unwatched side passes to the other members, `tribe_levy::apply_scout_lending`). A derived
    /// fact, restamped by every staffing and every lending step; it rides the save because the Scout
    /// row's `workers` includes the lent heads. **Outside the manual `PartialEq` below.**
    pub scout_lending: ScoutLending,
}

/// **A BAND'S OWN SCOUTS, WHAT IT COULD STILL LEND, AND THE HEADS LENT AND BORROWED.** The `own_*`,
/// tile and `spare_*` fields are stamped by the band's staffing ([`ScoutLending::stamp_own`]); the
/// `lent_*` and `borrowed_*` fields by the tribe's lending step. Lent heads sit on the band's Scout
/// row (`workers`, `staffing`) and see for another member; borrowed heads are other members' scouts
/// working this band's side, whose scout-tiles count toward its own `seen`.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct ScoutLending {
    /// The band's own scouts (its stretch's crew), lent heads excluded.
    pub own_kitted: u32,
    pub own_bare: u32,
    /// Tiles one kitted / one bare scout of the band adds.
    pub kitted_tiles: u32,
    pub bare_tiles: u32,
    /// Heads the band could lend now: the levy budget left after its own crews, within the hands free.
    pub spare_heads: u32,
    /// Of those, the kitted ones the shelf can still arm.
    pub spare_kitted: u32,
    /// Scout heads on this band's Scout row working other members' sides.
    pub lent_kitted: u32,
    pub lent_bare: u32,
    /// Scout heads from other members working this band's side, and the scout-tiles they see.
    pub borrowed_heads: u32,
    pub borrowed_tiles: u32,
}

impl ScoutLending {
    /// Restamp the band's own scouts and what it could lend; lent and borrowed heads are cleared
    /// (the tribe's lending step puts them back).
    pub fn stamp_own(
        &mut self,
        scouts: crate::staffing::ScoutCrew,
        offer: crate::staffing::ScoutOffer,
    ) {
        *self = Self {
            own_kitted: scouts.kitted,
            own_bare: scouts.bare,
            kitted_tiles: offer.kitted_tiles,
            bare_tiles: offer.bare_tiles,
            spare_heads: offer.spare_heads,
            spare_kitted: offer.spare_kitted,
            ..Self::default()
        };
    }

    /// Scout heads lent to other members.
    pub fn lent(&self) -> u32 {
        self.lent_kitted + self.lent_bare
    }

    /// The scout-tiles the band's own scouts see.
    pub fn own_seen(&self) -> u32 {
        self.own_kitted * self.kitted_tiles + self.own_bare * self.bare_tiles
    }
}

/// Equality is **intent only** — two allocations with equal `assignments`, `upkeep_fund_mode` and
/// `builds` are equal regardless of the derived `last_yields` telemetry. This keeps the
/// per-turn telemetry out of any state comparison (it is deliberately not part of the assignment's
/// identity).
///
/// ⛔ **The queue counts, and its ORDER counts.** It is what the band is building and in what order,
/// which is as much the player's intent as the head-counts are: leave it out and two allocations
/// with different queues compare equal, so the rollback record and the command no-op guard both
/// report *nothing changed* on the one input the whole funding rule reads.
impl PartialEq for LaborAllocation {
    fn eq(&self, other: &Self) -> bool {
        self.assignments == other.assignments
            && self.orders == other.orders
            && self.goals == other.goals
            && self.order_rows == other.order_rows
            && self.handed_rows == other.handed_rows
            && self.upkeep_fund_mode == other.upkeep_fund_mode
            && self.builds == other.builds
            && self.militia == other.militia
    }
}

/// **ONE LINE OF A SITE'S KEEPING-TOOL CLAIM** — a tool one people's crews keeping the site asked
/// for this turn and what their band-wide settlement handed it (`docs/plan_site_crews.md` §2.3).
/// Stamped on the source and published, **to that people only**, as the site's `upkeepToe`, so a
/// shortage names its item; the site's `upkeepToolsShort` is read off the same viewer's lines.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct KeepingToolLine {
    /// **Whose crews claimed it.** A rival's tool stock is not the viewer's to read, so the capture
    /// publishes a viewer only its own people's lines.
    pub faction: FactionId,
    /// The `equipment.json` item id.
    pub item: String,
    /// Units the site's planned keeping hands claimed — `hands ÷ workers_per_unit`.
    pub required: f32,
    /// Units the settlement handed the site.
    pub filled: f32,
}

impl KeepingToolLine {
    /// Short is `filled < required`.
    pub fn is_short(&self) -> bool {
        self.filled < self.required
    }
}

/// **ADD ONE CREW'S KEEPING-TOOL LINES TO A SOURCE'S** — stamped as `faction`'s, summed per
/// `(faction, item)`: several bands of one people can keep one source, exactly as its
/// `upkeep_supplied` and `upkeep_hands` accumulate, and two peoples' claims stay apart.
pub fn merge_keeping_tool_lines(
    into: &mut Vec<KeepingToolLine>,
    faction: FactionId,
    add: &[KeepingToolLine],
) {
    for line in add {
        match into
            .iter_mut()
            .find(|held| held.faction == faction && held.item == line.item)
        {
            Some(held) => {
                held.required += line.required;
                held.filled += line.filled;
            }
            None => into.push(KeepingToolLine {
                faction,
                ..line.clone()
            }),
        }
    }
}

/// **ONE SITE CREW'S KEEPING ISSUE OF ONE ITEM** — a row of [`LaborAllocation::last_keeping_issued`]:
/// the units the band-wide settlement handed that site's keeping hands this turn
/// (`docs/plan_site_crews.md` §2.3).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct KeepingIssue {
    /// The site whose crew was issued the units.
    pub source: BuildSource,
    /// The equipment item id.
    pub item: String,
    /// Units issued — whole per site, because a site crew is a group of one in the settlement.
    pub units: f32,
    /// **Units the site's keeping hands claimed** — the requirement the settlement was struck
    /// against, so `(required − units).max(0)` is what this site's crew went without. It is what the
    /// craft suggestions read a site crew's shortfall off ([`crate::craft_suggestions`]); a line the
    /// settlement reached with nothing reads `units 0` against its claim rather than being absent.
    pub required: f32,
}

/// **ONE LINE OF ONE STANDING POOL'S TABLE OF EQUIPMENT** — a row of
/// [`LaborAllocation::last_pool_toe`], and the shape the wire's `poolToe` is written from.
///
/// ⛔ **IT IS A READOUT OF THE SETTLEMENT, NOT A SECOND DERIVATION.** Both figures come off the
/// plan `systems::labor::plan_pool_tools` struck for this band this turn: the requirement is the
/// hands the split put on the pool's sites divided by what one unit crews, and the fill is what
/// `settle_scarce_store` handed those claims out of the band's own stock.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PoolToeLine {
    /// Which pool, as the job it is staffed on — published through
    /// [`crate::equipment_config::KitJob::as_str`], which is the same token
    /// [`LaborTarget::kind`] answers for the row, so the wire carries one spelling of a pool name.
    pub pool: crate::equipment_config::KitJob,
    /// The equipment item id this line is about.
    pub item: String,
    /// **Units the pool's sites require this turn**, summed over its sites — one unit per hand on a
    /// site the tool serves, divided by the item's `workers_per_unit`. Never zero: a line with
    /// nothing required is not published at all.
    pub required: f32,
    /// **Units the band-wide settlement gave this pool**, summed over the same sites.
    ///
    /// ⛔ **IT IS IN WHOLE UNITS AND MAY EXCEED [`Self::required`]**, so the satisfied test is
    /// `filled >= required` and a shortfall is `(required - filled).max(0.0)` — **never**
    /// `filled == required`, and never a bare subtraction, which goes negative. A tool is a
    /// countable object carried by a **person**, so [`crate::settle_scarce_tools`] pays each
    /// `(pool, tier)` group `ceil` of its bid in whole tools: a pool whose hands come to
    /// a fraction of a unit — one keeper spending part of a turn on a dirt road requires `0.136` of
    /// the earthmoving gear — is handed the one whole tool that keeper carries, and the line reads
    /// `filled 1.0` against `required 0.136`. That is the **common** case, not an edge one, because
    /// a pool's hands come out of a continuous split.
    ///
    /// A positive `filled` short of `required` is what the priority settlement left the pool after
    /// the tiers above it were served; `0` is a pool it reached with nothing.
    pub filled: f32,
}

/// **ONE KEEPING POOL'S CREW ACCOUNT** — a row of [`LaborAllocation::last_pool_crew`], and the
/// shape the wire's `poolCrew` is written from (issue #715).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PoolCrewLine {
    /// Which pool, as the job it is staffed on — published through
    /// [`crate::equipment_config::KitJob::as_str`], the same token [`LaborTarget::kind`] answers
    /// for the row. Only the four **keeping** pools appear; see
    /// [`LaborAllocation::last_pool_crew`] for why `builders` does not.
    pub pool: crate::equipment_config::KitJob,
    /// **Keepers the turn's bill left standing**, in keepers and fractional — struck **after** the
    /// bare-hand top-up (`systems::labor::PoolRates::idle_keepers`). `0` is a pool that employed
    /// every hand it was given.
    ///
    /// ⛔ **IT MEANS NOTHING WITHOUT [`Self::keepers`]**, which is the head count it was struck
    /// against.
    pub idle_keepers: f32,
    /// **THE HEAD COUNT [`Self::idle_keepers`] WAS STRUCK AGAINST** — the keepers this pool held
    /// when the turn settled it (`systems::labor::PoolRates::keepers`), in keepers and a float for
    /// the neighbour's reason: every hand quantity on this wire is one, and a reader subtracting
    /// its own head count from this casts nothing.
    ///
    /// ⛔ **IT IS WHAT MAKES THE FIGURE ABOVE READABLE AFTER AN EDIT.** `assign_labor` writes the
    /// band's row the instant the player presses the stepper, **outside** the turn, while this line
    /// is stamped only where the turn settles the pool — so from that press until the next turn
    /// resolution the row carries the new head count and `idle_keepers` still describes the old
    /// one. A reader projecting the pending edit takes `idle_keepers + (the row's current head
    /// count − keepers)`; one that reads `idle_keepers` alone answers with staffing the player has
    /// already left behind.
    pub keepers: f32,
}

/// **WHICH SOURCE A BUILD DECLARED BUILD NAMES** — a patch by its tile, a herd by its id.
///
/// **Deliberately NOT a [`LaborTarget`]**, though the two name the same things. A target carries the
/// take crew's **floor** and its **species selection**, which are facts about *gathering* the
/// source and not about building on it; keying the queue by one would make "is this the entry for
/// that patch" depend on a stance the player might have changed since, and would invite the floor
/// to be read at a build site that has no business with it.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum BuildSource {
    /// A forage patch, by tile.
    Patch(UVec2),
    /// A fauna herd, by id.
    Herd(String),
    /// ⛔ **A ROAD TILE, by coord** — the route branch's build source, and the one that is **not
    /// backed by a labor row** (`docs/plan_standing_upkeep.md` §4.13b).
    ///
    /// A patch and a herd are each worked by a `Forage` / `Hunt` row, and the queue is pruned of
    /// anything the band no longer works. A road has no such row: the band that grades it is the
    /// band that **keeps** it, recorded on the road itself (`routes::Road::keeper`) — so the
    /// keeper *is* this source's membership, and the entry is retired the turn the band stops being
    /// the keeper, whether that is `abandon`, another band's adoption, or decay dropping the road
    /// back into the free floor. See [`LaborAllocation::holds_build_source`].
    Road(UVec2),
    /// **A DEPOSIT, by tile AND material** — the two extraction branches' build source
    /// (`docs/plan_extraction.md` §6).
    ///
    /// ⛔ **THE WORKING BELONGS TO A CAMP, LIKE A PATCH — NOT TO NOBODY, LIKE A ROAD.** This is the
    /// one place the arc deliberately does *not* copy [`BuildSource::Road`]. A road follows no one
    /// and is free to leave, which is why it belongs to no camp; **a quarry you walk away from is a
    /// quarry you lost**, and that is what puts a working on the move-or-stay decision. So it *is*
    /// backed by a labor row ([`LaborTarget::Extract`]) and is pruned exactly as a patch's entry is:
    /// no row, no holding.
    ///
    /// The material is part of the key for [`LaborTarget::Extract`]'s reason — one tile can hold two
    /// deposits, and a `fell` queued on the timber is not a `quarry` queued on the rock beneath it.
    Deposit { tile: UVec2, material: String },
    /// **AN IMPROVEMENT ON ONE TILE OF A TILE-KIND BRANCH** - `(tile, branch)`, the key of
    /// [`crate::tile_improvement::TileImprovementRegistry`]. **Backed by a labor row**, a working's
    /// reading ([`LaborTarget::Tile`]): the build's own crew raises it and the crew on the row
    /// keeps it, so the entry is pruned exactly as a deposit's is - no row, no holding.
    Tile { tile: UVec2, branch: BranchId },
    /// **AN IMPROVEMENT A BAND HOLDS AT ITS CAMP** - `(band, branch)`, the key of the band half of
    /// [`crate::tile_improvement::TileImprovementRegistry`]. **Backed by a labor row**
    /// ([`LaborTarget::Band`]), the tile kind's reading: the build's own crew raises it and
    /// the crew on the row keeps it. The band id is part of the key so two bands' racks are two
    /// sources in every map the whole world shares (the site-crew denominators, the estimate claims).
    Band { band: BandId, branch: BranchId },
}

/// **THE ROAD-MEMBERSHIP ANSWER A CALLER WITH NO VIEW OF THE ROADS GIVES** — *"leave road entries
/// standing"*.
///
/// [`LaborAllocation::holds_build_source`] asks whether the band still keeps a road, and the answer
/// lives on `routes::Road::keeper`. Two kinds of caller cannot see it and do not need to: a seam
/// clearing a **labor row** cannot change a keeper, and `grade` / `pave` — the only path that
/// enqueues a road at all — writes the keeper immediately before declaring. The judge is the turn's
/// own prune in `systems::labor`, which holds the registry and runs before a single work unit is
/// aimed.
pub fn road_holding_unchanged(_tile: UVec2) -> bool {
    true
}

impl BuildSource {
    /// The source a labor row names, or `None` for a band-wide standing role — the one mapping from
    /// the take's vocabulary to the queue's.
    pub fn of(target: &LaborTarget) -> Option<BuildSource> {
        match target {
            LaborTarget::Forage { tile, .. } => Some(BuildSource::Patch(*tile)),
            LaborTarget::Hunt { fauna_id, .. } => Some(BuildSource::Herd(fauna_id.clone())),
            LaborTarget::Extract { tile, material, .. } => Some(BuildSource::Deposit {
                tile: *tile,
                material: material.clone(),
            }),
            LaborTarget::Tile { tile, branch } => Some(BuildSource::Tile {
                tile: *tile,
                branch: *branch,
            }),
            LaborTarget::Band { band, branch } => Some(BuildSource::Band {
                band: *band,
                branch: *branch,
            }),
            LaborTarget::Scout | LaborTarget::Warrior | LaborTarget::Roadwork => None,
        }
    }

    /// **The role key of the labor row that works this source** — [`FORAGE_ROLE_KEY`] for a patch,
    /// [`HUNT_ROLE_KEY`] for a herd, the same tokens [`LaborTarget::kind`] publishes. It is what a
    /// published declared build says its web is, so a client joins the band's queue to the band's
    /// labor rows on one spelling.
    pub fn kind(&self) -> &'static str {
        match self {
            BuildSource::Patch(_) => FORAGE_ROLE_KEY,
            BuildSource::Herd(_) => HUNT_ROLE_KEY,
            // **The band-wide keeping role**, because that is the row a road's entry joins to on the
            // Work board — a road has no take row of its own for a client to join against.
            BuildSource::Road(_) => ROADWORK_ROLE_KEY,
            // **The take row's own key**, unlike a road's: a working has a row, so a client joins
            // its queued `fell` or `quarry` to the crew that is actually standing on it.
            BuildSource::Deposit { .. } => EXTRACT_ROLE_KEY,
            // **The crew row's own key**, a working's reading: a tile improvement has a row, so a
            // client joins its declared build to the crew that is standing on it.
            BuildSource::Tile { .. } => TILE_ROLE_KEY,
            BuildSource::Band { .. } => BAND_ROLE_KEY,
        }
    }

    /// Whether this source is the one `target` works.
    pub fn names(&self, target: &LaborTarget) -> bool {
        match (self, target) {
            (BuildSource::Patch(tile), LaborTarget::Forage { tile: other, .. }) => tile == other,
            (BuildSource::Herd(id), LaborTarget::Hunt { fauna_id, .. }) => id == fauna_id,
            (
                BuildSource::Deposit { tile, material },
                LaborTarget::Extract {
                    tile: other,
                    material: worked,
                    ..
                },
            ) => tile == other && material == worked,
            (
                BuildSource::Tile { tile, branch },
                LaborTarget::Tile {
                    tile: other,
                    branch: worked,
                },
            ) => tile == other && branch == worked,
            (
                BuildSource::Band { band, branch },
                LaborTarget::Band {
                    band: other,
                    branch: worked,
                },
            ) => band == other && branch == worked,
            // **A road names no row.** `LaborTarget::Roadwork` is band-wide and covers every road
            // the band keeps, so it names no one of them — the same answer `Agriculture` gives a
            // patch.
            _ => false,
        }
    }
}

/// **WHAT AN ENTRY SAYS IT IS RAISING.**
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum BuildJob {
    /// A rung verb, stored as **the rung it raises** (a config identity), not as the verb's name.
    /// It is the **declaration**, and it answers only while the meter it
    /// names is at zero: `forage::patch_build_verb` / `fauna::herd_build_verb` derive the live rung
    /// from the meters otherwise, exactly as they already did.
    Climb(RungId),
    /// **The pen ring** — `extend_pen`. It is fencing work on the `animal:pen` rung, but the pen is
    /// already built, so there is no meter for a verb to name and the derived rung cannot say it.
    /// A queue kind states it instead, which is what the ring lost when it stopped naming a crew.
    ExtendPen,
    /// **THE OUTPUT COMMITMENT** — `set_herd_output` (`docs/plan_pen_standing_yield.md` §4). Like a
    /// ring it is work on a rung the herd already stands on, so there is no meter for a verb to name
    /// and the queue kind states it instead.
    ///
    /// # It CARRIES its rung, and the ring does not
    ///
    /// A ring is only ever fencing, so `ExtendPen` can answer `AnimalPen` with no state. A
    /// commitment happens at **either** managed rung — `steppe_runner` and `marsh_grazer` can never
    /// be penned and are exactly the species the arc exists for — and the rung is what *prices* the
    /// job (`husbandry.output_recommit_work_fraction × that rung's build.work_cost`). Stamped by the
    /// command off the herd's standing at the moment it was ordered, which is the same reading the
    /// handler validated against.
    SetHerdOutput(RungId),
}

impl BuildJob {
    /// **THE RUNG THIS ENTRY RAISES**, when it raises one - `None` for a ring and for a commitment,
    /// which work on a rung the source already holds.
    pub fn climb(self) -> Option<RungId> {
        match self {
            BuildJob::Climb(rung) => Some(rung),
            BuildJob::ExtendPen | BuildJob::SetHerdOutput(_) => None,
        }
    }

    /// **WHERE THE PLAYER SAID THE LAND SHOULD END UP** — the rung this entry climbs *to*, which is
    /// not the same thing as the rung it is raising this turn.
    ///
    /// # A DECLARED BUILD NAMES A DESTINATION, NOT A RUNG
    ///
    /// The four verbs always were destinations — `cultivate` means *take it to Cultivated*, `sow`
    /// means *take it to Field* — and with one position per source (`docs/plan_standing_upkeep.md`
    /// §2.8) that reading becomes literal: an entry lays **every leg between where the source stands
    /// and here**, in order, and stays at the head until it arrives. So `sow` on untended ground is
    /// two legs and costs the whole branch, where it used to skip the tended rung.
    ///
    /// # ⛔ IT IS DERIVED, NOT STORED, AND THAT IS DELIBERATE
    ///
    /// A destination stored beside `declared` would be a **second authority for one fact**: the map
    /// from verb to rung is total and exhaustive (`LadderConfig::rung_for_verb`), so
    /// the two could only ever agree or drift, and this arc has already shipped three defects of
    /// exactly that shape. If a future order ever names a rung its verb does not determine — *"take
    /// it to rung 4"* with one verb serving several — this becomes a field, and the one call site
    /// that reads it is here.
    pub fn destination(self, ladder: &crate::intensification::LadderConfig) -> RungId {
        match self {
            BuildJob::Climb(rung) => rung,
            // A ring is fencing work on a pen that already stands, so its destination is the rung it
            // widens (the herd ladder's `enclosed` rung): there is no leg to climb, only more of the
            // one the source is already on.
            BuildJob::ExtendPen => ladder
                .first_rung_with(
                    crate::intensification::SourceKind::Herd,
                    crate::intensification::RungTrait::Enclosed,
                )
                .rung_id(),
            // A commitment climbs nothing either - it re-sorts a herd on the rung it already holds,
            // which is the rung the order stamped.
            BuildJob::SetHerdOutput(rung) => rung,
        }
    }
}

/// **ONE DECLARED BUILD** — which source, and **where the player said the land should end up**
/// ([`BuildJob::destination`]). There is no queue: a declaration is worked by the site's own crew
/// (`docs/plan_labor_at_scale.md` → "Builds join the site's crew"), ranked by the site's one
/// Priority, and what it is raised with is not the declaration's to say — the tools follow from the
/// rung in flight (`docs/plan_pool_toe.md` §4).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct BuildDeclaration {
    pub source: BuildSource,
    pub declared: BuildJob,
}

/// **THE BUILDERS STAFFING PUT ON ONE DECLARED BUILD THIS TURN** — [`LaborAllocation::build_crews`].
/// Derived telemetry (never intent, outside the allocation's equality), restated by every staffing
/// run: the turn's and a command's.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct BuildCrew {
    /// Builders staffing counted as holding the rung's build kit (every builder, when the rung
    /// asks for no tool).
    pub kitted: u32,
    /// Builders working with bare hands.
    pub bare: u32,
    /// **The most builders the build could take this turn** — the rung's own cap, cut by the room
    /// the tile left. What the wire states beside the crew.
    pub cap: u32,
    /// **THE BUILD HOLDS NO BUILDERS BECAUSE THE BAND IS FEEDING ITSELF FIRST** - the staffing's
    /// food-first look-ahead found a meal short with the builders working and dealt every source row
    /// before any build. The published reason is [`crate::intensification::BuildGate::FeedingFirst`].
    pub fed_first: bool,
}

impl BuildCrew {
    /// Every builder on the build.
    pub fn total(&self) -> u32 {
        self.kitted.saturating_add(self.bare)
    }
}

/// **ONE LINE OF ONE BUILD'S TABLE OF EQUIPMENT** — a row of [`LaborAllocation::last_build_toe`]:
/// the tool its builders asked the band for this turn and what the settlement gave them. Read off the
/// settled plan, never re-derived.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct BuildToeLine {
    /// The declared build the line belongs to.
    pub source: BuildSource,
    /// The equipment item id.
    pub item: String,
    /// Units the build's armed builders claimed.
    pub required: f32,
    /// Units the settlement handed the build.
    pub filled: f32,
}

impl LaborAllocation {
    /// ⛔ **THE ONE WAY A CROSSING IS BOOKED** — the ledger arm (for `FOOD` / `FODDER`) and the
    /// crossings row, in one call, so the cause detail and the four arms it refines cannot disagree.
    ///
    /// A material has no ledger and books its row alone. **Added, never assigned** (the ledger's
    /// rule), and **merged by key** ([`TransferCrossing`]) so repeated passes in one window add to a
    /// row rather than appending a duplicate. A non-positive amount books nothing: an empty move is
    /// not a crossing, and the ledger arms it would have added to are unchanged by it.
    pub fn book_crossing(&mut self, crossing: TransferCrossing) {
        if crossing.amount <= 0.0 {
            return;
        }
        let ledger = if crossing.commodity == FOOD {
            Some(&mut self.last_food_transfers)
        } else if crossing.commodity == FODDER {
            Some(&mut self.last_fodder_transfers)
        } else {
            None
        };
        if let Some(ledger) = ledger {
            match crossing.direction {
                TransferDirection::In => ledger.credit(crossing.link, crossing.amount),
                TransferDirection::Out => ledger.debit(crossing.link, crossing.amount),
            }
        }
        match self
            .last_transfer_crossings
            .iter_mut()
            .find(|row| row.same_row(&crossing))
        {
            Some(row) => row.absorb(&crossing),
            None => self.last_transfer_crossings.push(crossing),
        }
    }

    /// **Book every batch of a material move as its own crossing** — one row per `(material,
    /// rating)` the move touched, never summed across either. The shape [`LocalStore`]'s batch moves
    /// report (`take_material_batches`, `drain_materials_into`), so every route writer books a
    /// material the same way.
    pub fn book_material_draws(
        &mut self,
        draws: &[(String, MaterialDraw)],
        direction: TransferDirection,
        cause: TransferCause,
        counterparty: Option<TransferCounterparty>,
        party: Option<BandId>,
    ) {
        for (material, draw) in draws {
            self.book_crossing(
                TransferCrossing::material(
                    material,
                    draw.band.clone(),
                    draw.characteristics.clone(),
                    direction,
                    cause,
                    draw.amount.to_f32(),
                )
                .with_counterparty(counterparty)
                .with_party(party),
            );
        }
    }

    /// **THE BAND'S WHOLE MATERIAL INFLOW, PER TURN** — this turn's credited take
    /// ([`Self::last_material_income`]) plus what its bench will bank
    /// ([`crate::systems::bench_material_rate`], which is that half's only producer).
    ///
    /// ⛔ **ONE PRODUCER, because two readers judge one question.** The wire's
    /// `material_upkeep_income` row and `announce_material_shortfall`'s *"X is running out"* Alert
    /// both weigh this against [`Self::last_material_need`], and a row and an event that summed the
    /// inflow apart *did* disagree: the Alert read the credited take alone, and on the shipped roster
    /// `hurdles` have **no producer but a bench**, so the take is always absent, the gap is always
    /// the whole bill, and the Alert fired for every band holding a pen — including one whose bench
    /// out-produces its pens.
    pub fn material_income(
        &self,
        bench_rate: &std::collections::BTreeMap<String, f32>,
    ) -> std::collections::BTreeMap<String, f32> {
        let mut income = self.last_material_income.clone();
        for (id, rate) in bench_rate {
            *income.entry(id.clone()).or_insert(0.0) += rate;
        }
        income
    }

    /// Total workers currently staffed across all assignments.
    /// **EVERY HAND THIS BAND HAS COMMITTED** — every row's take, across the worked sources **and**
    /// the band-wide standing roles, which are rows in the same list
    /// ([`LaborAssignment::staffed_total`]).
    ///
    /// **There is ONE sum, and it counts every row, because they all draw on ONE finite band**
    /// (`docs/plan_standing_upkeep.md` §2.2). That is the whole of what makes the player's split a
    /// decision: if the builders could be staffed out of hands the band does not have, there is no
    /// competition between the activities and no opportunity cost — a band of five would produce
    /// fifteen worker-turns.
    ///
    /// **"No cap" means no cap on ONE ROLE, never a licence to exceed the pool.** Fifty builders may
    /// finish a Cultivate in a turn; fifty hands a band of five does not have may not.
    /// **`assign_labor` is the one enforcement** — it *clamps* each row against the band's idle
    /// hands — and [`Self::normalize`] enforces the same bound against a band that *shrank*. The
    /// build verbs' own affordability refusal retired with the crew they used to name (§2.5).
    pub fn assigned_total(&self) -> u32 {
        self.assignments
            .iter()
            .map(|a| a.staffed_total())
            .sum::<u32>()
            + self.builders_total()
    }

    /// **Hands still walking home from a stood-down party** ([`Self::homeward`]) — away from the
    /// band until their walk ends.
    ///
    /// ⛔ **PLAIN WALKS ONLY.** A walk that [rejoins its row](crate::work_party::HomewardWalk::rejoins_row)
    /// is inside that row's `workers` already ([`Self::assigned_total`] counts it), so counting it
    /// here as well would take its hands off the band's pool twice.
    pub fn walking_home(&self) -> u32 {
        self.homeward
            .iter()
            .filter(|walk| !walk.rejoins_row)
            .map(|walk| walk.workers)
            .sum()
    }

    /// **The hands of `target`'s row that are walking back to it** ([`Self::homeward`] walks that
    /// rejoin their row, matched by [`LaborTarget::same_source`]) — in the row's `workers`, and not
    /// at the source until they land.
    pub fn rejoining_to(&self, target: &LaborTarget) -> u32 {
        self.homeward
            .iter()
            .filter(|walk| walk.rejoins_row && walk.target.same_source(target))
            .map(|walk| walk.workers)
            .sum()
    }

    /// ⛔ **A ROW'S HANDS PRESENT AT ITS SOURCE** — its crew less the hands still walking back to it
    /// ([`Self::rejoining_to`]). This is the crew its take, keeping, kit claims and lessons are
    /// priced on; `LaborAssignment::workers` stays the crew the player set.
    pub fn hands_present_on(&self, row: &LaborAssignment) -> u32 {
        row.workers.saturating_sub(self.rejoining_to(&row.target))
    }

    /// [`Self::hands_present_on`] for the row at `idx`.
    pub fn hands_present(&self, idx: usize) -> u32 {
        self.hands_present_on(&self.assignments[idx])
    }

    /// ⛔ **THE ONE HELPER EVERY ROW-ENDING OR ROW-CUTTING PATH ROUTES THROUGH** — an unassign, a
    /// cut, an `abandon`, a zero-crew drop, `cancel_order`, a lapse, the starvation shed. It
    /// restores the invariant that makes a rejoining walk safe to count only on its row:
    /// **a source's rejoining hands never exceed its row's `workers`** (a source with no row holds
    /// none). Where one does, the excess is settled by `excess` — the most `turns_left` first, the
    /// order the walks would have landed last — so no exit can strand a rejoining walk on a row
    /// that is gone or too small, where it would be counted nowhere.
    pub fn settle_rejoining(&mut self, excess: ExcessRejoining) {
        let mut no_lost = NO_CREW_ON_THIS_ACTIVITY;
        self.settle_rejoining_discarding(excess, &mut no_lost);
    }

    /// [`Self::settle_rejoining`] that discards up to `lost` of the hands it would walk home, and
    /// counts them off: hands the band no longer has (it lost people since they were staffed) are
    /// not walked home, because a walker it does not have would be counted against next turn's
    /// pool and cut again. The staffing passes its `lost_people` here, exactly as it does for the
    /// walks a party's own cut makes ([`discard_lost_hands`]).
    pub fn settle_rejoining_discarding(&mut self, excess: ExcessRejoining, lost: &mut u32) {
        let mut sources: Vec<LaborTarget> = Vec::new();
        for walk in self.homeward.iter().filter(|walk| walk.rejoins_row) {
            if !sources.iter().any(|seen| seen.same_source(&walk.target)) {
                sources.push(walk.target.clone());
            }
        }
        for source in sources {
            self.settle_rejoining_on_discarding(&source, excess, lost);
        }
    }

    /// [`Self::settle_rejoining`] for ONE source - the starvation shed's step, which takes a hand off
    /// one row and must settle that row's walkers and nobody else's: a staffed row is zeroed ahead of
    /// the shed and refilled after it, so a sweep over every source would read each staffed row's
    /// walkers as excess and discard them (with their cargo) for a hand taken off another row.
    pub fn settle_rejoining_on(&mut self, source: &LaborTarget, excess: ExcessRejoining) {
        let mut no_lost = NO_CREW_ON_THIS_ACTIVITY;
        self.settle_rejoining_on_discarding(source, excess, &mut no_lost);
    }

    fn settle_rejoining_on_discarding(
        &mut self,
        source: &LaborTarget,
        excess: ExcessRejoining,
        lost: &mut u32,
    ) {
        let held = self
            .assignments
            .iter()
            .find(|row| row.target.same_source(source))
            .map_or(NO_CREW_ON_THIS_ACTIVITY, |row| row.workers);
        loop {
            let rejoining = self.rejoining_to(source);
            if rejoining <= held {
                break;
            }
            let over = rejoining - held;
            let Some(at) = self
                .homeward
                .iter()
                .enumerate()
                .filter(|(_, walk)| walk.rejoins_row && walk.target.same_source(source))
                .max_by_key(|(_, walk)| walk.turns_left)
                .map(|(at, _)| at)
            else {
                break;
            };
            let mut cut = self.homeward[at].split_off(over);
            if self.homeward[at].workers == NO_CREW_ON_THIS_ACTIVITY {
                self.homeward.remove(at);
            }
            if excess == ExcessRejoining::WalkHomePlain {
                let gone = (*lost).min(cut.workers);
                if gone > NO_CREW_ON_THIS_ACTIVITY {
                    let _ = cut.split_off(gone);
                    *lost -= gone;
                }
                if cut.workers > NO_CREW_ON_THIS_ACTIVITY {
                    cut.rejoins_row = crate::work_party::WALKS_PLAIN;
                    self.homeward.push(cut);
                }
            }
        }
    }

    /// Total workers staffed on the given source (matched by [`LaborTarget::same_source`], so a
    /// singleton role like `Scout`/`Warrior` sums its one assignment). Used by the visibility pass
    /// to read a band's Scout head-count for its sight-range bonus.
    pub fn workers_on(&self, target: &LaborTarget) -> u32 {
        self.assignments
            .iter()
            .filter(|a| a.target.same_source(target))
            .map(|a| a.workers)
            .sum()
    }

    /// **STAMP ONE KEEPING POOL'S CREW ACCOUNT FOR THIS TURN** — a row of
    /// [`Self::last_pool_crew`], written by the seat that just paid the pool.
    ///
    /// **Held in pool-token order rather than in the order the four seats run**, which is
    /// `systems::labor::pool_toe_lines`' rule and for its reason: a frame's rows are then stable,
    /// so a delta diffs them out when nothing moved and a reader's row order does not depend on
    /// which pools a band happens to staff.
    ///
    /// **Replaces rather than appends** where a pool is stamped twice in one turn, so the last word
    /// on a pool is the only one on the wire.
    ///
    /// ⛔ **IT TAKES THE WHOLE LINE, NEVER ONE TERM OF IT.** [`PoolCrewLine::idle_keepers`] is only
    /// readable against the [`PoolCrewLine::keepers`] it was struck from, so a seam that could set
    /// one without the other would publish a figure whose basis came from a different moment —
    /// which is the defect this pair exists to close. The line is built in exactly one place
    /// (`systems::labor::PoolRates::crew`), off the rates the pool was just paid at.
    pub fn record_pool_crew(&mut self, line: PoolCrewLine) {
        let token = line.pool.as_str();
        match self
            .last_pool_crew
            .binary_search_by(|held| held.pool.as_str().cmp(token))
        {
            Ok(at) => self.last_pool_crew[at] = line,
            Err(at) => self.last_pool_crew.insert(at, line),
        }
    }

    /// **Total workers staffed on a JOB**, summed across every source of it — the head count a
    /// job's gear has to cover ([`crate::equipment_config::EquipmentConfig::coverage`]).
    ///
    /// **A job rather than a source, because gear is owned by the BAND.** Two hunt assignments on
    /// two herds draw their spears from one ledger, so *"how many of this band's hunters is there a
    /// spear for"* is a question about the job's whole head count and not about either herd's crew.
    /// [`Self::workers_on`] answers the per-source question and is not this.
    pub fn workers_on_job(&self, job: crate::equipment_config::KitJob) -> u32 {
        self.assignments
            .iter()
            .filter(|assignment| assignment.target.kit_job() == job)
            .map(|assignment| self.hands_present_on(assignment))
            .sum()
    }

    /// **THIS BAND'S GEAR, DIVIDED ONCE ACROSS EVERY ROW THAT REACHES FOR IT** — the per-item unit
    /// budget every row's coverage is then struck against
    /// ([`crate::equipment_config::EquipmentConfig::coverage_from_units`]).
    ///
    /// ⛔ **Resolve it ONCE per band, before the rows are walked.** A row asking the whole ledger
    /// arms its own crew off it, so N rows naming one item each get a full copy of it — four traps
    /// arming four hunters on one herd and four more on the next. See
    /// [`crate::equipment_config::BandItemBudget`] for why the key is the item rather than the kit
    /// id, and why the split is by the row's Priority first (`docs/plan_site_crews.md` §2.3).
    ///
    /// **Every row counts, band-wide roles included**: a Scout or a Warrior row is an ordinary
    /// assignment holding ordinary head count, and its wayfinding gear is as much the band's as the
    /// hunters' spears. ⛔ **The five standing pools do NOT count** — see [`Self::kitted_rows`],
    /// which filters them out because their tools are settled by priority instead.
    ///
    /// `claims` is every row's take-kit claim, index-aligned with [`Self::assignments`]
    /// ([`crate::take_claims::row_claims`]) — the hands that would take something with the kit, never
    /// the head count (`docs/plan_site_crews.md` §2.3).
    pub fn item_budget(
        &self,
        config: &crate::equipment_config::EquipmentConfig,
        claims: &[f32],
    ) -> crate::equipment_config::BandItemBudget {
        // The kits have to outlive the borrow the budget builds from, so they are resolved into a
        // vector first — `kit_choice` mints a fresh `KitChoice` per call.
        // ⛔ **LESS WHAT THE POOLS WERE ISSUED** — one unit arms one person per turn across both
        // accounts, and the pools settle first (`BandItemBudget::reserving`). Read off
        // [`Self::last_pool_toe`], which the turn parks right after the settlement and above every
        // take row, so the turn, the assign-time seed and the capture all divide one remainder.
        crate::equipment_config::BandItemBudget::of_rows(self.kitted_rows(config, claims, |_| true))
            .reserving(self.pool_issued())
    }

    /// **The units the band-wide settlement issued this turn, per item** — the standing pools'
    /// `last_pool_toe` `filled` **and** the site crews' keeping issues
    /// ([`Self::last_keeping_issued`]), the reservation every take-row budget is struck less
    /// ([`crate::equipment_config::BandItemBudget::reserving`]).
    pub fn pool_issued(&self) -> impl Iterator<Item = (&str, f32)> {
        self.last_pool_toe
            .iter()
            .map(|line| (line.item.as_str(), line.filled))
            .chain(
                self.last_keeping_issued
                    .iter()
                    .map(|issue| (issue.item.as_str(), issue.units)),
            )
    }

    /// **[`Self::pool_issued`] without one site's own keeping issue** — the reservation a quote for a
    /// crew on `site` strikes, before it adds the keeping that crew would claim at the size it is
    /// asked about (`extraction::prospective_deposit_gear`). Striking the site's last issue as well
    /// would reserve its keeping tools twice.
    pub fn issued_excluding_site<'a>(
        &'a self,
        site: &'a BuildSource,
    ) -> impl Iterator<Item = (&'a str, f32)> + 'a {
        self.last_pool_toe
            .iter()
            .map(|line| (line.item.as_str(), line.filled))
            .chain(
                self.last_keeping_issued
                    .iter()
                    .filter(move |issue| &issue.source != site)
                    .map(|issue| (issue.item.as_str(), issue.units)),
            )
    }

    /// **THE BAND'S ROWS OTHER THAN THE ONE STANDING ON `source`** — the competing demand a
    /// **prospective** crew on that source is rationed against
    /// ([`crate::equipment_config::BandItemBudget::with_prospective_row`]).
    ///
    /// ⛔ **The exclusion is the whole point.** A forecast, an assign-time seed and the turn's take
    /// all describe one crew on one source; if the source's existing row stayed in, its head count
    /// would be counted twice — once as itself, once as the crew being asked about — and the quote
    /// would come back short of the take it is predicting. A source with no row yet simply has
    /// nothing to drop, which is why the same call serves both cases.
    ///
    /// It resolves each kit through [`Self::kitted_rows`], exactly as [`Self::item_budget`] does, so
    /// a prospective row and a committed one are struck against the identical denominator.
    ///
    /// ⛔ **`source` NAMES A TAKE SOURCE — NEVER A STANDING POOL.** [`Self::kitted_rows`] filters
    /// every pool row out of the denominator (a pool's tools are settled by `SourcePriority` in
    /// `systems::labor::settle_pool_tools`, not rationed pro-rata here), so a pool passed in would
    /// be excluded from a set it is not a member of: the call would silently answer the whole
    /// take-crew budget and the pool would be struck against a denominator it is not in. Every
    /// caller passes a `Forage` or `Hunt` target, and nothing should re-add a pool.
    pub fn rows_excluding_source(
        &self,
        config: &crate::equipment_config::EquipmentConfig,
        source: &LaborTarget,
        claims: &[f32],
    ) -> Vec<crate::equipment_config::KittedRow> {
        self.kitted_rows(config, claims, |target| !target.same_source(source))
    }

    /// **The rank a crew on `source` claims the band's take gear at** — the row's own
    /// `SourcePriority` where the band already works it, else the default a fresh row is given
    /// (`docs/plan_site_crews.md` §2.3). What a prospective crew is settled at
    /// ([`crate::equipment_config::BandItemBudget::with_prospective_row`]).
    pub fn priority_on(&self, source: &LaborTarget) -> SourcePriority {
        self.assignments
            .iter()
            .find(|assignment| assignment.target.same_source(source))
            .map_or_else(SourcePriority::default, |assignment| assignment.priority)
    }

    /// The rows `keep` accepts, each as its **resolved** kit and claiming hands — the pairs both
    /// [`Self::item_budget`] and [`Self::rows_excluding_source`] are built from, spelled once so a
    /// committed row and a prospective one cannot come to be kitted two ways.
    ///
    /// # ⛔ A STANDING POOL IS NOT A BUDGETED CLAIMANT ANY MORE
    ///
    /// The five pool rows — `agriculture`, `husbandry`, `roadwork`, `quarrywork`, `builders` — are
    /// filtered out entirely ([`LaborTarget::is_standing_pool`]), so the budget sees **take crews and
    /// the two band-wide roles only**.
    ///
    /// A pool's tools are settled by `SourcePriority` in
    /// `systems::labor::settle_pool_tools`, band-wide and per tool
    /// (`docs/plan_pool_toe.md` §2.2) — the same High → Normal → Low order this budget settles take
    /// gear in, but a separate settlement, and the pools are in one or the other and never both. Leaving them
    /// here would ration the same stock twice: once here and once in the settlement.
    ///
    /// **The take crews' budget is untouched.** Pool tools and take/role tools are disjoint on the
    /// shipped roster — no take or role kit names `hoes`, `crook`, `earthmoving` or
    /// `stone_dressing` — so a hunter's share of the sleds is the number it always was.
    fn kitted_rows(
        &self,
        config: &crate::equipment_config::EquipmentConfig,
        claims: &[f32],
        keep: impl Fn(&LaborTarget) -> bool,
    ) -> Vec<crate::equipment_config::KittedRow> {
        debug_assert_eq!(
            claims.len(),
            self.assignments.len(),
            "the claims are index-aligned with the rows they were struck for"
        );
        self.assignments
            .iter()
            .zip(claims)
            .filter(|(assignment, _)| {
                !assignment.target.is_standing_pool() && keep(&assignment.target)
            })
            .map(|(assignment, claim)| crate::equipment_config::KittedRow {
                kit: assignment.binding_kit(config),
                claim: *claim,
                priority: assignment.priority,
                source: Some(assignment.target.clone()),
            })
            .collect()
    }

    // **RETIRED: `row_kit`** — *"the kit one row's people hold"*, a match whose five pool arms
    // derived a single kit id for `agriculture`, `husbandry`, `roadwork`, `quarrywork` and
    // `builders`. Nothing prices a pool from a kit any more: its tools are derived **per site** from
    // the rung that site stands on and settled band-wide by `SourcePriority`
    // (`docs/plan_pool_toe.md`), and the capture that was its last reader now publishes a pool row's
    // `kitId` empty beside a `poolToe` line per tool. What is left is every other row's own
    // [`LaborAssignment::kit_choice`], which is called directly.
    //
    // ⛔ Two of those arms were **silently wrong** and are worth not reinventing: `roadwork` and
    // `quarrywork` fell through to a role row that stands on no rung, and
    // [`crate::equipment_config::EquipmentEffect::serves_build`] refuses a rung-bound tool where no
    // rung is named — so the derivation answered `none` for two pools whose every tool is rung-tied.

    /// **The kit staffed on a SINGLETON source**, resolved through the same seam every priced row
    /// reads ([`LaborAssignment::kit_choice`]) — or the job's default when the role is unstaffed.
    ///
    /// For the two band-wide roles only: they are singletons, so "the kit on this role" is a
    /// question with one answer, where a Forage/Hunt target could be staffed twice on the same tile
    /// only by being the same assignment. It exists because the two consumers of those roles live
    /// **outside** the labor loop — `calculate_visibility` and `advance_predator_raids` — and each
    /// holds a `LaborAllocation` rather than an assignment.
    ///
    /// **An unstaffed role still resolves its default rather than the empty kit**, which costs
    /// nothing (both consumers gate on the head-count first) and keeps a zero-worker row from
    /// answering a different tier than the same row with one worker on it.
    pub fn kit_on(
        &self,
        target: &LaborTarget,
        config: &crate::equipment_config::EquipmentConfig,
    ) -> crate::equipment_config::KitChoice {
        self.assignments
            .iter()
            .find(|a| a.target.same_source(target))
            .map(|a| a.kit_choice(config))
            .unwrap_or_else(|| config.default_kit(target.kit_job()))
    }

    // **RETIRED: `named_kit_on`** — *"the kit the player named on a singleton role"*, whose one
    // reader was the keeping pools' per-web gear derivation. A site's keeping tools follow from the
    // rung it stands on now (`docs/plan_pool_toe.md` §4), so there is no keeping selection left for it
    // to answer about, and neither remaining singleton role (`scout`, `warrior`) has a derived
    // default to distinguish a named `none` from.

    /// Keep the derived `last_yields` the same length as `assignments` — the snapshot **zips the two
    /// by index**, so a mutation that adds/removes an assignment without touching the telemetry would
    /// hand one source's yield row to another. Padding with [`SourceYield::ZERO`] is the correct
    /// default: a source with no telemetry has produced nothing yet.
    fn align_yields(&mut self) {
        self.last_yields
            .resize(self.assignments.len(), SourceYield::ZERO);
    }

    /// **Turn migration mode off on this band's hunt rows**, except the row hunting `keep` (pass
    /// `None` to clear them all). One herd at a time: setting the flag on a row clears it on the
    /// band's others, and a `move_band` order clears it everywhere (`docs/plan_roaming_bands.md`).
    pub fn clear_move_with_herd_except(&mut self, keep: Option<&str>) {
        for assignment in &mut self.assignments {
            if let LaborTarget::Hunt {
                fauna_id,
                move_with_herd,
                ..
            } = &mut assignment.target
            {
                if keep != Some(fauna_id.as_str()) {
                    *move_with_herd = false;
                    // The row is an ordinary hunt again, so its need-row plan goes with the flag.
                    assignment.muster_crew = 0;
                    assignment.planned_crew = 0;
                }
            }
        }
    }

    /// The herd this band's camp follows, if any hunt row has migration mode on. **A need row
    /// follows whatever its head count** — it holds no standing workers, so the flag alone is what
    /// keeps the camp with the herd (`docs/plan_roaming_bands.md` §Hunting by need).
    pub fn followed_herd(&self) -> Option<&str> {
        self.assignments.iter().find_map(|a| match &a.target {
            LaborTarget::Hunt {
                fauna_id,
                move_with_herd: true,
                ..
            } => Some(fauna_id.as_str()),
            _ => None,
        })
    }

    /// **THE BAND'S MUSTER FOR ONE NEED ROW** — who the `crew` hunting row `need_idx` is made of for
    /// the one turn it goes out. The ONE function the labor pass applies, the snapshot capture
    /// publishes from and the craft suggestions equip, so the board, the turn and the shopping list
    /// cannot disagree.
    ///
    /// **Idle hands first**, then the band's other *source* rows (forage, hunt, extract) that have no
    /// work party posted and are not need rows themselves, **and the crafting bench**
    /// ([`MusterBench`]), ordered by [`SourcePriority`] `Low` → `Normal` → `High`. Within a tier **the
    /// bench lends before that tier's rows** (a bench pays into no account — the famine shed's own
    /// tie-break); rows break ties **later row first**. Role rows (scouts, warriors, builders) and
    /// road keepers are never donors. It takes up to `crew` and may come up short
    /// ([`MusterPlan::total`] is what it got).
    ///
    /// **When the hunt's take kit is short** (`kit.shortfall > 0`), idle hands fill only
    /// `crew - shortfall` of the crew first; then donors that are holding the kit — lowest Priority
    /// first among them, the later row first on a tie — give up hands only as far as the shortfall
    /// in kitted hands, because a lent hand's unit goes to the crew instead of leaving its own row
    /// bare to be stripped by the budget; then the rest of the idle hands; then everyone else, in the
    /// ordinary order. With the kit not short the order is idle, then Priority alone. The bench
    /// carries no hunt kit, so it only ever joins the ordinary pass. `MusterPlan::from_idle` is the
    /// total idle taken across both idle steps.
    ///
    /// **A donor row's source must be within the band's work range**, decided by geometry through
    /// `is_local` (see [`crate::hunt_by_need::source_is_local`]) rather than by whether a party has
    /// been posted yet: a brand-new far row has no party and must still never lend. The bench stands
    /// at camp, so it is always local.
    pub fn muster_donors(
        &self,
        idle: u32,
        need_idx: usize,
        crew: u32,
        is_local: &dyn Fn(&LaborTarget) -> bool,
        bench: Option<&MusterBench>,
        kit: &MusterKit,
    ) -> MusterPlan {
        // With the kit short, idle hands fill only what the kit-carrying donors will not: a bare
        // idle hand ahead of a kitted donor sends the crew out unarmed.
        let idle_first = idle.min(crew.saturating_sub(kit.shortfall));
        let mut wanted = crew - idle_first;
        let order = self.donor_order(need_idx, is_local, bench);
        let mut taken: BTreeMap<MusterDonor, u32> = BTreeMap::new();
        fn give(
            taken: &mut BTreeMap<MusterDonor, u32>,
            donor: MusterDonor,
            hands: u32,
            wanted: &mut u32,
        ) {
            let hands = hands.min(*wanted);
            if hands > 0 {
                *taken.entry(donor).or_insert(0) += hands;
                *wanted -= hands;
            }
        }
        // The kit-carrying donors first, only as far as the kitted shortfall. The bench carries no
        // hunt kit (`carried_by` only names rows).
        let mut owed = kit.shortfall.min(wanted);
        for &donor in &order {
            let MusterDonor::Row(idx) = donor else {
                continue;
            };
            if kit.carried_by(idx) == 0 {
                continue;
            }
            if owed == 0 || wanted == 0 {
                break;
            }
            let hands = self.hands_present(idx).min(kit.carried_by(idx)).min(owed);
            owed -= hands.min(wanted);
            give(&mut taken, donor, hands, &mut wanted);
        }
        // Then the rest of the idle hands, before any donor gives up an ordinary hand.
        let idle_after = (idle - idle_first).min(wanted);
        wanted -= idle_after;
        let from_idle = idle_first + idle_after;
        // Then everyone, in the ordinary order, from what each still holds.
        for &donor in &order {
            if wanted == 0 {
                break;
            }
            let held = self.donor_hands(donor, bench) - taken.get(&donor).copied().unwrap_or(0);
            give(&mut taken, donor, held, &mut wanted);
        }
        // Reported in the ordinary donor order, so the plan reads the same however it was reached.
        let from_rows = order
            .iter()
            .filter_map(|donor| match donor {
                MusterDonor::Row(idx) => taken.get(donor).map(|hands| (*idx, *hands)),
                MusterDonor::Bench(_) => None,
            })
            .collect();
        let from_bench_orders: Vec<(usize, u32)> = order
            .iter()
            .filter_map(|donor| match donor {
                MusterDonor::Bench(idx) => taken.get(donor).map(|hands| (*idx, *hands)),
                MusterDonor::Row(_) => None,
            })
            .collect();
        MusterPlan {
            from_idle,
            from_rows,
            from_bench: from_bench_orders.iter().map(|(_, hands)| *hands).sum(),
            from_bench_orders,
        }
    }

    /// **Every hand the band could lend row `need_idx` this turn** — `idle` plus every donor row's
    /// head count plus the bench's crew. The pool a need row's crew is priced over.
    pub fn musterable_pool(
        &self,
        idle: u32,
        need_idx: usize,
        is_local: &dyn Fn(&LaborTarget) -> bool,
        bench: Option<&MusterBench>,
    ) -> u32 {
        idle + self
            .donor_order(need_idx, is_local, bench)
            .into_iter()
            .map(|donor| self.donor_hands(donor, bench))
            .sum::<u32>()
    }

    /// **The rows [`Self::muster_donors`] could lend from** for need row `need_idx` - the donor
    /// order's rows (not the need row, not a need row, no party, local, hands present), without the
    /// bench, which carries no hunt kit.
    pub(crate) fn lendable_donor_rows(
        &self,
        need_idx: usize,
        is_local: &dyn Fn(&LaborTarget) -> bool,
    ) -> Vec<usize> {
        self.donor_order(need_idx, is_local, None)
            .into_iter()
            .filter_map(|donor| match donor {
                MusterDonor::Row(idx) => Some(idx),
                MusterDonor::Bench(_) => None,
            })
            .collect()
    }

    /// The hands donor `donor` holds that it could lend.
    fn donor_hands(&self, donor: MusterDonor, bench: Option<&MusterBench>) -> u32 {
        match donor {
            MusterDonor::Row(idx) => self.hands_present(idx),
            MusterDonor::Bench(order) => {
                bench.map_or(NO_CREW_ON_THIS_ACTIVITY, |bench| bench.hands_of(order))
            }
        }
    }

    /// The donors in the order they give hands up: `Low` first; within a tier the bench, then the
    /// rows, the later row first. See [`Self::muster_donors`].
    fn donor_order(
        &self,
        need_idx: usize,
        is_local: &dyn Fn(&LaborTarget) -> bool,
        bench: Option<&MusterBench>,
    ) -> Vec<MusterDonor> {
        let mut donors: Vec<MusterDonor> = self
            .assignments
            .iter()
            .enumerate()
            .filter(|(idx, row)| {
                *idx != need_idx
                    && row.target.is_source()
                    && !row.is_need_row()
                    && row.party.is_none()
                    && is_local(&row.target)
                    && self.hands_present_on(row) > 0
            })
            .map(|(idx, _)| MusterDonor::Row(idx))
            .collect();
        if let Some(bench) = bench {
            donors.extend(
                bench
                    .orders
                    .iter()
                    .filter(|(_, _, hands)| *hands > NO_CREW_ON_THIS_ACTIVITY)
                    .map(|(index, _, _)| MusterDonor::Bench(*index)),
            );
        }
        let priority_of = |donor: &MusterDonor| match donor {
            MusterDonor::Row(idx) => self.assignments[*idx].priority,
            MusterDonor::Bench(order) => {
                bench.map_or(SourcePriority::default(), |bench| bench.priority_of(*order))
            }
        };
        // Within a tier the bench (`false`) precedes every row (`true`); rows run later row first.
        donors.sort_by_key(|donor| {
            (
                priority_of(donor),
                matches!(donor, MusterDonor::Row(_)),
                std::cmp::Reverse(match donor {
                    MusterDonor::Row(idx) | MusterDonor::Bench(idx) => *idx,
                }),
            )
        });
        donors
    }

    /// Set/replace the **take** crew for `target`, keeping `Σ ≤ available`. An over-budget request
    /// is **clamped** to the free headroom (not rejected). Returns the worker count actually applied
    /// so the caller can report a clamp.
    ///
    /// # `workers == 0` UNSTAFFS THE TAKE; IT DOES NOT ERASE THE BAND FROM THE SOURCE
    ///
    /// A **role** row ([`LaborTarget::is_source`] `== false`) *is* its head count, so zero drops it —
    /// that is what *"stop scouting"* means and there is nothing else for the row to carry.
    ///
    /// A **source** row is the band's *holding* of that patch or herd, and the take crew is only
    /// what the band is **gathering** there (`docs/plan_standing_upkeep.md` §2.2). So an existing
    /// source row **survives at zero**, carrying its kit, and the sim retires it once the ground has
    /// nothing left to hold (`advance_labor_allocation`).
    ///
    /// Dropping it here is what made a finished Field ineligible for its own web's keeping pool: a
    /// band that moved its gatherers to a richer patch lost the row, so the Field contributed no
    /// demand to `agriculture`, drew no share, and bled its full rate with keepers standing idle in
    /// the role and no command that could direct them at it. **A source row is never created at
    /// zero** — `assign_labor … 0` on ground the band never worked still says nothing.
    ///
    /// The touched source's yield telemetry is dropped alongside its assignment and a freshly-staffed
    /// source gets a [`SourceYield::ZERO`] row, which the command handler immediately overwrites with
    /// the source's pre-commit forecast (`set_source_yield`) so the client never displays `+0.00` for
    /// an assignment that will in fact produce next turn.
    ///
    /// **A build already in flight on this source SURVIVES**, and now does so by construction: the
    /// build lives in the band's [`Self::builds`], which this function does not touch at all
    /// (`docs/plan_standing_upkeep.md` §2.5). Editing the stance or the take crew is a stance-side
    /// edit; it must not re-assert — or silently drop — a build the player committed 25 turns to.
    /// Walking away from one is `unqueue` (drop the declaration) or `abandon` (put the whole source
    /// down), which is where §2.4/§2.5 put it.
    pub fn set_assignment(
        &mut self,
        target: LaborTarget,
        workers: u32,
        available: u32,
        kit: Option<crate::equipment_config::KitChoice>,
    ) -> u32 {
        // Free headroom excludes any existing assignment on the same source (it is being replaced).
        // **Every hand on every OTHER row** — one band, one pool
        // (`docs/plan_standing_upkeep.md` §2.2).
        //
        // **There is nothing of this source's own to give back any more.** The clause that netted
        // out its build crew retired with that crew (§2.5): a row carries only the take, so its own
        // whole staffing is what is being replaced.
        let others: u32 = self
            .assignments
            .iter()
            .filter(|a| !a.target.same_source(&target) && !a.target.is_sim_staffed())
            .map(|a| a.staffed_total())
            .sum();
        let headroom = available.saturating_sub(others);
        // **A NEED ROW NEVER HOLDS STANDING WORKERS** (`docs/plan_roaming_bands.md` §Hunting by
        // need): whatever head count a command names, the row is held at zero and its hands go back
        // to idle. It is *kept by its flag*, so it exists at zero even when the band had none before.
        let need_row = target.is_need_row();
        let applied = if need_row { 0 } else { workers.min(headroom) };
        self.align_yields();
        // Drop any prior assignment on this source (and its now-stale telemetry row), then re-add if
        // non-zero (captures a new stance).
        // The kit the row was already working under. It is re-used only when the take crew goes to
        // **zero**, where the caller resolves no kit at all: an unstaffed row must not silently
        // forget what it was equipped with.
        let mut standing_kit = None;
        // **THE RANK THE PLAYER PUT ON THIS ROW, CARRIED ACROSS THE RE-PUSH.** This method removes
        // the edited row and appends it at the **end**, so a rank read off a vector index would be
        // reset by the very `−`/`+` that triggered the edit — the positional defect
        // [`SourcePriority`] exists to replace. Unlike the kit, it is kept on **every** path,
        // staffed or not: `assign_labor` states a crew and a tier and says nothing at all about
        // priority, so there is no reading of this command that could be an order to clear it.
        let mut standing_priority = SourcePriority::default();
        // **AND THE PARTY, CARRIED THE SAME WAY** — and for a stronger reason than the rank's: a
        // `−`/`+` on a far row is not an order to bring the workers home and start the walk out
        // again. Dropping it here would restart the transit countdown on every stepper press, so a
        // posting the player kept adjusting would never deliver anything.
        let mut standing_party = None;
        // **A NEED ROW'S PLAN IS A FACT THE TURN RESTAMPED**, so a re-push of the row keeps it —
        // but only while the row is still a need row.
        let mut standing_muster = 0;
        let mut standing_planned = 0;
        let mut standing_levy = None;
        let mut had_row = false;
        if let Some(idx) = self
            .assignments
            .iter()
            .position(|a| a.target.same_source(&target))
        {
            standing_kit = self.assignments[idx].kit.clone();
            standing_priority = self.assignments[idx].priority;
            standing_party = self.assignments[idx].party.clone();
            standing_muster = self.assignments[idx].muster_crew;
            standing_planned = self.assignments[idx].planned_crew;
            standing_levy = self.assignments[idx].for_tribe;
            had_row = true;
            self.assignments.remove(idx);
            self.last_yields.remove(idx);
        }
        // **A source the band already held keeps its row at zero** — see the doc above. A role's row
        // goes, and a source the band never worked is not conjured into existence by an unassign.
        let keep_holding = applied == 0 && (had_row || need_row) && target.is_source();
        // ⛔ **A CUT SENDS ITS DROPPED HANDS WALKING HOME NOW, NOT AT THE TURN** (#706) — a far row
        // cut short of zero through [`crate::work_party::WorkParty::cut_crew`], one held at zero
        // through [`crate::work_party::WorkParty::walk_home`], onto [`Self::homeward`] in this
        // command. `walking_home` then covers them at once, so `idle` / `assignable` never offer a
        // hand that is still days from home to another row. A raise cuts nothing.
        //
        // ⛔ **THE ROW'S REJOINING WALKERS ARE ITS HANDS TOO, AND THE CUT TAKES THE PRESENT ONES
        // FIRST.** A party's crew is the row's hands *present* (the rejoining walkers are still on
        // the road home), so a cut to `applied` leaves the party `applied` less the rejoining hands
        // the row still holds. Only a cut below that count touches a rejoining walk, and
        // [`Self::settle_rejoining`] below flips the excess to plain walkers.
        let rejoining_kept = self.rejoining_to(&target).min(applied);
        let standing_party = standing_party.and_then(|mut party| {
            if applied == 0 {
                self.homeward.extend(party.walk_home(&target));
                None
            } else {
                self.homeward
                    .extend(party.cut_crew(applied - rejoining_kept, &target));
                Some(party)
            }
        });
        if applied > 0 || keep_holding {
            let target_is_staffed = target.is_staffed();
            self.assignments.push(LaborAssignment {
                target,
                workers: applied,
                // **The kit is a property of the ORDER, so a re-assignment replaces it.** Naming a
                // kit is the whole of what this command decides about tier; silently keeping the
                // previous one would make the selection unchangeable.
                //
                // **A row held at zero is not an order about tier**, so it keeps what it had: the
                // command deliberately resolves no kit when it is unstaffing, and writing that
                // `None` onto a surviving row would forget the tier the band was working at.
                // A need row never carries a crew, so the command resolves it a kit only as a
                // courtesy; the named one wins, the standing one stays otherwise.
                kit: if need_row {
                    kit.or(standing_kit)
                } else if keep_holding {
                    standing_kit
                } else {
                    kit
                },
                priority: standing_priority,
                party: standing_party,
                muster_crew: if need_row { standing_muster } else { 0 },
                planned_crew: if need_row { standing_planned } else { 0 },
                scouting_range: 0,
                scouting_reach: 0,
                for_tribe: standing_levy,
                scouting_stretch: UNSTRETCHED,
                // **A PINNED CREW IS A MAX** — `set_assignment` names an exact crew, which on a
                // staffed row the sim reads as the most it may put there. The player-facing verb is
                // [`Self::set_staffed_row`], whose count is the Max outright.
                max_workers: target_is_staffed.then_some(applied),
                staffing: StaffedCrew::default(),
            });
            self.last_yields.push(SourceYield::ZERO);
        }
        self.settle_rejoining(ExcessRejoining::WalkHomePlain);
        applied
    }

    /// **STATE A STAFFED ROW — THE PLAYER'S WHOLE ORDER ON A SOURCE** (#871): its floor and kit ride
    /// `target` and `kit`, and `max` is the most the sim may put on it (`None` is no max). The row is
    /// created or restated in place keeping everything the player did not state (priority, party,
    /// muster), and its crew is left at whatever the last staffing wrote — the caller restaffs the
    /// band ([`crate::staffing`]) so the snapshot shows the new crew the moment the player acts.
    ///
    /// Returns `false` for a target the sim does not staff.
    pub fn set_staffed_row(
        &mut self,
        target: LaborTarget,
        max: Option<u32>,
        kit: Option<crate::equipment_config::KitChoice>,
    ) -> bool {
        if !target.is_staffed() {
            return false;
        }
        self.align_yields();
        if let Some(idx) = self
            .assignments
            .iter()
            .position(|a| a.target.same_source(&target))
        {
            let row = &mut self.assignments[idx];
            row.target = target;
            row.max_workers = max;
            if kit.is_some() {
                row.kit = kit;
            }
            return true;
        }
        self.assignments.push(LaborAssignment {
            target,
            workers: NO_CREW_ON_THIS_ACTIVITY,
            kit,
            priority: SourcePriority::default(),
            party: None,
            muster_crew: 0,
            planned_crew: 0,
            scouting_range: 0,
            scouting_reach: 0,
            for_tribe: None,
            scouting_stretch: UNSTRETCHED,
            max_workers: max,
            staffing: StaffedCrew::default(),
        });
        self.last_yields.push(SourceYield::ZERO);
        true
    }

    /// The tiles past the local range the band's scouts reach this staffing (`0` with no Scout row).
    pub fn scouting_reach_tiles(&self) -> u32 {
        self.assignments
            .iter()
            .find(|a| matches!(a.target, LaborTarget::Scout))
            .map_or(0, |a| a.scouting_reach)
    }

    /// **PUT THE LENT AND BORROWED SCOUTS ONTO THE SCOUT ROW**: the lent heads join its `workers` and
    /// `staffing`; its `scouting_reach` is the existing formula over the band's own scout-tiles plus
    /// the borrowed ones (a lender's own reach never counts what it lends). With nothing lent or
    /// borrowed it restores the row to the band's own staffing. No-op with no Scout row.
    pub fn apply_scout_lending(
        &mut self,
        lent: (u32, u32),
        borrowed_heads: u32,
        borrowed_tiles: u32,
    ) {
        let lending = &mut self.scout_lending;
        lending.lent_kitted = lent.0;
        lending.lent_bare = lent.1;
        lending.borrowed_heads = borrowed_heads;
        lending.borrowed_tiles = borrowed_tiles;
        let lending = self.scout_lending;
        if let Some(row) = self
            .assignments
            .iter_mut()
            .find(|a| matches!(a.target, LaborTarget::Scout))
        {
            row.workers = lending.own_kitted + lending.own_bare + lending.lent();
            row.staffing.kitted = lending.own_kitted + lending.lent_kitted;
            row.staffing.bare = lending.own_bare + lending.lent_bare;
            row.scouting_reach = crate::staffing::scouting_reach_of(
                lending.own_seen() + lending.borrowed_tiles,
                crate::staffing::scout_tiles_needed(row.scouting_stretch, row.scouting_range),
                row.scouting_range,
                row.scouting_stretch,
            );
        }
    }

    /// The scouting range the band asked for, in tiles past the local range (`0` with no Scout row).
    pub fn scouting_range_tiles(&self) -> u32 {
        self.assignments
            .iter()
            .find(|a| matches!(a.target, LaborTarget::Scout))
            .map_or(NO_SCOUTING_RANGE, |a| a.scouting_range)
    }

    /// **STATE THE BAND'S SCOUTING RANGE** (#875) - tiles past the local range. A range above zero
    /// creates or restates the Scout row in place (keeping its priority and, unless `kit` names one,
    /// its kit); `0` drops the row, which is how the player stops scouting. The crew and reach are
    /// the staffing's: the caller restaffs the band afterwards.
    pub fn set_scouting_range(
        &mut self,
        range: u32,
        kit: Option<crate::equipment_config::KitChoice>,
    ) {
        self.align_yields();
        let standing = self
            .assignments
            .iter()
            .position(|a| matches!(a.target, LaborTarget::Scout));
        if range == NO_SCOUTING_RANGE {
            if let Some(idx) = standing {
                self.assignments.remove(idx);
                self.last_yields.remove(idx);
            }
            return;
        }
        if let Some(idx) = standing {
            let row = &mut self.assignments[idx];
            row.scouting_range = range;
            if kit.is_some() {
                row.kit = kit;
            }
            return;
        }
        self.assignments.push(LaborAssignment {
            target: LaborTarget::Scout,
            workers: NO_CREW_ON_THIS_ACTIVITY,
            kit,
            priority: SourcePriority::default(),
            party: None,
            muster_crew: 0,
            planned_crew: 0,
            max_workers: None,
            scouting_range: range,
            scouting_reach: 0,
            for_tribe: None,
            scouting_stretch: UNSTRETCHED,
            staffing: StaffedCrew::default(),
        });
        self.last_yields.push(SourceYield::ZERO);
    }

    /// **WRITE THE SCOUT STEP'S CREW ONTO THE SCOUT ROW** (#875): `workers` is the scouts placed, the
    /// kitted / bare split rides `staffing` and `scouting_reach` is the tiles they reach. Does
    /// nothing with no Scout row.
    pub fn apply_scouting(&mut self, scouts: crate::staffing::ScoutCrew) {
        if let Some(row) = self
            .assignments
            .iter_mut()
            .find(|a| matches!(a.target, LaborTarget::Scout))
        {
            row.workers = scouts.total();
            row.staffing = StaffedCrew {
                kitted: scouts.kitted,
                bare: scouts.bare,
                ..StaffedCrew::default()
            };
            row.scouting_reach = scouts.reach;
        }
    }

    /// **WRITE WHAT THE STAFFING DECIDED ONTO ITS ROWS** (#871) — `workers` becomes the staffed
    /// total, the breakdown rides the row, and a far party that shrank is cut through the same
    /// stand-down path a player's cut takes, so its dropped hands walk home rather than vanish.
    ///
    /// `lost_people` is how many of the hands the staffed rows held the band no longer has (it lost
    /// people since they were staffed): that many of the hands a far party loses are discarded where
    /// they stand rather than walked home, because a walker the band does not have would be counted
    /// against next turn's pool and cut again.
    pub fn apply_staffing(&mut self, staffed: Vec<(LaborTarget, StaffedCrew)>, lost_people: u32) {
        self.align_yields();
        let mut lost_left = lost_people;
        for (target, crew) in staffed {
            let Some(idx) = self
                .assignments
                .iter()
                .position(|a| a.target.same_source(&target))
            else {
                continue;
            };
            let applied = crew.total();
            let rejoining_kept = self.rejoining_to(&target).min(applied);
            let standing_party = self.assignments[idx].party.take();
            let standing_party = standing_party.and_then(|mut party| {
                if applied == 0 {
                    let mut walks = party.walk_home(&target);
                    discard_lost_hands(&mut walks, &mut lost_left);
                    self.homeward.extend(walks);
                    None
                } else {
                    let mut walks = party.cut_crew(applied - rejoining_kept, &target);
                    discard_lost_hands(&mut walks, &mut lost_left);
                    self.homeward.extend(walks);
                    Some(party)
                }
            });
            let row = &mut self.assignments[idx];
            row.party = standing_party;
            row.workers = applied;
            row.staffing = crew;
        }
        self.settle_rejoining_discarding(ExcessRejoining::WalkHomePlain, &mut lost_left);
    }

    /// **Remove a source's row outright**, telemetry included — the deliberate end of a band's
    /// holding, as opposed to [`Self::set_assignment`]'s zero, which only unstaffs the take.
    ///
    /// It exists because *"is there still anything of ours here"* is a question about the **ground**
    /// (`systems::source_has_a_meter_at_risk`), which this type cannot see. The command asks it the
    /// moment the take crew goes to zero, so unstaffing a wild stand clears the row on the spot
    /// rather than leaving a `+0.00` row to age out on the next turn; the labor pass asks it again
    /// every turn, for the holding whose meter finally rots away.
    ///
    /// **The declaration goes with the holding.** An entry requires a row (§3.2), so dropping the
    /// row drops the entry on the spot rather than leaving the builders funding ground the band no
    /// longer holds until the next turn's prune catches it.
    ///
    /// Returns the row it removed, or `None` when there was none.
    ///
    /// ⛔ **A far row's WORK PARTY GOES WITH IT, and the caller must bring it home.** The row can
    /// carry a caravan — a load at the source and packs on the road — and this type holds no larder
    /// to settle them into. The returned row is how the caller gets at it:
    /// `systems::bring_the_dropped_party_home` is the one place that does it, so an `abandon` of a
    /// far posting cannot silently lose what the party was carrying.
    pub fn drop_source_row(&mut self, target: &LaborTarget) -> Option<LaborAssignment> {
        self.align_yields();
        let idx = self
            .assignments
            .iter()
            .position(|a| a.target.same_source(target))?;
        let row = self.assignments.remove(idx);
        self.last_yields.remove(idx);
        // A row going away cannot change a road's keeper, so road entries stand here and are judged
        // by the turn's own prune — [`road_holding_unchanged`].
        let _ = self.prune_builds(&road_holding_unchanged);
        self.settle_rejoining(ExcessRejoining::WalkHomePlain);
        Some(row)
    }

    /// **MARK ONE SOURCE ROW WITH THE PLAYER'S RANK** — the whole of `work_priority`
    /// (`docs/plan_standing_upkeep.md` §4.9 item 9b). Returns `false` when this band holds no row
    /// for that source, which the caller reports the way the queue verbs report the same miss.
    ///
    /// **It touches nothing else on the row.** The take crew, the floor, the kit and the declared build
    /// are all statements the player made separately; this one says only *where this row stands when
    /// the band runs short*, so a rank is settable on a row held at zero exactly as it is on a
    /// staffed one.
    pub fn set_source_priority(&mut self, target: &LaborTarget, priority: SourcePriority) -> bool {
        let Some(assignment) = self
            .assignments
            .iter_mut()
            .find(|a| a.target.same_source(target))
        else {
            return false;
        };
        assignment.priority = priority;
        true
    }

    /// **Declare a build on a source, or restate what it is building there** — the whole of what
    /// the build verbs do. Returns `false` when the band has no holding for that source, which the
    /// caller reports as *"staff it first"*.
    ///
    /// At most **one** declaration per source per band, so a second verb on an already-declared
    /// source replaces [`BuildDeclaration::declared`] **in place**: changing `cultivate` → `sow` is
    /// a correction. A declaration requires a holding — the row is the band's *holding* of the
    /// source — and nothing enrols itself (a meter is never the thing that creates a declaration,
    /// §2.4).
    pub fn declare_build(&mut self, source: BuildSource, declared: BuildJob) -> bool {
        self.declare_build_replacing(source, declared).is_some()
    }

    /// [`Self::declare_build`], handing back what it displaced. `None` when the band has no holding
    /// (nothing was declared); `Some(None)` for a fresh declaration; `Some(Some(entry))` when the
    /// source already carried one, which is **the entry as it stood**.
    ///
    /// A herd's ring and commitment set their in-flight state on the *herd* before queueing, so a
    /// replacement that takes the funding away must take that state with it. A caller that can reach
    /// a herd source passes the displaced entry to [`crate::fauna::cancel_replaced_job`].
    pub fn declare_build_replacing(
        &mut self,
        source: BuildSource,
        declared: BuildJob,
    ) -> Option<Option<BuildDeclaration>> {
        // A road's holding is its keeper, and `grade` / `pave` write it immediately before declaring
        // — the only path that can produce a `BuildSource::Road`, since the row-driven verb
        // cannot reach a source with no row. See [`road_holding_unchanged`].
        if !self.holds_build_source(&source, &road_holding_unchanged) {
            return None;
        }
        match self.builds.iter_mut().find(|entry| entry.source == source) {
            Some(entry) => {
                let displaced = entry.clone();
                entry.declared = declared;
                Some(Some(displaced))
            }
            None => {
                self.builds.push(BuildDeclaration { source, declared });
                Some(None)
            }
        }
    }

    /// **Stop a build on a source**, leaving the row, its crew, its kit and the meter exactly as they
    /// are — the `unqueue` command's whole effect. Returns whether a declaration was there.
    pub fn stop_build(&mut self, source: &BuildSource) -> bool {
        let Some(idx) = self.builds.iter().position(|entry| &entry.source == source) else {
            return false;
        };
        self.builds.remove(idx);
        self.build_crews.retain(|(held, _)| held != source);
        true
    }

    /// Whether this band has a build declared on the source — the wire's `isQueued`.
    pub fn has_build(&self, source: &BuildSource) -> bool {
        self.builds.iter().any(|entry| &entry.source == source)
    }

    /// The declaration naming this source, if the band has one.
    pub fn build_declaration(&self, source: &BuildSource) -> Option<&BuildDeclaration> {
        self.builds.iter().find(|entry| &entry.source == source)
    }

    /// **The builders staffing put on this source's build**, or `None` when it has none declared or
    /// staffing has not run for it.
    pub fn build_crew(&self, source: &BuildSource) -> Option<BuildCrew> {
        self.build_crews
            .iter()
            .find(|(held, _)| held == source)
            .map(|(_, crew)| *crew)
    }

    /// **Write staffing's answer for every declared build** — the crews are restated whole, so a
    /// declaration staffing did not mention reads no crew.
    pub fn apply_build_crews(&mut self, crews: Vec<(BuildSource, BuildCrew)>) {
        self.build_crews = crews;
    }

    /// **The builders on every declared build, summed** — the hands the builds hold this turn.
    pub fn builders_total(&self) -> u32 {
        self.build_crews.iter().map(|(_, crew)| crew.total()).sum()
    }

    /// **The builders every declared build could take, summed** - each build's published cap
    /// ([`BuildCrew::cap`]: the rung's own builder cap, nothing for a build that cannot
    /// progress). What the builds ask of the band's hands, as against [`Self::builders_total`], what
    /// the last deal happened to give them.
    pub fn builders_wanted(&self) -> u32 {
        self.build_crews
            .iter()
            .map(|(_, crew)| crew.cap.max(crew.total()))
            .sum()
    }

    /// **CAP EACH FORAGEABLE BUILD SITE'S WANTED HARVEST CREW AT WHAT THE DEAL CAN GIVE IT**: the
    /// staffing's reach crew on the site's chief row (after the row's Max). The
    /// food order asks for the land's full crew ([`Self::keep_build_sites`]); a deal that crews the
    /// row with fewer hands makes that ask unreachable, and the proposal gate and the hand count would wait
    /// for a crew nobody can field. A site with no staffed row keeps its ask. Run by the staffing's
    /// apply, so every reader sees the capped figure.
    pub fn cap_keep_build_sites(&mut self) {
        let rows = &self.assignments;
        for (key, wanted) in self.keep_build_sites.iter_mut() {
            let seats = rows
                .iter()
                .find(|row| crate::keep_on_hand::source_key(&row.target).as_deref() == Some(key))
                .map(|row| row.staffing.reach_crew);
            if let Some(seats) = seats {
                *wanted = (*wanted).min(seats);
            }
        }
    }

    /// **Drop every entry whose source this band no longer holds** — the per-turn sweep that makes
    /// *"an entry requires a holding"* an invariant rather than a rule five seams have to remember
    /// (§3.2). A row dies on a lapse, a drop, a `cancel_order`, a `normalize` eviction and the
    /// turn's holding retirement; each of those could clear the entry itself, and one of them
    /// eventually would not.
    ///
    /// `keeps_road` answers the **route** branch's half of that membership — see
    /// [`Self::holds_build_source`], which cannot see the roads. A caller with no view of them
    /// passes [`road_holding_unchanged`].
    ///
    /// Returns the entries it dropped, so a caller that wants to narrate the loss can.
    pub fn prune_builds(&mut self, keeps_road: &dyn Fn(UVec2) -> bool) -> Vec<BuildDeclaration> {
        let mut dropped = Vec::new();
        let held: Vec<bool> = self
            .builds
            .iter()
            .map(|entry| self.holds_build_source(&entry.source, keeps_road))
            .collect();
        let mut index = 0;
        self.builds.retain(|entry| {
            let keep = held[index];
            index += 1;
            if !keep {
                dropped.push(entry.clone());
            }
            keep
        });
        let declared = &self.builds;
        self.build_crews
            .retain(|(source, _)| declared.iter().any(|entry| &entry.source == source));
        dropped
    }

    /// Whether this band still **holds** the named source — the membership test the queue is gated
    /// on. A patch and a herd are held by a labor **row**; a road is held by its **keeper**.
    ///
    /// ⛔ **A ROAD'S HOLDING IS `routes::Road::keeper`, WHICH THIS COMPONENT CANNOT SEE**, so it is
    /// supplied by the caller as `keeps_road`. It used to answer `true` unconditionally, and that
    /// was the lie that stranded a band's whole pool: `advance_roads` releases the keeper the moment
    /// decay drops a road below `routes::traffic_ceiling`, after which the road arm banks nothing,
    /// the tile no longer holds the destination rung so
    /// `systems::labor::retire_entries_already_built` does not fire, and `abandon` finds no keeper
    /// to release — so the entry sat at the **head** of the queue for ever and every build behind it
    /// was funded zero work, silently. *An entry raises a rung on a tile this band keeps; the moment
    /// it is not the keeper the job is not theirs.*
    fn holds_build_source(&self, source: &BuildSource, keeps_road: &dyn Fn(UVec2) -> bool) -> bool {
        match source {
            BuildSource::Road(tile) => keeps_road(*tile),
            // ⛔ **A DEPOSIT IS HELD BY ITS ROW, LIKE A PATCH — NOT BY A KEEPER, LIKE A ROAD.** That
            // is `docs/plan_extraction.md` §6's one deliberate departure from the route branch: a
            // road is free to leave and so belongs to no camp, but *a quarry you walk away from is a
            // quarry you lost*, and that is what puts a working on the move-or-stay decision.
            // **A tile improvement is held by its crew's row**, a working's reading.
            BuildSource::Patch(_)
            | BuildSource::Herd(_)
            | BuildSource::Deposit { .. }
            | BuildSource::Tile { .. }
            | BuildSource::Band { .. } => self
                .assignments
                .iter()
                .any(|assignment| source.names(&assignment.target)),
        }
    }

    // **RETIRED: `add_role_workers`** — put more hands on a band-wide standing role, creating its
    // row if the band had none. Its only caller was the completion hand-off that moved a finished
    // build's crew onto its web's keeping role, and that hand-off is retired
    // (`docs/plan_standing_upkeep.md` §2.3): the keeping bill starts at the first work banked, so
    // the failure it guarded against — a brand-new improvement decaying on turn one — cannot happen.
    // **Adding hands off-command is what it existed for**, and with nothing taking hands *off* an
    // allocation to hand on, an unclamped add would be hands the band does not have. Every remaining
    // path staffs a role through [`Self::set_assignment`], where the band's headroom is enforced.

    // **RETIRED: `set_maintain_workers`** — the `maintain` command's whole effect.
    //
    // The keeping is a band-level standing role now (`docs/plan_standing_upkeep.md` §2.5), so it is
    // staffed by `assign_labor <faction> <band> agriculture|husbandry <workers>` through
    // [`Self::set_assignment`] like any other row, and `0` still means *"stop maintaining"* — for the
    // whole web rather than for one source.

    /// Overwrite one source's derived yield telemetry row (assign-time **forecast seeding**: the row
    /// is set to what the source is expected to produce next turn, so the map annotation and the band
    /// panel show the real number the moment workers are committed instead of `+0.00`). A no-op when
    /// the source is not staffed.
    pub fn set_source_yield(&mut self, target: &LaborTarget, yields: SourceYield) {
        self.align_yields();
        if let Some(idx) = self
            .assignments
            .iter()
            .position(|a| a.target.same_source(target))
        {
            self.last_yields[idx] = yields;
        }
    }

    /// Trim assignments so `Σ ≤ available` (called each turn in case `working` shrank), one hand at
    /// a time, taking each from the first step of [`ShedStep`] that names a row — **the decided
    /// shedding order** (`docs/plan_standing_upkeep.md` §2.9). Read that enum for the list and the
    /// reasoning behind it; this doc covers only how the walk is executed.
    ///
    /// **It fires only at zero slack.** Idle hands absorb a shrinking pool by themselves, so a band
    /// with anyone unassigned never reaches here.
    ///
    /// **It trims ONE allocation per row, because a row now carries one** — the take crew. The
    /// build→take shedding order went with the per-source build crew
    /// (`docs/plan_standing_upkeep.md` §2.5); the road-keeping is a **row** of its
    /// own ([`LaborTarget::Roadwork`]), and a site's keeping hands sit
    /// inside its take row, split at [`SourceShedFacts::keeping_need`] (`docs/plan_site_crews.md`
    /// §2.6). The order names each of them explicitly.
    ///
    /// # ONE HAND PER PASS OF THE WALK, AND THAT IS WHAT MAKES THE ORDER COHERENT
    ///
    /// The picture changes with every hand taken — a keeper surplus falls, a two-hand row becomes a
    /// one-hand row, a builder pool reaches its last — so the walk is re-run per worker rather than
    /// taking a row's whole excess at once. `facts` is consumed by value and **decremented in
    /// place** for exactly that reason.
    ///
    /// A step that *empties* a row (6, 9, 10) still takes only one hand, and that is not a
    /// coincidence: step 5 names every source row with two or more hands, so by the time the walk
    /// reaches step 6 no source row has more than one. Emptying is therefore always the last hand.
    ///
    /// > #### ⛔ EVERY HAND THIS SHEDS IS REPORTED — A ROW THAT MERELY SHRANK IS NOT A QUIET ONE
    /// >
    /// > It returns [`ShedCrew`] per row it touched, **partial trims included**, because silence is
    /// > what makes this pass read as a bug from the outside. Every other path that gives up work
    /// > tells the player (the out-of-range Forage lapse, the hunt leash lapse, `cancel_order`), and
    /// > this one used to hand back only the rows it destroyed **outright**: a crew going `6 → 3`
    /// > produced no event at all, and the player saw a number they had just raised move on its own
    /// > with nothing anywhere saying why.
    /// >
    /// > A trim and a drop are the same event at two magnitudes — the band cannot field what it is
    /// > holding — so they are one return type with [`ShedCrew::remaining`] telling them apart,
    /// > rather than two lists a caller could narrate only one of.
    ///
    /// The caller owns the feed line — `LaborAllocation` has no event log and should not grow one —
    /// so this hands back the evidence and `advance_labor_allocation` narrates it.
    ///
    /// **A dropped row takes its declared build with it**, on the next
    /// [`Self::prune_builds`]: an entry requires a row (§3.2), and a band that has lost the
    /// people to gather a patch has not thereby declared it is still building one.
    ///
    /// **They are dropped, not zeroed, and that is deliberate.** A zero-worker assignment is this
    /// system's own word for *abandon it*, so zeroing would keep a row the map still renders as
    /// worked while paying nothing — the same "correct `+0.00` forever" state the out-of-range lapse
    /// exists to avoid. Dropping returns the slot to the pool and matches every other give-up path.
    ///
    /// # ⛔ LIST POSITION IS NOT THE SHEDDING ORDER, AND MUST NEVER BE AGAIN
    ///
    /// This pass used to take from the **tail**, while [`Self::set_assignment`] removes the row it
    /// edits and re-pushes it at the **end** — so the crew a player had just raised was always first
    /// to be cut. See [`ShedStep`]'s own callout for the case that closed it.
    /// # ⛔ THE INVARIANT INCLUDES THE BENCH, AND `available` IS THE WHOLE POOL
    ///
    /// The quantity driven down is **`assignments' total + the bench's crew`**, against
    /// `cohort.work_pool()` — every whole working-age person the band has, with
    /// nothing netted out of it. Equivalently: this runs until [`BandWorkforce::idle`] is zero.
    ///
    /// It used to be `assigned_total() > available` with the bench nowhere in it, which was **two
    /// defects in one line**. The bench was invisible to the shed, so a starving band stripped every
    /// worked row, every role and its last builder while the crafters kept hammering; and because
    /// `available` was already the raw pool, an allocation that spent the bench's hands twice was
    /// tolerated rather than corrected (a looseness `yield-forecast.md` recorded rather than fixed).
    /// One term closes both.
    ///
    /// `bench` is `Option` because a hand-rolled fixture (and a band spawned before the component
    /// existed) may carry none; an absent bench contributes zero and is never a candidate, which is
    /// the same fallback the rest of the band pass takes.
    #[must_use = "a shed crew must be announced — see the doc comment"]
    pub fn normalize(&mut self, available: u32, facts: ShedFacts) -> Vec<ShedCrew> {
        // Aligned up front: every "least productive" step reads `last_yields` by the row's index.
        self.align_yields();
        let mut facts = facts;
        let mut shed: Vec<ShedCrew> = Vec::new();
        // **Read fresh every pass**, because the walk itself moves it: a bench thinned to zero must
        // stop counting against the pool, or the loop cannot terminate on the hand it just took.
        // **Hands walking home are people the band has and cannot staff** (#706), so they stand in
        // the total beside the bench; nothing in the walk can shed them, so a pool below them
        // strips every row and stops.
        while self.assigned_total() + self.walking_home() > available {
            let Some((pick, step)) = self.pick_that_gives(&facts) else {
                break;
            };
            // Step 3 spends a surplus down: each spare keeper taken is one the bill no longer has
            // spare, and the next pass of the walk has to see that. Step 3 names the Roadwork row
            // and nothing else, so the pick is that row by construction. A site's keeping line needs
            // no such bookkeeping: it is read against the row's live head count every pass.
            if step == ShedStep::SpareKeeper {
                facts.spare_roadwork_keepers =
                    facts.spare_roadwork_keepers.saturating_sub(ONE_WORKER);
            }
            let (subject, remaining) = match pick {
                ShedPick::Row(index) => {
                    let assignment = &mut self.assignments[index];
                    assignment.workers -= ONE_WORKER;
                    let remaining = assignment.workers;
                    let target = assignment.target.clone();
                    if remaining == NO_CREW_ON_THIS_ACTIVITY {
                        // Nothing of this row survives — drop it whole, so no source is left rendered
                        // as worked by a crew of nobody, and take its telemetry and its facts with it
                        // so both stay index-aligned.
                        self.assignments.remove(index);
                        self.last_yields.remove(index);
                        facts.forget_row(index);
                    }
                    // ⛔ Present hands go first, then rejoining walkers (the most `turns_left`
                    // first); a shed walker is discarded, as every hand the shed removes is.
                    self.settle_rejoining_on(&target, ExcessRejoining::Discard);
                    (ShedSubject::Row(target), remaining)
                }
            };
            // **ONE SUBJECT, ONE `ShedCrew`, however many passes of the walk took hands off it** —
            // the caller narrates one feed line per subject, and three lines for three hands off the
            // same crew would read as three separate losses.
            match shed
                .iter_mut()
                .find(|entry| entry.subject.same_subject(&subject))
            {
                Some(entry) => {
                    entry.lost += ONE_WORKER;
                    entry.remaining = remaining;
                }
                None => shed.push(ShedCrew {
                    subject,
                    lost: ONE_WORKER,
                    remaining,
                }),
            }
        }
        self.align_yields();
        shed
    }

    /// **WHAT GIVES THIS HAND** — [`ShedStep`] walked top to bottom, returning the first step that
    /// names a staffed candidate. `None` only when nothing is staffed at all.
    ///
    /// Read it beside [`ShedStep`]'s variant docs: every arm below is one line of that list, in that
    /// order, and the pairing is the whole point of naming the steps.
    fn pick_that_gives(&self, facts: &ShedFacts) -> Option<(ShedPick, ShedStep)> {
        // ## Nothing is lost
        // (There is no step 1: the Scout row is the sim's to place each turn, zeroed before the shed
        // and restaffed after it, so it never reaches the shed to give a hand.)
        // 3. A Roadwork keeper above the keeping demand.
        if facts.spare_roadwork_keepers > NO_SPARE_KEEPERS {
            if let Some(index) = self.staffed_role_row(&LaborTarget::Roadwork) {
                return Some((ShedPick::Row(index), ShedStep::SpareKeeper));
            }
        }

        // ## Output falls, nothing ends
        // 5. Thin the least-productive worked source that has two or more hands — passing over a
        //    source still accruing knowledge, which is a **level of the ordering** and not a filter
        //    on the candidate set ([`Self::least_productive_row_passing_over_lessons`]). It sits
        //    BENEATH the player's own rank, so a row marked `Low` gives even while it is learning;
        //    as a filter above the comparator it struck such a row out before the mark was read, and
        //    a `Low` mark on a learning row did nothing at all. When every thinnable row is
        //    learning the level is constant and one of them still gives, which is what the retired
        //    `or_else` fallback used to say.
        //
        //    **AND THE BENCH IS A CANDIDATE HERE**, on the same levels, whenever it holds two or more
        //    hands. It is not a row, so it is compared against the best row rather than iterated with
        //    them — the row call already returns the minimum among rows under this very ordering, so
        //    comparing the two winners is the same answer a single global minimum would give.
        //
        //    **ONLY A HAND ABOVE THE SITE'S KEEPING LINE** (`docs/plan_site_crews.md` §2.6): the row
        //    keeps its site first, so the hand this step may take is one the keeping does not need.
        let thinnable = |index: usize, assignment: &LaborAssignment| {
            assignment.target.is_source()
                && assignment.workers >= SMALLEST_THINNABLE_CREW
                && hands_above_keeping(assignment.workers, facts.source(index).keeping_need)
        };
        let thinnest_row = self.least_productive_row_passing_over_lessons(thinnable, |index| {
            facts.source(index).accruing_knowledge
        });
        if let Some(index) = thinnest_row {
            return Some((ShedPick::Row(index), ShedStep::ThinLeastProductive));
        }

        // ## Something ends
        // 6. Empty the least-productive source carrying no improvement and no declared build.
        if let Some(index) = self.least_productive_row(|index, assignment| {
            self.staffed_source(assignment)
                && !facts.source(index).improved
                && !self.row_carries_a_queued_build(assignment)
        }) {
            return Some((ShedPick::Row(index), ShedStep::EmptyUnimproved));
        }
        // 8. A keeper below the demand — improvements begin to rot. A Roadwork keeper first, then a
        //    site hand below its keeping need, least-productive improved site first. A site
        //    candidate keeps its last hand: that hand is the row, and emptying it is step 9 or 10.
        if let Some(index) = self.staffed_role_row(&LaborTarget::Roadwork) {
            return Some((ShedPick::Row(index), ShedStep::NeededKeeper));
        }
        if let Some(index) = self.least_productive_row(|index, assignment| {
            assignment.target.is_source()
                && assignment.workers >= SMALLEST_THINNABLE_CREW
                && facts.source(index).improved
                && facts.source(index).keeping_need > NO_KEEPING_NEED
        }) {
            return Some((ShedPick::Row(index), ShedStep::NeededKeeper));
        }
        // 9. Empty the least-productive improved source with no declared build.
        if let Some(index) = self.least_productive_row(|index, assignment| {
            self.staffed_source(assignment)
                && facts.source(index).improved
                && !self.row_carries_a_queued_build(assignment)
        }) {
            return Some((ShedPick::Row(index), ShedStep::EmptyImproved));
        }
        // 10. Empty a source carrying a declared build — the row drops and the declaration goes with
        //     it on the next `prune_builds`.
        if let Some(index) = self.least_productive_row(|_, assignment| {
            self.staffed_source(assignment) && self.row_carries_a_queued_build(assignment)
        }) {
            return Some((ShedPick::Row(index), ShedStep::EmptyQueued));
        }
        // Terminal: a single worker on a single row. Take it; the row ends.
        self.least_productive_row(|_, assignment| assignment.workers > NO_CREW_ON_THIS_ACTIVITY)
            .map(|index| (ShedPick::Row(index), ShedStep::LastHand))
    }

    /// The band-wide role row for `role`, **only while somebody is standing on it** — a role row at
    /// zero has no hand to give. Roles are singletons, so there is at most one.
    fn staffed_role_row(&self, role: &LaborTarget) -> Option<usize> {
        self.assignments.iter().position(|assignment| {
            assignment.target.same_source(role) && assignment.workers > NO_CREW_ON_THIS_ACTIVITY
        })
    }

    /// **A worked source with a hand on it** — the shape steps 6, 9 and 10 choose between. A source
    /// row held at **zero** is the band's holding of that ground ([`Self::set_assignment`]) and has
    /// nothing to shed, so it is never a candidate and is never dropped here.
    fn staffed_source(&self, assignment: &LaborAssignment) -> bool {
        assignment.target.is_source() && assignment.workers > NO_CREW_ON_THIS_ACTIVITY
    }

    /// Whether this row's source is named by an entry declared by the band — the term steps 6,
    /// 9 and 10 partition on. Answered from the allocation's own queue, because that is where it
    /// lives; nothing about it needs the world.
    fn row_carries_a_queued_build(&self, assignment: &LaborAssignment) -> bool {
        self.builds
            .iter()
            .any(|entry| entry.source.names(&assignment.target))
    }

    /// **WHAT ONE HAND ON THIS ROW IS BRINGING HOME** — the row's own published headline yield
    /// ([`SourceYield::realized`], the steady food/turn the band panel and the map annotation state)
    /// divided by the crew standing on it. THE key every *least productive* step orders on.
    ///
    /// **It is the retained telemetry, not a fresh derivation.** `last_yields` is index-aligned to
    /// `assignments` and holds the previous turn's resolved row, which is the only yield reading
    /// that exists at this point in the turn — this pass runs before the take. A second yield source
    /// here would order the shedding on a number the player has never been shown.
    ///
    /// **An edited row is not a zero-yield row**, which matters because [`Self::set_assignment`]
    /// drops the edited row's telemetry with the row: the `assign_labor` command re-seeds it
    /// immediately from the source's pre-commit forecast ([`Self::set_source_yield`]), so a crew the
    /// player has just staffed carries the number the compose sheet quoted rather than a `0.0` that
    /// would make it the first thing thinned.
    fn yield_per_worker(&self, index: usize) -> f32 {
        let Some(assignment) = self.assignments.get(index) else {
            return NOTHING_PER_WORKER;
        };
        if assignment.workers == NO_CREW_ON_THIS_ACTIVITY {
            return NOTHING_PER_WORKER;
        }
        self.last_yields
            .get(index)
            .map_or(NOTHING_PER_WORKER, SourceYield::eaten_realized)
            / assignment.workers as f32
    }

    /// **IS THIS ROW PAYING INTO ANY ACCOUNT AT ALL?** — food, fodder, or materials, asked of the
    /// same retained telemetry [`Self::yield_per_worker`] reads. The first level of the shedding
    /// order's comparison; a row that answers `false` is **dead** and goes before one that answers
    /// `true`.
    ///
    /// > #### ⛔ A PRESENCE TEST, AND IT MAY NEVER BECOME A COMBINED SCORE
    /// >
    /// > A hay Field and the five cash crops (`flora_config.json`) pay **zero food by design** and are
    /// > paid entirely by their fodder and materials rows, so a productive tobacco Field and a
    /// > genuinely dead row both read `0` provisions and tie under `yield_per_worker` alone — which
    /// > row was shed then came down to list position. Ranking them *by amount* would mean comparing a
    /// > food rate against a material rate, and `labor_config.json`'s `_comment_weeding` refuses
    /// > exactly that: *"an exchange rate this codebase does not have and should not invent"*. Asking
    /// > only **whether** a row pays sidesteps the question — a presence check invents no exchange
    /// > rate — and it is the only form of this that stays inside that rule.
    ///
    /// **The three accounts are asked in their own published terms**, because that is what
    /// [`SourceYield`] carries: `realized` for food (the forward-projected headline the second level
    /// then orders by, so a big-game hunt on a wait turn still reads as paying), `fodder` and
    /// `materials` for the other two, both of which are this turn's *credited* amounts and have no
    /// projected twin to read. The material account is asked **row by row and never summed** — the
    /// standing rule for it — though here any one paying row is enough to answer the question.
    fn pays_any_account(&self, index: usize) -> bool {
        let Some(yields) = self.last_yields.get(index) else {
            return false;
        };
        yields.eaten_realized() > PAYS_NOTHING
            || yields.fodder > PAYS_NOTHING
            || yields
                .materials
                .iter()
                .any(|payoff| payoff.amount > PAYS_NOTHING)
    }

    /// **THE ROW'S OWN RANK** — the outermost level of the shedding comparison, read straight off
    /// the assignment. A row past the end of the vector cannot be a candidate, so its reading is the
    /// default and never decides anything.
    fn priority_of(&self, index: usize) -> SourcePriority {
        self.assignments
            .get(index)
            .map_or_else(SourcePriority::default, |assignment| assignment.priority)
    }

    /// The least productive row `admits` names, on **three levels**: the player's own rank
    /// ([`SourcePriority`], `Low` first), then a row paying into no account at all
    /// ([`Self::pays_any_account`]) ranking below every row that pays into one, and beneath that the
    /// order is [`Self::yield_per_worker`] exactly as before. Ties go to the **earliest** row
    /// (`min_by` keeps the first minimum), so the choice is stable across turns rather than depending
    /// on how the vector happens to be ordered.
    ///
    /// **The levels are in that order so the existing behaviour cannot invert.** A food row pays and
    /// carries a positive per-worker yield, so it still outranks every non-food row — a band short of
    /// hands keeps its people on food and drops the tobacco, which was always the intent. What the
    /// second level decides is only the tie *beneath* that: between a Field paying materials and a
    /// row paying nothing, the dead one goes first.
    ///
    /// # ⛔ THE RANK ORDERS CANDIDATES; IT NEVER CREATES OR REMOVES ONE
    ///
    /// `admits` is untouched by it, and so is every step of [`Self::pick_that_gives`] that selects
    /// by **role** rather than by productivity (the scout, the warrior, the keepers, the builders).
    /// A `High` mark on an unimproved source therefore does **not** save it from step 6 while an
    /// improved `Normal` row waits at step 9 — the rank is a level *within* a step, which is what
    /// makes it a tie-break on top of the shipped eleven-step walk rather than a second walk beside
    /// it. And the terminal step still takes the band's last hand off its last row, whatever it is
    /// marked.
    ///
    /// **AND IT MAY NEVER BECOME A COMBINED SCORE.** It is a lexicographic level above
    /// [`Self::pays_any_account`], nothing else: multiplying, weighting or summing a rank with a
    /// yield would invent an exchange rate between a stated preference and a food rate, which is the
    /// same invention `labor_config.json`'s `_comment_weeding` refuses between two accounts. With
    /// every row at the default this level is **constant**, so the comparison collapses to exactly
    /// the two it had before.
    fn least_productive_row(
        &self,
        admits: impl Fn(usize, &LaborAssignment) -> bool,
    ) -> Option<usize> {
        self.least_productive_row_ordered_by(admits, |_| NO_LESSON_AT_STAKE)
    }

    /// [`Self::least_productive_row`] **with the lesson level switched on** — step 5's entry point,
    /// and nobody else's.
    ///
    /// `learning` answers *"is this row still teaching the faction something"*
    /// ([`SourceShedFacts::accruing_knowledge`]). A row that answers `true` ranks **last** among
    /// equals, so it is passed over while any other candidate exists — and when every candidate
    /// answers `true` the level is constant and the order simply falls through to the next one.
    ///
    /// # ⛔ IT USED TO BE A FILTER ABOVE THE COMPARATOR, AND THAT IS WHAT SILENCED A `Low` MARK
    ///
    /// Step 5 read
    ///
    /// ```text
    /// least_productive_row(|i, a| thinnable(a) && !facts.source(i).accruing_knowledge)
    ///     .or_else(|| least_productive_row(|_, a| thinnable(a)))
    /// ```
    ///
    /// — so a learning row was struck from the candidate set **before** [`SourcePriority`] was read,
    /// and the fallback fired only when *every* thinnable row was learning. Reported from play: a
    /// band with three Forage rows and a `Low`-marked five-hand hunt that was still accruing
    /// knowledge thinned both unmarked Forage rows and left the marked one untouched. The hunt also
    /// carried the lowest yield per worker on the board, so the filter was protecting the least
    /// productive row *and* silencing the one thing the player had said about it.
    ///
    /// **A rank on top, the shipped ordering as the tie-break beneath it** is `9b`'s own shape, and
    /// the knowledge skip is part of the shipped ordering — so it belongs below the mark, not above
    /// the comparator that reads it.
    ///
    /// **THE `or_else` FALLBACK IS GONE, AND IT IS NOT NEEDED.** A filter that excludes every
    /// candidate returns `None`; a level that is constant across every candidate returns the same
    /// row the next level would have. The only `None` left is *"`admits` named nothing"*, which is
    /// what the fallback could not fix either.
    ///
    /// **At equal priority this is bit-identical to the filter.** Among candidates of one rank the
    /// minimum is the `(pays, yield, earliest)`-minimum of the **non-learners**, which is exactly
    /// what the filtered call returned; with no non-learners it is that minimum over all of them,
    /// which is exactly what the fallback returned.
    fn least_productive_row_passing_over_lessons(
        &self,
        admits: impl Fn(usize, &LaborAssignment) -> bool,
        learning: impl Fn(usize) -> bool,
    ) -> Option<usize> {
        self.least_productive_row_ordered_by(admits, learning)
    }

    /// The one comparator both entry points above share — **priority → lesson → pays → yield →
    /// earliest row**, `min_by` keeping the first minimum so ties go to the earliest row and the
    /// choice cannot depend on how the vector happens to be ordered.
    ///
    /// `learning` is [`NO_LESSON_AT_STAKE`] for every step but the fifth, which makes that level
    /// constant and leaves those steps the **three**-level `priority → pays → yield` (ties to the
    /// earliest row). Only step 5 runs all four.
    ///
    /// **The priority level is new to all of them**: until the player's mark reached the shedding
    /// walk every step ordered on `pays_any_account → yield_per_worker` alone, so nothing the player
    /// had said about a source was readable at any step but through the yield.
    fn least_productive_row_ordered_by(
        &self,
        admits: impl Fn(usize, &LaborAssignment) -> bool,
        learning: impl Fn(usize) -> bool,
    ) -> Option<usize> {
        self.assignments
            .iter()
            .enumerate()
            .filter(|(index, assignment)| admits(*index, assignment))
            .min_by(|(left, _), (right, _)| {
                self.rank_of_row_learning(*left, learning(*left))
                    .cmp_key(&self.rank_of_row_learning(*right, learning(*right)))
            })
            .map(|(index, _)| index)
    }

    /// The row's [`ShedRank`] with the lesson term supplied, because the four steps that *empty* a row
    /// hand [`NO_LESSON_AT_STAKE`] rather than a fact.
    fn rank_of_row_learning(&self, index: usize, learning: bool) -> ShedRank {
        ShedRank {
            priority: self.priority_of(index),
            learning,
            pays_any_account: self.pays_any_account(index),
            yield_per_worker: self.yield_per_worker(index),
        }
    }

    /// Clear every assignment (the repurposed `cancel_order` — band goes fully idle).
    ///
    /// **The declared builds go with them**: an entry requires a row (§3.2), and a band with no rows
    /// at all holds nothing to build.
    pub fn clear(&mut self) {
        self.assignments.clear();
        self.last_yields.clear();
        self.builds.clear();
        self.settle_rejoining(ExcessRejoining::WalkHomePlain);
    }

    /// Drop every assignment `keep` rejects, retaining the rest — the scoped counterpart of
    /// [`Self::clear`] (`cancel_order … work` clears the worked sources, `… roles` the standing
    /// roles). Returns the workers freed, so the caller can report what it unassigned.
    ///
    /// `last_yields` is realigned first and then filtered **by the same index**, because the
    /// snapshot zips the two vectors positionally: a partial clear that dropped an assignment while
    /// leaving its telemetry row behind would re-attribute that row to the next source.
    pub fn clear_kinds(&mut self, keep: impl Fn(&LaborTarget) -> bool) -> u32 {
        self.align_yields();
        // Decide once per index, then apply the *same* mask to both vectors so they stay aligned.
        let keep_mask: Vec<bool> = self
            .assignments
            .iter()
            .map(|assignment| keep(&assignment.target))
            .collect();
        let freed: u32 = self
            .assignments
            .iter()
            .zip(keep_mask.iter())
            .filter(|(_, retain)| !**retain)
            .map(|(assignment, _)| assignment.workers)
            .sum();
        let mut index = 0;
        self.assignments.retain(|_| {
            let retain = keep_mask[index];
            index += 1;
            retain
        });
        let mut index = 0;
        self.last_yields.retain(|_| {
            let retain = keep_mask[index];
            index += 1;
            retain
        });
        // A cleared row takes its declaration with it — the same rule the turn's prune enforces,
        // applied on the spot so `cancel_order … work` does not leave the band funding a build on
        // ground it no longer holds. Road entries stand here for the reason
        // [`road_holding_unchanged`] gives: clearing a row is not losing a keeper.
        let _ = self.prune_builds(&road_holding_unchanged);
        self.settle_rejoining(ExcessRejoining::WalkHomePlain);
        freed
    }
}

/// **A commanded split's new band is on its founding walk** (`docs/plan_far_kin.md` §2): while it
/// holds this marker, every tile its march crosses is banked straight to a full trail
/// ([`crate::routes::RouteTrafficLog::founding_march`]) instead of at `work_per_worker_tile`.
/// Inserted by `systems::split_band_from_parent` (the wrapper the player's `split_band` verb runs -
/// never the breeding break-off or the independence break-away) and removed by
/// `systems::advance_band_movement` when the band completes its first move order. Persisted on
/// `BandRecord::founding_walk`.
#[derive(Component, Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct FoundingWalk;

/// A pending `move_band` order: the band advances toward `target` at
/// `band_move_tiles_per_turn`/turn, updating `current_tile`/`home` until it arrives, then the
/// component is removed. On the client wire as `PopulationCohortState.is_traveling` +
/// `travel_target_x`/`travel_target_y`, so the client can draw the destination it is walking to.
#[derive(Component, Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct BandTravel {
    pub target: UVec2,
    /// **Whether this order has taken its first step.** `false` from the moment the order is given
    /// until `systems::advance_band_movement` first moves the band on it — which is the **departure**,
    /// where a resident band's long-move shed is applied (`.claude/rules/core_sim/band-carry.md`).
    /// Every new order starts undeparted, so a re-target is measured afresh from where the band then
    /// stands. Persisted with the order (`BandRecord::travel`), so a save taken between the order
    /// and the turn keeps the shed pending rather than skipping it.
    pub departed: bool,
}

impl BandTravel {
    /// **A fresh order toward `target`**, not yet departed.
    pub fn to(target: UVec2) -> Self {
        Self {
            target,
            departed: false,
        }
    }
}

/// **THE floor a fresh assignment gets when the player named none** — `0.50`, the food peak, so the
/// common case is one click and the default is the *sustainable* one.
///
/// This is the arc's answer to `docs/plan_harvest_floor.md` §10 Q3. It is a named constant rather
/// than a config lever because there is exactly one right answer to *"where does the dial start"*
/// while `r·fK·(1−f)` peaks at `f = 0.5`; promoting it to `labor_config.json` is a one-line change if
/// playtest wants to move it off the peak.
pub const DEFAULT_ESCAPEMENT_FLOOR: f32 = crate::fauna::MSY_BIOMASS_FRACTION;

/// **DROP THE HANDS THE BAND NO LONGER HAS FROM THE WALKS A STAFFING CUT MADE** (#871) - `lost`
/// counts down as people are discarded, group by group in the order the cut listed them, and a group
/// emptied by it is removed. What is left walks home.
fn discard_lost_hands(walks: &mut Vec<crate::work_party::HomewardWalk>, lost: &mut u32) {
    if *lost == NO_CREW_ON_THIS_ACTIVITY {
        return;
    }
    for walk in walks.iter_mut() {
        let dropped = (*lost).min(walk.workers);
        if dropped > NO_CREW_ON_THIS_ACTIVITY {
            let _ = walk.split_off(dropped);
            *lost -= dropped;
        }
    }
    walks.retain(|walk| walk.workers > NO_CREW_ON_THIS_ACTIVITY);
}

/// **Is a floor a legal one?** Finite and in `0.0..=1.0` — a floor is a fraction of `K`, so anything
/// outside that names a stock the source cannot have.
///
/// The command boundary **fails closed** on a floor that is not valid (the `cancel_order` scope
/// precedent) rather than clamping: a clamp turns a typo into a quiet policy change, and the one
/// number the whole harvest model now turns on is the last place to guess at intent.
pub fn floor_is_valid(floor: f32) -> bool {
    floor.is_finite() && (0.0..=1.0).contains(&floor)
}

/// **Is this floor set below the food peak?** — the INTENT half of the ⚠ predicate, and on its own
/// **not** the ⚠: publish [`SourceYield::overdraws`] through [`take_overdraws`], never through this.
///
/// It is `floor < MSY_BIOMASS_FRACTION`: *"you are asking to draw this below the food peak"*. The
/// sustained take `r·fK·(1−f)` peaks at `f = 0.5`, so a floor at or above the peak cannot be an
/// overdraw whatever the crew, and a floor below it is one the moment a crew can get there.
///
/// **Deliberately NOT `actual > sustainable`.** A first harvest of a stocked source is its
/// accumulated stock and exceeds one turn's regrowth under *every* floor, the peak included, so the
/// comparison mis-fires exactly where the player most needs the ⚠ to be trustworthy. That is why the
/// ability half below is a question about the crew's **throughput**, not about the take it happened
/// to land this turn.
pub fn floor_overdraws(floor: f32) -> bool {
    floor < crate::fauna::MSY_BIOMASS_FRACTION
}

/// **Does this take draw the stock below what it sustains?** — THE ⚠ predicate
/// ([`SourceYield::overdraws`]), and the **only** thing that may write that field.
///
/// Two conjuncts, and the ⚠ is a lie without either:
///
/// - **INTENT** — [`floor_overdraws`]: the dial is set below the food peak.
/// - **ABILITY** — this crew can actually get the stock down there. It must out-take the biggest
///   one-turn regrowth anywhere in the band it has to cross (`peak_regrowth_in_band`, from the
///   source's own curve): while the crew's throughput is smaller than the regrowth at some stock in
///   `floor·K ..= B`, the stock stalls at that stock and holds, and a floor it never reaches is a
///   floor nothing is being overdrawn to.
///
/// Both terms are **biomass per turn**, so a caller must not hand one of them a provisions rate.
///
/// **The regrowth is floored at zero, and that is what keeps a crew of NOBODY out of the ⚠.** A herd
/// past its Allee threshold regrows *negatively* — it declines whether or not anyone hunts it — so an
/// unfloored comparison makes the empty crew's `0.0` "out-take" the decline and warn about a source
/// nobody is touching. Floored, the statement reads *"a declining stock needs only a positive take to
/// be drawn to the floor, and no take at all draws nothing"*, which is the honest one.
///
/// **Why ability is not "is the stock falling this turn".** The regrowth curve peaks at `K/2`, and an
/// overdraw floor is by definition below it — so a crew descending from a full source has the peak
/// still to cross, and one that merely out-takes today's regrowth can settle *at* the peak and hold
/// there forever. Both surfaces used to disagree about that case ([reported from play] a herd at
/// `81%` of `K` with four herders and a `39%` floor: the tile card said *overdrawing*, the compose
/// sheet said *settles at 92%*). The whole point of stating the predicate here is that **every
/// surface that says "overdrawing" reads one function** — the mark, the tooltip, the map badge and
/// the compose sheet's verdict are readings of this, not four opinions about it.
pub fn take_overdraws(floor: f32, crew_biomass_per_turn: f32, peak_regrowth_in_band: f32) -> bool {
    floor_overdraws(floor) && crew_biomass_per_turn > peak_regrowth_in_band.max(0.0)
}

/// **A floor of `0` — "leave nothing standing."** Named because a bare `0.0` at a comparison site
/// reads as an absent value rather than as the deliberate instruction it is.
pub const STRIP_IT_BARE: f32 = 0.0;

/// **No improvement in flight** — what a pure harvest passes for the improvement axis. Named because
/// the take/ceiling seams take it positionally in long argument lists, where a bare `None` says
/// nothing about which of the two axes it is answering.
pub const NO_IMPROVEMENT_UNDERWAY: Option<VerbId> = None;

impl Default for PowerNode {
    fn default() -> Self {
        Self {
            id: PowerNodeId(0),
            base_generation: scalar_zero(),
            base_demand: scalar_zero(),
            generation: scalar_zero(),
            demand: scalar_zero(),
            efficiency: Scalar::one(),
            storage_capacity: scalar_zero(),
            storage_level: scalar_zero(),
            stability: Scalar::one(),
            surplus: scalar_zero(),
            deficit: scalar_zero(),
            incident_count: 0,
        }
    }
}

/// Knowledge fragment payload carried between factions by migration.
///
/// **There is no `fidelity`, and there must not be one again** (`docs/plan_contact_and_logistics.md`
/// §Settled by #531). Partial transmission is what `progress` building up over turns already *is*; a
/// second "garbled" figure beside it described the same thing twice, and nothing ever read it.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct KnowledgeFragment {
    pub discovery_id: u32,
    pub progress: Scalar,
}

impl KnowledgeFragment {
    pub fn new(discovery_id: u32, progress: Scalar) -> Self {
        Self {
            discovery_id,
            progress,
        }
    }

    pub fn from_contract(fragment: &ContractKnowledgeFragment) -> Self {
        Self {
            discovery_id: fragment.discovery_id,
            progress: Scalar::from_raw(fragment.progress),
        }
    }

    pub fn to_contract(&self) -> ContractKnowledgeFragment {
        ContractKnowledgeFragment {
            discovery_id: self.discovery_id,
            progress: self.progress.raw(),
        }
    }
}

pub fn fragments_to_contract(fragments: &[KnowledgeFragment]) -> Vec<ContractKnowledgeFragment> {
    fragments
        .iter()
        .map(|fragment| fragment.to_contract())
        .collect()
}

pub fn fragments_from_contract(fragments: &[ContractKnowledgeFragment]) -> Vec<KnowledgeFragment> {
    fragments
        .iter()
        .map(KnowledgeFragment::from_contract)
        .collect()
}

impl Default for Tile {
    fn default() -> Self {
        Self {
            position: UVec2::ZERO,
            element: ElementKind::Ferrite,
            temperature: scalar_zero(),
            terrain: TerrainType::AlluvialPlain,
            terrain_tags: TerrainTags::empty(),
            underlying_terrain: None,
            mountain: None,
            river_edges: 0,
            river_inflow: 0,
            river_channel: 0,
            flora_override: None,
        }
    }
}

#[cfg(test)]
mod food_mix_tests {
    use super::*;

    const FLESH: &str = "flesh";
    const DRY: &str = "dry";

    fn mix(rows: &[(&str, f32)]) -> FoodMix {
        let mut mix = FoodMix::default();
        for (class, amount) in rows {
            mix.add(class, Scalar::from_f32(*amount));
        }
        mix
    }

    /// **A proportional take is exact to the micro-unit and never over-draws a class** — the move
    /// every transfer makes, so a remainder lost here would be food lost on every transfer.
    #[test]
    fn a_proportional_take_is_exact_and_keeps_the_composition() {
        let mut store = LocalStore::new();
        store.add_food_mix(&mix(&[(FLESH, 3.0), (DRY, 7.0)]));
        let taken = store.take_food_mix(Scalar::from_f32(3.333_333));
        assert_eq!(
            taken.total(),
            Scalar::from_f32(3.333_333),
            "exactly what was asked"
        );
        assert_eq!(
            taken.total() + store.food().total(),
            Scalar::from_f32(10.0),
            "nothing minted, nothing lost"
        );
        let flesh_share = taken.get(FLESH).to_f32() / taken.total().to_f32();
        assert!(
            (flesh_share - 0.3).abs() < 1e-4,
            "the take carries the larder's own proportions, got {flesh_share}"
        );
    }

    #[test]
    fn a_take_larger_than_the_larder_takes_the_larder() {
        let mut store = LocalStore::new();
        store.add_food_mix(&mix(&[(FLESH, 2.0), (DRY, 1.0)]));
        let taken = store.take_food_mix(Scalar::from_f32(50.0));
        assert_eq!(taken, mix(&[(FLESH, 2.0), (DRY, 1.0)]));
        assert!(store.food().is_empty());
    }

    /// **A split to an arbitrary total keeps the proportions and sums exactly** — what a delivery's
    /// receipt is made of.
    #[test]
    fn a_split_scales_a_composition_to_any_total_exactly() {
        let pot = mix(&[(FLESH, 1.0), (DRY, 2.0)]);
        let receipt = pot.split(Scalar::from_f32(0.9));
        assert_eq!(receipt.total(), Scalar::from_f32(0.9));
        assert!((receipt.get(DRY).to_f32() - 0.6).abs() < 1e-5);
    }

    #[test]
    fn weights_that_name_nothing_land_in_the_fallback() {
        let landed = FoodMix::from_weights(Scalar::from_f32(4.0), [(FLESH, 0.0)], DRY);
        assert_eq!(landed, mix(&[(DRY, 4.0)]));
    }

    /// The larder total still reads through `get(FOOD)`, and still publishes as one row.
    #[test]
    fn the_larder_total_reads_and_iterates_as_one_food_row() {
        let mut store = LocalStore::new();
        store.add_food_mix(&mix(&[(FLESH, 1.5), (DRY, 2.5)]));
        store.add(FODDER, Scalar::from_f32(1.0));
        assert_eq!(store.get(FOOD), Scalar::from_f32(4.0));
        let rows: Vec<(&str, Scalar)> = store.iter().collect();
        assert_eq!(
            rows,
            vec![
                (FODDER, Scalar::from_f32(1.0)),
                (FOOD, Scalar::from_f32(4.0))
            ]
        );
    }

    /// ⛔ **The generic writes refuse food** — a site that forgot what kind of food it moves fails
    /// loudly instead of making classless food.
    #[test]
    #[should_panic(expected = "moves by keeping class")]
    fn a_generic_food_write_is_refused() {
        LocalStore::new().add(FOOD, Scalar::from_f32(1.0));
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::ladder_ids::shipped;

    /// **A COMMITMENT PRUNES THE SELECTION AND NAMES THE NEW CROP** — the repair that keeps a crew
    /// from asking for plants its own `Cultivate`/`Sow` displaced, which is a zero selected share
    /// and therefore `+0.00` in **every** account at once.
    ///
    /// **It prunes; it does not overwrite.** The fishery a `planted` basket keeps standing is not
    /// re-ticked for a player who unticked it, and the food plant that survives the reweight stays
    /// named.
    #[test]
    fn a_commitment_prunes_the_stale_names_and_adds_the_crop() {
        let standing = ["emmer", "kelp"];
        let stands = |species: &str| standing.contains(&species);

        let selection = TakeSelection::from_keys(["emmer", "cotton"]);
        let pruned = selection.pruned_for_commitment(stands, "emmer");
        assert_eq!(
            pruned.keys().collect::<Vec<_>>(),
            vec!["emmer"],
            "cotton is gone from the ground, so it goes from the selection"
        );

        let with_new_crop =
            TakeSelection::from_keys(["kelp"]).pruned_for_commitment(stands, "emmer");
        assert_eq!(
            with_new_crop.keys().collect::<Vec<_>>(),
            vec!["emmer", "kelp"],
            "the crop joins what the crew already carries; the fishery is not un-ticked for them"
        );
    }

    /// **THE BARE NARROWING, WHICH IS THE ONE THE COMMAND RUNS** — no crop to add, because
    /// `assign_labor` is not a commitment: it restates a selection the ground has already moved
    /// under. Its three answers are the three cases the command boundary has to get right.
    #[test]
    fn a_bare_prune_keeps_what_stands_and_falls_back_to_everything() {
        let standing = ["emmer", "kelp"];
        let stands = |species: &str| standing.contains(&species);

        assert_eq!(
            TakeSelection::from_keys(["emmer", "cotton"])
                .pruned_to(stands)
                .keys()
                .collect::<Vec<_>>(),
            vec!["emmer"],
            "a partly-stale selection keeps the names that still stand"
        );
        assert_eq!(
            TakeSelection::from_keys(["emmer", "kelp"])
                .pruned_to(stands)
                .keys()
                .collect::<Vec<_>>(),
            vec!["emmer", "kelp"],
            "a selection the ground still offers is returned untouched"
        );
        assert!(
            TakeSelection::from_keys(["cotton", "flax"])
                .pruned_to(stands)
                .is_everything(),
            "a wholly stale selection falls back to the whole basket — a selection of nothing is a \
             take of nothing, which is the silent `+0.00` this prune exists to end"
        );
        assert!(
            TakeSelection::EVERYTHING.pruned_to(stands).is_everything(),
            "the whole basket prunes to itself; it names no plant that could go stale"
        );
    }

    /// **NOTHING SURVIVING THE PRUNE FALLS BACK TO THE WHOLE BASKET**, not to the crop alone: the
    /// player's stated preference is entirely gone, and narrowing it for them out of the commitment
    /// is a decision this seam has no standing to make. And the whole basket prunes to itself — it
    /// names no plant to go stale.
    #[test]
    fn a_selection_with_nothing_left_standing_falls_back_to_the_whole_basket() {
        let stands = |species: &str| species == "emmer";

        let stranded =
            TakeSelection::from_keys(["cotton", "flax"]).pruned_for_commitment(stands, "emmer");
        assert!(
            stranded.is_everything(),
            "a selection with nothing left standing opens back up to the whole basket"
        );

        assert!(TakeSelection::EVERYTHING
            .pruned_for_commitment(stands, "emmer")
            .is_everything());
    }

    /// **The ⚠ predicate is the food peak, stated over the whole legal range** rather than at the
    /// four floors the retired stance axis could reach: a crew that stops at or above the peak
    /// cannot be overdrawing, and one that draws below it always is.
    ///
    /// Its former twin `floor_teaches` was **deleted** with the step it stated: the harvest floor
    /// made learning a *rate* (`intensification::learn_multiplier`), so "does this teach" is no
    /// longer a predicate anyone can ask.
    #[test]
    fn overdrawing_is_exactly_drawing_below_the_food_peak() {
        let peak = crate::fauna::MSY_BIOMASS_FRACTION;
        // The whole legal range at a fine step, plus the boundary itself — the value at which the
        // predicate changes hands, and therefore the only place an off-by-one can hide.
        let mut floors: Vec<f32> = (0..=100).map(|step| step as f32 / 100.0).collect();
        floors.push(DEFAULT_ESCAPEMENT_FLOOR);
        for floor in floors {
            assert_eq!(
                floor_overdraws(floor),
                floor < peak,
                "floor {floor}: the ⚠ is exactly 'below the food peak'"
            );
        }
        assert!(
            !floor_overdraws(DEFAULT_ESCAPEMENT_FLOOR),
            "the default floor is the food peak, so a fresh assignment carries no ⚠"
        );
        assert!(
            floor_overdraws(STRIP_IT_BARE) && !floor_overdraws(1.0),
            "stripping overdraws, leaving it all does not"
        );
    }

    /// *"Take everything"* — the floor-`0` end of the dial, named because `0.0` as a bare argument
    /// reads as an absent value rather than as the deliberate instruction it is.
    const STRIP_IT_BARE: f32 = 0.0;

    /// **The ⚠ boundary is closed above, open below** — pinned at the value itself rather than at a
    /// handful of sample floors, because `>=` versus `>` there is the difference between the default
    /// assignment carrying a warning and not.
    ///
    /// (`the_earn_step_falls_exactly_on_the_food_peak` was deleted with `floor_teaches`: there is no
    /// step left to fall anywhere. Learning is now continuous in the floor — see
    /// `intensification::learn_multiplier`.)
    #[test]
    fn the_overdraw_boundary_falls_exactly_on_the_food_peak() {
        let peak = crate::fauna::MSY_BIOMASS_FRACTION;
        assert!(
            !floor_overdraws(peak),
            "AT the peak is not an overdraw — a take there is exactly the regrowth"
        );
        assert!(
            floor_overdraws(peak - f32::EPSILON),
            "a hair below it is — the boundary is closed above, open below"
        );
        assert!(
            !floor_overdraws(1.0),
            "and no floor above the peak overdraws: under-harvest is restraint too"
        );
    }

    /// **THE ABILITY CONJUNCT, at its three interesting points.** The ⚠ needs both halves, so the
    /// same below-peak floor answers differently for a crew that can make the descent and one that
    /// cannot — and a floor at or above the peak stays dark at any crew size whatever.
    #[test]
    fn the_overdraw_needs_the_crew_to_reach_the_floor_as_well_as_the_dial() {
        /// The biggest one-turn regrowth standing between a fixture's floor and its stock.
        const PEAK_REGROWTH: f32 = 10.0;
        let below_peak = crate::fauna::MSY_BIOMASS_FRACTION - 0.1;

        assert!(
            take_overdraws(below_peak, PEAK_REGROWTH + 1.0, PEAK_REGROWTH),
            "a crew that out-takes the regrowth it has to cross reaches the floor — the ⚠"
        );
        assert!(
            !take_overdraws(below_peak, PEAK_REGROWTH - 1.0, PEAK_REGROWTH),
            "one that does not settles above the floor and overdraws nothing"
        );
        assert!(
            !take_overdraws(
                crate::fauna::MSY_BIOMASS_FRACTION,
                PEAK_REGROWTH * 100.0,
                PEAK_REGROWTH
            ),
            "and no crew makes a take AT the peak an overdraw — the first harvest rationale"
        );
    }

    /// **A SOURCE NOBODY IS WORKING IS NEVER AN OVERDRAW, even one that is dying on its own.** Below
    /// its Allee threshold a herd's one-turn regrowth is *negative*, so an unfloored ability test
    /// would let an empty crew's `0.0` "out-take" the decline and warn about a herd it is not
    /// touching. The regrowth is floored at zero for exactly this.
    #[test]
    fn a_collapsing_source_no_one_works_carries_no_warning() {
        /// A herd past its Allee threshold, losing biomass every turn whether or not it is hunted.
        const DECLINING: f32 = -4.0;
        const NOBODY: f32 = 0.0;
        let below_peak = crate::fauna::MSY_BIOMASS_FRACTION - 0.1;

        assert!(
            !take_overdraws(below_peak, NOBODY, DECLINING),
            "an unstaffed row draws nothing, so it overdraws nothing"
        );
        assert!(
            take_overdraws(below_peak, f32::EPSILON, DECLINING),
            "…while any real take does reach a floor the stock is already falling toward"
        );
    }

    /// **A floor is valid iff it is a finite fraction of `K`.** The command boundary rejects
    /// everything else rather than clamping (`docs/plan_harvest_floor.md` §4).
    #[test]
    fn only_a_finite_fraction_of_capacity_is_a_valid_floor() {
        for legal in [0.0_f32, 0.15, 0.5, 0.999, 1.0] {
            assert!(floor_is_valid(legal), "{legal} is a legal floor");
        }
        for illegal in [-0.01_f32, 1.01, f32::NAN, f32::INFINITY, f32::NEG_INFINITY] {
            assert!(!floor_is_valid(illegal), "{illegal} must be refused");
        }
    }

    /// A forage assignment on `tile` staffed with `take` gatherers — the **one** allocation a
    /// source row carries since the build left the tile (`docs/plan_standing_upkeep.md` §2.5).
    #[cfg(test)]
    fn staffed_forage(tile: bevy::math::UVec2, take: u32) -> LaborAssignment {
        LaborAssignment {
            party: None,
            muster_crew: 0,
            planned_crew: 0,
            scouting_range: 0,
            scouting_reach: 0,
            for_tribe: None,
            scouting_stretch: 1.0,
            max_workers: Some(take),
            staffing: Default::default(),
            target: LaborTarget::Forage {
                tile,
                floor: DEFAULT_ESCAPEMENT_FLOOR,
                species: None,
                take_species: TakeSelection::EVERYTHING,
            },
            workers: take,
            kit: None,
            priority: SourcePriority::default(),
        }
    }

    /// Two tiles the shedding-order fixtures work, named so an assertion says *which patch* rather
    /// than repeating a coordinate literal.
    const PATCH_A: bevy::math::UVec2 = bevy::math::UVec2::new(1, 1);
    const PATCH_B: bevy::math::UVec2 = bevy::math::UVec2::new(2, 2);
    /// A third patch, so the reported case's **two** unmarked forage rows can both stand beside a
    /// marked one.
    const PATCH_C: bevy::math::UVec2 = bevy::math::UVec2::new(3, 3);

    /// The quarry the reported case was on, named so an assertion says *which row* rather than
    /// repeating a string.
    const BOAR: &str = "Wild Boar";

    /// A hunt row on `herd` staffed with `take` and carrying the player's `priority` — the animal
    /// twin of [`ranked_forage`], and the shape the learning pass-over is decided on.
    #[cfg(test)]
    fn ranked_hunt(herd: &str, take: u32, priority: SourcePriority) -> LaborAssignment {
        LaborAssignment {
            party: None,
            muster_crew: 0,
            planned_crew: 0,
            scouting_range: 0,
            scouting_reach: 0,
            for_tribe: None,
            scouting_stretch: 1.0,
            max_workers: Some(take),
            staffing: Default::default(),
            target: LaborTarget::Hunt {
                fauna_id: herd.to_string(),
                floor: DEFAULT_ESCAPEMENT_FLOOR,
                move_with_herd: false,
            },
            workers: take,
            kit: None,
            priority,
        }
    }

    /// A row's facts with the lesson flag set — the one term step 5 orders on beyond the yield.
    #[cfg(test)]
    fn learning() -> SourceShedFacts {
        SourceShedFacts {
            accruing_knowledge: true,
            ..Default::default()
        }
    }

    /// A band-wide standing role staffed with `workers` — the row shape steps 1–4, 7, 8 and 11 name.
    #[cfg(test)]
    fn staffed_role(target: LaborTarget, workers: u32) -> LaborAssignment {
        LaborAssignment {
            party: None,
            muster_crew: 0,
            planned_crew: 0,
            scouting_range: 0,
            scouting_reach: 0,
            for_tribe: None,
            scouting_stretch: 1.0,
            max_workers: Some(workers),
            staffing: Default::default(),
            target,
            workers,
            kit: None,
            priority: SourcePriority::default(),
        }
    }

    /// A telemetry row whose only live field is the headline [`SourceYield::realized`] the *least
    /// productive* steps order on — everything else is the zero row, because nothing else is read.
    #[cfg(test)]
    fn realized(value: f32) -> SourceYield {
        SourceYield {
            realized: value,
            ..SourceYield::ZERO
        }
    }

    /// A build declared build naming `tile`, so a fixture can say *this row carries a declaration*.
    #[cfg(test)]
    fn queued_on(tile: bevy::math::UVec2) -> BuildDeclaration {
        BuildDeclaration {
            source: BuildSource::Patch(tile),
            declared: BuildJob::Climb(shipped::plant_tended()),
        }
    }

    /// A row's facts for an **improved site whose keeping needs `need` of its crew's hands** — the
    /// line steps 5 and 8 split a site row at (`docs/plan_site_crews.md` §2.6).
    #[cfg(test)]
    fn kept_site(need: f32) -> SourceShedFacts {
        SourceShedFacts {
            improved: true,
            keeping_need: need,
            ..Default::default()
        }
    }

    /// The **rows** `normalize` took hands off, in the order it first touched them — what a
    /// walk-down assertion is actually about.
    ///
    /// **It panics on a bench**, deliberately: every caller here is asserting a row order, and a
    /// bench silently dropped from the list would make a shed that hit the bench look like a shorter
    /// row walk. [`shed_subjects`] is what a bench assertion uses.
    #[cfg(test)]
    fn shed_targets(shed: &[ShedCrew]) -> Vec<LaborTarget> {
        shed.iter()
            .map(|entry| {
                entry
                    .subject
                    .row()
                    .cloned()
                    .expect("this fixture's shed is rows only — use `shed_subjects` for a bench")
            })
            .collect()
    }

    /// **SHEDDING ONE HAND TOUCHES ONLY THE ROW IT CAME OFF.** A staffed row is zeroed ahead of the
    /// shed (it is refilled after), so its rejoining walkers read as excess to any sweep over every
    /// source; the shed settles the shed row's walkers alone, and a staffed row's walk, with its
    /// cargo, survives a hand taken off a warrior.
    #[test]
    fn shedding_a_hand_leaves_a_staffed_rows_rejoining_walkers_alone() {
        const WALKERS: u32 = 2;
        const CARGO: f32 = 5.0;
        let mut staffed = staffed_forage(PATCH_A, 3);
        staffed.workers = NO_CREW_ON_THIS_ACTIVITY;
        let mut allocation = LaborAllocation {
            assignments: vec![staffed, staffed_role(LaborTarget::Warrior, 2)],
            ..Default::default()
        };
        allocation.homeward.push(crate::work_party::HomewardWalk {
            target: allocation.assignments[0].target.clone(),
            workers: WALKERS,
            turns_left: 3,
            walk_turns: 3,
            cargo: CARGO,
            aged: Default::default(),
            goods: Default::default(),
            rejoins_row: crate::work_party::WALKS_BACK_TO_ITS_ROW,
        });
        let shed = allocation.normalize(1, ShedFacts::default());
        assert_eq!(
            shed_targets(&shed),
            vec![LaborTarget::Warrior],
            "liveness: the warrior gave a hand"
        );
        assert_eq!(
            allocation.rejoining_to(&allocation.assignments[0].target.clone()),
            WALKERS,
            "the staffed row's walkers were not discarded by a hand taken off the warrior"
        );
        assert_eq!(allocation.homeward[0].cargo, CARGO, "...nor their cargo");
    }

    /// **STEP 3 — A ROAD KEEPER ABOVE THE DEMAND GIVES BEFORE ANY SOURCE THINS.** Nothing rots: the
    /// road bill is still met in full. Roadwork is the one keeping pool; a site's keeping hands sit
    /// in its own row (`docs/plan_site_crews.md` §2.6).
    #[test]
    fn a_spare_road_keeper_gives_before_a_source_thins() {
        let mut allocation = LaborAllocation {
            assignments: vec![
                staffed_forage(PATCH_A, 3),
                staffed_role(LaborTarget::Roadwork, 2),
            ],
            builds: vec![queued_on(PATCH_A)],
            ..Default::default()
        };
        let shed = allocation.normalize(
            4,
            ShedFacts {
                spare_roadwork_keepers: 1,
                ..Default::default()
            },
        );
        assert_eq!(shed_targets(&shed), vec![LaborTarget::Roadwork]);
        assert_eq!(
            allocation.workers_on(&staffed_forage(PATCH_A, 0).target),
            3,
            "no source thins while the road bill has slack in it"
        );
    }

    /// # ⛔ STEP 5 THINS ABOVE A SITE'S KEEPING LINE; STEP 8 CUTS INTO IT
    ///
    /// `docs/plan_site_crews.md` §2.6. A site crew keeps its site first, so its hands split at the
    /// keeping line: a hand **above** it is output, a hand **below** it is keeping. A shrinking band
    /// thins every hand above the line — on any row — before it takes one below it, and a Roadwork
    /// keeper below demand goes before a site's keeping hand.
    ///
    /// The Field needs 4.0 of its 5 hands; the poor patch beside it needs 1.5 of its 3. Step 5 takes
    /// the Field's fifth hand and the patch's third (`3 − 1 >= 1.5`), then finds nothing — the
    /// patch's next hand would leave 1, below its 1.5 — so step 8 reaches the road keeper first, and
    /// only then the **least productive** site's keeping hand.
    #[test]
    fn a_shrinking_band_thins_above_the_keeping_line_before_cutting_into_it() {
        let mut allocation = LaborAllocation {
            assignments: vec![
                staffed_forage(PATCH_A, 5),
                staffed_forage(PATCH_B, 3),
                staffed_role(LaborTarget::Roadwork, 1),
            ],
            last_yields: vec![realized(8.0), realized(1.0), SourceYield::ZERO],
            ..Default::default()
        };
        let facts = ShedFacts {
            sources: vec![kept_site(4.0), kept_site(1.5), SourceShedFacts::default()],
            ..Default::default()
        };
        let shed = allocation.normalize(5, facts);
        assert_eq!(
            allocation.workers_on(&staffed_forage(PATCH_A, 0).target),
            4,
            "the Field keeps every hand its keeping needs"
        );
        assert_eq!(
            allocation.workers_on(&staffed_forage(PATCH_B, 0).target),
            1,
            "the poor patch gave its hand above the line at step 5, then a keeping hand at step 8 — \
             after the road keeper"
        );
        assert_eq!(allocation.workers_on(&LaborTarget::Roadwork), 0);
        assert_eq!(
            shed_targets(&shed),
            vec![
                staffed_forage(PATCH_B, 0).target,
                staffed_forage(PATCH_A, 0).target,
                LaborTarget::Roadwork,
            ],
            "the patch and the Field each thin above their line, then the road keeper goes — and \
             the patch's keeping hand after it (one subject, reported once)"
        );
    }

    /// **A SITE HAND AT STEP 8 NEVER EMPTIES ITS ROW.** A kept Field down to its last hand is not a
    /// step-8 candidate: that hand is the row, and emptying an improved row is step 9's.
    #[test]
    fn a_keeping_hand_is_never_the_last_hand_of_its_row() {
        let mut allocation = LaborAllocation {
            assignments: vec![staffed_forage(PATCH_A, 1), staffed_forage(PATCH_B, 2)],
            last_yields: vec![realized(8.0), realized(1.0)],
            ..Default::default()
        };
        let shed = allocation.normalize(
            2,
            ShedFacts {
                sources: vec![kept_site(4.0), kept_site(4.0)],
                ..Default::default()
            },
        );
        assert_eq!(shed_targets(&shed), vec![staffed_forage(PATCH_B, 0).target]);
        assert_eq!(
            allocation.assignments.len(),
            2,
            "step 8 thinned the two-hand site; the one-hand Field keeps its row"
        );
    }

    /// **STEP 5 — THE LEAST PRODUCTIVE CREW THINS, PER WORKER**, and a source still accruing
    /// knowledge is passed over while another candidate exists. Output falls; nothing ends.
    ///
    /// The thin patch is staffed **larger** than the rich one, so a rule that ordered on the row's
    /// whole yield — or on its head count — would pick the other row.
    #[test]
    fn the_least_productive_crew_per_worker_thins_and_a_learning_source_is_passed_over() {
        let allocation = LaborAllocation {
            assignments: vec![staffed_forage(PATCH_A, 4), staffed_forage(PATCH_B, 2)],
            // 12 ÷ 4 = 3.0 a head on A, 8 ÷ 2 = 4.0 a head on B: A is the thinner ground per hand
            // while being the larger crew and the larger total.
            last_yields: vec![realized(12.0), realized(8.0)],
            ..Default::default()
        };

        let mut plain = allocation.clone();
        assert_eq!(
            shed_targets(&plain.normalize(5, ShedFacts::default())),
            vec![staffed_forage(PATCH_A, 0).target],
            "least yield PER WORKER is the key, not the biggest crew or the biggest total"
        );
        assert_eq!(plain.assignments[0].workers, 3, "and it only thinned");

        let mut learning = allocation;
        assert_eq!(
            shed_targets(&learning.normalize(
                5,
                ShedFacts {
                    sources: vec![
                        SourceShedFacts {
                            accruing_knowledge: true,
                            ..Default::default()
                        },
                        SourceShedFacts::default(),
                    ],
                    ..Default::default()
                }
            )),
            vec![staffed_forage(PATCH_B, 0).target],
            "a source part-way to a rung is skipped while another candidate can give instead"
        );
    }

    /// A forage row on `tile` staffed with `take` gatherers and carrying the player's `priority` —
    /// the shape the rank fixtures below need, and the only difference from [`staffed_forage`].
    #[cfg(test)]
    fn ranked_forage(
        tile: bevy::math::UVec2,
        take: u32,
        priority: SourcePriority,
    ) -> LaborAssignment {
        LaborAssignment {
            party: None,
            muster_crew: 0,
            planned_crew: 0,
            scouting_range: 0,
            scouting_reach: 0,
            for_tribe: None,
            scouting_stretch: 1.0,
            max_workers: None,
            staffing: Default::default(),
            priority,
            ..staffed_forage(tile, take)
        }
    }

    /// **THE RANK DECIDES *WHICH* ROW GIVES, AND IT SITS ABOVE THE YIELD** — driven through
    /// `normalize`, not through the comparator, because a rank nothing consults would still satisfy a
    /// comparator test (`docs/plan_standing_upkeep.md` §4.9 item 9b).
    ///
    /// Both rows are step-5 candidates (two hands each, neither learning), and A out-yields B four to
    /// one per head — so the shipped two-level order picks **B** every time and the marks below are
    /// each strictly against it.
    #[test]
    fn the_marked_row_is_the_one_a_shrunk_band_thins() {
        let fixture = || LaborAllocation {
            assignments: vec![staffed_forage(PATCH_A, 2), staffed_forage(PATCH_B, 2)],
            // 8 ÷ 2 = 4.0 a head on A against 2 ÷ 2 = 1.0 on B: B is the natural giver.
            last_yields: vec![realized(8.0), realized(2.0)],
            ..Default::default()
        };

        // The control — every row at the default, which is where almost every row sits. The outer
        // level is constant, so this is the answer the two-level order gave before the rank existed.
        let mut unmarked = fixture();
        assert_eq!(
            shed_targets(&unmarked.normalize(3, ShedFacts::default())),
            vec![staffed_forage(PATCH_B, 0).target],
            "with nothing marked the poorer row per head still gives, exactly as before"
        );

        // A `Low` on the RICH row drags it under the poor one: the rank is above the yield, not
        // blended with it.
        let mut rich_row_marked_low = fixture();
        rich_row_marked_low.assignments[0].priority = SourcePriority::Low;
        assert_eq!(
            shed_targets(&rich_row_marked_low.normalize(3, ShedFacts::default())),
            vec![staffed_forage(PATCH_A, 0).target],
            "the row the player marked Low gives, though it is the better ground per hand"
        );

        // …and the mirror: a `High` on the POOR row lifts it above the rich one, so the rich row
        // gives instead. The two together are the flip — each answer is the opposite of the control.
        let mut poor_row_marked_high = fixture();
        poor_row_marked_high.assignments[1].priority = SourcePriority::High;
        assert_eq!(
            shed_targets(&poor_row_marked_high.normalize(3, ShedFacts::default())),
            vec![staffed_forage(PATCH_A, 0).target],
            "a High mark holds the poor row and sends the hand off the rich one instead"
        );
    }

    /// **AND THE ANSWER DOES NOT MOVE WHEN THE VECTOR DOES.** The same two rows, the same marks, the
    /// order of `assignments` reversed — the rank is a property of the row, so the row that gives is
    /// the same one.
    #[test]
    fn the_marked_row_gives_whatever_order_the_vector_is_in() {
        let mut forward = LaborAllocation {
            assignments: vec![
                ranked_forage(PATCH_A, 2, SourcePriority::Low),
                staffed_forage(PATCH_B, 2),
            ],
            last_yields: vec![realized(8.0), realized(2.0)],
            ..Default::default()
        };
        let mut reversed = LaborAllocation {
            assignments: vec![
                staffed_forage(PATCH_B, 2),
                ranked_forage(PATCH_A, 2, SourcePriority::Low),
            ],
            last_yields: vec![realized(2.0), realized(8.0)],
            ..Default::default()
        };
        let marked = vec![staffed_forage(PATCH_A, 0).target];
        assert_eq!(
            shed_targets(&forward.normalize(3, ShedFacts::default())),
            marked,
            "the marked row gives when it sits first"
        );
        assert_eq!(
            shed_targets(&reversed.normalize(3, ShedFacts::default())),
            marked,
            "…and when it sits last — the mark is a property of the row, not of the vector"
        );
    }

    /// **THE REPORTED CASE: A `Low` MARK ON A LEARNING ROW DID NOTHING** — the player's band, its
    /// four rows and its numbers (`docs/plan_standing_upkeep.md` §4.9 item 9b).
    ///
    /// Three Forage rows (one `High`, two unmarked) and a **`Low`-marked Wild Boar hunt with five
    /// hands** that was still accruing knowledge. The band ran short, the two unmarked Forage rows
    /// were thinned `2 → 1` each, and **the row the player had explicitly given up kept every hand**.
    ///
    /// The cause was not the comparator: step 5 wrapped it in an eligibility **filter**, so a
    /// learning row was struck from the candidate set before the rank was ever read. The hunt also
    /// carried the lowest yield per worker on the board (`0.054` a head against `0.15`–`0.165`), so
    /// the filter was protecting the least productive row *and* silencing the one thing the player
    /// had said about it.
    #[test]
    fn a_low_marked_learning_row_gives_before_the_unmarked_rows_beside_it() {
        /// The reported per-row food, a head: `0.165`, `0.150`, `0.160` on the Forage rows against
        /// `0.054` on the hunt's five hands.
        const HIGH_PATCH: f32 = 0.33;
        const LEANER_PATCH: f32 = 0.30;
        const RICHER_PATCH: f32 = 0.32;
        const THE_HUNT: f32 = 0.27;
        /// The hunt's crew, and the hands it must give: `5 → 2` leaves it exactly at the smallest
        /// thinnable crew, so every one of the three is still a step-5 choice rather than the walk
        /// running out of room.
        const HUNTERS: u32 = 5;
        const HANDS_LOST: u32 = 3;

        let mut allocation = LaborAllocation {
            assignments: vec![
                ranked_forage(PATCH_A, 2, SourcePriority::High),
                staffed_forage(PATCH_B, 2),
                staffed_forage(PATCH_C, 2),
                ranked_hunt(BOAR, HUNTERS, SourcePriority::Low),
            ],
            last_yields: vec![
                realized(HIGH_PATCH),
                realized(LEANER_PATCH),
                realized(RICHER_PATCH),
                realized(THE_HUNT),
            ],
            ..Default::default()
        };
        let staffed = allocation.assigned_total();
        let shed = allocation.normalize(
            staffed - HANDS_LOST,
            ShedFacts {
                // Only the hunt is learning — which is what made it ineligible, and what the rank
                // must now outrank.
                sources: vec![
                    SourceShedFacts::default(),
                    SourceShedFacts::default(),
                    SourceShedFacts::default(),
                    learning(),
                ],
                ..Default::default()
            },
        );

        assert_eq!(
            shed_targets(&shed),
            vec![ranked_hunt(BOAR, 0, SourcePriority::Low).target],
            "every hand comes off the row the player marked Low, and off nothing else"
        );
        assert_eq!(
            shed.first()
                .map(|entry| (entry.lost, entry.remaining))
                .expect("the walk shed something"),
            (HANDS_LOST, HUNTERS - HANDS_LOST),
            "…all three of them, reported as one loss on one row"
        );
        for (index, patch) in [PATCH_A, PATCH_B, PATCH_C].into_iter().enumerate() {
            assert_eq!(
                allocation.assignments[index].workers, 2,
                "the Forage row at {patch:?} keeps its crew — the reported defect was these being \
                 thinned while the marked row stood"
            );
        }
    }

    /// **AT EQUAL PRIORITY THE LEARNER IS STILL PASSED OVER, EXACTLY AS THE FILTER DID.** The skip
    /// moved from a filter above the comparator to a level inside it, and for an unmarked band that
    /// is a pure refactor — which is the claim this pins rather than assumes.
    ///
    /// The learning row is also the **poorer** one per head, so the yield level would choose it and
    /// only the lesson level can save it.
    #[test]
    fn at_equal_priority_a_learning_row_is_passed_over_for_one_that_is_not() {
        let mut allocation = LaborAllocation {
            assignments: vec![staffed_forage(PATCH_A, 2), staffed_forage(PATCH_B, 2)],
            // 2 ÷ 2 = 1.0 a head on A against 8 ÷ 2 = 4.0 on B: A is the natural giver.
            last_yields: vec![realized(2.0), realized(8.0)],
            ..Default::default()
        };
        let shed = allocation.normalize(
            3,
            ShedFacts {
                sources: vec![learning(), SourceShedFacts::default()],
                ..Default::default()
            },
        );
        assert_eq!(
            shed_targets(&shed),
            vec![staffed_forage(PATCH_B, 0).target],
            "the lesson outranks the yield, so the richer non-learning row gives instead"
        );
    }

    /// **WHEN EVERY THINNABLE ROW IS LEARNING, ONE STILL GIVES** — the case the retired `or_else`
    /// fallback existed for, and the reason a comparator LEVEL can replace a filter outright: a
    /// level that is constant across the candidates simply falls through to the next one, where a
    /// filter that excluded them all returned nothing at all.
    ///
    /// **TWO hands are shed, not one, and that is what makes the assertion an assertion.** Step 6
    /// takes a single hand exactly as step 5 does, so on one hand the two paths are indistinguishable
    /// — a row of two ends up a row of one either way. Over two hands they diverge: the level thins
    /// **each** row once and leaves both standing, while a filter that excluded every candidate
    /// skips step 5 entirely and step 6 takes the same row twice, dropping it.
    #[test]
    fn every_thinnable_row_learning_still_yields_a_hand() {
        let mut allocation = LaborAllocation {
            assignments: vec![staffed_forage(PATCH_A, 2), staffed_forage(PATCH_B, 2)],
            last_yields: vec![realized(2.0), realized(8.0)],
            ..Default::default()
        };
        let shed = allocation.normalize(
            2,
            ShedFacts {
                sources: vec![learning(), learning()],
                ..Default::default()
            },
        );
        assert_eq!(
            shed_targets(&shed),
            vec![
                staffed_forage(PATCH_A, 0).target,
                staffed_forage(PATCH_B, 0).target
            ],
            "with the lesson level constant the order falls through to the yield: the poorer ground \
             per head gives first, then the only row still thinnable"
        );
        assert!(
            shed.iter().all(|entry| entry.remaining == 1),
            "both were THINNED — step 6 would have taken the same row twice and dropped it: {shed:?}"
        );
        assert_eq!(
            allocation.assignments.len(),
            2,
            "…so both rows are still standing"
        );
    }

    /// **A `High` MARK DOES NOT DRAG A LEARNER INTO THE FIRING LINE** — the mark and the skip
    /// pointing the same way rather than fighting.
    ///
    /// Both rows are `High`, so the rank level is constant and the lesson level decides. The learner
    /// is **ten times the poorer** per head, so only the lesson can explain the richer row giving.
    #[test]
    fn a_high_marked_learner_is_still_passed_over() {
        let mut allocation = LaborAllocation {
            assignments: vec![
                ranked_forage(PATCH_A, 2, SourcePriority::High),
                ranked_forage(PATCH_B, 2, SourcePriority::High),
            ],
            last_yields: vec![realized(0.1), realized(1.0)],
            ..Default::default()
        };
        let shed = allocation.normalize(
            3,
            ShedFacts {
                sources: vec![learning(), SourceShedFacts::default()],
                ..Default::default()
            },
        );
        assert_eq!(
            shed_targets(&shed),
            vec![ranked_forage(PATCH_B, 0, SourcePriority::High).target],
            "the learner is spared even marked High, and the richer row beside it gives"
        );
    }

    /// ⛔ **THE LESSON LEVEL IS STEP 5's ALONE, AND MUST NOT LEAK INTO THE STEPS THAT EMPTY A ROW.**
    ///
    /// Steps 6, 9 and 10 have never carried a knowledge term: by the time the walk reaches them the
    /// question is *which row ends*, and a lesson is not a reason to end a different one. Here two
    /// one-hand rows are below the smallest thinnable crew, so step 5 has no candidate at all and
    /// **step 6** chooses — on yield alone, learner or not.
    #[test]
    fn the_lesson_level_does_not_reach_the_steps_that_empty_a_row() {
        let mut allocation = LaborAllocation {
            assignments: vec![staffed_forage(PATCH_A, 1), staffed_forage(PATCH_B, 1)],
            // A is the poorer per head AND the learner: if the lesson level leaked down here, B
            // would give instead.
            last_yields: vec![realized(1.0), realized(9.0)],
            ..Default::default()
        };
        let shed = allocation.normalize(
            1,
            ShedFacts {
                sources: vec![learning(), SourceShedFacts::default()],
                ..Default::default()
            },
        );
        assert_eq!(
            shed_targets(&shed),
            vec![staffed_forage(PATCH_A, 0).target],
            "step 6 empties the least productive row whether or not it is still teaching something"
        );
        assert_eq!(
            allocation.assignments.len(),
            1,
            "…and it really was emptied, which is what makes this step 6 rather than step 5"
        );
    }

    /// **THE RANK ORDERS WITHIN A STEP AND NEVER ACROSS ONE** — the design, pinned so it cannot be
    /// "fixed" into a second walk beside [`ShedStep`]'s eleven.
    ///
    /// An unimproved row marked `High` is still emptied at **step 6**, before the improved row
    /// marked `Normal` is so much as a candidate at **step 9**. Neither row can thin (one hand each),
    /// so step 6 is the first step with anything to give.
    #[test]
    fn a_high_mark_does_not_lift_a_row_out_of_the_step_it_belongs_to() {
        let mut allocation = LaborAllocation {
            assignments: vec![
                ranked_forage(PATCH_A, 1, SourcePriority::High),
                staffed_forage(PATCH_B, 1),
            ],
            // The marked row is also the RICHER one, so nothing but the step order can explain it
            // giving.
            last_yields: vec![realized(9.0), realized(1.0)],
            ..Default::default()
        };
        let shed = allocation.normalize(
            1,
            ShedFacts {
                sources: vec![
                    SourceShedFacts::default(),
                    SourceShedFacts {
                        improved: true,
                        ..Default::default()
                    },
                ],
                ..Default::default()
            },
        );
        assert_eq!(
            shed_targets(&shed),
            vec![staffed_forage(PATCH_A, 0).target],
            "step 6 empties the unimproved row even marked High — a rank is a level inside a step, \
             never a way out of it"
        );
        assert_eq!(
            allocation.assignments.len(),
            1,
            "and the improved row it was ranked against is untouched"
        );
    }

    /// **THE LAST HAND STILL COMES OFF THE LAST ROW.** A rank orders candidates; it never makes one
    /// ineligible, so a band reduced to nothing cannot be held back by a `High` mark.
    #[test]
    fn a_high_mark_does_not_save_the_bands_last_row() {
        let mut allocation = LaborAllocation {
            assignments: vec![ranked_forage(PATCH_A, 1, SourcePriority::High)],
            last_yields: vec![realized(5.0)],
            ..Default::default()
        };
        assert_eq!(
            shed_targets(&allocation.normalize(0, ShedFacts::default())),
            vec![staffed_forage(PATCH_A, 0).target],
            "the terminal step takes the last worker off the last row whatever it is marked"
        );
        assert!(allocation.assignments.is_empty());
    }

    /// **THE MARK SURVIVES AN EDIT TO THE ROW**, which is the whole reason it is a stated value and
    /// not a list position: [`LaborAllocation::set_assignment`] removes the edited row and re-pushes
    /// it at the **end**, so a rank derived from an index would be reset by the very `−`/`+` that
    /// triggered the edit.
    #[test]
    fn a_stepper_press_does_not_clear_the_rank_it_moves_to_the_back() {
        let mut allocation = LaborAllocation {
            assignments: vec![staffed_forage(PATCH_A, 2), staffed_forage(PATCH_B, 2)],
            last_yields: vec![realized(8.0), realized(2.0)],
            ..Default::default()
        };
        let marked = staffed_forage(PATCH_A, 0).target;
        assert!(allocation.set_source_priority(&marked, SourcePriority::Low));

        // The `−` the player presses next: same source, one fewer hand.
        allocation.set_assignment(marked.clone(), 1, 4, None);

        let index = allocation
            .assignments
            .iter()
            .position(|row| row.target.same_source(&marked))
            .expect("the edited row is still held");
        assert_eq!(
            index,
            allocation.assignments.len() - 1,
            "the edit really did re-push the row to the end — a positional rank would have moved"
        );
        assert_eq!(
            allocation.assignments[index].priority,
            SourcePriority::Low,
            "and the mark came with it"
        );
        assert_eq!(allocation.assignments[index].workers, 1, "the edit applied");
    }

    /// **THE RANK IS INTENT, SO IT IS INSIDE EQUALITY** — unlike `last_yields`, which is derived
    /// telemetry and deliberately outside it. Two allocations differing only in a mark are two
    /// different orders, and a rollback record or a no-op guard that could not tell them apart would
    /// report *nothing changed* on the one input the scarcity handlers read.
    #[test]
    fn two_allocations_differing_only_in_a_mark_are_not_equal() {
        let plain = LaborAllocation {
            assignments: vec![staffed_forage(PATCH_A, 2)],
            last_yields: vec![realized(8.0)],
            ..Default::default()
        };
        let mut marked = plain.clone();
        marked.assignments[0].priority = SourcePriority::High;
        assert_ne!(plain, marked, "a mark is part of an allocation's identity");

        let mut telemetry_only = plain.clone();
        telemetry_only.last_yields = vec![realized(1.0)];
        assert_eq!(
            plain, telemetry_only,
            "…while the derived telemetry beside it still is not"
        );
    }

    /// **THINNING BEATS EMPTYING, AND THAT IS THE SHARP LINE.** A band with a candidate at step 5 and
    /// a candidate at step 6 thins the productive crew rather than ending the poor row — because a
    /// row that ends takes its improvement, its declared build and its holding with it, where a thinned
    /// crew loses only this turn's output.
    #[test]
    fn a_band_with_both_a_thin_and_an_empty_available_thins() {
        let mut allocation = LaborAllocation {
            assignments: vec![staffed_forage(PATCH_A, 2), staffed_forage(PATCH_B, 1)],
            // B is far poorer per head and carries nothing — the perfect step-6 candidate.
            last_yields: vec![realized(20.0), realized(1.0)],
            ..Default::default()
        };
        assert_eq!(
            shed_targets(&allocation.normalize(2, ShedFacts::default())),
            vec![staffed_forage(PATCH_A, 0).target],
            "the rich crew thins rather than the poor row ending"
        );
        assert_eq!(
            allocation.assignments.len(),
            2,
            "both rows are still standing, which is the whole point of the line"
        );
    }

    /// **STEP 8 BEFORE STEP 9 — RATHER LET AN IMPROVEMENT ROT THAN LEAVE IT WITH NO CREW.** Rot is
    /// gradual and recoverable; an improved source with no take crew still owes its upkeep and now
    /// pays nothing.
    #[test]
    fn a_keeper_the_bill_needs_gives_before_an_improved_row_is_emptied() {
        let mut allocation = LaborAllocation {
            assignments: vec![
                staffed_forage(PATCH_A, 1),
                staffed_role(LaborTarget::Roadwork, 1),
            ],
            last_yields: vec![realized(3.0), SourceYield::ZERO],
            ..Default::default()
        };
        let shed = allocation.normalize(
            1,
            ShedFacts {
                sources: vec![
                    SourceShedFacts {
                        improved: true,
                        ..Default::default()
                    },
                    SourceShedFacts::default(),
                ],
                // The bill needs every keeper it has, so step 3 finds nothing.
                ..Default::default()
            },
        );
        assert_eq!(shed_targets(&shed), vec![LaborTarget::Roadwork]);
        assert_eq!(
            allocation.assignments.len(),
            1,
            "the Field keeps its crew and the road starts to rot instead"
        );
    }

    /// **STEPS 9 → 10 — A DECLARATION IS THE LAST THING A SOURCE ROW LOSES.** A declared build
    /// requires a row, so emptying a declared row drops the declaration with it.
    #[test]
    fn an_improved_row_ends_before_a_declared_one() {
        let mut allocation = LaborAllocation {
            assignments: vec![staffed_forage(PATCH_A, 1), staffed_forage(PATCH_B, 1)],
            builds: vec![queued_on(PATCH_B)],
            last_yields: vec![realized(9.0), realized(1.0)],
            ..Default::default()
        };
        let facts = ShedFacts {
            sources: vec![SourceShedFacts {
                improved: true,
                ..Default::default()
            }],
            ..Default::default()
        };
        let shed = allocation.normalize(0, facts);
        assert_eq!(
            shed_targets(&shed),
            vec![
                staffed_forage(PATCH_A, 0).target,
                staffed_forage(PATCH_B, 0).target,
            ],
            "the undeclared improvement ends first even though it is the RICHER row, then the \
             declaration goes with its row"
        );
        assert!(allocation.assignments.is_empty());
    }

    /// **A BAND WITH CANDIDATES AT SEVERAL STEPS TAKES THE EARLIEST, EVERY TIME** — the walk read top
    /// to bottom, in one assertion.
    #[test]
    fn the_walk_takes_the_earliest_step_that_answers() {
        let mut allocation = LaborAllocation {
            assignments: vec![
                staffed_forage(PATCH_A, 2),
                staffed_role(LaborTarget::Roadwork, 2),
            ],
            builds: vec![queued_on(PATCH_A)],
            last_yields: vec![realized(6.0); 2],
            ..Default::default()
        };
        assert_eq!(allocation.assigned_total(), 4);
        let shed = allocation.normalize(
            2,
            ShedFacts {
                spare_roadwork_keepers: 1,
                ..Default::default()
            },
        );
        assert_eq!(
            shed_targets(&shed),
            vec![LaborTarget::Roadwork, staffed_forage(PATCH_A, 0).target,],
            "steps 3 then 5 — and list position had nothing to do with any of it"
        );
    }

    /// **THE TERMINAL CASE** — one worker on one row, and the pool has gone. Take it; the row ends.
    #[test]
    fn a_band_down_to_one_hand_on_one_row_loses_that_row() {
        let mut allocation = LaborAllocation {
            assignments: vec![staffed_forage(PATCH_A, 1)],
            last_yields: vec![realized(4.0)],
            ..Default::default()
        };
        let shed = allocation.normalize(0, ShedFacts::default());
        assert_eq!(shed.len(), 1);
        assert!(!shed[0].row_survived(), "the row ends");
        assert!(allocation.assignments.is_empty());
        assert!(allocation.last_yields.is_empty());
    }

    /// # ⛔ THE ROW THE PLAYER JUST TOUCHED IS NOT THE FIRST THING SHED
    ///
    /// The reported case: a Field's tenders were raised `2 → 3`, an elder died that same turn, and
    /// the worker came straight back off the row the player had just chosen — because
    /// [`LaborAllocation::set_assignment`] re-pushes an edited row to the **tail** and `normalize`
    /// used to trim from the tail.
    ///
    /// The fixture reproduces the composition exactly: the raise moves the row to the end of
    /// `assignments`, the assign-time forecast seeds its telemetry the way the `assign_labor`
    /// command does, and then the band loses a worker. **This is the test that would have caught the
    /// original**, and it asserts on the raised row's own head count, which is the number the player
    /// watched move.
    #[test]
    fn the_row_the_player_just_raised_is_not_the_one_that_gives() {
        const BAND: u32 = 6;
        let mut allocation = LaborAllocation::default();
        allocation.set_assignment(staffed_forage(PATCH_A, 0).target, 4, BAND, None);
        allocation.set_source_yield(&staffed_forage(PATCH_A, 0).target, realized(4.0));
        // The player raises the second patch's crew, which re-pushes that row to the tail…
        allocation.set_assignment(staffed_forage(PATCH_B, 0).target, 2, BAND, None);
        allocation.set_source_yield(&staffed_forage(PATCH_B, 0).target, realized(20.0));
        assert_eq!(
            allocation.assignments.last().map(|row| row.workers),
            Some(2),
            "the edited row really is at the tail — the composition the defect needed"
        );

        // …and the band loses a worker that same turn.
        let shed = allocation.normalize(BAND - 1, ShedFacts::default());
        assert_eq!(
            allocation.workers_on(&staffed_forage(PATCH_B, 0).target),
            2,
            "the crew the player had just chosen is untouched"
        );
        assert_eq!(
            shed_targets(&shed),
            vec![staffed_forage(PATCH_A, 0).target],
            "the poorer ground gives instead, whatever order the rows are sitting in"
        );
    }

    /// **A KEEPING ROLE IS A ROW LIKE ANY OTHER** — it counts against the pool, `workers_on` reads
    /// its head count, and it is staffed through `set_assignment` like every other row
    /// (`docs/plan_standing_upkeep.md` §2.5). The hand-off that used to create it off-command is
    /// retired with §2.3's carry-over.
    #[test]
    fn a_maintenance_role_is_an_ordinary_row_the_pool_counts() {
        const BAND: u32 = 12;
        let mut allocation = LaborAllocation {
            assignments: vec![staffed_forage(bevy::math::UVec2::new(1, 1), 4)],
            ..Default::default()
        };
        assert_eq!(allocation.workers_on(&LaborTarget::Roadwork), 0);

        allocation.set_assignment(LaborTarget::Roadwork, 2, BAND, None);
        assert_eq!(allocation.workers_on(&LaborTarget::Roadwork), 2);
        assert_eq!(
            allocation.assigned_total(),
            6,
            "the keeping draws on the same finite band as the gathering"
        );

        // Re-stating the role replaces its head count — a role IS its head count.
        allocation.set_assignment(LaborTarget::Roadwork, 5, BAND, None);
        assert_eq!(allocation.workers_on(&LaborTarget::Roadwork), 5);

        // A second standing role is a separate row and never merges with it.
        allocation.set_assignment(LaborTarget::Scout, 1, BAND, None);
        assert_eq!(allocation.workers_on(&LaborTarget::Roadwork), 5);
        assert_eq!(allocation.workers_on(&LaborTarget::Scout), 1);
    }

    // **RETIRED: `restating_one_activitys_crew_only_needs_the_difference`** — it pinned
    // `idle_for`'s give-back, and both went with the per-source build crew
    // (`docs/plan_standing_upkeep.md` §2.5). A verb states no crew, so there is no per-source number
    // to restate and no "which of this row's crews am I overwriting" question to answer.
    // `set_assignment`'s own headroom test is the whole enforcement now, and
    // `a_maintenance_role_is_an_ordinary_row_the_pool_counts` above pins it for a role.

    /// **Kind-exclusivity, pinned.** Every verb the ladder defines builds on a source kind, and the
    /// kind is the *branch's* declaration read from the ladder - never a per-verb match.
    #[test]
    fn every_verb_is_legal_on_exactly_one_source_kind() {
        let ladder = crate::intensification::LadderConfig::builtin();
        let verbs: Vec<VerbId> = ladder
            .rungs
            .iter()
            .filter_map(crate::intensification::RungDef::verb_id)
            .collect();
        assert!(!verbs.is_empty(), "the shipped ladder defines build verbs");
        for verb in verbs {
            assert!(
                ladder.verb_source_kind(verb).is_some(),
                "{verb} is a rung-transition verb - the ladder must say what it builds on"
            );
        }
    }

    #[test]
    fn workers_on_counts_scout_headcount() {
        let mut allocation = LaborAllocation::default();
        // No Scout assignment → zero scouts.
        assert_eq!(allocation.workers_on(&LaborTarget::Scout), 0);

        let available = 10;
        allocation.set_assignment(LaborTarget::Scout, 3, available, None);
        allocation.set_assignment(LaborTarget::Warrior, 2, available, None);
        // Only the Scout assignment is counted (Warrior is a different singleton source).
        assert_eq!(allocation.workers_on(&LaborTarget::Scout), 3);
        assert_eq!(allocation.workers_on(&LaborTarget::Warrior), 2);
    }

    /// A Forage policy change on the **same tile** is the same source (§0-iii, parity with the Hunt
    /// arm's policy): re-assigning replaces rather than duplicating. A different tile is a different
    /// source regardless of policy.
    #[test]
    fn forage_same_source_ignores_policy_matches_tile() {
        let tile = UVec2::new(3, 4);
        let sustain = LaborTarget::Forage {
            tile,
            floor: DEFAULT_ESCAPEMENT_FLOOR,
            species: None,
            take_species: TakeSelection::EVERYTHING,
        };
        let deplete = LaborTarget::Forage {
            tile,
            floor: 0.15,
            species: None,
            take_species: TakeSelection::EVERYTHING,
        };
        let other_tile = LaborTarget::Forage {
            tile: UVec2::new(5, 6),
            floor: DEFAULT_ESCAPEMENT_FLOOR,
            species: None,
            take_species: TakeSelection::EVERYTHING,
        };
        // Same tile, different FLOOR → same source (the floor is a mutable property).
        assert!(sustain.same_source(&deplete));
        // Different tile → different source even at the same floor.
        assert!(!sustain.same_source(&other_tile));

        // set_assignment on the same tile with a new floor replaces (no duplicate row) and updates
        // the stored floor.
        let mut allocation = LaborAllocation::default();
        allocation.set_assignment(sustain, 4, 10, None);
        allocation.set_assignment(deplete.clone(), 3, 10, None);
        assert_eq!(allocation.assignments.len(), 1, "a floor change replaces");
        assert_eq!(allocation.assignments[0].workers, 3);
        assert_eq!(allocation.assignments[0].target, deplete);
    }

    /// **A floor or crew edit leaves the DECLARED BUILD alone** (issue #442 §6, re-aimed by
    /// `docs/plan_standing_upkeep.md` §2.5) — and now does so **by construction**: the build lives
    /// in [`LaborAllocation::builds`] and `set_assignment` does not touch it at all, where it
    /// used to have to carry a field across a row it rebuilds.
    ///
    /// Unstaffing the take still leaves the band's *holding* standing, so the row is still there for
    /// the entry to require.
    #[test]
    fn a_floor_or_crew_edit_keeps_the_queued_build_in_flight() {
        let tile = UVec2::new(3, 4);
        let sustain = LaborTarget::Forage {
            tile,
            floor: DEFAULT_ESCAPEMENT_FLOOR,
            species: None,
            take_species: TakeSelection::EVERYTHING,
        };
        let source = BuildSource::Patch(tile);
        let mut allocation = LaborAllocation::default();
        allocation.set_assignment(sustain.clone(), 4, 10, None);
        assert!(allocation.declare_build(source.clone(), BuildJob::Climb(shipped::plant_tended())));

        // Re-staffing the same source: the declaration survives, and so does its place in the line.
        allocation.set_assignment(sustain.clone(), 2, 10, None);
        assert_eq!(allocation.assignments[0].workers, 2);
        assert_eq!(
            allocation.build_declaration(&source).map(|e| e.declared),
            Some(BuildJob::Climb(shipped::plant_tended())),
            "changing the crew must not abandon the build"
        );

        // Dragging the floor: likewise. A stripping floor beside a Cultivate build is legal (§2.1).
        let deplete = LaborTarget::Forage {
            tile,
            floor: 0.15,
            species: None,
            take_species: TakeSelection::EVERYTHING,
        };
        allocation.set_assignment(deplete.clone(), 2, 10, None);
        assert_eq!(allocation.assignments[0].target, deplete);
        assert!(allocation.has_build(&source));

        // Unstaffing the TAKE leaves the band's holding of the source standing — the row survives at
        // zero gatherers with the build still queued on it, which is what lets a finished rung stay
        // eligible for its web's keeping pool. Walking away from the build is `unqueue`.
        allocation.set_assignment(deplete.clone(), 0, 10, None);
        assert_eq!(allocation.assignments.len(), 1);
        assert_eq!(allocation.assignments[0].workers, 0);
        assert!(
            allocation.has_build(&source),
            "unstaffing the gatherers must not withdraw the declaration beside them"
        );

        // **RE-ISSUING A VERB KEEPS THE ENTRY'S PLACE**, and `unqueue` is the undo.
        assert!(allocation.declare_build(source.clone(), BuildJob::Climb(shipped::plant_farm())));
        assert!(allocation.has_build(&source));
        assert!(allocation.stop_build(&source));
        assert!(!allocation.has_build(&source));
    }

    /// A **role** is its head count, so `assign_labor … scout 0` really does remove the row — the
    /// half of the rule above that did not move. And a source the band never worked is not conjured
    /// into a zero row by an unassign.
    #[test]
    fn a_role_row_still_goes_at_zero_and_an_unworked_source_is_never_created() {
        let mut allocation = LaborAllocation::default();
        allocation.set_assignment(LaborTarget::Scout, 3, 10, None);
        allocation.set_assignment(LaborTarget::Scout, 0, 10, None);
        assert!(
            allocation.assignments.is_empty(),
            "a standing role IS its head count"
        );

        allocation.set_assignment(
            LaborTarget::Forage {
                tile: UVec2::new(9, 9),
                floor: DEFAULT_ESCAPEMENT_FLOOR,
                species: None,
                take_species: TakeSelection::EVERYTHING,
            },
            0,
            10,
            None,
        );
        assert!(
            allocation.assignments.is_empty(),
            "unassigning ground nobody worked says nothing"
        );
    }

    /// A thirty-person band earns a fraction of a birth per turn. Per-turn rounding would either
    /// invent a birth it never had or report none for the whole game; the carry does neither.
    #[test]
    fn a_band_too_small_for_a_birth_this_turn_reports_one_later() {
        // 30 working × a 0.01 birth rate = 0.3 of a person per turn.
        let flow = scalar_from_f32(0.3);
        let mut carry = scalar_zero();

        assert_eq!(DemographicFlowAccumulator::accrue(&mut carry, flow), 0);
        assert_eq!(DemographicFlowAccumulator::accrue(&mut carry, flow), 0);
        assert_eq!(
            DemographicFlowAccumulator::accrue(&mut carry, flow),
            0,
            "0.9 of a person is still nobody"
        );
        assert_eq!(
            DemographicFlowAccumulator::accrue(&mut carry, flow),
            1,
            "the fourth turn crosses"
        );
    }

    /// A big band crosses several people in one turn, and reports them as ONE event's count rather
    /// than one crossing per turn for the next several turns.
    #[test]
    fn a_large_band_reports_several_people_in_one_turn() {
        let mut carry = scalar_zero();
        assert_eq!(
            DemographicFlowAccumulator::accrue(&mut carry, scalar_from_f32(3.5)),
            3
        );
    }

    /// **The property that makes the whole model honest**: the crossing subtracts exactly the whole
    /// people it reported, so the remainder rides on and nothing is invented or lost.
    #[test]
    fn the_remainder_survives_the_crossing() {
        let flow = scalar_from_f32(0.6);
        let mut carry = scalar_zero();

        assert_eq!(DemographicFlowAccumulator::accrue(&mut carry, flow), 0);
        assert_eq!(DemographicFlowAccumulator::accrue(&mut carry, flow), 1);
        assert!(
            (carry.to_f32() - 0.2).abs() < 1e-5,
            "1.2 reported one person and kept 0.2, not 0: {}",
            carry.to_f32()
        );

        // Five turns of 0.6 owe exactly three people, and only a preserved remainder pays the third.
        let mut reported = 1;
        reported += DemographicFlowAccumulator::accrue(&mut carry, flow);
        reported += DemographicFlowAccumulator::accrue(&mut carry, flow);
        reported += DemographicFlowAccumulator::accrue(&mut carry, flow);
        assert_eq!(reported, 3, "5 × 0.6 = 3.0 people");
    }

    // ---- The material batch map (`docs/plan_crafting_and_materials.md` §1) ----

    /// A fixture material with two axes and two bands, so a reading either side of `0.5` lands in a
    /// different band and the merge rule has something to refuse to merge.
    const AXIS_TOUGH: &str = "toughness";
    const AXIS_SUPPLE: &str = "suppleness";
    const HIDE: &str = "hide";

    fn readings(tough: f32, supple: f32) -> BTreeMap<String, f32> {
        BTreeMap::from([
            (AXIS_TOUGH.to_string(), tough),
            (AXIS_SUPPLE.to_string(), supple),
        ])
    }

    fn reading_of(batch: &MaterialBatch, axis: &str) -> f32 {
        batch.characteristics.get(axis).copied().expect("axis")
    }

    /// **THE MERGE RULE, both halves.** Two arrivals in the same band become **one** batch, and the
    /// surviving reading is the amount-weighted average — *not* either input's.
    ///
    /// The liveness half is the value assertion: a store that simply kept the first arrival, or the
    /// last, would also report one batch, so counting batches alone cannot tell the merge from a
    /// silent overwrite.
    #[test]
    fn two_arrivals_in_one_band_become_one_batch_at_the_weighted_average() {
        let band = crate::materials_config::BandKey(vec![1, 1]);
        let mut store = LocalStore::new();
        store.deposit_material(
            HIDE,
            band.clone(),
            Scalar::from_f32(10.0),
            &readings(0.60, 0.70),
        );
        store.deposit_material(
            HIDE,
            band.clone(),
            Scalar::from_f32(30.0),
            &readings(0.80, 0.50),
        );

        let batches: Vec<_> = store.material_batches(HIDE).collect();
        assert_eq!(batches.len(), 1, "one band, one batch");
        let (_, batch) = batches[0];
        assert_eq!(batch.amount, Scalar::from_f32(40.0));
        // 10 × 0.60 + 30 × 0.80 over 40 = 0.75, which is NEITHER input.
        assert!(
            (reading_of(batch, AXIS_TOUGH) - 0.75).abs() < 1e-5,
            "the batch must read the weighted average, got {}",
            reading_of(batch, AXIS_TOUGH)
        );
        assert!(
            (reading_of(batch, AXIS_SUPPLE) - 0.55).abs() < 1e-5,
            "every axis blends, not just the first"
        );
        assert_eq!(store.material_total(HIDE), Scalar::from_f32(40.0));
    }

    /// The other half of the rule: **different bands never merge**, however close the readings. This
    /// is what stops a mammoth hide being averaged into a hare pelt.
    #[test]
    fn two_arrivals_in_different_bands_stay_two_batches() {
        let mut store = LocalStore::new();
        store.deposit_material(
            HIDE,
            crate::materials_config::BandKey(vec![0, 1]),
            Scalar::from_f32(10.0),
            &readings(0.10, 0.90),
        );
        store.deposit_material(
            HIDE,
            crate::materials_config::BandKey(vec![1, 0]),
            Scalar::from_f32(10.0),
            &readings(0.90, 0.10),
        );
        assert_eq!(store.material_batches(HIDE).count(), 2);
        assert_eq!(store.material_total(HIDE), Scalar::from_f32(20.0));
    }

    /// **Worst-first on the named axis** — the poor hide is spent before the excellent one, and the
    /// axis the caller names is the one that decides. Both halves are asserted against each other:
    /// drawing on `toughness` and drawing on `suppleness` must empty *opposite* batches, so an
    /// implementation that ignored the axis (or sorted by band key) fails one of them.
    #[test]
    fn a_withdrawal_spends_the_worst_batch_on_the_named_axis_first() {
        let tough = crate::materials_config::BandKey(vec![1, 0]);
        let supple = crate::materials_config::BandKey(vec![0, 1]);
        let stocked = || {
            let mut store = LocalStore::new();
            store.deposit_material(
                HIDE,
                tough.clone(),
                Scalar::from_f32(10.0),
                &readings(0.9, 0.1),
            );
            store.deposit_material(
                HIDE,
                supple.clone(),
                Scalar::from_f32(10.0),
                &readings(0.1, 0.9),
            );
            store
        };

        let mut store = stocked();
        let drawn = store.take_material(HIDE, AXIS_TOUGH, Scalar::from_f32(10.0));
        assert_eq!(drawn.len(), 1, "one batch covered the whole draw");
        assert_eq!(drawn[0].band, supple, "the poorest TOUGHNESS goes first");
        assert_eq!(
            store
                .material_batches(HIDE)
                .map(|(band, _)| band.clone())
                .collect::<Vec<_>>(),
            vec![tough.clone()],
            "the tough batch is untouched and the emptied one is pruned"
        );

        let mut store = stocked();
        let drawn = store.take_material(HIDE, AXIS_SUPPLE, Scalar::from_f32(10.0));
        assert_eq!(
            drawn[0].band, tough,
            "on the other axis the ordering must reverse, or the axis is being ignored"
        );
    }

    /// **A COUNTED DRAW COVERS PANELS, WORST-FIRST, AND A STANDARD READING IS ONE UNIT PER PANEL.**
    #[test]
    fn a_cover_draw_counts_units_by_their_reading_on_the_axis() {
        const STANDARD: f32 = 0.6;
        const FLOOR: f32 = 0.05;
        let poor = crate::materials_config::BandKey(vec![0, 0]);
        let good = crate::materials_config::BandKey(vec![1, 1]);
        let mut store = LocalStore::new();
        store.deposit_material(
            HIDE,
            poor.clone(),
            Scalar::from_f32(10.0),
            &readings(0.3, 0.3),
        );
        store.deposit_material(
            HIDE,
            good.clone(),
            Scalar::from_f32(10.0),
            &readings(0.9, 0.9),
        );
        // 10 x 0.5 + 10 x 1.5 panels.
        let cover = store.material_cover(HIDE, AXIS_TOUGH, STANDARD, FLOOR);
        assert!((cover.to_f32() - 20.0).abs() < 0.01, "{cover:?}");
        // Seven panels: the poor batch goes first (10 units = 5 panels), then 2 panels of good = 4/3 unit.
        let drawn =
            store.take_material_cover(HIDE, AXIS_TOUGH, Scalar::from_f32(7.0), STANDARD, FLOOR);
        assert_eq!(drawn.len(), 2);
        assert_eq!(drawn[0].band, poor, "worst-first on the counted axis");
        assert!((drawn[1].amount.to_f32() - 2.0 / 1.5).abs() < 0.01);
        assert_eq!(
            store.material_batches(HIDE).count(),
            1,
            "the poor batch is pruned"
        );
        // A standard-reading store is paid one unit per panel, exactly.
        let mut plain = LocalStore::new();
        plain.deposit_material(
            HIDE,
            good.clone(),
            Scalar::from_f32(10.0),
            &readings(0.6, 0.6),
        );
        plain.take_material_cover(HIDE, AXIS_TOUGH, Scalar::from_f32(4.0), STANDARD, FLOOR);
        assert_eq!(plain.material_total(HIDE), Scalar::from_f32(6.0));
        // A worthless batch counts at the floor, never infinitely little.
        let mut dud = LocalStore::new();
        dud.deposit_material(HIDE, poor, Scalar::from_f32(10.0), &readings(0.0, 0.0));
        let cover = dud.material_cover(HIDE, AXIS_TOUGH, STANDARD, FLOOR);
        assert!(cover.to_f32() > 0.0);
    }

    /// A partial take leaves the batch's readings alone — an average does not move when a uniform
    /// part of it is removed — and reports what it actually took.
    #[test]
    fn a_partial_withdrawal_leaves_the_batchs_reading_untouched() {
        let band = crate::materials_config::BandKey(vec![1, 1]);
        let mut store = LocalStore::new();
        store.deposit_material(
            HIDE,
            band.clone(),
            Scalar::from_f32(10.0),
            &readings(0.62, 0.71),
        );

        let drawn = store.take_material(HIDE, AXIS_TOUGH, Scalar::from_f32(4.0));
        assert_eq!(drawn.len(), 1);
        assert_eq!(drawn[0].amount, Scalar::from_f32(4.0));
        assert!((drawn[0].characteristics[AXIS_TOUGH] - 0.62).abs() < 1e-6);

        let batches: Vec<_> = store.material_batches(HIDE).collect();
        assert_eq!(batches[0].1.amount, Scalar::from_f32(6.0));
        assert!(
            (reading_of(batches[0].1, AXIS_TOUGH) - 0.62).abs() < 1e-6,
            "removing a uniform part of a batch must not move its average"
        );
    }

    /// A draw for more than the store holds takes everything and says so — the shortfall is the
    /// caller's to report, and there is no partial-batch residue left behind.
    #[test]
    fn a_short_withdrawal_empties_the_store_and_reports_what_it_took() {
        let mut store = LocalStore::new();
        store.deposit_material(
            HIDE,
            crate::materials_config::BandKey(vec![0, 0]),
            Scalar::from_f32(3.0),
            &readings(0.2, 0.2),
        );
        let drawn = store.take_material(HIDE, AXIS_TOUGH, Scalar::from_f32(8.0));
        let taken = drawn
            .iter()
            .fold(Scalar::zero(), |total, draw| total + draw.amount);
        assert_eq!(taken, Scalar::from_f32(3.0));
        assert_eq!(store.material_total(HIDE), Scalar::zero());
        assert_eq!(
            store.material_batches(HIDE).count(),
            0,
            "an emptied material leaves no husk, so two equal stores compare equal"
        );
    }

    // ---------------------------------------------------------------------------------------
    // `BandEquipment::take_units` — the moving half of a split
    // ---------------------------------------------------------------------------------------

    /// The item every `take_units` fixture below moves. Any id would do; spears are the one every
    /// kit reaches for.
    const MOVED_ITEM: &str = "spears";
    /// The tier the fixtures stock at — a bare id, because `take_units` never consults the config.
    const MOVED_TIER: &str = "flint";

    /// A ledger holding one batch per `(count, wear)` pair, in the order given, so a test can state
    /// its insertion order and its conditions in one line.
    fn ledger_of(batches: &[(u32, f32)]) -> BandEquipment {
        let mut ledger = BandEquipment::default();
        let rows: Vec<EquipmentBatch> = batches
            .iter()
            .map(|(count, wear)| EquipmentBatch {
                count: *count,
                tier: MOVED_TIER.to_string(),
                grade: None,
                wear: *wear,
            })
            .collect();
        ledger.restore_batches(MOVED_ITEM, rows);
        ledger
    }

    /// **A worn unit is still in hand: only units whose life runs out inside the look-ahead break.**
    /// Six units at 4 condition spent each, wearing a fraction a turn, lose none over 5 turns; one
    /// with less life left than 5 turns of wear is the only one lost.
    #[test]
    fn breaking_within_counts_only_the_units_that_run_out() {
        let config = crate::equipment_config::EquipmentConfig::builtin();
        let per_turn = 0.5;
        let turns = 5;
        let healthy = ledger_of(&[(6, 4.0)]);
        assert_eq!(
            healthy.breaking_within(MOVED_ITEM, per_turn, turns, &config),
            0
        );
        let one_going = ledger_of(&[(5, 4.0), (1, 69.0)]);
        assert_eq!(
            one_going.breaking_within(MOVED_ITEM, per_turn, turns, &config),
            1
        );
        assert_eq!(
            one_going.count_of(MOVED_ITEM),
            6,
            "the real ledger is not charged"
        );
    }

    /// ⛔ **THE FRESHEST UNITS LEAVE, AND THE PARENT KEEPS THE WORN ONES.**
    ///
    /// This is the opposite of the ledger's internal wear order (`wear_item` spends the most worn
    /// batch first), so a `take_units` that reused that order would pass any test that only counted
    /// units. The assertion is on the *conditions*, on both sides.
    #[test]
    fn take_units_moves_the_freshest_batches_first() {
        let mut ledger = ledger_of(&[(2, 60.0), (2, 5.0), (2, 30.0)]);
        let taken = ledger.take_units(MOVED_ITEM, 4);
        assert_eq!(
            taken.iter().map(|batch| batch.wear).collect::<Vec<_>>(),
            vec![5.0, 30.0],
            "the two freshest batches walk out, freshest first"
        );
        assert_eq!(
            ledger
                .batches_of(MOVED_ITEM)
                .iter()
                .map(|batch| batch.wear)
                .collect::<Vec<_>>(),
            vec![60.0],
            "the parent keeps the worn stock"
        );
    }

    /// **Equally fresh batches leave in insertion order**, so the rule is deterministic rather than
    /// dependent on whatever `sort_by` does with a tie.
    #[test]
    fn take_units_breaks_a_wear_tie_on_the_earliest_batch() {
        let mut ledger = ledger_of(&[(1, 10.0), (1, 10.0), (1, 10.0)]);
        // Distinguish the three otherwise-identical batches by tier so the order is observable.
        let mut rows = ledger.batches_of(MOVED_ITEM).to_vec();
        for (index, row) in rows.iter_mut().enumerate() {
            row.tier = format!("tier{index}");
        }
        ledger.restore_batches(MOVED_ITEM, rows);

        let taken = ledger.take_units(MOVED_ITEM, 2);
        assert_eq!(
            taken
                .iter()
                .map(|batch| batch.tier.as_str())
                .collect::<Vec<_>>(),
            vec!["tier0", "tier1"]
        );
    }

    /// ⛔ **A MID-BATCH TAKE SPLITS IT, AND THE HALF THAT LEAVES CARRIES THE SAME READINGS.**
    ///
    /// A batch is a quantity of interchangeable units, so half of it is still those units at
    /// exactly that tier, grade and condition — inventing a fresh unit here would mint life.
    #[test]
    fn take_units_splits_the_last_batch_and_preserves_its_readings() {
        let mut ledger = BandEquipment::default();
        ledger.restore_batches(
            MOVED_ITEM,
            vec![EquipmentBatch {
                count: 5,
                tier: MOVED_TIER.to_string(),
                grade: Some(BatchGrade {
                    id: "good".to_string(),
                    effects: Vec::new(),
                }),
                wear: 22.5,
            }],
        );

        let taken = ledger.take_units(MOVED_ITEM, 2);
        assert_eq!(taken.len(), 1);
        assert_eq!(taken[0].count, 2);
        assert_eq!(taken[0].tier, MOVED_TIER);
        assert_eq!(taken[0].wear, 22.5);
        assert_eq!(
            taken[0].grade.as_ref().map(|grade| grade.id.as_str()),
            Some("good"),
            "the units that left were made on the same bench as the ones that stayed"
        );
        assert_eq!(ledger.count_of(MOVED_ITEM), 3);
        assert_eq!(ledger.batches_of(MOVED_ITEM)[0].wear, 22.5);
    }

    /// **An emptied batch is pruned, and an emptied item key with it** — `count 0` is never stored,
    /// so *"does the band own one"* stays a question about presence.
    #[test]
    fn take_units_prunes_emptied_batches_and_the_item_key() {
        let mut ledger = ledger_of(&[(2, 1.0), (3, 2.0)]);
        ledger.take_units(MOVED_ITEM, 2);
        assert_eq!(
            ledger.batches_of(MOVED_ITEM).len(),
            1,
            "the emptied batch leaves no husk"
        );
        ledger.take_units(MOVED_ITEM, 3);
        assert!(
            ledger.batches_of(MOVED_ITEM).is_empty(),
            "the item key goes with its last batch"
        );
        assert_eq!(ledger.batches().count(), 0);
    }

    /// **A take for more than the ledger holds moves everything and says so.** The shortfall is the
    /// caller's question, asked with `count_of` — the same contract `LocalStore::take_material`
    /// keeps.
    #[test]
    fn take_units_is_short_when_the_ledger_is_short() {
        let mut ledger = ledger_of(&[(2, 4.0)]);
        let taken = ledger.take_units(MOVED_ITEM, 7);
        assert_eq!(taken.iter().map(|batch| batch.count).sum::<u32>(), 2);
        assert_eq!(ledger.count_of(MOVED_ITEM), 0);
        assert!(
            ledger.take_units("an_item_nobody_owns", 3).is_empty(),
            "an unheld item yields nothing rather than panicking"
        );
    }

    /// **`place_batches` is the receiving half and it APPENDS** — a batch carries one wear number,
    /// so merging an arriving batch into a standing one would re-condition both.
    #[test]
    fn place_batches_appends_rather_than_merging() {
        let mut parent = ledger_of(&[(4, 40.0)]);
        let taken = parent.take_units(MOVED_ITEM, 2);
        let mut child = ledger_of(&[(1, 0.0)]);
        child.place_batches(MOVED_ITEM, taken);
        assert_eq!(child.count_of(MOVED_ITEM), 3);
        assert_eq!(
            child
                .batches_of(MOVED_ITEM)
                .iter()
                .map(|batch| batch.wear)
                .collect::<Vec<_>>(),
            vec![0.0, 40.0],
            "the arriving units keep their own condition beside the ones already held"
        );
        assert_eq!(
            parent.count_of(MOVED_ITEM) + child.count_of(MOVED_ITEM),
            5,
            "nothing is minted and nothing is lost by the move"
        );
    }

    // ---------------------------------------------------------------------------------------------
    // Hunting by need — the muster (`docs/plan_roaming_bands.md` §Hunting by need).
    // ---------------------------------------------------------------------------------------------

    fn muster_row(target: LaborTarget, workers: u32, priority: SourcePriority) -> LaborAssignment {
        LaborAssignment {
            target,
            workers,
            kit: None,
            priority,
            party: None,
            muster_crew: 0,
            planned_crew: 0,
            scouting_range: 0,
            scouting_reach: 0,
            for_tribe: None,
            scouting_stretch: 1.0,
            max_workers: Some(workers),
            staffing: Default::default(),
        }
    }

    fn muster_hunt(herd: &str, follow: bool) -> LaborTarget {
        LaborTarget::Hunt {
            fauna_id: herd.to_string(),
            floor: 0.5,
            move_with_herd: follow,
        }
    }

    /// The need row is index 0; the donors follow in the order the tests state.
    fn muster_board(rows: Vec<LaborAssignment>) -> LaborAllocation {
        let mut assignments = vec![muster_row(
            muster_hunt("need", true),
            0,
            SourcePriority::Normal,
        )];
        assignments.extend(rows);
        LaborAllocation {
            assignments,
            ..Default::default()
        }
    }

    /// ⛔ **EACH BENCH ORDER LENDS LIKE A ROW, RANKED BY ITS OWN MARK, AND BEFORE ITS TIER'S ROWS.**
    #[test]
    fn each_bench_order_lends_by_its_own_priority_before_that_tiers_rows() {
        let board = muster_board(vec![
            muster_row(muster_hunt("normal", false), 3, SourcePriority::Normal),
            muster_row(muster_hunt("low", false), 2, SourcePriority::Low),
            muster_row(muster_hunt("high", false), 4, SourcePriority::High),
        ]);
        // Two bench orders: order 0 is Normal with 5 hands, order 1 is Low with 2.
        let bench = Some(MusterBench {
            orders: vec![(0, SourcePriority::Normal, 5), (1, SourcePriority::Low, 2)],
        });
        let ask = |crew| {
            board.muster_donors(0, 0, crew, &|_| true, bench.as_ref(), &MusterKit::default())
        };
        // The Low bench order lends first (ahead of the Low row), then the Low row.
        let plan = ask(3);
        assert_eq!(
            (plan.from_bench_orders.clone(), plan.from_rows.clone()),
            (vec![(1, 2)], vec![(2, 1)])
        );
        // The Normal bench order lends after every Low donor and before the Normal row.
        let plan = ask(8);
        assert_eq!(plan.from_bench_orders, vec![(1, 2), (0, 4)]);
        assert_eq!(plan.from_bench, 6);
        // The pool counts every order's crew.
        assert_eq!(
            board.musterable_pool(1, 0, &|_| true, bench.as_ref()),
            1 + 3 + 2 + 4 + 5 + 2
        );
    }

    /// ⛔ **IDLE FIRST, THEN `Low` → `Normal` → `High`, THE LATER ROW FIRST WITHIN A TIER.**
    #[test]
    fn the_muster_takes_idle_then_low_then_normal_then_high_later_rows_first() {
        let board = muster_board(vec![
            muster_row(
                muster_hunt("normal_early", false),
                2,
                SourcePriority::Normal,
            ),
            muster_row(muster_hunt("high", false), 5, SourcePriority::High),
            muster_row(muster_hunt("low_early", false), 1, SourcePriority::Low),
            muster_row(muster_hunt("normal_late", false), 3, SourcePriority::Normal),
            muster_row(muster_hunt("low_late", false), 4, SourcePriority::Low),
        ]);
        // Idle covers the whole crew: nobody else is asked.
        let plan = board.muster_donors(6, 0, 4, &|_| true, None, &MusterKit::default());
        assert_eq!((plan.from_idle, plan.from_rows.len()), (4, 0));

        // Idle 2, crew 12: the 2 idle hands, then Low (the later row, 4, then the earlier, 1), then
        // Normal (the later row's 3, then 2 of the earlier's — the crew is full).
        let plan = board.muster_donors(2, 0, 12, &|_| true, None, &MusterKit::default());
        assert_eq!(plan.from_idle, 2);
        assert_eq!(
            plan.from_rows,
            vec![(5, 4), (3, 1), (4, 3), (1, 2)],
            "Low-late, Low-early, Normal-late, Normal-early — High is not reached"
        );
        assert_eq!(plan.total(), 12);
        assert_eq!(plan.lent_by(5), 4);
        assert_eq!(plan.lent_by(2), 0, "High lends nothing while others can");

        // Asking for everything reaches High last, and a crew bigger than the band comes up short.
        let plan = board.muster_donors(0, 0, 100, &|_| true, None, &MusterKit::default());
        assert_eq!(plan.from_rows.last(), Some(&(2, 5)), "High goes last");
        assert_eq!(
            plan.total(),
            1 + 2 + 3 + 4 + 5,
            "short of the 100 asked for"
        );
    }

    /// ⛔ **A SHORT KIT PUTS THE DONORS HOLDING IT FIRST, ONLY AS FAR AS THE SHORTFALL.** Rows 1 and 2
    /// are Low and Normal; row 2 holds the kit. With the kit short by 3 it lends 3 of its 4 hands
    /// before the Low row is asked; the rest comes in Priority order from what each still holds.
    #[test]
    fn a_short_kit_puts_the_donors_holding_it_first_up_to_the_shortfall() {
        let board = muster_board(vec![
            muster_row(muster_hunt("low", false), 3, SourcePriority::Low),
            muster_row(muster_hunt("kitted", false), 4, SourcePriority::Normal),
        ]);
        let short = MusterKit {
            shortfall: 3,
            carried: vec![0, 0, 4],
        };
        let plan = board.muster_donors(0, 0, 5, &|_| true, None, &short);
        assert_eq!(
            plan.lent_by(2),
            3,
            "the kitted row lends up to the shortfall"
        );
        assert_eq!(
            plan.lent_by(1),
            2,
            "then the Low row, in the ordinary order"
        );
        assert_eq!(plan.total(), 5);

        // A crew past the shortfall continues in Priority order, from what each row still holds.
        let plan = board.muster_donors(0, 0, 7, &|_| true, None, &short);
        assert_eq!((plan.lent_by(1), plan.lent_by(2)), (3, 4));

        // The kit not short: Priority alone, the Low row first.
        let plan = board.muster_donors(0, 0, 5, &|_| true, None, &MusterKit::default());
        assert_eq!((plan.lent_by(1), plan.lent_by(2)), (3, 2));
    }

    /// ⛔ **A SHORT KIT CAPS THE IDLE HANDS TAKEN AHEAD OF THE DONORS HOLDING IT.** Idle hands are
    /// bare, so they fill only `crew - shortfall` of the crew first; the kit-carrying donors lend up
    /// to the shortfall; the rest of the idle hands come next, before any ordinary donor; and
    /// `from_idle` is the total idle taken across both steps.
    #[test]
    fn a_short_kit_holds_the_idle_back_until_the_donors_holding_it_have_lent() {
        let board = muster_board(vec![
            muster_row(muster_hunt("low", false), 3, SourcePriority::Low),
            muster_row(muster_hunt("kitted", false), 4, SourcePriority::Normal),
        ]);
        let short = MusterKit {
            shortfall: 3,
            carried: vec![0, 0, 4],
        };
        // Plenty of idle: it takes only the crew less the shortfall, then the kitted row lends the
        // shortfall; nothing is left for the Low row.
        let plan = board.muster_donors(10, 0, 5, &|_| true, None, &short);
        assert_eq!(plan.from_idle, 2, "idle takes the crew less the shortfall");
        assert_eq!(plan.lent_by(2), 3, "the kitted row lends the shortfall");
        assert_eq!(plan.lent_by(1), 0);
        assert_eq!(plan.total(), 5);

        // A shortfall past what the kitted row holds: it lends all four, then the remaining idle
        // hands fill the rest before the Low row is asked.
        let wide = MusterKit {
            shortfall: 6,
            carried: vec![0, 0, 4],
        };
        let plan = board.muster_donors(10, 0, 7, &|_| true, None, &wide);
        assert_eq!(plan.lent_by(2), 4);
        assert_eq!(plan.from_idle, 3, "1 ahead of the kitted row, 2 after it");
        assert_eq!(plan.lent_by(1), 0, "idle comes before the ordinary donors");
        assert_eq!(plan.total(), 7);

        // The kit not short: idle first, the whole crew.
        let plan = board.muster_donors(10, 0, 5, &|_| true, None, &MusterKit::default());
        assert_eq!((plan.from_idle, plan.from_rows.len()), (5, 0));
    }

    /// ⛔ **ONLY SOURCE ROWS WITH NO PARTY AND NO FLAG ARE DONORS** — role rows, other need rows, a
    /// row with a caravan out and an empty row lend nothing, and the need row never lends to itself.
    #[test]
    fn roles_parties_other_need_rows_and_empty_rows_never_lend() {
        let mut with_party = muster_row(muster_hunt("far", false), 4, SourcePriority::Low);
        with_party.party = Some(crate::work_party::WorkParty::posted(UVec2::new(9, 9), 3, 3));
        let board = muster_board(vec![
            muster_row(LaborTarget::Scout, 3, SourcePriority::Low),
            muster_row(LaborTarget::Warrior, 3, SourcePriority::Low),
            muster_row(LaborTarget::Roadwork, 3, SourcePriority::Low),
            muster_row(muster_hunt("other_need", true), 3, SourcePriority::Low),
            with_party,
            muster_row(muster_hunt("empty", false), 0, SourcePriority::Low),
            muster_row(muster_hunt("donor", false), 2, SourcePriority::Normal),
        ]);
        let plan = board.muster_donors(0, 0, 50, &|_| true, None, &MusterKit::default());
        assert_eq!(
            plan.from_rows,
            vec![(7, 2)],
            "only the plain source row lends"
        );
        assert_eq!(board.musterable_pool(7, 0, &|_| true, None), 7 + 2);
    }

    /// A need row holds no standing workers whatever count a command names, exists at zero, and
    /// hands any it had back to idle.
    #[test]
    fn a_need_row_is_held_at_zero_whatever_count_is_named() {
        let mut board = LaborAllocation::default();
        let target = muster_hunt("need", true);
        let applied = board.set_assignment(target.clone(), 5, 10, None);
        assert_eq!(applied, 0, "no standing hands");
        assert_eq!(
            board.assignments.len(),
            1,
            "the row exists at zero, kept by its flag"
        );
        assert_eq!(board.assignments[0].workers, 0);
        assert_eq!(
            board.followed_herd(),
            Some("need"),
            "followed with no workers on it"
        );

        // Unfollowing turns it back into an ordinary hunt at the count named.
        board.assignments[0].muster_crew = 4;
        let applied = board.set_assignment(muster_hunt("need", false), 3, 10, None);
        assert_eq!(applied, 3);
        assert_eq!(board.assignments[0].workers, 3);
        assert_eq!(
            board.assignments[0].muster_crew, 0,
            "the plan went with the flag"
        );
        assert_eq!(board.followed_herd(), None);
    }

    // ---------------------------------------------------------------------------------------
    // Whole-kit orders (#780): the grouped bench orders and their contiguity invariant.
    // ---------------------------------------------------------------------------------------

    const KIT: &str = "big_game";
    const KIT_COUNT: u32 = 6;

    fn parts(list: &[(&str, u32)]) -> Vec<(String, u32)> {
        list.iter().map(|(id, n)| (id.to_string(), *n)).collect()
    }

    /// The queue as `recipe[#kit_order]` words, head first.
    fn queue_shape(bench: &BandBench) -> Vec<String> {
        bench
            .orders
            .iter()
            .map(|order| match order.kit_order {
                NOT_A_KIT_PART => order.recipe_id.clone(),
                id => format!("{}#{id}", order.recipe_id),
            })
            .collect()
    }

    /// **A kit order's parts are appended contiguously at the back, tagged, and recorded once;**
    /// a zero-count part is omitted and an empty list is an error.
    #[test]
    fn enqueue_kit_appends_the_parts_together_and_records_the_kit_order() {
        let mut bench = BandBench::default();
        bench.enqueue("plain", 1);
        let id = bench
            .enqueue_kit(
                KIT,
                KIT_COUNT,
                parts(&[("spears", 2), ("skipped", 0), ("sled", 1)]),
            )
            .expect("a kit order with parts queues");
        assert_eq!(id, 1, "ids start at 1");
        assert_eq!(queue_shape(&bench), ["plain", "spears#1", "sled#1"]);
        assert_eq!(
            bench.kit_orders,
            vec![KitOrder {
                id: 1,
                kit_id: KIT.to_string(),
                kits: KIT_COUNT,
                parts: vec![
                    KitPart {
                        recipe_id: "spears".to_string(),
                        finished_made: 0
                    },
                    KitPart {
                        recipe_id: "sled".to_string(),
                        finished_made: 0
                    }
                ],
            }]
        );
        assert_eq!(
            bench.enqueue_kit(KIT, KIT_COUNT, parts(&[("sled", 0)])),
            Err(BenchQueueError::EmptyKitOrder),
            "nothing but zero counts is an empty order"
        );
        assert_eq!(
            bench.enqueue_kit(KIT, KIT_COUNT, Vec::new()),
            Err(BenchQueueError::EmptyKitOrder)
        );
        assert_eq!(bench.kit_orders.len(), 1, "a refused order records nothing");
        let second = bench
            .enqueue_kit(KIT, KIT_COUNT, parts(&[("sled", 1)]))
            .unwrap();
        assert_eq!(second, 2, "ids are never reused");
    }

    /// **A plain order raised over a kit block jumps the whole block;** a part cannot be raised on
    /// its own.
    #[test]
    fn raising_a_plain_order_jumps_the_whole_kit_block_and_a_part_is_refused() {
        let mut bench = BandBench::default();
        bench
            .enqueue_kit(KIT, KIT_COUNT, parts(&[("spears", 2), ("sled", 1)]))
            .unwrap();
        bench.enqueue("plain", 1);
        assert_eq!(queue_shape(&bench), ["spears#1", "sled#1", "plain"]);
        bench.raise_order(2).expect("the plain order raises");
        assert_eq!(
            queue_shape(&bench),
            ["plain", "spears#1", "sled#1"],
            "it jumped the block, which stayed contiguous"
        );
        assert_eq!(
            bench.raise_order(2),
            Err(BenchQueueError::KitPartCannotMove),
            "a part cannot be raised alone"
        );
        assert_eq!(
            bench.raise_order(1),
            Err(BenchQueueError::KitPartCannotMove)
        );
        assert_eq!(queue_shape(&bench), ["plain", "spears#1", "sled#1"]);
    }

    /// **`raise_kit` moves the whole block over the single order or the whole kit block above it,**
    /// and is refused at the head.
    #[test]
    fn raise_kit_moves_the_block_above_a_single_order_or_another_kit() {
        let mut bench = BandBench::default();
        bench.enqueue("plain", 1);
        bench
            .enqueue_kit(KIT, KIT_COUNT, parts(&[("spears", 2), ("sled", 1)]))
            .unwrap();
        bench
            .enqueue_kit("trapping", KIT_COUNT, parts(&[("traps", 3)]))
            .unwrap();
        assert_eq!(
            queue_shape(&bench),
            ["plain", "spears#1", "sled#1", "traps#2"]
        );
        bench.raise_kit(2).unwrap();
        assert_eq!(
            queue_shape(&bench),
            ["plain", "traps#2", "spears#1", "sled#1"],
            "the second kit jumped the first kit's whole block"
        );
        bench.raise_kit(1).unwrap();
        assert_eq!(
            queue_shape(&bench),
            ["plain", "spears#1", "sled#1", "traps#2"]
        );
        bench.raise_kit(1).unwrap();
        assert_eq!(
            queue_shape(&bench),
            ["spears#1", "sled#1", "plain", "traps#2"],
            "the kit jumped the single order"
        );
        assert_eq!(bench.raise_kit(1), Ok(()), "first in Normal: up to High");
        assert_eq!(
            rank_shape(&bench),
            ["spears#1", "sled#1", "plain", "traps#2"]
        );
        assert_eq!(bench.raise_kit(1), Err(BenchQueueError::AlreadyAtHead));
        assert_eq!(
            bench.raise_kit(9),
            Err(BenchQueueError::NoSuchKitOrder { id: 9 })
        );
    }

    /// Finish one item of the order at `index` the way the turn does; `true` when the order left.
    fn finish_one(bench: &mut BandBench, index: usize) -> bool {
        let before = bench.orders.len();
        bench.orders[index].items.push(ItemInFlight {
            progress: scalar_zero(),
            drawn: DrawnInputs {
                reading: None,
                grade: None,
                withdrawn: Vec::new(),
                at_tool: false,
                quality_ceiling: 0.0,
            },
        });
        bench.finish_item(index, 0);
        bench.retire_done_orders();
        bench.orders.len() < before
    }

    /// **`remove_kit` takes every part and drops the kit order;** a drawn pile is lost exactly as a
    /// single removal loses it, and the other orders are untouched.
    #[test]
    fn remove_kit_takes_every_part_and_drops_the_record() {
        let mut bench = BandBench::default();
        bench.enqueue("plain", 1);
        bench
            .enqueue_kit(KIT, KIT_COUNT, parts(&[("spears", 2), ("sled", 1)]))
            .unwrap();
        bench.orders[1].items.push(ItemInFlight {
            progress: scalar_zero(),
            drawn: DrawnInputs {
                reading: None,
                grade: None,
                withdrawn: Vec::new(),
                at_tool: false,
                quality_ceiling: 0.0,
            },
        });
        let removed = bench.remove_kit(1).expect("the kit order is on the queue");
        assert_eq!(removed.len(), 2);
        assert!(!removed[0].items.is_empty(), "the pile went with it");
        assert_eq!(queue_shape(&bench), ["plain"]);
        assert!(bench.kit_orders.is_empty());
        assert_eq!(
            bench.remove_kit(1),
            Err(BenchQueueError::NoSuchKitOrder { id: 1 })
        );
    }

    /// **A finished part adds its `made` to the kit order's `done`; the kit order is dropped the
    /// moment no part carries its id** — finishing the last part, or removing the last part singly.
    #[test]
    fn done_accumulates_as_parts_finish_and_the_kit_order_drops_with_its_last_part() {
        let mut bench = BandBench::default();
        bench
            .enqueue_kit(KIT, KIT_COUNT, parts(&[("spears", 2), ("sled", 1)]))
            .unwrap();
        assert!(!finish_one(&mut bench, 0), "one of two spears");
        assert_eq!(
            bench.kit_orders[0].done(),
            0,
            "an unfinished part reports its own made"
        );
        assert!(
            finish_one(&mut bench, 0),
            "the spears part is done and leaves"
        );
        assert_eq!(
            bench.kit_orders[0].done(),
            2,
            "the finished part's made is banked"
        );
        assert_eq!(queue_shape(&bench), ["sled#1"]);
        assert!(finish_one(&mut bench, 0));
        assert!(
            bench.kit_orders.is_empty(),
            "the last part finished: the kit order is gone"
        );

        // Removing the parts one by one (the well's x) drops the record with the last one.
        bench
            .enqueue_kit(KIT, KIT_COUNT, parts(&[("spears", 2), ("sled", 1)]))
            .unwrap();
        bench.remove_order(0).unwrap();
        assert_eq!(bench.kit_orders.len(), 1, "one part still carries the id");
        bench.remove_order(0).unwrap();
        assert!(bench.kit_orders.is_empty());
    }

    /// A one-item pile on the order at `index`, as a turn leaves one in flight.
    fn put_pile(bench: &mut BandBench, index: usize) {
        bench.orders[index].items.push(ItemInFlight {
            progress: scalar_zero(),
            drawn: DrawnInputs {
                reading: None,
                grade: None,
                withdrawn: Vec::new(),
                at_tool: false,
                quality_ceiling: 0.0,
            },
        });
    }

    fn counts(bench: &BandBench) -> Vec<(String, u32, u32)> {
        bench
            .orders
            .iter()
            .map(|o| (o.recipe_id.clone(), o.count, o.made))
            .collect()
    }

    /// **A kit count sets `kits` and every part's target, raising or lowering it, parts part made.**
    #[test]
    fn a_kit_count_raises_and_lowers_every_part() {
        let mut bench = BandBench::default();
        bench.enqueue("plain", 1);
        bench
            .enqueue_kit(KIT, 4, parts(&[("spears", 4), ("sled", 4)]))
            .unwrap();
        bench.orders[1].made = 2;
        assert!(bench.set_kit_count(1, 7).unwrap().is_empty());
        assert_eq!(
            counts(&bench),
            [
                ("plain".into(), 1, 0),
                ("spears".into(), 7, 2),
                ("sled".into(), 7, 0)
            ]
        );
        assert_eq!(bench.kit_orders[0].kits, 7);
        assert!(bench.set_kit_count(1, 3).unwrap().is_empty());
        assert_eq!(bench.orders[1].count, 3);
        assert_eq!(bench.orders[2].count, 3);
        assert_eq!(bench.kit_orders[0].kits, 3);
    }

    /// **A part finished by lowering leaves the queue, hands back its pile, and keeps its made.**
    #[test]
    fn lowering_the_count_finishes_a_part_and_returns_its_pile() {
        let mut bench = BandBench::default();
        bench
            .enqueue_kit(KIT, 5, parts(&[("spears", 5), ("sled", 5)]))
            .unwrap();
        bench.orders[0].made = 3;
        put_pile(&mut bench, 0);
        let finished = bench.set_kit_count(1, 3).expect("sled has made 0");
        assert_eq!(finished.len(), 1);
        assert_eq!(finished[0].recipe_id, "spears");
        assert_eq!(finished[0].items.len(), 1, "the pile is handed back whole");
        assert_eq!(queue_shape(&bench), ["sled#1"]);
        assert_eq!(bench.kit_orders[0].parts[0].finished_made, 3);
        assert_eq!(bench.kit_orders[0].done(), 3);
        assert_eq!(bench.kits_made(1), Some(0));
    }

    /// **A part that finished earlier goes back inside the block, in part order, made carried over,
    /// counted once.**
    #[test]
    fn raising_the_count_requeues_a_finished_part_without_double_counting() {
        let mut bench = BandBench::default();
        bench
            .enqueue_kit(KIT, 2, parts(&[("spears", 2), ("sled", 2), ("basket", 2)]))
            .unwrap();
        bench.enqueue("plain", 1);
        bench.set_priority(0, SourcePriority::High).unwrap();
        assert!(!finish_one(&mut bench, 0));
        assert!(finish_one(&mut bench, 0), "spears done after two");
        assert_eq!(queue_shape(&bench), ["sled#1", "basket#1", "plain"]);
        assert_eq!(bench.kit_orders[0].done(), 2);
        bench.set_kit_count(1, 5).unwrap();
        assert_eq!(
            queue_shape(&bench),
            ["spears#1", "sled#1", "basket#1", "plain"],
            "back in the kit's part order, still contiguous"
        );
        assert_eq!(bench.orders[0].made, 2, "made carried over");
        assert_eq!(bench.orders[0].count, 5);
        assert_eq!(bench.orders[0].priority, SourcePriority::High);
        assert_eq!(bench.kit_orders[0].done(), 0, "no longer a finished part");
        assert_eq!(bench.kits_made(1), Some(0));
    }

    /// **The refusals, each with its reason.**
    #[test]
    fn a_kit_count_is_refused_with_a_reason() {
        let mut bench = BandBench::default();
        bench
            .enqueue_kit(KIT, 4, parts(&[("spears", 4), ("sled", 4)]))
            .unwrap();
        assert_eq!(
            bench.set_kit_count(9, 5),
            Err(BenchQueueError::NoSuchKitOrder { id: 9 })
        );
        assert_eq!(
            bench.set_kit_count(1, 0),
            Err(BenchQueueError::CountTooSmall)
        );
        bench.orders[0].made = 3;
        bench.orders[1].made = 2;
        assert_eq!(
            bench.set_kit_count(1, 2),
            Err(BenchQueueError::KitCountAtOrBelowMade { made: 2 })
        );
        assert_eq!(
            bench.set_order_count(0, 9),
            Err(BenchQueueError::KitPartCountLocked)
        );
        assert_eq!(counts(&bench)[0].1, 4, "a refusal changes nothing");
    }

    /// **A part removed singly leaves the kit's parts; a later count change does not bring it back.**
    #[test]
    fn a_removed_part_stays_removed_through_a_count_change() {
        let mut bench = BandBench::default();
        bench
            .enqueue_kit(KIT, 2, parts(&[("spears", 2), ("sled", 2)]))
            .unwrap();
        bench.remove_order(0).unwrap();
        assert_eq!(bench.kit_orders[0].parts.len(), 1);
        bench.set_kit_count(1, 6).unwrap();
        assert_eq!(queue_shape(&bench), ["sled#1"]);
    }

    /// **`kits_made` is the lowest made across the parts, finished ones included; the kit order is
    /// still pruned when its last part finishes.**
    #[test]
    fn kits_made_is_the_lowest_part_and_a_done_kit_is_pruned() {
        let mut bench = BandBench::default();
        bench
            .enqueue_kit(KIT, 2, parts(&[("spears", 2), ("sled", 2)]))
            .unwrap();
        bench.orders[1].made = 1;
        assert!(!finish_one(&mut bench, 0));
        assert!(finish_one(&mut bench, 0));
        assert_eq!(bench.kits_made(1), Some(1));
        assert!(finish_one(&mut bench, 0));
        assert!(bench.kit_orders.is_empty());
        assert_eq!(bench.kits_made(1), None);
    }

    /// The queue in RANK order ([`BandBench::ranked`]) as `recipe[#kit]` words.
    fn rank_shape(bench: &BandBench) -> Vec<String> {
        let shape = queue_shape(bench);
        bench
            .ranked()
            .into_iter()
            .map(|i| shape[i].clone())
            .collect()
    }

    /// **Every kit block is contiguous in the stored queue, and carries one priority.**
    fn assert_blocks_whole(bench: &BandBench) {
        for kit in &bench.kit_orders {
            let at: Vec<usize> = (0..bench.orders.len())
                .filter(|&i| bench.orders[i].kit_order == kit.id)
                .collect();
            assert!(
                at.windows(2).all(|w| w[1] == w[0] + 1),
                "kit {} is contiguous: {at:?}",
                kit.id
            );
            assert!(
                at.iter()
                    .all(|&i| bench.orders[i].priority == bench.orders[at[0]].priority),
                "kit {} shares one priority",
                kit.id
            );
        }
    }

    /// A bench of single orders `a b c d` (Normal), for the move cases.
    fn singles() -> BandBench {
        let mut bench = BandBench::default();
        for id in ["a", "b", "c", "d"] {
            bench.enqueue(id, 1);
        }
        bench
    }

    /// Move the single order named `id` (its stored index changes with every move).
    fn mv(bench: &mut BandBench, id: &str, priority: SourcePriority, place: usize) {
        let index = bench.orders.iter().position(|o| o.recipe_id == id).unwrap();
        bench.move_order(index, priority, place).unwrap();
        assert_blocks_whole(bench);
    }

    /// **A move within a group, both ways, across groups, into an empty group and past the end.**
    #[test]
    fn move_places_a_unit_in_a_priority_group() {
        use SourcePriority::{High, Low, Normal};
        let mut bench = singles();
        mv(&mut bench, "a", Normal, 2);
        assert_eq!(
            rank_shape(&bench),
            ["b", "c", "a", "d"],
            "down within the group"
        );
        mv(&mut bench, "a", Normal, 0);
        assert_eq!(rank_shape(&bench), ["a", "b", "c", "d"], "and back up");
        mv(&mut bench, "d", High, 0);
        assert_eq!(
            rank_shape(&bench),
            ["d", "a", "b", "c"],
            "into an empty group"
        );
        mv(&mut bench, "b", High, 0);
        assert_eq!(
            rank_shape(&bench),
            ["b", "d", "a", "c"],
            "to the front of a group"
        );
        mv(&mut bench, "b", Low, 9);
        assert_eq!(
            rank_shape(&bench),
            ["d", "a", "c", "b"],
            "into an empty Low group"
        );
        mv(&mut bench, "d", Normal, 9);
        assert_eq!(
            rank_shape(&bench),
            ["a", "c", "d", "b"],
            "past the end is the end"
        );
        mv(&mut bench, "d", Normal, 1);
        assert_eq!(
            rank_shape(&bench),
            ["a", "d", "c", "b"],
            "the place counts the moved unit out first"
        );
    }

    /// **A kit block moves between and across singles whole, and a single dropped among kits never
    /// splits one; interleaved priorities in the stored queue still rank by group.**
    #[test]
    fn move_keeps_kit_blocks_whole() {
        use SourcePriority::{High, Normal};
        let mut bench = BandBench::default();
        bench.enqueue("a", 1);
        bench
            .enqueue_kit(KIT, 2, parts(&[("spears", 2), ("sled", 2)]))
            .unwrap();
        bench.enqueue("b", 1);
        bench
            .enqueue_kit("trapping", 2, parts(&[("traps", 2), ("nets", 2)]))
            .unwrap();
        bench.set_priority(0, High).unwrap();
        bench.set_priority(4, High).unwrap();
        assert_eq!(
            rank_shape(&bench),
            ["a", "traps#2", "nets#2", "spears#1", "sled#1", "b"],
            "interleaved priorities in the stored queue rank by group, then stored order"
        );
        bench.move_kit(1, High, 1).unwrap();
        assert_eq!(
            rank_shape(&bench),
            ["a", "spears#1", "sled#1", "traps#2", "nets#2", "b"],
            "a kit lands between a single and a kit"
        );
        assert_blocks_whole(&bench);
        mv(&mut bench, "b", High, 2);
        assert_eq!(
            rank_shape(&bench),
            ["a", "spears#1", "sled#1", "b", "traps#2", "nets#2"],
            "a single dropped among kits sits between the blocks"
        );
        bench.move_kit(2, Normal, 0).unwrap();
        assert_eq!(
            rank_shape(&bench),
            ["a", "spears#1", "sled#1", "b", "traps#2", "nets#2"],
            "moving down to Normal changes nothing here: the group order is the same"
        );
        assert_blocks_whole(&bench);
    }

    /// **Each refusal, and a move that changes nothing is accepted without changing anything.**
    #[test]
    fn move_refusals_and_the_quiet_no_op() {
        use SourcePriority::Normal;
        let mut bench = singles();
        bench
            .enqueue_kit(KIT, 2, parts(&[("spears", 2), ("sled", 2)]))
            .unwrap();
        assert_eq!(
            bench.move_order(99, Normal, 0),
            Err(BenchQueueError::NoSuchOrder { len: 6 })
        );
        assert_eq!(
            bench.move_kit(9, Normal, 0),
            Err(BenchQueueError::NoSuchKitOrder { id: 9 })
        );
        assert_eq!(
            bench.move_order(4, Normal, 0),
            Err(BenchQueueError::KitPartCannotMove)
        );
        let before = queue_shape(&bench);
        bench.move_order(0, Normal, 0).unwrap();
        bench.move_kit(1, Normal, 9).unwrap();
        assert_eq!(queue_shape(&bench), before, "already there: nothing moved");
    }

    /// **Raise: within a group, across a group boundary (to the END of the next group up), and refused
    /// only at the top of High. Made rides along.**
    #[test]
    fn raise_follows_rank_order() {
        use SourcePriority::{High, Low, Normal};
        let priority_of = |bench: &BandBench, id: &str| {
            bench
                .orders
                .iter()
                .find(|o| o.recipe_id == id)
                .map(|o| o.priority)
                .unwrap()
        };
        let index_of = |bench: &BandBench, id: &str| {
            bench.orders.iter().position(|o| o.recipe_id == id).unwrap()
        };
        let mut bench = singles();
        bench.set_priority(0, High).unwrap();
        bench.set_priority(3, Low).unwrap();
        bench.orders[1].made = 7;
        assert_eq!(rank_shape(&bench), ["a", "b", "c", "d"]);
        bench.raise_order(2).unwrap();
        assert_eq!(rank_shape(&bench), ["a", "c", "b", "d"], "within Normal");
        assert_eq!(priority_of(&bench, "c"), Normal);
        let c = index_of(&bench, "c");
        bench.raise_order(c).unwrap();
        assert_eq!(
            priority_of(&bench, "c"),
            High,
            "first in Normal: next priority up"
        );
        assert_eq!(rank_shape(&bench), ["a", "c", "b", "d"], "the LAST of High");
        let c = index_of(&bench, "c");
        bench.raise_order(c).unwrap();
        assert_eq!(rank_shape(&bench), ["c", "a", "b", "d"], "within High");
        let c = index_of(&bench, "c");
        assert_eq!(bench.raise_order(c), Err(BenchQueueError::AlreadyAtHead));
        let d = index_of(&bench, "d");
        bench.raise_order(d).unwrap();
        assert_eq!(
            priority_of(&bench, "d"),
            Normal,
            "Low to Normal, last of it"
        );
        assert_eq!(rank_shape(&bench), ["c", "a", "b", "d"]);
        assert_eq!(
            bench.orders[index_of(&bench, "b")].made,
            7,
            "made is untouched"
        );
        assert_ne!(priority_of(&bench, "b"), Low);
        assert_blocks_whole(&bench);
    }

    /// **A kit raised across a group boundary lands whole, as the last of the next group up.**
    #[test]
    fn raise_kit_crosses_a_group_whole() {
        let mut bench = BandBench::default();
        bench
            .enqueue_kit(KIT, 2, parts(&[("spears", 2), ("sled", 2)]))
            .unwrap();
        bench.enqueue("a", 1);
        bench.set_priority(2, SourcePriority::High).unwrap();
        bench.raise_kit(1).unwrap();
        assert_eq!(rank_shape(&bench), ["a", "spears#1", "sled#1"]);
        assert!(bench
            .orders
            .iter()
            .filter(|o| o.kit_order == 1)
            .all(|o| o.priority == SourcePriority::High));
        assert_blocks_whole(&bench);
    }
}
