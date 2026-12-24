//! **The outfitting window — one per band, open until the turn is finalized.**
//!
//! Nothing at the *spawn* grants a band anything: `equipment.json` ships `start_stock_fraction: 0.0`,
//! and no material declares a start stock (the mechanism that let one is deleted). Everything a band
//! owns comes through this window — **one carry budget**, the band's working-age hands × one
//! worker's pack ([`crate::carry::carry_capacity`]), spent on kits and materials
//! alike in the one load currency ([`crate::carry::CarryLoad`]), and composed *after*
//! the generated map is on screen.
//!
//! **A band is never bare-handed while it decides.** The sim commits the campaign's **default
//! outfit** on the band the moment it exists ([`outfit_band_with_defaults`]), so the player's pick is
//! a *revision* of an outfit the band is standing in rather than a form that must be submitted for
//! anything to happen. A default that only a client drew could not survive a card nobody commits.
//!
//! **Every band gets a window, not just the one that spawned.** A band that splits off hands its
//! splinter a window of its own, standing at the outfit that split has just given it
//! ([`crate::systems::split_band_from_parent`]). **Turn one is not special** — only the *parent's
//! state* differs:
//!
//! - The spawned band's window carries a **GRANT**, a carry budget it may mint against, and a
//!   splinter of a band whose grant is still unspent takes a slice of that grant rather than of a
//!   ledger.
//!   Those windows [`LoadoutSupply::Grant`] and their picks **mint**.
//! - From turn two nobody holds a grant, so a splinter's window is a
//!   [`LoadoutSupply::Parent`] one: its picks **move** gear and material out of the parent's own
//!   ledger, and the cap is what the parent can supply **and** what the splinter can carry.
//!
//! **Windows close on the turn advance and on nothing else** — committing a loadout does not close
//! one, so the whole of a turn is a working surface: the player tries a pick and revises it as often
//! as they like. An allocation is therefore a **replacement**, not a purchase (see
//! [`apply_starting_loadout`]). A `SetStartingLoadout` naming a band with no open window is rejected
//! whole rather than partially honoured, and nothing re-opens a window.

use std::collections::{BTreeMap, BTreeSet};

use bevy::prelude::*;
use serde::{Deserialize, Serialize};

use crate::{
    carry::{goods_cut, scale_units_by_ratio, CarryConfig, CarryLoad, GoodsCut},
    components::{BandEquipment, BandId, LocalStore, PopulationCohort, StartingUnit},
    equipment_config::EquipmentConfigHandle,
    expedition_config::{ExpeditionConfig, ExpeditionConfigHandle},
    materials_config::MaterialsConfigHandle,
    orders::FactionId,
    recipes_config::RecipesConfigHandle,
    scalar::{scalar_from_f32, scalar_zero, Scalar},
    start_profile::ActiveStartProfile,
};

/// **The reading every material picked in the opening loadout arrives at, on every axis that
/// material declares** — the middle of the range: what the band scavenged before setting out is
/// unremarkable.
///
/// One number rather than a per-material table, because a spread would be a claim nothing makes: the
/// player picks a *quantity* of a generic material, not a provenance. It is faithful to what the
/// retired per-material start stocks read (`stone` 0.5/0.5, `wood` 0.5/0.6).
pub const OPENING_MATERIAL_READING: f32 = 0.5;

/// **Where a window's gear comes from** — the one fact that decides whether a pick *mints* or
/// *moves*, and therefore what caps it.
///
/// It is an enum rather than a pair of "meaningful only when…" fields because the two cases are
/// bounded by different things: a grant by a carry budget the world handed out, a parent take by
/// that **and** by what another band is standing on right now. **Both carry a carry budget** — one
/// rule on every turn: a departing band may take what its workers can carry.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub enum LoadoutSupply {
    /// **MINTED against the world's opening grant.** The spawned band's window, and a splinter of a
    /// band whose own grant is still unspent. Each band's grant is its own carry: the opening
    /// band's and a parent's after a split are [`crate::carry::band_carry_capacity`], a splinter's
    /// is `carry_capacity(asked)` — so across a split the two carries add up to the parent's before
    /// it, and no load unit is minted twice or lost.
    Grant {
        /// **The carry this window was struck at**, in [`CarryLoad`] units — goods AND food — or
        /// `None` when the window's carry is **the band's own, read live**
        /// ([`crate::carry::band_carry_capacity`]): the opening band, and a granting parent after a
        /// split. A splinter's is `Some(carry_capacity(asked))`, the workers who crossed. Read it
        /// through [`LoadoutWindow::carry`]. **Derived, never configured.**
        ///
        /// Live rather than struck for a band's own carry because the world-build pass runs one
        /// demographic step after the window opens: a struck value would leave the card a few
        /// tenths off the band panel's `carryCapacity`.
        carry_budget: Option<Scalar>,
    },
    /// **MOVED out of `parent`'s ledger** — a splinter of a band with no grant left. The cap is what
    /// the parent can supply **and** its `carry_budget` ([`Self::struck_carry`]), and the standing take is the record of
    /// what has already crossed.
    Parent {
        /// The band this take is drawn from.
        parent: BandId,
        /// **The expanded ITEM take standing against the parent**, `item → whole units`.
        ///
        /// Recorded rather than re-derived, and that is what makes a revision exact: the band's own
        /// ledger is *the take minus whatever its own splinters have since taken off it*, so
        /// "reduce this band's take from 5 spears to 3" cannot be read off the ledger once the band
        /// has itself split.
        items: BTreeMap<String, u32>,
        /// **The material take standing against the parent**, `material → amount`, in the same
        /// fixed point the store holds. Fractional, because a split's default take is
        /// `share × total` and the store is continuous.
        materials: BTreeMap<String, Scalar>,
        /// **The splinter's whole carry**, `carry_capacity(asked)` — what the goods of an
        /// order are checked against. Goods load first; the food fills the room they leave
        /// ([`SplitDowry`]).
        carry_budget: Scalar,
    },
}

impl LoadoutSupply {
    /// **The carry this window was struck at**, or `None` when it is the band's own, read live —
    /// see [`LoadoutWindow::carry`], which is what every reader asks.
    pub fn struck_carry(&self) -> Option<Scalar> {
        match self {
            LoadoutSupply::Grant { carry_budget } => *carry_budget,
            LoadoutSupply::Parent { carry_budget, .. } => Some(*carry_budget),
        }
    }

    /// The band a take is drawn from, or `None` for a grant.
    pub fn parent(&self) -> Option<BandId> {
        match self {
            LoadoutSupply::Grant { .. } => None,
            LoadoutSupply::Parent { parent, .. } => Some(*parent),
        }
    }
}

/// **One band's outfitting window.**
///
/// `open` is set when the window is opened — by [`stamp_starting_loadout`] at world build, or by
/// [`crate::systems::split_band_from_parent`] at a split — and cleared by
/// [`close_opening_window`] and by nothing else. In particular **not** by
/// [`apply_starting_loadout`], which is what lets the player revise a pick for the whole turn.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct LoadoutWindow {
    pub open: bool,
    /// Where this window's gear comes from, and what caps it. See [`LoadoutSupply`].
    pub supply: LoadoutSupply,
    /// **The kit rows the last accepted order named** — the accepted allocation, which is what the
    /// picker re-draws and what a revision replaces. **No fresh window is empty, and on every one of
    /// them these rows describe gear the band is actually holding**: a take splinter opens at its
    /// **default take**, denominated in kits by [`crate::systems::split_band_from_parent`], a grant
    /// splinter at the **split default** minted for it ([`split_default_outfit`]), and the opening
    /// band at the **default outfit** [`outfit_band_with_defaults`] has just minted. Either way
    /// re-sending them unchanged is an exact no-op.
    pub kits: Vec<KitAllocation>,
    /// The material rows the last accepted order named, the twin of [`Self::kits`].
    pub materials: Vec<MaterialAllocation>,
    /// **A splinter's larder dowry** — `None` on a window opened by no split (the opening band),
    /// whose larder is **fixed**: it counts against the carry and cannot be traded for tools,
    /// because there is nowhere to leave it. See [`SplitDowry`] and
    /// [`LoadoutWindow::food_is_fixed`].
    pub dowry: Option<SplitDowry>,
}

/// **The food a splinter may take, and the food it has taken** (#732).
///
/// # A SPLIT LOADS GOODS FIRST, AND FOOD FILLS THE ROOM LEFT
///
/// The kits and materials on the card are loaded first; the food that crosses is
/// `min(share mass, carry − goods load)` — so taking fewer tools brings more food, and that is the
/// player's food dial without a food row. **Every accepted order re-resolves it**
/// ([`resolve_split_food`]): raising the goods hands food back to the parent, lowering them takes
/// more, never past the proportional share recorded here. Food and hay scale together, in the
/// share's own proportion.
///
/// **That is a TAKE's food (turn two on).** A turn-one splinter's window is a fixed-larder Grant: it
/// takes its whole share at once, held to its carry less its opening allowance, and the food does not
/// move with its goods ([`LoadoutWindow::food_is_fixed`]).
///
/// The food is always **physical** — it moves between the parent's larder and the splinter's on
/// both arms — while a grant's goods are minted; that is still "a grant split pays once".
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SplitDowry {
    /// The band the food comes from and goes back to.
    pub parent: BandId,
    /// The splinter's full proportional share of the parent's food at the split — the most it may
    /// take.
    pub food_share: Scalar,
    /// The hay twin of [`Self::food_share`].
    pub fodder_share: Scalar,
    /// The food that has actually crossed and stands with the splinter.
    pub food_taken: Scalar,
    /// The hay that has actually crossed.
    pub fodder_taken: Scalar,
}

impl SplitDowry {
    /// **`F`** — the mass of the full share, `food + fodder_carry_weight × fodder`: the food tier's
    /// most.
    pub fn share_mass(&self, carry_cfg: &CarryConfig) -> Scalar {
        CarryLoad {
            food: self.food_share,
            fodder: self.fodder_share,
            ..CarryLoad::default()
        }
        .food_mass(carry_cfg)
    }

    /// The mass of the food that has crossed.
    pub fn carried_mass(&self, carry_cfg: &CarryConfig) -> Scalar {
        CarryLoad {
            food: self.food_taken,
            fodder: self.fodder_taken,
            ..CarryLoad::default()
        }
        .food_mass(carry_cfg)
    }
}

