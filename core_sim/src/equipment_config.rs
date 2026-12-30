//! **The TOE** (`data/equipment.json`) — the consumable equipment that lifts a band's hunting,
//! hauling and gathering roles from their *unequipped* to their *equipped* tier.
//!
//! Design: `docs/plan_early_game_labor.md` → "Equipment / TOE" (the authoritative arc) and
//! `docs/plan_hunt_through_combat.md` §4.8 (why a minimal TOE has to land before the hunt resolves
//! through combat: a bare-handed hunter's `attack` is `1`, below every megafauna's `defense`, so
//! without a spear the gate is the entire game).
//!
//! # Two nouns, and they are not the same
//!
//! An **item** ([`ItemDefinition`]) is a piece of equipment that owns what it does ([`EquipmentEffect`]),
//! how long it lasts (`starting_durability`) and what wears it ([`WearQuantum`]). A **kit**
//! ([`KitDefinition`]) is a roster entry that *lists* the items a party is sent out with. The items
//! used to be called `hunting_kit` / `sled_kit` / `basket_kit`, which gave both concepts the same word
//! and made a kit look like a leaf; "kit" now means only the roster entry.
//!
//! | item | declares |
//! |---|---|
//! | **spears** | `attack` (equipped), plus `dispersion`/`exposure` at their neutral `1.0` — see [`KitChoice::best_declared`] for why declaring the neutral is load-bearing |
//! | **sled** | no carry stat: its `carry.carriers` row (`needs_item: "sled"`) lifts 40 — a carcass is one lumpy object you *drag* out whole |
//! | **baskets** | `forage_carry` and `forage_hold` (unequipped) — berries are loose, divisible, bounded by what you can hold |
//! | **traps** — the passive device | `attack` bounded by `max_body_mass`, and `dispersion`/`exposure` at `0` — set down and walked away from, so nothing bolts and nobody is hurt |
//!
//! # Four rules this module exists to keep
//!
//! 1. **Two tiers, never a taper.** An item's performance is *flat* until it expires and then the role
//!    **steps down**. Durability and performance are deliberately orthogonal axes — coupling them (an
//!    item that gets worse as it wears) would be the modeling mistake the arc calls out, and would let
//!    a future crafting economy tune only one thing. [`EquipmentEffect`] has no representation for a
//!    taper, which is what makes this structural rather than a convention.
//! 2. **Wear is charged for USE, never for turns elapsed** (`.claude/rules/core_sim/equipment.md`). A
//!    turn-based clock charges an idle march the same as a slaughter.
//!    [`WearQuantum`] has no `Turn` variant, and each item's quantum is charged at its own site, so
//!    two items cannot cross-charge.
//! 3. **One home per fact.** Which *tier* an effect declares is this rule showing through: the other
//!    tier already had a home and keeps it. A bare hand's attack is [`crate::creatures_config`]'s
//!    `person.combat.attack` (`1.0`), so `spears` declares the **equipped** side; a hunt's per-hunter
//!    haul rate is the carrier table's (`expedition_config.json` `carry.carriers`: porter `12.0`, a held sled `40.0`) and a gatherer's
//!    its `forage.per_worker_biomass_capacity` (`8.0`) — both of which **are** the equipped tiers,
//!    because the shipped game has always run kitted — so the two carry items declare the
//!    **unequipped** side. No shipped number gets a second home to drift from.
//! 4. **A kit is a MASK, and the condition test cannot be read without it.**
//!    `effective(item) = kit uses it AND the band still has condition in it`, which is
//!    [`KitChoice::item_live`] and nothing else. [`crate::components::BandEquipment`]'s own condition
//!    test is crate-private precisely so a caller cannot read the condition alone and silently re-arm
//!    a party sent out bare.
//!
//! **Start-stocked AND craftable**, both since the crafting arc: the bench replenishes what wears
//! out (`.claude/rules/core_sim/crafting.md`), so a band's state is *count and wear* rather than
//! wear alone. **Quality tiers are live too** — `spears`, `clubs` and `hoes` each carry a knapped
//! `flint` beside the opening `plain`, and *which* tier a craft comes out at is the recipe's to say
//! (`RecipeOutput::tier`). This paragraph read *"NOT craftable … quality tiers deliberately absent,
//! because nothing can craft one"*, which was true of the slice that minted this file and of nothing
//! since.
//!
//! Loader mirrors [`crate::creatures_config`]: baked-in builtin + `EQUIPMENT_CONFIG_PATH` override +
//! [`EquipmentConfig::validate`] inside `from_json_str`, so **every** load path is validated and a
//! present-but-broken file is a boot panic rather than a silent fallback
//! (`.claude/rules/core_sim/config-loading.md`).

use std::{
    collections::BTreeMap,
    fs, io,
    path::{Path, PathBuf},
    sync::Arc,
};

use bevy::prelude::Resource;
use serde::{Deserialize, Serialize};
use thiserror::Error;

use crate::combat::CombatStats;
use crate::config_load::{load_config_from_env, ConfigLoadError};
use crate::extraction::NO_DEPOSIT_GEAR;
use crate::intensification::NO_BUILD_GEAR;
use crate::ladder_ids::{BranchId, RungId};

pub const BUILTIN_EQUIPMENT_CONFIG: &str = include_str!("data/equipment.json");

/// **A kit that equips NOBODY for a build** — the answer
/// [`EquipmentConfig::build_work_saturating_crew`] gives for a kit carrying nothing live that helps,
/// and the published value on every row but the handling gear's today.
///
/// Named rather than a bare `0` because it is what makes the client's `min(workers, this) × worth`
/// self-correcting: a kit that *declares* `BuildWork` and has worn every unit of it out publishes a
/// positive worth beside a zero crew, and the product is correctly nothing.
pub const NO_SATURATING_CREW: u32 = 0;

/// **A stat a piece of equipment can set.** The variants are the JSON `stat` keys.
///
/// **Which tier an effect declares is not free choice — it is one-home-per-fact showing through.**
/// For [`EquipmentStat::Attack`] the *unequipped* value already had a home (`creatures.json`'s
/// `person.combat.attack`), so an item declares the **equipped** side; for the two carries the
/// *equipped* rates are `labor_config.json`'s, so an item declares the **unequipped** side. The three
/// stats introduced with the effects model are **neutral at `1.0`**, so an item that never mentions
/// one changes nothing about it — which is what makes the whole generalization a no-op for the
/// shipped roster.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EquipmentStat {
    /// A hunter's per-unit `attack` — the numerator of the roll's landing chance `attack / (attack + defense)` and the weight of a landed blow.
    /// Declared **equipped**; the bare hand's `1.0` is the `person` roster row.
    Attack,
    /// **What one worker holding this item lifts** on a hunt or a haul. Declared **equipped, on the
    /// item's TIER** and, being a stat, graded: the sled's `plain` tier is `40.0` and its crafted
    /// grades run poor 30, fair 34, good 40, excellent 46. The carrier table
    /// (`expedition_config.json` `carry.carriers`) names the item; this stat is its lift, so a
    /// worker with a sled lifts this whole figure (never the porter's 12 plus it). A sledless
    /// worker lifts the porter row.
    HuntCarry,
    /// The per-gatherer throughput before the tile's seasonal weight. Declared **equipped, on the
    /// item's TIER**; `labor_config.json`'s `forage.per_worker_biomass_capacity` is the
    /// **no-equipment baseline** a bare-handed gatherer carries.
    ForageCarry,
    /// **What one gatherer's container HOLDS**, in biomass - the gather pack a far forage party's
    /// porter walks home. A hold capacity is a fact about the container and is separate from
    /// [`Self::ForageCarry`], the per-turn picking rate: a faster hand fills the basket sooner and
    /// does not make it bigger. Declared **equipped, on the item's TIER** (the basket's `plain` tier
    /// buys the equipped value). It is the `baskets` row's lift in the carrier table
    /// (`expedition_config.json` `carry.carriers`); a gatherer holding no basket walks home with the
    /// porter's lift.
    ForageHold,
    /// **Multiplies the quarry's own `wariness`** — `effective_wariness = clamp(wariness × dispersion,
    /// 0, 1)`. Neutral at `1.0`; a trap ships `0.0`. A multiplier rather than a subtraction so the
    /// *species* decides how much a noisy approach costs, which is what lets one spear line scatter a
    /// warren and contain a mammoth with no per-target authoring.
    Dispersion,
    /// **Multiplies the hunt's baseline injury hazard** (`fauna::hunt_injuries`). Neutral at `1.0`; a
    /// stand-off instrument ships `0.0` and wears out instead of its users getting hurt.
    Exposure,
    /// **The sight range each posted scout vantage reveals at.** Declared **unequipped**; the
    /// equipped `2` is `labor_config.json`'s `scout.vantage_range`.
    ///
    /// It lifts the vantage's *range* rather than how far out it is posted, because the posting
    /// distance follows from the player's scouting range and this sight, and a kit that moved
    /// one of them would be a fourth authority over the same line. What wayfinding gear buys is what
    /// an observer can make out once they are there.
    ScoutVantageRange,
    /// **The per-turn observation radius a DETACHED PARTY maps the ground at.** Declared
    /// **unequipped**; the equipped `9` is `expedition_config.json`'s `observe_sight_range`.
    ///
    /// # ⛔ A SECOND STAT, NOT A REUSE OF [`Self::ScoutVantageRange`]
    ///
    /// [`EquipmentConfig::rate_tier`] takes the **equipped** side from the caller's baseline and the
    /// **unequipped** side from the item, and an item declares **one** unequipped side per stat. So
    /// reusing the vantage's stat would drag a bare-handed *party* down to the vantage's bare `1.0`,
    /// which is wrong: a band standing still sees `observe_sight_range` far with no gear at all
    /// (that lever's own doc says it matches the band base sight), and a detached party is the same
    /// people with the same eyes. What the gear buys is reach **beyond** unaided sight, never the
    /// ability to see at all.
    ///
    /// A posted vantage — one or two people on a hilltop, equipped range `2` — and a whole ranging
    /// party are two different observers with two different **bare** values, so they are two stats.
    /// One item may legally declare both, and `wayfinding` does.
    ExpeditionSightRange,
    /// **THE EXTRA WORK ONE EQUIPPED WORKER DELIVERS PER TURN ON A BUILD** — added to the crew's own
    /// output, never subtracted from the job (`docs/plan_standing_upkeep.md` §4.8). Neutral at
    /// **`0.0`**; **`plain` hoes ship `+0.5` on the plant web and the `plain` crook `+0.5` on the
    /// animal one**, so an equipped builder banks `PER_WORKER_OUTPUT + 0.5 = 1.5` work units a turn
    /// where a bare one banks `1.0`. **The figure is per TIER, not per item** — the hoes' knapped
    /// `flint` tier declares `+0.7`, and the crook ships no second tier — so a `build_work` number
    /// quoted without naming its tier is ambiguous on the one item that has two.
    ///
    /// # ⛔ IT LANDS ON THE CREW, AND THE UNITS CHANGED WHEN IT MOVED THERE
    ///
    /// It first replaced `BuildRate` — a **multiplier** on the crew's output — as a **subtraction
    /// from the job's cost** (`effective_cost = cost − t`, `docs/plan_unit_costed_work.md` §6),
    /// shipping at **`8.5`** per equipped worker. §4.8 retired the subtraction and the stat is an
    /// output term again, which is why the shipped value is `0.5` and **the two numbers are not
    /// comparable**: `8.5` read as this stat would make one equipped worker worth nine and a half
    /// bare ones. The conversion is exact rather than a retune —
    /// `PER_WORKER_OUTPUT + build_work = 1.5`, the very multiplier the `8.5` was minted from.
    ///
    /// ```text
    /// on the crew:  turns_bare = cost / (n·w),  turns_geared = cost / (n·(w + h))
    /// on an upkeep: covered ⟺ demand ≤ n·(w + h)   ← the same expression, one account over
    /// ```
    ///
    /// **Two things made the subtraction untenable, and neither is the degenerate case.** It granted
    /// the kit's help as a **lump** against the target, once, however long the job ran — where a tool
    /// is used every turn it is held. And it has **nothing to subtract from on an upkeep**, which is
    /// a rate rather than a pile, so gear could only ever reach builds; one supply expression
    /// ([`crate::intensification::pool_work_supply`]) now feeds both accounts. What that gives up is
    /// scale-sensitivity — a multiple saves the same *percentage* of turns on a garden and a farm
    /// alike, where a lump off the cost was a larger share of a small job — and that is accepted.
    /// **A JOB'S WORK REQUIREMENT NEVER CHANGES**: a 50-work Cultivate costs 50 work with hoes,
    /// without hoes, and with any tool that ever ships.
    ///
    /// # PER WORKER, on the seam that already exists
    ///
    /// **The tool is wielded**: a worker holding one delivers its worth on top of their own hands, a
    /// worker without one delivers only their hands, so the crew's total is `Σ over the crew`. That
    /// is not a new rule — it is `EquipmentCoverage`'s ("the partly-equipped party"), and
    /// `KitCoverage::weighted_rate × head count` is exactly that sum. Five hoed workers and five bare
    /// answer `5 × worth`, the same shape as five sledded hunters and five sledless hauling
    /// `5 × 40 + 5 × 12`.
    ///
    /// **This answers the question `BuildRate` left open** — whether a build tool wants the covered
    /// reading the carries take. **Yes.** The old stat was uncovered only because averaging a
    /// *multiplier* said *bring fewer keepers and the pen goes up faster* (measured: one set of
    /// crook among ten keepers resolved ×1.05 against the ×1.5 declared). A per-worker
    /// contribution is a **sum**, not an average, so an un-geared hand adds zero instead of
    /// diluting.
    ///
    /// # Everything else about it
    ///
    /// **Not a two-tier rate, and that is what lets a SECOND item declare it.** The
    /// [`Self::TWO_TIER`] stats find their other side by searching the whole item table and taking
    /// the first match, so each may be declared by exactly one item or the answer resolves
    /// alphabetically. `hoes` are a second declarer and legal by construction, so this
    /// is the kind a kit resolves as the **max of what its live items declare**
    /// ([`KitChoice::best_declared`]) — `dispersion`/`exposure`'s shape, under which a spent tool
    /// steps back to the neutral and two tools that both help do not compound.
    ///
    /// **Deliberately NOT named for husbandry.** Both food webs' rungs read the one build seam, so a
    /// stat keyed to the animal branch would have to be renamed the day a hoe ships. What is
    /// animal-only is one item: the `crook` declares `branch: animal` and `hoes` declare
    /// `branch: plant`, so which web a tool serves is *content* rather than a property of the stat.
    /// See [`EquipmentEffect::branch`] for why an unqualified build tool is refused at load.
    BuildWork,
    /// **THE EXTRA DEPOSIT UNITS ONE EQUIPPED WORKER TAKES PER TURN** — added to the rung's bare
    /// `yield_per_worker_turn` ([`crate::extraction::deposit_take`]), never replacing it. Neutral
    /// at **`0.0`** ([`crate::extraction::NO_DEPOSIT_GEAR`]); the knapped axe ships `+1.0` on
    /// `forestry:felling` and `forestry:coppice`, and the wedges `+1.0` on `extraction:quarry`
    /// (`equipment.json`), so an equipped feller cuts `2.0 + 1.0 = 3.0` wood a turn where a bare
    /// one cuts `2.0`.
    ///
    /// # ⛔ ADDITIVE, NOT AN ABSOLUTE RATE — [`Self::BuildWork`]'s shape exactly
    ///
    /// The carry ([`Self::ForageCarry`]) names the **whole** rate a tool buys
    /// and fall back to a flat bare-handed baseline. A deposit has no flat baseline: the bare rate
    /// is **interpolated per rung** (`deadfall`, `felling`, `coppice` and `quarry` each carry their
    /// own), so an absolute gear rate would erase the very climb the ladder prices — a felling crew
    /// and a coppice crew holding the same axe would cut the same amount. An addition keeps the
    /// rung's rate as the floor the tool lifts from, and the tool never touches the deposit's own
    /// reach or floor: `min(labor, reachable)` binds exactly where it bound bare.
    ///
    /// # PER EQUIPPED WORKER, on the coverage seam
    ///
    /// Summed over the crew through [`KitCoverage::weighted_rate`] × head count, the partly-equipped
    /// party's own seam — five fellers holding two axes cut `5 × 2.0 + 2 × 1.0`.
    ///
    /// # SCOPED BY BRANCH AND RUNG, exactly as [`Self::BuildWork`] is
    ///
    /// `validate` **requires** a `branch` and allows a `rung`
    /// ([`EquipmentEffect::serves_build`] is the one filter both stats read), so an axe cannot
    /// reach a stone scatter and one kit can carry both the axe and the wedges without either
    /// adding to the other's work: outside its bound an effect contributes exactly the neutral.
    ///
    /// ⛔ **THE FLOOR RUNGS STAY BARE-WORKABLE** (`docs/plan_extraction.md` §4d): a felling kit
    /// wants a haft, a haft is wood, and wood comes from the floor. Gear is only ever an addition
    /// **above** a rate the bare hand already has, and the one tool bound to the floors —
    /// `forestry:deadfall` and `extraction:gathering` — is the **sled**, which costs hide and fibre
    /// and no wood, so no tool is a prerequisite for the wood the rest of the chain needs.
    DepositTake,
    /// **The rate a bench works at with this tool in hand** — the value
    /// `workers × progress_per_worker_turn ×` is multiplied by. Declared **equipped only**; the
    /// unequipped side is the MATERIAL's own [`crate::materials_config::HandWorking::rate`], which
    /// is `0` for a material that cannot be worked bare-handed. See [`Self::CRAFT_ONLY`].
    CraftSpeed,
    /// **The best reading a craft on this tool can realize** — the output grade is selected by
    /// `min(material reading, ceiling)`, so excellent flax with no loom still makes a fair basket.
    /// Declared **equipped only**; the bare-handed ceiling is the material's
    /// [`crate::materials_config::HandWorking::quality_ceiling`].
    CraftQualityCeiling,
    /// **The fraction of a recipe's stated input amounts a draw on this tool actually consumes.**
    /// Declared **equipped only**; the bare-handed side is the identity
    /// ([`crate::crafting::HAND_WORKING_MATERIAL_EFFICIENCY`]) — a bench with nothing on it saves
    /// nothing.
    CraftMaterialEfficiency,
    /// **What a fighter holding this weapon blocks with** — the `defense` of the roll's landing chance
    /// `attack / (attack + defense)`, read for the *wielder* the weapon is held as
    /// ([`WieldProfile::defense`]). It has no unequipped side and no neutral: a bare hand's defence
    /// is the `person` roster row's (`creatures.json`), the same one-home split
    /// [`Self::Attack`] has. Declared on the item's [`ItemDefinition::wield`] block, never as a tier
    /// effect, because the number depends on **who** holds the weapon.
    Defense,
}

impl EquipmentStat {
    /// **The word a readout counts this stat in** — *26 **attack***, *8 **carry***, *+0.7 **build
    /// work***, *2 **tile vantage***. The crafting ledger's `makes` line reads it.
    ///
    /// **Resolved sim-side, deliberately**, for [`WearQuantum::noun`]'s reason: a client that mapped
    /// the enum to English would be a second copy of this table that a new stat would not update.
    /// Exhaustive with no `_` arm, so a new stat cannot compile until it says how it reads.
    pub fn readout_noun(self) -> &'static str {
        match self {
            Self::Attack => "attack",
            Self::HuntCarry => "haul",
            Self::ForageCarry => "carry",
            Self::ForageHold => "hold",
            Self::BuildWork => "build work",
            Self::DepositTake => "take",
            Self::ScoutVantageRange => "tile vantage",
            Self::ExpeditionSightRange => "tile sight",
            Self::Dispersion => "dispersion",
            Self::Exposure => "exposure",
            Self::CraftSpeed => "craft speed",
            Self::CraftQualityCeiling => "quality ceiling",
            Self::CraftMaterialEfficiency => "material use",
            Self::Defense => "defense",
        }
    }

    /// **Whether a readout states this stat as an ADDITION** — `+0.7 build work` rather than
    /// `0.7 build work`. True exactly for the two [`Self::is_rung_scoped`] stats, the ones added to
    /// what a worker already does rather than naming the value the stat takes (see their neutral of
    /// `0.0` in [`Self::neutral`]); every other value is the whole number the stat reads.
    pub fn reads_as_addition(self) -> bool {
        self.is_rung_scoped()
    }

    /// **The stats bound to a ladder branch and, optionally, one rung on it** —
    /// [`Self::BuildWork`] and [`Self::DepositTake`]. `validate` requires an
    /// [`EquipmentEffect::branch`] on these and refuses one (and a `rung`) everywhere else, and
    /// every consumer filters them through [`EquipmentEffect::serves_build`]. Both are per-worker
    /// **additions**, so an item may declare either more than once in one layer provided each entry
    /// names a different rung ([`LiveItem::scoped_entries`]).
    pub fn is_rung_scoped(self) -> bool {
        matches!(self, Self::BuildWork | Self::DepositTake)
    }

    /// **Does this stat bear on a hunter's kill at the source?** - the three the hunt's fight
    /// reads: the attack that clears the gate, the dispersion that decides whether the quarry bolts
    /// and the exposure that decides who is hurt. The carry stats (a sled's haul) and the build and
    /// deposit stats act on other work, or only once something is hauled away.
    pub fn bears_on_a_kill(self) -> bool {
        matches!(self, Self::Attack | Self::Dispersion | Self::Exposure)
    }

    /// The neutral value — what the stat reads when **no** item declares it. Only the stats resolved
    /// through [`KitChoice::best_declared`] have one; the tiered stats resolve against a rate the
    /// caller already holds, so asking for their neutral value is a category error the type refuses
    /// to answer.
    ///
    /// **It is not the same number for all three.** `dispersion` and `exposure` are *multipliers*, so
    /// their neutral is the identity `1.0`; [`Self::BuildWork`] is an **additive contribution to what
    /// a worker delivers per turn**, so its neutral is `0.0` — a crew carrying nothing that helps
    /// delivers its bare hands and nothing more. Reading either as the other is the mistake this
    /// method exists to make impossible.
    pub fn neutral(self) -> Option<f32> {
        match self {
            EquipmentStat::Dispersion | EquipmentStat::Exposure => Some(1.0),
            EquipmentStat::BuildWork => Some(NO_BUILD_GEAR),
            EquipmentStat::DepositTake => Some(NO_DEPOSIT_GEAR),
            EquipmentStat::Attack
            | EquipmentStat::HuntCarry
            | EquipmentStat::ForageCarry
            | EquipmentStat::ForageHold
            | EquipmentStat::ScoutVantageRange
            | EquipmentStat::ExpeditionSightRange
            | EquipmentStat::CraftSpeed
            | EquipmentStat::CraftQualityCeiling
            | EquipmentStat::CraftMaterialEfficiency
            | EquipmentStat::Defense => None,
        }
    }

    /// **The stats resolved through [`EquipmentConfig::rate_tier`]** — the two-sided rates, whose
    /// *other* side is found by searching the **whole item table** and taking the first match. Each
    /// of these may therefore be declared by at most one item (on the item or on any of its tiers)
    /// or the answer would resolve by `BTreeMap` order, i.e. alphabetically. Named once, here, so
    /// `validate` cannot fall behind a new stat.
    ///
    /// **They do not all declare the same SIDE, and that is one-home-per-fact rather than an
    /// inconsistency.** The two carries declare the **equipped** side on the item's tier (that is
    /// what the material buys) and fall back to `labor_config.json`'s no-equipment baseline; the two
    /// sight ranges declare the **unequipped** side on the item, because each equipped value already
    /// has a home elsewhere — `labor_config.scout.vantage_range` for the vantage,
    /// `expedition_config.observe_sight_range` for the detached party.
    ///
    /// **Two sight ranges rather than one, on one item.** `wayfinding` declares both, which the
    /// at-most-one-item-per-stat rule permits and this list requires: a posted vantage and a ranging
    /// party are different observers with different bare readings
    /// ([`EquipmentStat::ExpeditionSightRange`]).
    pub const TWO_TIER: [EquipmentStat; 5] = [
        EquipmentStat::HuntCarry,
        EquipmentStat::ForageCarry,
        EquipmentStat::ForageHold,
        EquipmentStat::ScoutVantageRange,
        EquipmentStat::ExpeditionSightRange,
    ];

    /// **The stats only a bench TOOL may declare** — a tool bounds one material and grants nothing
    /// outside it, the shape `max_body_mass` already runs on.
    ///
    /// **Deliberately NOT in [`Self::TWO_TIER`]**, though each has an unequipped reading: that
    /// fallback searches the whole item table and takes the first match, so it would answer the
    /// *loom's* speed for a band scraping a hide bare-handed. Every one of these three falls back to
    /// a property of the **material** instead ([`crate::materials_config::HandWorking`]), which is
    /// the only thing that knows which material is being worked. One home per fact, and the home is
    /// the material.
    pub const CRAFT_ONLY: [EquipmentStat; 3] = [
        EquipmentStat::CraftSpeed,
        EquipmentStat::CraftQualityCeiling,
        EquipmentStat::CraftMaterialEfficiency,
    ];

    /// Whether this stat is one of [`Self::CRAFT_ONLY`].
    pub fn is_craft_stat(self) -> bool {
        Self::CRAFT_ONLY.contains(&self)
    }
}

/// **Which tier of a stat an effect declares** — exactly one, never both, because the other tier
/// already has a home elsewhere and copying it here would give a shipped number a second home to
/// drift from. Flattened into the effect, so the JSON reads `{ "stat": "attack", "equipped": 20.0 }`.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EffectTier {
    /// The value the stat takes **while the item is intact**.
    Equipped(f32),
    /// The value the stat falls back to **once the item is spent**.
    Unequipped(f32),
}

impl EffectTier {
    /// The declared number, whichever side it describes — for validation, which cares only that it
    /// is a real quantity.
    pub fn value(self) -> f32 {
        match self {
            EffectTier::Equipped(value) | EffectTier::Unequipped(value) => value,
        }
    }
}

/// One entry in an item's `effects` list: a stat, the value it takes, and optionally **the size of
/// quarry it applies to**.
///
/// **An effect names a VALUE, never a delta or a multiplier stacking on something else.** That is
/// what keeps *flat until expiry, then a step down* structurally true rather than a rule a future
/// author has to remember — there is no representation for "a bit worse as it wears".
/// **NOT `Copy`, because [`Self::rung`] is a `String`** — the rung bound is authored as a
/// `RungId::wire_key` so the roster, the wire and every validation
/// message spell a rung one way. Every reader takes it by reference; the one place a value is wanted
/// clones.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct EquipmentEffect {
    pub stat: EquipmentStat,
    #[serde(flatten)]
    pub tier: EffectTier,
    /// **The lightest quarry this effect reaches** — a bow is poor against something small and fast.
    /// Absent = no lower bound. Reserved for the ranged work on #501; nothing ships one yet.
    #[serde(default)]
    pub min_body_mass: Option<f32>,
    /// **The heaviest quarry this effect reaches.** A snare holds a hare and not a deer, so `traps`
    /// ships `1.0`.
    ///
    /// **This is what stops a flat `attack` from making a trap universal**, and it is the correction
    /// to a real mistake: `dispersion` answers *does the animal bolt before you reach it*, which is a
    /// different question from *what can this thing physically hold*. Collapsing the two made traps
    /// take Red Deer, because `attack 8` clears a deer's `defense 1` like everything else's.
    ///
    /// **It reads `body_mass`, which the roster already authors — not a size CATEGORY.** A
    /// `size_class` here would be a second authority to drift from the masses, exactly as
    /// `dispersion` reads `wariness` rather than a "jumpy" flag. The shipped roster separates
    /// cleanly: every `defense 0` row is `0.13..=0.67` and the next species up is a Desert Gazelle at
    /// `3.3`, so any ceiling in that gap behaves identically and `1.0` is the round number in it.
    #[serde(default)]
    pub max_body_mass: Option<f32>,
    /// **WHICH FOOD WEB'S BUILDS THIS EFFECT SERVES** — required on the two
    /// [`EquipmentStat::is_rung_scoped`] stats ([`EquipmentStat::BuildWork`] and
    /// [`EquipmentStat::DepositTake`]) and rejected on every other stat. On `deposit_take` it is the
    /// deposit branch the take is cut on, which is what keeps an axe off a stone scatter.
    ///
    /// **It is [`Self::max_body_mass`]'s idiom, one stat over**: an effect carrying a bound on *when
    /// it applies*, resolved where the effect is read rather than by a second table. A snare states
    /// the size of animal it can hold; a hoe states the web it is a tool for.
    ///
    /// **Two builders kits cannot coexist without it.** `build_work` is a **per-worker sum** over
    /// the crew, so an unqualified hoe would speed a `Tame` and a bundle carrying both a hoe and a
    /// crook would deliver `0.5 + 0.5` per worker per turn on a plant build — twice what either
    /// tool is worth.
    /// Outside its branch the effect contributes exactly nothing, which is the same shape a snare's
    /// `attack` takes against a Red Deer: there is no *"this tool is not for that"* branch anywhere,
    /// only a term that resolves to the neutral.
    ///
    /// **Absent is not "both".** An unqualified `build_work` would apply to *both* webs silently,
    /// which is `config-loading.md`'s "looks live but isn't" in its most reassuring direction, so
    /// `validate` refuses to load it — see [`EquipmentConfig::validate_build_branch`].
    #[serde(default)]
    pub branch: Option<BranchId>,
    /// **WHICH RUNG OF THAT BRANCH THIS EFFECT SERVES** — [`Self::branch`]'s bound one notch finer,
    /// allowed only on the [`EquipmentStat::is_rung_scoped`] stats and spelled as a
    /// `RungId::wire_key` (`"route:paved_road"`).
    ///
    /// **ABSENT MEANS EVERY RUNG ON THE BRANCH**, which is what keeps `hoes` and the crook
    /// byte-identical: a plant tool that names no rung serves `plant:tended` and `plant:farm`
    /// alike, exactly as it did when the branch was the only bound there was.
    ///
    /// **It exists because one branch's rungs can want DIFFERENT TOOLS.** The route ladder is the
    /// first: a mattock moves earth for a `grade` and does nothing for the stone-dressing a `pave`
    /// is, so an effect serving `route` unqualified would hand the paving kit's offset to grading
    /// work. This is [`Self::max_body_mass`]'s idiom again — a bound carried on the effect,
    /// contributing exactly the neutral outside it, with no *"this tool is not for that"* refusal
    /// anywhere.
    ///
    /// **The per-rung default then falls out of the existing roster lookup for free.** Each rung has
    /// exactly one serving kit, so [`EquipmentConfig::build_kit_for_branch`] narrowed by the rung
    /// finds it — there is no `rung → kit` table anywhere, exactly as there is no `branch → kit` one.
    ///
    /// `validate` refuses a `rung` on any other stat, a `rung` naming no rung the ladder carries, and
    /// a `rung` whose own branch disagrees with the [`Self::branch`] beside it — see
    /// [`EquipmentConfig::validate_build_branch`].
    #[serde(default)]
    pub rung: Option<String>,
}

impl EquipmentEffect {
    /// **Does this effect reach quarry of this mass?** Unbounded effects reach everything, which is
    /// what keeps every shipped item but `traps` byte-identical.
    pub fn reaches(&self, body_mass: f32) -> bool {
        self.min_body_mass.is_none_or(|min| body_mass >= min)
            && self.max_body_mass.is_none_or(|max| body_mass <= max)
    }

    /// Whether this effect names a size of quarry at all.
    pub fn is_mass_bounded(&self) -> bool {
        self.min_body_mass.is_some() || self.max_body_mass.is_some()
    }

    /// **Does this effect serve THIS build?** [`Self::reaches`]'s shape, two axes over — the branch
    /// and, within it, the rung.
    ///
    /// An effect that names neither serves whatever asks, which is every stat but the two
    /// [`EquipmentStat::is_rung_scoped`] ones: `validate` requires a branch there and rejects one
    /// everywhere else. So this reads `true` for the carries, the attacks and the multipliers, and
    /// only a build tool or a deposit-take tool is ever narrowed by it. **The name predates
    /// [`EquipmentStat::DepositTake`]**; for a take the "build" is the working's held rung.
    ///
    /// `rung` is the rung **being worked this turn**, `None` where the caller does not know one.
    ///
    /// ⛔ **AN UNQUALIFIED CALLER IS NOT QUOTED A RUNG-BOUND TOOL** — the `(Some(_), None)` arm, and
    /// it is `false` on purpose. A caller that cannot say which rung is being priced must not be
    /// handed an uplift the sim will never pay: the turn always knows its rung, so an answer given
    /// to a caller that does not is a promise made where the pairing was lost. It is the same defect
    /// [`ResolvedKitTiers::build_work_branch`] warns about one axis over — *a consumer that reads
    /// the worth alone is wrong* — and getting this arm backwards is the whole bug class the bound
    /// exists to prevent, because it fails **silently and generously**.
    ///
    /// The declaration query that must see every tool whatever it is bound to is
    /// [`EquipmentConfig::build_work_declared`], and it deliberately does not come through here.
    pub fn serves_build(&self, branch: BranchId, rung: Option<&str>) -> bool {
        self.branch.is_none_or(|declared| declared == branch)
            && match (self.rung.as_deref(), rung) {
                (None, _) => true,
                (Some(declared), Some(asked)) => declared == asked,
                (Some(_), None) => false,
            }
    }
}

/// **What one use of an item IS** — the quantum wear is charged against.
///
/// `.claude/rules/core_sim/equipment.md` depends on there being no turn variant: a turn clock charges an
/// idle march the same as a slaughter. Each quantum is charged at its own
/// site, so two items on different quanta cannot cross-charge.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum WearQuantum {
    /// Per **landed strike that went into a body**. Spears, traps and clubs.
    ///
    /// # It replaced `Kill` AND `Fight`, and both for the same reason
    ///
    /// A kill charged the whole party for a body one part of it brought down, and a fight charged
    /// the whole warrior line for an engagement most of it may never have swung in. Both pretended
    /// every piece of gear present did the work. **A strike is what a weapon actually does**, so it
    /// is the honest quantum for anything swung — and it is attributed to the *crew that threw it*
    /// ([`crate::combat::ContingentResult::strikes_landed`]), which is what lets a bare-handed run
    /// inside a speared party pay nothing.
    ///
    /// **It is scaled by what the bodies could absorb.** Ten hunters deal enough damage for five
    /// deer with two standing, so two-fifths of the swing did work and `10 × 0.4 = 4` spears are
    /// charged (`crate::combat::damage_absorbed`). Overkill against a thin herd is not free, but
    /// neither is it billed as if every blow found a body.
    ///
    /// **Still not a clock.** A party that marches all turn, waits out a herd it cannot afford to
    /// touch, or is never raided lands no strikes and pays nothing —
    /// `.claude/rules/core_sim/equipment.md` intact.
    Strike,
    /// Per unit of biomass hauled home from a hunt. The sled.
    BiomassHauled,
    /// Per unit of biomass gathered. Baskets.
    BiomassGathered,
    /// Per unit of biomass **butchered** at a pen — what the slaughter put on the ground, not what
    /// the keeper got home ([`crate::fauna::AnimalTake::killed_biomass`]). Husbandry gear.
    ///
    /// **Its own quantum rather than [`Self::BiomassHauled`], and over a different number.** A pen
    /// harvest charges both, because the sled is being *dragged* and the handling gear is being
    /// *worked* — but the gear is worked on the **whole beast** brought out of the pen and killed,
    /// while the sled only ever drags home the fraction the crew could carry. The two coincide on
    /// every pen a keeper can seat whole and part on the ones it cannot, which is where charging
    /// this over `carried` under-priced exactly the animal the gear did the most work on.
    ///
    /// Keeping the quanta apart is *separately* what stops a band that only keeps pens from blunting
    /// a sled it never took onto the range, and what lets either life be retuned without moving the
    /// other.
    BiomassCollected,
    /// Per **tile revealed for the first time**. Wayfinding gear.
    ///
    /// **First time, not tile-seen** — a band parked in explored ground re-sees the same ring every
    /// turn, so charging per tile *seen* would be a turn clock wearing a per-use costume, which is
    /// exactly what `.claude/rules/core_sim/equipment.md` forbids. What wears wayfinding gear is going
    /// somewhere new.
    TileRevealed,
    /// Per **item completed on the bench**. Bench tools.
    ///
    /// **The lesson the craft teaches is charged on this SAME quantum**
    /// ([`crate::systems::advance_crafting`]) — one wear and one lesson per item — so the thing that
    /// consumes the tool and the thing that teaches the craft cannot drift apart. It is a use count
    /// like the six above it, not a clock: a bench standing idle wears nothing, and one that
    /// finished nothing this turn pays nothing.
    ItemCrafted,
    /// Per **unit of build progress accrued** on a rung's per-source meter
    /// ([`crate::intensification::RungDef::build_accrual`]). Handling gear on a `Tame` or a
    /// `Corral`.
    ///
    /// **A build has no discrete event, so the quantum is the AMOUNT.** A kill, a hauled unit and a
    /// finished craft are all things that either happened or did not; clearing ground and gentling a
    /// herd is continuous work that shows up only as the meter moving. The meter's own increment is
    /// therefore what a use *is* — the same treatment the two biomass quanta give a take.
    ///
    /// **A BIGGER JOB EATS MORE GEAR, with no per-improvement authoring** — the meter's increment is
    /// in **work units** (`docs/plan_unit_costed_work.md` §6.3), so a 90-unit Sow burns 1.8× what a
    /// 50-unit Cultivate does and a Steppe Runner's 250-unit `Tame` burns 5× a rabbit's. The gear's
    /// cost tracks the **size of the job** rather than a species' *rate*, which is the
    /// species-dependence `equipment.md` rejects; a crew building at a shallow floor banks less work
    /// per turn and pays proportionally less for it.
    ///
    /// It replaced a normalized meter under which every build totalled `1.0`, so a build cost a fixed
    /// amount of gear whatever else was true of it — the thing `equipment.md` recorded as impossible.
    /// The shipped amount was divided by the reference job's cost when the meters inverted, so gear
    /// life per reference build is exactly unchanged.
    ///
    /// The total is **exact** because the charge is the source meter's own *delta* across the turn's
    /// accrual, not the accrual the rung offered: the completing turn is billed for the sliver of
    /// progress it actually banked, not for the full turn's offer the meter clamped away.
    ///
    /// **Still not a clock.** A stalled build accrues nothing and pays nothing: a crew below its
    /// rung's knowledge gate, on a source it is not working, holding no build verb at all, or one
    /// the source's owner-lock refuses outright moves the meter by zero and the charge is zero with
    /// it — `.claude/rules/core_sim/equipment.md` intact.
    BuildProgress,
    /// Per **unit of keeping work a band's maintenance pool actually SUPPLIED** to a source this
    /// turn (`forage::patch_upkeep_supply` / `fauna::herd_upkeep_supply`). The keeping tools — a
    /// keeper's hoes on the plant web, the crook on the animal one.
    ///
    /// # WITHOUT IT A KEEPING TOOL RAISED A POOL'S SUPPLY FOR EVER, FREE
    ///
    /// `docs/plan_standing_upkeep.md` §4.8 made one supply expression feed both accounts — a build
    /// divides its pile by it, an upkeep compares its demand against it — so the same hoe that
    /// shortens a Cultivate also lets fewer keepers hold more ground. Only the **build** half had a
    /// quantum, so holding was the one use of a tool that never wore it out.
    ///
    /// # IT IS THE SUPPLY, NOT THE DEMAND AND NOT THE HEAD COUNT
    ///
    /// A keeper who supplied `1.5` work wore `1.5` work's worth. **A pool with nothing to keep
    /// wears nothing** — no source claims a share, every share is `NO_UPKEEP_DEMAND`, and the charge
    /// is structurally zero rather than zero because a caller remembered a gate. So this is a *use*
    /// count exactly like the seven above it and **not a clock**: keepers standing in the role with
    /// no meter at risk pay nothing, `.claude/rules/core_sim/equipment.md` intact. Charging the *demand*
    /// would bill an under-staffed pool for work it could not do; charging *keepers* would bill an
    /// idle role.
    ///
    /// # THE UNIT IS THE SAME WORK UNIT [`Self::BuildProgress`] COUNTS
    ///
    /// Which is why the shipped rate is the *same* rate: a work unit is a work unit, so a tool's
    /// life is one number in work whether it is spent raising ground or holding it. That is the
    /// conversion the amount is picked by — see `_comment_durability` in `equipment.json`.
    UpkeepWork,
    /// Per **deposit unit taken BY THE WORKERS HOLDING THE TOOL** — the axe on a felling or coppice
    /// take, the wedges on a quarry's. Charged at the take site
    /// ([`crate::extraction::deposit_geared_units`]) against the row's kit narrowed to the items
    /// that served the working's rung, so a woodcutter's wedges wear nothing.
    ///
    /// **The biomass quanta's shape, attributed to the holders the way [`Self::Strike`] is.** A
    /// take is continuous, so the quantum is the AMOUNT; and a partly-equipped crew's bare hands
    /// cut part of it, so only the units the equipped workers took are billed — `taken ×` the
    /// equipped workers' share of the crew's throughput. A crew that took nothing (an emptied
    /// working, a floor above the stand) wears nothing: a use count, not a clock.
    DepositTaken,
}

impl WearQuantum {
    /// **The plural noun a life readout counts this quantum in** — `48 raids left`, `120 kills left`.
    ///
    /// **Resolved sim-side, deliberately.** The life meter is a fuel gauge and reads in the item's
    /// own use quanta, never in percent, so *something* has to turn the enum into English — and a
    /// client that did it would be a second, silent copy of this table that a new quantum would not
    /// update. It is `wear.per` that decides the word: a club that wears per fight reads **raids**,
    /// a sled per biomass hauled reads **biomass hauled**.
    ///
    /// A *count* quantum gets a count noun; a *continuous* one keeps its own unit, because a
    /// "biomass" is not a countable event and inventing a per-turn conversion here would need a
    /// forecast of what the band is about to do.
    ///
    /// **[`Self::BuildProgress`] is a continuous quantum whose unit is NOT its noun**, and it is the
    /// one exception here. Its unit is a **work unit** — one worker-turn at the food peak — while a
    /// player holding a hoe thinks in *builds*, so the readout quotes it against a **named reference
    /// job**: `crafting.md`'s *"≈12 gardens' worth"*, the garden being the `plant:tended` rung's own
    /// `work_cost` (`intensification::REFERENCE_BUILD_RUNG`). The conversion lives at the readout
    /// (`snapshot::crafting::quantum_units_per_noun`), because the reference is a *ladder* fact and
    /// this table knows nothing about rungs.
    ///
    /// **An item wearing on SEVERAL quanta is quoted on its FIRST** — see
    /// [`ItemDefinition::headline_wear`], which is where that choice is argued.
    pub fn noun(self) -> &'static str {
        match self {
            Self::Strike => "blows",
            Self::BiomassHauled => "biomass hauled",
            Self::BiomassGathered => "biomass gathered",
            Self::BiomassCollected => "biomass butchered",
            Self::TileRevealed => "new tiles",
            Self::ItemCrafted => "crafts",
            // **Not "builds"** — the unit is a work unit and a build is many of them, so the
            // noun names the reference job the readout divides by. See the variant.
            Self::BuildProgress => "gardens' worth",
            // **The same work unit, so the same reference job** — a hoe holds one life measured in
            // work, and the noun says which account is spending it. No shipped item **leads** with
            // this quantum (both build tools lead with `build_progress`, the sled with
            // `biomass_hauled`), so
            // it is the reading the first item to headline keeping would get.
            Self::UpkeepWork => "gardens' worth kept",
            // **A deposit unit is the material's own unit** — wood and stone are both counted in
            // what the take pays, so the noun names the act rather than the material.
            Self::DepositTaken => "units cut",
        }
    }

    /// The singular of [`Self::noun`], for the `~1 raid left` rung — the one place a readout says
    /// *one*. A quantum whose noun is a mass term (`biomass hauled`) has no singular and reads the
    /// same either way.
    pub fn singular_noun(self) -> &'static str {
        match self {
            Self::Strike => "blow",
            Self::BiomassHauled => "biomass hauled",
            Self::BiomassGathered => "biomass gathered",
            Self::BiomassCollected => "biomass butchered",
            Self::TileRevealed => "new tile",
            Self::ItemCrafted => "craft",
            Self::BuildProgress => "garden's worth",
            Self::UpkeepWork => "garden's worth kept",
            Self::DepositTaken => "unit cut",
        }
    }
}

/// **When a life readout stops being green** — the two seams of the fuel gauge's colour, as
/// fractions of **one fresh unit's** worth of quanta.
///
/// A *fraction* rather than an absolute count because the quanta are not comparable across items: a
/// spear's life is 250 kills and a sled's is 5000 biomass, so one number would colour one of them
/// permanently red. It is only the **colour**; the wording itself is always the count
/// ([`WearQuantum::noun`]), because a percentage bar would draw a taper this model does not have.
///
/// A band holding several units reads above `1.0` and is therefore healthy, which is right: stock is
/// life.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct LifeReadoutConfig {
    /// Below this fraction of a fresh unit the row is `warn`.
    pub warn_fraction: f32,
    /// Below this fraction it is `danger`. Must be `< warn_fraction`.
    pub danger_fraction: f32,
}

/// **How many turns of recorded wear the "coming up" craft suggestions average** (#778). The rate
/// behind an item's forecast is the condition it was charged over the last `window_turns` turns,
/// divided by the turns actually recorded. Nothing but the suggestion list reads it.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct WearForecastConfig {
    /// Turns of per-item wear a band keeps. At least 1.
    pub window_turns: u32,
}

/// An item's use quantum and what one use costs it.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct WearConfig {
    /// What counts as one use.
    pub per: WearQuantum,
    /// Condition spent per use, on the shared 0–100 scale.
    pub amount: f32,
}

/// **One QUALITY TIER of an item** — a knapped spear against a bone one.
///
/// **A tier is an AGE, and the vocabulary is shared across items**: every item's opening tier is
/// `plain` (bone, hide and fibre — the gear a band starts with), `spears`, `clubs` and `hoes` each
/// carry a `flint` beside it, and the day metal lands each gains a `bronze`. That is what makes the
/// upgrade axis legible and gates it once (*"bronze needs Smithing"*) rather than per item.
///
/// **Which tier a bench makes is the RECIPE's to say** ([`crate::recipes_config::RecipeOutput::tier`],
/// mandatory on any item with more than one), so an item has one recipe per tier —
/// [`ItemDefinition::craftable_tier`] is the fallback for a single-tier item, not the resolver for
/// `spears`.
///
/// **What the MATERIAL buys sits here; what is SHARED stays on the item.** A spear is a thrown
/// weapon whatever it is tipped with (`dispersion` and `exposure` on [`ItemDefinition::effects`]),
/// while `attack`, `starting_durability` and the carry rates are what the material changes.
///
/// **A mass bound rides with the effect it bounds**, so `traps`' `max_body_mass` sits on the tier's
/// `attack` rather than on the item: the bound is a property of *that effect*, and an effect with a
/// bound but no value is not representable — an effect names the value a stat takes. A second tier
/// of the passive device therefore restates its bound, which `validate_mass_bounds` still checks.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct EquipmentTier {
    /// Stable id, unique within the item — the age this tier belongs to (`plain`, `flint`, one day
    /// `bronze`).
    pub id: String,
    /// Condition a fresh unit of this tier carries, on the shared 0–100 scale. A batch is equipped
    /// while its accumulated wear is **strictly below** this.
    pub starting_durability: f32,
    /// **A craft named as this tier's gate.** Forbidden on the first tier of every item and declared
    /// by no shipped tier, so it has **no shipped reader**: which tier a bench makes is the recipe's
    /// declared `tier`, and [`ItemDefinition::craftable_tier`] — the one place that reads a gate —
    /// only answers for a single-tier item, whose one tier cannot carry one. Validated against the
    /// crafts the materials table declares; exercised by a test fixture only.
    #[serde(default)]
    pub requires_knowledge: Option<String>,
    /// What a unit of this tier sets while it is intact — overriding anything the item declares for
    /// the same stat.
    #[serde(default)]
    pub effects: Vec<EquipmentEffect>,
    /// **What this tier is worth to each wielder**, overriding the item-level
    /// [`ItemDefinition::wield`] entry for the same wielder. Absent = the tier inherits the item's
    /// block, so a flint club can hit harder in a battle than a plain one the way it does on a
    /// hunt, and a tier that says nothing changes nothing. Read only through
    /// [`EquipmentConfig::wield_profile`].
    #[serde(default)]
    pub wield: BTreeMap<KitJob, WieldProfile>,
}

/// **One piece of equipment.** It owns what it does (`effects`), what wears it (`wear`) and the
/// **tiers** it can be made at — how long it lasts and what the material buys sit on those.
///
/// **`PartialEq` is what lets the designer catalogue's round-trip test compare the whole item table
/// at once** rather than field by field — a hand-listed comparison goes stale the moment an item
/// gains an axis, which is the failure `equipmentConfigJson` exists to make impossible.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ItemDefinition {
    /// **What a player calls this item** — *Spears*, *Antler billet*. Required and non-blank
    /// (`validate`), and the ONE home of the item's name: every readout that names an item reads it
    /// here through [`EquipmentConfig::item_display_name`].
    ///
    /// **It used to be borrowed from the recipe book** — the display name of the first recipe that
    /// made the item — on the argument that the book was the one place a human had written the
    /// words. That premise ended the day an item got two recipes: `Spears` and `Spears (flint)` both
    /// claimed to name one item, and which one won was book order. A recipe now carries only a short
    /// `label` (*Bone*, *Flint*) that distinguishes it from its siblings, and the item owns the name
    /// they share.
    pub display_name: String,
    /// **What a player calls ONE of this item mid-sentence** - *spear*, *sled*, *set of wayfinding
    /// gear*. Lower case except where English needs a capital. Required and non-blank (`validate`).
    /// `display_name` stays the heading name; this and [`Self::plural_name`] are the counted forms
    /// a sentence uses ("Short 1 spear"), written out per item because the roster mixes singular
    /// and plural headings and has irregular plurals, so no rule can derive them.
    pub singular_name: String,
    /// **What a player calls SEVERAL of this item** - *spears*, *carpenter's benches*, *sets of
    /// wayfinding gear*. Required and non-blank; see [`Self::singular_name`] for why it is data.
    pub plural_name: String,
    /// **Every quantum this item is worn by, and what one use of each costs it.** Non-empty, and no
    /// quantum may appear twice. **Shared across tiers** — how fast a thing is used up is a property
    /// of the job, not of what it is made from; how long it survives that use is the tier's
    /// `starting_durability`.
    ///
    /// # A LIST, because an item may do more than one job
    ///
    /// It was a single [`WearConfig`], on the reasoning that one item does one job. That claim is
    /// about the *stats* an item lifts — a sled drags and a basket contains, and neither reaches the
    /// other's rate — and it survives. What it never covered is an item lifting **one** stat that
    /// two different sites read.
    ///
    /// The retired `hurdles` item was that item: worked on the beast at a slaughter
    /// ([`WearQuantum::BiomassCollected`]) *and* on the animals being gentled during a `Tame` or
    /// fenced during a `Corral` ([`WearQuantum::BuildProgress`], issue #515) — the same physical
    /// bundle, two kinds of work. **The SLED carries the shape now**, having taken the butchering
    /// quantum when the hurdles left the roster, and the **crook** beside it is on two as well
    /// (`BuildProgress` and `UpkeepWork`). With one slot the second was unbillable, and
    /// leaving it uncharged would have let a band tame every herd on the map for free, which is the
    /// whole thing *wear follows the work actually done* exists to prevent.
    ///
    /// **The alternative was a second roster item**, which would have obeyed *one item, one job*
    /// literally while splitting one physical bundle in two — and the roster is already the surface
    /// issue #519 says does not scale. The list keeps the bundle whole and generalises: a bench tool
    /// that also serves a party would want exactly this.
    ///
    /// **A charge site names its quantum and gets that entry or nothing**
    /// ([`crate::components::BandEquipment::wear_kit`]), so two items on different quanta still
    /// cannot cross-charge and an item is still never billed for work it did not do.
    pub wear: Vec<WearConfig>,
    /// **The effects every tier of this item SHARES** — the multipliers, and the *unequipped* side
    /// of a rate whose equipped side lives elsewhere. Empty on an item whose whole payload is what
    /// the material buys.
    #[serde(default)]
    pub effects: Vec<EquipmentEffect>,
    /// **The quality tiers this item can be made at, worst first.** Non-empty; `tiers[0]` is the
    /// **default tier** — what a spawn stocks, what every reference rate resolves through, and the
    /// one tier that may not be knowledge-gated.
    ///
    /// A `Vec` rather than a map because the **order is the model**: `tiers[0]` is the default, and
    /// the ages stack after it worst-first. **Which tier a bench makes is not read off this order** —
    /// it is the recipe's declared `tier` ([`crate::recipes_config::RecipeOutput::tier`]), which
    /// `validate_against` makes mandatory on any item with more than one tier.
    pub tiers: Vec<EquipmentTier>,
    /// **The ONE craft line this item is a bench tool for.** Absent on everything a party carries.
    ///
    /// A tool bounds one craft and serves **every material whose `craft` is that one** (a tanning
    /// bench works hide and leather alike) and grants nothing outside it — the shape
    /// `max_body_mass` already runs on. It is what makes a loom useless on a hide with no *"this
    /// tool does not apply"* branch: the bench asks for the tool bounding the craft of the material
    /// it is working, and a loom is not that tool.
    ///
    /// **A tool serves the BENCH, not a party**: `validate` rejects a kit that names one, and its
    /// live predicate is ownership + condition rather than a kit mask.
    #[serde(default)]
    pub bounds_craft: Option<String>,
    /// **How many workers one unit of this item takes to use.** A spear is `1` — one worker holds
    /// one spear, so ten hunters need ten spears and a party holding five sends five of them out
    /// bare-handed.
    ///
    /// **This is the item's OWN fact and may not be inferred from what it does.** The crew and the
    /// scope are independent axes: a four-worker net still raises carry *per worker crewing it*.
    /// Every effect shipped today is per-assigned-worker, which is why no scope field rides beside
    /// this one yet — a per-unit-scoped effect is the first thing to add the axis for, and adding it
    /// before an item wants it would be a dead axis.
    ///
    /// **A unit needs its FULL crew or it is not used** ([`EquipmentConfig::coverage`]): ten workers
    /// and three four-worker nets crew two nets with eight people and leave two unequipped, never a
    /// third of a net.
    ///
    /// Defaults to `1` so the shipped roster — every item of which is held by one person — says
    /// nothing, and `validate` rejects a zero.
    #[serde(default = "one_worker")]
    pub workers_per_unit: u32,
    /// **WHO MAY WIELD THIS ITEM AS A WEAPON, and what it is worth in their hands** — keyed by
    /// wielder ([`KitJob::WIELDERS`]: `warrior`, `militia`). **Absent = the item is no weapon in a
    /// battle**; an item is wieldable by exactly the wielders it lists, so a weapon added later
    /// declares its own and nothing in code names one. A battle's muster picks each fighter's weapon
    /// by these numbers ([`EquipmentConfig::weapons_for`]).
    #[serde(default)]
    pub wield: BTreeMap<KitJob, WieldProfile>,
    /// **The pace of whoever carries this item**, in hexes a turn on open ground. Absent on gear
    /// that does not change how fast its holder goes. A party goes at its slowest member's pace
    /// (`crate::movement::group_pace`).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pace: Option<f32>,
}

/// The `workers_per_unit` default — see [`ItemDefinition::workers_per_unit`]. A free function
/// because `serde(default = …)` names a path, not a literal.
fn one_worker() -> u32 {
    1
}

impl ItemDefinition {
    /// **Does this item contribute a stat that bears on a kill at the source?** - read off the
    /// item's own effects and every tier's ([`EquipmentStat::bears_on_a_kill`]), never an item id.
    /// A spear's attack does; a sled's haul carry (and its extraction `deposit_take`) does not, so
    /// it changes only what is hauled away.
    pub fn bears_on_a_kill(&self) -> bool {
        self.effects
            .iter()
            .chain(self.tiers.iter().flat_map(|tier| tier.effects.iter()))
            .any(|effect| effect.stat.bears_on_a_kill())
    }

    /// **What this item pays for one use of `quantum`**, or `None` if that quantum does not wear it
    /// at all.
    ///
    /// **`None` is the whole cross-charging guarantee**, and it is why every charge site names its
    /// quantum rather than handing over an amount: a hunt landing blows finds no entry on the
    /// baskets, so a gather kit cannot be blunted by a fight it was not in.
    pub fn wear_for(&self, quantum: WearQuantum) -> Option<&WearConfig> {
        self.wear.iter().find(|wear| wear.per == quantum)
    }

    /// **Is this item worn by `quantum` at all?** The predicate
    /// [`crate::components::BandEquipment::wear_kit`] filters its charge on.
    pub fn wears_on(&self, quantum: WearQuantum) -> bool {
        self.wear_for(quantum).is_some()
    }

    /// **The entry a LIFE READOUT quotes — the first, and the order is the model.**
    ///
    /// A fuel gauge reads in one unit ([`WearQuantum::noun`]), so an item worn by several quanta has
    /// to pick one: `≈12 builds` and `≈2500 biomass butchered` are the same condition counted two
    /// ways, and stating both would need the readout to know the usage mix it is precisely there to
    /// let the player choose. So the item DECLARES its headline by writing that quantum first, the
    /// same way `tiers[0]` declares the default tier.
    ///
    /// **The gauge is therefore accurate under one usage assumption, not unconditionally** — a band
    /// splitting its handling gear between a pen and a `Tame` runs out sooner than the pen-only
    /// count says. That is the same limit every rate-to-range conversion has, and the alternative —
    /// a per-quantum row — is a wire and readout change this slice deliberately does not make.
    ///
    /// `validate` guarantees the list is non-empty, so there is always an answer.
    pub fn headline_wear(&self) -> &WearConfig {
        self.wear
            .first()
            .expect("validate guarantees every item declares at least one wear quantum")
    }

    /// **The tier a spawn stocks and every reference rate resolves through** — the first, which
    /// `validate` guarantees exists and requires no knowledge.
    pub fn default_tier(&self) -> &EquipmentTier {
        self.tiers
            .first()
            .expect("validate guarantees every item declares at least one tier")
    }

    /// **Every `build_work` this item declares that serves this build**, across its shared effects
    /// and every tier — the declaration query [`EquipmentConfig::pool_toe`] builds a site's tool
    /// requirement from.
    ///
    /// ⛔ **IT SCANS EVERY TIER, NOT THE SERVING BATCH'S.** *Which* builds a tool is for is a
    /// property of the roster; *how worn this band's are* is a property of the ledger. Asking the
    /// ledger here would make a pool's requirement disappear the moment its last unit wore out —
    /// which is precisely the turn it needs to be asking for one.
    pub fn build_work_serving<'a>(
        &'a self,
        branch: BranchId,
        rung: Option<&'a str>,
    ) -> impl Iterator<Item = f32> + 'a {
        self.effects
            .iter()
            .chain(self.tiers.iter().flat_map(|tier| tier.effects.iter()))
            .filter(move |effect| {
                effect.stat == EquipmentStat::BuildWork && effect.serves_build(branch, rung)
            })
            .map(|effect| effect.tier.value())
    }

    /// **Is this item one of the tools this build wants?** — [`Self::build_work_serving`] as a
    /// predicate.
    pub fn declares_build_work_serving(&self, branch: BranchId, rung: Option<&str>) -> bool {
        self.build_work_serving(branch, rung).next().is_some()
    }

    /// **Does this item lift a deposit take on this branch — on `rung`, or on ANY rung of the branch
    /// when `rung` is `None`?** The roster question [`EquipmentConfig::deposit_kits_for`] derives a
    /// working's offered kits from (`None`) and [`EquipmentConfig::deposit_kit_for`] its default
    /// (`Some(rung)`), scanned across the item's shared effects and **every tier**
    /// ([`Self::build_work_serving`]'s reason: which work a tool is for is a property of the roster,
    /// not of how worn one band's is).
    ///
    /// ⛔ **`None` is "anywhere on the branch", not [`EquipmentEffect::serves_build`]'s
    /// "unqualified caller"** — that predicate refuses a rung-bound tool where no rung was named,
    /// which is right for pricing a take and wrong for asking which kit a branch's workings want.
    pub fn declares_deposit_take_on(&self, branch: BranchId, rung: Option<&str>) -> bool {
        self.effects
            .iter()
            .chain(self.tiers.iter().flat_map(|tier| tier.effects.iter()))
            .filter(|effect| {
                effect.stat == EquipmentStat::DepositTake && effect.branch == Some(branch)
            })
            .any(|effect| rung.is_none_or(|asked| effect.serves_build(branch, Some(asked))))
    }

    /// The tier with this id, or `None`.
    pub fn tier(&self, id: &str) -> Option<&EquipmentTier> {
        self.tiers.iter().find(|tier| tier.id == id)
    }

    /// **The tier this item is made at, or the default** — a batch naming a tier the config has
    /// since dropped falls back rather than vanishing, the same reading `has_condition` gives an
    /// item the table no longer carries.
    pub fn tier_or_default(&self, id: &str) -> &EquipmentTier {
        self.tier(id).unwrap_or_else(|| self.default_tier())
    }

    /// **The last tier in file order whose gate `known` satisfies** — the default tier requires
    /// nothing, so there is always an answer.
    ///
    /// **It answers only for a SINGLE-TIER item**: every recipe making a multi-tier item must declare
    /// its `tier`, so no multi-tier item reaches this fallback, and a single-tier item's only tier is
    /// `tiers[0]`, which may not carry a gate. On shipped config it therefore always returns the
    /// default tier, and nothing escalates to a knowledge-gated tier through it.
    pub fn craftable_tier(&self, known: impl Fn(&str) -> bool) -> &EquipmentTier {
        self.tiers
            .iter()
            .rev()
            .find(|tier| tier.requires_knowledge.as_deref().is_none_or(&known))
            .unwrap_or_else(|| self.default_tier())
    }

    /// **What one TIER of this item declares for a craft stat** — the tier's own entry if it has
    /// one, else the item's shared one, resolved the same way [`LiveItem::effect_entry`] does minus
    /// the grade layer.
    ///
    /// It exists for the caller that has **no serving batch to resolve against**: a readout about a
    /// bench tool the band does not own yet cannot ask what its live unit says, and quoting a
    /// different tool's number — or the top of the quality ladder — would advertise a ceiling this
    /// one does not reach.
    pub fn tier_craft_stat(&self, tier: &EquipmentTier, stat: EquipmentStat) -> Option<f32> {
        let find = |effects: &[EquipmentEffect]| {
            effects
                .iter()
                .find(|effect| effect.stat == stat)
                .map(|effect| effect.tier)
        };
        match find(&tier.effects).or_else(|| find(&self.effects)) {
            Some(EffectTier::Equipped(value)) => Some(value),
            _ => None,
        }
    }

    /// The craft line this item is a bench tool for, or `None` for ordinary party gear.
    pub fn bounds_craft(&self) -> Option<&str> {
        self.bounds_craft.as_deref()
    }

    /// Every effect this item can declare anywhere — its shared list plus every tier's. For
    /// `validate` and for the whole-table searches, neither of which has a batch to resolve against.
    fn every_effect(&self) -> impl Iterator<Item = &EquipmentEffect> {
        self.effects
            .iter()
            .chain(self.tiers.iter().flat_map(|tier| tier.effects.iter()))
    }

    /// The **shared** tier this item declares for `stat` — the unequipped side of a rate whose
    /// equipped side lives elsewhere. Tier-declared stats are not here; see [`LiveItem::effect`].
    fn shared_effect(&self, stat: EquipmentStat) -> Option<EffectTier> {
        self.effects
            .iter()
            .find(|effect| effect.stat == stat)
            .map(|effect| effect.tier)
    }
}

/// **What one live unit of an item grants** — the item's shared effects with the serving batch's
/// **tier** and **grade** layered over them, in that order.
///
/// **Three layers, one answer per stat, and the precedence is the specificity.** The item states
/// what is true of every one of these ever made; the tier states what the material bought; the grade
/// states what *this batch's* craft came out at. A grade may only declare a stat its tiers declare
/// (`validate_against`), so a grade always **replaces** a number rather than adding one.
#[derive(Debug, Clone, Copy)]
pub struct LiveItem<'a> {
    /// The item's own definition — its wear quantum, its shared effects.
    pub item: &'a ItemDefinition,
    /// The tier the serving batch was made at.
    pub tier: &'a EquipmentTier,
    /// The absolutes the serving batch's craft grade declares. **A start-stocked batch carries the
    /// anchor grade's NAME with an empty payload**
    /// ([`crate::components::BandEquipment::start_stocked_owned`]), which resolves here exactly as
    /// `None` does — its stats come from the tier, and that is what keeps the shipped opening
    /// unchanged by the stamp.
    pub grade: Option<&'a [EquipmentEffect]>,
}

impl<'a> LiveItem<'a> {
    /// **The one effect entry that answers for `stat`** — the grade's if it declares one, else the
    /// tier's, else the item's shared one. `validate` rejects a stat declared twice within a layer,
    /// so each layer has at most one entry to find.
    pub fn effect_entry(&self, stat: EquipmentStat) -> Option<&'a EquipmentEffect> {
        let find =
            |effects: &'a [EquipmentEffect]| effects.iter().find(|effect| effect.stat == stat);
        self.grade
            .and_then(find)
            .or_else(|| find(&self.tier.effects))
            .or_else(|| find(&self.item.effects))
    }

    /// The tier `stat` takes for this unit, or `None` if nothing in the three layers touches it.
    pub fn effect(&self, stat: EquipmentStat) -> Option<EffectTier> {
        self.effect_entry(stat).map(|effect| effect.tier)
    }

    /// **EVERY [`EquipmentStat::BuildWork`] ENTRY IN THE WINNING LAYER** — the layer rule of
    /// [`Self::effect_entry`] (grade beats tier beats item) with *all* of that layer's matches
    /// returned instead of the first.
    ///
    /// ⛔ **IT EXISTS BECAUSE `build_work` IS THE ONE STAT WITH A BOUND FINE ENOUGH TO MAKE A SECOND
    /// ENTRY MEAN SOMETHING.** Every other stat resolves to a single value per unit, so a second
    /// declaration would be a silently dead line — which is exactly what
    /// `EquipmentConfig::validate_effect_layer` still rejects for them. A build tool carries
    /// [`EquipmentEffect::branch`] and [`EquipmentEffect::rung`], and two entries naming **different
    /// rungs** are two different jobs the same physical tool does: `stone_dressing` is the maul and
    /// wedges a `route:paved_road` is dressed with **and** the maul and wedges a working face is
    /// split with (`docs/plan_extraction.md` §6 — *a pick is a pick*). Reading only the first would
    /// have made widening a binding impossible and forced a second item that was the same three
    /// tools under another name.
    ///
    /// **The bounds still do the excluding**, so this changes nothing for an item declaring one
    /// entry: every consumer filters on [`EquipmentEffect::serves_build`], and an effect outside its
    /// bound contributes exactly [`NO_BUILD_GEAR`].
    pub fn build_work_entries(&self) -> impl Iterator<Item = &'a EquipmentEffect> {
        self.scoped_entries(EquipmentStat::BuildWork)
    }

    /// **EVERY ENTRY FOR ONE [`EquipmentStat::is_rung_scoped`] STAT IN THE WINNING LAYER** —
    /// [`Self::build_work_entries`] generalised over the two rung-scoped stats, because
    /// [`EquipmentStat::DepositTake`] carries the same `branch`/`rung` bound and the same reason a
    /// second entry means something: the axe serves `forestry:felling` **and**
    /// `forestry:coppice`, two rungs one physical tool works.
    pub fn scoped_entries(&self, stat: EquipmentStat) -> impl Iterator<Item = &'a EquipmentEffect> {
        let layer = [
            self.grade.unwrap_or(&[]),
            &self.tier.effects,
            &self.item.effects,
        ]
        .into_iter()
        .find(|effects| effects.iter().any(|effect| effect.stat == stat))
        .unwrap_or(&[]);
        layer.iter().filter(move |effect| effect.stat == stat)
    }

    /// **The equipped value this unit declares for a craft stat.** `None` when it says nothing
    /// about it — *present effects apply, absent ones do not*, the same "only declared values
    /// participate" clause [`KitChoice::best_declared`] runs on. A speed-only tool therefore leaves
    /// the ceiling and the efficiency exactly where the bare hand had them.
    pub fn craft_stat(&self, stat: EquipmentStat) -> Option<f32> {
        match self.effect(stat) {
            Some(EffectTier::Equipped(value)) => Some(value),
            _ => None,
        }
    }
}

// **The retired per-item blocks.** `HuntingKitConfig` / `SledKitConfig` / `BasketKitConfig` each
// held one hand-named field (`equipped_attack`, `unequipped_per_worker_biomass_capacity`, …), which
// is why no item could ever touch two stats — the *shape* said one item, one number, not an
// oversight. [`ItemDefinition`] replaces all three, and `KitComponent` — whose three variants *were*
// the JSON block keys — is replaced by the item id, resolved against the table.
//
// **That trade loses a parse-time guarantee and validate must pay it back.** A `uses` entry naming a
// component that had no block used to fail to *deserialize*, for free, because the enum could not
// represent it. An item id is a string, so nothing stops the file naming `spearz`; the check moved
// to [`EquipmentConfig::validate`] (`UnknownItem`), which every load path runs.

/// **A job a kit may be sent out on** — the four labor roles that resolve a tier off the TOE.
///
/// **The two band-wide roles are here now, and that is this slice's whole shape change.** They used
/// to be absent on the grounds that they consumed no component: `LaborTarget::kit_job` answered
/// `None` for Scout and Warrior, so `LaborAssignment.kitId` published `""` and neither role had a
/// tier to step down from. Both have live consumers — scouts post forward-observer vantages in
/// `calculate_visibility`, warriors are the band's defending contingent in
/// `advance_predator_raids` — so "consumes no component" was a statement about the roster, not about
/// the sim, and it stopped being true the moment the roster carried gear for them.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum KitJob {
    Hunt,
    Forage,
    Scout,
    Warrior,
    /// **The camp's militia** — the workers a battle calls up to defend the camp. Not a labor row
    /// (nobody is assigned to it): it is the *wielder* an item's [`ItemDefinition::wield`] block
    /// names beside [`KitJob::Warrior`], so what a weapon is worth in a militiaman's hands is the
    /// weapon's own config rather than a number in battle code. Its default kit is the empty `none`.
    Militia,
    /// **The plant web's keeping** — the job name the roster's plant keeping kits list (`tillage`).
    /// Its band-level role retired with `docs/plan_site_crews.md`: a patch's own crew keeps it and
    /// its keeping tools follow from the patch's rung, so this survives as roster vocabulary.
    Agriculture,
    /// **The animal web's keeping** — the twin of [`KitJob::Agriculture`] (`hurdling`), retired
    /// as a band-level role for the same reason.
    Husbandry,
    /// **THE BAND'S BUILDERS** — the `builders` role's job (`docs/plan_standing_upkeep.md` §2.5).
    ///
    /// ⛔ **A kit that declares [`EquipmentStat::BuildWork`] must name this job**, or the pool it is
    /// meant to equip cannot be sent out with it. The build's gear offset used to ride the *source
    /// row's* kit — a `Corral` was priced off the hunt row's husbandry gear — because the builders
    /// stood on the tile. They stand on their own row now, so the offset is read off that row like
    /// every other role's, and a kit carrying a build tool that does not list `builders` silently
    /// offsets nothing.
    ///
    /// **One job for both webs**, matching the role: a build is a job rather than a standing charge,
    /// and the queue already says which web is being worked.
    Builders,
    /// **THE BAND'S ROAD KEEPERS** — the `roadwork` role's job, the route branch's twin of
    /// [`KitJob::Agriculture`] and [`KitJob::Husbandry`] (`docs/plan_standing_upkeep.md` §4.13).
    ///
    /// **There is deliberately no BUILD job beside it**, where the two food webs share
    /// [`KitJob::Builders`]: a route's build is paid by **traffic**, not by a crew, so there is no
    /// pool for a build tool to equip and no worker to carry one. The keeping is the only route work
    /// hands actually do.
    ///
    /// **The shipped roster declares no road gear, so `default_kits.roadwork` is the empty `none`
    /// kit** — the same opening the two keeping roles have. The day a barrow or a paving maul
    /// declares a stat, this job is what it names.
    Roadwork,
    /// **A RANGING PARTY'S SELF-RELIANCE** — the job a *provisioned* detached party
    /// ([`crate::components::ExpeditionMission::Scout`] and `Trade`) is outfitted for, and the one
    /// job that covers **both** ways such a party feeds itself: it gathers off the stands it passes
    /// and it takes the game it meets. That is why it is its own job rather than the two it borrows
    /// seams from — gear covers *people*, and a party far from home is one crew doing both.
    Expedition,
    /// **THE CREW ON A DEPOSIT** — the `extract` row's job, and the two extraction branches' only
    /// one (`docs/plan_extraction.md` §6).
    ///
    /// **One job for BOTH branches**, matching the row: what the crew is doing is taking a material
    /// out of the ground, and which of the two skills that is, is the deposit's
    /// (`extraction_config::DepositDef::branch`).
    ///
    /// **There is deliberately no BUILD job beside it and no KEEPING job either** — the builders'
    /// pool raises a working and this branch's keeping is [`KitJob::Builders`]'s twin over on the
    /// keeping side, both of which already exist. What this job names is the *take*.
    ///
    /// **Its kits are `sledding` (sled), `woodcutting` (sled + axe) and `stonework` (sled +
    /// wedges)**. A working offers each kit whose items all serve its branch
    /// ([`EquipmentConfig::deposit_kits_for`]) and defaults to the tightest fit for the rung it holds
    /// ([`EquipmentConfig::deposit_kit_for`]) — derived rather than authored, so
    /// `default_kits.extract` is only the `none` fall-back (#663).
    ///
    /// **The kit is claimed whole, like every job's**: a `woodcutting` row holds its sleds and its
    /// axes wherever it works. Each tool's `deposit_take` applies on the rungs it names, and the
    /// crew's haul carry — the sled carrier row's lift over its coverage, the hunt's own — caps what it
    /// can carry off (`crate::extraction::CrewLift`) and is a far party's pack
    /// (`crate::work_party::material_pack`), both over the material's weight.
    ///
    /// **Its token is `extract`, not `extraction`** — the same string
    /// [`crate::components::LaborTarget::kind`] publishes for the row
    /// ([`crate::components::EXTRACT_ROLE_KEY`]), because a kit's `jobs` list and a labor role are
    /// compared in one language. The *variant* is named for the branch pair it serves.
    #[serde(rename = "extract")]
    Extraction,
    /// **The deposit branches' keeping** — the twin of [`KitJob::Agriculture`] /
    /// [`KitJob::Husbandry`]. Its band-level role retired with `docs/plan_site_crews.md`: a
    /// working's own `extract` crew keeps it, geared through the rung requirement rather than a
    /// default kit, so this survives as roster vocabulary and `default_kits.quarrywork` stays
    /// `none`.
    Quarrywork,
}

impl KitJob {
    /// Every job, for the validations and the wire — one list, so a new job cannot be validated in
    /// three places and forgotten in a fourth.
    pub const ALL: [KitJob; 12] = [
        KitJob::Hunt,
        KitJob::Forage,
        KitJob::Scout,
        KitJob::Warrior,
        KitJob::Militia,
        KitJob::Agriculture,
        KitJob::Husbandry,
        KitJob::Builders,
        KitJob::Roadwork,
        KitJob::Expedition,
        KitJob::Extraction,
        KitJob::Quarrywork,
    ];

    /// **The jobs a weapon can be wielded AS** — the only keys a [`ItemDefinition::wield`] block
    /// may carry (`validate` rejects any other). One list, so a new fighting role is added here and
    /// in the validation's reach at once.
    pub const WIELDERS: [KitJob; 2] = [KitJob::Warrior, KitJob::Militia];

    /// The wire/command token for this job — the same string `assign_labor`'s role token uses (and
    /// the same string [`crate::components::LaborTarget::kind`] answers), so a kit's `jobs` list and
    /// a labor role are compared in one language.
    pub fn as_str(self) -> &'static str {
        match self {
            KitJob::Hunt => "hunt",
            KitJob::Forage => "forage",
            KitJob::Scout => "scout",
            KitJob::Warrior => "warrior",
            KitJob::Militia => "militia",
            KitJob::Agriculture => "agriculture",
            KitJob::Husbandry => "husbandry",
            KitJob::Builders => "builders",
            KitJob::Roadwork => "roadwork",
            KitJob::Expedition => "expedition",
            // The same token `LaborTarget::kind` answers for the row — `components::EXTRACT_ROLE_KEY`.
            KitJob::Extraction => "extract",
            // The same token `LaborTarget::kind` answers for the role — `components::QUARRYWORK_ROLE_KEY`.
            KitJob::Quarrywork => "quarrywork",
        }
    }
}

/// **What a weapon is worth to one kind of wielder** — the attack it strikes with, the defence
/// it blocks with, and how it crowds. A spear is a full-strength weapon in a warrior's hands and a
/// poorer one in a militiaman's; the difference is this block, not a multiplier in code.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct WieldProfile {
    /// The wielder's `attack` with this weapon — the weight of one landed blow.
    pub attack: f32,
    /// The wielder's `defense` with this weapon ([`EquipmentStat::Defense`]).
    pub defense: f32,
    /// How many wielders of this weapon fight ONE target at full strength in close combat
    /// ([`crate::combat::CombatStats::full_strength`]). Required on every wield block.
    pub full_strength: f32,
    /// How fast a crowd of this weapon loses its worth past `full_strength`
    /// ([`crate::combat::CombatStats::crowd_falloff`]): attacker `full_strength + j` weighs
    /// `(1 - crowd_falloff)^j`. `0.0..=1.0`; a club is steep, a spear moderate. Required.
    pub crowd_falloff: f32,
}

/// One roster entry: a **named mask** over the item table.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct KitDefinition {
    /// Stable id — what a command names and what the wire carries. Unique across the roster.
    pub id: String,
    /// Player-facing label. The sim never branches on it.
    pub display_name: String,
    /// Which verbs this kit may be sent on. A kit named for a job outside this list is a **command
    /// failure**, never a silent fall back to the job's default.
    pub jobs: Vec<KitJob>,
    /// The items this kit actually puts in the party's hands, by id. **Empty is an ordinary roster
    /// entry** (the shipped `none`), not a sentinel: it grants nothing, so every predicate reads
    /// false and — because wear rides the same predicate — nothing is spent either.
    ///
    /// Validated to name real items ([`EquipmentConfigError::UnknownItem`]); the retired
    /// `KitComponent` enum got that for free at parse time and an id cannot.
    pub uses: Vec<String>,
}

/// The kit each verb reaches for when the player names none. Validated to name a real roster entry
/// whose `jobs` covers that verb, so [`EquipmentConfig::default_kit`] cannot fail after load.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DefaultKitsConfig {
    pub hunt: String,
    pub forage: String,
    pub scout: String,
    /// **The wielders' default: nothing** — the Warrior row's and the militia's alike. Neither is
    /// sent out with a kit: the weapons a fighter holds come off the camp's shelf by their
    /// [`ItemDefinition::wield`] block, so the Warrior row has no kit axis (`assign_labor` refuses
    /// one) and both wielders read this one entry.
    pub militia: String,
    /// **The plant keeping job's default kit** — the ordinary empty `none`. A site crew's keeping
    /// tools follow from its rung (`docs/plan_site_crews.md` §2.3), never from this default.
    pub agriculture: String,
    /// The animal keeper's default — see [`Self::agriculture`].
    pub husbandry: String,
    /// **The builders' default: nothing.** Each web's [`EquipmentStat::BuildWork`] item rides its
    /// own builders kit (`tillage` carries the hoes, `hurdling` the crook) — but *defaulting* the
    /// pool onto either would hand one web's build the other's offset. So the role opens bare, like
    /// the two keeping roles, and what the pool actually works with is derived per declared build from
    /// the head's own branch ([`EquipmentConfig::build_kit_for_branch`]).
    pub builders: String,
    /// **The road keepers' default: nothing.** The shipped roster declares no road gear, so the
    /// `roadwork` role opens bare like the two keeping roles above it. There is no builders-style
    /// per-branch derivation to fall back on here, because a route's build takes no crew at all.
    pub roadwork: String,
    /// **What a ranging party carries when the launch verb names no kit** — the shipped `ranging`
    /// kit, which arms both of the ways a provisioned party feeds itself. Unlike the keeping roles
    /// above, this one is NOT `none`: a party out of contact with its band that cannot gather and
    /// cannot hunt has no way at all to replace what it eats.
    pub expedition: String,
    /// **The deposit crews' default: nothing.** The shipped roster declares no *take* gear on either
    /// extraction branch, so the `extract` row opens bare like the keeping roles above it — and that
    /// is load-bearing rather than a gap: **the free floor of both branches has to be workable
    /// bare-handed** or the material economy could never start (`docs/plan_extraction.md` §4d — a
    /// felling kit wants a haft, a haft is wood, and wood comes from felling). The two quarry tools
    /// that ship declare `build_work` and land on the build crew, not here.
    pub extract: String,
    /// **The working keepers' default: nothing.** The shipped roster declares no keeping gear on
    /// either deposit branch, so the `quarrywork` role opens bare like the three keeping roles above
    /// it. The day a felling axe or a propping set declares a stat, this row is where it lands.
    pub quarrywork: String,
}

/// **What the kit is being resolved AGAINST** — the argument a mass-bounded effect is tested on.
///
/// It is an enum rather than an `Option<f32>` so the two readings cannot be confused at a call site.
/// [`Quarry::Any`] is *"nothing specific is in view — give me the best this kit can do"*, which is
/// the honest answer for a **display** surface with no target (the published kit roster, a band's own
/// `hunterAttack` row). A **take** path must never pass it: it would hand a trapping party its
/// small-game attack against a mammoth, which is precisely the bug the bound exists to prevent.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Quarry {
    /// A specific animal, by `body_mass`.
    Mass(f32),
    /// No quarry in view. Every bounded effect counts.
    Any,
}

impl Quarry {
    /// Does this quarry fall inside the effect's size bounds?
    fn within(self, effect: &EquipmentEffect) -> bool {
        match self {
            Quarry::Mass(mass) => effect.reaches(mass),
            Quarry::Any => true,
        }
    }
}

/// **One run of workers holding the SAME items** — a crew, and the thing a
/// [`crate::combat::Contingent`] is built from.
///
/// Its `kit` is the party's own [`KitChoice`] narrowed to the items *these* workers actually hold,
/// which is what lets every existing per-band resolver — `hunter_profile_against`,
/// `hunt_per_worker_biomass_capacity`, `multiplier` — answer for a crew with no new arm. **A crew is
/// not a new kind of kit**; it is the same kit with fewer things in it.
#[derive(Debug, Clone, PartialEq)]
pub struct Crew {
    /// How many of the job's workers are in this run. Fractional, because a forecast's headcounts
    /// are (`hunt_engage_workers`), and a crew that rounded would make the projection disagree with
    /// the take it is projecting.
    pub workers: f32,
    /// The party's kit, narrowed to what this run is holding.
    pub kit: KitChoice,
}

/// **How a party's gear divides its people** — the output of [`EquipmentConfig::coverage`], and the
/// one answer every consumer of an unevenly-equipped party reads.
///
/// **Ordered best-equipped first.** The crews partition the job's whole headcount, so
/// `Σ crews.workers == workers` and a party with gear for nobody is one crew holding nothing rather
/// than an empty list — a caller must never have to distinguish *"no crews"* from *"one bare crew"*.
#[derive(Debug, Clone, PartialEq)]
pub struct KitCoverage {
    crews: Vec<Crew>,
    /// The kit the party was **sent out with**, unnarrowed — what a coverage with no crews in it
    /// still has to be able to answer for. A party of nobody has no crews to average over, and
    /// every rate below it would otherwise be a division by zero; the chosen kit's own rate is the
    /// answer every one of those sites gave before coverage existed.
    kit: KitChoice,
    /// **The head count this coverage was resolved for** — the party the crews partition.
    ///
    /// Stored rather than summed back out of [`Self::crews`], because it is the **denominator**
    /// every share and every weighted rate divides by, and a published *"10 of 17"* pair whose two
    /// halves came from different arithmetic is exactly the disagreement a reader cannot see. The
    /// crews telescope to it, but a float sum of a partition is not the number that went in.
    workers: f32,
}

impl KitCoverage {
    /// The crews, best-equipped first.
    pub fn crews(&self) -> &[Crew] {
        &self.crews
    }

    /// ⛔ **THE FEWEST HANDS WHOSE CAPACITY REACHES `room`** — this coverage's crews walked
    /// best-equipped first, each hand at its crew's per-worker `rate`, and any hand past the
    /// coverage at `beyond` (a hand the band has no unit for). Fractional; a crew-independent count,
    /// because it reads the units the row holds rather than how thinly they are spread.
    ///
    /// Where nothing past the coverage takes anything (`beyond` is nothing), the hands that take
    /// something are the whole answer.
    pub fn hands_to_reach(&self, room: f32, rate: impl Fn(&KitChoice) -> f32, beyond: f32) -> f32 {
        let mut left = room.max(NO_CLAIMING_HANDS);
        let mut hands = NO_CLAIMING_HANDS;
        for crew in &self.crews {
            if left <= NO_CLAIMING_HANDS {
                return hands;
            }
            let per_hand = rate(&crew.kit);
            let capacity = crew.workers * per_hand;
            if capacity >= left {
                return hands + hands_to_reach(left, per_hand);
            }
            left -= capacity;
            hands += crew.workers;
        }
        if left <= NO_CLAIMING_HANDS || beyond <= NO_CLAIMING_HANDS {
            return hands;
        }
        hands + hands_to_reach(left, beyond)
    }

    /// **The head count this coverage divides** — `0` for a job nobody is staffed on.
    ///
    /// The one authority for the denominator: [`Self::workers_holding`] over this is the whole
    /// *"10 of 17 armed"* sentence, and `Σ crews().workers` is the same number by construction.
    pub fn workers(&self) -> f32 {
        self.workers
    }

    /// The kit the party was sent out with, before any crew narrowed it.
    pub fn kit(&self) -> &KitChoice {
        &self.kit
    }

    /// **A per-worker rate for an unevenly-equipped party** — `Σ share × rate(crew's kit)`.
    ///
    /// Every consumer of a per-worker rate multiplies it by the head count, so the weighted mean is
    /// exactly the party's total divided by its people: five sledded hunters and five sledless
    /// haul `5 × 40 + 5 × 12`, quoted as a rate of `26`. **One scalar rather than a per-crew haul**
    /// because the take paths bound biomass against `workers × rate` and the inversions
    /// (`hunt_haul_workers`) invert that same product — a per-crew carry would need both to grow a
    /// crew loop for an answer identical to this one.
    ///
    /// A party with **no crews** (nobody assigned) answers at the chosen kit's own rate, which is
    /// what every one of these sites answered before coverage existed and keeps the inversions from
    /// dividing by zero.
    pub fn weighted_rate(&self, rate: impl Fn(&KitChoice) -> f32) -> f32 {
        // **The stored head count, not a sum of the crews** — one authority for the denominator
        // ([`Self::workers`]). `<=` rather than `!(> 0)` so a NaN takes the fallback too: a rate
        // divided by one would poison every consumer downstream.
        let total = self.workers;
        if !total.is_finite() || total <= 0.0 {
            return rate(&self.kit);
        }
        self.crews
            .iter()
            .map(|crew| (crew.workers / total) * rate(&crew.kit))
            .sum()
    }

    /// **Is every worker holding the same thing?** True for a party fully equipped *and* for one
    /// fully bare — both are one crew, and neither needs a mixed-force readout.
    pub fn is_uniform(&self) -> bool {
        self.crews.len() <= 1
    }

    /// Workers holding `item`, summed across crews — what a *"10 of 16 armed"* readout counts.
    pub fn workers_holding(&self, item: &str) -> f32 {
        self.crews
            .iter()
            .filter(|crew| crew.kit.uses().any(|used| used == item))
            .map(|crew| crew.workers)
            .sum()
    }

    /// **Workers on this row holding a COMPLETE kit** — the `min` over the kit's items of
    /// [`Self::workers_holding`], and what `LaborAssignment.kitWorkersHolding` publishes.
    ///
    /// **The `min` is what makes it OUTFITS rather than a per-axis count.** Three spears and no sled
    /// field zero stalking kits, not three — the crews are prefixes of the same party, so the people
    /// holding everything are exactly the shortest item's run.
    ///
    /// **A kit with NO ITEMS answers the whole head count**, because there is nothing to be short
    /// of: `none` (and any row naming it) is fully outfitted by definition, and a `0` there would
    /// read as *everybody short*.
    pub fn workers_holding_whole_kit(&self) -> f32 {
        self.kit
            .uses()
            .map(|item| self.workers_holding(item))
            .fold(self.workers, f32::min)
    }
}

/// **A working's default kit is derived only when exactly one kit holds the tightest fit for its
/// held rung** — [`EquipmentConfig::deposit_kit_for`].
const ONE_SERVING_KIT: usize = 1;

/// **ONE EXTRACT ROW'S TAKE GEAR, RESOLVED** — [`EquipmentConfig::deposit_gear`]'s answer.
#[derive(Debug, Clone, PartialEq)]
pub struct DepositGear {
    /// **The extra units the row's equipped workers take this turn**, summed over the crew — the
    /// `gear_take` term [`crate::extraction::deposit_take`] adds to the bare
    /// `workers × yield_per_worker_turn`. [`NO_DEPOSIT_GEAR`] for a bare row.
    pub take: f32,
    /// **How many of the row's workers hold a tool that serves this rung** — the head count the
    /// gear's share of the take is attributed to ([`crate::extraction::deposit_geared_units`]).
    pub equipped_workers: f32,
    /// **The row's kit narrowed to the items that served this rung** — what
    /// [`WearQuantum::DepositTaken`] is charged against, so an axe carried to a quarry is not worn.
    pub wear_kit: KitChoice,
}

/// **ONE ROW'S CLAIM ON THE BAND'S TAKE GEAR** — the row's resolved kit, the hands on it that claim
/// the kit, and its player-set `Priority`, which is the order the band's items are settled in
/// ([`BandItemBudget`]). `source` names the row it came from, or `None` for a crew nobody has
/// committed yet ([`BandItemBudget::with_prospective_row`]).
///
/// `claim` is **not the head count**: it is the take hands that would take something with the kit
/// ([`crate::take_claims::take_kit_claim`], `docs/plan_site_crews.md` §2.3).
#[derive(Debug, Clone)]
pub struct KittedRow {
    pub kit: KitChoice,
    pub claim: f32,
    pub priority: crate::components::SourcePriority,
    pub source: Option<crate::components::LaborTarget>,
}

/// ⛔ **WHAT ONE BAND'S TAKE GEAR IS ASKED FOR, AND WHO GETS IT** — the per-item settlement every
/// take and role row's share of the ledger is struck from ([`EquipmentConfig::coverage_from_units`]).
///
/// # It is per ITEM because two kits can name the same thing
///
/// `big_game` and `trapping` both carry the sled, so a kit-id grouping would sled a full crew on
/// each of two rows off one stock. The key here is the item, so anything two rows both reach for is
/// split between them however they named it.
///
/// # The split is BY PRIORITY, then whole units by largest remainder (`docs/plan_site_crews.md` §2.3)
///
/// Per item, the rows are served **High in full, then Normal, then Low** — the row's own
/// `SourcePriority`, the same mark its keeping claims and a pool's tools settle at. Inside a tier the
/// stock cannot cover, the tier's whole units are apportioned **by largest remainder on the rows'
/// claims** (each row's quota is `units × its need ÷ the tier's need`, floored, and the units left go
/// to the largest remainders, ties to the earlier row). A row's need is `claim ÷ workers_per_unit`.
///
/// ⛔ **THE CLAIM IS NOT THE HEAD COUNT.** It is the take hands that would take something with the
/// kit — planned as if equipped, capped at the row's take hands ([`KittedRow::claim`]). A hand a site
/// does not need claims nothing and works bare, so raising a crew past its site's yield cannot pull
/// a kit off a row that needs it. So a
/// High boar hunt of 4 and a Normal sheep hunt of 2 over five stalking kits reads **4 of 4** and **1
/// of 2**, where the head-count split this replaced gave the boar 3.3 and the sheep 1.7.
///
/// **A band that is not short is unchanged**: every tier is covered, so every row takes its whole
/// need and coverage clamps it against the people on the row, exactly as before.
///
/// # An item NOTHING asks for is not rationed
///
/// A caller asking about an item no row carries — a **detached party** reading its own ledger — gets
/// the band's whole live stock, what the ledger-wide [`EquipmentConfig::coverage`] gave it.
///
/// ⛔ **The standing pools are not in this budget** ([`crate::components::LaborTarget::is_standing_pool`]):
/// their tools, and each site crew's keeping tools, are settled band-wide in
/// `systems::labor::settle_pool_tools`, and what they were issued is reserved off the stock here
/// first ([`Self::reserving`]). Re-adding them would ration one stock twice.
#[derive(Debug, Clone, Default)]
pub struct BandItemBudget {
    /// Every claiming row, in the band's row order (a prospective row last) — the order a tie in a
    /// tier breaks to.
    rows: Vec<KittedRow>,
    /// **Units the standing pools and the site keeping were already ISSUED this turn**, per item —
    /// taken off the live stock before any row is served ([`Self::reserving`]).
    reserved: Vec<(Arc<str>, f32)>,
}

/// The band holds none of it (or holds none in serving condition).
const NO_UNITS_IN_HAND: f32 = 0.0;

/// No units settled on this row.
const NO_UNITS_SETTLED: f32 = 0.0;

impl BandItemBudget {
    /// Build the budget from the band's rows — each row's **resolved** kit, head count and rank, in
    /// the band's row order.
    pub fn of_rows(rows: impl IntoIterator<Item = KittedRow>) -> Self {
        Self {
            rows: rows.into_iter().collect(),
            reserved: Vec::new(),
        }
    }

    /// **ONE UNIT ARMS ONE PERSON PER TURN, ACROSS BOTH ACCOUNTS** — take the units the standing
    /// pools and the site keeping were issued off the stock this budget divides.
    ///
    /// The pools settle **first** (`systems::labor::plan_pool_tools` runs above every take row in
    /// `advance_labor_allocation`), so the take rows are rationed out of what the settlement left.
    /// Without it an item carried both in a take kit and in a pool's rung requirement — the `axe`,
    /// on the `woodcutting` kit and on `forestry`'s `build_work` — armed a feller and a keeper off the
    /// same unit.
    ///
    /// `issued` is in units per item (`PoolToeLine::filled`); a repeated id is summed.
    pub fn reserving<'a>(mut self, issued: impl IntoIterator<Item = (&'a str, f32)>) -> Self {
        for (item, units) in issued {
            if units <= NO_UNITS_IN_HAND {
                continue;
            }
            match self.reserved.iter_mut().find(|(id, _)| id.as_ref() == item) {
                Some((_, held)) => *held += units,
                None => self.reserved.push((Arc::from(item), units)),
            }
        }
        self
    }

    /// **THE BUDGET A ROW NOBODY HAS COMMITTED YET COMPETES UNDER** — the band's *other* rows, with
    /// the crew being asked about appended last at `priority`, so a prospective crew is settled
    /// exactly as a committed one is.
    ///
    /// ⛔ **`other_rows` must EXCLUDE any row already standing on the source being asked about**
    /// ([`crate::components::LaborAllocation::rows_excluding_source`]): leaving it in would count
    /// that source's crew twice and quote a share smaller than the take will pay.
    pub fn with_prospective_row(
        other_rows: impl IntoIterator<Item = KittedRow>,
        kit: &KitChoice,
        // **The asked-about crew's claiming hands** — not its head count
        // ([`crate::take_claims::take_kit_claim`]).
        claim: f32,
        priority: crate::components::SourcePriority,
    ) -> Self {
        Self::of_rows(other_rows.into_iter().chain(std::iter::once(KittedRow {
            kit: kit.clone(),
            claim,
            priority,
            source: None,
        })))
    }

    /// The settled units of `item` for every row, in row order — the whole of the rule
    /// ([`BandItemBudget`]'s doc). A row that does not carry the item gets none.
    fn settle(
        &self,
        item: &str,
        wear: &crate::components::BandEquipment,
        config: &EquipmentConfig,
    ) -> Vec<f32> {
        self.settle_and_leave(item, wear, config).0
    }

    /// [`Self::settle`], and the whole units of `item` no claim took — what is still on the shelf.
    fn settle_and_leave(
        &self,
        item: &str,
        wear: &crate::components::BandEquipment,
        config: &EquipmentConfig,
    ) -> (Vec<f32>, f32) {
        let per_unit = config
            .item(item)
            .map_or_else(one_worker, |def| def.workers_per_unit) as f32;
        let issued = self
            .reserved
            .iter()
            .find(|(id, _)| id.as_ref() == item)
            .map_or(NO_UNITS_IN_HAND, |(_, units)| *units);
        // Whole units: a tool is carried by a person, and what the settlement reserved is whole.
        let mut left = (wear.live_units(item, config) as f32 - issued)
            .max(NO_UNITS_IN_HAND)
            .floor();
        let need: Vec<f32> = self
            .rows
            .iter()
            .map(|row| {
                if row.kit.uses.iter().any(|used| used.as_ref() == item) {
                    row.claim / per_unit
                } else {
                    NO_UNITS_SETTLED
                }
            })
            .collect();
        let mut settled = vec![NO_UNITS_SETTLED; self.rows.len()];
        for tier in crate::components::SourcePriority::SERVED_FIRST_TO_LAST {
            let members: Vec<usize> = (0..self.rows.len())
                .filter(|&index| {
                    self.rows[index].priority == tier && need[index] > NO_UNITS_SETTLED
                })
                .collect();
            let wanted: f32 = members.iter().map(|&index| need[index]).sum();
            if wanted <= NO_UNITS_SETTLED {
                continue;
            }
            if left >= wanted {
                for &index in &members {
                    settled[index] = need[index];
                }
                left -= wanted;
                continue;
            }
            // **The tier the stock cannot cover**: whole units by largest remainder on the claims.
            let quota: Vec<f32> = members
                .iter()
                .map(|&index| left * need[index] / wanted)
                .collect();
            let mut handed = NO_UNITS_SETTLED;
            for (slot, &index) in members.iter().enumerate() {
                settled[index] = quota[slot].floor();
                handed += settled[index];
            }
            let mut order: Vec<usize> = (0..members.len()).collect();
            // Largest remainder first; a stable sort keeps the earlier row ahead on a tie.
            order.sort_by(|&a, &b| {
                let (ra, rb) = (quota[a] - quota[a].floor(), quota[b] - quota[b].floor());
                rb.total_cmp(&ra)
            });
            let mut spare = left - handed;
            for slot in order {
                if spare < WHOLE_UNIT {
                    break;
                }
                settled[members[slot]] += WHOLE_UNIT;
                spare -= WHOLE_UNIT;
            }
            left = NO_UNITS_IN_HAND;
        }
        (settled, left)
    }

    /// **The units of `item` the settlement left on the shelf** — the live stock less what the pools
    /// were issued and every row was settled. An item no row claims is all on the shelf.
    pub fn unclaimed_units(
        &self,
        item: &str,
        wear: &crate::components::BandEquipment,
        config: &EquipmentConfig,
    ) -> f32 {
        let claimed = self
            .rows
            .iter()
            .any(|claim| claim.kit.uses.iter().any(|used| used.as_ref() == item));
        if claimed {
            self.settle_and_leave(item, wear, config).1
        } else {
            self.units_for_row(item, self.rows.len(), wear, config)
        }
    }

    /// ⛔ **THE COVERAGE A ROW'S CREW COULD REACH WITH** — its `take_hands` armed from the units it
    /// was settled, plus one more hand for every unit still on the shelf, armed from it
    /// (`docs/plan_site_crews.md` §4). What the row's needed crew is walked over
    /// ([`KitCoverage::hands_to_reach`]): a hand the player adds takes a spare kit if one is lying
    /// there, and works bare if not — so the count reads the band's stock, never the crew's size.
    pub fn reach_coverage_for_source(
        &self,
        source: &crate::components::LaborTarget,
        kit: &KitChoice,
        take_hands: f32,
        wear: &crate::components::BandEquipment,
        config: &EquipmentConfig,
    ) -> KitCoverage {
        let spare_hands = self.spare_hands_for_kit(kit, wear, config);
        config.coverage_from_units(
            kit,
            take_hands + spare_hands,
            wear,
            self.reach_units_for_source(source, wear, config),
        )
    }

    /// The hands the units still on the shelf would arm for `kit`.
    fn spare_hands_for_kit(
        &self,
        kit: &KitChoice,
        wear: &crate::components::BandEquipment,
        config: &EquipmentConfig,
    ) -> f32 {
        kit.uses
            .iter()
            .map(|item| {
                self.spare_units(item, wear, config)
                    * config
                        .item(item)
                        .map_or_else(one_worker, |def| def.workers_per_unit)
                        as f32
            })
            .sum()
    }

    /// **An item no row claims is all "settled" already** ([`Self::units_for_row`] answers the
    /// whole live stock), so counting it again as spare would double it. A camp-kill hunt row does
    /// not claim the sled its full kit names, which is how an item reaches this unclaimed.
    fn spare_units(
        &self,
        item: &str,
        wear: &crate::components::BandEquipment,
        config: &EquipmentConfig,
    ) -> f32 {
        if self.is_claimed(item) {
            self.unclaimed_units(item, wear, config)
        } else {
            NO_UNITS_IN_HAND
        }
    }

    /// **THE UNITS A ROW'S CREW COULD REACH WITH**, per item: what it was settled plus what is
    /// still on the shelf. The curve arms a crew of any size from this, so a hand past the settled
    /// units takes a spare kit if one is lying there and works bare if not.
    pub fn reach_units_for_source<'s>(
        &'s self,
        source: &crate::components::LaborTarget,
        wear: &'s crate::components::BandEquipment,
        config: &'s EquipmentConfig,
    ) -> impl Fn(&str) -> f32 + 's {
        let row = self.row_of(source);
        move |item| {
            self.units_for_row(item, row, wear, config) + self.spare_units(item, wear, config)
        }
    }

    /// Whether any row of the budget carries `item` in its kit.
    fn is_claimed(&self, item: &str) -> bool {
        self.rows
            .iter()
            .any(|claim| claim.kit.uses.iter().any(|used| used.as_ref() == item))
    }

    /// **One row's settled units of `item`** — `row` is its index in the budget. An item no row
    /// carries is not rationed: the whole live stock, less what the pools were issued.
    pub fn units_for_row(
        &self,
        item: &str,
        row: usize,
        wear: &crate::components::BandEquipment,
        config: &EquipmentConfig,
    ) -> f32 {
        let claimed = self
            .rows
            .iter()
            .any(|claim| claim.kit.uses.iter().any(|used| used.as_ref() == item));
        if !claimed || row >= self.rows.len() {
            let issued = self
                .reserved
                .iter()
                .find(|(id, _)| id.as_ref() == item)
                .map_or(NO_UNITS_IN_HAND, |(_, units)| *units);
            return (wear.live_units(item, config) as f32 - issued).max(NO_UNITS_IN_HAND);
        }
        self.settle(item, wear, config)[row]
    }

    /// The `units` closure [`EquipmentConfig::coverage_from_units`] takes, for the row at `row`.
    pub fn share_for_row<'a>(
        &'a self,
        row: usize,
        wear: &'a crate::components::BandEquipment,
        config: &'a EquipmentConfig,
    ) -> impl Fn(&str) -> f32 + 'a {
        move |item| self.units_for_row(item, row, wear, config)
    }

    /// **The committed row on `source`** — its index in the budget, matched by
    /// [`crate::components::LaborTarget::same_source`]. A source with no row answers past the end,
    /// which [`Self::units_for_row`] reads as unrationed.
    pub fn row_of(&self, source: &crate::components::LaborTarget) -> usize {
        self.rows
            .iter()
            .position(|row| {
                row.source
                    .as_ref()
                    .is_some_and(|own| own.same_source(source))
            })
            .unwrap_or(self.rows.len())
    }

    /// The `units` closure for the committed row on `source` ([`Self::row_of`]).
    pub fn share_for_source<'a>(
        &'a self,
        source: &crate::components::LaborTarget,
        wear: &'a crate::components::BandEquipment,
        config: &'a EquipmentConfig,
    ) -> impl Fn(&str) -> f32 + 'a {
        self.share_for_row(self.row_of(source), wear, config)
    }

    /// The `units` closure for the crew [`Self::with_prospective_row`] appended — the last row.
    pub fn share_for_prospective<'a>(
        &'a self,
        wear: &'a crate::components::BandEquipment,
        config: &'a EquipmentConfig,
    ) -> impl Fn(&str) -> f32 + 'a {
        self.share_for_row(self.rows.len().saturating_sub(1), wear, config)
    }
}

/// One unit, the quantum the in-tier apportionment hands out.
const WHOLE_UNIT: f32 = 1.0;

/// **ONE HAND, FULLY EQUIPPED** — one person holding one unit of every item a kit carries
/// ([`EquipmentConfig::one_equipped_hand`]).
pub const ONE_EQUIPPED_HAND: f32 = 1.0;

/// No hand takes anything with a kit here.
pub const NO_CLAIMING_HANDS: f32 = 0.0;

/// **THE TAKE HANDS THAT REACH `room` AT `per_equipped_hand`** — the planned take-kit claim of one
/// site (`docs/plan_site_crews.md` §2.3). Fractional, like the take it plans; a rate of nothing
/// reaches nothing.
pub fn hands_to_reach(room: f32, per_equipped_hand: f32) -> f32 {
    if per_equipped_hand > NO_CLAIMING_HANDS {
        room.max(NO_CLAIMING_HANDS) / per_equipped_hand
    } else {
        NO_CLAIMING_HANDS
    }
}

/// **ONE LINE OF A POOL'S TOE** — a tool a site's hands want, and how many hands one unit of it
/// serves ([`EquipmentConfig::pool_toe`]).
///
/// A site requires `hands ÷ workers_per_unit` units of it; a pool's TOE is that sum over its sites.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PoolTool {
    /// The `equipment.json` item id.
    pub item: Arc<str>,
    /// [`ItemDefinition::workers_per_unit`] — the divisor, carried here so a caller counting units
    /// never has to re-probe the item table row by row.
    pub workers_per_unit: u32,
}

/// **THE ROSTER ID A POOL'S DERIVED TOOLS CARRY — DELIBERATELY EMPTY.**
///
/// A pool's tools are derived per site from the rung it stands on, so the choice names **no roster
/// entry**. A synthetic id would read as a kit a player could pick and would put a string on the
/// wire no roster carries; the empty id is the honest statement that there is nothing to name.
pub const POOL_TOE_KIT_ID: &str = "";

/// **WHAT A STANDING POOL'S SITE NEEDS IN ITS HANDS** — [`EquipmentConfig::pool_toe`]'s answer, in
/// the three shapes the turn asks it in.
#[derive(Debug, Clone, PartialEq)]
pub struct PoolToe {
    kit: KitChoice,
    tools: Vec<PoolTool>,
}

impl PoolToe {
    /// **The tools as a KIT**, so the existing coverage, rate and wear seams answer for a derived
    /// requirement with no arm of their own. Its id is [`POOL_TOE_KIT_ID`].
    pub fn kit(&self) -> &KitChoice {
        &self.kit
    }

    /// One line per tool, in roster order.
    pub fn tools(&self) -> &[PoolTool] {
        &self.tools
    }
}

/// **A chosen kit, resolved once against the roster** — an id plus the set of items it stands for.
///
/// It is the **only** way anything asks "is this gear serving?": [`Self::item_live`] is
/// `kit uses the item AND the band still has condition in it`, and
/// [`crate::components::BandEquipment`]'s own condition test is crate-private so a second reading
/// cannot appear beside it. A caller that read the condition alone would silently re-arm a party
/// sent out bare.
///
/// **Resolved once, then carried.** A detached party stores its choice at launch and prices its
/// whole life from it — re-resolving against the band's current stock would silently re-arm a party
/// sent out bare the moment the band's spears were counted again.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct KitChoice {
    id: Arc<str>,
    uses: Arc<[Arc<str>]>,
}

impl KitChoice {
    /// The roster id this choice was resolved from — what the command named and what the wire carries.
    pub fn id(&self) -> &str {
        &self.id
    }

    /// The item ids this kit puts in the party's hands, whatever condition they are in.
    pub fn uses(&self) -> impl Iterator<Item = &str> {
        self.uses.iter().map(|item| item.as_ref())
    }

    /// **The same kit with only `items` in it** — one crew's share of an unevenly-equipped party
    /// ([`EquipmentConfig::coverage`]).
    ///
    /// **The id is kept.** A crew short of spears is still out on the big-game kit — that is what
    /// the player chose and what `LaborAssignment.kitId` publishes — and minting a synthetic id per
    /// crew would put strings on the wire no roster carries.
    fn restricted_to(&self, items: Vec<Arc<str>>) -> KitChoice {
        KitChoice {
            id: Arc::clone(&self.id),
            uses: Arc::from(items),
        }
    }

    /// **Is this item serving this party?** The mask, and then the band's condition — a kit that does
    /// not carry spears is bare-handed however fresh the band's are, and a kit that does still steps
    /// down when they wear out.
    pub fn item_live(
        &self,
        item: &str,
        wear: &crate::components::BandEquipment,
        config: &EquipmentConfig,
    ) -> bool {
        self.uses.iter().any(|used| used.as_ref() == item) && wear.has_condition(item, config)
    }

    /// The kit's items that are **still serving**, resolved against the batch actually in hand — the
    /// one iteration every stat resolution runs over.
    ///
    /// **A party resolves UNIFORMLY**, so one batch answers for the whole crew: the **serving**
    /// batch, which is the most-worn live one — the same batch [`crate::components::BandEquipment::wear_item`]
    /// charges, so what the party is priced at is what the party is spending. The partly-equipped
    /// party is issue #520 and is deliberately not this.
    fn live_items<'a>(
        &'a self,
        wear: &'a crate::components::BandEquipment,
        config: &'a EquipmentConfig,
    ) -> impl Iterator<Item = LiveItem<'a>> {
        self.uses
            .iter()
            .filter_map(move |item| config.live_item(item, wear))
    }

    /// **What the live unit of `item` this kit holds grants on `stat`**, at its crafted grade - `None`
    /// when the kit does not use the item, the band has no condition left in it, or the item declares
    /// no such stat. The carrier-row read: a sled's lift is its own `hunt_carry`, so a poor sled
    /// answers 30 and an excellent one 46.
    pub fn item_stat(
        &self,
        item: &str,
        stat: EquipmentStat,
        wear: &crate::components::BandEquipment,
        config: &EquipmentConfig,
    ) -> Option<f32> {
        if !self.item_live(item, wear, config) {
            return None;
        }
        config
            .live_item(item, wear)?
            .effect(stat)
            .map(|tier| tier.value())
    }

    /// **Resolve a MULTIPLIER stat across the kit — the maximum of what its live items DECLARE.**
    ///
    /// Two clauses, both load-bearing:
    ///
    /// - **Only declared values participate.** An item that says nothing about a stat contributes
    ///   nothing, rather than contributing the neutral `1.0`. Without that a sled — carry gear nobody
    ///   approaches an animal with — would drag a trapping party's `dispersion` back up to `1.0`
    ///   simply by being in the kit, and traps would never work.
    /// - **The MAXIMUM, not the minimum**, for the stats that describe *how the party hunts*. If you
    ///   are also running up and throwing spears, you are scaring the herd and you are in reach of it
    ///   however many traps you also set. This is why `spears` declares `dispersion 1.0` and
    ///   `exposure 1.0` explicitly even though both are the neutral value: the declaration is what
    ///   makes a hypothetical spears-and-traps kit resolve to *loud and exposed* instead of
    ///   inheriting the trap's stand-off for free.
    ///
    /// Neutral when nothing declares it, so a kit of pure carry gear leaves the shipped fight alone.
    pub fn best_declared(
        &self,
        stat: EquipmentStat,
        wear: &crate::components::BandEquipment,
        config: &EquipmentConfig,
    ) -> f32 {
        let neutral = stat
            .neutral()
            .expect("best_declared() is for the stats that HAVE a neutral");
        self.live_items(wear, config)
            .filter_map(|item| item.effect(stat))
            .map(EffectTier::value)
            .fold(None::<f32>, |best, value| {
                Some(best.map_or(value, |best| best.max(value)))
            })
            .unwrap_or(neutral)
    }

    /// **The best [`EquipmentStat::BuildWork`] this kit's live items declare FOR THIS BUILD**, and
    /// the branch it was found on — `None` when nothing live in the kit serves builds there.
    ///
    /// [`Self::best_declared`]'s two clauses hold unchanged: only declared values participate, and
    /// the maximum wins because a worker uses the better tool rather than both at once. The
    /// branch-and-rung filter is what stops a kit carrying a hoe *and* a crook from delivering
    /// `0.5 + 0.5` per worker on a plant build — and it is a **filter**, not a second maximum, so the
    /// two tools never meet.
    ///
    /// `rung` is the rung being worked, threaded from the turn ([`EquipmentEffect::serves_build`]).
    fn best_build_work(
        &self,
        wear: &crate::components::BandEquipment,
        config: &EquipmentConfig,
        branch: BranchId,
        rung: Option<&str>,
    ) -> Option<(f32, BranchId)> {
        self.best_scoped(EquipmentStat::BuildWork, wear, config, branch, rung)
            .map(|worth| (worth, branch))
    }

    /// **The best value this kit's live items declare for a rung-scoped stat, ON THIS RUNG** —
    /// [`Self::best_build_work`]'s fold, over either [`EquipmentStat::is_rung_scoped`] stat. `None`
    /// when nothing live in the kit serves the pair.
    fn best_scoped(
        &self,
        stat: EquipmentStat,
        wear: &crate::components::BandEquipment,
        config: &EquipmentConfig,
        branch: BranchId,
        rung: Option<&str>,
    ) -> Option<f32> {
        self.live_items(wear, config)
            .flat_map(|item| item.scoped_entries(stat))
            .filter(|effect| effect.serves_build(branch, rung))
            .map(|effect| effect.tier.value())
            .fold(None::<f32>, |best, value| {
                Some(best.map_or(value, |best| best.max(value)))
            })
    }

    /// **Is any live item in this kit declaring an EQUIPPED tier for `stat`?** — the predicate the
    /// two-tier stats resolve on. `attack` reads it directly; the carries read its inverse, because
    /// they declare the *unequipped* side (see [`EquipmentStat`]).
    fn declares_equipped(
        &self,
        stat: EquipmentStat,
        wear: &crate::components::BandEquipment,
        config: &EquipmentConfig,
        quarry: Quarry,
    ) -> Option<f32> {
        self.live_items(wear, config)
            .filter_map(|item| {
                item.effect_entry(stat)
                    .filter(|effect| quarry.within(effect))
                    .and_then(|effect| match effect.tier {
                        EffectTier::Equipped(value) => Some(value),
                        EffectTier::Unequipped(_) => None,
                    })
            })
            .fold(None::<f32>, |best, value| {
                Some(best.map_or(value, |best| best.max(value)))
            })
    }

    /// **Is a live item in this kit supplying `stat` at all?** — the predicate the two-sided rates
    /// resolve on, whichever side the item happens to declare.
    fn supplies(
        &self,
        stat: EquipmentStat,
        wear: &crate::components::BandEquipment,
        config: &EquipmentConfig,
    ) -> bool {
        self.live_items(wear, config)
            .any(|item| item.effect(stat).is_some())
    }

    /// **The tier a live item in this kit declares for `stat`** — the best of them, so a kit
    /// carrying two things that both lift a rate is priced at the better one. `None` when nothing
    /// live touches the stat at all, which is the *"only declared values participate"* clause again.
    fn declared_by_live_item(
        &self,
        stat: EquipmentStat,
        wear: &crate::components::BandEquipment,
        config: &EquipmentConfig,
    ) -> Option<EffectTier> {
        self.live_items(wear, config)
            .filter_map(|item| item.effect(stat))
            .fold(None::<EffectTier>, |best, tier| match best {
                Some(best) if best.value() >= tier.value() => Some(best),
                _ => Some(tier),
            })
    }
}

/// Why a named kit cannot be sent on a verb. Both readings are **command failures with a reason** —
/// a bad selection must never quietly become the default, because the whole point of naming a kit is
/// that the player is comparing tiers.
#[derive(Debug, Clone, PartialEq, Eq, Error)]
pub enum KitSelectionError {
    #[error("unknown kit '{id}' — the roster offers {available}")]
    Unknown { id: String, available: String },
    #[error("the {display_name} cannot be sent on a {job} — it is a {jobs} kit")]
    WrongJob {
        display_name: String,
        job: &'static str,
        jobs: String,
    },
}

/// Root TOE configuration: one block per shipped **component**, plus the **roster** of named kits
/// that mask over them. **One kit, one job** — nothing here composes two roles onto one block, which
/// is what makes the cross-checks in this module's tests (baskets do not touch the hunt; the sled
/// does not touch foraging) statements about the *type*, not about a convention someone has to
/// remember.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EquipmentConfig {
    /// **Every piece of equipment, by id.** A `BTreeMap` rather than a `HashMap` so `items()` has a
    /// stable order — the wire's item list and any refusal message that enumerates ids must not
    /// reshuffle between runs.
    pub items: std::collections::BTreeMap<String, ItemDefinition>,
    /// The named kits a party may be sent out with. See [`KitDefinition`].
    pub kits: Vec<KitDefinition>,
    /// What each verb reaches for when the player names none.
    pub default_kits: DefaultKitsConfig,
    /// **How decisively a kit must beat the hunt job's default before it replaces it on a quarry** —
    /// the one lever on [`crate::fauna::quarry_default_hunt_kit`], as a *fraction* of the default's
    /// own score.
    ///
    /// A near-tie keeps [`DefaultKitsConfig::hunt`], because a published default that flips on a
    /// trivial retune moves under the player for reasons they cannot see. `0.25` ships; the shipped
    /// roster's closest genuine win is the Silt Catfish's `1.67×`, so nothing is near the line.
    ///
    /// **Required, like every other key in this file** — no `serde` default. `Default::default()`'s
    /// `0.0` would read as *"any win at all, however small, republishes the default"*, which is
    /// exactly the flapping the lever exists to prevent, and a silently-defaulted lever is
    /// `config-loading.md`'s "looks live but isn't".
    pub quarry_default_kit_margin: f32,
    /// **THE OPENING RESERVE** — how many of each item a spawn stocks, as a multiple of the party's
    /// own head count ([`crate::components::BandEquipment::start_stocked_owned`]).
    ///
    /// # ⛔ IT SHIPS `0.0` — A SPAWNING BAND OWNS NO EQUIPMENT AT ALL
    ///
    /// Not fewer units: **none**, of every item. `start_stock_units` no longer floors at one, so the
    /// zero is real (see there for why that floor made this dial unable to express itself).
    ///
    /// **The consequence is deliberate and is the point of the change.** A bare-handed party is the
    /// `person` row's intrinsic `attack 1` against every quarry's `defense`, so **hunting yields
    /// nothing at any crew size until a spear is crafted**; gathering still pays, at the bare
    /// `labor_config` carry rate rather than a basket's. Do not soften it, do not add a fallback,
    /// and do not special-case the opening turns — earning the first kit *is* the early game.
    ///
    /// **Starting MATERIALS are untouched** (stone and wood, `start_profiles.json`): they cannot be
    /// collected yet, so the material stock is not the generous part, and the bench is what turns
    /// them into the first spear.
    ///
    /// **This is the dial to move to give equipment back.** `1.5` was the shipped value and its
    /// reasoning still holds: a band needs `workers / workers_per_unit` units to arm everybody, so
    /// `1.0` stocks *exactly* enough and the **first break disarms someone** — coverage counts units
    /// in usable condition, so the turn a spear retires the party goes out one hunter short. The
    /// half-again bought the turns between the first break and the bench.
    ///
    /// **Required, like every other key in this file** — no `serde` default, for the reason
    /// [`Self::quarry_default_kit_margin`] has none: a silently-defaulted lever is
    /// `config-loading.md`'s "looks live but isn't", and that is worse here than anywhere, because
    /// both ends of this dial are now states somebody chose.
    pub start_stock_fraction: f32,
    /// **The life readout's two colour seams.** See [`LifeReadoutConfig`] — presentation tuning for
    /// the published `lifeSeverity`, and the only thing in this file the sim itself never reads.
    pub life_readout: LifeReadoutConfig,
    /// **The wear forecast's window** (#778). See [`WearForecastConfig`].
    pub wear_forecast: WearForecastConfig,
    /// **The weapon the army is armed with, as far as the bench is concerned** — the item the
    /// Warrior row's `kitToe` line asks the shelf for (one unit per `workers_per_unit` warriors)
    /// and so the item auto-craft keeps making for the camp. The Warrior row carries no kit; the
    /// muster still arms each fighter from every weapon whose `wield` block lists its wielder, so
    /// this names only what is *asked for*, never what may be wielded. `None` asks for nothing.
    /// Validated to name an item whose `wield` block lists `warrior`.
    #[serde(default)]
    pub army_weapon: Option<String>,
}

/// The fewest turns [`WearForecastConfig::window_turns`] may hold.
const MIN_WEAR_WINDOW_TURNS: u32 = 1;
/// The [`EquipmentConfig::start_stock_fraction`] at or below which a spawn stocks **nothing**.
const NO_START_STOCK: f32 = 0.0;
/// What [`EquipmentConfig::start_stock_units`] answers under [`NO_START_STOCK`].
const NOTHING_STOCKED: u32 = 0;
/// **A positive fraction always arms at least one unit** — see `start_stock_units`' callout. `ceil`
/// already answers this for every positive product; the floor is here for the degenerate party of
/// **no workers**, which is the only reading it was ever load-bearing for.
const A_POSITIVE_FRACTION_ARMS_AT_LEAST: u32 = 1;

/// **The `start_stock_fraction` a FIXTURE means when it says "a working band"** — see
/// [`EquipmentConfig::for_a_stocked_fixture`].
///
/// It is the value `equipment.json` shipped before a spawn was disarmed, quoted here so a fixture's
/// numbers stop moving when that dial does.
pub const FIXTURE_START_STOCK_FRACTION: f32 = 1.5;

impl EquipmentConfig {
    /// **The pre-change stocked band, kept so a FIXTURE does not depend on shipped config.**
    ///
    /// # ⛔ THE 113 BROKEN TESTS WERE THE DEFECT, NOT THE DIAL
    ///
    /// `start_stock_fraction` shipping `0.0` (see its own docs) broke a hundred-odd fixtures at
    /// once, and what that measured is that **each of them was silently inheriting the shipped
    /// opening**: a test that means *"a band with working gear"* said so by saying nothing, so a
    /// tuning lever nobody thought was a test input could move a hundred expected values. A fixture
    /// must declare the equipment it needs.
    ///
    /// So this is the whole of that declaration: the builtin roster at
    /// [`FIXTURE_START_STOCK_FRACTION`], which reproduces the old spawn **exactly** —
    /// `ceil(workers × 1.5 / workers_per_unit)`, and the same one-unit floor for the degenerate
    /// party, both of which `start_stock_units` still applies at any positive fraction.
    ///
    /// **It is not `#[cfg(test)]`, and it cannot be**: the in-crate `#[cfg(test)]` modules and the
    /// `tests/` integration binaries both need it, and a `#[cfg(test)]` item is invisible to the
    /// second. One home beats two copies that drift. **Nothing in the sim calls it** — the shipped
    /// world resolves `start_stock_fraction` from the config it loaded, exactly as before.
    pub fn for_a_stocked_fixture() -> Self {
        let mut config = Self::builtin().as_ref().clone();
        config.start_stock_fraction = FIXTURE_START_STOCK_FRACTION;
        config
    }

    pub fn builtin() -> Arc<Self> {
        Arc::new(
            Self::from_json_str(BUILTIN_EQUIPMENT_CONFIG)
                .expect("builtin equipment config should parse and validate"),
        )
    }

    pub fn from_json_str(json: &str) -> Result<Self, EquipmentConfigError> {
        let config: EquipmentConfig = serde_json::from_str(json)?;
        config.validate()?;
        Ok(config)
    }

    pub fn from_file(path: &Path) -> Result<Self, EquipmentConfigError> {
        let contents = fs::read_to_string(path).map_err(|source| EquipmentConfigError::Read {
            path: path.to_path_buf(),
            source,
        })?;
        EquipmentConfig::from_json_str(&contents)
    }

    /// Every roster entry, in file order — the client's picker list.
    pub fn kits(&self) -> &[KitDefinition] {
        &self.kits
    }

    /// **The kit a bench order can be placed for**: it exists and carries something. The shipped
    /// `none` kit uses nothing, so there is nothing to make for it. The one predicate the
    /// `bench_enqueue_kit` handler and the scenario loader's name check both ask.
    pub fn orderable_kit(&self, kit_id: &str) -> Option<&KitDefinition> {
        self.kits
            .iter()
            .find(|kit| kit.id == kit_id && !kit.uses.is_empty())
    }

    /// **Every kit this verb may be sent on, resolved, in file order.** The candidate set a
    /// per-quarry default is scored over, and the same `jobs` test
    /// [`Self::resolve_kit_for_job`] refuses a bad selection with — so a kit the command boundary
    /// would reject can never be published as a default.
    ///
    /// File order is the tie-break: a scorer folding on *strictly* greater keeps the earliest
    /// entry, so two kits that price identically resolve to the one the roster lists first rather
    /// than to whichever the iterator happened to reach last.
    pub fn kits_for_job(&self, job: KitJob) -> impl Iterator<Item = KitChoice> + '_ {
        self.kits
            .iter()
            .filter(move |kit| kit.jobs.contains(&job))
            .map(Self::choice_from)
    }

    /// **The kit this verb is sent on to work a source collected at `stat`** — the earliest entry,
    /// in file order, that supplies the stat at the **fresh** tier. `None` when the roster carries
    /// no such kit, which is a real answer: nothing on this roster can do that job properly, so the
    /// caller keeps whatever default it already had.
    ///
    /// **The source-axis question, asked of the roster rather than answered by an id.** A pen is
    /// collected on the carrier lift ([`crate::carry::worker_lift`]) and only a haul aid supplies it, so *"which kit
    /// does a penned herd want"* is a lookup, not a score — and asking it here keeps the sled's id
    /// out of the sim, exactly as `hunter_profile` keeps the spear's out (see
    /// `.claude/rules/core_sim/equipment.md` → *"Nothing resolves a stat by naming an item"*).
    ///
    /// **Fresh, like every other default resolution**: a kit's *identity* as the one that supplies
    /// a stat is a property of quarry × roster and must not move as a band wears its gear down.
    pub fn kit_supplying(&self, job: KitJob, stat: EquipmentStat) -> Option<KitChoice> {
        let fresh = crate::components::BandEquipment::start_stocked(self);
        self.kits_for_job(job)
            .find(|kit| kit.supplies(stat, &fresh, self))
    }

    /// **The kit this verb is sent on to work a carried source** - the earliest entry, in file order,
    /// that holds an item some carrier row needs ([`crate::carry::CarrierRow::needs_item`]), at the
    /// **fresh** tier. [`Self::kit_supplying`]'s shape, asked of the carrier table: it keeps the
    /// sled's id out of the sim.
    pub fn kit_supplying_lift(
        &self,
        job: KitJob,
        carry: &crate::carry::CarryConfig,
    ) -> Option<KitChoice> {
        let fresh = crate::components::BandEquipment::start_stocked(self);
        self.kits_for_job(job).find(|kit| {
            carry.carriers.iter().any(|row| {
                row.needs_item
                    .as_deref()
                    .is_some_and(|item| kit.item_live(item, &fresh, self))
            })
        })
    }

    /// **THE BUILDERS KIT THIS FOOD WEB'S BUILDS WANT** — the earliest entry, in file order, whose
    /// `build_work` serves `branch` at the **fresh** tier. `None` when the roster carries no such
    /// kit, which is a real answer: nothing on it helps that web build, so the caller keeps
    /// `default_kits.builders`.
    ///
    /// **[`Self::kit_supplying`]'s shape, with the branch the extra axis a build has and a pen does
    /// not.** It is what keeps a kit id out of the sim — no `BuildJob → kit` match anywhere — so
    /// adding a third build tool is a roster edit, exactly as a penned herd's default kit is.
    ///
    /// **Fresh, like every other default resolution**: which kit serves a web is a property of the
    /// roster and must not move as a band wears its tools down.
    ///
    /// **The `rung` narrows it one notch further, and the per-rung default costs nothing**: each rung
    /// has exactly one serving kit, so the same file-order scan that answers for a web answers for a
    /// rung on it. There is no `rung → kit` table, exactly as there is no `branch → kit` one.
    pub fn build_kit_for_branch(&self, branch: BranchId, rung: Option<&str>) -> Option<KitChoice> {
        self.work_kit_for(KitJob::Builders, branch, rung)
    }

    /// **EVERY TOOL THIS BUILD WANTS, AT THIS RUNG** — the per-site tool requirement a standing
    /// pool's TOE is summed from (`docs/plan_pool_toe.md` §2.1).
    ///
    /// # ⛔ IT ANSWERS WITH ITEMS, NOT WITH A KIT, AND THAT IS THE WHOLE POINT
    ///
    /// [`Self::work_kit_for`] asks *"which roster entry serves this web"* and answers with **one**
    /// kit, which is only ever right where a pool's sites all want the same tool. They do not: a
    /// `Roadwork` pool keeping a dirt road and a paved road wants earthmoving gear **and**
    /// stone-dressing gear, and one kit cannot say so. Asked per site, at the site's own rung, the
    /// question has a complete answer — and the rung-tied refusal that made the kit lookup fail
    /// *silently* ([`EquipmentEffect::serves_build`]'s `(Some(_), None)` arm) cannot be reached,
    /// because a site always knows the rung it stands on.
    ///
    /// **It is built on that same `serves_build` predicate**, so the bound being fixed is the one
    /// the resolution already runs on rather than a second reading beside it.
    ///
    /// **A build nothing serves requires nothing and is worked bare-handed.** That is the correct
    /// answer, not an error — it is every rung on the shipped ladder that declares no tool.
    ///
    /// Roster order, which is `items`' own `BTreeMap` order and therefore stable.
    pub fn pool_toe(&self, branch: BranchId, rung: Option<&str>) -> PoolToe {
        let tools: Vec<PoolTool> = self
            .items
            .iter()
            .filter(|(_, item)| item.declares_build_work_serving(branch, rung))
            .map(|(id, item)| PoolTool {
                item: Arc::from(id.as_str()),
                workers_per_unit: item.workers_per_unit,
            })
            .collect();
        PoolToe {
            kit: KitChoice {
                id: Arc::from(POOL_TOE_KIT_ID),
                uses: tools.iter().map(|tool| Arc::clone(&tool.item)).collect(),
            },
            tools,
        }
    }

    /// **THE KEEPING ROLE THIS FOOD WEB'S UPKEEP IS STAFFED ON** — plant → `agriculture`, animal →
    /// `husbandry`. The one place that mapping lives, so a site's kit, its supply and the role the
    /// player types cannot come to name three different things.
    ///
    /// **It is the branch tag doing the same job it already does for builds**
    /// (`docs/plan_standing_upkeep.md` §4.8): a `build_work` effect names the web it serves, and
    /// that is the only gate either account needs.
    pub fn keeping_job(ladder: &crate::intensification::LadderConfig, branch: BranchId) -> KitJob {
        ladder
            .branch_def(branch)
            .unwrap_or_else(|| panic!("branch '{}' is not declared by the ladder", branch.as_str()))
            .keeping_job
    }

    /// **THE KEEPING KIT THIS FOOD WEB'S SITES WANT** — [`Self::build_kit_for_branch`]'s twin one
    /// account over, and the same roster lookup: the earliest entry serving this web's keeping role
    /// whose `build_work` serves `branch` at the fresh tier.
    ///
    /// **It exists because upkeep reads the same supply expression a build does** (§4.8), so a
    /// keeper holding a hoe covers more of a patch's demand than one holding nothing — and
    /// `default_kits.agriculture` / `.husbandry` are both `none`, so a site that waited to be handed
    /// a kit would resolve bare and the whole seam would be a silent no-op. The roster answering is
    /// what makes the derivation the **default** a named override departs from, rather than a
    /// prerequisite.
    ///
    /// **The `rung` is the SITE'S OWN, the one it stands on** — a keeper is keeping what is there,
    /// not climbing toward anything, so there is no destination for the bound to be read against.
    pub fn keeping_kit_for_branch(
        &self,
        ladder: &crate::intensification::LadderConfig,
        branch: BranchId,
        rung: Option<&str>,
    ) -> Option<KitChoice> {
        self.work_kit_for(Self::keeping_job(ladder, branch), branch, rung)
    }

    /// **THE KIT THE ROSTER KEEPS A SITE OF THIS WEB WITH** — the roster's answer for `branch`
    /// ([`Self::keeping_kit_for_branch`]), else the keeping job's own default. There is no per-site
    /// override to consult: a site's keeping tools follow from its own rung and are settled
    /// band-wide (`docs/plan_pool_toe.md` §4), which retired the `upkeep_kit` command.
    pub fn keeping_kit_for(
        &self,
        ladder: &crate::intensification::LadderConfig,
        branch: BranchId,
        rung: Option<&str>,
    ) -> KitChoice {
        self.keeping_kit_for_branch(ladder, branch, rung)
            .unwrap_or_else(|| self.default_kit(Self::keeping_job(ladder, branch)))
    }

    /// **The roster lookup both derivations are**: the earliest entry, in file order, offering `job`
    /// and declaring a `build_work` that serves `branch` — and, where the caller names one, that
    /// `rung` — at the **fresh** tier.
    fn work_kit_for(&self, job: KitJob, branch: BranchId, rung: Option<&str>) -> Option<KitChoice> {
        let fresh = crate::components::BandEquipment::start_stocked(self);
        self.kits_for_job(job)
            .find(|kit| self.build_work_per_worker(kit, &fresh, branch, rung) > NO_BUILD_GEAR)
    }

    /// **The same kit holding only the tools that WORKED this build** — what a build's wear is
    /// charged against (`systems::labor::charge_build_wear`).
    ///
    /// **Wear follows the work actually done**, and a hoe brought to a `Tame` does none: its
    /// `build_work` is filtered out of the offset by [`EquipmentEffect::serves_build`], so charging
    /// it would run a tool down for a job it contributed nothing to. Narrowing the kit is the same
    /// move [`Self::coverage`] makes for an unevenly-equipped party — the id is kept, because what
    /// the player chose has not changed.
    ///
    /// **The `rung` narrows it on the same rule**, and for the same reason a rung-bound tool takes
    /// nothing off the rung it does not serve: a stone-dressing tool carried to a `grade` moved no
    /// earth, so grading must not wear it down.
    pub fn build_gear_kit(
        &self,
        kit: &KitChoice,
        wear: &crate::components::BandEquipment,
        branch: BranchId,
        rung: Option<&str>,
    ) -> KitChoice {
        self.scoped_gear_kit(EquipmentStat::BuildWork, kit, wear, branch, rung)
    }

    /// **The kit narrowed to the items whose rung-scoped `stat` served this branch and rung** —
    /// [`Self::build_gear_kit`]'s narrowing over either [`EquipmentStat::is_rung_scoped`] stat. It is
    /// what keeps a tool that rode along from wearing on a take it did not serve — the wear
    /// follows the work actually done.
    fn scoped_gear_kit(
        &self,
        stat: EquipmentStat,
        kit: &KitChoice,
        wear: &crate::components::BandEquipment,
        branch: BranchId,
        rung: Option<&str>,
    ) -> KitChoice {
        let serving: Vec<Arc<str>> = kit
            .uses
            .iter()
            .filter(|item| {
                self.live_item(item, wear).is_some_and(|live| {
                    live.scoped_entries(stat)
                        .any(|effect| effect.serves_build(branch, rung))
                })
            })
            .cloned()
            .collect();
        kit.restricted_to(serving)
    }

    /// **THE `extract` KITS A WORKING ON `branch` OFFERS** — every `extract` kit whose items EACH
    /// declare [`EquipmentStat::DepositTake`] somewhere on the branch, in roster order, scanned off
    /// the roster at every tier ([`ItemDefinition::declares_deposit_take_on`]). A kit carrying an
    /// item that does nothing on this branch — the axe on a stone working, the wedges on a wood — is
    /// not offered: every item in it would be out with the crew and at least one could only cost
    /// it. So a wood offers `sledding` and `woodcutting`, and a stone working `sledding` and
    /// `stonework`. An itemless kit (`none`) declares nothing and is not a take kit; the picker
    /// offers it beside these as the job's own fall-back.
    pub fn deposit_kits_for(&self, branch: BranchId) -> Vec<KitChoice> {
        self.kits_for_job(KitJob::Extraction)
            .filter(|kit| {
                kit.uses().next().is_some()
                    && kit.uses().all(|item| {
                        self.item(item)
                            .is_some_and(|def| def.declares_deposit_take_on(branch, None))
                    })
            })
            .collect()
    }

    /// **THE `extract` KIT A WORKING HOLDING `rung` WANTS, DERIVED FROM THE ROSTER** — the working's
    /// default, and what an `extract` row is assigned with when the command names no kit (#663). The
    /// one seam the turn (through the kit the row stores), the assign-time seed and the published
    /// `DepositState.defaultKitId` resolve through, via [`crate::extraction::working_default_kit`].
    ///
    /// **The TIGHTEST offered kit for the held rung**, the way a herd's default follows its quarry:
    /// among the kits the working offers ([`Self::deposit_kits_for`]), those with at least one item
    /// whose `deposit_take` names the held rung, and of those the one carrying the FEWEST items that
    /// name it not. So `sledding` on deadfall and gathering (its one item serves there, where
    /// `woodcutting`'s axe would not), `woodcutting` on felling and coppice, `stonework` on the
    /// quarry. The row keeps the kit it was sent with: a working that climbs does not re-kit its
    /// crew, exactly as a hunt row keeps its kit.
    ///
    /// **`None` unless exactly one kit holds the tightest fit**, so the caller falls back to
    /// `default_kits.extract`: a tie is a roster the derivation cannot pick between without an
    /// alphabetical accident, and no candidate is a rung with no take tool at all.
    pub fn deposit_kit_for(&self, branch: BranchId, rung: &str) -> Option<KitChoice> {
        let serves = |item: &str| {
            self.item(item)
                .is_some_and(|def| def.declares_deposit_take_on(branch, Some(rung)))
        };
        let scored: Vec<(usize, KitChoice)> = self
            .deposit_kits_for(branch)
            .into_iter()
            .filter(|kit| kit.uses().any(serves))
            .map(|kit| (kit.uses().filter(|item| !serves(item)).count(), kit))
            .collect();
        let tightest = scored.iter().map(|(idle, _)| *idle).min()?;
        let mut winners: Vec<KitChoice> = scored
            .into_iter()
            .filter(|(idle, _)| *idle == tightest)
            .map(|(_, kit)| kit)
            .collect();
        (winners.len() == ONE_SERVING_KIT).then(|| winners.remove(0))
    }

    /// [`Self::deposit_kit_for`], falling back to `default_kits.extract` where the roster names no
    /// single kit for the working's held rung.
    pub fn extract_default_kit(&self, branch: BranchId, rung: &str) -> KitChoice {
        self.deposit_kit_for(branch, rung)
            .unwrap_or_else(|| self.default_kit(KitJob::Extraction))
    }

    /// **THE EXTRA DEPOSIT UNITS ONE WORKER CARRYING THIS KIT TAKES PER TURN ON THIS RUNG** —
    /// [`EquipmentStat::DepositTake`], [`NO_DEPOSIT_GEAR`] for a kit carrying nothing that serves
    /// the working. [`Self::build_work_per_worker`]'s twin one stat over: the maximum of what the
    /// live items declare, filtered on [`EquipmentEffect::serves_build`], and **per worker** so a
    /// caller sums it over the crew through [`KitCoverage::weighted_rate`] × head count.
    ///
    /// `rung` is the rung the working **holds** this turn — the rate the take is struck at is that
    /// rung's, so the tool that lifts it must be the one bound to it.
    pub fn deposit_take_per_worker(
        &self,
        kit: &KitChoice,
        wear: &crate::components::BandEquipment,
        branch: BranchId,
        rung: Option<&str>,
    ) -> f32 {
        kit.best_scoped(EquipmentStat::DepositTake, wear, self, branch, rung)
            .unwrap_or(NO_DEPOSIT_GEAR)
    }

    /// **WHAT ONE EXTRACT ROW'S GEAR ADDS TO ITS TAKE, and what that gear wears** — resolved once
    /// from the row's own [`KitCoverage`], so the turn and the assign-time seed read one answer.
    ///
    /// The row's coverage partitions its crew by the items they hold; each crew adds
    /// [`Self::deposit_take_per_worker`] per head, and the sum is the crew-weighted rate × the head
    /// count — five fellers holding two axes add exactly `2 × 1.0`.
    pub fn deposit_gear(
        &self,
        coverage: &KitCoverage,
        wear: &crate::components::BandEquipment,
        branch: BranchId,
        rung: Option<&str>,
    ) -> DepositGear {
        let per_crew = |kit: &KitChoice| self.deposit_take_per_worker(kit, wear, branch, rung);
        let take = coverage.weighted_rate(per_crew) * coverage.workers();
        let equipped_workers = coverage
            .crews()
            .iter()
            .filter(|crew| per_crew(&crew.kit) > NO_DEPOSIT_GEAR)
            .map(|crew| crew.workers)
            .sum();
        DepositGear {
            take: take.max(NO_DEPOSIT_GEAR),
            equipped_workers,
            wear_kit: self.scoped_gear_kit(
                EquipmentStat::DepositTake,
                coverage.kit(),
                wear,
                branch,
                rung,
            ),
        }
    }

    /// The roster entry with this id, or `None`.
    pub fn kit_definition(&self, id: &str) -> Option<&KitDefinition> {
        self.kits.iter().find(|kit| kit.id == id)
    }

    /// **Does any kit put `item` in a hand?** — the test that separates a band's **gear** from the
    /// workshop's **bench tools**, derived from the roster rather than listed anywhere.
    ///
    /// # ⛔ A BENCH TOOL DOES NOT WALK OUT WITH A SPLINTER
    ///
    /// Three items answer `false` on the shipped roster — `bone_awl`, `loom` and `tanning_frame`,
    /// the knowledge-gated bench tools — and that is a **design statement, not a gap**: they are shop
    /// equipment, not a pair of hands' gear, so they stay with the workshop that built them. Every
    /// other item is reachable through some kit (`warrior` grants `clubs`, `tillage` grants `hoes`).
    ///
    /// The outfitting picker is **kit-denominated** — the player composes kits, never bare items
    /// (`.claude/rules/core_sim/starting-loadout.md`) — so an item no kit carries is one that could
    /// only move *invisibly*: it could not be seen on the card, adjusted, or deliberately kept. The
    /// split's default take and every later take are therefore expressed in kits, which excludes
    /// these three by construction, and this predicate is what lets a readout say so out loud rather
    /// than leaving it an emergent property of the roster.
    pub fn item_is_kit_carried(&self, item: &str) -> bool {
        self.army_weapon.as_deref() == Some(item)
            || self
                .kits
                .iter()
                .any(|kit| kit.uses.iter().any(|used| used == item))
    }

    /// Resolve a roster id into the mask it stands for. `None` for an id the roster does not carry.
    pub fn kit(&self, id: &str) -> Option<KitChoice> {
        self.kit_definition(id).map(Self::choice_from)
    }

    /// **How this kit's gear divides `workers` into crews** — the seam every unevenly-equipped party
    /// resolves through, whatever it is doing.
    ///
    /// A party needs `workers / workers_per_unit` units of each item it carries. Own fewer and the
    /// shortfall goes out without that item — **per item**, so a party can be short of spears and
    /// long on sleds and the two shortfalls are different people only insofar as the counts differ.
    ///
    /// **The partition is by ITEM SET.** Each item covers a prefix of the party (the same people
    /// hold the same things — nothing here models *which* individual got the last spear, because
    /// nothing downstream can tell), so sorting the coverages and cutting at each distinct boundary
    /// yields runs of workers holding identical gear. Ten hunters with five spears and ten sleds is
    /// two crews: five on `{spears, sled}` and five on `{sled}`.
    ///
    /// **A unit needs its FULL crew.** For a multi-worker item only whole crews count, so ten
    /// workers and three four-worker nets crew two nets with eight people and leave two unequipped.
    /// **A one-worker item is exact rather than floored**, which is not an inconsistency: a forecast
    /// counts hunters in fractions (`hunt_engage_workers`), and flooring the common case would make
    /// the projection disagree with the take by up to a whole person.
    ///
    /// **A dead item covers nobody** — coverage counts units in usable condition
    /// ([`crate::components::BandEquipment::live_units`]), so the durability cliff arrives one
    /// person at a time instead of all at once. That graded disarmament is this model falling out,
    /// not a feature laid on top of it.
    pub fn coverage(
        &self,
        kit: &KitChoice,
        workers: f32,
        wear: &crate::components::BandEquipment,
    ) -> KitCoverage {
        self.coverage_from_units(kit, workers, wear, |item| {
            wear.live_units(item, self) as f32
        })
    }

    /// ⛔ **ONE HAND HOLDING THE WHOLE OF `kit`** — the coverage a take-kit claim's rate is read off
    /// (`docs/plan_site_crews.md` §2.3): the band's ledger read for the kit's tier and condition,
    /// with no share applied. A dead item still covers nobody, so a band whose kit is spent plans at
    /// the bare rate.
    pub fn one_equipped_hand(
        &self,
        kit: &KitChoice,
        wear: &crate::components::BandEquipment,
    ) -> KitCoverage {
        self.coverage_from_units(kit, ONE_EQUIPPED_HAND, wear, |_| ONE_EQUIPPED_HAND)
    }

    /// **[`Self::coverage`] over a UNIT BUDGET the caller decides** — the one implementation of the
    /// crew cut, and the seam a band that is working several rows at once resolves through.
    ///
    /// # ⛔ ONE BAND, ONE SET OF GEAR
    ///
    /// [`Self::coverage`] reads the band's **whole** ledger, so asking it once per work row hands
    /// every row a full copy of the band's things: four traps arm four hunters on a Rabbit Warren
    /// row and the same four arm four more on a Wild Fowl row beside it — eight equipped hunters off
    /// four traps, with nothing anywhere saying the band was short. A caller holding more than one
    /// row therefore passes each row its **share** of the stock
    /// ([`BandItemBudget`]) rather than the stock.
    ///
    /// **The budget is per ITEM, never per kit id.** Two *different* kits can name the same thing —
    /// `big_game` and `trapping` both carry the sled — so grouping by the kit would still sled two
    /// full crews off one stock.
    ///
    /// `wear` still travels: the condition predicate is applied **here**, so a budget that named
    /// units of a worn-out item cannot arm anybody with it.
    pub fn coverage_from_units(
        &self,
        kit: &KitChoice,
        workers: f32,
        wear: &crate::components::BandEquipment,
        units: impl Fn(&str) -> f32,
    ) -> KitCoverage {
        // A non-finite head count takes the empty arm too — a NaN would otherwise flow into every
        // crew's `share`.
        if !workers.is_finite() || workers <= 0.0 {
            return KitCoverage {
                crews: Vec::new(),
                kit: kit.clone(),
                workers: 0.0,
            };
        }
        // What each of the kit's items covers, clamped to the party — an item the band has more of
        // than it can crew still only arms the people who are there.
        let covered: Vec<(&Arc<str>, f32)> = kit
            .uses
            .iter()
            .filter_map(|item| {
                let def = self.item(item)?;
                let per_unit = def.workers_per_unit as f32;
                // **A DEAD ITEM COVERS NOBODY**, whatever the budget says — the predicate the
                // ledger-reading arm gets for free from `live_units`, stated once here so both
                // arms carry it.
                let units = if kit.item_live(item, wear, self) {
                    units(item)
                } else {
                    NO_UNITS_IN_HAND
                };
                // Two independent caps: the gear you hold, and the people you brought. The second is
                // whole crews only for a multi-worker unit — see the doc comment.
                let from_units = units * per_unit;
                let from_people = if def.workers_per_unit == 1 {
                    workers
                } else {
                    (workers / per_unit).floor() * per_unit
                };
                let covered = from_units.min(from_people);
                (covered > 0.0).then_some((item, covered))
            })
            .collect();

        // The cut points: every distinct coverage strictly inside the party, then the party's edge.
        let mut cuts: Vec<f32> = covered
            .iter()
            .map(|(_, covered)| *covered)
            .filter(|covered| *covered < workers)
            .collect();
        cuts.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
        cuts.dedup();
        cuts.push(workers);

        let mut crews = Vec::with_capacity(cuts.len());
        let mut floor = 0.0_f32;
        for cut in cuts {
            // A worker at position `p` holds an item iff `p < covered`, so a run ending at `cut`
            // holds exactly the items covering at least that far. The comparison is exact: every
            // `cut` is either one of these very `covered` values or the clamp they were capped to.
            let held: Vec<Arc<str>> = covered
                .iter()
                .filter(|(_, covered)| *covered >= cut)
                .map(|(item, _)| Arc::clone(item))
                .collect();
            crews.push(Crew {
                workers: cut - floor,
                kit: kit.restricted_to(held),
            });
            floor = cut;
        }
        KitCoverage {
            crews,
            kit: kit.clone(),
            workers,
        }
    }

    fn choice_from(definition: &KitDefinition) -> KitChoice {
        KitChoice {
            id: Arc::from(definition.id.as_str()),
            uses: definition
                .uses
                .iter()
                .map(|item| Arc::from(item.as_str()))
                .collect(),
        }
    }

    /// **The empty kit** — carries nothing, so every predicate reads false and a party runs at every
    /// unequipped tier, spending no durability on anything.
    ///
    /// **Synthetic rather than a lookup of the roster's `none`**, deliberately: the roster is config
    /// and a file is free to drop that entry, but "this crew carries no kit" is a state the sim
    /// reaches on its own — a band-wide role like Scout or Warrior has no kit axis at all. Resolving
    /// it through the roster would make a config edit able to panic the labor loop. Its id is empty,
    /// which is exactly what `LaborAssignment.kitId` already publishes for a row with no kit axis.
    pub fn no_kit(&self) -> KitChoice {
        KitChoice {
            id: Arc::from(""),
            uses: Arc::from(Vec::new()),
        }
    }

    /// **THE ITEMS OF A KIT THAT BIND A KILL** - the kit's items declaring a stat the kill itself
    /// reads (attack, dispersion, exposure: [`ItemDefinition::bears_on_a_kill`]), never an item id.
    /// The sled (its carrier row, `deposit_take`) is not one: it hauls and wears only on a posted
    /// party's pack. The one list the need crew's cap and shortfall
    /// (`hunt_by_need`) and a camp-kill hunt row's kit ([`Self::camp_kill_kit`]) both read.
    pub fn kill_bearing_items<'a>(
        &'a self,
        kit: &'a KitChoice,
    ) -> impl Iterator<Item = &'a str> + 'a {
        kit.uses()
            .filter(|item| self.item(item).is_some_and(|def| def.bears_on_a_kill()))
    }

    /// **THE KIT A CAMP-KILL HUNT ROW IS HELD TO** - `kit` narrowed to [`Self::kill_bearing_items`].
    /// A hunt inside `band_work_range` posts no party: nothing is hauled and the sled wears nothing,
    /// so the row neither needs, claims nor asks for it. The id is kept (the player's choice).
    pub fn camp_kill_kit(&self, kit: &KitChoice) -> KitChoice {
        let items: Vec<Arc<str>> = self.kill_bearing_items(kit).map(Arc::<str>::from).collect();
        kit.restricted_to(items)
    }

    /// Every item, in id order — the stable iteration the wire and the refusal messages ride.
    pub fn items(&self) -> impl Iterator<Item = (&str, &ItemDefinition)> {
        self.items.iter().map(|(id, item)| (id.as_str(), item))
    }

    /// The item with this id, or `None`.
    /// **Does any tier (or the item itself) of `item` declare `stat`?** The boot check that a carrier
    /// row's item can actually supply its lift.
    pub fn item_declares_stat(&self, item: &str, stat: EquipmentStat) -> bool {
        self.item(item).is_some_and(|def| {
            def.effects.iter().any(|effect| effect.stat == stat)
                || def
                    .tiers
                    .iter()
                    .any(|tier| tier.effects.iter().any(|effect| effect.stat == stat))
        })
    }

    pub fn item(&self, id: &str) -> Option<&ItemDefinition> {
        self.items.get(id)
    }

    /// **What a readout calls an equipment item** — its own [`ItemDefinition::display_name`], or the
    /// id when the table does not carry the item (the honest answer for a thing nothing defines).
    ///
    /// The one lookup every readout that names an item goes through: a refusal that has to say
    /// *"No bone awl"*, the crafting ledger's row, the bench's running job. It lived on the recipe
    /// book as `RecipesConfig::item_display_name`, borrowing the first recipe's name, until an item
    /// could have two recipes — see [`ItemDefinition::display_name`].
    pub fn item_display_name<'a>(&'a self, id: &'a str) -> &'a str {
        self.item(id)
            .map(|def| def.display_name.as_str())
            .unwrap_or(id)
    }

    /// **WHETHER `item` IS A BENCH TOOL** (a loom, a tanning frame, a bone awl, a billet, a carpenter's
    /// bench): an item that bounds a craft line, read off the roster and never a list of names. A band
    /// keeps its bench tools - no store takes them, no neighbour is given one by the pass.
    pub fn is_bench_tool(&self, item: &str) -> bool {
        self.item(item)
            .is_some_and(|def| def.bounds_craft().is_some())
    }

    /// **The bench tool for a craft line, whether or not this band has one** — the item whose
    /// `bounds_craft` names it. Unique by `validate`, so there is one answer.
    ///
    /// Used for the *refusal* readout (*"No loom"*) and for nothing that resolves a rate; a rate
    /// goes through [`Self::live_bench_tool`], which also asks whether the band owns it.
    pub fn bench_tool_for(&self, craft: &str) -> Option<(&str, &ItemDefinition)> {
        self.items()
            .find(|(_, item)| item.bounds_craft() == Some(craft))
    }

    /// **The tool a band actually has at the bench for `craft`** — owned *and* with condition
    /// left. `None` is the ordinary opening state and it is not an error: the band works the
    /// material bare-handed, at the rate and ceiling the **material** declares.
    ///
    /// **Ownership is the ordinary question now.** It was the tool's alone while an absent ledger
    /// entry still read as a full item for everything a spawn stocks; the count slice flipped that
    /// invariant for every item, so *"does the band have one"* and *"has it any condition left"* are
    /// one reading — [`crate::components::BandEquipment::has_condition`] — and this joins it to the
    /// material lookup rather than to a second ownership test.
    ///
    /// **Nothing resolves a stat by naming an item**: the caller passes the *craft* of the material
    /// being worked ([`crate::materials_config::MaterialsConfig::craft_of`]), so a roster that
    /// renames the loom moves the bench with it and the id is spelled only in config.
    pub fn live_bench_tool<'a>(
        &'a self,
        craft: &str,
        wear: &'a crate::components::BandEquipment,
    ) -> Option<LiveItem<'a>> {
        let (id, _) = self.bench_tool_for(craft)?;
        self.live_item(id, wear)
    }

    /// **The item that declares `stat` as a SHARED effect, whatever kit is in play** — how a
    /// two-sided rate finds its *unequipped* value even when the kit carrying it is absent or spent.
    /// Deliberately searches the whole table rather than the kit: a party with no handling gear
    /// still needs to know what a bare-handed pen collects, and that number lives on the gear.
    ///
    /// **Shared effects only, never a tier's.** An unequipped side is true of every tier of an item
    /// by construction — it is what you get when the item is *not there* — so a tier declaring one
    /// is rejected at validate rather than reachable here.
    fn declared_tier(&self, stat: EquipmentStat) -> Option<EffectTier> {
        self.items
            .values()
            .find_map(|item| item.shared_effect(stat))
    }

    /// **The batch of `item` this band is actually using, resolved to what it grants** — `None` when
    /// the band owns none with condition left, which is the same reading a band that never had one
    /// gets. See [`crate::components::BandEquipment`]: **an absent entry is NOT OWNED**.
    pub fn live_item<'a>(
        &'a self,
        item: &str,
        wear: &'a crate::components::BandEquipment,
    ) -> Option<LiveItem<'a>> {
        let def = self.item(item)?;
        let batch = wear.serving_batch(item, self)?;
        Some(LiveItem {
            item: def,
            tier: def.tier_or_default(&batch.tier),
            grade: batch.grade.as_ref().map(|grade| grade.effects.as_slice()),
        })
    }

    /// **Every item a spawn stocks** — the ids some kit `uses`, plus the army's weapon
    /// (`army_weapon`, which no kit carries now), in id order.
    ///
    /// *"The band's start kits"* stated as the roster states it: an item no kit carries is not
    /// something a party was ever sent out with, and a **bench tool** can never appear here because
    /// `validate` rejects a kit that names one — which is what keeps *"tools are earned, never a
    /// prerequisite"* true without a second rule.
    pub fn start_stocked_items(&self) -> impl Iterator<Item = (&str, &ItemDefinition)> {
        self.items().filter(|(id, _)| self.item_is_kit_carried(id))
    }

    /// **How many units of `item` a spawn stocks for a party of `workers`** —
    /// `ceil(workers × start_stock_fraction / workers_per_unit)`.
    ///
    /// **A whole unit, because a unit is what a person holds.** The fraction is an *opening
    /// reserve*, not a supply of half-spears: rounding up is what makes the last hunter armed rather
    /// than nearly armed.
    ///
    /// # ⛔ ZERO MEANS NONE; ANY POSITIVE FRACTION STILL ARMS AT LEAST ONE UNIT
    ///
    /// It used to end `.max(1.0) as u32).max(1)` unconditionally, *"for the degenerate party — a
    /// fixture with no workers still owns the item"*. That floor made [`Self::start_stock_fraction`]
    /// **unable to express zero**: a `0.0` fraction still handed out one unit of every item some kit
    /// names, so the dial read *"none"* and behaved *"one of everything"*. A config that lies in that
    /// direction is worse than no dial, because the reader has no way to see it.
    ///
    /// **The floor is now a property of a POSITIVE fraction rather than of the arithmetic**, which
    /// is what lets the dial mean what it says at both ends without changing what it meant anywhere
    /// in between. `ceil` already answers `1` for every positive product, so the only reading the
    /// floor was ever load-bearing for is the **degenerate party** — `workers == 0` — and that is
    /// exactly the fixture case the original comment named. A `0.0` fraction short-circuits before
    /// it, and [`crate::components::BandEquipment::stock`] early-returns on a `count` of `0`, so a
    /// zero simply adds no batch and *"an absent entry is not owned"* stays exactly as readable.
    pub fn start_stock_units(&self, item: &ItemDefinition, workers: f32) -> u32 {
        if self.start_stock_fraction <= NO_START_STOCK {
            return NOTHING_STOCKED;
        }
        let workers = if workers.is_finite() {
            workers.max(0.0)
        } else {
            0.0
        };
        let wanted = (workers * self.start_stock_fraction) / item.workers_per_unit.max(1) as f32;
        (wanted.ceil().max(0.0) as u32).max(A_POSITIVE_FRACTION_ARMS_AT_LEAST)
    }

    /// The id this verb's default kit carries.
    pub fn default_kit_id(&self, job: KitJob) -> &str {
        match job {
            KitJob::Hunt => &self.default_kits.hunt,
            KitJob::Forage => &self.default_kits.forage,
            KitJob::Scout => &self.default_kits.scout,
            KitJob::Warrior | KitJob::Militia => &self.default_kits.militia,
            KitJob::Agriculture => &self.default_kits.agriculture,
            KitJob::Husbandry => &self.default_kits.husbandry,
            KitJob::Builders => &self.default_kits.builders,
            KitJob::Roadwork => &self.default_kits.roadwork,
            KitJob::Expedition => &self.default_kits.expedition,
            KitJob::Extraction => &self.default_kits.extract,
            KitJob::Quarrywork => &self.default_kits.quarrywork,
        }
    }

    /// **Every item a wielder may hold as a weapon** — the items whose `wield` block (on the item or
    /// on any of its tiers) lists `wielder`, in item-id order. A battle's muster takes its candidates
    /// from here and prices each at its tier through [`Self::wield_profile`]; nothing in code names a
    /// weapon.
    pub fn weapons_for(&self, wielder: KitJob) -> Vec<&str> {
        self.items
            .iter()
            .filter(|(_, item)| {
                item.wield.contains_key(&wielder)
                    || item
                        .tiers
                        .iter()
                        .any(|tier| tier.wield.contains_key(&wielder))
            })
            .map(|(id, _)| id.as_str())
            .collect()
    }

    /// **THE ONE READER OF A WEAPON'S BATTLE VALUES** — what `item` at `tier` is worth in a
    /// `wielder`'s hands. The tier's own entry wins; absent, the item-level block answers; absent
    /// there too, the item is no weapon for that wielder (`None`). An unknown item reads as `None`;
    /// an unknown tier falls back to the item-level block rather than to the default tier, so a
    /// stale batch never borrows another tier's numbers.
    pub fn wield_profile(&self, item: &str, tier: &str, wielder: KitJob) -> Option<WieldProfile> {
        let def = self.items.get(item)?;
        def.tiers
            .iter()
            .find(|candidate| candidate.id == tier)
            .and_then(|candidate| candidate.wield.get(&wielder))
            .or_else(|| def.wield.get(&wielder))
            .copied()
    }

    /// **What a verb runs on when the player names no kit.** Infallible after load: `validate`
    /// rejects a default that is not a real roster entry covering its own job, so a broken roster is
    /// a boot panic rather than a resolution that has to be handled at every call site.
    pub fn default_kit(&self, job: KitJob) -> KitChoice {
        self.kit(self.default_kit_id(job))
            .expect("validate guarantees every default kit names a roster entry")
    }

    /// **The command boundary's one resolution.** `None` = the player named no kit, which is the
    /// job's default; a named kit must exist *and* list this job, and anything else is an error the
    /// caller reports rather than a quiet fall back to the default.
    pub fn resolve_kit_for_job(
        &self,
        id: Option<&str>,
        job: KitJob,
    ) -> Result<KitChoice, KitSelectionError> {
        self.resolve_kit_or(id, job, self.default_kit(job))
    }

    /// **The same resolution, with the ABSENT case answered by the caller.** A Hunt row that names
    /// no kit resolves the *herd's* default ([`crate::fauna::quarry_default_hunt_kit`]) rather than
    /// the job's, because that is what the wire published and what the compose sheet opened on —
    /// resolving the job default there would run Stalking on a warren whose sheet said Trapping,
    /// which is the silent substitution [`KitSelectionError`] exists to prevent, arriving through
    /// the absent-token door.
    ///
    /// **The NAMED path is untouched and is the only validated one.** `absent` is a `KitChoice` the
    /// caller has already resolved off this roster, so it cannot smuggle in an unknown id or a kit
    /// that does not cover the job.
    pub fn resolve_kit_or(
        &self,
        id: Option<&str>,
        job: KitJob,
        absent: KitChoice,
    ) -> Result<KitChoice, KitSelectionError> {
        let Some(id) = id else {
            return Ok(absent);
        };
        let Some(definition) = self.kit_definition(id) else {
            return Err(KitSelectionError::Unknown {
                id: id.to_string(),
                available: self.kit_ids_for_message(),
            });
        };
        if !definition.jobs.contains(&job) {
            return Err(KitSelectionError::WrongJob {
                display_name: definition.display_name.clone(),
                job: job.as_str(),
                jobs: definition
                    .jobs
                    .iter()
                    .map(|job| job.as_str())
                    .collect::<Vec<_>>()
                    .join("/"),
            });
        }
        Ok(Self::choice_from(definition))
    }

    /// The roster's ids, for a refusal message — a player who mistypes a kit is told what there is.
    fn kit_ids_for_message(&self) -> String {
        self.kits
            .iter()
            .map(|kit| kit.id.as_str())
            .collect::<Vec<_>>()
            .join(", ")
    }

    /// **A hunter's per-unit combat profile, kit composed in** — `intrinsic ⊕ loadout`, the
    /// composition `docs/plan_predators.md` names and the *one* seam any consumer resolves a hunter's
    /// `attack` through.
    ///
    /// The kit swaps the **whole attack tier** (never adds to it): the unequipped number is the
    /// `person` row's own `attack`, so returning `intrinsic` unchanged is exactly what "dropped to the
    /// unequipped tier" means, and the step between the two is the cliff.
    ///
    /// **It takes the kit and the wear rather than a resolved `bool`**, because the equipped tier is
    /// no longer one config field: it is whatever the kit's *live* items declare, and the best of them
    /// wins. A caller cannot pre-compute that without knowing which items carry `attack`, which is
    /// exactly the knowledge the effects table exists to keep out of call sites.
    ///
    /// **Defense, range and wariness are untouched here** — a weapon is a weapon. Armour is the
    /// Warrior role's kit, which this slice deliberately does not ship, and the retreat's `wariness` is
    /// the *quarry's*, moved by [`EquipmentStat::Dispersion`] at the retreat rather than here.
    /// **Against a SPECIFIC animal** — the only form a take or a forecast may use, because a
    /// mass-bounded weapon is only a weapon against quarry it reaches. A trapping party handed a
    /// mammoth resolves to the bare hand's `attack`, and `max(0, 1 − 12)` is the gate refusing it.
    pub fn hunter_profile_against(
        &self,
        intrinsic: CombatStats,
        kit: &KitChoice,
        wear: &crate::components::BandEquipment,
        body_mass: f32,
    ) -> CombatStats {
        self.hunter_profile_for(intrinsic, kit, wear, Quarry::Mass(body_mass))
    }

    /// **With no quarry in view** — the best this kit can do against *something*. For DISPLAY only
    /// (the published kit roster, a band's own `hunterAttack` row): both are facts about the kit, not
    /// about a hunt, and neither has an animal to ask about. Named apart from
    /// [`Self::hunter_profile_against`] so a take path cannot reach it by leaving an argument off.
    pub fn hunter_profile_unbounded(
        &self,
        intrinsic: CombatStats,
        kit: &KitChoice,
        wear: &crate::components::BandEquipment,
    ) -> CombatStats {
        self.hunter_profile_for(intrinsic, kit, wear, Quarry::Any)
    }

    /// **WHICH ITEM IN THIS KIT IS THE WEAPON** — the id of the live item supplying the kit's
    /// [`EquipmentStat::Attack`], `"spears"` on `big_game` and `"traps"` on `trapping`. `None` when
    /// nothing the party still holds declares an attack at all (the bare `none` kit, or a kit whose
    /// only weapon has worn out).
    ///
    /// **It exists because no consumer may infer it.** A kit is a set of item ids and nothing in it
    /// says which of `{spears, sled}` is the thing you kill with — that knowledge is the effects
    /// table's, which is exactly what keeps it out of call sites ([`Self::hunter_profile_for`]).
    /// A readout that has to *name* the weapon (*"the rest have no spears"*) therefore asks here.
    ///
    /// # It is asked WITHOUT a quarry, and that is the point
    ///
    /// The best equipped attack among the kit's live items, at [`Quarry::Any`] — the same fold
    /// [`KitChoice::declares_equipped`] runs, kept to the item rather than the value. So a trapping
    /// party against an aurochs still answers `"traps"`: the kit carries a weapon, it simply cannot
    /// use it on that body. *Whether* it reaches this quarry is a different question, answered by
    /// the party's own resolved attack (`fauna::hunt_armed_crew`), and folding the two together here
    /// would leave a party with no name for the gear it is holding.
    ///
    /// Ties go to the kit's own `uses` order, which is the only order there is.
    pub fn attack_item_id<'k>(
        &self,
        kit: &'k KitChoice,
        wear: &crate::components::BandEquipment,
    ) -> Option<&'k str> {
        kit.uses()
            .filter_map(|item| {
                let live = self.live_item(item, wear)?;
                match live.effect(EquipmentStat::Attack)? {
                    EffectTier::Equipped(value) => Some((item, value)),
                    EffectTier::Unequipped(_) => None,
                }
            })
            .fold(None::<(&str, f32)>, |best, (item, value)| match best {
                Some((_, best_value)) if best_value >= value => best,
                _ => Some((item, value)),
            })
            .map(|(item, _)| item)
    }

    fn hunter_profile_for(
        &self,
        intrinsic: CombatStats,
        kit: &KitChoice,
        wear: &crate::components::BandEquipment,
        quarry: Quarry,
    ) -> CombatStats {
        match kit.declares_equipped(EquipmentStat::Attack, wear, self, quarry) {
            Some(attack) => {
                // **The weapon brings its crowd shape with its attack** — a spear line fits two to
                // a target, a club crowd is steeper than that — read off the weapon's warrior wield
                // block, the one place a weapon's close-combat values live. A weapon with no wield
                // block (the passive device) leaves the body's own shape.
                let shape = self
                    .attack_item_id(kit, wear)
                    .and_then(|item| {
                        let live = self.live_item(item, wear)?;
                        live.tier
                            .wield
                            .get(&KitJob::Warrior)
                            .or_else(|| live.item.wield.get(&KitJob::Warrior))
                            .copied()
                    })
                    .map_or(
                        (intrinsic.full_strength, intrinsic.crowd_falloff),
                        |wield| (wield.full_strength, wield.crowd_falloff),
                    );
                CombatStats {
                    attack,
                    full_strength: shape.0,
                    crowd_falloff: shape.1,
                    ..intrinsic
                }
            }
            None => intrinsic,
        }
    }

    /// **ONE WORKER'S HAUL LIFT under this kit** - the carrier the worker is armed with
    /// ([`crate::carry::worker_lift`]): a held sled lifts at the sled row's 40, anything else is the
    /// porter (the faction's person-carry, travois included). The single seam every hunt-take,
    /// crew-size and hunt-forecast site, a deposit's pack and a pen's collection read, so the
    /// assign-time seed and the resolved row can never disagree about which carrier a band is on.
    ///
    /// **A basket cannot reach this by construction**: the gather pack is its own row
    /// ([`Self::forage_pack_per_worker_biomass`]), keyed on [`EquipmentStat::ForageHold`].
    pub fn hunt_per_worker_biomass_capacity(
        &self,
        carry: &crate::carry::CarryConfig,
        kit: &KitChoice,
        wear: &crate::components::BandEquipment,
    ) -> f32 {
        crate::carry::worker_lift(carry, self, kit, wear, EquipmentStat::HuntCarry)
    }

    /// **A band's per-worker GATHER PACK** - what one gatherer walks a far gather home with: a held
    /// basket's `forage_hold` (the `baskets` carrier row), else the porter's lift. The gather twin of
    /// [`Self::hunt_per_worker_biomass_capacity`], through the same [`crate::carry::worker_lift`]; the
    /// picking rate ([`Self::forage_per_worker_biomass_capacity`]) is a separate stat that fills it.
    pub fn forage_pack_per_worker_biomass(
        &self,
        carry: &crate::carry::CarryConfig,
        kit: &KitChoice,
        wear: &crate::components::BandEquipment,
    ) -> f32 {
        crate::carry::worker_lift(carry, self, kit, wear, EquipmentStat::ForageHold)
    }

    /// **A band's per-worker GATHER throughput** — resolved against the **no-equipment baseline** the
    /// caller already holds (`labor_config.forage.per_worker_biomass_capacity`), before the tile's
    /// seasonal weight is folded in ([`crate::forage::forage_per_worker_biomass`]).
    ///
    /// **The sled cannot reach this by construction** - it is a carrier, not a picking rate.
    pub fn forage_per_worker_biomass_capacity(
        &self,
        baseline_rate: f32,
        kit: &KitChoice,
        wear: &crate::components::BandEquipment,
    ) -> f32 {
        self.rate_tier(EquipmentStat::ForageCarry, baseline_rate, kit, wear)
    }

    /// **HOW MANY WORKERS THIS KIT CAN ACTUALLY EQUIP FOR A CARRY, out of what the band holds** —
    /// the carry twin of [`Self::build_work_saturating_crew`], and the term that turns a
    /// piecewise-linear coverage resolution into a closed form a client can evaluate against a
    /// *proposed* crew:
    ///
    /// ```text
    /// carry(w) = w × bare + min(w, saturating_crew) × (equipped − bare)
    /// ```
    ///
    /// # ⛔ WITHOUT IT, A TIER IS APPLIED TO PEOPLE WHO DO NOT HOLD THE GEAR
    ///
    /// A carry tier is **per equipped worker** and steps at the *first* unit, which is what a tier
    /// means. The published [`Self::forage_per_worker_biomass_capacity`] therefore reads `8.0` for a
    /// band holding **one** basket and `8.0` for a band holding nine, and a consumer with no coverage
    /// term prices nine gatherers at the basket rate off a single basket — the exact defect this
    /// closes. It was invisible while `start_stock_fraction` was `1.5` (a band always held more units
    /// than people, so coverage was always 100 %); the opening loadout makes partial coverage the
    /// ordinary case.
    ///
    /// # The shape is the build term's, because the arithmetic is the same
    ///
    /// Coverage arms a **prefix** of the party (`min(live units × workers_per_unit, the people
    /// brought)`) and the rest work bare, so
    /// `min(w, units) × equipped + max(0, w − units) × bare` — which is the baseline every worker
    /// gets plus a gear bonus capped by a saturating crew. The build term has no `bare` half only
    /// because a builder with no tool contributes [`NO_BUILD_GEAR`]; a gatherer with no basket still
    /// gathers.
    ///
    /// # It is a property of the KIT and the LEDGER — of no source and no crew
    ///
    /// Both terms behind it — the units held and each unit's reach — are facts about what the band
    /// owns, so it rides `PopulationCohortState.kitTiers[]` beside the rate it caps and is answered
    /// **per offered kit**: a kit the player is merely *considering* gets its own.
    ///
    /// # It counts the items setting the kit's BEST rate for this stat
    ///
    /// [`KitChoice::declared_by_live_item`] takes the **maximum** of what the live items declare (a
    /// worker uses the better tool; two do not compound), so the crew this answers for is the one
    /// covered by the items declaring that best value. **Each shipped kit carries exactly one item
    /// per carry axis**, and every shipped carry item is `workers_per_unit: 1` — so `min(w, this)`
    /// **is** `coverage`'s own prefix, pinned at every crew size by
    /// `the_carry_saturating_crew_reproduces_the_coverage_sum_at_every_crew_size`. A kit carrying a
    /// *second*, weaker item on the same axis that reached further — or a carry item needing a crew
    /// per unit, where `coverage` floors to **whole** crews and this does not — would break the
    /// form; that test is what makes the day one ships a decision rather than a silent drift.
    ///
    /// [`NO_SATURATING_CREW`] where nothing live in the kit lifts the stat, including a kit that
    /// declares it and has worn every unit out — the same self-correcting shape the build side has,
    /// since the published rate is then multiplied by a zero crew.
    pub fn carry_saturating_crew(
        &self,
        stat: EquipmentStat,
        kit: &KitChoice,
        wear: &crate::components::BandEquipment,
    ) -> u32 {
        let Some(best) = kit.declared_by_live_item(stat, wear, self) else {
            return NO_SATURATING_CREW;
        };
        kit.uses
            .iter()
            .filter_map(|item| {
                let live = self.live_item(item, wear)?;
                let effect = live.effect(stat)?;
                // `>=` rather than `==` because `best` IS one of these values by construction — the
                // comparison is a "did this item set the maximum" test, not float equality.
                (effect.value() >= best.value()).then(|| {
                    wear.live_units(item, self)
                        .saturating_mul(live.item.workers_per_unit)
                })
            })
            .max()
            .unwrap_or(NO_SATURATING_CREW)
    }

    /// **HOW MANY WORKERS THIS KIT CAN ACTUALLY ARM WITH ITS BEST CARRIER** - the carrier twin of
    /// [`Self::carry_saturating_crew`]: the live units of the item the best live carrier row needs,
    /// times the workers each unit covers. [`NO_SATURATING_CREW`] when the kit holds no carrier item.
    pub fn lift_saturating_crew(
        &self,
        carry: &crate::carry::CarryConfig,
        kit: &KitChoice,
        wear: &crate::components::BandEquipment,
    ) -> u32 {
        carry
            .carriers
            .iter()
            .filter_map(|row| {
                let item = row.needs_item.as_deref()?;
                let live = self.live_item(item, wear)?;
                let lift = kit.item_stat(item, row.lift_stat?, wear, self)? * row.lift_scale;
                Some((
                    lift,
                    wear.live_units(item, self)
                        .saturating_mul(live.item.workers_per_unit),
                ))
            })
            .fold(None::<(f32, u32)>, |best, row| match best {
                Some(best) if best.0 >= row.0 => Some(best),
                _ => Some(row),
            })
            .map_or(NO_SATURATING_CREW, |(_, crew)| crew)
    }

    /// **What a worker holding NONE of this kit's gear achieves on `stat`** — the `bare` half of the
    /// closed form on [`Self::carry_saturating_crew`], and exactly what
    /// [`Self::hunt_per_worker_biomass_capacity`] answers for a party carrying nothing.
    ///
    /// It is the caller's `labor_config` no-equipment baseline unless the **item table itself**
    /// declares an unequipped side for the stat, which no shipped item does — so it is `12.0` for a
    /// hunt and `1.6` for a gather today. Resolved here rather than left as *"just use the labor
    /// baseline"* because that equivalence is a property of the current table, not of the model: the
    /// day an item declares an unequipped carry, a client holding the raw config lever would price
    /// the unequipped crew wrong and nothing would say so.
    pub fn unequipped_reference(&self, stat: EquipmentStat, baseline: f32) -> f32 {
        match self.declared_tier(stat) {
            Some(EffectTier::Unequipped(value)) => value,
            _ => baseline,
        }
    }

    /// **The sight range a band's posted scout vantages reveal at** — resolved against the equipped
    /// range the caller already holds (`labor_config.scout.vantage_range`).
    ///
    /// Returned as `f32` like every other tier and rounded by the caller, because the *config* axis
    /// is a distance in tiles and the *effects* axis is a quantity: giving this one stat an integer
    /// type would make it the only effect a designer could not tune continuously.
    pub fn scout_vantage_range(
        &self,
        equipped_range: f32,
        kit: &KitChoice,
        wear: &crate::components::BandEquipment,
    ) -> f32 {
        self.rate_tier(EquipmentStat::ScoutVantageRange, equipped_range, kit, wear)
    }

    /// **The per-turn observation radius a detached party maps the ground at** — resolved against
    /// the equipped radius the caller already holds (`expedition_config.observe_sight_range`).
    ///
    /// The [`Self::scout_vantage_range`] call above, one observer over: same shape, same rounding
    /// contract (`f32` here, the reveal path rounds), a **different bare value**. See
    /// [`EquipmentStat::ExpeditionSightRange`] for why the two are not one stat.
    pub fn expedition_sight_range(
        &self,
        equipped_range: f32,
        kit: &KitChoice,
        wear: &crate::components::BandEquipment,
    ) -> f32 {
        self.rate_tier(
            EquipmentStat::ExpeditionSightRange,
            equipped_range,
            kit,
            wear,
        )
    }

    /// **The two-sided rates' shared resolution** — [`EquipmentStat::TWO_TIER`] is the count and the
    /// roster. `baseline` is the **no-equipment** rate the caller already holds (`labor_config.json`'s
    /// for the carries and the vantage, `expedition_config.json`'s for the ranging party), and the
    /// gear's own declaration is what lifts it.
    ///
    /// > ⛔ **THE COUNT IS NOT WRITTEN IN THIS SENTENCE, AND THAT IS ON PURPOSE.** It has been three
    /// > and it has been four twice over — an earlier fourth was `EquipmentStat::PenCarry`, deleted
    /// > by issue #543 once both sides of it landed on the `sled` and a pen became something
    /// > collected on `hunt_carry` itself; the fourth today is
    /// > [`EquipmentStat::ExpeditionSightRange`], which is a genuinely different observer rather
    /// > than a second name for one number. Read the count off `TWO_TIER`, which is its one home, so
    /// > a stale figure in this prose cannot outlive the roster again.
    ///
    /// Three arms, and which one runs is one-home-per-fact rather than free choice:
    ///
    /// - a live item declaring the **equipped** side (the two carries, on their tier) *is* the
    ///   answer — that is what the material bought;
    /// - a live item declaring the **unequipped** side — **the two sight ranges, and on the shipped
    ///   roster only those** — means the *equipped* rate applies, and that rate is looked up through
    ///   [`Self::equipped_reference`] because it lives somewhere else. For
    ///   [`EquipmentStat::ScoutVantageRange`] and [`EquipmentStat::ExpeditionSightRange`] alike
    ///   nothing in the item table declares an equipped side at all, so that lookup falls through to
    ///   the `baseline` the caller is already holding — `labor_config.scout.vantage_range` and
    ///   `expedition_config.observe_sight_range`, exactly the "somewhere else" it means;
    /// - nothing live ⇒ [`Self::declared_tier`] over the **whole item table**, because a band
    ///   carrying no scouting gear still has to know what an unaided vantage makes out and that
    ///   number lives on the gear it is not carrying (`wayfinding`'s item-level
    ///   `scout_vantage_range`, and its `expedition_sight_range` beside it). `declared_tier` reads
    ///   `shared_effect`, i.e. **item-level** declarations only, so it never answers for the two
    ///   carries — their equipped side sits on a **tier** — and for them the `baseline` stands.
    ///
    /// **The last two arms are both live, and both of them are `wayfinding`'s.** It is the only item
    /// on the shipped roster declaring an unequipped side at all, so it alone reaches them, on
    /// **both** of the sight stats it declares: a fresh wayfinding kit takes the second arm and a
    /// spent one takes the third, which is what
    /// `equipment_toe::the_wayfinding_tier_steps_down_when_the_kit_runs_dry` pins.
    ///
    /// > ⛔ **The third arm was justified as *"a party with no handling gear still has to know what a
    /// > bare-handed pen collects and that number lives on the gear it is not carrying"***, and both
    /// > halves of that are now false: the `crook`'s item-level `effects` is `[]`, and no item
    /// > declares an unequipped `hunt_carry` anywhere. **Do not repair the sentence by making it
    /// > true** — adding a `pen_carry`-shaped unequipped line to the crook or the sled would put a
    /// > second producer back on the one carry rate, which is precisely what #543 deleted.
    fn rate_tier(
        &self,
        stat: EquipmentStat,
        baseline: f32,
        kit: &KitChoice,
        wear: &crate::components::BandEquipment,
    ) -> f32 {
        match kit.declared_by_live_item(stat, wear, self) {
            Some(EffectTier::Equipped(value)) => value,
            Some(EffectTier::Unequipped(_)) => self.equipped_reference(stat, baseline),
            None => match self.declared_tier(stat) {
                Some(EffectTier::Unequipped(value)) => value,
                _ => baseline,
            },
        }
    }

    /// **The shipped EQUIPPED rate for a stat — what a fully-stocked band resolves**, and the one
    /// seam every readout with no band to resolve against reads.
    ///
    /// It is the item table's **default tier** declaration, because that is where the equipped side
    /// of a carry now lives; `baseline` (the caller's `labor_config.json` no-equipment rate) is the
    /// honest answer when nothing in the table lifts the stat at all, since then there is no
    /// equipped tier to be at.
    pub fn equipped_reference(&self, stat: EquipmentStat, baseline: f32) -> f32 {
        self.items
            .values()
            .find_map(|item| {
                item.default_tier()
                    .effects
                    .iter()
                    .find(|effect| {
                        effect.stat == stat && matches!(effect.tier, EffectTier::Equipped(_))
                    })
                    .map(|effect| effect.tier.value())
            })
            .unwrap_or(baseline)
    }

    /// **How much the quarry's own `wariness` is multiplied by** for a party carrying this kit —
    /// see [`KitChoice::best_declared`] for why it is the maximum of what the live items declare.
    pub fn dispersion(&self, kit: &KitChoice, wear: &crate::components::BandEquipment) -> f32 {
        kit.best_declared(EquipmentStat::Dispersion, wear, self)
    }

    /// **The EXTRA WORK ONE WORKER carrying this kit delivers per turn on a build** —
    /// [`EquipmentStat::BuildWork`], [`NO_BUILD_GEAR`] for a kit carrying nothing that helps. The
    /// maximum of what the live items declare, for [`KitChoice::best_declared`]'s reason: two tools
    /// that both help do not compound, a worker simply uses the better one.
    ///
    /// **`plain` hoes are +0.5 build work per worker per turn on a plant build, and the `plain`
    /// crook +0.5 on an animal one** (`equipment.json`), so an equipped builder banks
    /// [`crate::intensification::PER_WORKER_OUTPUT`] `+ 0.5 = 1.5` work units a turn where a bare
    /// one banks `1.0`. **Quote the TIER with the figure**: the hoes' knapped `flint` tier declares
    /// `+0.7` (banking `1.7`), while the crook has only the one tier — so *"the hoes are +0.5"* is
    /// now a statement about a tier rather than about an item.
    ///
    /// # ⛔ IT IS ADDED TO THE CREW'S OUTPUT, NEVER SUBTRACTED FROM THE JOB
    ///
    /// A job's work requirement never changes: a 50-work Cultivate costs 50 work with hoes and
    /// without, and gear decides only how fast the pile is worked off
    /// (`docs/plan_standing_upkeep.md` §4.8, which owns the reasoning and the 8.5 → 0.5 unit
    /// conversion the re-cut carried). The retired reading subtracted this from the target once,
    /// however long the job ran, and had nothing to subtract from on an **upkeep** — which is a rate
    /// rather than a pile, and which the same term now feeds through
    /// [`crate::intensification::pool_work_supply`].
    ///
    /// **PER WORKER, so a caller sums it over the crew** — through
    /// [`KitCoverage::weighted_rate`] × head count, which is the partly-equipped party's own seam:
    /// five geared workers and five bare deliver `5 × worth` on top of their own hands, not ten
    /// workers' worth and not an average.
    ///
    /// **It is resolved off the CREW'S kit, not the band's ownership**, like every other stat here —
    /// so gear that could have helped a `Tame` and was left behind on another kit helps nothing, and
    /// choosing the handling kit for the climb costs the hunt job whatever that kit does not carry.
    /// That trade is the decision the stat exists to create.
    ///
    /// **IT IS ASKED OF A BRANCH, and a tool for the other web contributes exactly zero.** A hoe is
    /// not a fence panel: [`EquipmentEffect::branch`] is what makes the two builders kits coexist,
    /// and there is no *"this tool is not for that"* refusal anywhere — only a term that resolves to
    /// [`NO_BUILD_GEAR`], the same shape a snare's bounded `attack` takes against a Red Deer.
    pub fn build_work_per_worker(
        &self,
        kit: &KitChoice,
        wear: &crate::components::BandEquipment,
        branch: BranchId,
        rung: Option<&str>,
    ) -> f32 {
        kit.best_build_work(wear, self, branch, rung)
            .map_or(NO_BUILD_GEAR, |(worth, _)| worth)
    }

    /// **What this kit's build gear is worth, and the branch AND rung it is worth it on** — the
    /// triple a surface with no build in front of it publishes
    /// ([`ResolvedKitTiers::build_work_branch`] / [`ResolvedKitTiers::build_work_rung`]).
    ///
    /// ⛔ **THIS IS A DECLARATION QUERY AND IT APPLIES NO NARROWING.** It asks *"what does this kit
    /// say it does"*, not *"what will this build pay it"*, so it scans **every** live `build_work`
    /// effect and reports the bounds it found rather than filtering on them — which is exactly why
    /// it does not go through [`KitChoice::best_build_work`], whose
    /// [`EquipmentEffect::serves_build`] would answer `false` for every rung-bound tool the moment
    /// the caller could not name a rung. A kit picker showing the roster has no build in front of
    /// it; refusing to describe the tool would leave the row blank rather than qualified.
    ///
    /// **The branch is read off the EFFECT, never swept for.** It used to fold over
    /// the since-retired `intensification::FOOD_WEB_BRANCHES`, which excluded `route` — so a road
    /// tool would have been invisible here however loudly it declared itself. `validate` requires a
    /// `branch` on every `build_work`, so the effect always knows its own answer.
    ///
    /// `None` for a kit carrying nothing live that helps any build.
    pub fn build_work_declared(
        &self,
        kit: &KitChoice,
        wear: &crate::components::BandEquipment,
    ) -> Option<(f32, BranchId, Option<String>)> {
        kit.live_items(wear, self)
            .flat_map(|item| item.build_work_entries())
            .filter_map(|effect| Some((effect.tier.value(), effect.branch?, effect.rung.clone())))
            .fold(None::<(f32, _, _)>, |best, found| {
                Some(match best {
                    Some(best) if best.0 >= found.0 => best,
                    _ => found,
                })
            })
    }

    /// **HOW MANY WORKERS THIS KIT CAN ACTUALLY EQUIP FOR A BUILD, out of what the band holds** —
    /// the head count at or **above** which extra hands take no further work off a job, and the term
    /// that turns a piecewise-linear resolution into the `min(linear, cap)` form a client can
    /// evaluate against a *proposed* crew:
    ///
    /// ```text
    /// gear(workers) = min(workers, build_work_saturating_crew) × build_work_per_worker
    /// ```
    ///
    /// # Why a saturation point exists at all
    ///
    /// The gear contribution is `Σ over the crews (crew.workers × best_declared(crew's kit))`
    /// ([`crate::intensification::gear_work_supply`] over [`KitCoverage::weighted_rate`] × head
    /// count). Each item covers a **prefix** of the party
    /// (`min(live units × workers_per_unit, the people brought)`), so adding hands raises the total
    /// **until every unit is in somebody's hands** and then raises it no further: an eleventh worker
    /// with ten crooks between them contributes nothing.
    ///
    /// # It is a property of the KIT and the LEDGER — of no source and no crew
    ///
    /// Both terms — the units held and each unit's reach — are facts about what the band owns, so
    /// this rides `PopulationCohortState.kitTiers[]` beside the per-worker worth it caps and is
    /// answered **per offered kit**. A quote for a kit the player is *considering* therefore gets
    /// that kit's own saturation point, and a source nobody is working still has one.
    ///
    /// # It counts the kit's BEST build tool
    ///
    /// [`Self::build_work_per_worker`] is the **maximum** of what the live items declare (a worker
    /// uses the better tool; two do not compound), so the crew this answers for is the one covered
    /// by the items declaring that best value. Each shipped builders kit carries exactly one build
    /// tool, so `min(w, this) × worth` **is** the coverage sum — pinned by
    /// `the_saturating_crew_reproduces_the_coverage_sum_at_every_crew_size`. A kit carrying a
    /// *second*, weaker build tool **on the same branch** that reached further would take more off
    /// the job than this form credits; that test is what makes the day one ships a decision rather
    /// than a silent drift.
    ///
    /// **It answers for the BRANCH AND RUNG the caller names**, like the worth it caps: a kit's hoes
    /// cover nobody on an animal build, and a stone-dressing tool covers nobody on a `grade`. The
    /// pair must be the same one the worth was struck at or the cap and the rate describe two
    /// different tools.
    ///
    /// [`NO_SATURATING_CREW`] where nothing live in the kit helps — including a kit that declares
    /// `BuildWork` and has worn every unit of it out.
    pub fn build_work_saturating_crew(
        &self,
        kit: &KitChoice,
        wear: &crate::components::BandEquipment,
        branch: BranchId,
        rung: Option<&str>,
    ) -> u32 {
        let worth = self.build_work_per_worker(kit, wear, branch, rung);
        if worth <= NO_BUILD_GEAR {
            return NO_SATURATING_CREW;
        }
        kit.uses
            .iter()
            .filter_map(|item| {
                let live = self.live_item(item, wear)?;
                // `>=` rather than `==` because `worth` IS one of these values by construction — the
                // comparison is a "did this item set the maximum" test, not float equality.
                live.build_work_entries()
                    .any(|effect| effect.serves_build(branch, rung) && effect.tier.value() >= worth)
                    .then(|| {
                        wear.live_units(item, self)
                            .saturating_mul(live.item.workers_per_unit)
                    })
            })
            .max()
            .unwrap_or(NO_SATURATING_CREW)
    }

    /// **The size window this kit's `attack` applies within**, as `(min, max)` body mass — the
    /// **widest** window its live weapons cover, because the kit can reach whatever its best weapon
    /// reaches. `None` on an end means unbounded there.
    ///
    /// Published so a **client** can resolve the pre-launch gate against the quarry in front of it.
    /// Without it a picker asks *"can this kit hurt a Red Deer"*, gets the passive device's
    /// `attack 20`, and answers **yes** about a hunt that would take nothing.
    ///
    /// A kit with no live weapon at all returns `(None, None)`: there is no attack to bound, and the
    /// party is bare-handed everywhere rather than nowhere.
    pub fn attack_mass_bounds(
        &self,
        kit: &KitChoice,
        wear: &crate::components::BandEquipment,
    ) -> (Option<f32>, Option<f32>) {
        let mut window: Option<(Option<f32>, Option<f32>)> = None;
        for item in kit.live_items(wear, self) {
            if let Some(effect) = item.effect_entry(EquipmentStat::Attack) {
                // **An unbounded weapon widens the window to everything and ends the search** — a
                // kit carrying one bounded and one unbounded attack reaches every quarry.
                if !effect.is_mass_bounded() {
                    return (None, None);
                }
                window = Some(match window {
                    None => (effect.min_body_mass, effect.max_body_mass),
                    Some((min, max)) => (
                        // `None` is "no bound", which is WIDER than any number — so a union with it
                        // stays `None` rather than collapsing to the other side's value.
                        match (min, effect.min_body_mass) {
                            (Some(a), Some(b)) => Some(a.min(b)),
                            _ => None,
                        },
                        match (max, effect.max_body_mass) {
                            (Some(a), Some(b)) => Some(a.max(b)),
                            _ => None,
                        },
                    ),
                });
            }
        }
        window.unwrap_or((None, None))
    }

    /// **How much the hunt's baseline injury hazard is multiplied by** — `0` for a party whose whole
    /// kit keeps it out of reach of the animal.
    pub fn exposure(&self, kit: &KitChoice, wear: &crate::components::BandEquipment) -> f32 {
        kit.best_declared(EquipmentStat::Exposure, wear, self)
    }

    /// **Every tier a kit grants, resolved once, for one `(kit, wear)` pair.**
    ///
    /// Every number a consumer needs to describe what sending *this* kit buys, each through the
    /// same seam the take path reads it through — so a readout cannot drift from what the raid
    /// actually pays.
    ///
    /// # It exists because the same arithmetic had two callers and was about to have three
    ///
    /// `snapshot::kit_roster_states` resolves it per kit over a **fresh** ledger (the picker's
    /// reference), and `snapshot::population_state` resolves it per band over that band's **live**
    /// ledger. Those differ only in the `wear` argument, and the per-band-per-kit readout would have
    /// been a third copy of the same calls. One function, three call sites, no drift.
    ///
    /// **Every axis a kit can lift is here, and adding one here is what keeps the two readings in
    /// step.** The pen's collection rate and the scout vantage's reach were resolved *beside* this
    /// call at the roster site and not at all at the per-band site, so the per-kit rows went to the
    /// wire without them and a client fell back to the FRESH tier for exactly those two — a pen sheet
    /// quoting 40 per keeper against a sim collecting 12, and a Scout card quoting 2 tiles against a
    /// reveal at 1.
    ///
    /// **`attack` resolves UNBOUNDED**, because this is a statement about the *kit* and there is no
    /// quarry in scope — the mass window rides beside it
    /// ([`ResolvedKitTiers::attack_min_body_mass`] / `attack_max_body_mass`) so a consumer can gate
    /// against the animal in front of it. A path that *has* a quarry must resolve
    /// [`Self::hunter_profile_against`] instead; see "Two named resolvers".
    ///
    /// **`warrior_attack` is deliberately NOT here.** It is the same `attack` this already resolves,
    /// read through a different *kit* rather than a different stat — so a band's warrior tier is the
    /// warrior kit's own row, not a tenth number on every row.
    // One baseline argument per two-sided rate, plus the kit and the wear it is read at. Bundling
    // them into a struct would only move the same four numbers one indirection away, and every
    // caller already holds them as separate config levers.
    #[allow(clippy::too_many_arguments)]
    pub fn resolve_kit_tiers(
        &self,
        hunter_intrinsic: CombatStats,
        carry: &crate::carry::CarryConfig,
        baseline_gather_rate: f32,
        equipped_vantage_range: f32,
        equipped_expedition_sight_range: f32,
        kit: &KitChoice,
        wear: &crate::components::BandEquipment,
    ) -> ResolvedKitTiers {
        let (attack_min_body_mass, attack_max_body_mass) = self.attack_mass_bounds(kit, wear);
        let build_work = self.build_work_declared(kit, wear);
        ResolvedKitTiers {
            attack: self
                .hunter_profile_unbounded(hunter_intrinsic, kit, wear)
                .attack,
            hunt_carry_per_worker_biomass: self.hunt_per_worker_biomass_capacity(carry, kit, wear),
            forage_carry_per_worker_biomass: self.forage_per_worker_biomass_capacity(
                baseline_gather_rate,
                kit,
                wear,
            ),
            // **The coverage half of both carries, resolved beside the rates they cap.** A rate
            // alone says what an *equipped* worker achieves and nothing about how many of them there
            // are, which is what let one basket price nine gatherers.
            hunt_carry_saturating_crew: self.lift_saturating_crew(carry, kit, wear),
            forage_carry_saturating_crew: self.carry_saturating_crew(
                EquipmentStat::ForageCarry,
                kit,
                wear,
            ),
            hunt_carry_bare_per_worker_biomass: crate::carry::per_worker_carry(carry),
            forage_carry_bare_per_worker_biomass: self
                .unequipped_reference(EquipmentStat::ForageCarry, baseline_gather_rate),
            scout_vantage_range: self.scout_vantage_range(equipped_vantage_range, kit, wear),
            // **The detached party's observation radius, beside the posted vantage's** — a different
            // observer with a different bare reading, resolved through its own stat for the reason
            // [`EquipmentStat::ExpeditionSightRange`] gives.
            expedition_sight_range: self.expedition_sight_range(
                equipped_expedition_sight_range,
                kit,
                wear,
            ),
            // `0` is the *sentinel* for "unbounded" on both ends — the schema's own default, and what
            // every weapon but the passive device ships.
            attack_min_body_mass: attack_min_body_mass.unwrap_or(UNBOUNDED_BODY_MASS),
            attack_max_body_mass: attack_max_body_mass.unwrap_or(UNBOUNDED_BODY_MASS),
            dispersion: self.dispersion(kit, wear),
            exposure: self.exposure(kit, wear),
            // **The pair, resolved together.** There is no build in front of this call — it answers
            // for the KIT — so the branch rides beside the worth rather than being an argument: a
            // consumer holding an entry knows which web it is on and reads the worth only if the
            // branches agree.
            build_work_per_worker: build_work
                .as_ref()
                .map_or(NO_BUILD_GEAR, |(worth, _, _)| *worth),
            build_work_branch: build_work.as_ref().map(|(_, branch, _)| *branch),
            build_work_rung: build_work
                .as_ref()
                .and_then(|(_, _, rung)| rung.as_deref().and_then(|key| key.parse().ok())),
        }
    }

    /// Invariants a TOE config must satisfy. **An item with no wear rate is not consumable** and one
    /// with no durability is born dry, so both are rejected rather than shipped as a silently eternal
    /// (or silently absent) item.
    ///
    /// `Invalid` names a **dynamic** field path now (`items.spears.wear[0].amount`) rather than one of a
    /// fixed nine, because the item table is open — a config that adds a bow gets the same checks with
    /// no edit here.
    pub fn validate(&self) -> Result<(), EquipmentConfigError> {
        if self.items.is_empty() {
            return Err(EquipmentConfigError::InvalidRoster {
                reason: "the item table is empty - no kit could put anything in a party's hands"
                    .to_string(),
            });
        }
        for (id, item) in &self.items {
            if let Some(pace) = item.pace {
                if !(pace.is_finite() && pace > 0.0) {
                    return Err(EquipmentConfigError::Invalid {
                        field: format!("items.{id}.pace"),
                        constraint: "be a finite number of hexes a turn above 0".to_string(),
                        value: pace.to_string(),
                    });
                }
            }
            // **An item's name is required, so a blank one is a missing one.** Every readout that
            // names the item reads this field and nothing else, so an empty string would put a
            // nameless row on the panel and an empty noun into *"No bone awl"*.
            if item.display_name.trim().is_empty() {
                return Err(EquipmentConfigError::InvalidRoster {
                    reason: format!(
                        "item '{id}' has a blank display_name - it is the item's only name, and \
                         every readout that names the item reads it"
                    ),
                });
            }
            for (field, value) in [
                ("singular_name", &item.singular_name),
                ("plural_name", &item.plural_name),
            ] {
                if value.trim().is_empty() {
                    return Err(EquipmentConfigError::InvalidRoster {
                        reason: format!(
                            "item '{id}' has a blank {field} - sentences that count the item \
                             read it, and it cannot be derived from display_name"
                        ),
                    });
                }
            }
            Self::validate_wear(id, item)?;
            Self::validate_effect_layer(&format!("items.{id}.effects"), id, &item.effects)?;
            Self::validate_tiers(id, item)?;
            Self::validate_wield(id, item)?;
            if item.every_effect().next().is_none() {
                return Err(EquipmentConfigError::InvalidRoster {
                    reason: format!(
                        "item '{id}' declares no effects on itself or any of its tiers - it would \
                         wear out doing nothing"
                    ),
                });
            }
            // **A zero-crew unit would cover an unbounded number of workers.** `coverage` divides
            // the workers on the job by this, so `0` is not "free gear for everybody" by design —
            // it is a division that has to be given a meaning somewhere, and the honest place to
            // refuse it is here. An item genuinely serving a whole party regardless of size is a
            // per-unit-scoped *effect*, which is a different axis and not yet shipped.
            if item.workers_per_unit == 0 {
                return Err(EquipmentConfigError::Invalid {
                    field: format!("items.{id}.workers_per_unit"),
                    constraint: "be at least 1 - a unit no worker has to hold covers everyone"
                        .to_string(),
                    value: "0".to_string(),
                });
            }
        }
        // **The two-sided rates must be declared by at most ONE item each**, because `declared_tier`
        // and `equipped_reference` both search the whole table and take the FIRST match: two items
        // disagreeing about the sledless haul rate would resolve by `BTreeMap` order, which is
        // alphabetical and therefore arbitrary. Counted over the item's **whole** declaration
        // surface — shared effects and every tier's — because either home answers that search.
        for stat in EquipmentStat::TWO_TIER {
            let declared: Vec<&str> = self
                .items
                .iter()
                .filter(|(_, item)| item.every_effect().any(|effect| effect.stat == stat))
                .map(|(id, _)| id.as_str())
                .collect();
            if declared.len() > 1 {
                return Err(EquipmentConfigError::InvalidRoster {
                    reason: format!(
                        "items {} all declare the same two-sided rate {stat:?} - the whole-table fallback would resolve by name order",
                        declared.join(", ")
                    ),
                });
            }
        }
        // **A tool cannot take a NEGATIVE amount off a job** (`docs/plan_unit_costed_work.md` §9).
        // `0` is legal and is the neutral — an item may declare the stat and contribute nothing on a
        // tier that is only a placeholder — but a negative would make the gear *add* work, and an
        // infinite one would finish every job on the first turn it is worked.
        for (id, item) in &self.items {
            for effect in item.every_effect() {
                if effect.stat != EquipmentStat::BuildWork {
                    continue;
                }
                let value = effect.tier.value();
                if !value.is_finite() || value < NO_BUILD_GEAR {
                    return Err(EquipmentConfigError::Invalid {
                        field: format!("items.{id}.build_work"),
                        constraint: format!(
                            "add a finite, non-negative amount of work per worker per turn (>= \
                             {NO_BUILD_GEAR})"
                        ),
                        value: value.to_string(),
                    });
                }
            }
        }
        // **The quarry-default margin is a FRACTION, so `0` is legal and negative is not.** `0`
        // means "any strict win republishes the default" — flappy, but a coherent choice a tuner may
        // want while measuring; a negative margin would let a kit that scores *worse* than the job
        // default take its place, which is not a weaker rule but an inverted one.
        if !self.quarry_default_kit_margin.is_finite() || self.quarry_default_kit_margin < 0.0 {
            return Err(EquipmentConfigError::Invalid {
                field: "quarry_default_kit_margin".to_string(),
                constraint: "be finite and not negative".to_string(),
                value: self.quarry_default_kit_margin.to_string(),
            });
        }
        // **The opening reserve is a MULTIPLE of the head count, and `0` is now a REAL VALUE.** It
        // is how the roster says *a band spawns owning nothing*, which is the shipped state — see
        // [`EquipmentConfig::start_stock_fraction`]. It could not say that while `start_stock_units`
        // carried a floor of one (the dial read "none" and behaved "one of everything"), so the
        // bound moved with the floor. A **negative** multiple still has no reading at all.
        if !self.start_stock_fraction.is_finite() || self.start_stock_fraction < 0.0 {
            return Err(EquipmentConfigError::Invalid {
                field: "start_stock_fraction".to_string(),
                constraint: "be finite and not negative".to_string(),
                value: self.start_stock_fraction.to_string(),
            });
        }
        // **The life readout's two seams**: both fractions of one fresh unit, both in `0..=1`, and
        // `danger` strictly below `warn` — a danger seam at or above the warn seam would make the
        // warn band unreachable, so one colour would simply never appear.
        let life = self.life_readout;
        for (field, value) in [
            ("life_readout.warn_fraction", life.warn_fraction),
            ("life_readout.danger_fraction", life.danger_fraction),
        ] {
            if !value.is_finite() || !(0.0..=1.0).contains(&value) {
                return Err(EquipmentConfigError::Invalid {
                    field: field.to_string(),
                    constraint: "be finite and within 0..=1".to_string(),
                    value: value.to_string(),
                });
            }
        }
        if life.danger_fraction >= life.warn_fraction {
            return Err(EquipmentConfigError::Invalid {
                field: "life_readout.danger_fraction".to_string(),
                constraint: "be strictly below warn_fraction".to_string(),
                value: format!("{} vs warn {}", life.danger_fraction, life.warn_fraction),
            });
        }
        // **The wear window holds at least one turn**: zero would record nothing, and a forecast
        // with no wear to read forecasts nothing, silently.
        if self.wear_forecast.window_turns < MIN_WEAR_WINDOW_TURNS {
            return Err(EquipmentConfigError::Invalid {
                field: "wear_forecast.window_turns".to_string(),
                constraint: format!("be at least {MIN_WEAR_WINDOW_TURNS}"),
                value: self.wear_forecast.window_turns.to_string(),
            });
        }
        self.validate_army_weapon()?;
        self.validate_bench_tools()?;
        self.validate_roster()?;
        self.validate_default_hunt_kit_is_quarry_blind()?;
        self.validate_warrior_kits_have_no_quarry()
    }

    /// **One layer of an item's effects** — its shared list, or one tier's. Each layer is validated
    /// on its own because each is searched on its own: [`LiveItem::effect_entry`] takes the first
    /// match *within* a layer, so a stat declared twice in one is a silently dead line and two
    /// entries disagreeing about a number the fight reads.
    fn validate_effect_layer(
        field: &str,
        id: &str,
        effects: &[EquipmentEffect],
    ) -> Result<(), EquipmentConfigError> {
        for (index, effect) in effects.iter().enumerate() {
            let value = effect.tier.value();
            if !value.is_finite() || value < 0.0 {
                return Err(EquipmentConfigError::Invalid {
                    field: format!("{field}[{index}]"),
                    constraint: "be finite and not negative".to_string(),
                    value: value.to_string(),
                });
            }
            // ⛔ **A SECOND `build_work` (OR `deposit_take`) IS LEGAL IF IT NAMES A DIFFERENT RUNG,
            // AND NOTHING ELSE IS.** The rule this narrows is *"a stat declared twice in one layer
            // is a silently dead line"*, which holds for every stat resolved through
            // [`LiveItem::effect_entry`] — first match wins. The two rung-scoped stats are not:
            // [`LiveItem::scoped_entries`] sweeps the whole layer and every consumer then
            // filters on [`EquipmentEffect::serves_build`], so two entries bound to **different**
            // rungs are two different jobs one physical tool does. Two entries that could both
            // serve the same build are still a dead line and are still refused, which is what keeps
            // the per-worker SUM the `rung` bound exists to protect.
            let shadowed = effects[..index].iter().any(|prior| {
                prior.stat == effect.stat
                    && (!effect.stat.is_rung_scoped()
                        || prior.rung.is_none()
                        || effect.rung.is_none()
                        || prior.rung == effect.rung)
            });
            if shadowed {
                return Err(EquipmentConfigError::InvalidRoster {
                    reason: format!("{field} declares the same stat twice"),
                });
            }
            Self::validate_mass_bounds(id, index, effect)?;
            Self::validate_build_branch(id, index, effect)?;
        }
        Ok(())
    }

    /// **A `wield` block names only fighting roles, and every number in it is a real quantity.**
    /// Only [`KitJob::WIELDERS`] may appear (a weapon wielded "as a hunter" would be a second
    /// authority over the hunt's `attack`), and attack and defence are finite and non-negative.
    /// The army's asked-for weapon must be a real item a warrior can wield — a name that parsed and
    /// then armed nobody would be `config-loading.md`'s "looks live but isn't".
    fn validate_army_weapon(&self) -> Result<(), EquipmentConfigError> {
        let Some(id) = &self.army_weapon else {
            return Ok(());
        };
        let wieldable = self.item(id).is_some_and(|item| {
            item.wield.contains_key(&KitJob::Warrior)
                || item
                    .tiers
                    .iter()
                    .any(|tier| tier.wield.contains_key(&KitJob::Warrior))
        });
        if wieldable {
            Ok(())
        } else {
            Err(EquipmentConfigError::Invalid {
                field: "army_weapon".to_string(),
                constraint: "name an item whose wield block lists `warrior`".to_string(),
                value: id.clone(),
            })
        }
    }

    fn validate_wield(id: &str, item: &ItemDefinition) -> Result<(), EquipmentConfigError> {
        Self::validate_wield_block(&format!("items.{id}.wield"), &item.wield)?;
        for tier in &item.tiers {
            Self::validate_wield_block(
                &format!("items.{id}.tiers.{}.wield", tier.id),
                &tier.wield,
            )?;
        }
        Ok(())
    }

    fn validate_wield_block(
        path: &str,
        block: &BTreeMap<KitJob, WieldProfile>,
    ) -> Result<(), EquipmentConfigError> {
        for (job, profile) in block {
            if !KitJob::WIELDERS.contains(job) {
                return Err(EquipmentConfigError::Invalid {
                    field: format!("{path}.{}", job.as_str()),
                    constraint: format!(
                        "name a wielder a battle fields ({})",
                        KitJob::WIELDERS.map(KitJob::as_str).join(", ")
                    ),
                    value: job.as_str().to_string(),
                });
            }
            for (name, value) in [("attack", profile.attack), ("defense", profile.defense)] {
                if !value.is_finite() || value < 0.0 {
                    return Err(EquipmentConfigError::Invalid {
                        field: format!("{path}.{}.{name}", job.as_str()),
                        constraint: "be finite and not negative".to_string(),
                        value: value.to_string(),
                    });
                }
            }
            if !profile.full_strength.is_finite() || profile.full_strength <= 0.0 {
                return Err(EquipmentConfigError::Invalid {
                    field: format!("{path}.{}.full_strength", job.as_str()),
                    constraint: "be finite and above 0".to_string(),
                    value: profile.full_strength.to_string(),
                });
            }
            if !profile.crowd_falloff.is_finite() || !(0.0..=1.0).contains(&profile.crowd_falloff) {
                return Err(EquipmentConfigError::Invalid {
                    field: format!("{path}.{}.crowd_falloff", job.as_str()),
                    constraint: "be finite and in [0, 1]".to_string(),
                    value: profile.crowd_falloff.to_string(),
                });
            }
        }
        Ok(())
    }

    /// **AN ITEM'S WEAR ENTRIES.** Three checks, each closing a way for a charge to go missing:
    ///
    /// - **at least one entry** — an item nothing wears is not consumable, so its role never steps
    ///   down and the whole durability cliff is absent for it;
    /// - **a positive amount on every entry** — a `0` is an entry that looks live at the dials and
    ///   bills nothing, the same "looks live but isn't" this file rejects everywhere else. It is
    ///   checked per entry rather than once, because a second entry silently costing nothing is
    ///   exactly the new failure the list makes possible;
    /// - **no quantum twice** — [`ItemDefinition::wear_for`] answers the *first* match, so a
    ///   duplicate is dead config whose amount a reader would reasonably assume was in play. It is
    ///   `tiers`' unique-id rule, one field over.
    fn validate_wear(id: &str, item: &ItemDefinition) -> Result<(), EquipmentConfigError> {
        if item.wear.is_empty() {
            return Err(EquipmentConfigError::Invalid {
                field: format!("items.{id}.wear"),
                constraint: "name at least one quantum - an item nothing wears is never consumed, \
                             so its role could never step down"
                    .to_string(),
                value: "[]".to_string(),
            });
        }
        let mut seen: Vec<WearQuantum> = Vec::with_capacity(item.wear.len());
        for (index, wear) in item.wear.iter().enumerate() {
            Self::require_positive(format!("items.{id}.wear[{index}].amount"), wear.amount)?;
            if seen.contains(&wear.per) {
                return Err(EquipmentConfigError::Invalid {
                    field: format!("items.{id}.wear[{index}].per"),
                    constraint: "name a quantum no earlier entry already names - `wear_for` \
                                 answers the first match, so a duplicate is dead config"
                        .to_string(),
                    value: format!("{:?}", wear.per),
                });
            }
            seen.push(wear.per);
        }
        Ok(())
    }

    /// **AN ITEM'S QUALITY TIERS.** A tier is what the material bought, and every check here closes
    /// a way for that to be silently untrue:
    ///
    /// - **at least one tier**, or the item has no durability and is born dry;
    /// - **unique ids**, or [`ItemDefinition::tier`] answers the first of two and a batch's recorded
    ///   tier picks one by file order;
    /// - **the first tier is knowledge-free** — it is what a spawn stocks and what every reference
    ///   rate resolves through, so a gate on it would lock the shipped opening behind a craft nobody
    ///   knows on turn 1;
    /// - **a tier may not restate a stat the item shares**, because the tier would silently win
    ///   ([`LiveItem::effect_entry`]) and the shared line would be dead config — the "declares the
    ///   same stat twice" rule one level up;
    /// - **a tier may not declare an `unequipped` side.** An unequipped value is what you get when
    ///   the item is *not there*, which is true of every tier at once, so it belongs on the item.
    fn validate_tiers(id: &str, item: &ItemDefinition) -> Result<(), EquipmentConfigError> {
        if item.tiers.is_empty() {
            return Err(EquipmentConfigError::InvalidRoster {
                reason: format!(
                    "item '{id}' declares no tiers - it would have no durability and be born dry"
                ),
            });
        }
        for (index, tier) in item.tiers.iter().enumerate() {
            Self::require_positive(
                format!("items.{id}.tiers.{}.starting_durability", tier.id),
                tier.starting_durability,
            )?;
            if item.tiers[..index].iter().any(|prior| prior.id == tier.id) {
                return Err(EquipmentConfigError::InvalidRoster {
                    reason: format!("item '{id}' declares the tier '{}' twice", tier.id),
                });
            }
            Self::validate_effect_layer(
                &format!("items.{id}.tiers.{}.effects", tier.id),
                id,
                &tier.effects,
            )?;
            for effect in &tier.effects {
                if item.effects.iter().any(|shared| shared.stat == effect.stat) {
                    return Err(EquipmentConfigError::InvalidRoster {
                        reason: format!(
                            "item '{id}' declares {:?} on both itself and its tier '{}' - the tier \
                             wins, so the shared line would be dead config",
                            effect.stat, tier.id
                        ),
                    });
                }
                if let EffectTier::Unequipped(_) = effect.tier {
                    return Err(EquipmentConfigError::InvalidRoster {
                        reason: format!(
                            "item '{id}' declares {:?} `unequipped` on its tier '{}' - an unequipped \
                             value is what you get when the item is NOT there, which is true of every \
                             tier at once, so it belongs on the item",
                            effect.stat, tier.id
                        ),
                    });
                }
            }
        }
        if item.default_tier().requires_knowledge.is_some() {
            return Err(EquipmentConfigError::InvalidRoster {
                reason: format!(
                    "item '{id}' gates its first tier '{}' on knowledge - that tier is what a spawn \
                     stocks and what every reference rate resolves through, so it must ship known",
                    item.default_tier().id
                ),
            });
        }
        Ok(())
    }

    /// **A BENCH TOOL'S OWN INVARIANTS.** Each failure below is silent at runtime — the item parses,
    /// validates, and then either stretches nothing or is never worn — which is exactly
    /// `config-loading.md`'s "looks live but isn't".
    ///
    /// - **A craft stat needs a `bounds_craft`.** The three craft stats fall back to a property
    ///   of the *material*, so a craft stat on an item that names no craft has nothing to be the
    ///   equipped side *of*.
    /// - **A craft stat is EQUIPPED-only.** Its unequipped side is the material's `hand_working`,
    ///   and an `unequipped` here would be a second, wrong home for it — read by nothing, since the
    ///   bench falls back to the material rather than to the table.
    /// - **One tool per craft.** [`Self::bench_tool_for`] answers the first match, so two would
    ///   resolve by `BTreeMap` order, i.e. alphabetically.
    /// - **A tool wears on `item_crafted`, and only a tool does.** The bench is the only site that
    ///   charges that quantum, so a tool on any other quantum would be immortal and a spear on this
    ///   one would never wear at all.
    /// - **A tool declares at least one craft stat**, or it is gear that costs material, wears out
    ///   at a bench, and buys nothing.
    fn validate_bench_tools(&self) -> Result<(), EquipmentConfigError> {
        for (id, item) in &self.items {
            let is_tool = item.bounds_craft().is_some();
            for effect in item.every_effect() {
                if !effect.stat.is_craft_stat() {
                    continue;
                }
                if !is_tool {
                    return Err(EquipmentConfigError::InvalidRoster {
                        reason: format!(
                            "item '{id}' declares the craft stat {:?} but bounds no craft - a \
                             craft stat's unequipped side is a property of the MATERIAL, so there \
                             is nothing for this to be the equipped side of",
                            effect.stat
                        ),
                    });
                }
                if let EffectTier::Unequipped(_) = effect.tier {
                    return Err(EquipmentConfigError::InvalidRoster {
                        reason: format!(
                            "item '{id}' declares {:?} `unequipped` - the unequipped side of every \
                             craft stat is the material's own `hand_working`, and this would be a \
                             second home read by nothing",
                            effect.stat
                        ),
                    });
                }
            }
            // **A tool's bench quantum is its ONLY one, and the equality is what says so.** With
            // `wear` a list the honest reading is per-quantum: a tool must wear on `item_crafted`
            // (or it is immortal at the bench) and nothing else may (or it never wears at all,
            // since the bench is the only site charging it) — and a tool carrying a *second*
            // quantum would be a party item in a tool's clothing, which the kit ban below already
            // says it is not.
            let charges_bench_wear = item.wears_on(WearQuantum::ItemCrafted);
            if is_tool != charges_bench_wear {
                return Err(EquipmentConfigError::InvalidRoster {
                    reason: format!(
                        "item '{id}' bounds a craft: {is_tool}, but wears per {:?} - the bench \
                         is the only site that charges `item_crafted`, so a tool on another \
                         quantum is immortal and anything else on this one never wears at all",
                        item.wear.iter().map(|wear| wear.per).collect::<Vec<_>>()
                    ),
                });
            }
            if is_tool && item.wear.len() > 1 {
                return Err(EquipmentConfigError::InvalidRoster {
                    reason: format!(
                        "item '{id}' is a bench tool but wears on {} quanta - a tool serves the \
                         bench alone, and no other charge site can reach one",
                        item.wear.len()
                    ),
                });
            }
            if is_tool
                && !item
                    .every_effect()
                    .any(|effect| effect.stat.is_craft_stat())
            {
                return Err(EquipmentConfigError::InvalidRoster {
                    reason: format!(
                        "item '{id}' is a bench tool but declares no craft stat - it would cost \
                         material, wear out, and buy nothing"
                    ),
                });
            }
            if let Some(material) = item.bounds_craft() {
                let others: Vec<&str> = self
                    .items
                    .iter()
                    .filter(|(other, def)| {
                        other.as_str() != id.as_str() && def.bounds_craft() == Some(material)
                    })
                    .map(|(other, _)| other.as_str())
                    .collect();
                if !others.is_empty() {
                    return Err(EquipmentConfigError::InvalidRoster {
                        reason: format!(
                            "items {id}, {} all bound '{material}' - the bench resolves the first \
                             match, so the tool would be picked by name order",
                            others.join(", ")
                        ),
                    });
                }
            }
        }
        // **A TOOL SERVES THE BENCH, NOT A PARTY.** A kit naming one would carry it onto the range,
        // where it grants nothing (no take path reads a craft stat) and is never worn (no take site
        // charges `item_crafted`) — a kit slot spent on nothing.
        for kit in &self.kits {
            for item in &kit.uses {
                if self
                    .item(item)
                    .and_then(ItemDefinition::bounds_craft)
                    .is_some()
                {
                    return Err(EquipmentConfigError::InvalidRoster {
                        reason: format!(
                            "kit '{}' uses '{item}', which is a bench tool - a tool serves the \
                             bench and grants nothing to a party",
                            kit.id
                        ),
                    });
                }
            }
        }
        Ok(())
    }

    /// **EVERY BRANCH AND RUNG A TOOL IS BOUND TO MUST EXIST IN THE LADDER** — the cross-file half
    /// of the `build_work` / `deposit_take` bounds, run at boot where both configs are in scope.
    /// `validate` can only check that a `rung` is spelled `branch:id` and agrees with its `branch`;
    /// whether the ladder defines it is the ladder's to say. A tool bound to a rung nobody defines
    /// would take nothing off any build, for ever, with no fault reported.
    ///
    /// A `deposit_take` tool's branch must be a `deposit` branch, and a `build_work` tool's any
    /// branch the ladder declares.
    pub fn validate_against_ladder(
        &self,
        ladder: &crate::intensification::LadderConfig,
    ) -> Result<(), EquipmentConfigError> {
        for (id, item) in &self.items {
            let layered = item
                .effects
                .iter()
                .chain(item.tiers.iter().flat_map(|tier| tier.effects.iter()));
            for (index, effect) in layered.enumerate() {
                if let Some(branch) = effect.branch {
                    let kind = ladder.source_kind(branch);
                    let wanted_deposit = effect.stat == EquipmentStat::DepositTake;
                    let ok = match kind {
                        None => false,
                        Some(kind) => {
                            !wanted_deposit || kind == crate::intensification::SourceKind::Deposit
                        }
                    };
                    if !ok {
                        return Err(EquipmentConfigError::InvalidRoster {
                            reason: format!(
                                "item '{id}' binds effect[{index}] ({:?}) to branch \"{}\", which \
                                 the ladder {}",
                                effect.stat,
                                branch.as_str(),
                                if kind.is_none() {
                                    "does not declare"
                                } else {
                                    "does not declare as a `deposit` branch"
                                }
                            ),
                        });
                    }
                }
                if let Some(rung) = effect
                    .rung
                    .as_deref()
                    .and_then(|key| key.parse::<RungId>().ok())
                {
                    if ladder.rung_by_id(rung).is_none() {
                        return Err(EquipmentConfigError::InvalidRoster {
                            reason: format!(
                                "item '{id}' bounds effect[{index}] to rung \"{rung}\", which the \
                                 ladder does not define - the tool would take nothing off any \
                                 build, for ever, with no fault reported"
                            ),
                        });
                    }
                }
            }
        }
        Ok(())
    }

    /// **Every `bounds_craft` reconciled against the materials table** — the cross-config half,
    /// run at the composition seam in `build_headless_app` where both configs are in scope. Same
    /// `UnknownItem` debt the two food webs' yield edges pay: a tool bounding `tannin` would parse,
    /// validate, and then be the tool for nothing. **The craft must also have a hand-workable
    /// material**, so it is learnable bare-handed before the bench exists (the gate cannot deadlock).
    pub fn validate_against_materials(
        &self,
        materials: &crate::materials_config::MaterialsConfig,
    ) -> Result<(), EquipmentConfigError> {
        let crafts = crate::crafting::crafts_declared_by(materials);
        for (id, item) in &self.items {
            // **A TIER'S GATE MUST NAME A REAL CRAFT.** A craft id is a `String`, so a tier gated on
            // `smithng` would parse, validate, and then be unreachable forever — the `UnknownItem`
            // debt again, and in its most expensive direction: the content is authored and cannot be
            // earned. Asked of the materials table rather than of a coded list, so a craft arrives
            // with the material that teaches it.
            for tier in &item.tiers {
                let Some(craft) = tier.requires_knowledge.as_deref() else {
                    continue;
                };
                if !crafts.contains(&craft) {
                    return Err(EquipmentConfigError::InvalidRoster {
                        reason: format!(
                            "item '{id}' gates its tier '{}' on '{craft}', which no material \
                             declares as a craft - the tier could never be reached",
                            tier.id
                        ),
                    });
                }
            }
            let Some(craft) = item.bounds_craft() else {
                continue;
            };
            if !crafts.contains(&craft) {
                return Err(EquipmentConfigError::InvalidRoster {
                    reason: format!(
                        "item '{id}' bounds the craft '{craft}', which no material declares - it \
                         would be the bench tool for nothing"
                    ),
                });
            }
            if !materials.craft_has_hand_working_material(craft) {
                return Err(EquipmentConfigError::InvalidRoster {
                    reason: format!(
                        "item '{id}' bounds the craft '{craft}', none of whose materials can be \
                         worked by hand - the craft could not be learned before the bench exists, \
                         so its knowledge gate would deadlock"
                    ),
                });
            }
        }
        Ok(())
    }

    /// **A WARRIOR KIT'S ATTACK MUST NOT BE BOUNDED BY BODY MASS**, because there is nothing on the
    /// other side of that fight with a `body_mass` to test.
    ///
    /// a scout's kit resolves at [`Quarry::Any`], so a bounded weapon in it
    /// would count *everywhere* — a snare rated to hold a hare would arm the camp against a wolf
    /// pack. That is `config-loading.md`'s "looks live but isn't" in its worst direction: the bound
    /// is written, parses, validates, and is then ignored by the one resolver that reads the item.
    /// Rejecting it says so at load instead.
    fn validate_warrior_kits_have_no_quarry(&self) -> Result<(), EquipmentConfigError> {
        // ⛔ **[`KitJob::Expedition`] IS DELIBERATELY NOT IN THIS LIST, and must not be added.**
        // The rule is *"this role has no quarry to test the bound against"*, and a ranging party
        // does: its roadside kill resolves `PartyResolution::party_against(Quarry::Mass(..))` off
        // the herd it met, exactly as a hunt row does. So a mass-bounded weapon in a ranging kit
        // resolves correctly rather than counting everywhere, and rejecting it here would refuse a
        // legal kit for a reason that is not true of this job.
        for kit in self
            .kits
            .iter()
            .filter(|kit| kit.jobs.iter().any(|job| matches!(job, KitJob::Scout)))
        {
            for item in &kit.uses {
                let Some(def) = self.item(item) else { continue };
                for effect in def.every_effect() {
                    if effect.stat == EquipmentStat::Attack && effect.is_mass_bounded() {
                        return Err(EquipmentConfigError::InvalidRoster {
                            reason: format!(
                                "kit '{}' can be sent on a band-wide role but uses '{item}', whose attack is bounded by body mass — a raid has no quarry to test the bound against, so it would be silently ignored",
                                kit.id
                            ),
                        });
                    }
                }
            }
        }
        Ok(())
    }

    /// **THE HUNT JOB'S DEFAULT KIT MUST CARRY NO MASS-BOUNDED ATTACK**, because it is the answer
    /// this file gives wherever there is **no quarry to test a bound against**.
    ///
    /// Since the herd table resolves its own default per quarry
    /// ([`crate::fauna::quarry_default_hunt_kit`]), `default_kits.hunt` is no longer what prices the
    /// estimate tables — it is the **fallback**: a band's own `hunterAttack` row and
    /// [`crate::fauna::HuntingParty::builtin_equipped`] resolve it through
    /// [`Self::hunter_profile_unbounded`], and a herd whose species the roster cannot resolve falls
    /// back to it too. Every one of those surfaces has nothing to ask about the bound, so a bounded
    /// weapon here would be counted **everywhere** — the twin of
    /// [`Self::validate_warrior_kits_have_no_quarry`], and `config-loading.md`'s "looks live but
    /// isn't" in its most reassuring direction.
    ///
    /// **A bounded kit may still be a QUARRY's default** — that resolution passes the animal's own
    /// `body_mass` through [`Self::hunter_profile_against`], which is what makes the trapping kit
    /// legal there and illegal here.
    fn validate_default_hunt_kit_is_quarry_blind(&self) -> Result<(), EquipmentConfigError> {
        let default = self.default_kit(KitJob::Hunt);
        for item in default.uses() {
            let Some(def) = self.item(item) else { continue };
            for effect in def.every_effect() {
                if effect.stat == EquipmentStat::Attack && effect.is_mass_bounded() {
                    return Err(EquipmentConfigError::InvalidRoster {
                        reason: format!(
                            "the hunt job's default kit '{}' uses '{item}', whose attack is bounded by body mass — the job default is what every surface WITH NO QUARRY resolves, so the bound would be silently ignored there",
                            default.id()
                        ),
                    });
                }
            }
        }
        Ok(())
    }

    /// **A body-mass bound must be usable, and must be HONOURED where it is written.**
    ///
    /// Only [`EquipmentStat::Attack`] is resolved through a [`Quarry`] today, so a bound on any other
    /// stat would parse, validate, and then do **nothing** — the "looks live but isn't" failure
    /// `.claude/rules/core_sim/config-loading.md` exists to close. It is rejected loudly instead, and
    /// the message says which stats do honour one so the author knows what to do about it. Widening
    /// this is the natural follow-on when the ranged work (#501) gives a ranged attack a quarry.
    fn validate_mass_bounds(
        id: &str,
        index: usize,
        effect: &EquipmentEffect,
    ) -> Result<(), EquipmentConfigError> {
        if !effect.is_mass_bounded() {
            return Ok(());
        }
        if effect.stat != EquipmentStat::Attack {
            return Err(EquipmentConfigError::InvalidRoster {
                reason: format!(
                    "item '{id}' bounds effect[{index}] ({:?}) by body mass, but only `attack` is \
                     resolved against a quarry — the bound would be silently ignored",
                    effect.stat
                ),
            });
        }
        for (label, bound) in [
            ("min_body_mass", effect.min_body_mass),
            ("max_body_mass", effect.max_body_mass),
        ] {
            if let Some(value) = bound {
                if !value.is_finite() || value < 0.0 {
                    return Err(EquipmentConfigError::Invalid {
                        field: format!("items.{id}.effects[{index}].{label}"),
                        constraint: "be finite and not negative".to_string(),
                        value: value.to_string(),
                    });
                }
            }
        }
        // An inverted window reaches NOTHING, which is an item that silently does not work.
        if let (Some(min), Some(max)) = (effect.min_body_mass, effect.max_body_mass) {
            if min > max {
                return Err(EquipmentConfigError::InvalidRoster {
                    reason: format!(
                        "item '{id}' bounds effect[{index}] to body mass {min}..={max}, which reaches \
                         no quarry at all"
                    ),
                });
            }
        }
        Ok(())
    }

    /// ⛔ **A `build_work` EFFECT MUST NAME ITS BRANCH, AND NOTHING ELSE MAY NAME ONE — AND THE SAME
    /// GOES FOR THE OPTIONAL RUNG BESIDE IT.** `deposit_take` is held to the identical rule
    /// ([`EquipmentStat::is_rung_scoped`]): it is the other per-worker addition bound to a rung.
    ///
    /// Every clause is one door, and all of them are
    /// `.claude/rules/core_sim/config-loading.md`'s *"looks live but isn't"*:
    ///
    /// - **Absent on a build tool** would apply to *both* food webs silently, so a hoe would speed a
    ///   `Tame` and a kit bundling a hoe and a crook would deliver `0.5 + 0.5` per worker on
    ///   a plant build — `build_work` is a per-worker **sum**. It is the "placement rule that places no
    ///   rule" failure `RungSiteRequirement` already rejects one config over.
    /// - **Present on any other stat** would parse, validate and then be read by nothing, exactly as
    ///   a `max_body_mass` on a stat no [`Quarry`] resolves would.
    /// - **A `rung` on any other stat** is that same dead qualifier one field over.
    /// - **A `rung` naming no rung the ladder carries** — a typo, or a rung renamed out from under
    ///   the roster — would narrow the effect to a token nothing ever asks with, so the tool would
    ///   contribute [`NO_BUILD_GEAR`] on every build for ever and report nothing. It is checked
    ///   against `RungId::from_str`, the inverse of the spelling the
    ///   wire itself uses.
    /// - **A `rung` whose branch disagrees with the `branch` beside it** — `route:paved_road` under
    ///   `branch: "plant"` — is the same silence wearing a plausible face: both bounds are read
    ///   together and no build can satisfy the pair, so the effect is dead. A `branch` stays
    ///   **required** whatever the rung says, because the rung does not substitute for it: the two
    ///   are read as a pair everywhere, and inferring one from the other would put a second
    ///   authority on which web a tool serves.
    fn validate_build_branch(
        id: &str,
        index: usize,
        effect: &EquipmentEffect,
    ) -> Result<(), EquipmentConfigError> {
        Self::validate_build_rung(id, index, effect)?;
        match (effect.stat, effect.branch) {
            (EquipmentStat::BuildWork, None) => Err(EquipmentConfigError::InvalidRoster {
                reason: format!(
                    "item '{id}' declares effect[{index}] `build_work` with no `branch` - an \
                     unqualified build tool would serve BOTH food webs, so a hoe would speed a \
                     Tame; name \"plant\" or \"animal\""
                ),
            }),
            // **The take's twin of the arm above**: an unqualified take tool would lift every
            // deposit branch at once, so an axe would reach a stone scatter.
            (EquipmentStat::DepositTake, None) => Err(EquipmentConfigError::InvalidRoster {
                reason: format!(
                    "item '{id}' declares effect[{index}] `deposit_take` with no `branch` - an \
                     unqualified take tool would serve BOTH deposit branches, so an axe would cut \
                     stone; name \"forestry\" or \"extraction\""
                ),
            }),
            (stat, Some(branch)) if !stat.is_rung_scoped() => {
                Err(EquipmentConfigError::InvalidRoster {
                    reason: format!(
                        "item '{id}' gives effect[{index}] ({stat:?}) a `branch` of \"{}\", but only \
                         `build_work` and `deposit_take` are resolved against a food web - the \
                         qualifier would be silently ignored",
                        branch.as_str()
                    ),
                })
            }
            _ => Ok(()),
        }
    }

    /// The `rung` half of [`Self::validate_build_branch`], split out so each refusal names the one
    /// thing it found rather than one arm answering for three different breakages.
    fn validate_build_rung(
        id: &str,
        index: usize,
        effect: &EquipmentEffect,
    ) -> Result<(), EquipmentConfigError> {
        let Some(declared) = effect.rung.as_deref() else {
            return Ok(());
        };
        if !effect.stat.is_rung_scoped() {
            return Err(EquipmentConfigError::InvalidRoster {
                reason: format!(
                    "item '{id}' gives effect[{index}] ({:?}) a `rung` of {declared:?}, but only \
                     `build_work` and `deposit_take` are resolved against a rung - the qualifier \
                     would be silently ignored",
                    effect.stat
                ),
            });
        }
        let Ok(rung) = declared.parse::<RungId>() else {
            return Err(EquipmentConfigError::InvalidRoster {
                reason: format!(
                    "item '{id}' bounds effect[{index}] `build_work` to rung {declared:?}, which is \
                     not a rung id - spell it `<branch>:<rung>`"
                ),
            });
        };
        match effect.branch {
            Some(branch) if branch != rung.branch => Err(EquipmentConfigError::InvalidRoster {
                reason: format!(
                    "item '{id}' bounds effect[{index}] `build_work` to rung {declared:?} (the {} \
                     branch) under `branch` {:?} - the two bounds are read together, so no build \
                     could ever satisfy both and the tool would be dead config",
                    rung.branch.as_str(),
                    branch.as_str()
                ),
            }),
            // A missing `branch` is the caller's own refusal below, and it stays that refusal: a
            // rung does not substitute for the branch it sits on.
            _ => Ok(()),
        }
    }

    fn require_positive(field: String, value: f32) -> Result<(), EquipmentConfigError> {
        if !value.is_finite() || value <= 0.0 {
            return Err(EquipmentConfigError::Invalid {
                field,
                constraint: "be finite and greater than 0".to_string(),
                value: value.to_string(),
            });
        }
        Ok(())
    }

    /// The item table's ids, for a refusal message.
    fn item_ids_for_message(&self) -> String {
        self.items
            .keys()
            .map(|id| id.as_str())
            .collect::<Vec<_>>()
            .join(", ")
    }

    /// **The roster's own invariants.** A broken roster is a boot panic
    /// (`.claude/rules/core_sim/config-loading.md`), because every one of these breakages ends with
    /// a party priced at a tier nobody chose:
    ///
    /// - **ids are unique** — otherwise `kit_definition` silently picks the first of two, and which
    ///   one a command got would depend on file order.
    /// - **a kit lists at least one job** — a kit that can be sent on nothing is dead config, and
    ///   the roster is the client's picker list.
    /// - **each default names a real kit** — [`Self::default_kit`] is infallible by construction, so
    ///   this is what makes that `expect` a statement rather than a hope.
    /// - **each default covers its own job** — a `forage` default the forage verb would itself
    ///   refuse would fail every gather assignment at the command boundary.
    ///
    /// - **every `uses` entry names a real item** — this used to be free: the retired `KitComponent`
    ///   enum's variants *were* the JSON block keys, so a bad name could not deserialize. An item id
    ///   is a string, so the guarantee has to be bought back here or a typo would silently ship a kit
    ///   that grants nothing and wears nothing.
    fn validate_roster(&self) -> Result<(), EquipmentConfigError> {
        for (index, kit) in self.kits.iter().enumerate() {
            if self.kits[..index].iter().any(|prior| prior.id == kit.id) {
                return Err(EquipmentConfigError::InvalidRoster {
                    reason: format!("duplicate kit id '{}'", kit.id),
                });
            }
            if kit.jobs.is_empty() {
                return Err(EquipmentConfigError::InvalidRoster {
                    reason: format!("kit '{}' lists no jobs — it can be sent on nothing", kit.id),
                });
            }
            for item in &kit.uses {
                if !self.items.contains_key(item) {
                    return Err(EquipmentConfigError::UnknownItem {
                        kit: kit.id.clone(),
                        item: item.clone(),
                        available: self.item_ids_for_message(),
                    });
                }
            }
        }
        for job in KitJob::ALL {
            let id = self.default_kit_id(job);
            let Some(definition) = self.kit_definition(id) else {
                return Err(EquipmentConfigError::InvalidRoster {
                    reason: format!(
                        "default_kits.{} names '{}', which is not in the roster",
                        job.as_str(),
                        id
                    ),
                });
            };
            if !definition.jobs.contains(&job) {
                return Err(EquipmentConfigError::InvalidRoster {
                    reason: format!(
                        "default_kits.{} names '{}', whose jobs do not include {}",
                        job.as_str(),
                        id,
                        job.as_str()
                    ),
                });
            }
        }
        Ok(())
    }
}

#[derive(Debug, Error)]
pub enum EquipmentConfigError {
    #[error("failed to read equipment config from {path:?}: {source}")]
    Read {
        path: PathBuf,
        #[source]
        source: io::Error,
    },
    #[error("failed to parse equipment config: {0}")]
    Parse(#[from] serde_json::Error),
    #[error("invalid equipment config: `{field}` must {constraint}, got {value}")]
    Invalid {
        field: String,
        constraint: String,
        value: String,
    },
    /// A roster the sim cannot resolve a kit through — see [`EquipmentConfig::validate_roster`].
    /// Carries the same weight as [`Self::Invalid`]: a file that is there and wrong.
    #[error("invalid equipment kit roster: {reason}")]
    InvalidRoster { reason: String },
    /// **A kit naming an item the table does not carry.** Its own variant rather than an
    /// `InvalidRoster` string because it is the one check that *replaces* a guarantee the retired
    /// `KitComponent` enum gave for free at parse time — naming it makes the debt visible, and lets
    /// the message list what there actually is for the typo that caused it.
    #[error("kit '{kit}' uses '{item}', which is not an item — the table carries {available}")]
    UnknownItem {
        kit: String,
        item: String,
        available: String,
    },
}

impl ConfigLoadError for EquipmentConfigError {
    /// Only a genuinely absent file is a benign absence; every other variant is a file that is
    /// there and wrong, which the boot loader refuses to paper over with the builtin.
    fn is_not_found(&self) -> bool {
        matches!(self, Self::Read { source, .. } if source.kind() == io::ErrorKind::NotFound)
    }
}

/// **What one kit grants a party at one state of wear** — the output of
/// [`EquipmentConfig::resolve_kit_tiers`], and the shape both the world-level kit roster and the
/// per-band kit readout are built from.
///
/// A plain value with no config in it: everything here has already been resolved, so a consumer
/// renders these numbers rather than re-deriving them.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ResolvedKitTiers {
    /// A hunter's combat `attack` under this kit — the numerator of the landing chance against
    /// a herd's `defense`. **Unbounded**: see [`Self::attack_min_body_mass`].
    pub attack: f32,
    /// Per-hunter HUNT haul rate (biomass/turn) — the sled's tier. **A PEN IS COLLECTED ON THIS
    /// ONE TOO**: carry is a fact about the people and their gear, not about the ground they stand
    /// on (issue #543), so a keeper and a stalker with the same kit haul the same.
    pub hunt_carry_per_worker_biomass: f32,
    /// Per-gatherer throughput (biomass/turn, **before** the tile's seasonal weight) — the baskets'.
    pub forage_carry_per_worker_biomass: f32,
    /// **How many workers this kit can equip for a HUNT haul out of what the band holds** — see
    /// [`EquipmentConfig::carry_saturating_crew`]. The cap on the *bonus* half of
    /// [`Self::hunt_carry_per_worker_biomass`]; without it a single sled prices a whole party.
    pub hunt_carry_saturating_crew: u32,
    /// The gather twin of [`Self::hunt_carry_saturating_crew`].
    pub forage_carry_saturating_crew: u32,
    /// **What a hunter holding none of this kit's gear hauls** — the `bare` half of the closed form
    /// ([`EquipmentConfig::unequipped_reference`]). `12.0` today, and *not* to be assumed equal to
    /// the caller's `labor_config` lever: see that function.
    pub hunt_carry_bare_per_worker_biomass: f32,
    /// The gather twin of [`Self::hunt_carry_bare_per_worker_biomass`]. `1.6` today.
    pub forage_carry_bare_per_worker_biomass: f32,
    /// The sight range each posted scout vantage reveals at — the wayfinding gear's. A distance in
    /// tiles, carried as `f32` because the effects axis is continuous; the reveal path rounds.
    pub scout_vantage_range: f32,
    /// **The per-turn observation radius a DETACHED PARTY carrying this kit maps at** — the
    /// wayfinding gear's, read one observer over from [`Self::scout_vantage_range`] and with its own
    /// bare value (see [`EquipmentStat::ExpeditionSightRange`]). A distance in tiles, `f32` for the
    /// same reason; `advance_expeditions` rounds.
    pub expedition_sight_range: f32,
    /// **The range of quarry [`Self::attack`] applies to**, by body mass.
    /// [`UNBOUNDED_BODY_MASS`] on either end means no bound there. Outside the range the kit grants
    /// no attack at all and the party falls back to the bare hand's.
    pub attack_min_body_mass: f32,
    /// See [`Self::attack_min_body_mass`].
    pub attack_max_body_mass: f32,
    /// What this kit multiplies the quarry's own `wariness` by at the retreat. `1.0` is neutral.
    pub dispersion: f32,
    /// What this kit multiplies the hunt's baseline injury hazard by. `1.0` is neutral.
    pub exposure: f32,
    /// **The extra work one worker carrying this kit delivers per turn on a build, ON
    /// [`Self::build_work_branch`]** (`docs/plan_standing_upkeep.md` §4.8 — it is added to the
    /// crew's output, never subtracted from the job). [`NO_BUILD_GEAR`] (`0.0`) is neutral — the
    /// reading of every kit that carries no build tool.
    pub build_work_per_worker: f32,
    /// **WHICH FOOD WEB [`Self::build_work_per_worker`] IS FOR** — `None` when the kit carries
    /// nothing live that helps any build, in which case the worth beside it is the neutral.
    ///
    /// **The two are read as a pair, and a consumer that reads the worth alone is wrong.** A hoe
    /// adds `+0.5` per worker per turn to a Cultivate and nothing at all to a `Tame`, so a picker
    /// quoting the worth against the wrong web quotes an uplift the sim will never pay — the same class of defect as a
    /// kit picker asking a snare whether it can hurt a Red Deer and reading its unbounded `attack`.
    pub build_work_branch: Option<BranchId>,
    /// **WHICH RUNG OF THAT WEB [`Self::build_work_per_worker`] IS FOR** — `None` when the kit's
    /// build tool serves every rung on its branch, which is every kit that ships today.
    ///
    /// **Read it TOGETHER with the worth and the branch, exactly as the branch is** — the three are
    /// one statement, and a consumer that renders the number without both bounds promises an uplift
    /// on jobs the sim pays nothing for. A stone-dressing tool worth `2.0` is worth `2.0` on a
    /// `pave` and [`NO_BUILD_GEAR`] on the `grade` that has to happen first.
    ///
    /// **A `RungId` rather than the declared string**, so this stays a
    /// `Copy` value of resolved numbers and the wire spells the rung through the one
    /// `RungId::wire_key` every other rung token on the wire uses.
    pub build_work_rung: Option<RungId>,
}

/// **"This end of the attack's mass window is not bounded"** — `0`, which is both the FlatBuffers
/// default and what every weapon but the passive device ships. Named because a `0` beside a body
/// mass otherwise reads as *"applies to animals of zero mass"*, which is the opposite of unbounded.
pub const UNBOUNDED_BODY_MASS: f32 = 0.0;

/// Handle for accessing the TOE configuration.
#[derive(Resource, Debug, Clone)]
pub struct EquipmentConfigHandle(pub Arc<EquipmentConfig>);

impl EquipmentConfigHandle {
    pub fn new(config: Arc<EquipmentConfig>) -> Self {
        Self(config)
    }

    pub fn get(&self) -> Arc<EquipmentConfig> {
        Arc::clone(&self.0)
    }

    pub fn replace(&mut self, config: Arc<EquipmentConfig>) {
        self.0 = config;
    }

    /// **The handle a FIXTURE inserts when its world needs bands that own gear** —
    /// [`EquipmentConfig::for_a_stocked_fixture`] in the shape a test `App` takes.
    ///
    /// `Default` is the *shipped* config, which since `start_stock_fraction` went to `0.0` spawns a
    /// band owning nothing. A fixture that wants the old opening has to **say so**, and this is how
    /// it says it in one line.
    pub fn for_a_stocked_fixture() -> Self {
        Self(Arc::new(EquipmentConfig::for_a_stocked_fixture()))
    }
}

impl Default for EquipmentConfigHandle {
    fn default() -> Self {
        Self(EquipmentConfig::builtin())
    }
}

/// Metadata about the TOE configuration source.
#[derive(Resource, Debug, Clone, Default)]
pub struct EquipmentConfigMetadata {
    path: Option<PathBuf>,
}

impl EquipmentConfigMetadata {
    pub fn new(path: Option<PathBuf>) -> Self {
        Self { path }
    }

    pub fn path(&self) -> Option<&PathBuf> {
        self.path.as_ref()
    }

    pub fn set_path(&mut self, path: Option<PathBuf>) {
        self.path = path;
    }
}

/// Load TOE configuration from environment (`EQUIPMENT_CONFIG_PATH`) or the default data path. The
/// file is **validated** before it can reach the sim, and a broken invariant is as fatal as a parse
/// error. Only an absent *default* path falls back to the builtin; a present-but-broken file, or an
/// `EQUIPMENT_CONFIG_PATH` that names a missing or broken file, is a boot panic — see
/// [`crate::config_load::resolve_config`].
pub fn load_equipment_config_from_env() -> (Arc<EquipmentConfig>, EquipmentConfigMetadata) {
    let (config, source) = load_config_from_env(
        "EQUIPMENT_CONFIG_PATH",
        "equipment_config",
        "src/data/equipment.json",
        EquipmentConfig::builtin,
        EquipmentConfig::from_file,
    );
    (config, EquipmentConfigMetadata::new(source))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::combat::RangeBand;
    use crate::components::BandEquipment;
    use crate::ladder_ids::shipped;

    /// A band holding `spears` spears and nothing else, and the `big_game` kit that reaches for them.
    fn spears_and_the_kit(spears: u32) -> (Arc<EquipmentConfig>, BandEquipment, KitChoice) {
        const SPEARS: &str = "spears";
        let config = EquipmentConfig::builtin();
        let kit = config
            .kit("big_game")
            .expect("the shipped roster carries big_game");
        let tier = config
            .item(SPEARS)
            .expect("the shipped roster carries spears")
            .default_tier()
            .id
            .clone();
        let mut wear = BandEquipment::default();
        wear.stock(SPEARS, spears, &tier, None);
        (config, wear, kit)
    }

    /// One hunt row on its own herd, claiming `workers` hands at `priority`.
    fn a_hunt_row(
        kit: &KitChoice,
        herd: &str,
        workers: f32,
        priority: crate::components::SourcePriority,
    ) -> KittedRow {
        KittedRow {
            kit: kit.clone(),
            claim: workers,
            priority,
            source: Some(crate::components::LaborTarget::Hunt {
                fauna_id: herd.to_string(),
                floor: crate::DEFAULT_ESCAPEMENT_FLOOR,
                move_with_herd: false,
                leave_kill: false,
            }),
        }
    }

    /// ⛔ **A TAKE KIT'S ITEMS SETTLE BY THE ROW'S PRIORITY** (`docs/plan_site_crews.md` §2.3) — the
    /// playtest band: a High boar hunt of 4 and a Normal sheep hunt of 2 on the stalking kit, over
    /// five spears. The High row is armed in full and the Normal one takes what is left: **4 and
    /// 1**, where the head-count split gave 3.3 and 1.7. **Both row orders**, so the rank decides
    /// and not the position.
    #[test]
    fn a_take_kits_items_settle_high_first_whichever_row_comes_first() {
        use crate::components::SourcePriority;
        const FIVE_SPEARS: u32 = 5;
        let (config, wear, kit) = spears_and_the_kit(FIVE_SPEARS);
        let boar = a_hunt_row(&kit, "boar", 4.0, SourcePriority::High);
        let sheep = a_hunt_row(&kit, "sheep", 2.0, SourcePriority::Normal);
        for boar_first in [true, false] {
            let rows = if boar_first {
                vec![boar.clone(), sheep.clone()]
            } else {
                vec![sheep.clone(), boar.clone()]
            };
            let budget = BandItemBudget::of_rows(rows.clone());
            let units_of = |herd: &str| {
                let row = budget.row_of(rows.iter().find(|row| {
                    matches!(&row.source, Some(crate::components::LaborTarget::Hunt { fauna_id, .. }) if fauna_id == herd)
                })
                .and_then(|row| row.source.as_ref())
                .expect("the fixture row"));
                budget.units_for_row("spears", row, &wear, &config)
            };
            assert_eq!(
                (units_of("boar"), units_of("sheep")),
                (4.0, 1.0),
                "the High boar row is armed in full and the Normal sheep row gets the one left                  (boar listed first: {boar_first})"
            );
        }
    }

    /// **Inside one tier, whole units by LARGEST REMAINDER on head count** — the pro-rata rule, now
    /// in whole spears. Two Normal rows of 3 and 2 over four spears have quotas 2.4 and 1.6: the
    /// floors hand out three and the last goes to the larger remainder, so **2 and 2** rather than
    /// the 2.4 / 1.6 a continuous split gives. An exact tie (2 and 2 over three) goes to the earlier
    /// row.
    #[test]
    fn a_short_tier_splits_whole_units_by_largest_remainder() {
        use crate::components::SourcePriority;
        let (config, wear, kit) = spears_and_the_kit(4);
        let budget = BandItemBudget::of_rows(vec![
            a_hunt_row(&kit, "first", 3.0, SourcePriority::Normal),
            a_hunt_row(&kit, "second", 2.0, SourcePriority::Normal),
        ]);
        assert_eq!(
            (
                budget.units_for_row("spears", 0, &wear, &config),
                budget.units_for_row("spears", 1, &wear, &config)
            ),
            (2.0, 2.0),
            "the fourth spear goes to the larger remainder (0.6 against 0.4)"
        );

        let (config, wear, kit) = spears_and_the_kit(3);
        let budget = BandItemBudget::of_rows(vec![
            a_hunt_row(&kit, "first", 2.0, SourcePriority::Normal),
            a_hunt_row(&kit, "second", 2.0, SourcePriority::Normal),
        ]);
        assert_eq!(
            (
                budget.units_for_row("spears", 0, &wear, &config),
                budget.units_for_row("spears", 1, &wear, &config)
            ),
            (2.0, 1.0),
            "an exact tie goes to the earlier row"
        );
    }
    use crate::creatures_config::CreaturesConfig;

    /// The shipped item ids. Named here rather than inlined so a rename shows up as a compile-adjacent
    /// diff in one place — the *sim* never spells an item, it resolves stats and quanta.
    const SPEARS: &str = "spears";
    const SLED: &str = "sled";
    const BASKETS: &str = "baskets";
    const TRAPS: &str = "traps";
    /// The animal web's build tool — a long bone staff, and the halters and butchering stone a
    /// keeper works a beast with. It replaced `hurdles`, which became a **material**
    /// (`docs/plan_standing_upkeep.md` §2.7): a fence panel stays in the ground, so it is spent by
    /// the `animal:pen` rung rather than carried to the next job.
    const CROOK: &str = "crook";

    fn item<'a>(config: &'a EquipmentConfig, id: &str) -> &'a ItemDefinition {
        config
            .item(id)
            .unwrap_or_else(|| panic!("the shipped roster must carry '{id}'"))
    }

    /// The **equipped** value an item's DEFAULT TIER declares for a stat — panics if it declares
    /// the other side, so a test cannot silently assert against the wrong side of a cliff.
    fn equipped_of(config: &EquipmentConfig, id: &str, stat: EquipmentStat) -> f32 {
        let tier = item(config, id).default_tier();
        match tier.effects.iter().find(|e| e.stat == stat).map(|e| e.tier) {
            Some(EffectTier::Equipped(value)) => value,
            other => panic!("'{id}' declares {other:?} for {stat:?}, not an equipped tier"),
        }
    }

    /// The **unequipped** value an item declares for a stat, on its SHARED effects. Same strictness,
    /// other side — and the other home, because an unequipped value is true of every tier at once.
    #[allow(dead_code)] // the shipped roster's only unequipped sides are read by the pen/vantage tests
    fn unequipped_of(config: &EquipmentConfig, id: &str, stat: EquipmentStat) -> f32 {
        match item(config, id).shared_effect(stat) {
            Some(EffectTier::Unequipped(value)) => value,
            other => panic!("'{id}' declares {other:?} for {stat:?}, not an unequipped tier"),
        }
    }

    /// A synthetic kit over exactly these items — lets a test name a loadout the shipped roster does
    /// not offer (spears without a sled, spears *with* traps) without editing `equipment.json`.
    fn kit_of(items: &[&str]) -> KitChoice {
        KitChoice {
            id: Arc::from("test"),
            uses: items.iter().map(|id| Arc::from(*id)).collect(),
        }
    }

    /// A band that owns one unworn unit of everything a kit carries — the reference ledger, and
    /// **not** `Default`, which since the count slice means *owns nothing*.
    fn fresh() -> BandEquipment {
        BandEquipment::start_stocked(&EquipmentConfig::builtin())
    }

    /// A band owning exactly `count` units of each named item, unworn, at the default tier.
    fn owning(config: &EquipmentConfig, stock: &[(&str, u32)]) -> BandEquipment {
        let mut wear = BandEquipment::default();
        for (item, count) in stock {
            let tier = config
                .item(item)
                .expect("test names a real item")
                .default_tier()
                .id
                .clone();
            wear.stock(item, *count, &tier, None);
        }
        wear
    }

    /// **The partition is by ITEM SET, and the shortfall is PER ITEM.**
    ///
    /// Ten hunters, five spears, ten sleds: five people hold both and five hold only the sled. The
    /// two shortfalls are independent, which is the whole reason coverage is resolved per item
    /// rather than as one "how equipped is this party" scalar.
    #[test]
    fn gear_partitions_a_party_into_crews_by_what_each_run_holds() {
        let config = EquipmentConfig::builtin();
        let kit = kit_of(&[SPEARS, SLED]);
        let wear = owning(&config, &[(SPEARS, 5), (SLED, 10)]);

        let coverage = config.coverage(&kit, 10.0, &wear);
        let crews = coverage.crews();

        assert_eq!(crews.len(), 2, "two distinct loadouts, so two crews");
        assert_eq!(crews[0].workers, 5.0);
        assert_eq!(
            crews[0].kit.uses().collect::<Vec<_>>(),
            vec![SPEARS, SLED],
            "the best-equipped crew comes first and holds everything"
        );
        assert_eq!(crews[1].workers, 5.0);
        assert_eq!(
            crews[1].kit.uses().collect::<Vec<_>>(),
            vec![SLED],
            "the shortfall is in spears alone - the sleds reach everybody"
        );
        assert_eq!(coverage.workers_holding(SPEARS), 5.0);
        assert_eq!(coverage.workers_holding(SLED), 10.0);
        assert!(!coverage.is_uniform());
    }

    /// **A fully-equipped party and a fully-bare one are BOTH one crew**, and a caller must never
    /// have to tell "no crews" from "one crew holding nothing".
    ///
    /// The bare arm is the one that matters: it is what a band whose spears have all broken sends
    /// out, and it has to be a crew with people in it or the hunt resolves against an empty force.
    #[test]
    fn a_uniform_party_is_one_crew_whether_it_is_armed_or_bare() {
        let config = EquipmentConfig::builtin();
        let kit = kit_of(&[SPEARS]);

        let armed = config.coverage(&kit, 8.0, &owning(&config, &[(SPEARS, 8)]));
        assert!(armed.is_uniform());
        assert_eq!(armed.crews()[0].workers, 8.0);
        assert_eq!(
            armed.crews()[0].kit.uses().collect::<Vec<_>>(),
            vec![SPEARS]
        );

        let bare = config.coverage(&kit, 8.0, &owning(&config, &[]));
        assert!(bare.is_uniform());
        assert_eq!(bare.crews()[0].workers, 8.0, "the unarmed still go");
        assert!(
            bare.crews()[0].kit.uses().next().is_none(),
            "holding nothing, but holding it as a crew"
        );
        assert_eq!(
            bare.crews()[0].kit.id(),
            kit.id(),
            "still the kit they chose"
        );
    }

    /// **Surplus arms nobody extra.** Twenty spears and eight hunters is eight armed hunters and
    /// twelve spears in reserve — the reserve is what the *next* break spends, not more attack now.
    #[test]
    fn surplus_units_are_reserve_rather_than_extra_coverage() {
        let config = EquipmentConfig::builtin();
        let kit = kit_of(&[SPEARS]);
        let coverage = config.coverage(&kit, 8.0, &owning(&config, &[(SPEARS, 20)]));

        assert!(coverage.is_uniform());
        assert_eq!(coverage.workers_holding(SPEARS), 8.0);
    }

    /// **A spent unit arms nobody, so the cliff arrives ONE PERSON AT A TIME.**
    ///
    /// This is the graded disarmament falling out of the counts rather than being built: the band
    /// below owns three spears and has worn one out, so the next hunt goes out two armed and one
    /// bare-handed instead of flipping the whole party at once.
    #[test]
    fn a_worn_out_unit_stops_covering_anyone() {
        let config = EquipmentConfig::builtin();
        let kit = kit_of(&[SPEARS]);
        let mut wear = owning(&config, &[(SPEARS, 3)]);
        let spears = config.item(SPEARS).expect("spears ship");

        // Exactly one whole unit's worth of USES — the charge is `uses × wear.amount`, so a unit's
        // life is its durability measured in the item's own quantum, not in condition.
        wear.wear_item(
            &config,
            SPEARS,
            WearQuantum::Strike,
            spears.default_tier().starting_durability / spears.headline_wear().amount,
        );

        assert_eq!(wear.live_units(SPEARS, &config), 2, "one unit retired");
        let coverage = config.coverage(&kit, 3.0, &wear);
        assert_eq!(coverage.crews().len(), 2);
        assert_eq!(coverage.workers_holding(SPEARS), 2.0);
        assert_eq!(
            coverage.crews()[1].workers,
            1.0,
            "one hunter dropped to bare hands, not the whole party"
        );
    }

    /// **THE TRAPPING KIT'S WHOLE CLAIM, IN ONE PLACE.**
    ///
    /// The passive device — snares, nets, weirs, one item, because at this game's abstraction they
    /// are one thing: something you set down, walk away from, and come back to. Its advantage is
    /// **not being seen**: `dispersion 0` means nothing bolts, so the party keeps everything it
    /// reaches, and against a `wariness 0.75` warren that is the whole 4× gap over a spear party.
    ///
    /// **Its `attack` is the spear's own number, deliberately.** At 0.13–0.67 kg the weapon is not
    /// what is scarce, so the device must not win by hitting harder — it wins by not scaring
    /// anything, and `max_body_mass` is what keeps it off everything else.
    #[test]
    fn the_trapping_kit_wins_by_not_being_seen_on_quarry_it_can_hold() {
        let equipment = EquipmentConfig::builtin();
        let trapping = equipment
            .kit("trapping")
            .expect("the roster ships trapping");
        let intrinsic = CreaturesConfig::builtin().person();
        let fresh = fresh();

        // **THE ATTACK IS BOUNDED BY THE QUARRY'S MASS, and that is the whole of what keeps a trap
        // line from being a universal upgrade.** A flat attack shipped once and cleared a Red Deer's
        // `defense 1` exactly as it cleared a rabbit's `0`.
        const A_HARE: f32 = 0.6; // inside the bound
        const A_DEER: f32 = 15.0; // far outside it
        assert!(
            equipment
                .hunter_profile_against(intrinsic, &trapping, &fresh, A_HARE)
                .attack
                > intrinsic.attack,
            "traps must actually kill what they can hold, or the kit is a decoy"
        );
        assert_eq!(
            equipment
                .hunter_profile_against(intrinsic, &trapping, &fresh, A_DEER)
                .attack,
            intrinsic.attack,
            "above the bound the item grants NOTHING — the party is bare-handed and the fight's own \
             gate refuses the hunt, with no 'cannot trap that' branch anywhere"
        );
        assert_eq!(
            equipment.dispersion(&trapping, &fresh),
            0.0,
            "nothing runs up to the animal, so nothing scatters"
        );
        assert_eq!(
            equipment.exposure(&trapping, &fresh),
            0.0,
            "a stand-off instrument wears out INSTEAD of its user getting hurt"
        );

        // **The sled it also carries must not undo any of that.** Carry gear declares none of the
        // three multipliers, and `multiplier()` folds only what its live items DECLARE — the clause
        // that would otherwise drag dispersion back to the neutral 1.0 and make traps inert.
        assert!(
            trapping.uses().any(|item| item == SLED),
            "the fixture is vacuous unless the trapping kit really carries a second item"
        );

        // ...whereas a kit that DOES put hands in reach resolves loud and exposed, because the
        // multipliers take the MAX of what is declared. Synthetic: nothing shipped pairs them.
        let both = kit_of(&[SPEARS, TRAPS]);
        assert_eq!(
            equipment.dispersion(&both, &fresh),
            1.0,
            "throwing spears scares the herd however many traps you also set"
        );
        assert_eq!(
            equipment.exposure(&both, &fresh),
            1.0,
            "and puts you in reach of it — the trap's stand-off is not inherited for free"
        );
    }

    /// The shipped carrier table, so this module's unit tests do not restate a number that lives
    /// in `expedition_config.json`.
    fn shipped_carry() -> crate::carry::CarryConfig {
        crate::expedition_config::ExpeditionConfig::builtin()
            .carry
            .clone()
    }

    /// The shipped **no-equipment** haul — the porter's lift.
    fn baseline_haul_rate() -> f32 {
        crate::carry::per_worker_carry(&shipped_carry())
    }

    /// The shipped sled's lift - its own `hunt_carry` on the default tier, which a held sled makes
    /// of a worker.
    fn sled_lift() -> f32 {
        equipped_of(&EquipmentConfig::builtin(), SLED, EquipmentStat::HuntCarry)
    }

    /// The shipped **no-equipment** gather baseline — `labor_config.json`'s
    /// `forage.per_worker_biomass_capacity`, for the same reason.
    fn baseline_gather_rate() -> f32 {
        crate::labor_config::LaborConfig::builtin()
            .forage
            .per_worker_biomass_capacity
    }

    #[test]
    fn builtin_config_ships_all_three_kits() {
        let config = EquipmentConfig::builtin();
        assert_eq!(equipped_of(&config, SPEARS, EquipmentStat::Attack), 20.0);
        assert!(item(&config, SPEARS).default_tier().starting_durability > 0.0);
        assert!(item(&config, SPEARS).headline_wear().amount > 0.0);
        assert!(sled_lift() > 0.0);
        assert!(item(&config, SLED).headline_wear().amount > 0.0);
        assert!(equipped_of(&config, BASKETS, EquipmentStat::ForageCarry) > 0.0);
        assert!(item(&config, BASKETS).headline_wear().amount > 0.0);
    }

    /// **The equipped tier must beat the unequipped one on ALL THREE axes** — a "kit" that made you
    /// worse is incoherent. The three unequipped tiers live in the configs that own them, so this is
    /// the one place the files are compared.
    #[test]
    fn every_equipped_tier_beats_its_unequipped_tier() {
        let equipment = EquipmentConfig::builtin();
        let bare_attack = CreaturesConfig::builtin().person().attack;
        assert!(
            equipped_of(&equipment, SPEARS, EquipmentStat::Attack) > bare_attack,
            "the hunting kit must raise attack above the bare-handed {bare_attack}"
        );
        assert!(
            sled_lift() > baseline_haul_rate(),
            "the sled must raise the hunt's haul rate above the bare-armed tier"
        );
        assert!(
            equipped_of(&equipment, BASKETS, EquipmentStat::ForageCarry) > baseline_gather_rate(),
            "baskets must raise the gather rate above the bare-handed tier"
        );
    }

    /// **The two carries want different SHAPES, not merely different numbers** (§4.8). Forage is
    /// *containment*-bound — a handful against a basketful — so its drop is the harsher one; the hunt
    /// is *transport*-bound, and a sledless party can always drag something. Asserted as the ordering
    /// between the two ratios, with a liveness assertion on each ratio so a kit whose tiers collapsed
    /// to equal cannot satisfy it vacuously.
    #[test]
    fn losing_your_baskets_costs_proportionally_more_than_losing_your_sled() {
        let equipment = EquipmentConfig::builtin();
        let sled_ratio = sled_lift() / baseline_haul_rate();
        let basket_ratio =
            equipped_of(&equipment, BASKETS, EquipmentStat::ForageCarry) / baseline_gather_rate();
        assert!(
            sled_ratio > 1.0,
            "the sled must be live at all: ratio {sled_ratio}"
        );
        assert!(
            basket_ratio > 1.0,
            "baskets must be live at all: ratio {basket_ratio}"
        );
        assert!(
            basket_ratio > sled_ratio,
            "containment must bite harder than transport: baskets ×{basket_ratio} vs sled ×{sled_ratio}"
        );
    }

    #[test]
    fn the_hunter_profile_swaps_only_the_attack_tier() {
        let equipment = EquipmentConfig::builtin();
        let bare = CreaturesConfig::builtin().person();
        let kitted = equipment.hunter_profile_unbounded(bare, &kit_of(&[SPEARS]), &fresh());
        assert_eq!(
            kitted.attack,
            equipped_of(&equipment, SPEARS, EquipmentStat::Attack)
        );
        // Defense/range/wariness are the Warrior kit's business, not the spear's.
        assert_eq!(kitted.defense, bare.defense);
        assert_eq!(kitted.range, RangeBand::Melee);
        assert_eq!(kitted.wariness, bare.wariness);
        // Unequipped is the intrinsic row itself — the tier it drops back to.
        assert_eq!(
            equipment.hunter_profile_unbounded(bare, &kit_of(&[]), &fresh()),
            bare
        );
    }

    #[test]
    fn each_carry_tier_resolves_to_one_of_exactly_two_rates() {
        let equipment = EquipmentConfig::builtin();
        let carry = shipped_carry();
        let hunt = baseline_haul_rate();
        let gather = baseline_gather_rate();
        assert_eq!(
            equipment.hunt_per_worker_biomass_capacity(&carry, &kit_of(&[SLED]), &fresh()),
            sled_lift()
        );
        assert_eq!(
            equipment.hunt_per_worker_biomass_capacity(&carry, &kit_of(&[]), &fresh()),
            hunt
        );
        assert_eq!(
            equipment.forage_per_worker_biomass_capacity(gather, &kit_of(&[BASKETS]), &fresh()),
            equipped_of(&equipment, BASKETS, EquipmentStat::ForageCarry)
        );
        assert_eq!(
            equipment.forage_per_worker_biomass_capacity(gather, &kit_of(&[]), &fresh()),
            gather
        );
    }

    /// **ONE KIT, ONE JOB, at the resolver seam** (§4.8) — the cross-check that would have caught the
    /// original defect, where the "carry kit" called baskets raised the *hunt's* haul and foraging
    /// got nothing. A dry basket must leave the hunt's tier untouched and a dry sled must leave the
    /// gather's untouched, so each resolver is swept across the other kit's state.
    #[test]
    fn a_dry_basket_does_not_touch_the_hunt_and_a_dry_sled_does_not_touch_the_gather() {
        let equipment = EquipmentConfig::builtin();
        let carry = shipped_carry();
        let gather = baseline_gather_rate();
        // Liveness on both sides: each kit really does move its own number...
        assert_ne!(
            equipment.hunt_per_worker_biomass_capacity(&carry, &kit_of(&[SLED]), &fresh()),
            equipment.hunt_per_worker_biomass_capacity(&carry, &kit_of(&[]), &fresh()),
            "the sled tier must be live, or the cross-check below is vacuous"
        );
        assert_ne!(
            equipment.forage_per_worker_biomass_capacity(gather, &kit_of(&[BASKETS]), &fresh()),
            equipment.forage_per_worker_biomass_capacity(gather, &kit_of(&[]), &fresh()),
            "the basket tier must be live, or the cross-check below is vacuous"
        );
        // ...and neither resolver can even be *asked* about the other item, because the two
        // are DIFFERENT THINGS (a sled is a carrier row, baskets declare `forage_carry`) and each
        // resolver names the one it wants. A kit holding only the other item supplies nothing for that stat, so the
        // answer falls to its declared unequipped tier — never to the other web's number.
        assert_eq!(
            equipment.hunt_per_worker_biomass_capacity(&carry, &kit_of(&[SLED]), &fresh()),
            sled_lift(),
            "an equipped sled hauls at the shipped rate whatever the baskets are doing"
        );
        assert_eq!(
            equipment.forage_per_worker_biomass_capacity(gather, &kit_of(&[BASKETS]), &fresh()),
            equipped_of(&equipment, BASKETS, EquipmentStat::ForageCarry),
            "equipped baskets gather at the shipped rate whatever the sled is doing"
        );
    }

    #[test]
    fn validate_rejects_a_kit_that_never_wears_out() {
        // `wear_per_kill = 0` would make a "consumable" kit eternal — the one value that silently
        // deletes the whole pressure this slice exists to create.
        let err = EquipmentConfig::from_json_str(&kit_json("0.0", "0.02", "100.0"))
            .expect_err("a zero wear rate is invalid");
        assert!(
            matches!(&err, EquipmentConfigError::Invalid { field, .. } if field == "items.spears.wear[0].amount"),
            "unexpected error: {err}"
        );
    }

    /// **AN ITEM MAY WEAR ON SEVERAL QUANTA, and each is charged over its own number** (issue #515).
    /// The **sled** is the case since the material half of the ladder landed: it is dragged on the
    /// range (`biomass_hauled`) and worked on the beast brought out of a pen and killed
    /// (`biomass_collected`), the second quantum having moved here when
    /// the hurdles became a material (`docs/plan_standing_upkeep.md` §2.7). The **crook** beside it
    /// is on two as well (`build_progress` and `upkeep_work`), so the shape has two exercisers.
    #[test]
    fn an_item_may_wear_on_more_than_one_quantum() {
        let config = EquipmentConfig::builtin();
        let gear = item(&config, SLED);
        assert!(
            gear.wears_on(WearQuantum::BiomassCollected)
                && gear.wears_on(WearQuantum::BiomassHauled),
            "the shipped sled must be charged for both the jobs it does"
        );
        // **The two rates are independent**, which is what lets either life be retuned without
        // moving the other — the same reason the pen's two quanta were split in the first place.
        assert!(
            gear.wear_for(WearQuantum::BiomassCollected)
                .expect("declared above")
                .amount
                > 0.0
                && gear
                    .wear_for(WearQuantum::BiomassHauled)
                    .expect("declared above")
                    .amount
                    > 0.0,
            "every declared quantum must cost something, or it is a dial that bills nothing"
        );
        // **A quantum the item does NOT declare answers `None`, and that is the cross-charging
        // guarantee**: a hunt landing blows finds no entry here, so a slaughter cannot blunt a spear.
        assert!(
            gear.wear_for(WearQuantum::Strike).is_none(),
            "an item must not be billable on a quantum it does not declare"
        );
    }

    /// **A QUANTUM DECLARED TWICE IS DEAD CONFIG** — `wear_for` answers the first match, so the
    /// second entry's amount is a dial a reader would reasonably believe is in play. `tiers`' own
    /// unique-id rule, one field over.
    #[test]
    fn validate_rejects_an_item_wearing_on_the_same_quantum_twice() {
        let mut json: serde_json::Value =
            serde_json::from_str(BUILTIN_EQUIPMENT_CONFIG).expect("the builtin parses");
        json["items"]["sled"]["wear"] = serde_json::json!([
            { "per": "biomass_hauled", "amount": 0.02 },
            { "per": "biomass_hauled", "amount": 9.0 },
        ]);
        let err = EquipmentConfig::from_json_str(&json.to_string())
            .expect_err("a duplicate quantum is invalid");
        assert!(
            matches!(&err, EquipmentConfigError::Invalid { field, .. }
                if field == "items.sled.wear[1].per"),
            "unexpected error: {err}"
        );
    }

    /// **AN ITEM NOTHING WEARS IS NOT CONSUMABLE**, so its role never steps down and the whole
    /// durability cliff is absent for it. The list made the empty case newly representable, so it is
    /// newly rejectable.
    #[test]
    fn validate_rejects_an_item_with_no_wear_entry_at_all() {
        let mut json: serde_json::Value =
            serde_json::from_str(BUILTIN_EQUIPMENT_CONFIG).expect("the builtin parses");
        json["items"]["spears"]["wear"] = serde_json::json!([]);
        let err = EquipmentConfig::from_json_str(&json.to_string())
            .expect_err("an item with no wear entry is invalid");
        assert!(
            matches!(&err, EquipmentConfigError::Invalid { field, .. }
                if field == "items.spears.wear"),
            "unexpected error: {err}"
        );
    }

    /// **THE BUILD AXIS IS RESOLVED LIKE THE TWO MULTIPLIERS** — the max of what a kit's live items
    /// declare, neutral when nothing does. Pinned here rather than only through a turn, because
    /// *"the hurdling kit builds faster"* also passes for a resolver that answers that kit's number
    /// for every kit.
    #[test]
    fn the_build_work_is_neutral_unless_a_live_item_declares_it() {
        let config = EquipmentConfig::builtin();
        let wear = crate::components::BandEquipment::start_stocked(&config);
        let hurdling = config
            .kit("hurdling")
            .expect("the shipped roster carries the hurdling kit");
        let big_game = config
            .kit("big_game")
            .expect("the shipped roster carries the stalking kit");
        assert!(
            config.build_work_per_worker(&hurdling, &wear, shipped::animal(), None) > NO_BUILD_GEAR,
            "the hurdling kit must declare a build contribution above neutral"
        );
        assert_eq!(
            config.build_work_per_worker(&big_game, &wear, shipped::animal(), None),
            NO_BUILD_GEAR,
            "a kit carrying nothing that helps a build must be exactly neutral"
        );
        // **A SPENT ITEM STOPS CONTRIBUTING IT**, the rule every other axis follows: the cliff is
        // flat-then-step-down, and the step down IS the neutral — `0.0` for a contribution added
        // to what a worker delivers, where it was `1.0` for the multiplier this replaced.
        let mut dry = wear.clone();
        dry.wear_item(&config, CROOK, WearQuantum::BuildProgress, f32::MAX / 2.0);
        assert_eq!(
            config.build_work_per_worker(&hurdling, &dry, shipped::animal(), None),
            NO_BUILD_GEAR,
            "a crook that has run dry must add nothing to what a builder delivers"
        );
    }

    /// ⛔ **A TOOL FOR THE OTHER WEB CONTRIBUTES EXACTLY NOTHING, AND TWO OF THEM DO NOT COMPOUND.**
    ///
    /// The three claims the `branch` qualifier exists to make, asserted together because each is
    /// vacuous alone: a branch filter that zeroed *everything* passes the two negatives, and a
    /// filter that was never applied passes the two positives.
    ///
    /// **The double-count arm is the one that forced the qualifier.** `build_work` is a per-worker
    /// **sum**, so an unqualified bundle carrying both tools would deliver `0.5 + 0.5` per worker on
    /// a plant build — twice what either tool is worth, on a job the crook does nothing for.
    #[test]
    fn a_build_tool_serves_its_own_web_and_two_of_them_do_not_compound() {
        let config = EquipmentConfig::builtin();
        let wear = crate::components::BandEquipment::start_stocked(&config);
        let tillage = config
            .kit("tillage")
            .expect("the shipped roster carries the tillage kit");
        let hurdling = config
            .kit("hurdling")
            .expect("the shipped roster carries the hurdling kit");

        let hoed_plant = config.build_work_per_worker(&tillage, &wear, shipped::plant(), None);
        let hurdled_animal =
            config.build_work_per_worker(&hurdling, &wear, shipped::animal(), None);
        assert!(
            hoed_plant > NO_BUILD_GEAR && hurdled_animal > NO_BUILD_GEAR,
            "**LIVENESS**: each builders kit must be worth something on its own web - hoes/plant \
             {hoed_plant}, crook/animal {hurdled_animal}"
        );
        assert_eq!(
            config.build_work_per_worker(&tillage, &wear, shipped::animal(), None),
            NO_BUILD_GEAR,
            "a hoe must take nothing off an animal build"
        );
        assert_eq!(
            config.build_work_per_worker(&hurdling, &wear, shipped::plant(), None),
            NO_BUILD_GEAR,
            "a crook must take nothing off a plant build"
        );

        // **A BUNDLE CARRYING BOTH TOOLS**, which no shipped kit is - the roster splits them
        // deliberately, and this is what says the split is not the only thing holding the
        // arithmetic together.
        let both = KitChoice {
            id: Arc::from("both"),
            uses: Arc::from(vec![Arc::from("hoes"), Arc::from(CROOK)]),
        };
        assert_eq!(
            config.build_work_per_worker(&both, &wear, shipped::plant(), None),
            hoed_plant,
            "a kit holding a hoe AND a crook must take ONE tool's worth off a plant build"
        );
        assert_eq!(
            config.build_work_per_worker(&both, &wear, shipped::animal(), None),
            hurdled_animal,
            "...and one tool's worth off an animal build"
        );
    }

    /// ⛔ **A `build_work` EFFECT WITH NO BRANCH FAILS TO LOAD** - the config-validation convention,
    /// and the door the qualifier exists to shut: an unqualified build tool applies to *both* webs
    /// silently, which is `config-loading.md`'s "looks live but isn't" in its most reassuring
    /// direction.
    #[test]
    fn validate_rejects_a_build_work_effect_with_no_branch() {
        let mut json: serde_json::Value =
            serde_json::from_str(BUILTIN_EQUIPMENT_CONFIG).expect("the builtin parses");
        let effect = &mut json["items"]["hoes"]["tiers"][0]["effects"][0];
        assert_eq!(
            effect["stat"], "build_work",
            "fixture: the first effect of the hoes' FIRST tier (`plain`, not the knapped `flint` \
             beside it) must be the build tool this test unqualifies"
        );
        effect
            .as_object_mut()
            .expect("an effect is an object")
            .remove("branch");
        let err = EquipmentConfig::from_json_str(&json.to_string())
            .expect_err("an unqualified build tool is invalid");
        assert!(
            matches!(&err, EquipmentConfigError::InvalidRoster { reason }
                if reason.contains("hoes") && reason.contains("branch")),
            "unexpected error: {err}"
        );
    }

    /// **A `deposit_take` EFFECT MUST NAME ITS BRANCH TOO** (#663) — an unqualified take tool would
    /// lift both deposit branches at once, so an axe would cut stone.
    #[test]
    fn validate_rejects_a_deposit_take_effect_with_no_branch() {
        let mut json: serde_json::Value =
            serde_json::from_str(BUILTIN_EQUIPMENT_CONFIG).expect("the builtin parses");
        let effect = &mut json["items"]["axe"]["tiers"][0]["effects"][0];
        assert_eq!(
            effect["stat"], "deposit_take",
            "fixture: the axe's first effect must be the take tool this test unqualifies"
        );
        let effect = effect.as_object_mut().expect("an effect is an object");
        effect.remove("branch");
        effect.remove("rung");
        let err = EquipmentConfig::from_json_str(&json.to_string())
            .expect_err("an unqualified take tool is invalid");
        assert!(
            matches!(&err, EquipmentConfigError::InvalidRoster { reason }
                if reason.contains("axe") && reason.contains("branch")),
            "unexpected error: {err}"
        );
    }

    /// **A WORKING'S DEFAULT KIT FOLLOWS THE RUNG IT HOLDS** — the tightest offered kit: `sledding`
    /// on both floors (its one item serves there, where the cutting kits carry a tool that does
    /// not), `woodcutting` on felling and coppice, `stonework` on the quarry. Derived from the
    /// roster's effects, so each case is the rule applied, not a table. `default_kits.extract` is
    /// only the `none` fall-back.
    #[test]
    fn a_workings_default_kit_is_the_tightest_offered_kit_for_its_held_rung() {
        let config = EquipmentConfig::builtin();
        for (rung, expected) in [
            (shipped::forestry_deadfall(), "sledding"),
            (shipped::extraction_gathering(), "sledding"),
            (shipped::forestry_felling(), "woodcutting"),
            (shipped::forestry_coppice(), "woodcutting"),
            (shipped::extraction_quarry(), "stonework"),
        ] {
            let default = config.extract_default_kit(rung.branch, &rung.wire_key());
            assert_eq!(
                default.id(),
                expected,
                "{} must default to {expected}",
                rung.wire_key()
            );
            assert!(
                config
                    .deposit_kits_for(rung.branch)
                    .iter()
                    .any(|offered| offered.id() == default.id()),
                "{}: the default is one of the kits the working offers",
                rung.wire_key()
            );
        }
        assert_eq!(
            config.default_kit(KitJob::Extraction).id(),
            "none",
            "the job default is the fall-back, not a branch's kit"
        );
        assert_eq!(
            config.default_kit(KitJob::Quarrywork).id(),
            "none",
            "the keepers are geared through the rung requirement, not a default kit"
        );
    }

    /// **A WORKING OFFERS EVERY TAKE KIT WHOSE ITEMS EACH SERVE ITS BRANCH** — a wood offers the sled
    /// kit and the woodcutting kit, a stone working the sled kit and the stone kit, in roster order;
    /// neither offers the other branch's cutting kit (the axe does nothing on stone, the wedges
    /// nothing on wood), and neither offers the itemless `none` as a take kit.
    #[test]
    fn a_working_offers_the_take_kits_whose_items_all_serve_its_branch() {
        let config = EquipmentConfig::builtin();
        let offered = |branch| -> Vec<String> {
            config
                .deposit_kits_for(branch)
                .iter()
                .map(|kit| kit.id().to_string())
                .collect()
        };
        assert_eq!(
            offered(shipped::forestry()),
            vec!["sledding", "woodcutting"]
        );
        assert_eq!(
            offered(shipped::extraction()),
            vec!["sledding", "stonework"]
        );
    }

    /// **TWO KITS FITTING ONE RUNG EQUALLY TIGHTLY IS NO ANSWER**, and the fall-back takes over
    /// rather than the roster order picking one.
    #[test]
    fn two_kits_fitting_one_rung_equally_fall_back_to_the_job_default() {
        let mut json: serde_json::Value =
            serde_json::from_str(BUILTIN_EQUIPMENT_CONFIG).expect("the builtin parses");
        json["kits"]
            .as_array_mut()
            .expect("kits is a list")
            .push(serde_json::json!({
                "id": "second_woodcutting",
                "display_name": "Second woodcutting kit",
                "jobs": ["extract"],
                "uses": ["sled", "axe"]
            }));
        let config = EquipmentConfig::from_json_str(&json.to_string()).expect("still valid");
        let felling = shipped::forestry_felling();
        assert!(config
            .deposit_kit_for(felling.branch, &felling.wire_key())
            .is_none());
        assert_eq!(
            config
                .extract_default_kit(felling.branch, &felling.wire_key())
                .id(),
            "none"
        );
    }

    /// A fixture kit carrying BOTH take tools — the harshest bundle for the scoping claims below,
    /// since each tool must still serve only its own rungs with the other in the same hands.
    fn both_take_tools() -> KitChoice {
        KitChoice {
            id: Arc::from("fixture_both_take_tools"),
            uses: Arc::from(vec![Arc::<str>::from("axe"), Arc::<str>::from("wedges")]),
        }
    }

    /// **EACH TAKE TOOL SERVES ONLY ITS OWN BRANCH AND RUNG** (#663) — a kit carrying both tools
    /// resolved against every deposit rung, fully stocked. The axe lifts felling and coppice and
    /// nothing else; the wedges lift the quarry and nothing else; and **both floor rungs stay
    /// bare** (`docs/plan_extraction.md` §4d), which is what keeps the material economy startable
    /// with nothing in hand.
    #[test]
    fn each_take_tool_serves_only_its_own_rung_and_the_floors_stay_bare() {
        use crate::intensification::RungId;
        let config = EquipmentConfig::builtin();
        let mut ledger = crate::components::BandEquipment::default();
        ledger.stock("axe", 1, "flint", None);
        ledger.stock("wedges", 1, "flint", None);
        let kit = both_take_tools();
        let take = |rung: RungId| {
            config.deposit_take_per_worker(&kit, &ledger, rung.branch, Some(&rung.wire_key()))
        };
        assert_eq!(take(shipped::forestry_felling()), 1.0, "the axe on felling");
        assert_eq!(take(shipped::forestry_coppice()), 1.0, "the axe on coppice");
        assert_eq!(
            take(shipped::extraction_quarry()),
            1.0,
            "the wedges on the quarry"
        );
        assert_eq!(
            take(shipped::forestry_deadfall()),
            crate::extraction::NO_DEPOSIT_GEAR,
            "fallen wood is not axe work: the forestry floor stays bare"
        );
        assert_eq!(
            take(shipped::extraction_gathering()),
            crate::extraction::NO_DEPOSIT_GEAR,
            "loose stone is picked by hand: the extraction floor stays bare"
        );

        // **Neither tool reaches the other branch**, asserted per item so the pair cannot hide a
        // leak behind the other's legitimate value.
        let only = |item: &str| {
            let mut one = crate::components::BandEquipment::default();
            one.stock(item, 1, "flint", None);
            one
        };
        let axe_only = only("axe");
        let wedges_only = only("wedges");
        let quarry = shipped::extraction_quarry().wire_key();
        let felling = shipped::forestry_felling().wire_key();
        assert_eq!(
            config.deposit_take_per_worker(&kit, &axe_only, shipped::extraction(), Some(&quarry)),
            crate::extraction::NO_DEPOSIT_GEAR,
            "an axe must not reach a stone deposit"
        );
        assert_eq!(
            config.deposit_take_per_worker(&kit, &wedges_only, shipped::forestry(), Some(&felling)),
            crate::extraction::NO_DEPOSIT_GEAR,
            "a woodcutter's wedges add nothing"
        );
    }

    /// **WHAT A TAKE WEARS IS NARROWED TO THE TOOL THAT SERVED** — `deposit_gear`'s wear kit on a
    /// felling row carries the axe and not the wedges, and a partly-equipped crew's gear is the
    /// equipped workers' sum, not the whole crew's.
    #[test]
    fn deposit_gear_sums_the_equipped_crew_and_wears_only_the_serving_tool() {
        let config = EquipmentConfig::builtin();
        let mut ledger = crate::components::BandEquipment::default();
        ledger.stock("axe", 2, "flint", None);
        ledger.stock("wedges", 5, "flint", None);
        let kit = both_take_tools();
        let coverage = config.coverage(&kit, 5.0, &ledger);
        let felling = shipped::forestry_felling();
        let gear = config.deposit_gear(
            &coverage,
            &ledger,
            felling.branch,
            Some(&felling.wire_key()),
        );
        assert!(
            (gear.take - 2.0).abs() < 1e-5,
            "two axes among five fellers add two tools' worth: {}",
            gear.take
        );
        assert!((gear.equipped_workers - 2.0).abs() < 1e-5);
        let worn: Vec<&str> = gear.wear_kit.uses().collect();
        assert_eq!(worn, vec!["axe"], "only the axe served a felling take");
    }

    /// **AND A BRANCH ON ANY OTHER STAT IS REJECTED TOO** - the twin of the mass-bound rule, since
    /// only `build_work` is resolved against a food web, so the qualifier would parse, validate and
    /// then be read by nothing.
    #[test]
    fn validate_rejects_a_branch_on_a_stat_no_build_resolves() {
        let mut json: serde_json::Value =
            serde_json::from_str(BUILTIN_EQUIPMENT_CONFIG).expect("the builtin parses");
        json["items"]["spears"]["tiers"][0]["effects"][0]["branch"] =
            serde_json::Value::String("animal".to_string());
        let err = EquipmentConfig::from_json_str(&json.to_string())
            .expect_err("a branch on `attack` is invalid");
        assert!(
            matches!(&err, EquipmentConfigError::InvalidRoster { reason }
                if reason.contains("spears") && reason.contains("branch")),
            "unexpected error: {err}"
        );
    }

    /// **A `rung` ON A STAT NO BUILD RESOLVES IS REJECTED**, on the `branch` rule's own terms one
    /// field over: nothing but `build_work` is resolved against a rung, so the qualifier would
    /// parse, validate and then be read by nothing.
    #[test]
    fn validate_rejects_a_rung_on_a_stat_no_build_resolves() {
        let mut json: serde_json::Value =
            serde_json::from_str(BUILTIN_EQUIPMENT_CONFIG).expect("the builtin parses");
        json["items"]["spears"]["tiers"][0]["effects"][0]["rung"] =
            serde_json::Value::String(shipped::plant_tended().wire_key());
        let err = EquipmentConfig::from_json_str(&json.to_string())
            .expect_err("a rung on `attack` is invalid");
        assert!(
            matches!(&err, EquipmentConfigError::InvalidRoster { reason }
                if reason.contains("spears") && reason.contains("rung")),
            "unexpected error: {err}"
        );
    }

    /// **A `rung` NO RUNG ANSWERS TO IS REJECTED** — the "looks live but isn't" case with the
    /// quietest failure of the three: the effect would parse, keep its branch, and then narrow to a
    /// token nothing ever asks with, so the tool would take nothing off any build for ever.
    #[test]
    fn validate_rejects_a_rung_the_ladder_does_not_carry() {
        let mut json: serde_json::Value =
            serde_json::from_str(BUILTIN_EQUIPMENT_CONFIG).expect("the builtin parses");
        json["items"]["hoes"]["tiers"][0]["effects"][0]["rung"] =
            serde_json::Value::String("plant:orchard".to_string());
        // The spelling parses and agrees with its branch, so `from_json_str` accepts it; whether
        // the ladder defines the rung is the boot cross-check's to say.
        let config = EquipmentConfig::from_json_str(&json.to_string())
            .expect("a well-formed rung id loads - the ladder reconciles it at boot");
        let err = config
            .validate_against_ladder(&crate::intensification::LadderConfig::builtin())
            .expect_err("a rung the ladder does not carry is invalid");
        assert!(
            matches!(&err, EquipmentConfigError::InvalidRoster { reason }
                if reason.contains("hoes") && reason.contains("plant:orchard")),
            "unexpected error: {err}"
        );
    }

    /// **A `rung` FROM ANOTHER BRANCH THAN THE `branch` BESIDE IT IS REJECTED.** Both bounds are
    /// read together, so no build could satisfy the pair — the effect would be dead config wearing
    /// a plausible face, and the branch is *not* inferred from the rung because that would put a
    /// second authority on which web a tool serves.
    #[test]
    fn validate_rejects_a_rung_whose_branch_disagrees_with_the_declared_one() {
        let mut json: serde_json::Value =
            serde_json::from_str(BUILTIN_EQUIPMENT_CONFIG).expect("the builtin parses");
        json["items"]["hoes"]["tiers"][0]["effects"][0]["rung"] =
            serde_json::Value::String(shipped::route_paved_road().wire_key());
        let err = EquipmentConfig::from_json_str(&json.to_string())
            .expect_err("a route rung under `branch: plant` is invalid");
        assert!(
            matches!(&err, EquipmentConfigError::InvalidRoster { reason }
                if reason.contains("hoes") && reason.contains("route:paved_road")),
            "unexpected error: {err}"
        );
    }

    /// ⛔ **EACH ROUTE RUNG HAS ITS OWN TOOL, AND THAT TOOL IS WORTH NOTHING ON THE OTHER RUNG.**
    ///
    /// The rung bound's whole reason to exist, asserted where it can actually be seen: the two food
    /// webs declare no rung at all, so `every_branch_of_the_ladder_has_a_builders_kit…` above cannot
    /// tell a working bound from a broken one. Flip
    /// [`EquipmentEffect::serves_build`]'s `(Some(_), None)` arm to `true` and the `None` leg here
    /// fails; drop the `rung` from either item and the cross leg fails.
    ///
    /// **The `None` leg is the load-bearing one.** A caller that cannot name a rung must be quoted
    /// [`NO_BUILD_GEAR`] rather than an uplift the sim will never pay.
    #[test]
    fn each_route_rung_derives_its_own_kit_and_the_other_rungs_tool_is_worth_nothing() {
        use crate::intensification::RungId;
        let config = EquipmentConfig::builtin();
        let fresh = crate::components::BandEquipment::start_stocked(&config);
        let rungs = [shipped::route_dirt_road(), shipped::route_paved_road()];
        let mut derived: Vec<(RungId, KitChoice)> = Vec::new();
        for rung in rungs {
            let key = rung.wire_key();
            let kit = config
                .build_kit_for_branch(shipped::route(), Some(&key))
                .unwrap_or_else(|| {
                    panic!("the shipped roster must carry a builders kit serving {key}")
                });
            assert!(
                config.build_work_per_worker(&kit, &fresh, shipped::route(), Some(&key))
                    > NO_BUILD_GEAR,
                "**LIVENESS**: '{}' must actually take work off a {key} build",
                kit.id()
            );
            // ⛔ **AND NOTHING WITHOUT A RUNG IN HAND** — the `(Some(_), None)` arm.
            assert_eq!(
                config.build_work_per_worker(&kit, &fresh, shipped::route(), None),
                NO_BUILD_GEAR,
                "'{}' is bound to {key}, so a caller that named no rung must be quoted nothing",
                kit.id()
            );
            derived.push((rung, kit));
        }
        assert_ne!(
            derived[0].1.id(),
            derived[1].1.id(),
            "the two route rungs must derive DIFFERENT kits, or the bound is doing nothing"
        );
        for (rung, kit) in &derived {
            for other in rungs.iter().filter(|other| *other != rung) {
                assert_eq!(
                    config.build_work_per_worker(
                        kit,
                        &fresh,
                        shipped::route(),
                        Some(&other.wire_key())
                    ),
                    NO_BUILD_GEAR,
                    "'{}' is {}'s tool and must take nothing off a {} build",
                    kit.id(),
                    rung.wire_key(),
                    other.wire_key()
                );
            }
        }
    }

    /// **THE DECLARATION QUERY SEES A RUNG-BOUND TOOL, and reports the bound rather than filtering
    /// on it** — `build_work_declared`'s whole distinction from the pricing path.
    ///
    /// A kit picker has no build in front of it; if this narrowed, every road kit's row would go to
    /// the wire reading *"no build tool"*. It also pins the retired `FOOD_WEB_BRANCHES` sweep, which
    /// excluded `route` and would have made these two invisible however loudly they declared.
    #[test]
    fn the_declaration_query_reports_a_rung_bound_tool_with_its_bound() {
        let config = EquipmentConfig::builtin();
        let fresh = crate::components::BandEquipment::start_stocked(&config);
        let kit = config
            .kit("paving")
            .expect("the shipped roster carries the paving kit");
        let (worth, branch, rung) = config
            .build_work_declared(&kit, &fresh)
            .expect("a kit carrying a road tool declares a build worth");
        assert!(worth > NO_BUILD_GEAR, "the paving kit declares a worth");
        assert_eq!(branch, shipped::route());
        assert_eq!(
            rung.as_deref(),
            Some(shipped::route_paved_road().wire_key().as_str()),
            "the bound must ride with the worth, or a consumer prices a `grade` off it"
        );
    }

    /// ⛔ **NO CREW-BUILT RUNG'S KIT GOES MISSING, AND NO KIT REACHES A RUNG IT DID NOT NAME.**
    ///
    /// The replacement for *"every kit that supplies `build_work` offers the `builders` job"*, which
    /// stopped being the invariant when `husbandry` kept the handling gear and gave up building: a
    /// kit may now carry a build tool for another job's sake, so what matters is not that every
    /// declarer offers the job but that **the job's derivation lands somewhere** for each rung a
    /// crew actually raises.
    ///
    /// It is the wiring check `build_kit_for_branch` needs: a roster where a rung's builders kit
    /// went missing would silently fall back to `default_kits.builders` (`none`) and every build
    /// there would lose its tools for the rest of the game.
    ///
    /// **It sweeps RUNGS, not branches, and the retired `FOOD_WEB_BRANCHES` is why.** That constant
    /// existed to keep `route` out of this loop while no shipped tool served it; the two road tools
    /// end that, and they are also **rung-bound**, so a branch-level sweep would have asked
    /// `build_kit_for_branch(Route, None)` and got `None` — a roster whose kits exist reported as a
    /// roster with none. Asking per rung is the question the turn itself asks.
    ///
    /// **The cross-check is over the rungs a kit did NOT name, and that is a widening of what it
    /// used to be.** It read *"a build tool serves one web"* and swept every rung on every **other**
    /// branch — which stopped being the invariant the day one item was bound to two branches:
    /// `stone_dressing` is the maul and wedges that split stone out of a face, so it serves
    /// `route:paved_road` **and** `extraction:quarry` (`docs/plan_extraction.md` §6 — *a pick is a
    /// pick*, and widening a binding beats minting an item). What must never happen is a kit
    /// silently reaching a rung nobody bound it to, which is what `branch` and `rung` exist to
    /// prevent, so the exclusion is now *"every rung this kit does not declare"* rather than *"every
    /// rung off this branch"*. Within a branch, a tool that names no rung serves all of them on
    /// purpose (hoes raise a Cultivate and a Sow alike); the *route* pair's within-branch
    /// exclusivity is
    /// [`each_route_rung_derives_its_own_kit_and_the_other_rungs_tool_is_worth_nothing`].
    ///
    /// ⛔ **AND A BRANCH MAY SHIP WITH NO BUILDERS KIT, WHICH IS WHY THE MISSING-KIT ARM IS A FORK.**
    /// `forestry` does: its build tool, the axe, rides `woodcutting` — an `extract` kit — and
    /// reaches the builders through the rung requirement ([`EquipmentConfig::pool_toe`]), which
    /// asks items rather than kits. The failure this test exists to catch is a **partial**
    /// roster — one rung's kit gone missing while its siblings keep theirs, after which every build
    /// there silently falls back to `default_kits.builders` (`none`) for the rest of the game. So a
    /// rung with no kit is only legal where **nothing at all** serves its branch, which is a fact
    /// about the roster that no single edit can create by accident.
    #[test]
    fn every_crew_built_rung_has_a_builders_kit_that_serves_no_other_web() {
        use crate::intensification::RungId;
        let config = EquipmentConfig::builtin();
        let fresh = crate::components::BandEquipment::start_stocked(&config);
        let ladder = crate::intensification::LadderConfig::builtin();
        let crew_built: Vec<RungId> = ladder
            .rungs
            .iter()
            .filter(|rung| rung.verb.is_some())
            .map(|rung| rung.rung_id())
            .collect();
        assert!(
            crew_built.len() >= ladder.branches_in_config_order().len(),
            "fixture: every branch must contribute a crew-built rung, or the sweep skips a ladder"
        );
        for rung in &crew_built {
            let branch = rung.branch;
            let key = rung.wire_key();
            let Some(kit) = config.build_kit_for_branch(branch, Some(&key)) else {
                // **A wholly kitless branch is legal; a half-kitted one is not.** If anything on
                // this branch is served, this rung's kit has gone missing and its builds are bare.
                for sibling in crew_built.iter().filter(|other| other.branch == branch) {
                    assert!(
                        config
                            .build_kit_for_branch(branch, Some(&sibling.wire_key()))
                            .is_none(),
                        "no builders kit serves {key} while '{}' serves {} on the same branch — a \
                         rung whose kit went missing falls back to `none` and every build there is \
                         bare-handed for the rest of the game",
                        sibling.wire_key(),
                        sibling.wire_key()
                    );
                }
                continue;
            };
            assert!(
                config
                    .kit_definition(kit.id())
                    .expect("the roster resolves its own entry")
                    .jobs
                    .contains(&KitJob::Builders),
                "'{}' is derived for {key}, so the builders must be able to be sent out with it",
                kit.id()
            );
            assert!(
                config.build_work_per_worker(&kit, &fresh, branch, Some(&key)) > NO_BUILD_GEAR,
                "**LIVENESS**: '{}' must actually take work off a {key} build",
                kit.id()
            );
            // **Every rung this kit did not name.** A build tool reaches the rungs it declares and
            // nothing else — whether the rung it did not declare is on this branch or another one.
            for other in crew_built.iter().filter(|other| **other != *rung) {
                let other_key = other.wire_key();
                if config
                    .build_kit_for_branch(other.branch, Some(&other_key))
                    .is_some_and(|serving| serving.id() == kit.id())
                {
                    // The same kit is this rung's answer too — a widened binding, which is the
                    // point of the two road tools being reused.
                    continue;
                }
                assert_eq!(
                    config.build_work_per_worker(&kit, &fresh, other.branch, Some(&other_key)),
                    NO_BUILD_GEAR,
                    "'{}' is {key}'s kit and does not declare {other_key}, so it must take nothing \
                     off that build",
                    kit.id()
                );
            }
        }
    }

    /// **THE PUBLISHED PAIR IS THE COVERAGE SUM, at every crew size** — `min(w, saturating crew) ×
    /// per-worker worth` against `weighted_rate × w`, which is the arithmetic a build actually pays.
    ///
    /// The client evaluates the left side against a crew the player is *proposing*, and the sim pays
    /// the right side for the crew that shows up; this is what says they are one number. It sweeps
    /// **across** the saturation point rather than testing one crew, because below it the two agree
    /// for the trivial reason that neither term is capped.
    ///
    /// **It is also the guard on the one condition the pair assumes.** The saturating crew counts
    /// the items declaring the kit's *best* build contribution **on this web**, so a kit carrying a
    /// **second, weaker** build tool for the *same* branch that reached further would take more off
    /// the job than the pair credits. No shipped kit does — `tillage` and `hurdling` carry one tool
    /// each, and a tool for the other web is filtered out rather than compared — and this is what
    /// makes the day one ships a decision (publish the envelope) rather than a silent under-quote.
    #[test]
    fn the_saturating_crew_reproduces_the_coverage_sum_at_every_crew_size() {
        /// One crook, so the saturation point sits at a single worker and the sweep below
        /// straddles it.
        const HELD: u32 = 1;
        let config = EquipmentConfig::builtin();
        let wear = crate::components::BandEquipment::start_stocked(&config);
        let hurdling = config
            .kit("hurdling")
            .expect("the shipped roster carries the hurdling kit");
        let worth = config.build_work_per_worker(&hurdling, &wear, shipped::animal(), None);
        let saturating =
            config.build_work_saturating_crew(&hurdling, &wear, shipped::animal(), None);
        assert_eq!(
            saturating, HELD,
            "fixture: the reference ledger holds one crook, so one worker saturates it - \
             got {saturating}"
        );

        for workers in 0..=6u32 {
            let published = workers.min(saturating) as f32 * worth;
            let paid = crate::intensification::gear_work_supply(
                config
                    .coverage(&hurdling, workers as f32, &wear)
                    .weighted_rate(|kit| {
                        config.build_work_per_worker(kit, &wear, shipped::animal(), None)
                    }),
                workers,
            );
            assert_eq!(
                published, paid,
                "at {workers} keepers the published pair must equal what the pool's kit delivers"
            );
        }
    }

    /// **THE PUBLISHED CARRY PAIR IS THE COVERAGE SUM, at every crew size** — the closed form
    /// `w × bare + min(w, saturating crew) × (equipped − bare)` against `weighted_rate × w`, which is
    /// the arithmetic a take actually pays.
    ///
    /// The client evaluates the left side against a crew the player is *proposing*, and the sim pays
    /// the right side for the crew that shows up; this is what says they are one number. **It sweeps
    /// ACROSS the saturation point** — `w = 0`, below the units held, exactly at it, and above —
    /// because below it the two agree for the trivial reason that neither is capped, and it is only
    /// above it that a client applying the tier to everybody diverges.
    ///
    /// **It is also the guard on the two conditions the form assumes**, and both are properties of
    /// today's roster rather than of the model. The saturating crew counts the items declaring the
    /// kit's **best** rate for the axis, so a kit carrying a *second, weaker* item on the same axis
    /// that reached further would carry more than the form credits. And `coverage` floors a
    /// multi-worker item to **whole crews** where `min(w, sat)` does not, so a carry item shipping
    /// `workers_per_unit > 1` would diverge at every crew size that is not a multiple of it. No
    /// shipped kit does either — one carry item per axis, every one `workers_per_unit: 1` — and this
    /// is what makes the day one ships a **decision** rather than a silent mispricing.
    #[test]
    fn the_carry_saturating_crew_reproduces_the_coverage_sum_at_every_crew_size() {
        /// Baskets held, so the saturation point sits inside the sweep below and is straddled.
        const HELD: u32 = 3;
        /// `labor_config.forage.per_worker_biomass_capacity` — the bare-handed gather.
        const BARE: f32 = 1.6;
        let config = EquipmentConfig::builtin();
        let gathering = config
            .kit("gathering")
            .expect("the shipped roster carries the gathering kit");
        let mut wear = crate::components::BandEquipment::default();
        wear.stock(
            "baskets",
            HELD,
            &config
                .item("baskets")
                .expect("the shipped roster carries baskets")
                .default_tier()
                .id,
            None,
        );

        let equipped = config.forage_per_worker_biomass_capacity(BARE, &gathering, &wear);
        let bare = config.unequipped_reference(EquipmentStat::ForageCarry, BARE);
        let saturating =
            config.carry_saturating_crew(EquipmentStat::ForageCarry, &gathering, &wear);
        assert_eq!(
            saturating, HELD,
            "fixture: three one-worker baskets equip three gatherers - got {saturating}"
        );
        assert!(
            equipped > bare,
            "fixture: the basket must lift the rate ({equipped} over {bare}), or every crew size \
             below agrees for the wrong reason"
        );
        assert_eq!(
            bare, BARE,
            "no shipped item declares an unequipped forage carry, so the bare term is the labor \
             baseline - if this moves, the client's `bare` half moved with it"
        );

        for workers in 0..=6u32 {
            let w = workers as f32;
            let published = w * bare + w.min(saturating as f32) * (equipped - bare);
            let paid = w * config
                .coverage(&gathering, w, &wear)
                .weighted_rate(|kit| config.forage_per_worker_biomass_capacity(BARE, kit, &wear));
            assert!(
                (published - paid).abs() < 1e-4,
                "at {workers} gatherers the published closed form must equal what the party \
                 collects - form {published}, coverage {paid}"
            );
        }
    }

    /// **A kit that lifts NOTHING on an axis saturates nobody, and the form is self-correcting
    /// there** — the bonus is multiplied by a zero crew, so every worker reads the bare rate.
    ///
    /// Both arms matter: a kit carrying no such item at all, and a kit that carries one and has worn
    /// every unit of it out. The second is the one a published rate cannot express on its own.
    #[test]
    fn a_kit_that_lifts_no_carry_saturates_nobody() {
        const BARE: f32 = 1.6;
        let config = EquipmentConfig::builtin();
        let gathering = config
            .kit("gathering")
            .expect("the shipped roster carries the gathering kit");
        let empty = crate::components::BandEquipment::default();
        assert_eq!(
            config.carry_saturating_crew(EquipmentStat::ForageCarry, &gathering, &empty),
            NO_SATURATING_CREW,
            "a band owning no baskets equips nobody"
        );
        assert_eq!(
            config.forage_per_worker_biomass_capacity(BARE, &gathering, &empty),
            BARE,
            "...and every gatherer is on the bare rate, so the pair agrees with itself"
        );

        // The kit that carries no basket at all: the rate is bare and the crew is zero, so a client
        // multiplying a bonus of zero by a crew of zero lands on the bare rate either way.
        let hunting = config
            .kit("big_game")
            .expect("the shipped roster carries the stalking kit");
        let stocked = crate::components::BandEquipment::start_stocked(&config);
        assert_eq!(
            config.carry_saturating_crew(EquipmentStat::ForageCarry, &hunting, &stocked),
            NO_SATURATING_CREW,
            "a sled lifts no gather, however many of them the band holds"
        );
    }

    /// **EVERY ITEM NAMES ITSELF**, and the lookup reads that name rather than borrowing one — the
    /// words are today's exactly, so the move off the recipe book changed where the name lives and
    /// not what a player reads. An id the table does not carry answers with the id.
    #[test]
    fn every_shipped_item_owns_its_name() {
        let config = EquipmentConfig::builtin();
        for (id, def) in config.items() {
            assert!(
                !def.display_name.trim().is_empty(),
                "item '{id}' carries no name"
            );
            assert_eq!(config.item_display_name(id), def.display_name);
        }
        assert_eq!(config.item_display_name("billet"), "Antler billet");
        assert_eq!(
            config.item_display_name("stone_dressing"),
            "Stone-dressing tools"
        );
        assert_eq!(
            config.item_display_name("no_such_item"),
            "no_such_item",
            "a thing the table does not define is named by its id"
        );
    }

    /// **A blank name is a missing one** — every readout that names the item reads this field.
    #[test]
    fn validate_rejects_an_item_with_a_blank_name() {
        let mut json: serde_json::Value =
            serde_json::from_str(BUILTIN_EQUIPMENT_CONFIG).expect("the builtin parses");
        json["items"]["spears"]["display_name"] = serde_json::json!("  ");
        let err = EquipmentConfig::from_json_str(&json.to_string())
            .expect_err("a blank item name must be rejected");
        assert!(
            matches!(&err, EquipmentConfigError::InvalidRoster { reason } if reason.contains("blank display_name")),
            "got {err}"
        );
    }

    /// **The counted forms are required too** - a blank one would put an empty noun into
    /// "Short 2 ..." and no rule can rebuild it from `display_name`.
    #[test]
    fn validate_rejects_an_item_with_a_blank_counted_name() {
        for field in ["singular_name", "plural_name"] {
            let mut json: serde_json::Value =
                serde_json::from_str(BUILTIN_EQUIPMENT_CONFIG).expect("the builtin parses");
            json["items"]["spears"][field] = serde_json::json!("  ");
            let err = EquipmentConfig::from_json_str(&json.to_string())
                .expect_err("a blank counted name must be rejected");
            assert!(
                matches!(&err, EquipmentConfigError::InvalidRoster { reason } if reason.contains(&format!("blank {field}"))),
                "got {err}"
            );
        }
    }

    /// **THE WEAR WINDOW HOLDS AT LEAST ONE TURN** (#778) - zero would record nothing and the
    /// forecast would silently never fire. Paired with the shipped window, which loads.
    #[test]
    fn validate_rejects_an_empty_wear_window() {
        let mut json: serde_json::Value =
            serde_json::from_str(BUILTIN_EQUIPMENT_CONFIG).expect("the builtin parses");
        let shipped =
            EquipmentConfig::from_json_str(&json.to_string()).expect("the shipped window is valid");
        assert!(shipped.wear_forecast.window_turns >= MIN_WEAR_WINDOW_TURNS);
        json["wear_forecast"]["window_turns"] = serde_json::json!(0);
        let err = EquipmentConfig::from_json_str(&json.to_string())
            .expect_err("a window of no turns must be rejected");
        assert!(
            matches!(&err, EquipmentConfigError::Invalid { field, .. } if field == "wear_forecast.window_turns"),
            "got {err}"
        );
    }

    /// **The shipped weapons declare what each wielder gets from them**, read through
    /// `weapons_for` so nothing names a weapon in code.
    #[test]
    fn the_shipped_weapons_declare_their_wielders_values() {
        let config = EquipmentConfig::builtin();
        assert_eq!(config.weapons_for(KitJob::Warrior), ["clubs", "spears"]);
        assert_eq!(config.weapons_for(KitJob::Militia), ["clubs", "spears"]);
        let at = |item: &str, tier: &str, job| config.wield_profile(item, tier, job).unwrap();
        assert_eq!(
            at("spears", "plain", KitJob::Warrior),
            WieldProfile {
                attack: 20.0,
                defense: 2.8,
                full_strength: 2.0,
                crowd_falloff: 0.3,
            }
        );
        assert_eq!(
            at("spears", "plain", KitJob::Militia),
            WieldProfile {
                attack: 12.0,
                defense: 2.8,
                full_strength: 2.0,
                crowd_falloff: 0.3,
            }
        );
        assert_eq!(
            at("clubs", "plain", KitJob::Warrior),
            WieldProfile {
                attack: 6.0,
                defense: 2.0,
                full_strength: 2.0,
                crowd_falloff: 0.6,
            }
        );
        assert_eq!(
            at("clubs", "plain", KitJob::Militia),
            WieldProfile {
                attack: 3.0,
                defense: 1.5,
                full_strength: 2.0,
                crowd_falloff: 0.6,
            }
        );
        // Shipped tiers declare nothing of their own, so every tier answers the item-level block.
        assert_eq!(
            at("clubs", "flint", KitJob::Warrior),
            at("clubs", "plain", KitJob::Warrior)
        );
        // A non-weapon is no weapon for anyone.
        assert!(config
            .wield_profile("sled", "plain", KitJob::Warrior)
            .is_none());
    }

    /// A tier's own `wield` entry overrides the item-level one for that wielder only.
    #[test]
    fn a_tiers_wield_entry_overrides_the_item_level_block_for_that_wielder() {
        let shipped = include_str!("data/equipment.json");
        let mut value: serde_json::Value = serde_json::from_str(shipped).unwrap();
        let flint = value["items"]["clubs"]["tiers"]
            .as_array_mut()
            .unwrap()
            .iter_mut()
            .find(|tier| tier["id"] == "flint")
            .unwrap();
        flint["wield"] = serde_json::json!({ "warrior": { "attack": 9.0, "defense": 2.5, "full_strength": 2.0, "crowd_falloff": 0.6 } });
        let config = EquipmentConfig::from_json_str(&value.to_string()).unwrap();
        let at = |tier: &str, job| config.wield_profile("clubs", tier, job).unwrap();
        assert_eq!(
            at("flint", KitJob::Warrior),
            WieldProfile {
                attack: 9.0,
                defense: 2.5,
                full_strength: 2.0,
                crowd_falloff: 0.6,
            }
        );
        assert_eq!(
            at("plain", KitJob::Warrior),
            WieldProfile {
                attack: 6.0,
                defense: 2.0,
                full_strength: 2.0,
                crowd_falloff: 0.6,
            }
        );
        // The militia, unmentioned by the tier, still reads the item-level block.
        assert_eq!(
            at("flint", KitJob::Militia),
            WieldProfile {
                attack: 3.0,
                defense: 1.5,
                full_strength: 2.0,
                crowd_falloff: 0.6,
            }
        );
    }

    /// A `wield` block may name only the fighting roles, and rejects an unknown job at parse.
    #[test]
    fn validate_rejects_a_wield_block_naming_a_non_fighting_or_unknown_job() {
        let shipped = include_str!("data/equipment.json");
        let needle = r#""militia": { "attack": 12.0, "defense": 2.8, "full_strength": 2.0, "crowd_falloff": 0.3 }"#;
        assert!(shipped.contains(needle), "fixture anchor moved");
        for (job, accepted_by_parse) in [("hunt", true), ("sailor", false)] {
            let json = shipped.replacen(
                needle,
                &format!(
                    r#""{job}": {{ "attack": 12.0, "defense": 2.8, "full_strength": 2.0, "crowd_falloff": 0.3 }}"#
                ),
                1,
            );
            let err = EquipmentConfig::from_json_str(&json).expect_err("not a wielder");
            if accepted_by_parse {
                assert!(
                    matches!(&err, EquipmentConfigError::Invalid { field, .. } if field == "items.spears.wield.hunt"),
                    "unexpected error: {err}"
                );
            }
        }
    }

    /// A wield value must be a real quantity.
    #[test]
    fn validate_rejects_a_negative_wield_value() {
        let shipped = include_str!("data/equipment.json");
        let json = shipped.replacen(
            r#""militia": { "attack": 12.0, "defense": 2.8, "full_strength": 2.0, "crowd_falloff": 0.3 }"#,
            r#""militia": { "attack": 12.0, "defense": -1.0, "full_strength": 2.0, "crowd_falloff": 0.3 }"#,
            1,
        );
        let err = EquipmentConfig::from_json_str(&json).expect_err("negative defence");
        assert!(
            matches!(&err, EquipmentConfigError::Invalid { field, .. } if field == "items.spears.wield.militia.defense"),
            "unexpected error: {err}"
        );
    }

    #[test]
    fn validate_rejects_a_kit_born_dry() {
        let err = EquipmentConfig::from_json_str(&kit_json("2.0", "0.02", "0.0"))
            .expect_err("zero durability is invalid");
        assert!(
            matches!(&err, EquipmentConfigError::Invalid { field, .. } if field == "items.baskets.tiers.flint.starting_durability"),
            "unexpected error: {err}"
        );
    }

    /// **A kit naming an item the table does not carry is REJECTED** — and this is the check that
    /// pays back a guarantee the model used to get for free.
    ///
    /// The retired `KitComponent` enum's variants *were* the JSON block keys, so a roster naming a
    /// component with no block could not deserialize. Item ids are strings, so nothing stops a file
    /// naming `baskets` in a `uses` list and never defining it — which would leave the forage web
    /// silently unkitted again, the exact defect §4.8 corrects. Only `validate` stands between that
    /// file and a running sim now.
    #[test]
    fn a_kit_naming_an_item_the_table_does_not_carry_is_rejected() {
        let json = format!(
            r#"{{
            "items": {{
                "spears": {{ "display_name": "spears", "singular_name": "spear", "plural_name": "spears", "wear": [{{ "per": "strike", "amount": 0.4 }}], "effects": [], "tiers": [{{"id": "flint", "starting_durability": 100.0, "effects": [{{ "stat": "attack", "equipped": 20.0 }}]}}] }},
                "sled": {{ "display_name": "sled", "singular_name": "sled", "plural_name": "sleds", "wear": [{{ "per": "biomass_hauled", "amount": 0.02 }}], "effects": [], "tiers": [{{"id": "flint", "starting_durability": 100.0, "effects": [{{"stat": "deposit_take", "equipped": 0.3, "branch": "forestry", "rung": "forestry:deadfall"}}]}}] }}
            }},
            {ROSTER_JSON}
        }}"#
        );
        let err = EquipmentConfig::from_json_str(&json)
            .expect_err("a kit naming an undefined item is invalid");
        assert!(
            matches!(&err, EquipmentConfigError::UnknownItem { item, .. } if item == "baskets"),
            "unexpected error: {err}"
        );
    }

    /// A three-item fixture with one dial per item under the test's control — so a validate test says
    /// which dial it is breaking instead of restating the whole file.
    fn kit_json(spear_wear: &str, sled_wear: &str, basket_durability: &str) -> String {
        format!(
            r#"{{
            "items": {{
                "spears": {{ "display_name": "spears", "singular_name": "spear", "plural_name": "spears", "wear": [{{ "per": "strike", "amount": {spear_wear} }}], "tiers": [{{ "id": "flint", "starting_durability": 100.0, "effects": [{{ "stat": "attack", "equipped": 20.0 }}] }}] }},
                "sled": {{ "display_name": "sled", "singular_name": "sled", "plural_name": "sleds", "wear": [{{ "per": "biomass_hauled", "amount": {sled_wear} }}], "effects": [], "tiers": [{{ "id": "flint", "starting_durability": 100.0, "effects": [{{"stat": "deposit_take", "equipped": 0.3, "branch": "forestry", "rung": "forestry:deadfall"}}] }}] }},
                "baskets": {{ "display_name": "baskets", "singular_name": "basket", "plural_name": "baskets", "wear": [{{ "per": "biomass_gathered", "amount": 0.04 }}], "effects": [{{ "stat": "forage_carry", "unequipped": 1.6 }}], "tiers": [{{"id": "flint", "starting_durability": {basket_durability}, "effects": []}}] }}
            }},
            {ROSTER_JSON}
        }}"#
        )
    }

    // -----------------------------------------------------------------------------------------
    // THE KIT ROSTER
    // -----------------------------------------------------------------------------------------

    /// **The two working kits mask in exactly what every call site used to consult
    /// unconditionally** — which is the whole load-bearing claim of the roster arc. If this fails,
    /// choosing a shipped kit is not the no-op the design rests on and every number in the game has
    /// moved.
    #[test]
    fn the_two_shipped_kits_reproduce_the_pre_roster_predicates() {
        let equipment = EquipmentConfig::builtin();
        let fresh = fresh();
        let big_game = equipment
            .kit("big_game")
            .expect("the roster ships big_game");
        let gathering = equipment
            .kit("gathering")
            .expect("the roster ships gathering");

        // The hunt job's kit reaches for the hunt's two components and nothing else.
        assert!(big_game.item_live(SPEARS, &fresh, &equipment));
        assert!(big_game.item_live(SLED, &fresh, &equipment));
        assert!(
            !big_game.item_live(BASKETS, &fresh, &equipment),
            "one kit, one job — a spear-and-sled party carries no baskets"
        );
        // And the forage job's reaches for the basket and nothing else.
        assert!(gathering.item_live(BASKETS, &fresh, &equipment));
        assert!(!gathering.item_live(SPEARS, &fresh, &equipment));
        assert!(!gathering.item_live(SLED, &fresh, &equipment));

        // **The tiers those masks resolve to are the shipped equipped ones, bit for bit.**
        let labor = crate::labor_config::LaborConfig::builtin();
        let intrinsic = CreaturesConfig::builtin().person();
        assert_eq!(
            equipment
                .hunter_profile_unbounded(intrinsic, &big_game, &fresh)
                .attack,
            equipped_of(&equipment, SPEARS, EquipmentStat::Attack)
        );
        assert_eq!(
            equipment.hunt_per_worker_biomass_capacity(&shipped_carry(), &big_game, &fresh),
            sled_lift(),
            "the stalking kit hauls at the sled's own tier"
        );
        assert_eq!(
            equipment.forage_per_worker_biomass_capacity(
                labor.forage.per_worker_biomass_capacity,
                &gathering,
                &fresh
            ),
            equipped_of(&equipment, BASKETS, EquipmentStat::ForageCarry),
            "the gathering kit carries at the baskets' own tier"
        );
    }

    /// **A kit that uses nothing reads false everywhere, however fresh the band's gear is** — and
    /// the tiers it resolves to are the three unequipped ones. `none` is an ordinary roster member,
    /// so this is a statement about an empty `uses` list rather than about a sentinel id.
    #[test]
    fn a_kit_that_uses_nothing_runs_at_every_unequipped_tier() {
        let equipment = EquipmentConfig::builtin();
        let fresh = fresh();
        let none = equipment.kit("none").expect("the roster ships none");
        assert!(!none.item_live(SPEARS, &fresh, &equipment));
        assert!(!none.item_live(SLED, &fresh, &equipment));
        assert!(!none.item_live(BASKETS, &fresh, &equipment));

        let labor = crate::labor_config::LaborConfig::builtin();
        let intrinsic = CreaturesConfig::builtin().person();
        assert_eq!(
            equipment
                .hunter_profile_unbounded(intrinsic, &none, &fresh)
                .attack,
            intrinsic.attack,
            "a party carrying no spears fights bare-handed"
        );
        assert_eq!(
            equipment.hunt_per_worker_biomass_capacity(&shipped_carry(), &none, &fresh),
            baseline_haul_rate(),
            "a party with no sled drags at the no-equipment baseline"
        );
        assert_eq!(
            equipment.forage_per_worker_biomass_capacity(
                labor.forage.per_worker_biomass_capacity,
                &none,
                &fresh
            ),
            labor.forage.per_worker_biomass_capacity,
            "a party with no baskets gathers at the no-equipment baseline"
        );
    }

    /// **A wrong-job kit is refused, and an unknown one too** — never a quiet fall back to the
    /// default. Both readings are the same defect from the player's side: they asked to compare
    /// tiers and were answered about a different one.
    #[test]
    fn a_kit_is_refused_for_a_job_it_does_not_list_and_for_an_id_that_is_not_there() {
        let equipment = EquipmentConfig::builtin();
        assert!(matches!(
            equipment.resolve_kit_for_job(Some("gathering"), KitJob::Hunt),
            Err(KitSelectionError::WrongJob { .. })
        ));
        assert!(matches!(
            equipment.resolve_kit_for_job(Some("big_game"), KitJob::Forage),
            Err(KitSelectionError::WrongJob { .. })
        ));
        assert!(matches!(
            equipment.resolve_kit_for_job(Some("spear_of_destiny"), KitJob::Hunt),
            Err(KitSelectionError::Unknown { .. })
        ));
        // `none` covers both jobs, so it resolves on either.
        assert!(equipment
            .resolve_kit_for_job(Some("none"), KitJob::Hunt)
            .is_ok());
        assert!(equipment
            .resolve_kit_for_job(Some("none"), KitJob::Forage)
            .is_ok());
        // Naming none at all is the job's default, which is not an error.
        assert_eq!(
            equipment
                .resolve_kit_for_job(None, KitJob::Hunt)
                .expect("no selection resolves to the default")
                .id(),
            equipment.default_kit_id(KitJob::Hunt)
        );
    }

    /// **Every broken roster shape is rejected at load**, which under
    /// `.claude/rules/core_sim/config-loading.md` makes it a boot panic rather than a sim quietly
    /// running a kit table nobody authored. Swept rather than asserted one at a time so a new
    /// invariant has an obvious place to join.
    #[test]
    fn validate_rejects_every_broken_roster_shape() {
        let cases: [(&str, &str); 4] = [
            (
                "duplicate ids",
                r#""kits": [
                    { "id": "big_game", "display_name": "A", "jobs": ["hunt"], "uses": [] },
                    { "id": "big_game", "display_name": "B", "jobs": ["hunt"], "uses": [] }
                ],
                "default_kits": { "hunt": "big_game", "forage": "big_game", "scout": "big_game", "agriculture": "big_game", "husbandry": "big_game", "builders": "big_game" , "roadwork": "big_game", "expedition": "big_game", "extract": "big_game", "quarrywork": "big_game", "militia": "big_game" },
                "quarry_default_kit_margin": 0.25,
                "start_stock_fraction": 1.5,
            "life_readout": { "warn_fraction": 0.34, "danger_fraction": 0.10 },
            "wear_forecast": { "window_turns": 10 }"#,
            ),
            (
                "a kit that can be sent on nothing",
                r#""kits": [
                    { "id": "big_game", "display_name": "A", "jobs": [], "uses": [] }
                ],
                "default_kits": { "hunt": "big_game", "forage": "big_game", "scout": "big_game", "agriculture": "big_game", "husbandry": "big_game", "builders": "big_game" , "roadwork": "big_game", "expedition": "big_game", "extract": "big_game", "quarrywork": "big_game", "militia": "big_game" },
                "quarry_default_kit_margin": 0.25,
                "start_stock_fraction": 1.5,
            "life_readout": { "warn_fraction": 0.34, "danger_fraction": 0.10 },
            "wear_forecast": { "window_turns": 10 }"#,
            ),
            (
                "a default naming no roster entry",
                r#""kits": [
                    { "id": "big_game", "display_name": "A", "jobs": ["hunt", "forage"], "uses": [] }
                ],
                "default_kits": { "hunt": "ghost", "forage": "big_game", "scout": "big_game", "agriculture": "big_game", "husbandry": "big_game", "builders": "big_game" , "roadwork": "big_game", "expedition": "big_game", "extract": "big_game", "quarrywork": "big_game", "militia": "big_game" },
                "quarry_default_kit_margin": 0.25,
                "start_stock_fraction": 1.5,
            "life_readout": { "warn_fraction": 0.34, "danger_fraction": 0.10 },
            "wear_forecast": { "window_turns": 10 }"#,
            ),
            (
                "a default whose jobs do not cover its own job",
                r#""kits": [
                    { "id": "big_game", "display_name": "A", "jobs": ["hunt"], "uses": [] },
                    { "id": "gathering", "display_name": "B", "jobs": ["forage"], "uses": [] }
                ],
                "default_kits": { "hunt": "gathering", "forage": "gathering", "scout": "gathering", "agriculture": "gathering", "husbandry": "gathering", "builders": "gathering" , "roadwork": "gathering", "expedition": "gathering", "extract": "gathering", "quarrywork": "gathering", "militia": "gathering" },
                "quarry_default_kit_margin": 0.25,
                "start_stock_fraction": 1.5,
            "life_readout": { "warn_fraction": 0.34, "danger_fraction": 0.10 },
            "wear_forecast": { "window_turns": 10 }"#,
            ),
        ];
        for (what, roster) in cases {
            let err = EquipmentConfig::from_json_str(&component_json(roster))
                .expect_err(&format!("{what} must be rejected"));
            assert!(
                matches!(err, EquipmentConfigError::InvalidRoster { .. }),
                "{what}: unexpected error: {err}"
            );
        }
    }

    /// **A `uses` entry naming an item the table does not carry is rejected at VALIDATE** — and this
    /// test is the debt the effects model took on, so it must not be deleted.
    ///
    /// The retired `KitComponent` enum's variants *were* the JSON block keys, so this file used to
    /// get the invariant for free: an unknown name could not deserialize, and the guarantee was
    /// carried by the type. An item id is a `String`, so nothing stops a config naming `net_kit`; the
    /// same boot panic now depends entirely on [`EquipmentConfig::validate`] running on every load
    /// path. A kit that silently granted and wore nothing is exactly the failure §4.8 corrects.
    #[test]
    fn a_kit_using_an_item_that_does_not_exist_is_rejected() {
        let err = EquipmentConfig::from_json_str(&component_json(
            r#""kits": [
                { "id": "big_game", "display_name": "A", "jobs": ["hunt", "forage"], "uses": ["net_kit"] }
            ],
            "default_kits": { "hunt": "big_game", "forage": "big_game", "scout": "big_game", "agriculture": "big_game", "husbandry": "big_game", "builders": "big_game" , "roadwork": "big_game", "expedition": "big_game", "extract": "big_game", "quarrywork": "big_game", "militia": "big_game" },
                "quarry_default_kit_margin": 0.25,
                "start_stock_fraction": 1.5,
            "life_readout": { "warn_fraction": 0.34, "danger_fraction": 0.10 },
            "wear_forecast": { "window_turns": 10 }"#,
        ))
        .expect_err("an item that does not exist is invalid");
        assert!(
            matches!(&err, EquipmentConfigError::UnknownItem { item, kit, .. }
                if item == "net_kit" && kit == "big_game"),
            "unexpected error: {err}"
        );
    }

    /// The three shipped **component** blocks at their shipped values, with the roster left to the
    /// caller — the mirror of [`kit_json`], for fixtures that break the roster instead of a dial.
    fn component_json(roster: &str) -> String {
        format!(
            r#"{{
            "items": {{
                "spears": {{ "display_name": "spears", "singular_name": "spear", "plural_name": "spears", "wear": [{{ "per": "strike", "amount": 0.4 }}], "effects": [], "tiers": [{{"id": "flint", "starting_durability": 100.0, "effects": [{{ "stat": "attack", "equipped": 20.0 }}]}}] }},
                "sled": {{ "display_name": "sled", "singular_name": "sled", "plural_name": "sleds", "wear": [{{ "per": "biomass_hauled", "amount": 0.02 }}], "effects": [], "tiers": [{{"id": "flint", "starting_durability": 100.0, "effects": [{{"stat": "deposit_take", "equipped": 0.3, "branch": "forestry", "rung": "forestry:deadfall"}}]}}] }},
                "baskets": {{ "display_name": "baskets", "singular_name": "basket", "plural_name": "baskets", "wear": [{{ "per": "biomass_gathered", "amount": 0.04 }}], "effects": [{{ "stat": "forage_carry", "unequipped": 1.6 }}], "tiers": [{{"id": "flint", "starting_durability": 100.0, "effects": []}}] }}
            }},
            {roster}
        }}"#
        )
    }

    /// A minimal **valid** roster, so a fixture testing one of the three *component* blocks does not
    /// have to restate the shipped kit list to get past the roster's own validation.
    /// **A BAND-WIDE role's weapon may not be bounded by body mass, because there is nothing on the
    /// other side of that fight to test the bound against.**
    ///
    /// [`EquipmentConfig::warrior_profile`] resolves at [`Quarry::Any`], so a bounded weapon in a
    /// warrior kit counts **everywhere** — a snare rated to hold a hare would arm the camp against a
    /// wolf pack. That is `config-loading.md`'s "looks live but isn't" in its worst direction: the
    /// bound parses, validates, and is then silently ignored by the one resolver that reads it. The
    /// twin of `validate_default_hunt_kit_is_quarry_blind`, and rejected for the same reason.
    #[test]
    fn a_band_wide_kit_may_not_carry_a_mass_bounded_weapon() {
        // Its own item table rather than `component_json`'s, because the bounded weapon has to
        // EXIST — a roster naming an item the table does not carry is rejected by `UnknownItem`
        // first, which is a different check.
        let json = r#"{
            "items": {
                "spears": { "display_name": "spears", "singular_name": "spear", "plural_name": "spears", "wear": [{ "per": "strike", "amount": 0.4 }], "effects": [], "tiers": [{"id": "flint", "starting_durability": 100.0, "effects": [{ "stat": "attack", "equipped": 20.0 }]}] },
                "snares": { "display_name": "snares", "singular_name": "snare", "plural_name": "snares", "wear": [{ "per": "strike", "amount": 0.2 }], "effects": [], "tiers": [{"id": "flint", "starting_durability": 100.0, "effects": [{ "stat": "attack", "equipped": 20.0, "max_body_mass": 1.0 }]}] }
            },
            "kits": [
                { "id": "big_game", "display_name": "A", "jobs": ["hunt", "forage"], "uses": ["spears"] },
                { "id": "warrior", "display_name": "W", "jobs": ["warrior", "militia", "scout", "agriculture", "husbandry", "builders", "roadwork", "expedition", "extract", "quarrywork"], "uses": ["snares"] }
            ],
            "default_kits": { "hunt": "big_game", "forage": "big_game", "scout": "warrior", "agriculture": "warrior", "husbandry": "warrior", "builders": "warrior" , "roadwork": "warrior", "expedition": "warrior", "extract": "warrior", "quarrywork": "warrior", "militia": "warrior" },
            "quarry_default_kit_margin": 0.25,
                "start_stock_fraction": 1.5,
            "life_readout": { "warn_fraction": 0.34, "danger_fraction": 0.10 },
            "wear_forecast": { "window_turns": 10 }
        }"#;
        let err = EquipmentConfig::from_json_str(json)
            .expect_err("a warrior kit carrying a mass-bounded weapon is invalid");
        assert!(
            matches!(&err, EquipmentConfigError::InvalidRoster { reason } if reason.contains("snares")),
            "unexpected error: {err}"
        );
    }

    /// **A minimal roster that satisfies validate on all four jobs.** The two band-wide roles need a
    /// default like the other two, and `none` is what these fixtures give them: they are testing the
    /// item table, not the roster, and a kit-carrying entry per role would put three more items in
    /// every one of them.
    const ROSTER_JSON: &str = r#""kits": [
                { "id": "big_game", "display_name": "Stalking kit", "jobs": ["hunt"], "uses": ["spears", "sled"] },
                { "id": "gathering", "display_name": "Gathering kit", "jobs": ["forage"], "uses": ["baskets"] },
                { "id": "none", "display_name": "No kit", "jobs": ["hunt", "forage", "scout", "warrior", "agriculture", "husbandry", "builders", "expedition"], "uses": [] }
            ],
            "default_kits": { "hunt": "big_game", "forage": "gathering", "scout": "none", "agriculture": "none", "husbandry": "none", "builders": "none" , "roadwork": "none", "expedition": "none", "extract": "none", "quarrywork": "none", "militia": "none" },
            "quarry_default_kit_margin": 0.25,
                "start_stock_fraction": 1.5,
            "life_readout": { "warn_fraction": 0.34, "danger_fraction": 0.10 },
            "wear_forecast": { "window_turns": 10 }"#;
    /// **A TOOL'S BRANCH AND RUNG ARE RECONCILED AGAINST THE LADDER AT BOOT.** `validate` can only
    /// check that a `rung` is spelled `branch:id` and agrees with its `branch`; whether the ladder
    /// defines it is the ladder's to say, and a tool bound to a rung nobody defines would take
    /// nothing off any build, for ever.
    #[test]
    fn a_tool_bound_to_a_rung_or_branch_the_ladder_lacks_is_refused_at_boot() {
        let ladder = crate::intensification::LadderConfig::builtin();
        let shipped = EquipmentConfig::builtin();
        shipped
            .validate_against_ladder(&ladder)
            .expect("the shipped roster names only rungs and branches the ladder defines");

        let mutate = |edit: &dyn Fn(&mut EquipmentEffect)| {
            let mut config = (*shipped).clone();
            let mut edited = false;
            for item in config.items.values_mut() {
                for effect in item.effects.iter_mut().chain(
                    item.tiers
                        .iter_mut()
                        .flat_map(|tier| tier.effects.iter_mut()),
                ) {
                    if effect.stat == EquipmentStat::BuildWork && !edited {
                        edit(effect);
                        edited = true;
                    }
                }
            }
            assert!(edited, "fixture: the roster declares a build_work effect");
            config
        };
        let no_such_rung = mutate(&|effect| {
            let branch = effect.branch.expect("a build_work names its branch");
            effect.rung = Some(format!("{}:no_such_rung", branch.as_str()));
        });
        assert!(no_such_rung.validate_against_ladder(&ladder).is_err());
        let no_such_branch = mutate(&|effect| {
            effect.branch = Some(crate::ladder_ids::BranchId::new("no_such_branch"));
            effect.rung = None;
        });
        assert!(no_such_branch.validate_against_ladder(&ladder).is_err());
    }
}
