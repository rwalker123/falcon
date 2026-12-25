//! **THE WORK PARTY, AS A CARAVAN** — what a Hunt, Forage or Extract row becomes once its source
//! lies past the distance the band's own hands reach (`docs/plan_civilization_steps.md` §One work
//! party).
//!
//! # A PARTY IS NOT AN ENTITY
//!
//! It is state on the labor assignment that staffed it. An expedition is a *detached* cohort with
//! its own component and no `ResidentBand`; a work party is the opposite by design — *the workers
//! are still the band's, they are just somewhere else* — so there is no split, no move order, no
//! follow order and no merge. The sim stands the party **at the source**: a Hunt party is wherever
//! the herd is this turn, a Forage party stands on its patch, an Extract party on its deposit. The
//! row that staffed it is the row that reports it.
//!
//! # WHAT GOES HOME IS CARGO, AND A PACK IS MEASURED IN BULK
//!
//! The caravan does not know what it carries. **Cargo** is what lands at home — food on the two
//! food webs, material units on the deposit web — and **bulk** is what a pack is measured in —
//! biomass on the food webs, material units on the deposit web, where the two are one number. A
//! deposit's pack is the porter's pack over the material's weight ([`material_pack`]), so
//! wood and stone travel by exactly the rule meat does, with no material-specific path anywhere.
//!
//! # ⛔ THE LOCAL IDENTITY IS THE WHOLE POINT
//!
//! A source the band's own hands reach acquires **no party at all**, and every number on that row
//! is what it was before this module existed. Far work falls out of the same model rather than
//! sitting beside it, and that is only true while the zero-distance case is bit-for-bit unchanged.
//!
//! # WHAT DISTANCE COSTS — WALKING, AND NOTHING ELSE
//!
//! The party hunts as any hunt does. **When the take fills one hunter's pack, that hunter walks it
//! home, delivers it, walks back and rejoins the hunt**; the others keep working meanwhile. So the
//! share of the party on the road *falls out* of carry, take rate and distance rather than being a
//! tuned lever: in steady state, with a per-hunter take rate `r`, one pack `L` and a one-way walk of
//! `w` turns, the fraction working is
//!
//! ```text
//! L / (L + 2·w·r)
//! ```
//!
//! A slow-filling hunt loses almost nobody to walking; a fast-filling one loses a lot; and more
//! hunters land the first load sooner, because the first pack fills at the whole party's rate.
//!
//! **This replaced a porter fraction and a friction term**, both of which were numbers somebody
//! picked. Distance is paid in walking now, so no FRACTION is lost in transit on top — that would
//! count it twice. The supply network's friction went with the per-capita pooling (L1, #1075); a delivery between bands loses nothing in transit either.
//!
//! # WHAT THE WALK DOES COST: FOOD THAT DOES NOT KEEP THAT LONG (#706)
//!
//! **A pack rots by its walk.** Every pack carries the keeping classes of the food in it
//! ([`CargoClasses`]), and when it lands any class whose shelf life is no longer than the walk the
//! porter set out on is lost on the way — entirely, not as a share (`crate::spoilage::rots_in_transit`).
//! That is not friction under another name: it is a property of the *food* (flesh, greens, grain),
//! so the same walk costs a meat hunt everything and a nut gather nothing, and it gives a far hunt a
//! natural range that preservation extends. The landed pack is credited as income in full and the
//! rotten share debited as spoilage the same turn, so the take's one producer stays the row's
//! `actual` and the loss is the ledger's one `spoiled` term.
//!
//! # A POSTING THAT ENDS WALKS HOME — NOTHING ARRIVES AT ONCE
//!
//! **A stood-down party** (an unassign, a lapse, a herd gone or back inside the apron, a shed row,
//! `cancel_order`) becomes the band's [`HomewardWalk`]s ([`WorkParty::walk_home`]): every porter
//! carrying a pack finishes its walk, the hands at the source carry the load home over the whole
//! walk, a porter heading back out turns round, and a party still walking out walks back what it
//! has covered. Each lands when its walk ends and rots by that walk exactly as a live pack does,
//! and its hands are **away from the band until they arrive** — the list rides
//! `LaborAllocation::homeward`, outliving the row.
//!
//! # NOTHING ABOUT FEEDING IS MODELLED AT THE SOURCE
//!
//! **The home band feeds its party through its ordinary consumption**, which already charges those
//! workers wherever they stand, and supplies ride the porters' return leg. So the whole take goes
//! into the load and walks home; nothing is eaten out of it, and a party cannot be short of food
//! separately from its band.
//!
//! # NO INDIVIDUAL HUNTERS
//!
//! Nobody is simulated as a unit and nothing moves on the map. It is the codebase's ordinary
//! pattern for a fractional flow: a running total that fires an event each time it crosses a whole
//! unit (a pack), plus a short queue of the hunters currently on the road.
//!
//! # ONE STEP, SHARED BY THE TURN AND THE FORECAST
//!
//! [`WorkParty::open_turn`] and [`WorkParty::close_turn`] are the caravan's whole per-turn rule. The
//! turn calls them around its own inline take; [`forecast_caravan`] calls them around a projected
//! take, striking each landing pack for transit rot as the turn does. They are the same two
//! functions, so the forecast runs the turn's own code.

use bevy::math::UVec2;
use serde::{Deserialize, Serialize};

use crate::fauna::{HuntProjection, HuntingParty};
use crate::fauna_config::FaunaConfig;
use crate::flora_config::FloraConfig;
use crate::forage::ForageProjection;
use crate::labor_config::{ForageLaborConfig, LaborConfig};

/// **A walk of no length** — a source the band's own hands reach, or one a road covers the whole
/// way to. A pack delivers the turn it fills and nobody is ever absent.
pub const NO_WALK: u32 = 0;

/// Nobody from this party is on the road.
pub const NOBODY_ON_THE_ROAD: u32 = 0;

/// **No load is being carried home** — the wire's *next load home in* when nobody is walking a
/// pack. A walker already on the way back carries nothing and does not count.
pub const NO_LOAD_ON_THE_ROAD: u32 = 0;

/// **No load lands within the forecast's horizon** — the reply's `first_load_turn` sentinel. A turn
/// index is 1-based (`1` = next turn), so `0` cannot be confused with a real one.
pub const NO_LOAD_WITHIN_HORIZON: u32 = 0;

/// An empty load, or a walker who has handed over what they carried.
pub const NOTHING_CARRIED: f32 = 0.0;

/// A caravan with no food to keep — the deposit web's cargo is a material, and a material keeps.
pub const NO_KEEPING: Option<&'static crate::demographics_config::KeepingConfig> = None;

/// **What a load or a pack is MADE OF, by keeping class** (#706) — cargo per class, in the cargo's
/// own unit. The caravan's arithmetic runs on the scalar `cargo`; this rides beside it as the
/// composition that cargo lands as, split in the same proportion every time a pack leaves the load.
/// Empty on the deposit web, whose cargo is a material and keeps for ever.
pub type CargoClasses = std::collections::BTreeMap<String, f32>;

/// **One slice of food, by the turn it was taken** — what a pack lands as. `age` is how many turns
/// the food had kept at the source when its porter set out; it lands aged by `age + walk`
/// ([`crate::components::FoodMix::from_aged_weights`]) and a class is lost whole when its shelf life
/// is no longer than that.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct AgedCargo {
    /// Turns the food had kept when the porter left.
    pub age: u32,
    /// The cargo in this slice.
    pub cargo: f32,
    /// What that cargo is made of; empty reads as the web's fallback class at landing.
    pub classes: CargoClasses,
}

/// **FOOD AGES AT THE SOURCE** — what a load or a pack holds, as slices by the turn they were taken,
/// oldest first.
pub type AgedFood = Vec<AgedCargo>;

/// **One take's worth of the load**, FIFO by the turn it was taken: its food (with the classes), its
/// bulk and its fodder and materials. A pack takes the oldest lots first.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct Lot {
    /// Turns this lot has kept at the source (counted only while the party's walk is above nothing).
    pub age: u32,
    /// Its food cargo.
    pub cargo: f32,
    /// Its bulk, in the carry's unit.
    pub bulk: f32,
    /// What the cargo is made of, by keeping class.
    pub classes: CargoClasses,
    /// Its fodder and materials.
    pub goods: CarriedGoods,
}

impl Lot {
    /// Nothing left in it.
    fn is_empty(&self) -> bool {
        self.bulk <= NOTHING_CARRIED && self.cargo <= NOTHING_CARRIED && self.goods.is_empty()
    }

    /// **Take `share` of this lot** (`0..1`) out as a lot of its own, the same split every part of
    /// it gets. A share of the whole takes everything.
    fn take_share(&mut self, share: f32) -> Lot {
        if share >= WHOLE_LOAD {
            return std::mem::take(self);
        }
        let cargo = self.cargo * share;
        let bulk = self.bulk * share;
        let classes = scaled_classes(&self.classes, share);
        for (class, amount) in &classes {
            if let Some(held) = self.classes.get_mut(class) {
                *held = (*held - amount).max(NOTHING_CARRIED);
            }
        }
        self.cargo = (self.cargo - cargo).max(NOTHING_CARRIED);
        self.bulk = (self.bulk - bulk).max(NOTHING_CARRIED);
        Lot {
            age: self.age,
            cargo,
            bulk,
            classes,
            goods: self.goods.take_share(share),
        }
    }
}

/// The food of `lots`, as slices by age (lots of one age merged).
fn aged_food_of(lots: &[Lot]) -> AgedFood {
    let mut aged: AgedFood = Vec::new();
    for lot in lots.iter().filter(|lot| lot.cargo > NOTHING_CARRIED) {
        match aged.iter_mut().find(|slice| slice.age == lot.age) {
            Some(slice) => {
                slice.cargo += lot.cargo;
                merge_classes(&mut slice.classes, &lot.classes);
            }
            None => aged.push(AgedCargo {
                age: lot.age,
                cargo: lot.cargo,
                classes: lot.classes.clone(),
            }),
        }
    }
    aged
}

/// Every lot's fodder and materials, merged.
fn goods_of(lots: &[Lot]) -> CarriedGoods {
    let mut goods = CarriedGoods::default();
    for lot in lots {
        goods.merge(&lot.goods);
    }
    goods
}

/// **One pack that reached home this turn**, with the walk it was carried on and the age its food
/// had kept when it set out — the facts the transit rot reads.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct LandedPack {
    /// The one-way walk the porter set out on, in turns. [`NO_WALK`] for a pack landed without
    /// being walked (a local load, or a road the whole way).
    pub walk_turns: u32,
    /// The cargo it carried.
    pub cargo: f32,
    /// **What that cargo is made of, by the age it had kept at departure.** Empty reads as one slice
    /// of the whole cargo, fresh, in the web's fallback class.
    pub aged: AgedFood,
    /// **The pack's bulk** — what it weighed in the carry's unit, whatever its cargo is worth.
    pub bulk: f32,
    /// **Its fodder and materials** (#706) — landed with it, never rotted.
    pub goods: CarriedGoods,
}

impl LandedPack {
    /// A pack of `lots` that walked `walk_turns`.
    fn of_lots(walk_turns: u32, lots: &[Lot]) -> Self {
        Self {
            walk_turns,
            cargo: lots.iter().map(|lot| lot.cargo).sum(),
            aged: aged_food_of(lots),
            bulk: lots.iter().map(|lot| lot.bulk).sum(),
            goods: goods_of(lots),
        }
    }
}

/// `classes × share`, the part of a composition a fraction of its cargo carries.
fn scaled_classes(classes: &CargoClasses, share: f32) -> CargoClasses {
    classes
        .iter()
        .map(|(class, amount)| (class.clone(), amount * share))
        .collect()
}

/// Add `from` into `into`, class by class.
fn merge_classes(into: &mut CargoClasses, from: &CargoClasses) {
    for (class, amount) in from {
        *into.entry(class.clone()).or_insert(NOTHING_CARRIED) += amount;
    }
}

/// ⛔ **WHAT A PACK CARRIES BESIDES FOOD** (#706) — a forage take's fodder and flora materials, a
/// hunt's or pen's hide, bone, sinew and fleece, riding the load and every pack in the same
/// proportion as the food, and landing at home when the pack does. They do not rot. The deposit
/// web's material is the pack's cargo itself and never rides here.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct CarriedGoods {
    /// Fodder (hay) — what lands in the band's `FODDER` store.
    pub fodder: f32,
    /// Each material at its exact reading — what lands through `LocalStore::deposit_material`, the
    /// one deposit a caravan's material makes.
    pub materials: Vec<CarriedMaterial>,
}

/// **One material in a pack, at one reading** — the arguments `LocalStore::deposit_material` takes,
/// carried until the pack lands.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct CarriedMaterial {
    pub material: String,
    pub band: crate::materials_config::BandKey,
    pub characteristics: std::collections::BTreeMap<String, f32>,
    pub amount: f32,
}

impl CarriedGoods {
    /// Nothing in it.
    pub fn is_empty(&self) -> bool {
        self.fodder <= NOTHING_CARRIED
            && self
                .materials
                .iter()
                .all(|carried| carried.amount <= NOTHING_CARRIED)
    }

    /// Add `other` in — one entry per material at one reading, so a load filled turn after turn off
    /// one basket holds one entry per material it yields.
    pub fn merge(&mut self, other: &CarriedGoods) {
        self.fodder += other.fodder;
        for carried in &other.materials {
            match self.materials.iter_mut().find(|held| {
                held.material == carried.material
                    && held.band == carried.band
                    && held.characteristics == carried.characteristics
            }) {
                Some(held) => held.amount += carried.amount,
                None => self.materials.push(carried.clone()),
            }
        }
    }

    /// **Take `share` of everything out**, for one pack — the same split the food's classes get.
    pub fn take_share(&mut self, share: f32) -> CarriedGoods {
        let fodder = self.fodder * share;
        self.fodder = (self.fodder - fodder).max(NOTHING_CARRIED);
        let mut materials = Vec::new();
        for held in &mut self.materials {
            let amount = held.amount * share;
            held.amount = (held.amount - amount).max(NOTHING_CARRIED);
            materials.push(CarriedMaterial {
                amount,
                ..held.clone()
            });
        }
        self.materials.retain(|held| held.amount > NOTHING_CARRIED);
        CarriedGoods { fodder, materials }
    }
}

/// The whole of a load or pack — [`CarriedGoods::take_share`] of this takes all of it.
const WHOLE_LOAD: f32 = 1.0;

/// **ONE HUNTER ON THE ROAD** — out with a pack, or on the way back without one.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct Walker {
    /// **The one-way walk this hunter set out on**, in turns. It is fixed at dispatch: a herd that
    /// drifts further changes the *next* porter's walk, never the one already on the road.
    pub walk_turns: u32,
    /// Turns since this hunter left the party with the pack.
    pub turns_out: u32,
    /// **The pack**, as lots in the order they were taken, each carrying the age its food had kept
    /// when the porter left. Handed to the home band when `turns_out` reaches `walk_turns`, and
    /// empty on the way back.
    pub lots: Vec<Lot>,
}

impl Walker {
    /// The cargo in the pack — what goes home: food on the two food webs, material units on the
    /// deposit web.
    pub fn cargo(&self) -> f32 {
        self.lots.iter().map(|lot| lot.cargo).sum()
    }

    /// The pack's bulk, in the carry's unit.
    pub fn bulk(&self) -> f32 {
        self.lots.iter().map(|lot| lot.bulk).sum()
    }

    /// Still walking a load home — the pack has not been handed over yet.
    fn carrying(&self) -> bool {
        self.turns_out < self.walk_turns
    }

    /// **Back with the party.** Out for the whole round trip — `2 · walk_turns` turns absent — and
    /// present for the take on the turn after it.
    fn rejoined(&self) -> bool {
        self.turns_out > 2 * self.walk_turns
    }
}