/// **The people an outfitting window is struck on — the band AND its detached parties.**
///
/// ⛔ **For the outfitting window, a band's parties out are part of the band.** Sending a party moves
/// a pack of carry and the party's provisions off the band; counted against the window, a long trip
/// would FREE room on a turn-one grant card (send a scout, mint more kits, recall the scout) and a
/// short one would push the band over. So the window's carry is struck on `band working + Σ party
/// workers` (unfloored, [`crate::carry::band_carry_workers`]'s rule) and its fixed larder is the
/// band's larder mass plus every party's carried provisions — detaching or recalling a party leaves
/// the card's carry, food and free room exactly where they were.
///
/// **The window only.** The band's own carry (`carry::band_carry_capacity`), the band panel and the
/// long-move shed and forecast stay the band's PRESENT people: a party does not walk with its band.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct WindowPeople {
    /// The working-age value the carry is struck on.
    pub working: Scalar,
    /// The mass of the larders that count against it: `food + fodder_carry_weight × fodder`.
    pub larder_mass: Scalar,
}

impl WindowPeople {
    /// The band alone — what a band with no party out is.
    pub fn of_band(cohort: &PopulationCohort, carry_cfg: &CarryConfig) -> Self {
        Self {
            working: crate::carry::band_carry_workers(cohort),
            larder_mass: larder_mass(&cohort.stores, carry_cfg),
        }
    }

    /// The same people with one of the band's detached parties counted back in.
    pub fn with_party(self, party: &PopulationCohort, carry_cfg: &CarryConfig) -> Self {
        Self {
            working: self.working + crate::carry::band_carry_workers(party),
            larder_mass: self.larder_mass + larder_mass(&party.stores, carry_cfg),
        }
    }
}

/// **The [`WindowPeople`] of the band on `band`** — its cohort plus every detached party whose home
/// band it is. `None` when the entity carries no cohort.
pub fn window_people(world: &World, band: Entity, carry_cfg: &CarryConfig) -> Option<WindowPeople> {
    let cohort = world.get::<PopulationCohort>(band)?;
    let mut people = WindowPeople::of_band(cohort, carry_cfg);
    for entity in world.iter_entities() {
        let (Some(expedition), Some(party)) = (
            entity.get::<crate::components::Expedition>(),
            entity.get::<PopulationCohort>(),
        ) else {
            continue;
        };
        if expedition.home_band == band {
            people = people.with_party(party, carry_cfg);
        }
    }
    Some(people)
}

/// **The items the band on `band` has out with its detached parties**, `item → units` — the gear a
/// party took from the band at launch and will place back on its fold-back.
pub fn party_held_items(world: &World, band: Entity) -> BTreeMap<String, u32> {
    let mut held: BTreeMap<String, u32> = BTreeMap::new();
    for entity in world.iter_entities() {
        let (Some(expedition), Some(ledger)) = (
            entity.get::<crate::components::Expedition>(),
            entity.get::<BandEquipment>(),
        ) else {
            continue;
        };
        if expedition.home_band != band {
            continue;
        }
        for (item, batches) in ledger.batches() {
            *held.entry(item.to_string()).or_default() +=
                batches.iter().map(|batch| batch.count).sum::<u32>();
        }
    }
    held
}

/// **A larder's carry mass** — `food + fodder_carry_weight × fodder`, the food tier of
/// [`CarryLoad`].
pub fn larder_mass(larder: &LocalStore, carry_cfg: &CarryConfig) -> Scalar {
    crate::carry::CarryLoad {
        food: larder.get(crate::FOOD),
        fodder: larder.get(crate::FODDER),
        items: 0,
        material_load: scalar_zero(),
    }
    .food_mass(carry_cfg)
}

/// **What the world lets a band START with, in goods load** — `opening_goods_per_worker × workers`,
/// for a band whose whole carry is `carry` (`workers × the porter's lift`). Game start is not a
/// carry: this is "what we say you can start with" and it is deliberately smaller than what the
/// same workers could haul once they are moving.
pub fn opening_goods_allowance(carry: Scalar, carry_cfg: &CarryConfig) -> Scalar {
    let lift = crate::carry::per_worker_carry(carry_cfg);
    if lift <= 0.0 {
        return scalar_zero();
    }
    carry.max(scalar_zero()) * Scalar::from_f32(carry_cfg.opening_goods_per_worker / lift)
}

impl LoadoutWindow {
    /// An open window with no order standing against it.
    pub fn opened(supply: LoadoutSupply) -> Self {
        Self {
            open: true,
            supply,
            kits: Vec::new(),
            materials: Vec::new(),
            dowry: None,
        }
    }

    /// **Whether this band's food is FIXED rather than yielding to its goods** — true on every
    /// GRANT window: the opening band's larder, a granting parent's, and a turn-one splinter's
    /// proportional share of its parent's larder. Game start has its own carry (an allowance for
    /// goods plus the larder it holds), so the food counts against the carry and is not traded for
    /// goods. Only a TAKE (turn two on) fills the room its goods leave.
    pub fn food_is_fixed(&self) -> bool {
        self.dowry.is_none() || matches!(self.supply, LoadoutSupply::Grant { .. })
    }

    /// **The band's whole carry**, goods and food together — the window's struck carry, or the
    /// carry of the band's people ([`WindowPeople`], its detached parties included) when it has none.
    pub fn carry(&self, people: &WindowPeople, carry_cfg: &CarryConfig) -> Scalar {
        self.supply
            .struck_carry()
            .unwrap_or_else(|| crate::carry::carry_capacity_of(people.working, carry_cfg))
    }

    /// **The goods load an order may weigh** — what `OverCarry` refuses above.
    ///
    /// A **take** (turn two on): the whole carry. Game start is not a carry, so every **grant**
    /// (the opening band, a granting parent, a turn-one splinter) mints against the *opening
    /// allowance* — `opening_goods_per_worker × workers`, capped by its carry room (the carry less
    /// the fixed larder it holds), whichever is smaller. The grant's workers are
    /// `carry ÷ the porter's lift` (its carry is struck as `workers × lift`, live for the opening
    /// band and a granting parent, struck at `asked` for a splinter), so the allowance is linear in
    /// workers and the halves of a turn-one split add up to the parent's before it.
    pub fn goods_allowance(&self, people: &WindowPeople, carry_cfg: &CarryConfig) -> Scalar {
        let carry = self.carry(people, carry_cfg);
        let room = if self.food_is_fixed() {
            (carry - people.larder_mass).max(scalar_zero())
        } else {
            carry
        };
        match self.supply {
            // Every GRANT (the opening band, a granting parent, a turn-one splinter) mints against
            // the opening allowance for its workers, never above its carry room (the carry less its
            // fixed larder).
            LoadoutSupply::Grant { .. } => room.min(opening_goods_allowance(carry, carry_cfg)),
            LoadoutSupply::Parent { .. } => room,
        }
    }

    /// Whether this window still has a grant to mint against — the test the split reads to decide
    /// whether a splinter takes a slice of the grant or a slice of the ledger.
    pub fn grants(&self) -> bool {
        self.open && matches!(self.supply, LoadoutSupply::Grant { .. })
    }

    /// This window's standing item take against its parent, `0` for a grant window.
    pub fn taken_units(&self, item: &str) -> u32 {
        match &self.supply {
            LoadoutSupply::Grant { .. } => 0,
            LoadoutSupply::Parent { items, .. } => items.get(item).copied().unwrap_or(0),
        }
    }

    /// This window's standing material take against its parent, zero for a grant window.
    pub fn taken_material(&self, material: &str) -> Scalar {
        match &self.supply {
            LoadoutSupply::Grant { .. } => scalar_zero(),
            LoadoutSupply::Parent { materials, .. } => {
                materials.get(material).copied().unwrap_or_else(scalar_zero)
            }
        }
    }
}

/// **Every band's outfitting window, keyed by band.**
///
/// Checkpoint state (`SimState`), because it is a fact about *this* world that nothing rebuilds — a
/// rollback into a turn whose windows were open must land back in a world whose windows are still
/// open, and a save must come back with the budgets and the takes it had.
///
/// [`Default`] is **no windows at all**, which is what a world that never ran worldgen (a load, a
/// bare test `App`) correctly reads as: there is nothing to outfit. A closed window is *removed*
/// rather than kept with `open: false` — a closed window can never be revised, so keeping one would
/// grow the checkpoint by a row per band ever split, forever, to record a state that is already what
/// an absent key says.
#[derive(Resource, Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct StartingLoadout {
    windows: BTreeMap<BandId, LoadoutWindow>,
}

impl StartingLoadout {
    /// This band's window, or `None` when it has none — which reads as *closed*.
    pub fn window(&self, band: BandId) -> Option<&LoadoutWindow> {
        self.windows.get(&band)
    }

    /// Whether this band has an open window right now.
    pub fn is_open(&self, band: BandId) -> bool {
        self.windows
            .get(&band)
            .map(|window| window.open)
            .unwrap_or(false)
    }

    /// This band's window for editing — the split's seam for debiting a parent's grant.
    pub fn window_mut(&mut self, band: BandId) -> Option<&mut LoadoutWindow> {
        self.windows.get_mut(&band)
    }

    /// Open (or replace) this band's window.
    pub fn open(&mut self, band: BandId, window: LoadoutWindow) {
        self.windows.insert(band, window);
    }

    /// **Shut this band's window** — removed, since a closed window is an absent one. For a band
    /// the SIM split off (`systems::break_off_breeding_excess`): the outfitting window is the
    /// player's chance to revise a split they made, and nobody made this one. The goods the split
    /// moved stay moved. Returns whether a window was there.
    pub fn close(&mut self, band: BandId) -> bool {
        self.windows.remove(&band).is_some()
    }

    /// **Shut every window** (a closed window is an absent one), returning how many were open.
    /// The one body of [`close_opening_window`] and of a mid-game scenario's load.
    pub fn close_all(&mut self) -> usize {
        let open = self.open_count();
        self.windows.clear();
        open
    }

    /// Every window, in band order.
    pub fn iter(&self) -> impl Iterator<Item = (BandId, &LoadoutWindow)> {
        self.windows.iter().map(|(band, window)| (*band, window))
    }

    /// How many windows stand open — the closing log line's number, and a fixture's liveness check.
    pub fn open_count(&self) -> usize {
        self.windows.values().filter(|window| window.open).count()
    }

    /// **What `band`'s own splinters have already taken off it**, `item → whole units`, summed over
    /// every open window drawing on it.
    ///
    /// It is the floor a revision of `band`'s own take must clear: a band that has itself split
    /// inside this turn has handed part of its stock onward, and lowering its take below what it
    /// passed on would strand that downstream take.
    pub fn onward_items(&self, band: BandId) -> BTreeMap<String, u32> {
        let mut onward: BTreeMap<String, u32> = BTreeMap::new();
        for window in self.windows.values() {
            let LoadoutSupply::Parent { parent, items, .. } = &window.supply else {
                continue;
            };
            if *parent != band {
                continue;
            }
            for (item, units) in items {
                *onward.entry(item.clone()).or_default() += *units;
            }
        }
        onward
    }

    /// The material twin of [`Self::onward_items`].
    pub fn onward_materials(&self, band: BandId) -> BTreeMap<String, Scalar> {
        let mut onward: BTreeMap<String, Scalar> = BTreeMap::new();
        for window in self.windows.values() {
            let LoadoutSupply::Parent {
                parent, materials, ..
            } = &window.supply
            else {
                continue;
            };
            if *parent != band {
                continue;
            }
            for (material, amount) in materials {
                let entry = onward.entry(material.clone()).or_insert_with(scalar_zero);
                *entry += *amount;
            }
        }
        onward
    }
}

/// One line of the kit half of a loadout: `count` of `kit_id`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct KitAllocation {
    pub kit_id: String,
    pub count: u32,
}

/// One line of the material half: `units` of `material_id`, where one budget point buys one unit.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct MaterialAllocation {
    pub material_id: String,
    pub units: u32,
}

/// **Why a `SetStartingLoadout` was refused.** Every variant refuses the **whole** command: a
/// loadout is one composition against one supply, so honouring the lines that happened to be legal
/// would spend the player's points on something they did not choose.
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum LoadoutRejection {
    #[error("this band has no open outfitting window - a window shuts on the turn advance")]
    WindowClosed,
    #[error("'{0}' is not a kit on the equipment roster")]
    UnknownKit(String),
    #[error("'{0}' carries no items, so allocating it would buy nothing")]
    KitBuysNothing(String),
    #[error("'{0}' is not one of this start profile's pickable materials")]
    UnpickableMaterial(String),
    /// The whole order — every expanded item and every material unit — weighs more than this window
    /// may carry **and more than the band already holds**. Checked on the **sum**, on both arms.
    ///
    /// ⛔ **The cap bounds what is ADDED; it never punishes a band for its carry shrinking.** A band
    /// can end up over its allowance with nobody ordering it — a worker sent out on a scout party
    /// takes a pack with them, a splinter's revision hands food back to a fixed larder — and an order
    /// that does not make it heavier (a removal, a swap that keeps or lowers the load) is accepted
    /// even while it stays over, so it can always step its way back down.
    ///
    /// The text reaches the player (the refused command's event names the band, #723), so it is
    /// rounded the way every other player-facing quantity is rather than printed at `Scalar`'s
    /// six-place `Display`.
    #[error(
        "the order weighs {:.1} against a carry of {:.1}",
        load.to_f32(),
        capacity.to_f32()
    )]
    OverCarry { load: Scalar, capacity: Scalar },
    #[error("'{0}' is allocated twice - one line per kit, one line per material")]
    DuplicateAllocation(String),
    #[error("there is no such band to outfit")]
    NoStartingBand,
    /// The parent cannot cover a line of the take. Names the item (or material) and the shortfall,
    /// because *which* pick is unaffordable is the only thing the player can act on.
    #[error("the home band can supply {available} '{id}' and {asked} were asked for")]
    ParentCannotSupply {
        id: String,
        asked: u32,
        available: u32,
    },
    /// Lowering this band's take would leave a band that split off it holding a take its own stock
    /// can no longer justify. **Refused, never clamped**: a silent clamp would move a number the
    /// player did not name.
    #[error(
        "band {band} already took {onward} '{id}' off this one, so its take cannot fall to {asked}"
    )]
    OnwardTakeStranded {
        band: u64,
        id: String,
        asked: u32,
        onward: u32,
    },
    /// A grant order asks for fewer of an item than this band's detached parties are carrying. A
    /// party's kit is the band's — taken off its shelf at launch and placed back on its fold-back —
    /// so cutting the row below it would let the band spend the freed room elsewhere and then hold
    /// more than its carry let it mint once the party came home. **Refused, never clamped.**
    #[error(
        "a party out is carrying {held_by_parties} '{id}', so the order cannot ask for {asked}"
    )]
    PartyCarries {
        id: String,
        asked: u32,
        held_by_parties: u32,
    },
}

/// **The tick the world is BUILT on**, and the one turn that does not shut a window.
///
/// `SimulationTick` opens at `0`, and building a world runs exactly one `app.update()` — Startup
/// worldgen plus one pass of the turn schedule — which is what produces the baseline frame the
/// client first draws. The player has not advanced anything yet at that point, so shutting the
/// window there would close it before the map it is composed against had ever been seen. Every
/// later update is a turn the player asked for.
pub const WORLD_BUILD_TICK: u64 = 0;

/// **Run condition: this is the world-build pass** — the one `app.update()` that builds a world,
/// before the player has advanced anything.
pub fn on_the_world_build_pass(tick: Res<crate::resources::SimulationTick>) -> bool {
    tick.0 == WORLD_BUILD_TICK
}

/// **Close every open window.** Registered before the turn's first stage, so a turn advance always
/// finds them shut — a budget is spent before the first turn resolves or it is not spent at all.
/// Idempotent: a world with nothing open closes nothing.
///
/// Skips [`WORLD_BUILD_TICK`], which is the pass that *opened* the spawned band's window.
///
/// [`on_the_world_build_pass`] is the run condition for what belongs to that pass alone.
pub fn close_opening_window(
    tick: Res<crate::resources::SimulationTick>,
    mut loadout: ResMut<StartingLoadout>,
) {
    if tick.0 == WORLD_BUILD_TICK {
        return;
    }
    if loadout.windows.is_empty() {
        return;
    }
    // A closed window is an ABSENT one — see [`StartingLoadout`]. Dropping the rows is what keeps
    // the checkpoint from growing a permanent entry per band ever split.
    let closed = loadout.close_all();
    if closed > 0 {
        info!(
            target: "shadow_scale::campaign",
            windows = closed,
            "starting_loadout.window.closed=first_turn_advance"
        );
    }
}

/// **Stamp each faction's spawned band's window open with the carry the world just built.**
/// A Startup system, chained after the spawn, because the carry is the *spawned band's* working
/// value × one worker's pack rather than anything a config states.
///
/// **One rule: what a band carries includes its food.** The window's carry is
/// [`crate::carry::band_carry_capacity`] — the band's actual working-age value, the same count the
/// long move and the published `carryCapacity` read, so the card and the band panel agree. The
/// spawned larder is **fixed** (there is nowhere to leave it), so it counts against that carry and
/// the goods may mint what it leaves, capped at the opening allowance
/// ([`LoadoutWindow::goods_allowance`], [`opening_goods_allowance`]): about
/// `2.6 × 17.8 ≈ 46` on the shipped profile — game start is not a carry.
///
/// A faction with no starting band opens nothing: there is nobody to outfit.
pub fn stamp_starting_loadout(
    mut loadout: ResMut<StartingLoadout>,
    profile: Option<Res<ActiveStartProfile>>,
    bands: Query<(&BandId, &PopulationCohort), With<StartingUnit>>,
    expedition: Option<Res<ExpeditionConfigHandle>>,
    // What each people already knows (#799) — a start profile may grant travois, and the opening
    // card must price the pack the long move will.
    discovery: Option<Res<crate::resources::DiscoveryProgressLedger>>,
    ladder: Option<Res<crate::intensification::LadderConfigHandle>>,
) {
    if profile.is_none() {
        return;
    }
    // **The lowest `BandId` WITHIN EACH FACTION — one window per people, never one per world.**
    // Worldgen places every registered faction and spawns each one the profile's roster, so a
    // globally-lowest pick would hand the whole opening allocation to whichever faction happened to
    // be placed first and leave every other people unoutfitted, with nothing on screen to say why.
    // Worldgen is the one moment at which exactly the spawned bands exist, so within a faction the
    // lowest id is that faction's opening band by construction.
    let mut opening_bands: BTreeMap<FactionId, (BandId, &PopulationCohort)> = BTreeMap::new();
    for (band, cohort) in bands.iter() {
        opening_bands
            .entry(cohort.faction)
            .and_modify(|(current, opening)| {
                if *band < *current {
                    *current = *band;
                    *opening = cohort;
                }
            })
            .or_insert((*band, cohort));
    }
    if opening_bands.is_empty() {
        return;
    }
    let expedition = expedition
        .map(|handle| handle.get())
        .unwrap_or_else(ExpeditionConfig::builtin);
    for (faction, (band, cohort)) in opening_bands {
        // The band's own carry, read live (`carry_budget: None`).
        let window = LoadoutWindow::opened(LoadoutSupply::Grant { carry_budget: None });
        let carry =
            expedition
                .carry
                .for_faction(discovery.as_deref().zip(ladder.as_deref()).is_some_and(
                    |(ledger, ladder)| {
                        crate::roaming_skills::faction_knows(
                            ledger,
                            &ladder.get(),
                            faction,
                            crate::roaming_skills::TRAVOIS_DISCOVERY_ID,
                        )
                    },
                ));
        // Worldgen has sent no party yet, so the band's people are the band.
        let people = WindowPeople::of_band(cohort, &carry);
        let carry_budget = window.carry(&people, &carry);
        let goods_allowance = window.goods_allowance(&people, &carry);
        loadout.open(band, window);
        info!(
            target: "shadow_scale::campaign",
            faction = faction.0,
            band = band.0,
            workers = cohort.working.to_f32(),
            carry_budget = carry_budget.to_f32(),
            goods_allowance = goods_allowance.to_f32(),
            "starting_loadout.window.opened"
        );
    }
}

/// **Outfit every opening band from the campaign's defaults — on the world-build pass, right after
/// its meal.** See [`outfit_band_with_defaults`] for why the default is *applied* rather than
/// suggested.
///
/// # Why after the meal, and not at Startup
///
/// The opening band's larder is fixed and counts against its carry, and the world-build pass eats
/// one meal before the player ever sees the card. Fitted at Startup, against the larder still full,
/// the default was clamped to a smaller room (≈ 42.8 on the shipped band) than the card then shows
/// (≈ 47.2), so a default that fits what the player sees was cut for nothing. It runs in the
/// Population chain straight after the meal and the rot ([`on_the_world_build_pass`]), which is
/// exactly the larder the first frame publishes.
///
/// **The band still holds its default from the moment anything can see it**: nothing captures,
/// applies a command or pools a material between the spawn and this point of the build pass — the
/// first frame is captured in the Snapshot stage of the same pass.
///
/// **Only a FRESH opening window is outfitted** — a grant with a fixed larder and no accepted rows —
/// so this can never overwrite an order a player has already placed.
pub fn outfit_opening_bands(world: &mut World) {
    let opening: Vec<BandId> = match world.get_resource::<StartingLoadout>() {
        Some(loadout) => loadout
            .iter()
            .filter(|(_, window)| {
                window.grants()
                    && window.dowry.is_none()
                    && window.kits.is_empty()
                    && window.materials.is_empty()
            })
            .map(|(band, _)| band)
            .collect(),
        None => return,
    };
    if opening.is_empty() {
        return;
    }
    // A band's faction is on its cohort, and `apply_starting_loadout` resolves the entity from the
    // pair — resolved up front so the mutable applies below borrow nothing else.
    let factions: BTreeMap<BandId, FactionId> = world
        .query::<(&BandId, &PopulationCohort)>()
        .iter(world)
        .map(|(band, cohort)| (*band, cohort.faction))
        .collect();
    for band in opening {
        let Some(faction) = factions.get(&band).copied() else {
            continue;
        };
        outfit_band_with_defaults(world, faction, band);
    }
}