/// **WHERE A BAND'S WORKERS ARE STANDING WHEN THEY ARE NOT STANDING WITH THE BAND** — one per far
/// Hunt/Forage/Extract row, on the row that staffed it.
///
/// The geometry ([`Self::position`], [`Self::walk_tiles`], [`Self::walk_turns`]) and the crew are
/// **restamped every turn** from the source's live position, which is why a Hunt party follows its
/// herd without a follow order. The caravan's own state — the walk out, the load and the road — is
/// carried from turn to turn and is what makes this a pipeline rather than a trip.
///
/// It is **outside [`crate::components::LaborAssignment`]'s equality** for `last_yields`' reason:
/// where the workers are standing is a fact about the world, not about the order the player gave.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct WorkParty {
    /// **The tile the workers stand on** — the source's own position, re-read every turn.
    pub position: UVec2,
    /// Every hand this posting holds — the row's `workers`, at the source and on the road alike.
    pub workers: u32,
    /// **THE ONE-WAY WALK, IN TILES** ([`walk_tiles`]) — measured from the band's apron and
    /// shortened by any road between the band and the source.
    pub walk_tiles: u32,
    /// The same walk in turns ([`walk_turns`]) — what the next porter to leave will walk.
    pub walk_turns: u32,
    /// **Turns of the walk out still to go.** The whole party walks out once, when it is posted:
    /// `walk_turns` turns with no take. It is never re-raised — a herd that drifts further out
    /// changes the next porter's walk, not a second walk out.
    pub walk_out_remaining: u32,
    /// **THE LOAD** — take gathered at the source and not yet carried, as lots in the order they
    /// were taken (FIFO: a pack takes the oldest first). Each lot is measured in **bulk** — the unit
    /// a pack is measured in: biomass on the two food webs, material units on the deposit web — and
    /// carries its food cargo, its keeping classes and the turns it has kept at the source.
    pub load: Vec<Lot>,
    /// **Food that rotted in the load before a porter could carry it**, this turn — never income, so
    /// no ledger term; the forecast counts it in its spoiled figure. Transient.
    #[serde(skip)]
    pub rotted_at_source: f32,
    /// **THE WHOLE HEADS THE ROW'S KEEPING NEEDS** — `ceil` of the row's fractional keeping hands
    /// ([`Self::keeping_heads_of`]), restamped every turn by whoever steps the party (the labor
    /// pass, the seed, the query). A site's keepers stay at the site: no porter leaves while the
    /// hands present are no more than this ([`Self::close_turn_classed`]). `0` on a row that keeps
    /// nothing, which sends porters exactly as it always did. Transient, like the geometry.
    #[serde(skip)]
    pub keep_heads: u32,
    /// **THE HUNTERS ON THE ROAD** — at most the party, in the order they left.
    pub on_the_road: Vec<Walker>,
    /// **THE PER-TURN RATE ARRIVING AT THE HOME BAND** — the cargo home per turn over the forecast
    /// horizon, stepped from this party's state ([`forecast_caravan`]). The number the work row
    /// prints, so a near row and a far row are comparable figures on one board. **Net of transit
    /// rot** (#706): a pack whose class rots on the walk lands nothing here.
    pub net_rate_home: f32,
    /// **THE PER-TURN RATE LOST ON THE WALK HOME** (#706) — what the same forecast's landing packs
    /// lose to transit rot, averaged over the same turns. `net_rate_home + spoiled_rate_home` is
    /// what the porters carry in.
    pub spoiled_rate_home: f32,
    /// **The shortest shelf life among the classes this row's cargo is made of that rot on this
    /// walk**, in turns — `0` when nothing rots. The number a "keeps N turns, walk is M" line reads.
    pub transit_keeps_turns: f32,
    /// **THE FODDER PER TURN ARRIVING HOME** (#706) — `net_rate_home`'s twin for a far forage row's
    /// hay, off the same forecast ([`CaravanForecast::fodder_rate_home`]): smoothed, where the row's
    /// per-turn `fodder` reads only what landed.
    pub fodder_rate_home: f32,
    /// **THE MATERIALS PER TURN ARRIVING HOME**, one row per material id, off the same forecast — a
    /// basket's, or a hunt's hide, bone and sinew.
    pub materials_rate_home: Vec<crate::materials_config::MaterialPayoff>,
    /// **UNITS ONE PACK CARRIES** on the deposit web (the haul carry over the material's weight),
    /// stamped by the extract arm each turn; `0` on the two food webs, whose pack is in biomass.
    pub pack_units: f32,
    /// **TURNS UNTIL THE NEXT LANDING** — the forecast's [`CaravanForecast::first_load_turn`], so it
    /// counts the wait for a pack to fill as well as the walk; [`NO_LOAD_WITHIN_HORIZON`] when none
    /// lands within the horizon. Restamped every turn.
    pub load_home_in: u32,
}

/// **What a caravan's cargo is made of, and how long each part keeps** (#706) — what the forecast
/// needs to strike transit rot on every landing pack. `shares` are fractions of the cargo by keeping
/// class (summing to 1); the deposit web carries none and is forecast with no rot at all.
#[derive(Debug, Clone)]
pub struct TransitRot<'a> {
    pub keeping: &'a crate::demographics_config::KeepingConfig,
    pub shares: CargoClasses,
    /// **What the home band eats of this cargo each turn**, in food - the most a pack that lands
    /// already aged by its walk can be eaten at before it expires ([`TransitRot::eaten_at`]).
    /// [`NOTHING_CAPS_THE_MEAL`] for the walk's rot alone, which is what a ROW displays; the capped
    /// reading is the figure everything that VALUES the source reads ([`CaravanForecast::eaten_fraction`]).
    pub meals_per_turn: f32,
}

/// [`TransitRot::meals_per_turn`] when nothing caps what the band eats: an aged pack is then lost
/// only where its walk outlasts its class's shelf life.
pub const NOTHING_CAPS_THE_MEAL: f32 = f32::INFINITY;

/// [`CaravanForecast::eaten_fraction`] when the band eats everything the row lands.
pub const ALL_OF_IT_IS_EATEN: f32 = 1.0;

/// No transit rot — the deposit web's cargo is a material, and a material keeps.
pub const NO_TRANSIT_ROT: Option<&TransitRot<'static>> = None;

impl TransitRot<'_> {
    /// One class, the whole cargo.
    pub fn single<'a>(
        keeping: &'a crate::demographics_config::KeepingConfig,
        class: &str,
    ) -> TransitRot<'a> {
        TransitRot {
            keeping,
            shares: std::iter::once((class.to_string(), WHOLE_CARGO)).collect(),
            meals_per_turn: NOTHING_CAPS_THE_MEAL,
        }
    }

    /// **A herd's cargo**: its species' one keeping class (the kill fallback where the species names
    /// none), the whole cargo. The one constructor the hunt forecast and the chief's food ranking share.
    pub fn of_herd<'a>(
        keeping: &'a crate::demographics_config::KeepingConfig,
        fauna: &FaunaConfig,
        species: &str,
    ) -> TransitRot<'a> {
        let class = fauna
            .keeping_for(species)
            .unwrap_or(&keeping.kill_fallback_class);
        TransitRot::single(keeping, class)
    }

    /// **A forage patch's cargo**: the basket's classes, decomposed as the take site credits them
    /// ([`crate::forage::patch_food_mix`]). The one constructor the forage forecast and the chief's
    /// food ranking share.
    pub fn of_patch<'a>(
        keeping: &'a crate::demographics_config::KeepingConfig,
        patch: &crate::forage::ForagePatch,
        tile_composition: &[crate::flora_config::FloraShare],
        flora: &FloraConfig,
        forage: &ForageLaborConfig,
        take_species: &crate::components::TakeSelection,
    ) -> TransitRot<'a> {
        let one_unit = crate::scalar::scalar_one();
        TransitRot {
            keeping,
            shares: crate::forage::patch_food_mix(
                patch,
                tile_composition,
                flora,
                forage,
                take_species,
                one_unit,
                keeping,
            )
            .iter()
            .map(|(class, share)| (class.to_string(), share.to_f32()))
            .collect(),
            meals_per_turn: NOTHING_CAPS_THE_MEAL,
        }
    }

    /// The same cargo for a band that eats `meals_per_turn` of it a turn.
    pub fn eaten_at(mut self, meals_per_turn: f32) -> Self {
        self.meals_per_turn = meals_per_turn;
        self
    }

    /// **THE PART OF A LANDING PACK THE LARDER KEEPS** - the pack is aged by the time its food kept
    /// at the source plus its walk when it lands (`systems::labor::land_food_home`), so a class with
    /// `shelf` turns of life has `shelf - age - walk` meals left to be eaten at, and what the band
    /// cannot eat at `meals_per_turn` in them rots with it (the band's spoilage, which a ROW does
    /// not display: its own reading passes [`NOTHING_CAPS_THE_MEAL`]). A class whose shelf life is
    /// no longer than that age is lost whole ([`crate::spoilage::rots_in_transit`], the rule the
    /// landing applies); a pack of no age lands fresh and is capped by nothing. A class the table
    /// does not carry never ages. A pack naming no slice reads as this cargo's own shares, fresh.
    pub fn kept_of_landed(&self, pack: &LandedPack) -> f32 {
        let fresh_shares;
        let slices: &[AgedCargo] = if pack.aged.is_empty() {
            fresh_shares = [AgedCargo {
                age: NO_WALK,
                cargo: pack.cargo,
                classes: scaled_classes(&self.shares, pack.cargo),
            }];
            &fresh_shares
        } else {
            &pack.aged
        };
        slices
            .iter()
            .flat_map(|slice| {
                let shares_of;
                let classes = if slice.classes.is_empty() {
                    shares_of = scaled_classes(&self.shares, slice.cargo);
                    &shares_of
                } else {
                    &slice.classes
                };
                classes
                    .iter()
                    .map(|(class, carried)| {
                        let aged = slice.age + pack.walk_turns;
                        if crate::spoilage::rots_in_transit(class, aged, self.keeping) {
                            return NOTHING_CARRIED;
                        }
                        match crate::spoilage::base_shelf_life(self.keeping, class) {
                            Some(shelf) if aged > NO_WALK => {
                                carried.min(self.meals_per_turn * (shelf - aged as f32))
                            }
                            _ => *carried,
                        }
                    })
                    .collect::<Vec<f32>>()
            })
            .sum::<f32>()
            .min(pack.cargo)
    }

    /// The share of a pack's cargo that rots on a walk of `walk_turns` —
    /// [`crate::spoilage::rots_in_transit`] per class, the rule the turn's landing applies.
    pub fn rotten_share(&self, walk_turns: u32) -> f32 {
        self.shares
            .iter()
            .filter(|(class, _)| crate::spoilage::rots_in_transit(class, walk_turns, self.keeping))
            .map(|(_, share)| *share)
            .sum::<f32>()
            .min(WHOLE_CARGO)
    }

    /// The shortest shelf life among the classes that rot on a walk of `walk_turns`, or
    /// [`NOTHING_ROTS_ON_THE_WALK`].
    pub fn keeps_turns(&self, walk_turns: u32) -> f32 {
        self.shares
            .iter()
            .filter(|(class, share)| {
                **share > NOTHING_CARRIED
                    && crate::spoilage::rots_in_transit(class, walk_turns, self.keeping)
            })
            .filter_map(|(class, _)| crate::spoilage::base_shelf_life(self.keeping, class))
            .fold(None, |shortest: Option<f32>, life| {
                Some(shortest.map_or(life, |s| s.min(life)))
            })
            .unwrap_or(NOTHING_ROTS_ON_THE_WALK)
    }
}

/// The whole of a cargo, as a share.
const WHOLE_CARGO: f32 = 1.0;

/// [`WorkParty::transit_keeps_turns`] when no class of the cargo rots on the walk.
pub const NOTHING_ROTS_ON_THE_WALK: f32 = 0.0;

/// **WHAT THE SOURCE GAVE UP THIS TURN** — the take of the hunters present, in the two units the
/// caravan reads: **cargo** (what goes home — food on the two food webs, material units on the
/// deposit web) and **bulk** (what a pack is measured in — biomass on the food webs, material units
/// on the deposit web, where the two are one number).
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct SourceTake {
    pub cargo: f32,
    pub bulk: f32,
}

/// **The top of a caravan turn** ([`WorkParty::open_turn`]): what walked in, and who is left to work.
#[derive(Debug, Clone, PartialEq)]
pub struct TurnOpen {
    /// Cargo the walkers handed to the home band this turn.
    pub delivered: f32,
    /// **Each pack those walkers handed over**, with the walk it came on — what the transit rot
    /// reads. Their cargo sums to [`Self::delivered`].
    pub packs: Vec<LandedPack>,
    /// **The hunters at the source** — the crew the take is priced at. `0` while the party is still
    /// walking out.
    pub present: u32,
}

impl WorkParty {
    /// **Post a party at `position`.** Nothing is loaded, nobody is on the road, and the walk out
    /// starts now.
    pub fn posted(position: UVec2, walk_tiles: u32, walk_turns: u32) -> Self {
        Self {
            position,
            walk_tiles,
            walk_turns,
            walk_out_remaining: walk_turns,
            ..Self::default()
        }
    }

    /// **Restamp the geometry and the crew from today's world.** The caravan's own state — the walk
    /// out, the load, the road — is left exactly as it was.
    pub fn restamp(&mut self, position: UVec2, workers: u32, walk_tiles: u32, walk_turns: u32) {
        self.position = position;
        self.workers = workers;
        self.walk_tiles = walk_tiles;
        self.walk_turns = walk_turns;
    }

    /// **The whole heads a row's keeping needs** — the fractional keeping hands rounded UP, so a
    /// sliver of keeping still holds one hand at the site. `0` for no keeping.
    pub fn keeping_heads_of(keep_hands: f32) -> u32 {
        keep_hands.max(crate::fauna::NO_HANDS).ceil() as u32
    }

    /// This party with its keepers stamped from the row's fractional keeping hands.
    pub fn keeping(mut self, keep_hands: f32) -> Self {
        self.keep_heads = Self::keeping_heads_of(keep_hands);
        self
    }

    /// Is the whole party still on its walk out?
    pub fn is_walking_out(&self) -> bool {
        self.walk_out_remaining > NO_WALK
    }

    /// **Hunters on the road, this turn** — out with a pack or on the way back. Live: it moves `0,
    /// 1, 1, 0, 2…` as packs fill and hunters rejoin, and that is the honest reading.
    pub fn hunters_on_the_road(&self) -> u32 {
        self.on_the_road.len() as u32
    }

    /// The hunters at the source — every hand not on the road, and nobody while walking out.
    pub fn hunters_present(&self) -> u32 {
        if self.is_walking_out() {
            return NOBODY_ON_THE_ROAD;
        }
        self.workers.saturating_sub(self.hunters_on_the_road())
    }

    /// **Turns until the soonest pack on the road reaches home**, or [`NO_LOAD_ON_THE_ROAD`] when
    /// nobody is carrying one.
    pub fn next_load_home_in(&self) -> u32 {
        self.on_the_road
            .iter()
            .filter(|walker| walker.carrying())
            .map(|walker| walker.walk_turns - walker.turns_out)
            .min()
            .unwrap_or(NO_LOAD_ON_THE_ROAD)
    }

    /// **STEPS 1 AND 2 OF A CARAVAN TURN** — advance the road, then the walk out.
    ///
    /// 1. Every walker takes a step. One who reaches home hands over the pack; one back from the
    ///    whole round trip rejoins the party.
    /// 2. A party still walking out counts one turn of it off and has nobody at the source.
    pub fn open_turn(&mut self) -> TurnOpen {
        // **The rot tally is this turn's alone**: a new turn starts it at nothing, so the live
        // party never carries past rot into a forecast clone, which would count it again.
        self.rotted_at_source = NOTHING_CARRIED;
        let mut delivered = NOTHING_CARRIED;
        let mut packs = Vec::new();
        // **Food ages at the source**: every lot in the load keeps one more turn. A walk of no length
        // lands at once and ages nothing.
        if self.walk_turns > NO_WALK {
            for lot in self.load.iter_mut() {
                lot.age += 1;
            }
        }
        for walker in self.on_the_road.iter_mut() {
            walker.turns_out += 1;
            if walker.turns_out == walker.walk_turns {
                let lots = std::mem::take(&mut walker.lots);
                let pack = LandedPack::of_lots(walker.walk_turns, &lots);
                delivered += pack.cargo;
                packs.push(pack);
            }
        }
        self.on_the_road.retain(|walker| !walker.rejoined());
        if self.is_walking_out() {
            self.walk_out_remaining -= 1;
            return TurnOpen {
                delivered,
                packs,
                present: NOBODY_ON_THE_ROAD,
            };
        }
        TurnOpen {
            delivered,
            packs,
            present: self.hunters_present(),
        }
    }

    /// The cargo in the load — take gathered and not yet carried.
    pub fn load_cargo(&self) -> f32 {
        self.load.iter().map(|lot| lot.cargo).sum()
    }