/// **Give `band` its default outfit, re-fitted to its OWN carry budget, through the ordinary
/// accepted-order path.**
///
/// # ⛔ A DEFAULT IS APPLIED, NEVER SUGGESTED
///
/// A band holds its default outfit **from the moment it is created**, whether or not anybody ever
/// opens its card. That is not a convenience — it is what closes a reported loss: a player composed
/// an outfit for a splinter, never pressed *Set out*, ended the turn, and the band walked away with
/// nothing. The record showed exactly one `set_starting_loadout` that game, for the parent. **A
/// default that exists only as a client-side seed cannot survive a card nobody commits; one the sim
/// has applied cannot be lost.**
///
/// So this goes through [`apply_starting_loadout`] — the same path a player's own accepted order
/// takes — rather than writing the window's rows directly. The band's ledger and store really hold
/// the outfit, and the window's accepted rows say so **because an apply sets them**, which is what
/// makes the card and the band agree by construction and what makes a later revision a replacement
/// of something real.
///
/// # The budget is the BAND's, not the campaign's
///
/// [`fit_to_carry`] fits the kit and material defaults **together** to this band's own goods
/// allowance ([`LoadoutWindow::goods_allowance`]) — its carry less its fixed larder — materials
/// before tools, on one currency.
///
/// **Only the opening band is outfitted here.** A splinter's default is a split's question, not the
/// campaign's — one kit per worker in its parent's mix, then food, then materials
/// ([`split_default_outfit`]) — and a take window mints nothing; this returns without touching
/// either.
///
/// A refusal is structurally impossible — a fitted allocation fits by construction and its ids come
/// from a config the boot validated against both rosters — so one is logged rather than handled.
pub(crate) fn outfit_band_with_defaults(world: &mut World, faction: FactionId, band: BandId) {
    let Some(window) = world
        .get_resource::<StartingLoadout>()
        .and_then(|loadout| loadout.window(band))
        .filter(|window| window.grants())
        .cloned()
    else {
        return;
    };
    let Some(entity) = entity_of(world, band) else {
        return;
    };
    let carry = faction_carry(world, faction);
    let Some(people) = window_people(world, entity, &carry) else {
        return;
    };
    let Some(profile) = world.get_resource::<ActiveStartProfile>() else {
        return;
    };
    // **The faction's OWN archetype's loadout** - a minor people opens with its own kit defaults,
    // not the majors'. This runs on the world-build pass, the one moment the transient
    // faction -> archetype assignment is guaranteed to describe the roster.
    let archetype_index = world
        .get_resource::<crate::resources::SimulationConfig>()
        .map_or(0, |config| {
            config.start_archetype_assignment.archetype_index(faction)
        });
    let Some(archetype) = profile.profile().overrides().archetype(archetype_index) else {
        return;
    };
    let opening = &archetype.opening_loadout;
    let equipment = world.resource::<EquipmentConfigHandle>().get();
    let goods_allowance = window.goods_allowance(&people, &carry);
    let materials_cfg = world.resource::<MaterialsConfigHandle>().get();
    let fitted = fit_to_carry(
        &opening.kit_defaults,
        &opening.material_defaults,
        goods_allowance,
        &equipment,
        &carry,
        &materials_cfg,
    );
    // **The pre-fill's only sanity check** — the first moment a config fault of that shape can be
    // observed, because the room does not exist until the band and its larder do.
    if fitted.clamped {
        warn!(
            target: "shadow_scale::campaign",
            faction = faction.0,
            band = band.0,
            goods_allowance = goods_allowance.to_f32(),
            declared = allocation_load(
                &equipment,
                &carry,
                &materials_cfg,
                &opening.kit_defaults,
                &opening.material_defaults,
            )
            .to_f32(),
            "starting_loadout.defaults.clamped=the profile pre-fills more than this band can carry"
        );
    }
    let kits = kit_rows_from(fitted.kits);
    let materials = material_rows_from(fitted.materials);
    // Nothing to apply is not the same as applying nothing: an apply is a **replacement**, so
    // committing an empty order here would rebuild a ledger from empty for no reason.
    if kits.is_empty() && materials.is_empty() {
        return;
    }
    if let Err(reason) = apply_starting_loadout(world, faction, band, &kits, &materials) {
        warn!(
            target: "shadow_scale::campaign",
            faction = faction.0,
            band = band.0,
            %reason,
            "starting_loadout.defaults.refused=a fitted default must always fit"
        );
    }
}

/// The expedition config a carry is measured with — the live handle, or the builtin in a
/// hand-rolled test `World` that never installed one.
pub(crate) fn carry_config(world: &World) -> std::sync::Arc<ExpeditionConfig> {
    world
        .get_resource::<ExpeditionConfigHandle>()
        .map(|handle| handle.get())
        .unwrap_or_else(ExpeditionConfig::builtin)
}

/// **The pack as `faction`'s people carry it** (#799) — the expedition config's carry with the
/// travois multiplier applied when the faction has learned it. Every window arithmetic that prices a
/// band's room goes through this, so the card agrees with the long move and the band panel.
pub(crate) fn faction_carry(world: &World, faction: FactionId) -> CarryConfig {
    carry_config(world)
        .carry
        .for_faction(crate::roaming_skills::world_faction_knows(
            world,
            faction,
            crate::roaming_skills::TRAVOIS_DISCOVERY_ID,
        ))
}

/// `kit → count` rows as the allocation lines an apply takes.
pub(crate) fn kit_rows_from(rows: Vec<(String, u32)>) -> Vec<KitAllocation> {
    rows.into_iter()
        .map(|(kit_id, count)| KitAllocation { kit_id, count })
        .collect()
}

/// `material → units` rows as the allocation lines an apply takes.
pub(crate) fn material_rows_from(rows: Vec<(String, u32)>) -> Vec<MaterialAllocation> {
    rows.into_iter()
        .map(|(material_id, units)| MaterialAllocation { material_id, units })
        .collect()
}

/// **What an order weighs** — its expanded items and its material units through the one load
/// formula ([`CarryLoad`]). An order carries no food.
pub fn order_load(
    carry_cfg: &CarryConfig,
    materials: &crate::materials_config::MaterialsConfig,
    expanded_items: &BTreeMap<String, u32>,
    material_units: &BTreeMap<String, u32>,
) -> Scalar {
    let items: u32 = expanded_items.values().copied().sum();
    let material_load = crate::carry::material_load(
        material_units
            .iter()
            .map(|(id, units)| (id.as_str(), Scalar::from_u32(*units))),
        materials,
    );
    CarryLoad::goods(items, material_load).load(carry_cfg)
}

/// **What a `kit → count` / `material → units` allocation weighs** — [`order_load`] on its expanded
/// items.
pub fn allocation_load(
    equipment: &crate::equipment_config::EquipmentConfig,
    carry_cfg: &CarryConfig,
    materials_cfg: &crate::materials_config::MaterialsConfig,
    kits: &BTreeMap<String, u32>,
    materials: &BTreeMap<String, u32>,
) -> Scalar {
    let rows: Vec<KitAllocation> = kits
        .iter()
        .map(|(kit_id, count)| KitAllocation {
            kit_id: kit_id.clone(),
            count: *count,
        })
        .collect();
    order_load(
        carry_cfg,
        materials_cfg,
        &expand_kits(equipment, &rows),
        materials,
    )
}

/// An allocation [`fit_to_carry`] fitted to a budget, and whether the fit bound.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct FittedLoadout {
    /// The kit rows kept, in id order. A row that floored to zero is dropped.
    pub kits: Vec<(String, u32)>,
    /// The material rows kept, in id order.
    pub materials: Vec<(String, u32)>,
    /// Whether the allocation was over the budget and had to be scaled.
    pub clamped: bool,
}

/// **TOOLS FIRST, then PROPORTIONAL, FLOORED, remainder unspent — fitted on ONE currency.** The
/// one fitting rule for every allocation measured against a carry budget: the profile's defaults on
/// the opening band and a grant splinter, a grant parent re-fitted to what a split left it, and a
/// take splinter's default take fitted to its goods allowance.
///
/// If the allocation's load ([`allocation_load`] — its expanded items and its material units) is at
/// or under `budget` it is kept whole. Otherwise it is cut in two stages, decided by
/// [`crate::carry::goods_cut`] — the same staging a long move sheds by:
///
/// 1. **If the kits alone fit**, every kit row is kept whole and the materials are fitted
///    proportionally into what the kits leave (`budget − kit load`).
/// 2. **Otherwise the materials go to nothing** and the kits are fitted proportionally into the
///    whole budget.
///
/// **Materials are cut before tools because tools feed a band and materials can be gathered
/// again.** A uniform scale shrank a three-basket row to one or none while a fourteen-unit fibre row
/// barely moved, so a splinter walked out with its raw fibre and no baskets to forage with, and
/// gathered half of what the same crew did with them.
///
/// Within a stage, **every row is scaled by `room ÷ load` and floored** — and re-scaled while the
/// floored result still exceeds the room, which only fixed-point rounding on a non-dyadic weight can
/// cause (each pass lowers every non-zero row by at least one, so it ends).
///
/// **Proportional rather than first-come, and the floor's remainder goes nowhere.** These are
/// `BTreeMap`s, so there is no author's order to consume in — "declaration order" would really be
/// *id* order, making `gathering` beat `trapping` because `g` sorts first, which is an arbitrary
/// winner dressed as a rule. Scaling preserves the shape the allocation expressed, and handing the
/// leftover to whichever id sorts first would put that arbitrary tiebreak back. Leaving it unspent
/// is strictly better: the budget is still there and the player can spend it deliberately.
///
/// **A zero budget keeps nothing**, which needs no special case: every scaled row floors to 0.
pub fn fit_to_carry(
    kits: &BTreeMap<String, u32>,
    materials: &BTreeMap<String, u32>,
    budget: Scalar,
    equipment: &crate::equipment_config::EquipmentConfig,
    carry_cfg: &CarryConfig,
    materials_cfg: &crate::materials_config::MaterialsConfig,
) -> FittedLoadout {
    let kept_kits = non_zero_rows(kits);
    let kept_materials = non_zero_rows(materials);
    let no_rows = BTreeMap::new();
    let kit_load = allocation_load(equipment, carry_cfg, materials_cfg, &kept_kits, &no_rows);
    let material_load = allocation_load(
        equipment,
        carry_cfg,
        materials_cfg,
        &no_rows,
        &kept_materials,
    );
    let (kits, materials, clamped) = match goods_cut(kit_load, material_load, budget) {
        GoodsCut::KeepAll => (kept_kits, kept_materials, false),
        GoodsCut::CutMaterials { room } => {
            let materials = scale_rows_to_fit(&kept_materials, room, |rows| {
                allocation_load(equipment, carry_cfg, materials_cfg, &no_rows, rows)
            });
            (kept_kits, materials, true)
        }
        GoodsCut::CutItems { room } => {
            let kits = scale_rows_to_fit(&kept_kits, room, |rows| {
                allocation_load(equipment, carry_cfg, materials_cfg, rows, &no_rows)
            });
            (kits, BTreeMap::new(), true)
        }
    };
    FittedLoadout {
        kits: kits.into_iter().collect(),
        materials: materials.into_iter().collect(),
        clamped,
    }
}

/// **A SPLINTER's default outfit — its kits, then food, then materials.** The one home for what a
/// splinter stands in when nobody has said otherwise: a grant splinter's minted default and a take
/// splinter's default take.
///
/// - `source_kits` / `source_materials` are the allocation being divided — its **mix** and, row by
///   row, its **cap** (what the source holds or chose; nothing is invented). A grant splinter's
///   source is the parent's standing allocation; a take splinter's is what the parent holds.
/// - `kit_target` is the splinter's proportional share of the source's kits (the caller strikes it,
///   `fission::splinter_kit_target`).
/// - `food` is the food mass that rides before materials — the splinter's full share `F`.
/// - `carry` is the room the kits, the food and the materials share.
///
/// In carry order: the kits at the target, apportioned across the source's rows in its mix by
/// largest remainder (ties to the lower kit id), each row capped at its source count — a source with
/// fewer kits than the target gives them all; then the food; then the materials, filling what is
/// left in the source's material mix, floored. **When the carry cannot hold the kits and the food,
/// the cut runs in reverse**: no materials, then the food shrinks to what the kits leave, and only
/// then do the kits scale (proportional, floored).
///
/// Why not [`fit_to_carry`]: that rule cuts a *fixed* allocation to fit (materials before tools).
/// A split answers a different question — what share of the kits walks out with these hands — so it
/// sizes the kits first, carries the food the band will eat, and lets the materials take what is
/// left.
#[allow(clippy::too_many_arguments)] // the split rule reads each config it prices against
pub fn split_default_outfit(
    source_kits: &BTreeMap<String, u32>,
    source_materials: &BTreeMap<String, u32>,
    kit_target: u32,
    food: Scalar,
    carry: Scalar,
    equipment: &crate::equipment_config::EquipmentConfig,
    carry_cfg: &CarryConfig,
    materials_cfg: &crate::materials_config::MaterialsConfig,
) -> FittedLoadout {
    split_default_outfit_within(
        source_kits,
        source_materials,
        kit_target,
        food,
        carry,
        carry,
        equipment,
        carry_cfg,
        materials_cfg,
    )
}

/// [`split_default_outfit`] with the goods held to `goods_cap` (`<= carry`): a GRANT splinter's
/// goods are its opening allowance ([`opening_goods_allowance`]), while its food still fills the
/// room of the whole `carry` the goods leave.
#[allow(clippy::too_many_arguments)] // the split rule reads each config it prices against
pub fn split_default_outfit_within(
    source_kits: &BTreeMap<String, u32>,
    source_materials: &BTreeMap<String, u32>,
    kit_target: u32,
    food: Scalar,
    carry: Scalar,
    goods_cap: Scalar,
    equipment: &crate::equipment_config::EquipmentConfig,
    carry_cfg: &CarryConfig,
    materials_cfg: &crate::materials_config::MaterialsConfig,
) -> FittedLoadout {
    let goods_cap = goods_cap.min(carry);
    let no_rows = BTreeMap::new();
    let source_kits = non_zero_rows(source_kits);
    let source_materials = non_zero_rows(source_materials);
    let mut kits = crate::carry::apportion_largest_remainder(&source_kits, kit_target);
    let mut kit_load = allocation_load(equipment, carry_cfg, materials_cfg, &kits, &no_rows);
    if kit_load > goods_cap {
        kits = scale_rows_to_fit(&kits, goods_cap, |rows| {
            allocation_load(equipment, carry_cfg, materials_cfg, rows, &no_rows)
        });
        kit_load = allocation_load(equipment, carry_cfg, materials_cfg, &kits, &no_rows);
    }
    let food_carried = food.min((carry - kit_load).max(scalar_zero()));
    let room = (goods_cap - kit_load)
        .min(carry - kit_load - food_carried)
        .max(scalar_zero());
    let materials = scale_rows_to_fit(&source_materials, room, |rows| {
        allocation_load(equipment, carry_cfg, materials_cfg, &no_rows, rows)
    });
    let clamped = kits != source_kits || materials != source_materials;
    FittedLoadout {
        kits: kits.into_iter().collect(),
        materials: materials.into_iter().collect(),
        clamped,
    }
}

/// The rows of an allocation that carry anything.
fn non_zero_rows(rows: &BTreeMap<String, u32>) -> BTreeMap<String, u32> {
    rows.iter()
        .filter(|(_, count)| **count > 0)
        .map(|(id, count)| (id.clone(), *count))
        .collect()
}

/// One stage of [`fit_to_carry`]: scale every row by `room ÷ load`, floored, until the rows' load
/// (`load_of`) is at or under `room`. Rows that floor to zero are dropped.
fn scale_rows_to_fit(
    rows: &BTreeMap<String, u32>,
    room: Scalar,
    load_of: impl Fn(&BTreeMap<String, u32>) -> Scalar,
) -> BTreeMap<String, u32> {
    let mut kept = rows.clone();
    loop {
        let load = load_of(&kept);
        if load <= room {
            return kept;
        }
        for count in kept.values_mut() {
            *count = scale_units_by_ratio(*count, room, load);
        }
        kept.retain(|_, count| *count > 0);
    }
}

/// The item list one kit allocation buys, expanded and summed across the whole order.
///
/// **Two kits that share an item ADD.** 3 `big_game` + 3 `trapping` is 3 spears, 3 traps and **6**
/// sleds: an allocation buys a kit's worth of gear per hand, and two hands carrying a sled are two
/// sleds however they were bought. That is also why a kit ROW cannot be capped on its own — the
/// roster maps kits to items almost one-to-one, but `sled` is used by two of them, so the thing that
/// has to fit is the **expanded item list**, whole.
pub(crate) fn expand_kits(
    equipment: &crate::equipment_config::EquipmentConfig,
    kits: &[KitAllocation],
) -> BTreeMap<String, u32> {
    let mut items: BTreeMap<String, u32> = BTreeMap::new();
    for allocation in kits {
        let Some(definition) = equipment.kit_definition(&allocation.kit_id) else {
            continue;
        };
        for item_id in &definition.uses {
            *items.entry(item_id.clone()).or_default() += allocation.count;
        }
    }
    items
}