    /// The load's bulk, in the carry's unit.
    pub fn load_bulk(&self) -> f32 {
        self.load.iter().map(|lot| lot.bulk).sum()
    }

    /// The fodder in the load.
    pub fn load_fodder(&self) -> f32 {
        self.load.iter().map(|lot| lot.goods.fodder).sum()
    }

    /// **Take what rotted at the source this turn**, leaving nothing behind.
    pub fn take_rotted_at_source(&mut self) -> f32 {
        std::mem::take(&mut self.rotted_at_source)
    }

    /// **FOOD THAT CAN NO LONGER BE SAVED ROTS WHERE IT LIES** — every food class in the load whose
    /// shelf life is no longer than `age + walk` would be lost on landing whoever carried it, so it
    /// is dropped from the load now. It was never income: no ledger term answers for it, and the
    /// forecast counts it in its spoiled figure. A walk of no length rots nothing.
    fn rot_the_load(&mut self, keeping: &crate::demographics_config::KeepingConfig) {
        if self.walk_turns == NO_WALK {
            return;
        }
        let walk = self.walk_turns;
        let mut rotted = NOTHING_CARRIED;
        for lot in self.load.iter_mut() {
            let cargo_before = lot.cargo;
            if cargo_before <= NOTHING_CARRIED {
                continue;
            }
            let lost: Vec<(String, f32)> = lot
                .classes
                .iter()
                .filter(|(class, _)| {
                    crate::spoilage::rots_in_transit(class, lot.age + walk, keeping)
                })
                .map(|(class, amount)| (class.clone(), *amount))
                .collect();
            for (class, amount) in lost {
                lot.classes.remove(&class);
                lot.cargo = (lot.cargo - amount).max(NOTHING_CARRIED);
                // The rotten food's bulk leaves with it; a lot that also carries fodder or materials
                // keeps its bulk, so what rides with the food still fills a pack and walks home.
                if lot.goods.is_empty() {
                    lot.bulk = (lot.bulk - lot.bulk * (amount / cargo_before)).max(NOTHING_CARRIED);
                }
                rotted += amount;
            }
        }
        self.rotted_at_source += rotted;
        self.load.retain(|lot| !lot.is_empty());
    }

    /// **Would waiting one more turn lose the oldest food lot on landing?** — some class in the
    /// oldest food lot is saved today (`shelf > age + walk`) and lost tomorrow
    /// (`shelf <= age + 1 + walk`). Materials and fodder never rot and never ask.
    fn oldest_food_is_about_to_be_lost(
        &self,
        keeping: &crate::demographics_config::KeepingConfig,
    ) -> bool {
        if self.walk_turns == NO_WALK {
            return false;
        }
        let Some(lot) = self.load.iter().find(|lot| lot.cargo > NOTHING_CARRIED) else {
            return false;
        };
        let landed_aged = (lot.age + self.walk_turns) as f32;
        lot.classes
            .iter()
            .filter(|(_, amount)| **amount > NOTHING_CARRIED)
            .filter_map(|(class, _)| crate::spoilage::base_shelf_life(keeping, class))
            .any(|shelf| shelf > landed_aged && shelf <= landed_aged + 1.0)
    }

    /// **Fill one pack off the load, oldest lots first**, up to `room` of bulk.
    fn take_pack(&mut self, room: f32) -> Vec<Lot> {
        let mut pack = Vec::new();
        let mut room = room;
        while room > NOTHING_CARRIED && !self.load.is_empty() {
            let lot_bulk = self.load[0].bulk;
            if lot_bulk <= room {
                pack.push(self.load.remove(0));
                room -= lot_bulk;
            } else {
                let share = room / lot_bulk;
                pack.push(self.load[0].take_share(share));
                room = NOTHING_CARRIED;
            }
        }
        self.load.retain(|lot| !lot.is_empty());
        pack
    }

    /// **STEPS 4 AND 5 OF A CARAVAN TURN** — the take is loaded, then the packs go. Returns the cargo
    /// that landed home this turn without being walked (a walk of no length).
    ///
    /// 4. **The whole take goes into the load.** Nothing is eaten out of it at the source: the home
    ///    band feeds its party through its ordinary consumption, and supplies ride the porters'
    ///    return leg (see the module doc).
    /// 5. **While the load holds a pack and a hunter is at the source, one hunter leaves with one
    ///    pack.** Departures therefore never exceed the hunters present. On a walk of no length the
    ///    pack lands this turn and nobody leaves at all.
    ///
    /// `pack_bulk` is one hunter's carry, seated by the web's own rule
    /// ([`crate::fauna::one_pack_biomass`] on the animal web, continuous on the plant web, the porter's
    /// pack over the material's weight on the deposit web — [`material_pack`]). What one
    /// pack cannot hold stays in the load for the next porter — nobody walks away from it, so
    /// nothing is wasted. An unbounded carry takes the whole load.
    pub fn close_turn(&mut self, take: SourceTake, pack_bulk: f32) -> f32 {
        self.close_turn_classed(
            take,
            &CargoClasses::new(),
            &CarriedGoods::default(),
            pack_bulk,
            NO_KEEPING,
        )
        .map_or(NOTHING_CARRIED, |pack| pack.cargo)
    }

    /// **[`Self::close_turn`] with the take's keeping classes** (#706) — the take site's form. The
    /// take joins the load as a lot of its own, and every pack that leaves carries its share of it.
    /// The pack landed without a walk (if any) comes back whole, classes and all, so the take site
    /// can credit it by class; its cargo is exactly what [`Self::close_turn`] returns.
    ///
    /// `goods` are the take's fodder and materials (#706): they join the lot and leave in every
    /// pack in the same proportion as its bulk, so they land when the pack does.
    ///
    /// ⛔ **FOOD AGES AT THE SOURCE, AND A PORTER LEAVES BEFORE IT SPOILS.** With `keeping` (the food
    /// webs), food in the load that could no longer be saved (`shelf <= age + walk`) rots where it
    /// lies ([`Self::rotted_at_source`]), and while a hand is present a porter leaves with a
    /// part-full pack — the oldest lots, up to one pack — when waiting one more turn would lose the
    /// oldest food lot on landing. Otherwise a porter waits for a full pack.
    pub fn close_turn_classed(
        &mut self,
        take: SourceTake,
        classes: &CargoClasses,
        goods: &CarriedGoods,
        pack_bulk: f32,
        keeping: Option<&crate::demographics_config::KeepingConfig>,
    ) -> Option<LandedPack> {
        // A take worth no cargo at all (an inedible quarry, a fibre crop) still loads its bulk —
        // the porters walk it whatever it is worth.
        let fresh = Lot {
            age: NO_WALK,
            cargo: take.cargo.max(NOTHING_CARRIED),
            bulk: take.bulk.max(NOTHING_CARRIED),
            classes: classes.clone(),
            goods: goods.clone(),
        };
        if !fresh.is_empty() {
            match self.load.last_mut() {
                Some(newest) if newest.age == NO_WALK => {
                    newest.cargo += fresh.cargo;
                    newest.bulk += fresh.bulk;
                    merge_classes(&mut newest.classes, &fresh.classes);
                    newest.goods.merge(&fresh.goods);
                }
                _ => self.load.push(fresh),
            }
        }
        if let Some(keeping) = keeping {
            self.rot_the_load(keeping);
        }

        let mut landed_lots: Vec<Lot> = Vec::new();
        let mut landed_now = false;
        let mut present = self.hunters_present();
        if pack_bulk > NOTHING_CARRIED {
            while present > NOBODY_ON_THE_ROAD {
                // ⛔ **A SITE'S KEEPERS STAY AT THE SITE.** Keeping is paid only by the hands at
                // the source, so a porter never leaves while the hands present are no more than
                // the row's keeping heads; the load waits for a gatherer or spoils at the source.
                if self.walk_turns != NO_WALK && present <= self.keep_heads {
                    break;
                }
                let load = self.load_bulk();
                let full = load > NOTHING_CARRIED && (!pack_bulk.is_finite() || load >= pack_bulk);
                let leaves_early = !full
                    && !self.load.is_empty()
                    && keeping.is_some_and(|keeping| self.oldest_food_is_about_to_be_lost(keeping));
                if !full && !leaves_early {
                    break;
                }
                let lots = self.take_pack(pack_bulk);
                if lots.is_empty() {
                    break;
                }
                if self.walk_turns == NO_WALK {
                    landed_lots.extend(lots);
                    landed_now = true;
                    continue;
                }
                self.on_the_road.push(Walker {
                    walk_turns: self.walk_turns,
                    turns_out: 0,
                    lots,
                });
                present -= 1;
            }
        }
        landed_now.then(|| LandedPack::of_lots(NO_WALK, &landed_lots))
    }

    /// **ONE WHOLE CARAVAN TURN around a take `take` prices at the hunters present** — exactly [`Self::open_turn`] → the take → [`Self::close_turn`], which is the
    /// turn's own sequence. Returns everything credited home this turn and whether a load landed.
    pub fn step(&mut self, pack_bulk: f32, take: impl FnOnce(u32) -> SourceTake) -> (f32, bool) {
        let open = self.open_turn();
        let taken = take(open.present);
        let landed_now = self.close_turn(taken, pack_bulk);
        let home = open.delivered + landed_now;
        (home, home > NOTHING_CARRIED)
    }

    /// ⛔ **THE PARTY, STOOD DOWN, WALKING HOME** — what an unassign, an abandon, a lapse, a shed
    /// and `cancel_order` all turn a posting into. Nothing arrives at once:
    ///
    /// - **a porter carrying a pack** finishes its walk (`walk_turns − turns_out` turns) and lands
    ///   it, rotting by the walk it set out on;
    /// - **a porter heading back out empty** turns round and walks back the way it has come
    ///   (`turns_out − walk_turns` turns);
    /// - **the hands at the source** carry the load home over the whole walk, and it rots by that
    ///   walk. **A load with no hand at the source (every porter on the road) is ABANDONED there** —
    ///   nobody carries it, so it never lands. It was never income nor in the larder, so no ledger
    ///   term (and no spoilage) answers for it;
    /// - **a party still walking out** turns round and walks back the turns it has covered, empty.
    ///
    /// Every hand is away from the band until its walk ends. A group already home (a porter that
    /// landed this very turn, a party posted and stood down before it took a step) is not listed:
    /// it is back now.
    pub fn walk_home(self, target: &crate::components::LaborTarget) -> Vec<HomewardWalk> {
        let mut walks = Vec::new();
        if self.is_walking_out() {
            walks.push(HomewardWalk::empty_handed(
                target,
                self.workers,
                self.walk_turns.saturating_sub(self.walk_out_remaining),
            ));
        } else {
            let at_the_source = self.hunters_present();
            let source_cargo = self.load_cargo();
            let source_aged = aged_food_of(&self.load);
            let source_goods = goods_of(&self.load);
            for walker in self.on_the_road {
                walks.push(HomewardWalk::of_porter(target, walker));
            }
            // Cargo walks only with a carrier: no hand at the source, no source group, and the
            // leftover load — food, fodder and materials alike — stays where it is.
            if at_the_source > NOBODY_ON_THE_ROAD {
                walks.push(HomewardWalk {
                    target: target.clone(),
                    workers: at_the_source,
                    turns_left: self.walk_turns,
                    walk_turns: self.walk_turns,
                    cargo: source_cargo,
                    aged: source_aged,
                    goods: source_goods,
                    rejoins_row: WALKS_PLAIN,
                });
            }
        }
        walks.retain(HomewardWalk::is_on_the_road);
        walks
    }

    /// ⛔ **A CREW CUT SHORT OF ZERO SENDS THE DROPPED HANDS WALKING HOME** — `workers → to`, `to`
    /// above zero (zero is a stand-down, [`Self::walk_home`]). Nobody is back in the band at once:
    ///
    /// - **the hands at the source go first**, each walking the whole walk home carrying nothing —
    ///   the load stays with those who remain; the site's keepers ([`Self::keep_heads`]) are the
    ///   last of them to go;
    /// - past them, **porters on the road**, nearest home first: one carrying a pack finishes its
    ///   walk and lands it but does not walk back out; one heading back out empty turns round;
    /// - a party **still walking out** sends the dropped hands back the turns it has covered.
    ///
    /// Answers the walks home; the party keeps `to` hands. A crew raise is not a cut and returns
    /// nothing.
    pub fn cut_crew(
        &mut self,
        to: u32,
        target: &crate::components::LaborTarget,
    ) -> Vec<HomewardWalk> {
        if to >= self.workers {
            return Vec::new();
        }
        let dropped = self.workers - to;
        let mut walks = Vec::new();
        if self.is_walking_out() {
            walks.push(HomewardWalk::empty_handed(
                target,
                dropped,
                self.walk_turns.saturating_sub(self.walk_out_remaining),
            ));
        } else {
            // The site's keepers stay: a cut takes the hands at the source above the keepers, then the porters,
            // and reaches the keepers only when it cuts below them.
            let spare_at_the_source = self.hunters_present().saturating_sub(self.keep_heads);
            let from_the_spare = dropped.min(spare_at_the_source);
            let from_the_road = ((dropped - from_the_spare) as usize).min(self.on_the_road.len());
            let from_the_keepers = dropped - from_the_spare - from_the_road as u32;
            walks.push(HomewardWalk::empty_handed(
                target,
                from_the_spare + from_the_keepers,
                self.walk_turns,
            ));
            // Nearest home first: a pack about to land, or a porter just out of the door.
            let mut order: Vec<usize> = (0..self.on_the_road.len()).collect();
            order.sort_by_key(|&i| HomewardWalk::turns_home_of(&self.on_the_road[i]));
            let mut leaving: Vec<usize> = order.into_iter().take(from_the_road).collect();
            leaving.sort_unstable_by(|a, b| b.cmp(a));
            for i in leaving {
                let walker = self.on_the_road.remove(i);
                walks.push(HomewardWalk::of_porter(target, walker));
            }
        }
        self.workers = to;
        walks.retain(HomewardWalk::is_on_the_road);
        walks
    }
}

/// One porter — a [`Walker`] is one hand.
const ONE_PORTER: u32 = 1;

/// **What a set of [`HomewardWalk`]s adds up to** — the band's whole set, or one row's share.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct HomewardTotals {
    /// Hands walking home.
    pub workers: u32,
    /// The food they carry, gross of the walk's rot — food-carrying walks only (a deposit's
    /// material is not counted).
    pub food: f32,
    /// Turns until the last of these hands is back; [`NO_WALK`] when nobody is walking.
    pub all_home_in: u32,
}

impl HomewardTotals {
    /// **The one summation behind both readings of the wire** — the band's whole set
    /// (`PopulationCohortState.homeward*`) and one row's share ([`Self::for_source`],
    /// `LaborAssignment.homeward*`) — so the two cannot disagree.
    ///
    /// ⛔ **PLAIN WALKS ONLY.** A walk that [rejoins its row](HomewardWalk::rejoins_row) is
    /// "not idle, on no row" of neither reading: its hands are on the row already. They are the
    /// row's own `rejoining*` fields ([`Self::rejoining_for_source`]).
    pub fn of<'a>(walks: impl IntoIterator<Item = &'a HomewardWalk>) -> Self {
        Self::sum(walks.into_iter().filter(|walk| !walk.rejoins_row))
    }

    /// **One row's share** — the plain walks whose source is `target`, by
    /// [`crate::components::LaborTarget::same_source`], the identity a row keeps across a floor or
    /// crew edit. A walk whose row is gone matches no row and is counted only in the band's total.
    pub fn for_source(walks: &[HomewardWalk], target: &crate::components::LaborTarget) -> Self {
        Self::of(walks.iter().filter(|walk| walk.target.same_source(target)))
    }

    /// **The hands walking BACK to this row** — the walks from `target` that
    /// [rejoin it](HomewardWalk::rejoins_row): already inside the row's `workers`, away from the
    /// source until they land.
    pub fn rejoining_for_source(
        walks: &[HomewardWalk],
        target: &crate::components::LaborTarget,
    ) -> Self {
        Self::sum(
            walks
                .iter()
                .filter(|walk| walk.rejoins_row && walk.target.same_source(target)),
        )
    }

    fn sum<'a>(walks: impl IntoIterator<Item = &'a HomewardWalk>) -> Self {
        walks.into_iter().fold(
            Self {
                workers: NOBODY_ON_THE_ROAD,
                food: NOTHING_CARRIED,
                all_home_in: NO_WALK,
            },
            |mut totals, walk| {
                totals.workers += walk.workers;
                if walk.carries_food() {
                    totals.food += walk.cargo;
                }
                if walk.workers > NOBODY_ON_THE_ROAD {
                    totals.all_home_in = totals.all_home_in.max(walk.turns_left);
                }
                totals
            },
        )
    }
}