/// **Apply a composed loadout to one band.**
///
/// Every check runs before anything is written, so a refusal leaves the world byte-identical.
///
/// # ⛔ AN ALLOCATION IS A REPLACEMENT, NOT A PURCHASE
///
/// **This does NOT shut the window** — [`close_opening_window`] is the only thing that ever clears
/// `open`, and it does so on the turn advance. The whole turn is a working surface: the player looks
/// around the map they were just given, tries a pick, and revises it. So a `SetStartingLoadout` is
/// accepted as many times as it arrives while the window is open.
///
/// That makes **idempotence the contract**: after applying allocation `A`, the band holds exactly
/// what `A` describes, however many drafts preceded it. `6 big_game` revised to `4 big_game` must
/// leave four kits' worth of gear, not ten.
///
/// # One carry check, then the two supplies
///
/// The whole order's load (its expanded items and material units, [`order_load`]) must fit the
/// window's [`LoadoutWindow::goods_allowance`] on **both** arms — the whole carry when the band's food
/// yields to goods, the carry less its larder when it is fixed — **or not make the band heavier than
/// the allocation it already stands on**, or it is refused `OverCarry`. The cap bounds what is
/// ADDED: a band whose carry shrank under it (a worker sent out, food handed back to a fixed
/// larder) may still remove or swap goods while over, and only an order that adds load past the
/// allowance is refused. On a take, the standing load is the take it currently holds.
///
/// - [`LoadoutSupply::Grant`] — both halves are built from **empty** and minted. The material reset
///   is account-aware and the store is what makes it so: a band's `LocalStore` holds its food beside
///   its material batches, so the reset is [`crate::components::LocalStore::clear_materials`] rather
///   than a `LocalStore::new()` that would starve it.
/// - [`LoadoutSupply::Parent`] — the order is priced against **the parent's holdings plus the take
///   already standing**, because the units already moved are this band's to keep or give back;
///   pricing them as unavailable would refuse a raise from 3 to 5 for the 3 that are already here.
///   Only the **delta** crosses, in whichever direction it points, which is what makes a refusal
///   byte-identical without a rollback.
pub fn apply_starting_loadout(
    world: &mut World,
    faction: FactionId,
    band: BandId,
    kits: &[KitAllocation],
    materials: &[MaterialAllocation],
) -> Result<(), LoadoutRejection> {
    let Some(window) = world
        .resource::<StartingLoadout>()
        .window(band)
        .filter(|window| window.open)
        .cloned()
    else {
        return Err(LoadoutRejection::WindowClosed);
    };

    let equipment = world.resource::<EquipmentConfigHandle>().get();
    let recipes = world.resource::<RecipesConfigHandle>().get();
    let materials_table = world.resource::<MaterialsConfigHandle>().get();

    let mut named = BTreeSet::new();
    let mut kit_total: u32 = 0;
    for allocation in kits {
        if !named.insert(allocation.kit_id.as_str()) {
            return Err(LoadoutRejection::DuplicateAllocation(
                allocation.kit_id.clone(),
            ));
        }
        let Some(definition) = equipment.kit_definition(&allocation.kit_id) else {
            return Err(LoadoutRejection::UnknownKit(allocation.kit_id.clone()));
        };
        // **The `none` kit, refused by what makes it `none`.** A kit that puts nothing in anybody's
        // hands cannot be bought, and testing `uses` rather than the id keeps the rule true of any
        // future empty roster entry without minting a magic string.
        if definition.uses.is_empty() {
            return Err(LoadoutRejection::KitBuysNothing(allocation.kit_id.clone()));
        }
        kit_total = kit_total.saturating_add(allocation.count);
    }

    let mut named = BTreeSet::new();
    let mut material_total: u32 = 0;
    for allocation in materials {
        if !named.insert(allocation.material_id.as_str()) {
            return Err(LoadoutRejection::DuplicateAllocation(
                allocation.material_id.clone(),
            ));
        }
        material_total = material_total.saturating_add(allocation.units);
    }

    let Some(entity) = band_entity(world, faction, band) else {
        return Err(LoadoutRejection::NoStartingBand);
    };

    // **ONE CARRY CHECK, ON BOTH ARMS, ON THE WHOLE ORDER.** The expanded items and the material
    // units weigh what [`order_load`] says, and a band may take what its workers can carry — a grant
    // against what it may mint, a take against its goods allowance — or anything no heavier than
    // what it already stands on. On a take it is asked after the
    // parent-supply and onward-take checks, which name the line the player must change.
    let wanted_items = expand_kits(&equipment, kits);
    let carry_cfg = faction_carry(world, faction);
    let wanted_materials: BTreeMap<String, u32> = materials
        .iter()
        .map(|row| (row.material_id.clone(), row.units))
        .collect();
    let load = order_load(
        &carry_cfg,
        &materials_table,
        &wanted_items,
        &wanted_materials,
    );
    let Some(capacity) = window_people(world, entity, &carry_cfg)
        .map(|people| window.goods_allowance(&people, &carry_cfg))
    else {
        return Err(LoadoutRejection::NoStartingBand);
    };
    // **The cap bounds what is ADDED.** The standing load is the accepted allocation this band
    // stands on now — the outfit a grant minted, or the take a splinter holds — so an order that is
    // no heavier is accepted even when a shrinking carry has left the band over.
    let standing = {
        let standing_kits: BTreeMap<String, u32> = window
            .kits
            .iter()
            .map(|row| (row.kit_id.clone(), row.count))
            .collect();
        let standing_materials: BTreeMap<String, u32> = window
            .materials
            .iter()
            .map(|row| (row.material_id.clone(), row.units))
            .collect();
        allocation_load(
            &equipment,
            &carry_cfg,
            &materials_table,
            &standing_kits,
            &standing_materials,
        )
    };
    let over_carry = (load > capacity && load > standing)
        .then_some(LoadoutRejection::OverCarry { load, capacity });

    match &window.supply {
        LoadoutSupply::Grant { .. } => {
            // **What this band's parties are carrying is a floor on every item row.** A grant
            // rebuilds the ledger from empty and mints the allocation less the parties' kit
            // (`mint_loadout`), so an order below that floor would free room the band could spend
            // elsewhere while the party's units still come home on its fold-back.
            for (id, held_by_parties) in party_held_items(world, entity) {
                let asked = wanted_items.get(&id).copied().unwrap_or(0);
                if asked < held_by_parties {
                    return Err(LoadoutRejection::PartyCarries {
                        id,
                        asked,
                        held_by_parties,
                    });
                }
            }
            if let Some(refusal) = over_carry {
                return Err(refusal);
            }
            // **The pick list is the GRANT's rule.** It says which materials the world hands out at
            // the start, so it binds exactly the window that mints and deliberately not a take,
            // whose only question is whether the parent has the stuff.
            // The human seat's archetype's list: this runs after the world is built, and nothing
            // after world build reads the faction -> archetype assignment (a load restores it from
            // the save header only so a later `ResetMap` can rebuild the same split).
            let pickable = &world
                .resource::<ActiveStartProfile>()
                .profile()
                .overrides()
                .human_archetype()
                .map(|archetype| archetype.opening_loadout.pickable_materials.as_slice())
                .unwrap_or_default();
            for allocation in materials {
                if !pickable.iter().any(|id| id == &allocation.material_id) {
                    return Err(LoadoutRejection::UnpickableMaterial(
                        allocation.material_id.clone(),
                    ));
                }
            }

            // --- nothing above this line writes; nothing below it can fail --------------------
            mint_loadout(
                world,
                entity,
                kits,
                materials,
                &equipment,
                &recipes,
                &materials_table,
            );
        }
        LoadoutSupply::Parent {
            parent,
            carry_budget,
            ..
        } => {
            let (parent, carry_budget) = (*parent, *carry_budget);
            let Some(parent_entity) = band_entity(world, faction, parent) else {
                return Err(LoadoutRejection::NoStartingBand);
            };
            let plan = plan_take(
                world,
                band,
                parent_entity,
                &window,
                &wanted_items,
                materials,
            )?;
            if let Some(refusal) = over_carry {
                return Err(refusal);
            }

            // --- nothing above this line writes; nothing below it can fail --------------------
            move_take(world, entity, parent_entity, &plan);
            let mut loadout = world.resource_mut::<StartingLoadout>();
            if let Some(open) = loadout.windows.get_mut(&band) {
                open.supply = LoadoutSupply::Parent {
                    parent,
                    items: plan.items,
                    materials: plan.materials,
                    carry_budget,
                };
            }
        }
    }

    {
        let mut loadout = world.resource_mut::<StartingLoadout>();
        if let Some(open) = loadout.windows.get_mut(&band) {
            open.kits = kits.to_vec();
            open.materials = materials.to_vec();
        }
    }
    // **A splinter's food fills the room its goods leave** — re-resolved on every accepted order.
    resolve_split_food(world, band, load);

    // **The window is deliberately left OPEN.** The turn advance closes it and nothing else does.
    info!(
        target: "shadow_scale::campaign",
        faction = faction.0,
        band = band.0,
        kits = kit_total,
        material_units = material_total,
        "starting_loadout.applied"
    );
    Ok(())
}

/// **Load a splinter's food into the room its goods leave** — `min(share, carry − goods_load)`,
/// food and hay in the share's own proportion — moving only the **delta** from what has already
/// crossed, in whichever direction it points, between the splinter's larder and its parent's.
///
/// The delta is booked on both bands' food and hay ledgers as the dowry (`DowryOut` / `DowryIn`, each
/// end naming the other), so the larder identity holds on a revision mid-window. It cannot fail: a
/// parent that no longer holds the food gives what it has, and what actually crossed is recorded. A
/// window with no dowry (the opening band) is left alone.
pub(crate) fn resolve_split_food(world: &mut World, band: BandId, goods_load: Scalar) {
    let Some(window) = world
        .get_resource::<StartingLoadout>()
        .and_then(|loadout| loadout.window(band))
        .cloned()
    else {
        return;
    };
    let Some(dowry) = window.dowry.clone() else {
        return;
    };
    let carry_cfg = entity_of(world, band)
        .and_then(|entity| world.get::<PopulationCohort>(entity))
        .map(|cohort| cohort.faction)
        .map_or_else(
            || carry_config(world).carry.clone(),
            |faction| faction_carry(world, faction),
        );
    let Some(carry) = entity_of(world, band)
        .and_then(|entity| window_people(world, entity, &carry_cfg))
        .map(|people| window.carry(&people, &carry_cfg))
    else {
        return;
    };
    let share = dowry.share_mass(&carry_cfg);
    // A TAKE's food fills the room its goods leave. A GRANT splinter's is fixed: it takes its share
    // whatever its goods, held to the carry its opening allowance leaves.
    let room = if window.food_is_fixed() {
        (carry - opening_goods_allowance(carry, &carry_cfg)).max(scalar_zero())
    } else {
        (carry - goods_load).max(scalar_zero())
    };
    let (food_target, fodder_target) = if room >= share {
        (dowry.food_share, dowry.fodder_share)
    } else {
        (
            crate::carry::scale_by_ratio(dowry.food_share, room, share),
            crate::carry::scale_by_ratio(dowry.fodder_share, room, share),
        )
    };
    let (Some(child), Some(parent)) = (entity_of(world, band), entity_of(world, dowry.parent))
    else {
        return;
    };
    let food_moved = move_dowry_good(
        world,
        (child, band),
        (parent, dowry.parent),
        crate::components::FOOD,
        food_target - dowry.food_taken,
    );
    let fodder_moved = move_dowry_good(
        world,
        (child, band),
        (parent, dowry.parent),
        crate::components::FODDER,
        fodder_target - dowry.fodder_taken,
    );
    if let Some(window) = world
        .resource_mut::<StartingLoadout>()
        .windows
        .get_mut(&band)
    {
        if let Some(standing) = window.dowry.as_mut() {
            standing.food_taken += food_moved;
            standing.fodder_taken += fodder_moved;
        }
    }
}

/// The entity carrying `band`, whatever its faction.
fn entity_of(world: &mut World, band: BandId) -> Option<Entity> {
    let mut query = world.query::<(Entity, &BandId)>();
    query
        .iter(world)
        .find(|(_, id)| **id == band)
        .map(|(entity, _)| entity)
}

/// **Move a signed `delta` of one larder good between a splinter and its parent**, booking it on
/// both ledgers as the dowry. Positive moves parent → splinter. Returns the signed amount that
/// actually crossed.
fn move_dowry_good(
    world: &mut World,
    (child, child_band): (Entity, BandId),
    (parent, parent_band): (Entity, BandId),
    commodity: &str,
    delta: Scalar,
) -> Scalar {
    use crate::components::{
        LaborAllocation, TransferCause, TransferCounterparty, TransferCrossing, TransferDirection,
    };
    if delta == scalar_zero() {
        return scalar_zero();
    }
    let toward_child = delta > scalar_zero();
    let (from, to) = if toward_child {
        (parent, child)
    } else {
        (child, parent)
    };
    let amount = if toward_child {
        delta
    } else {
        scalar_zero() - delta
    };
    let faction_of =
        |world: &World, entity: Entity| world.get::<PopulationCohort>(entity).map(|c| c.faction);
    let (Some(from_faction), Some(to_faction)) = (faction_of(world, from), faction_of(world, to))
    else {
        return scalar_zero();
    };
    let is_food = commodity == crate::components::FOOD;
    let moved = if is_food {
        let Some(mix) = world
            .get_mut::<PopulationCohort>(from)
            .map(|mut giver| giver.stores.take_food_mix(amount))
        else {
            return scalar_zero();
        };
        if let Some(mut taker) = world.get_mut::<PopulationCohort>(to) {
            taker.stores.add_food_mix(&mix);
        }
        mix.total()
    } else {
        let Some(taken) = world
            .get_mut::<PopulationCohort>(from)
            .map(|mut giver| giver.stores.take(commodity, amount))
        else {
            return scalar_zero();
        };
        if let Some(mut taker) = world.get_mut::<PopulationCohort>(to) {
            taker.stores.add(commodity, taken);
        }
        taken
    };
    if moved <= scalar_zero() {
        return scalar_zero();
    }
    let (from_band, to_band) = if toward_child {
        (parent_band, child_band)
    } else {
        (child_band, parent_band)
    };
    if let Some(mut allocation) = world.get_mut::<LaborAllocation>(from) {
        allocation.book_crossing(
            TransferCrossing::goods(
                commodity,
                TransferDirection::Out,
                TransferCause::DowryOut,
                moved.to_f32(),
            )
            .with_counterparty(Some(TransferCounterparty {
                band: to_band,
                faction: to_faction,
            })),
        );
    }
    if let Some(mut allocation) = world.get_mut::<LaborAllocation>(to) {
        allocation.book_crossing(
            TransferCrossing::goods(
                commodity,
                TransferDirection::In,
                TransferCause::DowryIn,
                moved.to_f32(),
            )
            .with_counterparty(Some(TransferCounterparty {
                band: from_band,
                faction: from_faction,
            })),
        );
    }
    if toward_child {
        moved
    } else {
        scalar_zero() - moved
    }
}

/// The take a validated order resolves to: the new standing take, and the deltas that carry the
/// world from the old one to it. Resolved **before** anything is written so a refusal never has to
/// be undone.
struct TakePlan {
    /// The new standing item take, `item → whole units`.
    items: BTreeMap<String, u32>,
    /// The new standing material take, `material → amount`.
    materials: BTreeMap<String, Scalar>,
    /// `item → signed units`: positive moves from the parent to the band, negative moves back.
    item_delta: BTreeMap<String, i64>,
    /// The material twin of [`Self::item_delta`].
    material_delta: BTreeMap<String, Scalar>,
}

/// **Price a take against the parent, and against what this band has already passed onward.**
///
/// Two bounds, both refusing the whole order:
/// - **the parent's holdings plus the take already standing** — the units already here are this
///   band's to keep or hand back, so pricing them as unavailable would refuse a raise from 3 to 5
///   for the 3 that already moved;
/// - **what this band's own splinters have taken off it** — a band that split inside this turn has
///   already handed part of its stock onward, and lowering its take under that would strand it.
fn plan_take(
    world: &World,
    band: BandId,
    parent_entity: Entity,
    window: &LoadoutWindow,
    wanted_items: &BTreeMap<String, u32>,
    materials: &[MaterialAllocation],
) -> Result<TakePlan, LoadoutRejection> {
    let loadout = world.resource::<StartingLoadout>();
    let onward_items = loadout.onward_items(band);
    let onward_materials = loadout.onward_materials(band);
    let parent_ledger = world.get::<BandEquipment>(parent_entity);
    let parent_store = world
        .get::<PopulationCohort>(parent_entity)
        .map(|cohort| &cohort.stores);
    let (standing_items, standing_materials) = match &window.supply {
        LoadoutSupply::Parent {
            items, materials, ..
        } => (items.clone(), materials.clone()),
        LoadoutSupply::Grant { .. } => (BTreeMap::new(), BTreeMap::new()),
    };

    let mut item_delta: BTreeMap<String, i64> = BTreeMap::new();
    // Every item either side names, so a line dropped from the order still books its return.
    let item_ids: BTreeSet<&str> = wanted_items
        .keys()
        .chain(standing_items.keys())
        .map(String::as_str)
        .collect();
    for item in item_ids {
        let asked = wanted_items.get(item).copied().unwrap_or(0);
        let standing = standing_items.get(item).copied().unwrap_or(0);
        let held = parent_ledger
            .map(|ledger| ledger.count_of(item))
            .unwrap_or(0);
        let available = held.saturating_add(standing);
        if asked > available {
            return Err(LoadoutRejection::ParentCannotSupply {
                id: item.to_string(),
                asked,
                available,
            });
        }
        let onward = onward_items.get(item).copied().unwrap_or(0);
        if asked < onward {
            return Err(LoadoutRejection::OnwardTakeStranded {
                band: onward_band(loadout, band, item),
                id: item.to_string(),
                asked,
                onward,
            });
        }
        item_delta.insert(item.to_string(), i64::from(asked) - i64::from(standing));
    }

    let mut material_delta: BTreeMap<String, Scalar> = BTreeMap::new();
    let wanted_materials: BTreeMap<String, Scalar> = materials
        .iter()
        .map(|allocation| {
            (
                allocation.material_id.clone(),
                scalar_from_f32(allocation.units as f32),
            )
        })
        .collect();
    let material_ids: BTreeSet<&str> = wanted_materials
        .keys()
        .chain(standing_materials.keys())
        .map(String::as_str)
        .collect();
    for material in material_ids {
        let asked = wanted_materials
            .get(material)
            .copied()
            .unwrap_or_else(scalar_zero);
        let standing = standing_materials
            .get(material)
            .copied()
            .unwrap_or_else(scalar_zero);
        let held = parent_store
            .map(|store| store.material_total(material))
            .unwrap_or_else(scalar_zero);
        let available = held + standing;
        if asked > available {
            return Err(LoadoutRejection::ParentCannotSupply {
                id: material.to_string(),
                asked: asked.to_f32() as u32,
                available: available.to_f32() as u32,
            });
        }
        let onward = onward_materials
            .get(material)
            .copied()
            .unwrap_or_else(scalar_zero);
        if asked < onward {
            return Err(LoadoutRejection::OnwardTakeStranded {
                band: onward_band(loadout, band, material),
                id: material.to_string(),
                asked: asked.to_f32() as u32,
                onward: onward.to_f32().ceil() as u32,
            });
        }
        material_delta.insert(material.to_string(), asked - standing);
    }

    Ok(TakePlan {
        items: wanted_items
            .iter()
            .filter(|(_, units)| **units > 0)
            .map(|(item, units)| (item.clone(), *units))
            .collect(),
        materials: wanted_materials
            .into_iter()
            .filter(|(_, amount)| *amount > scalar_zero())
            .collect(),
        item_delta,
        material_delta,
    })
}

/// The lowest band whose take off `parent` names `id` — the band a stranding refusal points at, so
/// the sentence names somebody the player can go and revise.
fn onward_band(loadout: &StartingLoadout, parent: BandId, id: &str) -> u64 {
    loadout
        .iter()
        .filter(|(_, window)| window.supply.parent() == Some(parent))
        .find(|(_, window)| window.taken_units(id) > 0 || window.taken_material(id) > scalar_zero())
        .map(|(band, _)| band.0)
        .unwrap_or_default()
}

/// **Mint a grant window's allocation, both halves built from EMPTY.**
///
/// Cloning the held ledger would make a revised pick add to the draft it revises. Within one
/// allocation two kits that share an item still add — see [`expand_kits`] — and each kit's items are
/// stocked as their own batch, which is what keeps a fresh mint from averaging into a half-spent
/// pile.
fn mint_loadout(
    world: &mut World,
    entity: Entity,
    kits: &[KitAllocation],
    materials: &[MaterialAllocation],
    equipment: &crate::equipment_config::EquipmentConfig,
    recipes: &crate::recipes_config::RecipesConfig,
    materials_table: &crate::materials_config::MaterialsConfig,
) {
    // ⛔ **What the band's detached parties carry is already the band's.** A party's kit is taken
    // out of its home band's ledger at launch and placed back on its fold-back, so for the window it
    // is still the band's gear (`WindowPeople`'s rule, for goods). A grant rebuilds the ledger from
    // empty, so it mints the allocation LESS what the parties hold — or a revision after a scout
    // leaves would re-mint the scout's baskets and the band would own them twice.
    let held_out = party_held_items(world, entity);
    let mut ledger = BandEquipment::default();
    for (item_id, wanted) in expand_kits(equipment, kits) {
        let Some(item) = equipment.item(&item_id) else {
            continue;
        };
        let owed = wanted.saturating_sub(held_out.get(&item_id).copied().unwrap_or(0));
        ledger.stock(
            &item_id,
            owed,
            &item.default_tier().id,
            BandEquipment::anchor_grade(recipes, materials_table, &item_id),
        );
    }
    world.entity_mut(entity).insert(ledger);

    if let Some(mut cohort) = world.get_mut::<PopulationCohort>(entity) {
        // **The material account only.** The band's opening food reserve shares this store, and a
        // wholesale `LocalStore::new()` here would starve it (`LocalStore::clear_materials`).
        cohort.stores.clear_materials();
        for allocation in materials {
            let Some(def) = materials_table.material(&allocation.material_id) else {
                continue;
            };
            let readings: BTreeMap<String, f32> = def
                .characteristics
                .iter()
                .map(|axis| (axis.clone(), OPENING_MATERIAL_READING))
                .collect();
            // The merge key comes from the table's own lookup, exactly as a yield edge's does — the
            // store stores, it does not interpret.
            let Some(key) = materials_table.band_key(&allocation.material_id, &readings) else {
                continue;
            };
            cohort.stores.deposit_material(
                &allocation.material_id,
                key,
                scalar_from_f32(allocation.units as f32),
                &readings,
            );
        }
    }
}

/// **Move a validated take's delta between the parent's ledger and the band's**, in whichever
/// direction each line points.
///
/// Only the delta crosses, which is the whole reason a revision does not have to be expressed as
/// *"hand everything back, then take the new order"*: the two are algebraically the same move, and
/// this one never puts the world through a transient state a refusal would have to undo.
///
/// Both directions go through [`BandEquipment::take_units`], so the **freshest units move** whichever
/// way they are going — one rule about which unit is being handed over, not a second one for the
/// return leg.
fn move_take(world: &mut World, entity: Entity, parent_entity: Entity, plan: &TakePlan) {
    for (item, delta) in &plan.item_delta {
        if *delta == 0 {
            continue;
        }
        let (from, to, units) = if *delta > 0 {
            (parent_entity, entity, *delta as u32)
        } else {
            (entity, parent_entity, delta.unsigned_abs() as u32)
        };
        let taken = world
            .get_mut::<BandEquipment>(from)
            .map(|mut ledger| ledger.take_units(item, units))
            .unwrap_or_default();
        if taken.is_empty() {
            continue;
        }
        if let Some(mut ledger) = world.get_mut::<BandEquipment>(to) {
            ledger.place_batches(item, taken);
        } else {
            let mut ledger = BandEquipment::default();
            ledger.place_batches(item, taken);
            world.entity_mut(to).insert(ledger);
        }
    }

    for (material, delta) in &plan.material_delta {
        if *delta == scalar_zero() {
            continue;
        }
        let (from, to, amount) = if *delta > scalar_zero() {
            (parent_entity, entity, *delta)
        } else {
            (entity, parent_entity, scalar_zero() - *delta)
        };
        let drawn = world
            .get_mut::<PopulationCohort>(from)
            .map(|mut cohort| cohort.stores.take_material_batches(material, amount))
            .unwrap_or_default();
        if drawn.is_empty() {
            continue;
        }
        if let Some(mut cohort) = world.get_mut::<PopulationCohort>(to) {
            for draw in drawn {
                cohort.stores.deposit_material(
                    material,
                    draw.band,
                    draw.amount,
                    &draw.characteristics,
                );
            }
        }
    }
}