/// ⛔ **ONE GROUP OF A STOOD-DOWN PARTY, WALKING HOME** ([`WorkParty::walk_home`]) — on the band's
/// `LaborAllocation::homeward`, because the row that posted it is gone (or holds no party) and the
/// walk is not over. Its hands are away from the band's pool until it lands; its cargo lands where
/// `target`'s cargo always does, and rots by `walk_turns` exactly as a live pack does.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct HomewardWalk {
    /// **The source it was working** — what decides where its cargo lands (the larder, or a
    /// deposit's material store at the ground's characteristics), read when it arrives.
    pub target: crate::components::LaborTarget,
    /// The hands walking in this group — away from the band until it arrives.
    pub workers: u32,
    /// **Turns of walking still to go.** It lands on the turn this reaches zero.
    pub turns_left: u32,
    /// **The walk its cargo is carried over**, in turns — what the transit rot reads. A porter's own
    /// walk; the whole walk for the load the source hands carry.
    pub walk_turns: u32,
    /// The cargo it carries — food, or a deposit's material units.
    pub cargo: f32,
    /// **What that cargo is made of, by keeping class and the age it had kept when the walk
    /// began.** Empty reads as the whole cargo, fresh, in the web's fallback class.
    pub aged: AgedFood,
    /// **Its fodder and materials** (#706) — landed with it, never rotted.
    pub goods: CarriedGoods,
    /// ⛔ **THE WALK'S HANDS ARE STILL ON THEIR ROW** — set when the row survives the stand-down
    /// (the source drifted back inside the apron, so the row is local now): the hands are counted
    /// ONCE, in the row's `workers`, are not at the source until they land, and rejoin the row when
    /// they do. `false` is the plain walk — hands off any row, counted by
    /// `LaborAllocation::walking_home` and landing into the band's idle pool.
    pub rejoins_row: bool,
}

/// **The food of `pack` that is lost on landing** — every class whose shelf life is no longer than
/// the age its slice had kept at departure plus the walk ([`crate::spoilage::rots_in_transit`]).
/// A pack naming no slice reads as its whole cargo, fresh, in `fallback`.
pub fn lost_on_landing(
    pack: &LandedPack,
    fallback: &str,
    keeping: &crate::demographics_config::KeepingConfig,
) -> f32 {
    let rots = |class: &str, age: u32| {
        crate::spoilage::rots_in_transit(class, age + pack.walk_turns, keeping)
    };
    if pack.aged.is_empty() {
        return if rots(fallback, NO_WALK) {
            pack.cargo
        } else {
            NOTHING_CARRIED
        };
    }
    pack.aged
        .iter()
        .map(|slice| {
            if slice.classes.is_empty() {
                return if rots(fallback, slice.age) {
                    slice.cargo
                } else {
                    NOTHING_CARRIED
                };
            }
            slice
                .classes
                .iter()
                .filter(|(class, _)| rots(class, slice.age))
                .map(|(_, amount)| *amount)
                .sum()
        })
        .sum()
}

/// A walk whose hands are on no row — the default every stand-down starts with.
pub const WALKS_PLAIN: bool = false;

/// A walk whose hands stay on the row that sent them ([`HomewardWalk::rejoins_row`]).
pub const WALKS_BACK_TO_ITS_ROW: bool = true;

impl HomewardWalk {
    /// **Hands walking home with nothing** over `turns_left` turns.
    fn empty_handed(
        target: &crate::components::LaborTarget,
        workers: u32,
        turns_left: u32,
    ) -> Self {
        Self {
            target: target.clone(),
            workers,
            turns_left,
            walk_turns: NO_WALK,
            cargo: NOTHING_CARRIED,
            aged: AgedFood::new(),
            goods: CarriedGoods::default(),
            rejoins_row: WALKS_PLAIN,
        }
    }

    /// **The turns a porter is from home** — the rest of its walk with a pack, or the way back it
    /// has come heading out empty.
    fn turns_home_of(walker: &Walker) -> u32 {
        if walker.carrying() {
            walker.walk_turns - walker.turns_out
        } else {
            walker.turns_out - walker.walk_turns
        }
    }

    /// **One porter, sent home** — with its pack it finishes its walk and lands it, rotting by the
    /// walk it set out on; empty it turns round.
    fn of_porter(target: &crate::components::LaborTarget, walker: Walker) -> Self {
        Self {
            target: target.clone(),
            workers: ONE_PORTER,
            turns_left: Self::turns_home_of(&walker),
            walk_turns: walker.walk_turns,
            cargo: walker.cargo(),
            aged: aged_food_of(&walker.lots),
            goods: goods_of(&walker.lots),
            rejoins_row: WALKS_PLAIN,
        }
    }

    /// **Still has a walk or a load** — a group already home with nothing to land is not listed.
    fn is_on_the_road(&self) -> bool {
        self.workers > NOBODY_ON_THE_ROAD
            && (self.cargo > NOTHING_CARRIED || !self.goods.is_empty() || self.turns_left > NO_WALK)
    }

    /// **One turn of the walk.** Answers whether the group is home now.
    pub fn step(&mut self) -> bool {
        self.turns_left = self.turns_left.saturating_sub(1);
        self.turns_left == NO_WALK
    }

    /// **Is its cargo food?** A deposit's material goes to the store; everything else to the larder.
    pub fn carries_food(&self) -> bool {
        !matches!(self.target, crate::components::LaborTarget::Extract { .. })
    }

    /// **The food it carries that will rot before it lands** — every class whose shelf life is no
    /// longer than the age it had kept when the walk began plus the walk
    /// ([`crate::spoilage::rots_in_transit`]), the rule its landing applies. Food naming no class
    /// reads as its web's fallback class, as the larder lands it.
    pub fn food_that_rots(&self, keeping: &crate::demographics_config::KeepingConfig) -> f32 {
        if !self.carries_food() {
            return NOTHING_CARRIED;
        }
        let fallback = match self.target {
            crate::components::LaborTarget::Hunt { .. } => &keeping.kill_fallback_class,
            _ => &keeping.plant_fallback_class,
        };
        lost_on_landing(&self.landed_pack(), fallback, keeping)
    }

    /// **Split `hands` of this group off into a walk of their own**, carrying their share of the
    /// cargo — the cut that flips only part of a group (a row cut below its rejoining hands).
    /// The remainder stays in `self`. `hands` is clamped to the group.
    pub fn split_off(&mut self, hands: u32) -> HomewardWalk {
        let hands = hands.min(self.workers);
        let share = if self.workers > NOBODY_ON_THE_ROAD {
            hands as f32 / self.workers as f32
        } else {
            NOTHING_CARRIED
        };
        let cargo = self.cargo * share;
        self.cargo -= cargo;
        let mut aged = AgedFood::new();
        for slice in self.aged.iter_mut() {
            let part = scaled_classes(&slice.classes, share);
            for (class, amount) in &part {
                if let Some(held) = slice.classes.get_mut(class) {
                    *held = (*held - amount).max(NOTHING_CARRIED);
                }
            }
            let slice_cargo = slice.cargo * share;
            slice.cargo = (slice.cargo - slice_cargo).max(NOTHING_CARRIED);
            aged.push(AgedCargo {
                age: slice.age,
                cargo: slice_cargo,
                classes: part,
            });
        }
        let goods = self.goods.take_share(share);
        self.workers -= hands;
        HomewardWalk {
            target: self.target.clone(),
            workers: hands,
            turns_left: self.turns_left,
            walk_turns: self.walk_turns,
            cargo,
            aged,
            goods,
            rejoins_row: self.rejoins_row,
        }
    }

    /// The pack it lands as — its cargo and classes, carried over its walk.
    pub fn landed_pack(&self) -> LandedPack {
        LandedPack {
            walk_turns: self.walk_turns,
            cargo: self.cargo,
            aged: self.aged.clone(),
            bulk: NOTHING_CARRIED,
            goods: self.goods.clone(),
        }
    }
}

/// ⛔ **THE DISTANCE PAST WHICH A ROW POSTS A PARTY — `band_work_range`, THE SAME FOR EVERY JOB.**
///
/// It is the band's apron: the distance its own hands reach without anybody walking goods. Hunt does
/// not get its own, longer threshold — a party that follows its herd never roams out of range.
pub fn party_begins_past(labor: &LaborConfig) -> u32 {
    labor.band_work_range
}

/// **THE ONE-WAY WALK, IN TILES** — `max(0, hex_distance − band_work_range − road_bonus)`.
///
/// Measured from the **apron**, never from the band's hex and never from the supply network's
/// `reach_tiles`: an 8-hex source walks `8 − 2 = 6` each way and `12` for the round trip. The road
/// bonus is how far a road between the endpoints widens the free link reach, so a road that
/// covers the whole run takes the walk to zero.
pub fn walk_tiles(distance: u32, band_work_range: u32, road_bonus: u32) -> u32 {
    distance
        .saturating_sub(band_work_range)
        .saturating_sub(road_bonus)
}

/// **THE WALK IN TURNS** — `ceil(walk_tiles / tiles_per_turn)`. A band and its party walk at the
/// same pace, `band_move_tiles_per_turn`, which `labor_config` validates positive; a zero rate is
/// read as *no walk* rather than divided by.
pub fn walk_turns(walk_tiles: u32, tiles_per_turn: u32) -> u32 {
    if walk_tiles == NO_WALK || tiles_per_turn == 0 {
        return NO_WALK;
    }
    walk_tiles.div_ceil(tiles_per_turn)
}

/// **THE WALK FROM THIS BAND TO THIS SOURCE, OR `None` INSIDE THE APRON.** The one resolver the
/// turn, the assign-time seed and the compose-sheet query all read, so the three cannot quote a
/// posting three different distances.
///
/// The road bonus reads [`crate::supply::free_pooling_reach_tiles`] — the seam two camps link
/// through (the name kept from the retired pooling) — less the unwidened `reach_tiles`, so what a road does for a caravan and what it does
/// for a supply link are one reading of one road. **`access` says whose feet are on it**: the band's own
/// people read a foreign kept road at a share of its rung unless a road-rights treaty joins them
/// ([`crate::routes::road_reach_for`]).
#[allow(clippy::too_many_arguments)] // the geometry and the three config blocks it reads
pub fn resolve_walk(
    band_pos: UVec2,
    source_pos: UVec2,
    labor: &LaborConfig,
    supply: &crate::supply_network_config::SupplyNetworkConfig,
    roads: &crate::routes::RoadRegistry,
    access: &crate::routes::RoadAccess<'_>,
    widest_route_reach: u32,
    geometry: (u32, u32, bool),
) -> Option<(u32, u32)> {
    let (width, height, wrap) = geometry;
    let distance = crate::grid_utils::hex_distance_wrapped(band_pos, source_pos, width, wrap);
    if distance <= party_begins_past(labor) {
        return None;
    }
    let road_bonus = crate::supply::free_pooling_reach_tiles(
        roads,
        access,
        band_pos,
        source_pos,
        supply.reach_tiles,
        widest_route_reach,
        width,
        height,
        wrap,
    )
    .saturating_sub(supply.reach_tiles);
    let tiles = walk_tiles(distance, labor.band_work_range, road_bonus);
    Some((tiles, walk_turns(tiles, labor.band_move_tiles_per_turn)))
}

/// ⛔ **WHAT A CARAVAN FORECAST IS PRICED AT — THE ROW'S STAFFED CREW, OFF THE BAND'S SHARE OF ITS
/// GEAR.** The one construction the turn, the assign-time seed and the compose-sheet query all make,
/// so the three quote one number.
///
/// **The staffed crew, not the hunters present.** The forecast steps a crew that moves every turn,
/// and neither the seed nor the query knows who is on the road this turn; the row's own head count
/// is the one input all three resolve identically. The turn's own *take* is still priced at the
/// hunters present — this is the forecast's pricing only.
///
/// **The share is struck against the band's OTHER rows plus this one**
/// ([`crate::equipment_config::BandItemBudget::with_prospective_row`]) — the construction the
/// compose-sheet curves already use, so a committed row and a prospective one are armed alike.
pub struct CaravanPricing {
    coverage: crate::equipment_config::KitCoverage,
    /// **One worker's carrier lift at this coverage, in biomass** ([`crate::carry::worker_lift`],
    /// coverage-weighted): the porter's lift bare, the sled row's (graded, travois-lifted when known) where
    /// the kit holds one. It is the hunt projection's crew term, the rate a deposit's cutters can carry off a
    /// turn ([`material_pack`] over the material's weight) and the hunt/deposit pack alike - one
    /// carrier model, one number ([`Self::pack`] is the same value).
    pub haul_rate: f32,
    /// One gatherer's PICKING RATE at this coverage, biomass a turn - the gather projection's crew
    /// term. **Not the pack**, for the same reason as [`Self::haul_rate`].
    pub forage_carry: f32,
    /// **What one porter walks home at this coverage, in biomass** - the hunt pack and (over a
    /// material's weight, [`material_pack`]) the deposit pack: the carrier lift ([`Self::haul_rate`]).
    pub pack: f32,
    /// **What one gatherer walks a far gather home with at this coverage** - a held basket's
    /// `forage_hold` (the `baskets` carrier row, travois-lifted when known), else the porter's lift.
    /// The gather pack, beside [`Self::pack`] (the hunt and deposit pack): one carrier model
    /// ([`crate::carry::worker_lift`]), keyed on the web's own lift stat.
    pub forage_hold: f32,
}

impl CaravanPricing {
    /// Price a caravan carrying `kit` at the row's `priority`, against `wear`, beside `other_rows`.
    ///
    /// ⛔ **THE KIT IS SPREAD OVER `take_hands`**, the staffed crew less its planned keeping
    /// (`docs/plan_site_crews.md` §2.3): a take kit is carried by the hands taking. `claim` is the
    /// row's take-kit claim ([`crate::take_claims::take_kit_claim`]), never its head count.
    #[allow(clippy::too_many_arguments)] // the ration's own inputs: roster, kit, hands, claim, rank, rows
    pub fn resolve(
        equipment: &crate::equipment_config::EquipmentConfig,
        kit: &crate::equipment_config::KitChoice,
        take_hands: f32,
        claim: f32,
        priority: crate::components::SourcePriority,
        wear: &crate::components::BandEquipment,
        other_rows: &[crate::equipment_config::KittedRow],
        labor: &LaborConfig,
        carry: &crate::carry::CarryConfig,
    ) -> Self {
        let budget = crate::equipment_config::BandItemBudget::with_prospective_row(
            other_rows.iter().cloned(),
            kit,
            claim,
            priority,
        );
        let coverage = equipment.coverage_from_units(
            kit,
            take_hands,
            wear,
            budget.share_for_prospective(wear, equipment),
        );
        let haul_rate = coverage
            .weighted_rate(|kit| equipment.hunt_per_worker_biomass_capacity(carry, kit, wear));
        let forage_carry = coverage.weighted_rate(|kit| {
            equipment.forage_per_worker_biomass_capacity(
                labor.forage.per_worker_biomass_capacity,
                kit,
                wear,
            )
        });
        let forage_hold = coverage
            .weighted_rate(|kit| equipment.forage_pack_per_worker_biomass(carry, kit, wear));
        Self {
            coverage,
            haul_rate,
            forage_carry,
            pack: haul_rate,
            forage_hold,
        }
    }

    /// **What one worker's tools add to a deposit take, crew-weighted at this coverage** — the
    /// `deposit_take` each tool grants on the rungs it names, averaged over the staffed crew exactly
    /// as the carries are, so a caravan forecast adds `present × this` to the bare cut each turn.
    pub fn deposit_gear_per_worker(
        &self,
        equipment: &crate::equipment_config::EquipmentConfig,
        wear: &crate::components::BandEquipment,
        branch: crate::ladder_ids::BranchId,
        rung: &str,
    ) -> f32 {
        self.coverage
            .weighted_rate(|kit| equipment.deposit_take_per_worker(kit, wear, branch, Some(rung)))
    }