/// **The entity carrying `band` for `faction`** — the band a loadout outfits, addressed by its own
/// durable id rather than by a marker.
fn band_entity(world: &mut World, faction: FactionId, band: BandId) -> Option<Entity> {
    let mut query = world.query::<(Entity, &BandId, &PopulationCohort)>();
    query
        .iter(world)
        .find(|(_, id, cohort)| **id == band && cohort.faction == faction)
        .map(|(entity, _, _)| entity)
}

#[cfg(test)]
mod fit_tests {
    use super::*;
    use crate::equipment_config::EquipmentConfig;

    /// The shipped roster with every material at one load a unit, so these cases count units as load.
    fn unit_materials() -> crate::materials_config::MaterialsConfig {
        let mut config = (*crate::materials_config::MaterialsConfig::builtin()).clone();
        for def in config.materials.values_mut() {
            def.weight = 1.0;
        }
        config
    }

    fn rows(pairs: &[(&str, u32)]) -> BTreeMap<String, u32> {
        pairs.iter().map(|(id, n)| (id.to_string(), *n)).collect()
    }

    /// An allocation inside its budget is kept whole, zero rows dropped, and the fit reports it did
    /// not bind.
    #[test]
    fn an_allocation_that_fits_is_kept_whole() {
        let equipment = EquipmentConfig::builtin();
        let carry_cfg = ExpeditionConfig::builtin().carry.clone();
        let fitted = fit_to_carry(
            &rows(&[("big_game", 4), ("gathering", 0)]),
            &rows(&[("hide", 8)]),
            Scalar::from_u32(102),
            &equipment,
            &carry_cfg,
            &unit_materials(),
        );
        assert!(!fitted.clamped);
        assert_eq!(fitted.kits, vec![("big_game".to_string(), 4)]);
        assert_eq!(fitted.materials, vec![("hide".to_string(), 8)]);
    }

    /// **Over the budget with room for the kits, the kits are kept whole and only the materials are
    /// cut** — proportionally, floored, into what the kits leave. `big_game 10` is 20 items and
    /// `hide 20` is 20 units, a load of 40 at unit weights; against 30 the kits keep all 20 and the
    /// hides fit the 10 left.
    #[test]
    fn an_allocation_over_its_budget_cuts_materials_before_tools() {
        let equipment = EquipmentConfig::builtin();
        let mut carry_cfg = ExpeditionConfig::builtin().carry.clone();
        carry_cfg.item_carry_weight = 1.0;
        let fitted = fit_to_carry(
            &rows(&[("big_game", 10)]),
            &rows(&[("hide", 20)]),
            Scalar::from_u32(30),
            &equipment,
            &carry_cfg,
            &unit_materials(),
        );
        assert!(fitted.clamped);
        assert_eq!(fitted.kits, vec![("big_game".to_string(), 10)]);
        assert_eq!(fitted.materials, vec![("hide".to_string(), 10)]);
        // Two material rows share the room proportionally, floored, remainder unspent: 5 of room
        // over hide 20 + fibre 10 (load 30) keeps hide 3 (3.33) and fibre 1 (1.67).
        let fitted = fit_to_carry(
            &rows(&[("big_game", 10)]),
            &rows(&[("hide", 20), ("fibre", 10)]),
            Scalar::from_u32(25),
            &equipment,
            &carry_cfg,
            &unit_materials(),
        );
        assert_eq!(fitted.kits, vec![("big_game".to_string(), 10)]);
        assert_eq!(
            fitted.materials,
            vec![("fibre".to_string(), 1), ("hide".to_string(), 3)]
        );
    }

    /// **When the kits alone are over the budget, the materials go to nothing** and the kits scale
    /// by `budget ÷ kit load` and floor. `big_game 10` (20 items) against 10 keeps 5 kits; against
    /// 11 still 5 (11/20 × 10 = 5.5), the remainder unspent.
    #[test]
    fn kits_over_the_budget_drop_every_material_and_scale_proportionally() {
        let equipment = EquipmentConfig::builtin();
        let mut carry_cfg = ExpeditionConfig::builtin().carry.clone();
        carry_cfg.item_carry_weight = 1.0;
        for budget in [10, 11] {
            let fitted = fit_to_carry(
                &rows(&[("big_game", 10)]),
                &rows(&[("hide", 20)]),
                Scalar::from_u32(budget),
                &equipment,
                &carry_cfg,
                &unit_materials(),
            );
            assert!(fitted.clamped);
            assert_eq!(fitted.kits, vec![("big_game".to_string(), 5)]);
            assert!(fitted.materials.is_empty());
        }
    }

    /// The unit weights the split-default cases are written in: one item or one material unit is
    /// one load.
    fn unit_weights() -> (std::sync::Arc<EquipmentConfig>, CarryConfig) {
        let mut carry_cfg = ExpeditionConfig::builtin().carry.clone();
        carry_cfg.item_carry_weight = 1.0;
        (EquipmentConfig::builtin(), carry_cfg)
    }

    /// **One kit per worker, in the source's mix, by largest remainder.** The playtest's 5/5/7
    /// (`big_game` / `trapping` / `gathering`) apportioned to 6 is quotas 1.76 / 1.76 / 2.47:
    /// floors 1 / 1 / 2, and the two leftover kits go to the two largest remainders — 2 / 2 / 2. To
    /// 11 it is 3.24 / 3.24 / 4.53: floors 3 / 3 / 4, the one leftover to `gathering` — 3 / 3 / 5.
    #[test]
    fn a_split_default_takes_one_kit_per_worker_in_the_sources_mix() {
        let (equipment, carry_cfg) = unit_weights();
        let source = rows(&[("big_game", 5), ("trapping", 5), ("gathering", 7)]);
        let roomy = Scalar::from_u32(1_000);
        let six = split_default_outfit(
            &source,
            &BTreeMap::new(),
            6,
            scalar_zero(),
            roomy,
            &equipment,
            &carry_cfg,
            &unit_materials(),
        );
        assert_eq!(
            six.kits,
            vec![
                ("big_game".to_string(), 2),
                ("gathering".to_string(), 2),
                ("trapping".to_string(), 2)
            ]
        );
        let eleven = split_default_outfit(
            &source,
            &BTreeMap::new(),
            11,
            scalar_zero(),
            roomy,
            &equipment,
            &carry_cfg,
            &unit_materials(),
        );
        assert_eq!(
            eleven.kits,
            vec![
                ("big_game".to_string(), 3),
                ("gathering".to_string(), 5),
                ("trapping".to_string(), 3)
            ]
        );
        // Equal remainders go to the lower kit id: 4/4/4 to 5 is 1.67 each, floors 1/1/1, and the
        // two leftovers go to `big_game` and `gathering`, which sort before `trapping`.
        let even = split_default_outfit(
            &rows(&[("big_game", 4), ("trapping", 4), ("gathering", 4)]),
            &BTreeMap::new(),
            5,
            scalar_zero(),
            roomy,
            &equipment,
            &carry_cfg,
            &unit_materials(),
        );
        assert_eq!(
            even.kits,
            vec![
                ("big_game".to_string(), 2),
                ("gathering".to_string(), 2),
                ("trapping".to_string(), 1)
            ]
        );
        // A source with fewer kits than the target gives every one it has and invents none.
        let short = split_default_outfit(
            &rows(&[("gathering", 3)]),
            &BTreeMap::new(),
            6,
            scalar_zero(),
            roomy,
            &equipment,
            &carry_cfg,
            &unit_materials(),
        );
        assert_eq!(short.kits, vec![("gathering".to_string(), 3)]);
    }

    /// **Kits, then food, then materials — and the cut runs in reverse.** Two `big_game` (4 load)
    /// with food 10 against a carry of 20 leaves 6 for materials, cut from 2/12/6 in that mix. A
    /// carry of 12 holds the kits and 8 of the food, and no material. A carry of 2 cannot hold the
    /// kits: they scale to one, and nothing else rides.
    #[test]
    fn a_split_default_carries_kits_then_food_then_materials_and_cuts_in_reverse() {
        let (equipment, carry_cfg) = unit_weights();
        let kits = rows(&[("big_game", 2)]);
        let materials = rows(&[("bone", 2), ("fibre", 12), ("hide", 6)]);
        let food = Scalar::from_u32(10);
        let roomy = split_default_outfit(
            &kits,
            &materials,
            2,
            food,
            Scalar::from_u32(20),
            &equipment,
            &carry_cfg,
            &unit_materials(),
        );
        assert_eq!(roomy.kits, vec![("big_game".to_string(), 2)]);
        // 6 of room over a 20-unit mix: bone 0.6 → 0, fibre 3.6 → 3, hide 1.8 → 1.
        assert_eq!(
            roomy.materials,
            vec![("fibre".to_string(), 3), ("hide".to_string(), 1)]
        );
        let tight = split_default_outfit(
            &kits,
            &materials,
            2,
            food,
            Scalar::from_u32(12),
            &equipment,
            &carry_cfg,
            &unit_materials(),
        );
        assert_eq!(tight.kits, vec![("big_game".to_string(), 2)]);
        assert!(tight.materials.is_empty(), "the food took the room");
        let starved = split_default_outfit(
            &kits,
            &materials,
            2,
            food,
            Scalar::from_u32(2),
            &equipment,
            &carry_cfg,
            &unit_materials(),
        );
        assert_eq!(starved.kits, vec![("big_game".to_string(), 1)]);
        assert!(starved.materials.is_empty());
    }

    /// A zero budget keeps nothing, and the result always fits whatever the weights.
    #[test]
    fn a_fit_always_fits_and_a_zero_budget_keeps_nothing() {
        let equipment = EquipmentConfig::builtin();
        let mut carry_cfg = ExpeditionConfig::builtin().carry.clone();
        let fitted = fit_to_carry(
            &rows(&[("big_game", 4), ("gathering", 4)]),
            &rows(&[("fibre", 17)]),
            Scalar::zero(),
            &equipment,
            &carry_cfg,
            &unit_materials(),
        );
        assert!(fitted.kits.is_empty() && fitted.materials.is_empty());
        carry_cfg.item_carry_weight = 0.3;
        let budget = Scalar::from_f32(7.1);
        let fitted = fit_to_carry(
            &rows(&[("big_game", 9), ("trapping", 7), ("gathering", 3)]),
            &rows(&[("fibre", 17), ("bone", 5)]),
            budget,
            &equipment,
            &carry_cfg,
            &unit_materials(),
        );
        let kits: BTreeMap<String, u32> = fitted.kits.into_iter().collect();
        let materials: BTreeMap<String, u32> = fitted.materials.into_iter().collect();
        assert!(
            allocation_load(&equipment, &carry_cfg, &unit_materials(), &kits, &materials) <= budget
        );
    }
}