    /// **The hunters as they fight this quarry**, at the resident band's **base** tuning — a party
    /// is the band's own people hunting, not a detached raid.
    pub fn hunters(
        &self,
        equipment: &crate::equipment_config::EquipmentConfig,
        wear: &crate::components::BandEquipment,
        combat: &crate::combat_config::CombatConfig,
        intrinsic: crate::combat::CombatStats,
        body_mass: f32,
        drives_known: bool,
    ) -> HuntingParty {
        crate::fauna::PartyResolution {
            equipment,
            coverage: &self.coverage,
            wear,
            intrinsic,
            tuning: combat.tuning(),
            hunt_injury_damage_per_animal: combat.hunt_injury_damage_per_animal,
            drives_known,
        }
        .party_against(crate::equipment_config::Quarry::Mass(body_mass))
    }
}

/// ⛔ **A FAR ROW'S FORWARD PROJECTIONS ARE WHAT ARRIVES HOME, NOT WHAT IS TAKEN** — the one place
/// a caravan forecast is written onto a yield row, shared by the turn and the assign-time seed.
///
/// `realized` is the headline the food runway and the work board read, so a far posting publishing
/// what it takes this turn would promise a larder food that is still walking home. The
/// row reads the caravan instead: `realized` is its rate home and the arrival schedule is what it
/// lands turn by turn. **`row.actual` is the caller's** — the turn's real credit, or the seed's
/// first projected turn — and the published split `meat + standing == actual` is kept by scaling the
/// two parts onto it in their own proportion.
///
/// **Nothing a hunting party brings down is wasted** (`keeps_the_carcass`): what one pack cannot
/// seat stays in the load for the next porter. A gather's `wasted` is a different fact — stock the
/// crew could not reach — and stands.
///
/// **Food rows only.** Every field written here is a food projection, so a caravan carrying a
/// material (a far working) writes none of them: its rate home rides [`WorkParty::net_rate_home`]
/// alone, in the material's own units.
pub fn publish_caravan_projection(
    row: &mut crate::components::SourceYield,
    forecast: &CaravanForecast,
    arrivals_horizon: u32,
    keeps_the_carcass: bool,
) {
    row.realized = forecast.rate_home;
    row.eaten_fraction = forecast.eaten_fraction;
    row.arrivals = (0..arrivals_horizon as usize)
        .map(|turn| {
            forecast
                .home_by_turn
                .get(turn)
                .copied()
                .unwrap_or(NOTHING_CARRIED)
        })
        .collect();
    let parts = row.meat + row.standing;
    if parts > NOTHING_CARRIED {
        let onto_actual = row.actual / parts;
        row.meat *= onto_actual;
        row.standing *= onto_actual;
    }
    if keeps_the_carcass {
        row.wasted = NOTHING_CARRIED;
    }
}

/// **WHAT A CARAVAN DELIVERS, STEPPED FORWARD** — [`forecast_caravan`]'s answer.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct CaravanForecast {
    /// **Cargo arriving home AND KEEPING per turn** (food, or material units on the deposit web),
    /// averaged over the turns stepped — the row's `netRateHome`. Net of transit rot (#706).
    pub rate_home: f32,
    /// **Cargo lost on the walk home per turn**, averaged over the same turns — the row's
    /// `spoiledRateHome`.
    pub spoiled_rate_home: f32,
    /// [`TransitRot::keeps_turns`] at the party's walk — the row's `transitKeepsTurns`.
    pub transit_keeps_turns: f32,
    /// What lands home and keeps on each stepped turn, `[0]` being next turn.
    pub home_by_turn: Vec<f32>,
    /// The average number of hunters on the road across the turns stepped.
    pub mean_on_the_road: f32,
    /// **The bulk arriving home per turn**, averaged over the turns stepped — what every account a
    /// forage pack carries besides food (fodder, materials) arrives at, through the basket's own
    /// per-biomass rates. Not struck for rot: fodder and materials keep.
    pub bulk_rate_home: f32,
    /// **A far forage row's fodder per turn arriving home** (#706) — [`Self::bulk_rate_home`] through
    /// the basket's fodder rate. Filled by
    /// [`forecast_forage_caravan`]; `0` on every other web.
    pub fodder_rate_home: f32,
    /// **Its materials per turn arriving home**, one row per material id — filled by
    /// [`forecast_forage_caravan`] and [`forecast_hunt_caravan`]; empty on the deposit web.
    pub materials_rate_home: Vec<crate::materials_config::MaterialPayoff>,
    /// **The 1-based turn the first pack lands** — whatever its cargo is worth, so a basket that
    /// carries no food still reports when its first load walks in — or [`NO_LOAD_WITHIN_HORIZON`].
    pub first_load_turn: u32,
    /// **The share of [`Self::rate_home`] the home band can EAT before it spoils** - `1` where the
    /// row's pack is not capped (a local row, a forage row, a band that eats it all). The row's
    /// published figures are the walk's rot alone; every reader that VALUES the source (the runway,
    /// the need clock, the crew curve a seat prices a herd by) reads `rate_home x eaten_fraction`,
    /// the figure the capped forecast computed before the band's spoilage left the row.
    pub eaten_fraction: f32,
}

/// ⛔ **THE CARAVAN, STEPPED FORWARD `horizon` TURNS FROM `start`** — the one function the turn's
/// published `netRateHome`, the assign-time seed and the compose-sheet query all answer through.
///
/// `take` is the source's projected take at a crew: it is asked every turn with the hunters present
/// (`0` while walking out, so the source still regrows), and `None` means the source is spent. The
/// run stops once the source is spent **and** nothing is left on the road or in the load, and the
/// average divides by the turns actually stepped — the rule the smooth `realized` headline follows,
/// so a spent source is not diluted by dead turns after it is gone.
///
/// ⛔ **EVERY LANDING PACK IS STRUCK FOR TRANSIT ROT BY THE TURN'S OWN RULE** (#706): a walked pack
/// loses [`TransitRot::rotten_share`] of its cargo at the walk it set out on, so `rate_home` and
/// `home_by_turn` are what arrives AND keeps — the larder's real gain — and what was lost rides
/// `spoiled_rate_home`. A pack landed without a walk never rots. `rot` is `None` for a material.
pub fn forecast_caravan(
    start: &WorkParty,
    horizon: u32,
    pack_bulk: f32,
    rot: Option<&TransitRot<'_>>,
    mut take: impl FnMut(u32) -> Option<SourceTake>,
) -> CaravanForecast {
    forecast_caravan_carrying(start, horizon, pack_bulk, rot, |present| {
        take(present).map(|taken| (taken, CarriedGoods::default()))
    })
}

/// **[`forecast_caravan`] with the by-products each projected take packs** (#706) — they ride the
/// load and every pack exactly as the turn's do, and what LANDS is averaged into
/// [`CaravanForecast::fodder_rate_home`] / [`CaravanForecast::materials_rate_home`]. The hunt web
/// steps it, because a pen's standing fleece is not proportional to the carcass bulk a per-biomass
/// rate could convert.
pub fn forecast_caravan_carrying(
    start: &WorkParty,
    horizon: u32,
    pack_bulk: f32,
    rot: Option<&TransitRot<'_>>,
    mut take: impl FnMut(u32) -> Option<(SourceTake, CarriedGoods)>,
) -> CaravanForecast {
    let mut party = start.clone();
    let mut forecast = CaravanForecast {
        eaten_fraction: ALL_OF_IT_IS_EATEN,
        ..Default::default()
    };
    let mut on_the_road = 0u32;
    let mut spoiled = NOTHING_CARRIED;
    let mut bulk_home = NOTHING_CARRIED;
    let mut goods_home = CarriedGoods::default();
    for turn in 1..=horizon {
        let mut spent = false;
        let open = party.open_turn();
        let (taken, goods) = take(open.present).unwrap_or_else(|| {
            spent = true;
            (SourceTake::default(), CarriedGoods::default())
        });
        // **The take's classes are the row's own shares of its cargo**, so every pack carries the
        // composition (and, in the load, the age) the turn's own packs do.
        let take_classes = rot.map_or_else(CargoClasses::new, |rot| {
            scaled_classes(&rot.shares, taken.cargo)
        });
        let now = party.close_turn_classed(
            taken,
            &take_classes,
            &goods,
            pack_bulk,
            rot.map(|rot| rot.keeping),
        );
        // Food that rotted in the load before a porter could carry it is spoiled, never income.
        spoiled += party.take_rotted_at_source();
        let landed_now = now.as_ref().map_or(NOTHING_CARRIED, |pack| pack.cargo);
        bulk_home += open.packs.iter().map(|pack| pack.bulk).sum::<f32>()
            + now.as_ref().map_or(NOTHING_CARRIED, |pack| pack.bulk);
        for pack in open.packs.iter().chain(now.iter()) {
            goods_home.merge(&pack.goods);
        }
        let lost: f32 = rot.map_or(NOTHING_CARRIED, |rot| {
            open.packs
                .iter()
                .map(|pack| pack.cargo - rot.kept_of_landed(pack))
                .sum()
        });
        let home = open.delivered + landed_now;
        // ⛔ **A LOAD LANDS WHEN A PACK LANDS, WHATEVER IT IS WORTH AS CARGO.** Packs fill by
        // BULK — everything the crew cut — so a basket of hay, fibre or tobacco fills and walks
        // packs exactly as a food basket does, but its `cargo` (food) is zero. Reading the landing
        // off `home > 0` published no first load at all for such a basket.
        let load_landed = !open.packs.is_empty() || now.is_some();
        spoiled += lost;
        forecast.home_by_turn.push(home - lost);
        on_the_road += party.hunters_on_the_road();
        if load_landed && forecast.first_load_turn == NO_LOAD_WITHIN_HORIZON {
            forecast.first_load_turn = turn;
        }
        if spent && party.on_the_road.is_empty() && party.load_bulk() <= NOTHING_CARRIED {
            break;
        }
    }
    let turns = forecast.home_by_turn.len();
    if turns > 0 {
        forecast.rate_home = forecast.home_by_turn.iter().sum::<f32>() / turns as f32;
        forecast.spoiled_rate_home = spoiled / turns as f32;
        forecast.mean_on_the_road = on_the_road as f32 / turns as f32;
        forecast.bulk_rate_home = bulk_home / turns as f32;
        forecast.fodder_rate_home = goods_home.fodder / turns as f32;
        forecast.materials_rate_home =
            crate::materials_config::merge_material_payoffs(goods_home.materials.iter().map(
                |carried| crate::materials_config::MaterialPayoff {
                    material: carried.material.clone(),
                    amount: carried.amount / turns as f32,
                },
            ));
    }
    forecast.transit_keeps_turns = rot.map_or(NOTHING_ROTS_ON_THE_WALK, |rot| {
        rot.keeps_turns(start.walk_turns)
    });
    forecast
}

/// **WHAT THE BAND EATS A TURN BEYOND ITS OTHER ROWS**, for the row on `source` - the figure a hunt
/// caravan's aged packs are capped at ([`TransitRot::meals_per_turn`]); the seed in `bin/server.rs`
/// reads it here, the turn and the query through `snapshot::net_eat_without`.
pub fn band_net_eat_without(
    cohort: &crate::components::PopulationCohort,
    allocation: &crate::components::LaborAllocation,
    demographics: &crate::demographics_config::DemographicsConfig,
    source: Option<&crate::components::LaborTarget>,
) -> f32 {
    crate::snapshot::net_eat_without(cohort, allocation, demographics, source)
}

/// **A HUNT CARAVAN'S FORECAST** — [`forecast_caravan`] over [`HuntProjection`], the step
/// `fauna::project_realized_hunt` loops over, so the caravan forecast runs the hunt's own projected
/// take at whatever crew is present each turn.
///
/// The pack is one hunter's carry at this herd's rung ([`crate::fauna::herd_carry_rate`]) seated in
/// whole animals ([`crate::fauna::one_pack_biomass`]).
#[allow(clippy::too_many_arguments)] // the take's full context, plus the caravan's own term
pub fn forecast_hunt_caravan(
    party: &WorkParty,
    herd: &crate::fauna::Herd,
    fauna: &FaunaConfig,
    // **One hunter's TAKE RATE** ([`CaravanPricing::haul_rate`]) - the projection's crew term only.
    carry_per_worker: f32,
    // **One porter's PACK** ([`CaravanPricing::pack`]) - what a walker takes home, seated in whole
    // animals. Separate from the take rate: a faster hand fills the pack sooner, not bigger.
    pack_per_worker: f32,
    hunters: &HuntingParty,
    output_multiplier: f32,
    floor: f32,
    // **What the row's crew spends keeping the herd** — netted off the hands present every turn
    // ([`take_hands_present`]).
    keep_hands: f32,
    // Whether the band has a leader: a leaderless band's keepers walk porters like any other hand.
    keepers_stay: bool,
    horizon: u32,
    // **How food keeps** (#706) — a herd's take is its species' one class.
    keeping: &crate::demographics_config::KeepingConfig,
    // **What the home band eats of this herd's meat a turn** ([`TransitRot::meals_per_turn`]): the
    // eaten reading rides [`CaravanForecast::eaten_fraction`]; the row's own figures stay the walk's.
    meals_per_turn: f32,
    // **What a material weighs** — the bulk a pen's fleece fills a pack with ([`standing_stream`]).
    materials: &crate::materials_config::MaterialsConfig,
) -> CaravanForecast {
    let party = &party
        .clone()
        .keeping(if keepers_stay { keep_hands } else { 0.0 });
    let rot = TransitRot::of_herd(keeping, fauna, &herd.species);
    let mut forecast = forecast_hunt_caravan_rot(
        party,
        herd,
        fauna,
        carry_per_worker,
        pack_per_worker,
        hunters,
        output_multiplier,
        floor,
        keep_hands,
        horizon,
        &rot,
        materials,
    );
    if meals_per_turn.is_finite() && forecast.rate_home > NOTHING_CARRIED {
        let eaten = forecast_hunt_caravan_rot(
            party,
            herd,
            fauna,
            carry_per_worker,
            pack_per_worker,
            hunters,
            output_multiplier,
            floor,
            keep_hands,
            horizon,
            &rot.eaten_at(meals_per_turn),
            materials,
        );
        forecast.eaten_fraction = (eaten.rate_home / forecast.rate_home).clamp(0.0, 1.0);
    }
    forecast
}

/// [`forecast_hunt_caravan`] at one [`TransitRot`] reading.
#[allow(clippy::too_many_arguments)] // the take's full context, plus the caravan's own term
fn forecast_hunt_caravan_rot(
    party: &WorkParty,
    herd: &crate::fauna::Herd,
    fauna: &FaunaConfig,
    carry_per_worker: f32,
    pack_per_worker: f32,
    hunters: &HuntingParty,
    output_multiplier: f32,
    floor: f32,
    keep_hands: f32,
    horizon: u32,
    rot: &TransitRot<'_>,
    materials: &crate::materials_config::MaterialsConfig,
) -> CaravanForecast {
    let pack = hunt_pack_biomass(herd, fauna, pack_per_worker);
    let mut projection = HuntProjection::new(herd, fauna);
    // ⛔ **WHAT THE CARCASS AND THE STANDING HERD SEND HOME, EVERY STEPPED TURN** (#706). The cull's
    // meat and the standing food (milk, eggs — `HuntProjection::step` counts both in the turn's
    // provisions, so `rate_home` carries the milk net of the walk's rot, by the herd's one keeping
    // class, as the turn lands it); the carcass's hide, bone and sinew through the species'
    // per-biomass rows off the carcass bulk; and a kept herd's per-head fleece and the BULK its milk
    // and fleece fill packs by ([`standing_stream`]) — without that bulk a pen that culls nothing
    // never fills a pack and its standing yield never leaves. A wild herd's stream is empty. A hunt
    // yields no fodder; materials never rot.
    let carcass_rows = fauna.hunt_materials_for(&herd.species);
    let mut forecast = forecast_caravan_carrying(party, horizon, pack, Some(rot), |present| {
        let culled = projection.step(
            fauna,
            carry_per_worker,
            hunters,
            output_multiplier,
            take_hands_present(present, keep_hands),
            floor,
        );
        let (food, carcass) = match culled {
            Some(turn) => (turn.yields.provisions, turn.biomass),
            // The projection ends only when there is nothing to cull AND no standing yield.
            None => return None,
        };
        // At the PROJECTED head count, as the standing food in the step is.
        let standing = standing_stream(projection.herd(), fauna, materials, output_multiplier);
        let mut goods = CarriedGoods {
            fodder: NOTHING_CARRIED,
            materials: carcass_rows
                .iter()
                .map(|row| CarriedMaterial {
                    material: row.material.clone(),
                    band: crate::materials_config::BandKey::default(),
                    characteristics: Default::default(),
                    amount: carcass * row.per_biomass * output_multiplier,
                })
                .collect(),
        };
        goods.merge(&standing.goods);
        Some((
            SourceTake {
                // `HuntProjection::step` already counts the standing food (milk, eggs) in the turn's
                // provisions, at the projected head count — only its bulk and fleece are added here.
                cargo: food,
                bulk: carcass + standing.bulk,
            },
            goods,
        ))
    });
    forecast
        .materials_rate_home
        .retain(|payoff| payoff.amount > NOTHING_CARRIED);
    forecast
}

/// **A KEPT HERD'S STANDING YIELD, AS A CARAVAN STREAM** (#706) — what it pays per turn for standing
/// there (`fauna::herd_standing_provisions`, `FaunaConfig::standing_materials_for` at
/// `fauna::herd_standing_scale`, times the band's output multiplier — the arithmetic the take site
/// credits by), and the **bulk** it fills a pack with: the milk's biomass-equivalent at the herd's
/// own meat rate, and each fleece at its material's `weight` (biomass-equivalent mass per unit). The
/// turn loads the same bulk, so a pen that culls nothing still fills packs and sends its milk and
/// fleece home. Empty for a wild herd.
pub struct StandingStream {
    pub provisions: f32,
    pub bulk: f32,
    pub goods: CarriedGoods,
}

impl StandingStream {
    /// Pays nothing.
    pub fn is_empty(&self) -> bool {
        self.provisions <= NOTHING_CARRIED && self.goods.is_empty()
    }
}

/// See [`StandingStream`].
pub fn standing_stream(
    herd: &crate::fauna::Herd,
    fauna: &FaunaConfig,
    materials: &crate::materials_config::MaterialsConfig,
    output_multiplier: f32,
) -> StandingStream {
    let scale = crate::fauna::herd_standing_scale(herd, fauna);
    let provisions = crate::fauna::herd_standing_provisions(herd, fauna) * output_multiplier;
    let per_biomass = crate::fauna::herd_hunt_yield(herd, fauna).provisions_per_biomass;
    let food_bulk = if per_biomass > NOTHING_CARRIED {
        provisions / per_biomass
    } else {
        NOTHING_CARRIED
    };
    let goods = CarriedGoods {
        fodder: NOTHING_CARRIED,
        materials: fauna
            .standing_materials_for(&herd.species)
            .iter()
            .map(|row| CarriedMaterial {
                material: row.material.clone(),
                band: crate::materials_config::BandKey::default(),
                characteristics: Default::default(),
                amount: scale * row.per_biomass * output_multiplier,
            })
            .filter(|carried| carried.amount > NOTHING_CARRIED)
            .collect(),
    };
    let material_bulk: f32 = goods
        .materials
        .iter()
        .map(|carried| {
            carried.amount
                * materials
                    .material(&carried.material)
                    .map_or(NOTHING_CARRIED, |def| def.weight)
        })
        .sum();
    StandingStream {
        provisions,
        bulk: food_bulk + material_bulk,
        goods,
    }
}

/// ⛔ **A LOAD OF BIOMASS IN A MATERIAL'S OWN UNITS** - a biomass-denominated load over the material's
/// `weight` (biomass-equivalent mass per unit, `materials.json`, the one weight table every mover
/// reads). Asked of the porter's pack ([`CaravanPricing::pack`]) it is one porter's pack of the
/// material, and asked of the take rate ([`CaravanPricing::haul_rate`]) it is what a cutter carries
/// off a turn, so a sled that drags 40 of meat drags `40 / weight` of timber and the whole of what
/// makes stone travel differently from wood is one number on the material. There is no per-material
/// branch here and there must never be one. `weight` is validated positive and finite at load.
pub fn material_pack(load: f32, weight: f32) -> f32 {
    load / weight
}

/// **A DEPOSIT CARAVAN'S FORECAST** — [`forecast_caravan`] over
/// [`crate::extraction::DepositProjection`], the step the assign-time seed's first turn and the
/// local row's steady rate read too, so the three quote one take. Cargo and bulk are both the
/// material's own units, and the pack is [`material_pack`].
///
/// A crew of nobody cuts nothing and the working goes on renewing, so a turn the party is walking
/// out or wholly on the road reads as a zero take, never as the end of the run — only a working
/// that will never renew and has nothing left to reach is spent.
///
/// **The hands present bring `gear_per_worker × present` of tools and `pack × present` of carry**
/// ([`crate::extraction::CrewLift`]) — the crew-weighted rates times the hands at the deposit, the
/// carries' own shape. One pack is one porter's carry, and it is also the most one hand can cut and
/// carry off in a turn, as a hunter's haul bounds a kill.
#[allow(clippy::too_many_arguments)] // the take's full context, plus the caravan's own terms
pub fn forecast_extract_caravan(
    party: &WorkParty,
    working: &crate::extraction::DepositSource,
    ground: &crate::components::Tile,
    extraction: &crate::extraction_config::ExtractionConfig,
    ladder: &crate::intensification::LadderConfig,
    // **One porter's PACK in the material's units** ([`material_pack`] over [`CaravanPricing::pack`]).
    pack: f32,
    // **What one cutter carries off a turn, in the material's units** ([`material_pack`] over
    // [`CaravanPricing::haul_rate`]) - the take's crew carry cap only.
    take_per_worker: f32,
    gear_per_worker: f32,
    floor: f32,
    // **What the row's crew spends keeping the working** — the cutters are the hands present less
    // it ([`take_hands_present`]), and they alone bring tools and carry.
    keep_hands: f32,
    // Whether the band has a leader: a leaderless band's keepers walk porters like any other hand.
    keepers_stay: bool,
    horizon: u32,
) -> CaravanForecast {
    let party = &party
        .clone()
        .keeping(if keepers_stay { keep_hands } else { 0.0 });
    let mut projection = crate::extraction::DepositProjection::new(working);
    forecast_caravan(party, horizon, pack, NO_TRANSIT_ROT, |present| {
        let cutters = take_hands_present(present, keep_hands);
        projection
            .step(
                cutters,
                crate::extraction::CrewLift {
                    tools: gear_per_worker * cutters,
                    carry: take_per_worker * cutters,
                },
                floor,
                ground,
                extraction,
                ladder,
            )
            .map(|taken| SourceTake {
                cargo: taken,
                bulk: taken,
            })
    })
}

/// ⛔ **THE HANDS A PRESENT PARTY TAKES WITH, AFTER KEEPING** (`docs/plan_site_crews.md` §2.1) —
/// the hands standing at the source keep it first, up to `keep_hands` (what the row's whole crew
/// spends keeping), and take with the rest. The forecast twin of the turn's
/// `SiteKeeping::at_the_source`: a hand on the road keeps nothing and takes nothing, so every turn
/// of the caravan nets the keeping from whoever is present.
pub fn take_hands_present(present: u32, keep_hands: f32) -> f32 {
    let present = present as f32;
    present - keep_hands.clamp(crate::fauna::NO_HANDS, present)
}

/// **One hunter's pack off this herd** — the carry at the herd's rung, seated in whole animals.
pub fn hunt_pack_biomass(
    herd: &crate::fauna::Herd,
    fauna: &FaunaConfig,
    carry_per_worker: f32,
) -> f32 {
    crate::fauna::one_pack_biomass(
        crate::fauna::herd_carry_rate(herd, fauna, carry_per_worker),
        herd.body_mass,
    )
}

/// **A GATHER CARAVAN'S FORECAST** — [`forecast_caravan`] over [`ForageProjection`], the plant twin
/// of [`forecast_hunt_caravan`]. A basket is continuous, so one pack is one gatherer's carry.
///
/// A gather at no crew takes nothing, which the projection reads as a spent stand; the caravan asks
/// at no crew every turn the party is walking out, wholly on the road or wholly keeping, so that
/// case is read as a zero take on a stand that goes on regrowing, never as the end of the run.
#[allow(clippy::too_many_arguments)] // the gather's full context, plus the caravan's own term
pub fn forecast_forage_caravan(
    party: &WorkParty,
    patch: &crate::forage::ForagePatch,
    tile_composition: &[crate::flora_config::FloraShare],
    forage: &ForageLaborConfig,
    flora: &FloraConfig,
    // **The gatherers' PICKING RATE**, biomass a turn — the projection's crew term only.
    carry_per_worker: f32,
    // **One porter's PACK**, biomass — the gather pack ([`CaravanPricing::pack`]). Separate from
    // the picking rate: a faster hand fills the pack sooner and does not make it bigger.
    pack: f32,
    seasonal: f32,
    output_multiplier: f32,
    floor: f32,
    take_species: &crate::components::TakeSelection,
    // **What the row's crew spends keeping the patch** — netted off the hands present every turn
    // ([`take_hands_present`]).
    keep_hands: f32,
    // Whether the band has a leader: a leaderless band's keepers walk porters like any other hand.
    keepers_stay: bool,
    horizon: u32,
    // **How food keeps** (#706) — the basket's classes, decomposed as the take site credits them.
    keeping: &crate::demographics_config::KeepingConfig,
) -> CaravanForecast {
    let party = &party
        .clone()
        .keeping(if keepers_stay { keep_hands } else { 0.0 });
    let mut projection = ForageProjection::new(patch);
    let rot = TransitRot::of_patch(
        keeping,
        patch,
        tile_composition,
        flora,
        forage,
        take_species,
    );
    let mut forecast = forecast_caravan(party, horizon, pack, Some(&rot), |present| {
        let gatherers = take_hands_present(present, keep_hands);
        match projection.step(
            tile_composition,
            forage,
            flora,
            carry_per_worker,
            seasonal,
            output_multiplier,
            gatherers,
            floor,
            take_species,
        ) {
            Some(turn) => Some(SourceTake {
                cargo: turn.provisions,
                bulk: turn.biomass,
            }),
            // Nobody gathering — walking out, all on the road, or every hand present keeping — is
            // a zero take on a stand that goes on regrowing, never the end of the run.
            None if gatherers <= crate::fauna::NO_HANDS => Some(SourceTake::default()),
            None => None,
        }
    });
    // ⛔ **THE BASKET'S OTHER ACCOUNTS ARRIVE WITH ITS PACKS** (#706) — the bulk landing per turn
    // through the basket's own per-biomass rates, the arithmetic the take site packs them by. Never
    // struck for rot: fodder and materials keep.
    forecast.fodder_rate_home = crate::forage::tended_take_fodder(
        forecast.bulk_rate_home,
        patch,
        tile_composition,
        flora,
        forage,
        output_multiplier,
        take_species,
    );
    forecast.materials_rate_home = crate::materials_config::merge_material_payoffs(
        crate::forage::patch_material_yields_taking(
            patch,
            tile_composition,
            flora,
            forage,
            take_species,
        )
        .into_iter()
        .map(|row| crate::materials_config::MaterialPayoff {
            amount: forecast.bulk_rate_home * row.per_biomass * output_multiplier,
            material: row.material,
        }),
    );
    forecast
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::ladder_ids::shipped;

    /// **A far hunt's pack is never smaller than the retired haul levers**: a held sled lifts at
    /// least the retired 40.0 and a bare worker at least the retired 12.0, both off the one carrier
    /// table, so moving the haul onto it cannot cost a far hunt any food.
    #[test]
    fn a_hunt_packs_sled_and_bare_lifts_are_at_least_the_retired_forty_and_twelve() {
        const RETIRED_SLED_HAUL: f32 = 40.0;
        const RETIRED_BARE_HAUL: f32 = 12.0;
        let equipment = crate::equipment_config::EquipmentConfig::for_a_stocked_fixture();
        let carry = crate::expedition_config::ExpeditionConfig::builtin()
            .carry
            .clone();
        let wear = crate::components::BandEquipment::start_stocked_for(&equipment, 1.0);
        let big_game = equipment.kit("big_game").expect("the shipped hunt kit");
        let sled = crate::carry::worker_lift(
            &carry,
            &equipment,
            &big_game,
            &wear,
            crate::equipment_config::EquipmentStat::HuntCarry,
        );
        assert!(
            sled >= RETIRED_SLED_HAUL,
            "a sledded pack of {sled} is under the retired {RETIRED_SLED_HAUL}"
        );
        let bare = crate::carry::worker_lift(
            &carry,
            &equipment,
            &equipment.no_kit(),
            &wear,
            crate::equipment_config::EquipmentStat::HuntCarry,
        );
        assert!(
            bare >= RETIRED_BARE_HAUL,
            "a bare pack of {bare} is under the retired {RETIRED_BARE_HAUL}"
        );
    }

    /// A crew-linear take: `present × rate` biomass, one food per biomass. The regime the
    /// steady-state formula is exact in, with `r` the whole per-hunter take.
    fn crew_linear(rate: f32) -> impl FnMut(u32) -> Option<SourceTake> {
        move |present| {
            let biomass = present as f32 * rate;
            Some(SourceTake {
                cargo: biomass,
                bulk: biomass,
            })
        }
    }

    /// **Ray's formula** — an 8-hex source walks `8 − 2 = 6` each way with no road, `12` there and
    /// back. Measured from the apron, never from the supply network's reach.
    #[test]
    fn an_eight_hex_source_walks_six_each_way() {
        assert_eq!(walk_tiles(8, 2, 0), 6);
        assert_eq!(walk_turns(walk_tiles(8, 2, 0), 1), 6);
    }

    /// A road shortens the walk, and one that covers the run takes it to zero.
    #[test]
    fn a_road_shortens_the_walk_and_one_that_covers_it_ends_it() {
        let bare = walk_tiles(8, 2, 0);
        let part = walk_tiles(8, 2, 3);
        let whole = walk_tiles(8, 2, 6);
        assert!(
            part < bare,
            "a road must shorten the walk: {part} vs {bare}"
        );
        assert_eq!(whole, NO_WALK, "a road covering the run takes it to zero");
    }

    /// ⛔ **THE STEADY STATE IS `L / (L + 2·w·r)`** — the share of the party at the source falls out
    /// of carry, take rate and distance, with no lever anywhere. Pinned as a tolerance over a long
    /// run, with a liveness conjunct: "nobody walked" also reads as a full crew at the source.
    #[test]
    fn the_steady_share_at_the_source_is_pack_over_pack_plus_the_round_trip() {
        let (workers, pack, walk, rate) = (40u32, 10.0_f32, 5u32, 1.0_f32);
        let mut party = WorkParty::posted(UVec2::ZERO, walk, walk);
        party.workers = workers;
        let mut take = crew_linear(rate);
        let (warm_up, measured) = (200u32, 2_000u32);
        let mut present_sum = 0.0_f32;
        let mut ever_walked = false;
        for turn in 0..(warm_up + measured) {
            let open = party.open_turn();
            let taken = take(open.present).unwrap();
            party.close_turn(taken, pack);
            ever_walked |= party.hunters_on_the_road() > NOBODY_ON_THE_ROAD;
            // **The crew the take was priced at** — who worked the source this turn, which is what
            // the formula's share is a share of.
            if turn >= warm_up {
                present_sum += open.present as f32;
            }
        }
        let share = present_sum / measured as f32 / workers as f32;
        let expected = pack / (pack + 2.0 * walk as f32 * rate);
        assert!(
            ever_walked,
            "liveness: the caravan must actually send somebody home"
        );
        assert!(
            (share - expected).abs() < 0.05,
            "share at the source {share} against L/(L+2wr) = {expected}"
        );
    }

    /// **More hunters land the first load sooner** — the first pack fills at the whole party's rate.
    #[test]
    fn more_hunters_land_the_first_load_sooner() {
        let first = |workers: u32| {
            let mut party = WorkParty::posted(UVec2::ZERO, 4, 4);
            party.workers = workers;
            forecast_caravan(&party, 60, 12.0, NO_TRANSIT_ROT, crew_linear(0.5)).first_load_turn
        };
        let (few, many) = (first(2), first(8));
        assert_ne!(
            few, NO_LOAD_WITHIN_HORIZON,
            "fixture: the small party must land a load"
        );
        assert!(
            many < few,
            "eight hunters must land sooner than two: {many} vs {few}"
        );
    }

    /// ⛔ **Departures never exceed the hunters present** — a take large enough to want more packs
    /// than there are hunters sends every hunter and leaves the rest in the load.
    #[test]
    fn departures_never_exceed_the_hunters_present() {
        let mut party = WorkParty::posted(UVec2::ZERO, 3, 3);
        party.workers = 3;
        party.walk_out_remaining = NO_WALK;
        party.open_turn();
        party.close_turn(
            SourceTake {
                cargo: 100.0,
                bulk: 100.0,
            },
            5.0,
        );
        assert_eq!(
            party.hunters_on_the_road(),
            3,
            "every hunter leaves with a pack"
        );
        assert_eq!(party.hunters_present(), 0);
        assert!(
            (party.load_bulk() - 85.0).abs() < 1e-3,
            "the packs nobody could carry stay in the load: {}",
            party.load_bulk()
        );
    }

    /// ⛔ **A posting that ends WALKS home** — every porter finishes its walk with its pack, the hands
    /// at the source carry the load over the whole walk, and nothing is handed over at once.
    #[test]
    fn a_stood_down_party_walks_every_pack_and_the_load_home() {
        let mut party = WorkParty::posted(UVec2::ZERO, 6, 6);
        party.workers = 4;
        party.walk_out_remaining = NO_WALK;
        party.open_turn();
        party.close_turn(
            SourceTake {
                cargo: 25.0,
                bulk: 25.0,
            },
            10.0,
        );
        party.open_turn();
        assert_eq!(
            party.hunters_on_the_road(),
            2,
            "fixture: two packs on the road, one step out"
        );
        let target = crate::components::LaborTarget::Hunt {
            fauna_id: "boar".to_string(),
            floor: 0.0,
            move_with_herd: false,
        };
        let walks = party.walk_home(&target);
        let porters: Vec<_> = walks.iter().filter(|w| w.workers == ONE_PORTER).collect();
        assert_eq!(porters.len(), 2);
        assert!(porters
            .iter()
            .all(|w| w.turns_left == 5 && w.walk_turns == 6 && w.cargo == 10.0));
        let source = walks
            .iter()
            .find(|w| w.workers == 2)
            .expect("the two hands at the source walk the load home");
        assert_eq!((source.turns_left, source.walk_turns), (6, 6));
        assert!((source.cargo - 5.0).abs() < 1e-4);
        let carried: f32 = walks.iter().map(|w| w.cargo).sum();
        assert!(
            (carried - 25.0).abs() < 1e-4,
            "nothing on the posting is lost"
        );
    }

    /// ⛔ **A load nobody is at the source to carry is LEFT BEHIND** — no group walks without a
    /// hand, so only the porters' packs go home.
    #[test]
    fn a_load_with_no_hand_at_the_source_is_left_behind() {
        let mut party = WorkParty::posted(UVec2::ZERO, 6, 6);
        party.workers = 2;
        party.walk_out_remaining = NO_WALK;
        party.open_turn();
        party.close_turn(
            SourceTake {
                cargo: 25.0,
                bulk: 25.0,
            },
            10.0,
        );
        assert_eq!(
            party.hunters_present(),
            0,
            "fixture: every hand is on the road"
        );
        assert!(
            party.load_cargo() > NOTHING_CARRIED,
            "fixture: a leftover load"
        );
        let walks = party.walk_home(&crate::components::LaborTarget::Scout);
        assert!(walks.iter().all(|w| w.workers == ONE_PORTER));
        let carried: f32 = walks.iter().map(|w| w.cargo).sum();
        assert!(
            (carried - 20.0).abs() < 1e-4,
            "only the two packs walk home: {carried}"
        );
    }

    /// ⛔ **A cut deeper than the hands at the source takes porters, nearest home first** — a
    /// carrying porter finishes its walk with its pack (and lands it by its walk), an empty one turns
    /// round; the hands at the source go first and walk the whole walk with nothing.
    #[test]
    fn a_deep_cut_turns_porters_round_nearest_home_first() {
        let target = crate::components::LaborTarget::Scout;
        let porter = |turns_out: u32, cargo: f32| Walker {
            walk_turns: 6,
            turns_out,
            lots: vec![Lot {
                cargo,
                bulk: cargo,
                ..Lot::default()
            }],
        };
        let party_with = |road: Vec<Walker>| {
            let mut party = WorkParty::posted(UVec2::ZERO, 6, 6);
            party.walk_out_remaining = NO_WALK;
            party.workers = 5;
            party.on_the_road = road;
            party.load = vec![Lot {
                cargo: 5.0,
                bulk: 5.0,
                ..Lot::default()
            }];
            party
        };
        // Three at the source; an empty porter two turns from home; a carrying one four out.
        let mut party = party_with(vec![porter(2, 10.0), porter(8, 0.0)]);
        let walks = party.cut_crew(1, &target);
        let source = walks
            .iter()
            .find(|w| w.workers == 3)
            .expect("the source hands go first");
        assert_eq!((source.turns_left, source.cargo), (6, NOTHING_CARRIED));
        let turned = walks
            .iter()
            .find(|w| w.workers == ONE_PORTER)
            .expect("one porter too");
        assert_eq!(
            (turned.turns_left, turned.cargo),
            (2, NOTHING_CARRIED),
            "the empty one turns round"
        );
        assert_eq!(party.workers, 1);
        assert_eq!(
            party.hunters_on_the_road(),
            1,
            "the carrying porter stays on"
        );
        assert_eq!(
            party.load_cargo(),
            5.0,
            "the load stays with those who remain"
        );

        // Now the carrying porter is the nearer: it finishes its walk home with its pack.
        let mut party = party_with(vec![porter(5, 10.0), porter(9, 0.0)]);
        let walks = party.cut_crew(1, &target);
        let carried = walks
            .iter()
            .find(|w| w.workers == ONE_PORTER)
            .expect("a porter");
        assert_eq!(
            (carried.turns_left, carried.walk_turns, carried.cargo),
            (1, 6, 10.0),
            "it lands its pack on its own walk, and does not walk back out"
        );
        assert_eq!(party.on_the_road.len(), 1);
        assert!(
            party.on_the_road[0].turns_out == 9,
            "the empty porter stays on"
        );
    }

    /// A load / walker split carries the fodder and materials in the bulk's proportion, and a pack
    /// that lands hands them over.
    #[test]
    fn a_pack_carries_its_share_of_the_loads_goods() {
        let mut party = WorkParty::posted(UVec2::ZERO, 6, 6);
        party.workers = 2;
        party.walk_out_remaining = NO_WALK;
        party.open_turn();
        let goods = CarriedGoods {
            fodder: 4.0,
            materials: vec![CarriedMaterial {
                material: "fibre".to_string(),
                band: crate::materials_config::BandKey::default(),
                characteristics: Default::default(),
                amount: 2.0,
            }],
        };
        party.close_turn_classed(
            SourceTake {
                cargo: NOTHING_CARRIED,
                bulk: 20.0,
            },
            &CargoClasses::new(),
            &goods,
            10.0,
            NO_KEEPING,
        );
        assert_eq!(party.hunters_on_the_road(), 2);
        for walker in &party.on_the_road {
            let goods = goods_of(&walker.lots);
            assert!((goods.fodder - 2.0).abs() < 1e-5);
            assert!((goods.materials[0].amount - 1.0).abs() < 1e-5);
        }
        assert!(party.load.is_empty(), "the whole load left");
        let mut landed = Vec::new();
        for _ in 0..6 {
            landed.extend(party.open_turn().packs);
        }
        let fodder: f32 = landed.iter().map(|pack| pack.goods.fodder).sum();
        assert!((fodder - 4.0).abs() < 1e-5, "both packs land their hay");
    }

    /// A party still walking out turns round and walks back what it covered, carrying nothing.
    #[test]
    fn a_party_walking_out_walks_back_what_it_covered() {
        let mut party = WorkParty::posted(UVec2::ZERO, 6, 6);
        party.workers = 3;
        party.open_turn();
        party.open_turn();
        let walks = party.walk_home(&crate::components::LaborTarget::Scout);
        assert_eq!(walks.len(), 1);
        assert_eq!((walks[0].workers, walks[0].turns_left), (3, 2));
        assert_eq!(walks[0].cargo, NOTHING_CARRIED);
    }

    /// A walk of no length — a road covering the run — lands every pack the turn it fills and never
    /// takes anybody away.
    #[test]
    fn a_walk_of_no_length_delivers_the_turn_the_pack_fills() {
        let mut party = WorkParty::posted(UVec2::ZERO, NO_WALK, NO_WALK);
        party.workers = 2;
        let open = party.open_turn();
        assert_eq!(open.present, 2, "nobody walks out on a walk of no length");
        let close = party.close_turn(
            SourceTake {
                cargo: 30.0,
                bulk: 30.0,
            },
            10.0,
        );
        assert_eq!(close, 30.0);
        assert_eq!(party.hunters_on_the_road(), NOBODY_ON_THE_ROAD);
    }

    /// ⛔ **THE BIG CARCASS** — a quarry heavier than one pack is carried over several porters, one
    /// pack's worth each, and what none of them could shoulder stays in the load: nothing a
    /// resident band would have wasted is wasted here.
    #[test]
    fn a_carcass_heavier_than_one_pack_goes_home_over_several_porters() {
        let (carry, body) = (40.0_f32, 300.0_f32);
        let pack = crate::fauna::one_pack_biomass(carry, body);
        assert_eq!(
            pack, carry,
            "a carcass too big for one pack goes as a pack's worth"
        );
        let mut party = WorkParty::posted(UVec2::ZERO, 2, 2);
        party.workers = 10;
        party.walk_out_remaining = NO_WALK;
        party.open_turn();
        party.close_turn(
            SourceTake {
                cargo: body,
                bulk: body,
            },
            pack,
        );
        assert_eq!(
            party.hunters_on_the_road(),
            7,
            "seven packs of forty off three hundred"
        );
        let mut home = 0.0_f32;
        for _ in 0..10 {
            home += party.step(pack, |_| SourceTake::default()).0;
        }
        assert!(
            (home + party.load_cargo() - body).abs() < 1e-2,
            "every part of the carcass is home or still in the load: {home} + {}",
            party.load_cargo()
        );
        assert!(
            party.load_cargo() > 0.0,
            "the part no pack could take is still there, not wasted"
        );
    }

    /// Smaller than a pack, a quarry is seated in WHOLE animals — the carrying-home reading rounds
    /// down, because nobody walks away from the rest of the load.
    #[test]
    fn a_pack_seats_whole_animals_and_rounds_down() {
        assert_eq!(crate::fauna::one_pack_biomass(40.0, 15.0), 30.0);
        assert_eq!(crate::fauna::one_pack_biomass(40.0, 40.0), 40.0);
    }

    /// ⛔ **A ROAD SHORTENS THE WALK, AND ONE THAT COVERS THE RUN ENDS IT** — through the supply
    /// network's own `free_pooling_reach_tiles`, over a real road registry, so what a road does for
    /// a caravan and what it does for a supply link are one reading of one road.
    #[test]
    fn a_road_shortens_the_walk_and_one_covering_the_run_takes_it_to_zero() {
        use crate::intensification::LadderConfig;
        use crate::routes::{
            road_rung_span, trace_path, traffic_ceiling, RoadAccess, RoadRegistry,
        };
        let ladder = LadderConfig::builtin();
        let labor = LaborConfig::builtin();
        let supply = crate::supply_network_config::SupplyNetworkConfig::builtin();
        let widest = crate::routes::max_route_reach_tiles(&ladder);
        let (width, height) = (40, 40);
        let geometry = (width, height, false);
        let (band, source) = (UVec2::new(5, 10), UVec2::new(13, 10));
        let walk = |roads: &RoadRegistry| {
            resolve_walk(
                band,
                source,
                &labor,
                &supply,
                roads,
                &RoadAccess::NEUTRAL,
                widest,
                geometry,
            )
            .expect("an 8-hex source is past the apron")
            .0
        };
        let run = trace_path(band, source, width, height, false, &RoadRegistry::default());
        let paved_to = |position: f32| {
            let mut roads = RoadRegistry::default();
            for tile in &run {
                roads
                    .road_or_trail(*tile, &ladder)
                    .set_position(position, &ladder);
            }
            roads
        };
        let bare = walk(&RoadRegistry::default());
        assert_eq!(bare, 6, "no road: Ray's formula");
        let trail = walk(&paved_to(traffic_ceiling(&ladder)));
        assert!(
            trail < bare,
            "a worn trail must shorten the walk: {trail} vs {bare}"
        );
        let (base, span) = road_rung_span(
            shipped::route_dirt_road(),
            &ladder,
            crate::routes::remoteness_multiplier(0, &ladder),
        );
        let road = walk(&paved_to(base + span));
        assert_eq!(
            road, NO_WALK,
            "a road covering the run takes the walk to zero"
        );
    }

    /// ⛔ **A FOREIGN KEPT ROAD SHORTENS A PARTY'S WALK BY ITS SHARE, AND A ROAD-RIGHTS TREATY MAKES
    /// IT WHOLE** — read through `resolve_walk`, the real seam a work party's posting, the assign-time
    /// seed and the compose query all walk through. A road covering the run takes the keeper's own
    /// people's walk to zero; the same road under a foreigner's feet is worth only `max(trail,
    /// floor(share × reach))` of the free link reach.
    #[test]
    fn a_foreign_road_shortens_the_walk_by_its_share_and_road_rights_make_it_whole() {
        use crate::intensification::LadderConfig;
        use crate::ladder_ids::shipped;
        use crate::orders::FactionId;
        use crate::routes::{
            road_rung_span, trace_path, ForeignRoads, RoadAccess, RoadKeeper, RoadRegistry, Walker,
            NEAR_ENOUGH_TO_KEEP,
        };
        use crate::treaties::{Treaties, TreatyTerms};
        const KEEPER_PEOPLE: FactionId = FactionId(0);
        const WALKING_PEOPLE: FactionId = FactionId(1);
        /// Half of a dirt road's reach is under the trail's, so the floor decides.
        const HALF_SHARE: f32 = 0.5;
        let ladder = LadderConfig::builtin();
        let labor = LaborConfig::builtin();
        let supply = crate::supply_network_config::SupplyNetworkConfig::builtin();
        let widest = crate::routes::max_route_reach_tiles(&ladder);
        let (width, height) = (40, 40);
        let geometry = (width, height, false);
        let (band, source) = (UVec2::new(5, 10), UVec2::new(13, 10));
        let run = trace_path(band, source, width, height, false, &RoadRegistry::default());
        let (base, span) = road_rung_span(
            shipped::route_dirt_road(),
            &ladder,
            crate::routes::remoteness_multiplier(0, &ladder),
        );
        let mut roads = RoadRegistry::default();
        for tile in &run {
            let road = roads.road_or_trail(*tile, &ladder);
            road.set_position(base + span, &ladder);
            road.take_keeper(
                RoadKeeper {
                    faction: KEEPER_PEOPLE,
                    band: crate::components::BandId(1),
                },
                NEAR_ENOUGH_TO_KEEP,
                &ladder,
            );
        }
        let none = Treaties::default();
        let rule = ForeignRoads::new(HALF_SHARE, &ladder);
        let walk = |people: FactionId, treaties: &Treaties| {
            resolve_walk(
                band,
                source,
                &labor,
                &supply,
                &roads,
                &RoadAccess {
                    walker: Walker::new(people, treaties),
                    foreign: rule,
                },
                widest,
                geometry,
            )
            .expect("an 8-hex source is past the apron")
            .0
        };
        let bare = resolve_walk(
            band,
            source,
            &labor,
            &supply,
            &RoadRegistry::default(),
            &RoadAccess::NEUTRAL,
            widest,
            geometry,
        )
        .expect("past the apron")
        .0;
        let own = walk(KEEPER_PEOPLE, &none);
        let foreign = walk(WALKING_PEOPLE, &none);
        assert_eq!(own, NO_WALK, "the keeper's own road covers the run");
        assert!(
            foreign > own && foreign < bare,
            "a foreigner's walk is shortened, but by less: own {own}, foreign {foreign}, bare {bare}"
        );
        let mut rights = Treaties::default();
        rights.set(
            KEEPER_PEOPLE,
            WALKING_PEOPLE,
            TreatyTerms {
                road_rights: true,
                ..Default::default()
            },
            1,
        );
        assert_eq!(
            walk(WALKING_PEOPLE, &rights),
            own,
            "road rights make the road whole for the partner"
        );
    }

    /// A walker delivers on the turn its walk ends and rejoins after the round trip.
    #[test]
    fn a_walker_delivers_after_the_walk_and_rejoins_after_the_round_trip() {
        let walk = 3u32;
        let mut party = WorkParty::posted(UVec2::ZERO, walk, walk);
        party.workers = 1;
        party.walk_out_remaining = NO_WALK;
        party.open_turn();
        party.close_turn(
            SourceTake {
                cargo: 5.0,
                bulk: 5.0,
            },
            5.0,
        );
        assert_eq!(party.next_load_home_in(), walk);
        let mut landed_on = None;
        let mut back_on = None;
        for turn in 1..=(3 * walk) {
            let open = party.open_turn();
            if open.delivered > 0.0 {
                landed_on = Some(turn);
            }
            if back_on.is_none() && open.present == 1 {
                back_on = Some(turn);
            }
            party.close_turn(SourceTake::default(), 5.0);
        }
        assert_eq!(landed_on, Some(walk));
        assert_eq!(
            back_on,
            Some(2 * walk + 1),
            "absent for the whole round trip"
        );
    }

    /// A pack of `cargo` that kept no time at the source and walked `walk` turns.
    fn fresh_pack(walk: u32, cargo: f32) -> LandedPack {
        LandedPack {
            walk_turns: walk,
            cargo,
            ..LandedPack::default()
        }
    }

    /// **A PACK THAT SURVIVES ITS WALK LANDS WHOLE** ([`TransitRot::kept_of_landed`]): flesh keeps 4
    /// turns, so a walk-3 pack is kept entire however slowly the band eats; a walk of the shelf life is
    /// lost whole; a walk of none is fresh. Spoilage of a surplus is the band's, not the row's.
    #[test]
    fn a_pack_that_survives_its_walk_lands_whole() {
        const PACK: f32 = 6.0;
        let keeping = crate::demographics_config::DemographicsConfig::builtin()
            .keeping
            .clone();
        let flesh_shelf = crate::spoilage::base_shelf_life(&keeping, "flesh").expect("flesh keeps");
        let rot = TransitRot::single(&keeping, "flesh");
        let last_walk = flesh_shelf as u32 - 1;
        for walk in NO_WALK..=last_walk {
            assert_eq!(
                rot.kept_of_landed(&fresh_pack(walk, PACK)),
                PACK,
                "walk {walk} lands whole"
            );
        }
        assert_eq!(
            rot.kept_of_landed(&fresh_pack(last_walk + 1, PACK)),
            NOTHING_CARRIED
        );
    }

    /// **A pack carries what its load was made of, and lands with the walk it came on** (#706) —
    /// the two facts the transit rot reads. A load of flesh and grain splits into packs in its own
    /// proportions, each pack is handed over with its porter's walk, and the classes of every pack
    /// home sum to what was loaded.
    #[test]
    fn a_pack_carries_its_loads_classes_home_with_its_walk() {
        const WALK: u32 = 6;
        const PACK: f32 = 10.0;
        const LOAD: f32 = 20.0;
        const FLESH_SHARE: f32 = 0.75;
        let mut party = WorkParty::posted(UVec2::ZERO, WALK, WALK);
        party.workers = 4;
        party.walk_out_remaining = NO_WALK;
        party.open_turn();
        let classes: CargoClasses = [
            ("flesh".to_string(), LOAD * FLESH_SHARE),
            ("dry".to_string(), LOAD * (1.0 - FLESH_SHARE)),
        ]
        .into_iter()
        .collect();
        let landed_now = party.close_turn_classed(
            SourceTake {
                cargo: LOAD,
                bulk: LOAD,
            },
            &classes,
            &CarriedGoods::default(),
            PACK,
            NO_KEEPING,
        );
        assert!(
            landed_now.is_none(),
            "a walked pack does not land the turn it leaves"
        );
        assert_eq!(
            party.hunters_on_the_road(),
            2,
            "two packs of ten off twenty"
        );
        let mut packs = Vec::new();
        for _ in 0..WALK {
            packs.extend(party.open_turn().packs);
        }
        assert_eq!(packs.len(), 2, "both porters reach home after the walk");
        for pack in &packs {
            assert_eq!(pack.walk_turns, WALK, "each pack lands with its walk");
            assert!(
                (pack.aged[0].classes["flesh"] / pack.cargo - FLESH_SHARE).abs() < 1e-5,
                "each pack is three-quarters flesh, as the load was"
            );
        }
        let home: f32 = packs
            .iter()
            .flat_map(|pack| pack.aged.iter().flat_map(|slice| slice.classes.values()))
            .sum();
        assert!(
            (home - LOAD).abs() < 1e-4,
            "every class of the load came home: {home}"
        );
    }

    /// The pricing a one-hand gathering crew resolves at, on the shipped roster — `kit_id` stocked
    /// when `stocked`, a bare-handed crew otherwise.
    fn gather_pricing(kit_id: &str, stocked: bool) -> CaravanPricing {
        let equipment = crate::equipment_config::EquipmentConfig::builtin();
        let labor = LaborConfig::builtin();
        let kit = equipment
            .kit(kit_id)
            .expect("the shipped roster carries the kit");
        let mut wear = crate::components::BandEquipment::default();
        if stocked {
            // The shipped spawn owns nothing, so the crew is handed one basket.
            wear.stock(
                "baskets",
                1,
                &equipment.items["baskets"].default_tier().id,
                None,
            );
        }
        CaravanPricing::resolve(
            &equipment,
            &kit,
            1.0,
            1.0,
            crate::components::SourcePriority::Normal,
            &wear,
            &[],
            &labor,
            &crate::expedition_config::ExpeditionConfig::builtin()
                .carry
                .clone(),
        )
    }

    /// **The first landing of one hand picking `rate` a turn into a pack of `hold`**, walking `walk`
    /// turns: the turn it lands and the bulk the pack carried.
    fn first_landing(rate: f32, hold: f32, walk: u32) -> (u32, f32) {
        let mut party = WorkParty::posted(UVec2::ZERO, walk, walk);
        party.workers = 1;
        for turn in 1..=200 {
            let open = party.open_turn();
            party.close_turn_classed(
                SourceTake {
                    cargo: open.present as f32 * rate,
                    bulk: open.present as f32 * rate,
                },
                &CargoClasses::new(),
                &CarriedGoods::default(),
                hold,
                NO_KEEPING,
            );
            if let Some(pack) = open.packs.first() {
                return (turn, pack.bulk);
            }
        }
        panic!("a pack must land within the horizon");
    }

    /// ⛔ **A FAR BASKET'S PACK IS ITS HOLD, AND PICKING FASTER FILLS IT SOONER, NOT BIGGER.** The
    /// basket's `forage_hold` (40) is a fact about the container; its `forage_carry` (8) is how much a
    /// hand picks a turn. The gatherer walks home only when the container is full, so it picks for
    /// several turns first, and a doubled picking rate shortens the fill without changing the pack.
    #[test]
    fn a_baskets_pack_is_its_hold_and_a_faster_hand_fills_it_sooner_not_bigger() {
        const WALK: u32 = 3;
        let basket = gather_pricing("gathering", true);
        let bare = gather_pricing("none", false);
        assert!(
            basket.forage_hold > basket.forage_carry,
            "a basket holds many turns of picking: hold {} against rate {}",
            basket.forage_hold,
            basket.forage_carry
        );
        assert!(
            basket.forage_hold > bare.forage_hold,
            "a basket holds more than bare hands"
        );
        let (slow_turn, slow_bulk) = first_landing(basket.forage_carry, basket.forage_hold, WALK);
        let (fast_turn, fast_bulk) =
            first_landing(2.0 * basket.forage_carry, basket.forage_hold, WALK);
        assert!(
            (slow_bulk - basket.forage_hold).abs() < 1e-3
                && (fast_bulk - basket.forage_hold).abs() < 1e-3,
            "the pack is the hold whatever the rate: {slow_bulk} and {fast_bulk}"
        );
        let turns_to_fill = (basket.forage_hold / basket.forage_carry).ceil() as u32;
        assert!(
            turns_to_fill > 1 && slow_turn > WALK + turns_to_fill,
            "the gatherer picks for {turns_to_fill} turns before walking, so the first landing \
             ({slow_turn}) is past the walk out and the fill"
        );
        assert!(
            fast_turn < slow_turn,
            "a faster hand fills the same pack sooner: {fast_turn} against {slow_turn}"
        );
    }

    /// ⛔ **A PORTER LEAVES BEFORE THE OLDEST FOOD SPOILS.** Fresh plant keeps 8 turns and the walk is
    /// 6, so food that has kept 1 turn lands aged 7 (kept) and food that waits one more turn would
    /// land aged 8 (lost). With a hand present a porter leaves with a part-full pack the turn the
    /// load's oldest food reaches that edge; without the rule it waits for a full pack and loses it.
    /// With no hand present the food rots where it lies, counted and never income.
    #[test]
    fn a_porter_leaves_with_a_part_full_pack_before_the_food_spoils() {
        const WALK: u32 = 6;
        const BIG_PACK: f32 = 100.0;
        const CARGO: f32 = 10.0;
        let keeping = crate::demographics_config::DemographicsConfig::builtin()
            .keeping
            .clone();
        let shelf =
            crate::spoilage::base_shelf_life(&keeping, "fresh_plant").expect("keeps") as u32;
        assert_eq!(
            shelf,
            WALK + 2,
            "fixture: the edge falls on the second turn"
        );
        let classes: CargoClasses = [("fresh_plant".to_string(), CARGO)].into_iter().collect();
        let run = |keeping: Option<&crate::demographics_config::KeepingConfig>, workers: u32| {
            let mut party = WorkParty::posted(UVec2::ZERO, WALK, WALK);
            party.workers = workers;
            party.walk_out_remaining = NO_WALK;
            let mut rotted = NOTHING_CARRIED;
            let mut leaving_turn = None;
            for turn in 1..=4 {
                party.open_turn();
                let take = if turn == 1 { CARGO } else { NOTHING_CARRIED };
                let take_classes = if turn == 1 {
                    classes.clone()
                } else {
                    CargoClasses::new()
                };
                party.close_turn_classed(
                    SourceTake {
                        cargo: take,
                        bulk: take,
                    },
                    &take_classes,
                    &CarriedGoods::default(),
                    BIG_PACK,
                    keeping,
                );
                rotted += party.take_rotted_at_source();
                if leaving_turn.is_none() && party.hunters_on_the_road() > 0 {
                    leaving_turn = Some(turn);
                }
            }
            (party, leaving_turn, rotted)
        };
        let (mut party, leaving, rotted) = run(Some(&keeping), 1);
        assert_eq!(
            leaving,
            Some(2),
            "the porter leaves on turn 2, the turn the food is one turn from being lost"
        );
        assert_eq!(rotted, NOTHING_CARRIED, "nothing rotted: it left in time");
        let mut landed = None;
        for _ in 0..WALK {
            landed = landed.or_else(|| party.open_turn().packs.into_iter().next());
        }
        let pack = landed.expect("the part-full pack lands after its walk");
        assert!(
            (pack.cargo - CARGO).abs() < 1e-4,
            "a part-full pack: {}",
            pack.cargo
        );
        assert_eq!(
            pack.aged[0].age, 1,
            "its food had kept one turn when it left"
        );
        assert_eq!(
            lost_on_landing(&pack, "fresh_plant", &keeping),
            NOTHING_CARRIED,
            "and it lands in time"
        );
        // Control: with no keeping to read the porter waits for a full pack.
        let (_, waiting, _) = run(NO_KEEPING, 1);
        assert_eq!(
            waiting, None,
            "without the rule nobody leaves for a part-full pack"
        );
        // No hand present: the food rots at the source once it can no longer be saved.
        let (party, leaving, rotted) = run(Some(&keeping), 0);
        assert_eq!(leaving, None, "nobody is there to carry it");
        assert!(
            (rotted - CARGO).abs() < 1e-4,
            "it rots where it lies: {rotted}"
        );
        assert!(party.load.is_empty(), "the rotten food left the load");
    }

    /// ⛔ **THE ROT TALLY NEVER OUTLIVES ITS TURN.** The live turn never drains it (only the
    /// forecast does), so a new turn must start it at nothing, or a forecast clone counts every
    /// past turn's rot again and the row's spoiled figure climbs for as long as the row exists.
    #[test]
    fn a_new_turn_starts_the_rot_tally_at_nothing() {
        const WALK: u32 = 6;
        const PAST_ROT: f32 = 10.0;
        let mut party = WorkParty::posted(UVec2::ZERO, WALK, WALK);
        party.walk_out_remaining = NO_WALK;
        party.rotted_at_source = PAST_ROT;
        party.open_turn();
        assert_eq!(
            party.take_rotted_at_source(),
            NOTHING_CARRIED,
            "last turn's rot is not this turn's"
        );
    }

    /// The one-way walk the keepers-at-the-site fixtures use, in turns.
    const KEEPERS_WALK: u32 = 6;
    /// A take big enough to fill a pack every turn.
    const A_PACK_A_TURN: f32 = 5.0;
    /// Turns the keepers fixtures run.
    const KEEPERS_TURNS: u32 = 12;

    /// A far party of `workers` hands standing at the source, keeping `keep_hands`.
    fn keeping_party(workers: u32, keep_hands: f32) -> WorkParty {
        let mut party =
            WorkParty::posted(UVec2::ZERO, KEEPERS_WALK, KEEPERS_WALK).keeping(keep_hands);
        party.workers = workers;
        party.walk_out_remaining = NO_WALK;
        party
    }

    /// One caravan turn at a take of `bulk`, returning the hands present at the source after it.
    fn keepers_turn(party: &mut WorkParty, bulk: f32) -> u32 {
        party.open_turn();
        party.close_turn(SourceTake { cargo: bulk, bulk }, A_PACK_A_TURN);
        party.hunters_present()
    }

    /// ⛔ **A SITE'S KEEPERS STAY AT THE SITE** — a party that is only its keeper sends nobody home,
    /// turn after turn, and its take waits in the load.
    #[test]
    fn a_keeper_only_party_sends_no_porter_and_the_keeper_stays_present() {
        let mut party = keeping_party(1, 0.6);
        for _ in 0..KEEPERS_TURNS {
            assert_eq!(
                keepers_turn(&mut party, A_PACK_A_TURN),
                1,
                "the keeper is present"
            );
            assert_eq!(party.hunters_on_the_road(), NOBODY_ON_THE_ROAD);
        }
        assert!(
            party.load_bulk() > NOTHING_CARRIED,
            "the take waits at the source for a carrier"
        );
    }

    /// Gatherers past the keepers still walk loads home; the keepers never do.
    #[test]
    fn gatherers_walk_loads_home_and_the_keeper_never_leaves() {
        let mut party = keeping_party(3, 1.0);
        let mut ever_walked = false;
        for _ in 0..KEEPERS_TURNS {
            let present = keepers_turn(&mut party, A_PACK_A_TURN * 3.0);
            assert!(present >= 1, "a keeper is at the source every turn");
            ever_walked |= party.hunters_on_the_road() > NOBODY_ON_THE_ROAD;
        }
        assert!(ever_walked, "the gatherers carry loads: liveness");
    }

    /// A row that keeps nothing sends its last hand too, exactly as before.
    #[test]
    fn a_row_with_no_keeping_sends_every_hand_as_before() {
        let mut party = keeping_party(1, NO_HANDS_KEPT);
        assert_eq!(
            keepers_turn(&mut party, A_PACK_A_TURN),
            0,
            "the lone hand walks the pack"
        );
        assert_eq!(party.hunters_on_the_road(), 1);
    }

    /// The keeping figure of a row that keeps nothing.
    const NO_HANDS_KEPT: f32 = 0.0;

    /// ⛔ **THE FORECAST FOLLOWS THE TURN** — a keeper-only far row lands no load within the horizon,
    /// where the same row with no keeping lands one.
    #[test]
    fn the_forecast_for_a_keeper_only_row_lands_no_load() {
        const HORIZON: u32 = 40;
        let by_hand = |keep_hands: f32| {
            let party = keeping_party(1, keep_hands);
            forecast_caravan(&party, HORIZON, A_PACK_A_TURN, NO_TRANSIT_ROT, |present| {
                Some(SourceTake {
                    cargo: A_PACK_A_TURN * take_hands_present(present, keep_hands),
                    bulk: A_PACK_A_TURN * present as f32,
                })
            })
        };
        assert_eq!(
            by_hand(0.6).first_load_turn,
            NO_LOAD_WITHIN_HORIZON,
            "the keeper never leaves, so nothing lands"
        );
        assert_ne!(
            by_hand(NO_HANDS_KEPT).first_load_turn,
            NO_LOAD_WITHIN_HORIZON,
            "control: with no keeping the lone hand walks a load home"
        );
    }
}
