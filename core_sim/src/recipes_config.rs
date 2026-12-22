//! **The recipe book** (`data/recipes.json`) — how a pile of material becomes a thing.
//!
//! Design: `docs/plan_crafting_and_materials.md` §3. **One structure: `inputs → outputs`, both lists
//! of THINGS, where a thing is a material or a piece of equipment.** Bronze and steel are not
//! special cases; a tool is not a special case; the alloy and the sled are the same record with
//! different rows.
//!
//! # Four rules this module exists to keep
//!
//! 1. **A recipe reads ONE characteristic** ([`RecipeInput::reads`]), and that is what makes *"there
//!    is no best hide"* real. A sled reads `toughness` and a halter reads `suppleness`, so spending
//!    the mammoth hide on the halter is a mistake the player is free to make.
//! 2. **Continuous in, discrete out — and there is ONE quality ladder for the whole game.** The
//!    reading falls in a `characteristic_bands` rung, that rung's **name is the grade**, and the
//!    grade declares **absolutes** ([`crate::equipment_config::EquipmentEffect`] names the value a
//!    stat *takes*). Nothing may scale a resolved stat by a quality number — there is no
//!    representation for it, and that is what keeps *flat until expiry, then a step down*
//!    structural. **A recipe declares no seams of its own**: a second set of cut points beside the
//!    bands would be a second authority to drift from.
//! 3. **The grade is fixed at draw time and never moves.** It is not a taper.
//! 4. **Knowledge gates a recipe only when the recipe says so** ([`RecipeDef::requires_knowledge`]),
//!    and only the **tool** recipes say so — gated on exactly the craft of the material the tool
//!    BOUNDS (the loom needs weaving). That material must be hand-workable, so the craft is learned
//!    bare-handed before the tool exists and nothing deadlocks.
//!
//! Loader mirrors [`crate::materials_config`]: baked-in builtin + `RECIPES_CONFIG_PATH` override +
//! [`RecipesConfig::validate`] inside `from_json_str`, plus the cross-config
//! [`RecipesConfig::validate_against`] at the composition seam — a material id and an item id are
//! both `String`s, so validate is the only thing between the file and a running sim
//! (`.claude/rules/core_sim/config-loading.md`).

use std::{
    collections::BTreeMap,
    fs, io,
    path::{Path, PathBuf},
    sync::Arc,
};

use bevy::prelude::Resource;
use serde::Deserialize;
use thiserror::Error;

use crate::{
    config_load::{load_config_from_env, ConfigLoadError},
    crafting::{crafts_declared_by, title_from_id},
    equipment_config::{EquipmentConfig, EquipmentEffect},
    materials_config::{MaterialsConfig, READING_MAX, READING_MIN},
};

pub const BUILTIN_RECIPES_CONFIG: &str = include_str!("data/recipes.json");

/// **The band a recipe's lowest grade must name** — the first rung of `characteristic_bands`.
///
/// Something has to answer for a reading of `0.0`. A recipe whose lowest grade sits higher would
/// leave the bottom of the range with no effects to inherit, which is the exact twin of
/// `materials_config`'s first-band rule and is checked for the same reason.
const FIRST_GRADE_BAND_INDEX: usize = 0;

/// **How many recipes make a thing that has no siblings.** Above this, a recipe must carry a
/// [`RecipeDef::label`]; at it, a label is rejected — see `RecipesConfig::validate_labels`.
const SOLE_RECIPE: usize = 1;

/// **The fewest crafters one item can be worked by.** An item nobody can work can never be made, so
/// [`RecipeDef::crafters_per_item`] below this is rejected.
const MIN_CRAFTERS_PER_ITEM: u32 = 1;

/// Bench dials shared by every recipe.
#[derive(Debug, Clone, Copy, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct CraftingTuning {
    /// **Progress one worker contributes per turn at a rate of `1.0`.** The bench accrues
    /// `workers × progress_per_worker_turn × craft_speed`, where `craft_speed` is the bounding
    /// tool's equipped value or — with no tool — the material's own
    /// [`crate::materials_config::HandWorking::rate`], which is `0` for a material that cannot be
    /// worked bare-handed. **That zero is the whole refusal mechanism**: there is no *"you cannot
    /// craft that"* branch anywhere, as a bare hand's chance on a mammoth is a sliver rather than a refusal.
    pub progress_per_worker_turn: f32,
}

/// One row of a recipe's `inputs` — a material, how much of it, and at most one **axis the recipe
/// reads**.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RecipeInput {
    /// The material id, resolved against the materials table at load.
    pub material: String,
    /// How much of it one output pass consumes, **before** the bench tool's
    /// `craft_material_efficiency`.
    pub amount: f32,
    /// A named variety of the material this row wants
    /// ([`crate::materials_config::MaterialDef::varieties`]) — what makes an alloy recipe
    /// expressible (*"9 parts copper, 1 part tin"*) without inventing two materials. **Parsed,
    /// validated and none ships**, for the same reason no variety ships: the material that needs
    /// them has no producer yet.
    #[serde(default)]
    pub variety: Option<String>,
    /// **The one axis this recipe reads.** At most one input across the whole recipe may name one,
    /// and it is what selects the output's [`RecipeGrade`] — a recipe that read two would have two
    /// answers to one question. Absent on every other row, and on every row of a recipe that has no
    /// grades to select (an alloy).
    #[serde(default)]
    pub reads: Option<String>,
}

/// **ONE AXIS OF A MATERIAL OUTPUT: FIXED, OR COPIED FROM AN INPUT** (quality in is quality out).
///
/// In `recipes.json` a number is a fixed reading (the hurdles' form) and the string
/// `"<input material>.<axis>"` copies that axis off the batches the item drew, capped at the
/// ceiling the bench worked at (`systems::crafting::emit_outputs`).
#[derive(Debug, Clone, PartialEq)]
pub enum OutputReading {
    /// A stated reading in `READING_MIN..=READING_MAX`.
    Fixed(f32),
    /// The amount-weighted reading of `axis` over the drawn batches of input `material`.
    Copied { material: String, axis: String },
}

impl OutputReading {
    /// The fixed number, `None` for a copied axis.
    pub fn fixed(&self) -> Option<f32> {
        match self {
            Self::Fixed(value) => Some(*value),
            Self::Copied { .. } => None,
        }
    }
}

impl<'de> Deserialize<'de> for OutputReading {
    fn deserialize<D: serde::Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        #[derive(Deserialize)]
        #[serde(untagged)]
        enum Raw {
            Number(f32),
            Reference(String),
        }
        match Raw::deserialize(deserializer)? {
            Raw::Number(value) => Ok(Self::Fixed(value)),
            Raw::Reference(text) => match text.split_once('.') {
                Some((material, axis)) if !material.is_empty() && !axis.is_empty() => {
                    Ok(Self::Copied {
                        material: material.to_string(),
                        axis: axis.to_string(),
                    })
                }
                _ => Err(serde::de::Error::custom(format!(
                    "an output reading is a number or \"<input material>.<axis>\", got '{text}'"
                ))),
            },
        }
    }
}

/// One row of a recipe's `outputs` — **exactly one** of a piece of equipment or a material.
///
/// A single struct with two optional ids rather than an enum, because the JSON reads
/// `{ "equipment": "sled", "amount": 1 }` / `{ "material": "metal", "amount": 10 }` and an
/// externally-tagged enum would demand a wrapper key that says nothing. `validate` enforces the
/// exclusivity that the shape cannot.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RecipeOutput {
    /// An item id from `equipment.json`. Mutually exclusive with [`Self::material`].
    #[serde(default)]
    pub equipment: Option<String>,
    /// A material id from `materials.json`. Mutually exclusive with [`Self::equipment`].
    #[serde(default)]
    pub material: Option<String>,
    /// How many units one pass produces.
    pub amount: f32,
    /// **What a MATERIAL output reads, per axis** — required on a material output and rejected on an
    /// equipment one. A produced material has to state its own characteristics for the same reason a
    /// hunted one does: there is nothing else for the store's merge key to be derived from, and a
    /// defaulted axis would be a silently wrong reading.
    #[serde(default)]
    pub characteristics: BTreeMap<String, OutputReading>,
    /// **THE TIER THIS RECIPE MAKES THE ITEM AT** — the mirror of [`Self::characteristics`],
    /// rejected on a material output and naming a tier the output item declares.
    ///
    /// **It is what lets ONE item have TWO recipes.** A tier is what the *material* buys
    /// ([`crate::equipment_config::EquipmentTier`]), so a spear knapped from stone and a spear
    /// pointed with bone are the same item at two tiers — and the thing that knows which is the
    /// recipe, because the recipe is what names the material. Before this field the tier came from
    /// faction knowledge alone ([`crate::equipment_config::ItemDefinition::craftable_tier`]), which
    /// can answer only one tier per item per faction and so could never express two.
    ///
    /// **REQUIRED on an item that declares more than one tier**, and that is the load-bearing half:
    /// `craftable_tier` resolves the *last* satisfiable tier, so a bone recipe that named none would
    /// stamp its spears `flint` the moment the flint tier existed. Making the field mandatory there
    /// makes that unrepresentable rather than merely avoided. Absent is legal on a single-tier item,
    /// where `craftable_tier` has exactly one answer.
    #[serde(default)]
    pub tier: Option<String>,
}

impl RecipeOutput {
    /// The fixed readings only (copied axes are resolved at the bench).
    pub fn fixed_characteristics(&self) -> BTreeMap<String, f32> {
        self.characteristics
            .iter()
            .filter_map(|(axis, reading)| reading.fixed().map(|value| (axis.clone(), value)))
            .collect()
    }

    /// The equipment id this row makes, or `None` for a material row.
    pub fn equipment_id(&self) -> Option<&str> {
        self.equipment.as_deref()
    }

    /// The material id this row makes, or `None` for an equipment row.
    pub fn material_id(&self) -> Option<&str> {
        self.material.as_deref()
    }

    /// The tier this row declares, or `None` when it names none.
    pub fn tier_id(&self) -> Option<&str> {
        self.tier.as_deref()
    }
}

/// **What one BAND buys on this recipe's output** — the payload half of a grade, the name half being
/// the `characteristic_bands` rung the map is keyed by.
///
/// There is no `when`: the cut points already exist in the materials table, and a per-recipe seam
/// beside them would be a second authority free to drift. So the grade a craft comes out at is
/// simply the band of `min(material reading, tool quality ceiling)`.
///
/// **A band a recipe does not declare INHERITS THE ONE BELOW IT**
/// ([`RecipeDef::grade_effects_for`]), so a recipe wanting three steps writes three and a recipe
/// wanting none writes no `grades` block at all — the batch is still *stamped* with the band it was
/// made at, that band simply buys it no stat.
///
/// **A grade may only declare a stat the output item's TIERS declare**, and the **anchor** rung — the
/// band the bench material's bare-handed `hand_working.quality_ceiling` falls in — must declare the
/// same value that tier does ([`RecipesConfig::validate_grades_against_item`]). That is what keeps a
/// grade from becoming a second home for a shipped number: the tier stays the one home, the grades
/// are a spread around it, and a bare-handed craft off the best material a band can work by hand
/// reproduces the game as shipped.
#[derive(Debug, Clone, PartialEq, Default, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RecipeGrade {
    /// The absolutes the output takes at this band. May be empty, which states *"this band buys
    /// nothing extra"* — the same thing the band below it would have said.
    #[serde(default)]
    pub effects: Vec<EquipmentEffect>,
}

/// One recipe.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RecipeDef {
    /// **The recipe's own short name among its siblings** — *Bone*, *Flint*, *Withy* — the word a
    /// player picks between when one item has several recipes. The sim never branches on it.
    ///
    /// **REQUIRED on a recipe whose output another recipe also makes, and REJECTED on one that is
    /// the only recipe making its output** (`validate`). A label exists to tell two routes to one
    /// thing apart; on a lone recipe there is nothing to tell it from, so nothing can show it and it
    /// would be dead config.
    ///
    /// **It is NOT the thing's name.** An item names itself
    /// ([`crate::equipment_config::ItemDefinition::display_name`]) and a material output is named by
    /// its material ([`crate::crafting::title_from_id`]), so a row reads *Spears* whichever recipe
    /// made it; see [`Self::row_name`]. This field was `display_name` and carried the whole name
    /// (`Spears (flint)`) until an item could have two recipes, at which point two recipes claimed to
    /// name one item and which one won was book order.
    #[serde(default)]
    pub label: Option<String>,
    /// **The craft this recipe practises — and therefore TEACHES.** Validated to be the craft of the
    /// material the recipe [`reads`](RecipeInput::reads), so it cannot drift from the material the
    /// bench is actually working: one home per fact, stated in the file because that is where it is
    /// read.
    pub craft: String,
    /// **Worker-turns for one output pass** at `progress_per_worker_turn × 1.0`.
    pub work: f32,
    /// **How many crafters can work ONE item of this recipe at once.** An order may take this many
    /// per item it still has to make, so a batch works its items side by side and twenty crafters
    /// never land on one spear; more crafters only help when there are more items or orders. It is
    /// a property of the object (a spear is one person's work, a sled or a loom takes two), not of
    /// the band. Spec: `docs/plan_labor_at_scale.md` -> "The bench: several orders at once, each
    /// with a crafter limit". Read by the bench's staffing (#873).
    pub crafters_per_item: u32,
    /// **The crafts a faction must already know to put this on a bench.** Empty on an ordinary kit
    /// recipe — you can craft a sled by hand from day one, and doing it is what teaches Tanning.
    ///
    /// Every **tool** recipe carries exactly `[craft(bounded material)]` and `validate_against`
    /// enforces it, together with the bounded material declaring `hand_working` (so the craft is
    /// learnable by hand before the tool exists and the gate cannot deadlock). A non-tool recipe's
    /// entries must each be the craft of one of its own input materials.
    #[serde(default)]
    pub requires_knowledge: Vec<String>,
    pub inputs: Vec<RecipeInput>,
    pub outputs: Vec<RecipeOutput>,
    /// **The discrete output qualities, KEYED BY `characteristic_bands` NAME.** The map's own key
    /// order is irrelevant — the band table is what orders them ([`Self::grades_by_band`]), and
    /// `validate_against` rejects a key that is not a rung.
    ///
    /// **Absent is a real statement**, not a missing value: it says this item's payload is not
    /// tier-bought (the wayfinding gear's vantage) or is a stat nothing yet grades (the road
    /// tools' rung-bound `build_work`, a bench tool's craft stats). The output is still stamped with the band it was made at.
    #[serde(default)]
    pub grades: BTreeMap<String, RecipeGrade>,
}

impl RecipeDef {
    /// The input row that names the axis the recipe reads, if any.
    pub fn reading_input(&self) -> Option<&RecipeInput> {
        self.inputs.iter().find(|input| input.reads.is_some())
    }

    /// **The material the bench is working** — the one whose craft is practised, whose tool is
    /// consulted and whose bare-handed rate applies. The read input's material, or (for a recipe
    /// that reads nothing) the first input's.
    pub fn bench_material(&self) -> Option<&str> {
        self.reading_input()
            .or_else(|| self.inputs.first())
            .map(|input| input.material.as_str())
    }

    /// The axis the recipe reads, if any.
    pub fn reads_axis(&self) -> Option<&str> {
        self.reading_input()
            .and_then(|input| input.reads.as_deref())
    }

    /// **The equipment id this recipe makes**, or `None` for one that makes only a material. The
    /// join key from a published craft offer to the band's own batches of the thing it would make.
    pub fn output_equipment_id(&self) -> Option<&str> {
        self.outputs.iter().find_map(|output| output.equipment_id())
    }

    /// **The ledger row this recipe belongs to: ONE ROW PER THING MADE.** The key is the recipe's
    /// equipment output if it has one, else its first **material** output — so an item's recipes
    /// share a row, and a stock recipe's row is its output material, exactly as an item's is its
    /// item. Two recipes with the same key make the same thing and are two recipes behind one
    /// ledger row: the key is what the [`Self::label`] rule counts siblings by, what the crafting
    /// wire groups offers by for `suggested`, and what `BandBench::last_started` is keyed by.
    ///
    /// An item id and a material id share one namespace here, which is safe because the two tables
    /// never share an id (`hurdles` left the item table when it became a material) and harmless if
    /// they did: the worst case is two recipes being asked for labels they do not strictly need.
    pub fn row_key(&self) -> Option<&str> {
        self.output_equipment_id()
            .or_else(|| self.outputs.iter().find_map(|output| output.material_id()))
    }

    /// **What the ledger calls this recipe's row** — the output item's own
    /// [`crate::equipment_config::ItemDefinition::display_name`], or the material's title for a
    /// material recipe (`hurdles` → *Hurdles*). Two recipes making one item give the same answer, by
    /// construction: the name belongs to the thing, never to a route to it.
    pub fn row_name(&self, equipment: &EquipmentConfig) -> String {
        match self.output_equipment_id() {
            Some(item) => equipment.item_display_name(item).to_string(),
            None => self.row_key().map(title_from_id).unwrap_or_default(),
        }
    }

    /// **What a single sentence calls this recipe** — the row's name, with the recipe's
    /// [`Self::label`] in brackets when it has one: *Spears (Flint)*, *Hurdles*. For the places that
    /// name one recipe in prose (the running bench, a command's feed line), where the row's name
    /// alone would not say which of an item's recipes is meant.
    pub fn full_name(&self, equipment: &EquipmentConfig) -> String {
        let row = self.row_name(equipment);
        match self.label.as_deref() {
            Some(label) => format!("{row} ({label})"),
            None => row,
        }
    }

    /// **The tier this recipe makes its equipment at**, or `None` for one that names none (a
    /// single-tier item, where [`crate::equipment_config::ItemDefinition::craftable_tier`] is the
    /// fallback and has only one answer).
    ///
    /// The join key for every reader that has to know *which* tier a row would produce: the bench's
    /// delivery, the craft offer's per-recipe readings (`makes`, `lasts`, `ownedAtTier`), and the grade
    /// anchor. One accessor, so a second reading of
    /// `outputs.iter().find_map(...)` cannot come to disagree with it — the same reason
    /// [`Self::output_equipment_id`] exists.
    pub fn output_tier_id(&self) -> Option<&str> {
        self.outputs
            .iter()
            .filter(|output| output.equipment_id().is_some())
            .find_map(|output| output.tier_id())
    }

    /// **This recipe makes nothing a grade can be stamped on** — every output row is a material.
    ///
    /// A grade is a property of a piece of *equipment*: it is carried on the batch
    /// ([`crate::components::BatchGrade`]) and read back off it. A material output carries its own
    /// `characteristics` instead and [`crate::components::MaterialBatch`] has nowhere to put a
    /// grade, so on a material-only recipe there is no grade to stamp and none to quote.
    ///
    /// **One predicate, two callers**: `validate_grades` rejects declared grades here, and
    /// [`crate::systems::preview_grade`] publishes none. A second hand-written copy of the same
    /// `.all(...)` is how the loader and the wire come to disagree about the same recipe.
    pub fn outputs_only_materials(&self) -> bool {
        self.outputs
            .iter()
            .all(|output| output.material_id().is_some())
    }

    /// **The declared grades in BAND order, lowest first**, each with the rung index it names. A key
    /// the band table does not carry is dropped, which `validate_against` makes unreachable.
    pub fn grades_by_band<'a>(
        &'a self,
        materials: &MaterialsConfig,
    ) -> Vec<(usize, &'a str, &'a RecipeGrade)> {
        let mut ordered: Vec<(usize, &str, &RecipeGrade)> = self
            .grades
            .iter()
            .filter_map(|(name, grade)| {
                materials
                    .band_index_of(name)
                    .map(|index| (index, name.as_str(), grade))
            })
            .collect();
        ordered.sort_by_key(|(index, ..)| *index);
        ordered
    }

    /// **The grade a reading comes out at: the BAND it falls in.** One vocabulary rates a hide's
    /// toughness and the sled made out of it, so a reading of `.55` is *good* in both places.
    ///
    /// The name is a property of the object whether or not this recipe declares that band —
    /// declaration governs *effects* only.
    ///
    /// **`None` on two recipes, for the same reason: there is nothing for the word to be a property
    /// of.**
    /// - One that **reads no characteristic** — an alloy has no quality to name.
    /// - One whose outputs are **all materials** ([`Self::outputs_only_materials`]) — a material
    ///   batch carries its own characteristics and has no grade field, so a grade resolved here
    ///   would be stamped on nothing. `reads` is still meaningful on such a recipe, because it also
    ///   picks the spend order (see [`crate::systems::preview_grade`]); it just cannot mean a grade.
    ///
    /// This is the ONE gate, deliberately: every grade in the game is resolved through this call —
    /// the offered row's preview and the drawn pile the bench stamps a batch from — so a recipe that
    /// can carry no grade quotes none in either place.
    pub fn grade_for<'a>(&self, reading: f32, materials: &'a MaterialsConfig) -> Option<&'a str> {
        self.reads_axis()?;
        if self.outputs_only_materials() {
            return None;
        }
        materials.band_name(materials.band_index(reading))
    }

    /// **What the band named `grade` buys — INHERITING THE ONE BELOW IT.** The effects of the
    /// highest-indexed declared grade whose band index is `<= index(grade)`, and an empty slice when
    /// the recipe declares nothing at or below it.
    ///
    /// Inheritance is what lets a recipe write three steps instead of one per rung, and it is why an
    /// undeclared band is still a legal stamp: *"excellent, which buys this item nothing"* is a
    /// coherent thing for an object to be.
    pub fn grade_effects_for(
        &self,
        grade: &str,
        materials: &MaterialsConfig,
    ) -> &[EquipmentEffect] {
        let Some(target) = materials.band_index_of(grade) else {
            return &[];
        };
        self.grades_by_band(materials)
            .into_iter()
            .take_while(|(index, ..)| *index <= target)
            .last()
            .map(|(_, _, grade)| grade.effects.as_slice())
            .unwrap_or_default()
    }
}

/// The recipe book plus the bench dials.
///
/// **The root is deliberately open** — `recipes.json` carries its rationale in `_comment*` keys,
/// exactly as every other config in `src/data/` does. Every record below it is *closed*, which is
/// where the protection is needed: a mistyped `readz` would silently make a recipe gradeless.
#[derive(Debug, Clone, PartialEq, Resource, Deserialize)]
pub struct RecipesConfig {
    pub crafting: CraftingTuning,
    /// Every recipe, by id. A `BTreeMap` so any published catalogue has a stable order.
    pub recipes: BTreeMap<String, RecipeDef>,
}

impl RecipesConfig {
    pub fn builtin() -> Arc<Self> {
        Arc::new(
            Self::from_json_str(BUILTIN_RECIPES_CONFIG)
                .expect("builtin recipes config should parse and validate"),
        )
    }

    pub fn from_json_str(json: &str) -> Result<Self, RecipesConfigError> {
        let config: RecipesConfig = serde_json::from_str(json)?;
        config.validate()?;
        Ok(config)
    }

    pub fn from_file(path: &Path) -> Result<Self, RecipesConfigError> {
        let contents = fs::read_to_string(path).map_err(|source| RecipesConfigError::Read {
            path: path.to_path_buf(),
            source,
        })?;
        RecipesConfig::from_json_str(&contents)
    }

    /// The recipe with this id, or `None`.
    pub fn recipe(&self, id: &str) -> Option<&RecipeDef> {
        self.recipes.get(id)
    }

    /// Every recipe, in id order — the stable iteration a catalogue rides.
    pub fn recipes(&self) -> impl Iterator<Item = (&str, &RecipeDef)> {
        self.recipes.iter().map(|(id, def)| (id.as_str(), def))
    }

    /// **The grade a bare-handed craft of `item` comes out at** — its recipe's [`anchor_band`], the
    /// band the bench material's own `hand_working.quality_ceiling` falls in. `None` for an item the
    /// book cannot make, or whose bench material cannot be worked bare-handed at all.
    ///
    /// It is what a **start-stocked** unit is stamped with
    /// ([`crate::components::BandEquipment::start_stocked_owned`]): `validate_grades_against_item`
    /// already enforces that the anchor grade agrees with the tier each recipe makes, and a spawn
    /// stocks the item's **default** tier — so a shipped spear already performs exactly as an
    /// anchor-grade craft does, and this is the wire finally saying so.
    ///
    /// The join is item → the recipe that makes it, because the book is where an item's *crafted*
    /// facts are written (its name is not one of them — that is the item's own `display_name`).
    /// **Several recipes making one item resolve the first in book order**, which
    /// the shipped book now genuinely has — a spear can be pointed with bone or knapped from stone,
    /// and each row names the tier it makes. The choice between them is not observable here: the
    /// anchor is the band the *bench material's* bare-handed ceiling falls in, every material that
    /// can be worked bare-handed at all ships the same `0.60`, and `0.60` is `good`. It would begin
    /// to matter the day two materials carry different ceilings, and the honest answer then is the
    /// recipe that makes the **default tier** — which is the one the spawn stocks.
    pub fn anchor_grade_for_item<'a>(
        &self,
        item: &str,
        materials: &'a MaterialsConfig,
    ) -> Option<&'a str> {
        let (_, recipe) = self
            .recipes()
            .find(|(_, recipe)| recipe.output_equipment_id() == Some(item))?;
        anchor_band(recipe, materials)
    }

    /// The book's ids, for a refusal message — a player who mistypes a recipe is told what there is.
    pub fn recipe_ids_for_message(&self) -> String {
        self.recipes
            .keys()
            .map(String::as_str)
            .collect::<Vec<_>>()
            .join(", ")
    }

    /// **Invariants a recipe book must satisfy on its own** — everything that can be checked without
    /// the other two tables. Run inside [`Self::from_json_str`], so every load path is covered.
    pub fn validate(&self) -> Result<(), RecipesConfigError> {
        if !self.crafting.progress_per_worker_turn.is_finite()
            || self.crafting.progress_per_worker_turn <= 0.0
        {
            return Err(RecipesConfigError::Invalid {
                field: "crafting.progress_per_worker_turn".to_string(),
                constraint: "be finite and greater than 0 - at 0 no bench could ever finish \
                             anything and every recipe would be silently unmakeable"
                    .to_string(),
                value: self.crafting.progress_per_worker_turn.to_string(),
            });
        }
        if self.recipes.is_empty() {
            return Err(RecipesConfigError::InvalidBook {
                reason: "the recipe book is empty - nothing could ever be made".to_string(),
            });
        }
        for (id, recipe) in &self.recipes {
            self.validate_recipe(id, recipe)?;
        }
        self.validate_labels()
    }

    /// **A LABEL EXISTS TO TELL SIBLINGS APART, so it is required exactly where there are siblings.**
    ///
    /// Two recipes that make the same thing ([`RecipeDef::row_key`]) are two routes to one ledger row,
    /// and the player picks between them by label — an unlabelled one would be a radio button with no
    /// word beside it. A recipe that is the **only** one making its output has nothing to be told
    /// apart from, so nothing can ever show its label, and a label there is dead config that reads as
    /// if it did something.
    ///
    /// A blank label is a missing one: it would render as the same empty button.
    fn validate_labels(&self) -> Result<(), RecipesConfigError> {
        let mut makers: BTreeMap<&str, usize> = BTreeMap::new();
        for recipe in self.recipes.values() {
            if let Some(key) = recipe.row_key() {
                *makers.entry(key).or_default() += 1;
            }
        }
        for (id, recipe) in &self.recipes {
            let Some(key) = recipe.row_key() else {
                continue;
            };
            let has_siblings = makers.get(key).is_some_and(|count| *count > SOLE_RECIPE);
            let label = recipe.label.as_deref().map(str::trim);
            match (has_siblings, label) {
                (true, None) | (true, Some("")) => {
                    return Err(RecipesConfigError::InvalidBook {
                        reason: format!(
                            "recipe '{id}' makes '{key}', which another recipe also makes, but \
                             declares no label - two routes to one thing are told apart by label, \
                             and an unlabelled one would be a choice with no word beside it"
                        ),
                    })
                }
                (false, Some(_)) => {
                    return Err(RecipesConfigError::InvalidBook {
                        reason: format!(
                        "recipe '{id}' is the only recipe making '{key}' but declares a label - \
                             a label tells sibling recipes apart, so on a lone recipe nothing can \
                             show it"
                    ),
                    })
                }
                _ => {}
            }
        }
        Ok(())
    }

    fn validate_recipe(&self, id: &str, recipe: &RecipeDef) -> Result<(), RecipesConfigError> {
        if !recipe.work.is_finite() || recipe.work <= 0.0 {
            return Err(RecipesConfigError::Invalid {
                field: format!("recipes.{id}.work"),
                constraint:
                    "be finite and greater than 0 - a recipe finished before it is started \
                             would complete on the turn it is chosen, forever"
                        .to_string(),
                value: recipe.work.to_string(),
            });
        }
        if recipe.crafters_per_item < MIN_CRAFTERS_PER_ITEM {
            return Err(RecipesConfigError::ZeroCraftersPerItem {
                recipe: id.to_string(),
            });
        }
        if recipe.inputs.is_empty() {
            return Err(RecipesConfigError::InvalidBook {
                reason: format!(
                    "recipe '{id}' consumes nothing - there would be no material to work, no craft \
                     to practise and no reading to grade it by"
                ),
            });
        }
        if recipe.outputs.is_empty() {
            return Err(RecipesConfigError::InvalidBook {
                reason: format!("recipe '{id}' produces nothing"),
            });
        }
        for (index, input) in recipe.inputs.iter().enumerate() {
            if !input.amount.is_finite() || input.amount <= 0.0 {
                return Err(RecipesConfigError::Invalid {
                    field: format!("recipes.{id}.inputs[{index}].amount"),
                    constraint: "be finite and greater than 0".to_string(),
                    value: input.amount.to_string(),
                });
            }
            if recipe.inputs[..index]
                .iter()
                .any(|prior| prior.material == input.material)
            {
                return Err(RecipesConfigError::InvalidBook {
                    reason: format!(
                        "recipe '{id}' names the material '{}' twice in its inputs - one draw is \
                         made per material, so the second row would be silently dropped",
                        input.material
                    ),
                });
            }
        }
        // **EXACTLY ONE input may carry `reads`** - a recipe that read two axes would have two
        // answers to the one question the grade asks.
        let reading_rows = recipe
            .inputs
            .iter()
            .filter(|input| input.reads.is_some())
            .count();
        if reading_rows > 1 {
            return Err(RecipesConfigError::InvalidBook {
                reason: format!(
                    "recipe '{id}' reads {reading_rows} characteristics - exactly one input may \
                     carry `reads`, because one reading selects one grade"
                ),
            });
        }
        for (index, output) in recipe.outputs.iter().enumerate() {
            if !output.amount.is_finite() || output.amount <= 0.0 {
                return Err(RecipesConfigError::Invalid {
                    field: format!("recipes.{id}.outputs[{index}].amount"),
                    constraint: "be finite and greater than 0".to_string(),
                    value: output.amount.to_string(),
                });
            }
            match (&output.equipment, &output.material) {
                (Some(_), Some(_)) | (None, None) => {
                    return Err(RecipesConfigError::InvalidBook {
                        reason: format!(
                            "recipe '{id}' outputs[{index}] must name exactly one of `equipment` \
                             or `material`"
                        ),
                    })
                }
                (Some(_), None) if !output.characteristics.is_empty() => {
                    return Err(RecipesConfigError::InvalidBook {
                        reason: format!(
                            "recipe '{id}' outputs[{index}] makes equipment but states \
                             characteristics - a piece of equipment carries a GRADE, not a \
                             characteristic vector, and the readings would be read by nothing"
                        ),
                    })
                }
                (None, Some(_)) if output.characteristics.is_empty() => {
                    return Err(RecipesConfigError::InvalidBook {
                        reason: format!(
                            "recipe '{id}' outputs[{index}] makes a material but states no \
                             characteristics - the store's merge key would have nothing to derive \
                             from"
                        ),
                    })
                }
                // **THE MIRROR OF THE CHARACTERISTICS RULE, ONE FIELD OVER.** A tier is a rung of a
                // piece of equipment's own quality ladder; a material carries a characteristic
                // vector and [`crate::components::MaterialBatch`] has nowhere to put a tier, so the
                // word would be read by nothing.
                (None, Some(_)) if output.tier.is_some() => {
                    return Err(RecipesConfigError::InvalidBook {
                        reason: format!(
                            "recipe '{id}' outputs[{index}] makes a material but names a tier - a \
                             tier is a rung of an ITEM's quality ladder, and a material batch \
                             carries its own characteristics instead"
                        ),
                    })
                }
                _ => {}
            }
            let duplicate = recipe.outputs[..index].iter().any(|prior| {
                prior.equipment_id() == output.equipment_id()
                    && prior.material_id() == output.material_id()
            });
            if duplicate {
                return Err(RecipesConfigError::InvalidBook {
                    reason: format!("recipe '{id}' outputs the same thing twice at [{index}]"),
                });
            }
        }
        self.validate_grades(id, recipe)
    }

    fn validate_grades(&self, id: &str, recipe: &RecipeDef) -> Result<(), RecipesConfigError> {
        if recipe.grades.is_empty() {
            return Ok(());
        }
        // **Grades need something to select them.** A recipe with grades and no `reads` would have
        // an unreachable ladder and no way to say which rung an output landed on.
        if recipe.reads_axis().is_none() {
            return Err(RecipesConfigError::InvalidBook {
                reason: format!(
                    "recipe '{id}' declares grades but reads no characteristic - nothing would \
                     select the grade"
                ),
            });
        }
        // **A grade is a property of a piece of equipment.** A material output carries its own
        // characteristics instead, so grading one would be two answers to the same question.
        if recipe.outputs_only_materials() {
            return Err(RecipesConfigError::InvalidBook {
                reason: format!(
                    "recipe '{id}' declares grades but outputs only materials - a material carries \
                     its own characteristics, so the grade would be read by nothing"
                ),
            });
        }
        // **The band NAMES are checked at the composition seam** — this table does not carry the
        // rating vocabulary, so `validate_against` is where a key that is not a band, and a lowest
        // grade that is not the first band, are rejected.
        for (name, grade) in &recipe.grades {
            for (index, effect) in grade.effects.iter().enumerate() {
                let value = effect.tier.value();
                if !value.is_finite() || value < 0.0 {
                    return Err(RecipesConfigError::Invalid {
                        field: format!("recipes.{id}.grades.{name}.effects[{index}]"),
                        constraint: "be finite and not negative".to_string(),
                        value: value.to_string(),
                    });
                }
                if grade.effects[..index]
                    .iter()
                    .any(|prior| prior.stat == effect.stat)
                {
                    return Err(RecipesConfigError::InvalidBook {
                        reason: format!(
                            "recipe '{id}' grade '{name}' declares the same stat twice - the \
                             second would be silently dead"
                        ),
                    });
                }
            }
        }
        Ok(())
    }

    /// **The cross-config seam** — every id this book spells, reconciled against the two tables that
    /// own them. Run at the composition seam in `build_headless_app`, because it is the only place
    /// all three configs are in scope at once.
    ///
    /// It is the `UnknownItem` debt again: a material id and an item id are `String`s, so a recipe
    /// naming `spearz` would parse, validate, and then make nothing forever.
    pub fn validate_against(
        &self,
        materials: &MaterialsConfig,
        equipment: &EquipmentConfig,
    ) -> Result<(), RecipesConfigError> {
        let crafts = crafts_declared_by(materials);
        for (id, recipe) in &self.recipes {
            Self::validate_grade_bands(id, recipe, materials)?;
            for input in &recipe.inputs {
                let Some(def) = materials.material(&input.material) else {
                    return Err(RecipesConfigError::UnknownMaterial {
                        recipe: id.clone(),
                        material: input.material.clone(),
                    });
                };
                if let Some(variety) = &input.variety {
                    if !def.varieties.contains_key(variety) {
                        return Err(RecipesConfigError::InvalidBook {
                            reason: format!(
                                "recipe '{id}' wants the variety '{variety}' of '{}', which that \
                                 material does not declare",
                                input.material
                            ),
                        });
                    }
                }
                if let Some(axis) = &input.reads {
                    if !def.characteristics.iter().any(|known| known == axis) {
                        return Err(RecipesConfigError::InvalidBook {
                            reason: format!(
                                "recipe '{id}' reads '{axis}' off '{}', which is not an axis that \
                                 material declares",
                                input.material
                            ),
                        });
                    }
                }
            }
            for output in &recipe.outputs {
                if let Some(item) = output.equipment_id() {
                    if equipment.item(item).is_none() {
                        return Err(RecipesConfigError::UnknownItem {
                            recipe: id.clone(),
                            item: item.to_string(),
                        });
                    }
                    // **A TOOL IS NEVER MADE FROM A MATERIAL OF THE CRAFT IT BOUNDS.** Otherwise
                    // you would need the scarce material to build the thing that stretches it,
                    // which is the opposite of what a tool is for — and it is also half of what
                    // makes the knowledge deadlock unrepresentable (see `requires_knowledge`).
                    if let Some(bounded) = equipment.item(item).and_then(|def| def.bounds_craft()) {
                        if let Some(input) = recipe
                            .inputs
                            .iter()
                            .find(|input| materials.craft_of(&input.material) == Some(bounded))
                        {
                            return Err(RecipesConfigError::InvalidBook {
                                reason: format!(
                                    "recipe '{id}' makes '{item}', which bounds the craft \
                                     '{bounded}', out of '{}', a material of that craft - a tool \
                                     must never cost what it stretches",
                                    input.material
                                ),
                            });
                        }
                    }
                    // **THE TIER THE ROW MAKES THE ITEM AT, reconciled against the item's own
                    // ladder** — a tier id is a `String` like every other, so `flnt` would parse,
                    // validate, and then stamp every batch with a rung the roster does not carry.
                    //
                    // **And REQUIRED the moment the item has a choice.** With two tiers and no
                    // declaration the bench would fall back to `craftable_tier`, which answers the
                    // LAST satisfiable rung — so the bone recipe would deliver flint spears. The
                    // field is mandatory there rather than defaulted, because a default is exactly
                    // the silently-wrong answer.
                    if let Some(def) = equipment.item(item) {
                        match output.tier_id() {
                            Some(tier) if def.tier(tier).is_none() => {
                                return Err(RecipesConfigError::InvalidBook {
                                    reason: format!(
                                        "recipe '{id}' makes '{item}' at the tier '{tier}', which \
                                         that item does not declare"
                                    ),
                                })
                            }
                            None if def.tiers.len() > 1 => {
                                return Err(RecipesConfigError::InvalidBook {
                                    reason: format!(
                                        "recipe '{id}' makes '{item}', which declares {} tiers, \
                                         without naming one - a recipe is what knows which tier it \
                                         makes, and falling back would stamp the last satisfiable \
                                         rung",
                                        def.tiers.len()
                                    ),
                                })
                            }
                            _ => {}
                        }
                    }
                    // **A COUNT-BEARING LEDGER CANNOT BANK HALF A SPEAR.** An equipment output's
                    // `amount` becomes a batch's `count`, so a fractional row would either round
                    // (inventing or destroying an item) or truncate to nothing.
                    if output.amount.fract() != 0.0 {
                        return Err(RecipesConfigError::InvalidBook {
                            reason: format!(
                                "recipe '{id}' makes {} of '{item}' - an equipment output is counted \
                                 in whole items",
                                output.amount
                            ),
                        });
                    }
                    Self::validate_grades_against_item(id, recipe, item, equipment, materials)?;
                }
                if let Some(material) = output.material_id() {
                    let Some(def) = materials.material(material) else {
                        return Err(RecipesConfigError::UnknownMaterial {
                            recipe: id.clone(),
                            material: material.to_string(),
                        });
                    };
                    // **EXACTLY the declared axes, both directions** — the same rule a source's
                    // yield row follows, and for the same reason: a defaulted axis is a silently
                    // wrong reading and an invented one is read by nothing.
                    for axis in &def.characteristics {
                        if !output.characteristics.contains_key(axis) {
                            return Err(RecipesConfigError::InvalidBook {
                                reason: format!(
                                    "recipe '{id}' outputs '{material}' without stating '{axis}'"
                                ),
                            });
                        }
                    }
                    for (axis, reading) in &output.characteristics {
                        if !def.characteristics.iter().any(|known| known == axis) {
                            return Err(RecipesConfigError::InvalidBook {
                                reason: format!(
                                    "recipe '{id}' outputs '{material}' stating '{axis}', which \
                                     that material does not declare"
                                ),
                            });
                        }
                        match reading {
                            OutputReading::Fixed(value) => {
                                if !reading_in_range(*value) {
                                    return Err(RecipesConfigError::Invalid {
                                        field: format!("recipes.{id}.outputs.{material}.{axis}"),
                                        constraint: format!(
                                            "be finite and within {READING_MIN}..={READING_MAX}"
                                        ),
                                        value: value.to_string(),
                                    });
                                }
                            }
                            OutputReading::Copied {
                                material: from,
                                axis: from_axis,
                            } => {
                                let declares = recipe.inputs.iter().any(|input| {
                                    input.material == *from
                                        && materials.material(from).is_some_and(|input_def| {
                                            input_def
                                                .characteristics
                                                .iter()
                                                .any(|known| known == from_axis)
                                        })
                                });
                                if !declares {
                                    return Err(RecipesConfigError::InvalidBook {
                                        reason: format!(
                                            "recipe '{id}' copies '{material}'.'{axis}' from \
                                             '{from}.{from_axis}', which is not an axis of one of \
                                             its own input materials"
                                        ),
                                    });
                                }
                            }
                        }
                    }
                }
            }
            // **The recipe's craft IS the craft of the material it works.** Stated in the file
            // because that is where a reader needs it, validated here so it cannot drift from the
            // material the bench actually draws.
            let Some(bench_material) = recipe.bench_material() else {
                return Err(RecipesConfigError::InvalidBook {
                    reason: format!("recipe '{id}' works no material"),
                });
            };
            // **A craftless material has no bench, so no recipe may work it.** Caught here rather
            // than falling through the equality below as an empty `expected`, because *"the craft
            // is ''"* is not the fact — the fact is that nothing works this material yet.
            let Some(expected) = materials
                .material(bench_material)
                .and_then(|def| def.craft.as_deref())
            else {
                return Err(RecipesConfigError::InvalidBook {
                    reason: format!(
                        "recipe '{id}' works '{bench_material}', which names no craft - nothing \
                         works that material yet, so no recipe can be written against it"
                    ),
                });
            };
            if recipe.craft != expected {
                return Err(RecipesConfigError::InvalidBook {
                    reason: format!(
                        "recipe '{id}' declares the craft '{}' but works '{bench_material}', whose \
                         craft is '{expected}'",
                        recipe.craft
                    ),
                });
            }
            // **A bench tool is gated on the craft of the material it BOUNDS (works), and on
            // nothing else.** `requires_knowledge` is exactly `[craft(bounded)]`. Its inputs' crafts
            // are not required. The bounded material must be hand-workable: that is what keeps the
            // gate from deadlocking, because the craft is learnable bare-handed before the tool
            // exists (`metal`, with no `hand_working`, would be refused).
            let bounded_by_output = recipe
                .outputs
                .iter()
                .filter_map(|output| output.equipment_id())
                .find_map(|item| equipment.item(item).and_then(|def| def.bounds_craft()));
            if let Some(bounded_craft) = bounded_by_output {
                if !materials.craft_has_hand_working_material(bounded_craft) {
                    return Err(RecipesConfigError::InvalidBook {
                        reason: format!(
                            "recipe '{id}' makes a tool for the craft '{bounded_craft}', which has \
                             no hand-workable material - the craft could not be learned before the \
                             tool exists, so the gate would deadlock"
                        ),
                    });
                }
                if recipe.requires_knowledge.len() != 1
                    || recipe.requires_knowledge[0] != bounded_craft
                {
                    return Err(RecipesConfigError::InvalidBook {
                        reason: format!(
                            "recipe '{id}' makes a tool for '{bounded_craft}' and must require exactly \
                             [\"{bounded_craft}\"], the craft it serves - got {:?}",
                            recipe.requires_knowledge
                        ),
                    });
                }
                continue;
            }
            // **A non-tool recipe is gated on the crafts of what it is MADE FROM.**
            for craft in &recipe.requires_knowledge {
                if !crafts.contains(&craft.as_str()) {
                    return Err(RecipesConfigError::InvalidBook {
                        reason: format!(
                            "recipe '{id}' requires the craft '{craft}', which no material declares"
                        ),
                    });
                }
                let from_an_input = recipe.inputs.iter().any(|input| {
                    materials
                        .material(&input.material)
                        .is_some_and(|def| def.craft.as_deref() == Some(craft.as_str()))
                });
                if !from_an_input {
                    return Err(RecipesConfigError::InvalidBook {
                        reason: format!(
                            "recipe '{id}' requires the craft '{craft}', which none of its own \
                             input materials is worked by"
                        ),
                    });
                }
            }
        }
        Ok(())
    }

    /// **A GRADE KEY IS A `characteristic_bands` NAME** — the whole of *"one quality ladder for the
    /// whole game"*, enforced rather than left to convention.
    ///
    /// Two rejections, and the second is the one that keeps the ladder total: the **lowest** declared
    /// grade must name the **first** band, because something has to answer for a reading of `0.0` and
    /// inheritance only ever looks *down*.
    fn validate_grade_bands(
        id: &str,
        recipe: &RecipeDef,
        materials: &MaterialsConfig,
    ) -> Result<(), RecipesConfigError> {
        let mut lowest: Option<usize> = None;
        for name in recipe.grades.keys() {
            let Some(index) = materials.band_index_of(name) else {
                return Err(RecipesConfigError::InvalidBook {
                    reason: format!(
                        "recipe '{id}' declares the grade '{name}', which is not a \
                         `characteristic_bands` rung - a grade IS a band, so a second vocabulary \
                         here is a second set of cut points to drift from"
                    ),
                });
            };
            lowest = Some(lowest.map_or(index, |current: usize| current.min(index)));
        }
        let Some(lowest) = lowest else {
            return Ok(());
        };
        if lowest != FIRST_GRADE_BAND_INDEX {
            return Err(RecipesConfigError::InvalidBook {
                reason: format!(
                    "recipe '{id}''s lowest grade names the band at rung {lowest}, not the first one \
                     - a band a recipe does not declare inherits the one BELOW it, so nothing would \
                     answer for a reading of {READING_MIN}"
                ),
            });
        }
        Ok(())
    }

    /// **WHAT A GRADE MAY SAY ABOUT THE THING IT MAKES.** A grade declares absolutes on a *crafted*
    /// item, so every rule here is about it not becoming a second home for a number that already
    /// has one — the objection that kept every grade's payload empty until the tier owned these.
    ///
    /// - **Only a stat the recipe's OWN OUTPUT TIER declares.** What the material buys sits on the
    ///   tier; a grade *replaces* one of those values and may never introduce a stat the item does
    ///   not otherwise have. A grade naming `scout_vantage_range` on the sled — a stat that item
    ///   never declares — would be exactly the second home. **The scan is one tier wide, not the
    ///   whole ladder**: a grade replaces what *that* tier bought, so a flint recipe grading a stat
    ///   only the plain tier carries would be grading a number its own output does not have.
    /// - **The mass bounds are restated verbatim.** A grade's effect is what
    ///   [`crate::equipment_config::LiveItem::effect_entry`] answers with, bounds included, so an
    ///   excellent snare that dropped `max_body_mass` would quietly become a mammoth trap.
    /// - **The build bounds are restated verbatim too** — [`EquipmentEffect::branch`] and
    ///   [`EquipmentEffect::rung`], for the same reason one stat over. A graded batch's
    ///   `build_work` is what [`crate::equipment_config::LiveItem::build_work_entries`] answers with,
    ///   and an absent branch *serves every web* ([`EquipmentEffect::serves_build`]) — so an
    ///   excellent crook that dropped `branch: animal` would quietly speed a plant build too.
    /// - **The ANCHOR grade equals the OUTPUT TIER's value** — see [`anchor_band`]. That is what
    ///   makes a bare-handed craft off the best material a band can work by hand reproduce that
    ///   tier's shipped numbers exactly, and it is what stops the two drifting: the tier stays the
    ///   one home, and the grades are a spread around it. **Which tier is the recipe's to say**
    ///   ([`RecipeDef::output_tier_id`]), falling back to the default for a single-tier item — an
    ///   item with two tiers has two recipes and two anchors, and pinning both against `tiers[0]`
    ///   would demand a flint spear hit exactly as hard as a bone one.
    fn validate_grades_against_item(
        id: &str,
        recipe: &RecipeDef,
        item: &str,
        equipment: &EquipmentConfig,
        materials: &MaterialsConfig,
    ) -> Result<(), RecipesConfigError> {
        let Some(def) = equipment.item(item) else {
            return Ok(());
        };
        let output_tier = recipe
            .output_tier_id()
            .and_then(|tier| def.tier(tier))
            .unwrap_or_else(|| def.default_tier());
        for (name, grade) in &recipe.grades {
            for effect in &grade.effects {
                let Some(tier_effect) = output_tier.effects.iter().find(|e| e.stat == effect.stat)
                else {
                    return Err(RecipesConfigError::InvalidBook {
                        reason: format!(
                            "recipe '{id}' grade '{name}' declares {:?}, which '{item}''s tier \
                             '{}' does not declare - a grade replaces what the material bought, it \
                             may not be a second home for a number that lives elsewhere",
                            effect.stat, output_tier.id
                        ),
                    });
                };
                if effect.min_body_mass != tier_effect.min_body_mass
                    || effect.max_body_mass != tier_effect.max_body_mass
                {
                    return Err(RecipesConfigError::InvalidBook {
                        reason: format!(
                            "recipe '{id}' grade '{name}' declares {:?} without '{item}''s own mass \
                             bounds - a grade replaces the effect entire, so a dropped bound would \
                             silently widen what the item reaches",
                            effect.stat
                        ),
                    });
                }
                if effect.branch != tier_effect.branch || effect.rung != tier_effect.rung {
                    return Err(RecipesConfigError::InvalidBook {
                        reason: format!(
                            "recipe '{id}' grade '{name}' declares {:?} without '{item}''s own \
                             `branch`/`rung` - a grade replaces the effect entire, so a dropped or \
                             changed build bound would hand the tool to the other web's builds (or \
                             to none)",
                            effect.stat
                        ),
                    });
                }
            }
        }
        // **The anchor, resolved AFTER inheritance** — a recipe that declares nothing at the anchor
        // band still answers with whatever it inherits there, and that is the value the check is
        // about. A bench material with no bare-handed rate at all has no anchor and no check.
        let Some(anchor) = anchor_band(recipe, materials) else {
            return Ok(());
        };
        for effect in recipe.grade_effects_for(anchor, materials) {
            let shipped = output_tier
                .effects
                .iter()
                .find(|e| e.stat == effect.stat)
                .map_or(effect.tier.value(), |e| e.tier.value());
            if effect.tier.value() != shipped {
                return Err(RecipesConfigError::InvalidBook {
                    reason: format!(
                        "recipe '{id}' resolves {:?} = {} at its anchor band '{anchor}', which is not \
                         what '{item}''s tier '{}' declares ({shipped}) - a bare-handed craft off \
                         the best material that band can work by hand must reproduce the shipped item \
                         exactly",
                        effect.stat,
                        effect.tier.value(),
                        output_tier.id
                    ),
                });
            }
        }
        Ok(())
    }
}

/// **THE ANCHOR BAND — DERIVED, never a literal.**
///
/// The band the recipe's **bench material**'s bare-handed
/// [`crate::materials_config::HandWorking::quality_ceiling`] falls in. That is the best a band with
/// no tool can reach, so pinning it to the shipped item is what makes *"a tool run dry drops the band
/// back to the rate the game already ships at rather than into a spiral"* true by construction.
///
/// Reading the ceiling rather than naming a rung is the same shape this model already chose twice —
/// `dispersion` multiplies a species' own `wariness` rather than reading a "jumpy" flag, and
/// `max_body_mass` reads `body_mass` rather than a `size_class`. A material with **no**
/// `hand_working` cannot be worked bare-handed at all, so it has no anchor and the check does not
/// apply.
fn anchor_band<'a>(recipe: &RecipeDef, materials: &'a MaterialsConfig) -> Option<&'a str> {
    let ceiling = materials
        .material(recipe.bench_material()?)?
        .hand_working?
        .quality_ceiling;
    materials.band_name(materials.band_index(ceiling))
}

/// A reading is a position on an axis, so it has both ends. Same bound the materials table applies,
/// named once per file that checks one.
fn reading_in_range(value: f32) -> bool {
    value.is_finite() && (READING_MIN..=READING_MAX).contains(&value)
}

/// Why a recipe book cannot be used.
#[derive(Debug, Error)]
pub enum RecipesConfigError {
    #[error("failed to read recipes config from {path:?}: {source}")]
    Read {
        path: PathBuf,
        #[source]
        source: io::Error,
    },
    #[error("failed to parse recipes config: {0}")]
    Parse(#[from] serde_json::Error),
    #[error("invalid recipes config: `{field}` must {constraint}, got {value}")]
    Invalid {
        field: String,
        constraint: String,
        value: String,
    },
    #[error("invalid recipes config: {reason}")]
    InvalidBook { reason: String },
    #[error("recipe '{recipe}' names '{material}', which is not a material")]
    UnknownMaterial { recipe: String, material: String },
    #[error("recipe '{recipe}' names '{item}', which is not an equipment item")]
    UnknownItem { recipe: String, item: String },
    #[error(
        "recipe '{recipe}' has crafters_per_item 0 - an item nobody can work can never be made"
    )]
    ZeroCraftersPerItem { recipe: String },
}

impl ConfigLoadError for RecipesConfigError {
    /// Only a genuinely absent file is a benign absence; every other variant is a file that is there
    /// and wrong, which the boot loader refuses to paper over with the builtin.
    fn is_not_found(&self) -> bool {
        matches!(self, Self::Read { source, .. } if source.kind() == io::ErrorKind::NotFound)
    }
}

/// Handle for accessing the recipe book.
#[derive(Resource, Debug, Clone)]
pub struct RecipesConfigHandle(pub Arc<RecipesConfig>);

impl RecipesConfigHandle {
    pub fn new(config: Arc<RecipesConfig>) -> Self {
        Self(config)
    }

    pub fn get(&self) -> Arc<RecipesConfig> {
        Arc::clone(&self.0)
    }

    pub fn replace(&mut self, config: Arc<RecipesConfig>) {
        self.0 = config;
    }
}

impl Default for RecipesConfigHandle {
    fn default() -> Self {
        Self(RecipesConfig::builtin())
    }
}

/// Metadata about the recipe book source.
#[derive(Resource, Debug, Clone, Default)]
pub struct RecipesConfigMetadata {
    path: Option<PathBuf>,
}

impl RecipesConfigMetadata {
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

/// Load the recipe book from the environment (`RECIPES_CONFIG_PATH`) or the default data path.
///
/// **Cross-config validation is the caller's**, because the materials table and the item table are
/// only both in scope at the composition seam — see [`RecipesConfig::validate_against`], which
/// `build_headless_app` runs immediately after this.
pub fn load_recipes_config_from_env() -> (Arc<RecipesConfig>, RecipesConfigMetadata) {
    let (config, source) = load_config_from_env(
        "RECIPES_CONFIG_PATH",
        "recipes_config",
        "src/data/recipes.json",
        RecipesConfig::builtin,
        RecipesConfig::from_file,
    );
    (config, RecipesConfigMetadata::new(source))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn builtin() -> RecipesConfig {
        RecipesConfig::from_json_str(BUILTIN_RECIPES_CONFIG).expect("builtin parses")
    }

    /// The shipped book with one field replaced, so each rejection test states exactly the one thing
    /// it broke.
    fn mutated(mutate: impl FnOnce(&mut serde_json::Value)) -> RecipesConfigError {
        let mut json: serde_json::Value =
            serde_json::from_str(BUILTIN_RECIPES_CONFIG).expect("builtin parses as json");
        mutate(&mut json);
        RecipesConfig::from_json_str(&json.to_string())
            .expect_err("the mutated book must be rejected")
    }

    /// [`mutated`]'s twin for a rule only the **composition seam** can see: the book still validates
    /// on its own, and is then reconciled against the two tables it names ids — and band names —
    /// from.
    fn reconciled(mutate: impl FnOnce(&mut serde_json::Value)) -> RecipesConfigError {
        let mut json: serde_json::Value =
            serde_json::from_str(BUILTIN_RECIPES_CONFIG).expect("builtin parses as json");
        mutate(&mut json);
        RecipesConfig::from_json_str(&json.to_string())
            .expect("the mutated book is still self-consistent")
            .validate_against(&MaterialsConfig::builtin(), &EquipmentConfig::builtin())
            .expect_err("the cross-config check must reject it")
    }

    /// The shipped book reconciled against the two tables it names ids from — the same call
    /// `build_headless_app` makes, run here so a broken cross-reference fails a unit test rather
    /// than a boot.
    #[test]
    fn the_builtin_book_parses_validates_and_reconciles() {
        let recipes = builtin();
        let materials = MaterialsConfig::builtin();
        recipes
            .validate_against(&materials, &EquipmentConfig::builtin())
            .expect("the shipped book must reconcile against the shipped tables");
        for (id, recipe) in recipes.recipes() {
            assert!(
                recipe.reads_axis().is_some(),
                "recipe '{id}' reads no characteristic - every shipped recipe names one, whether to \
                 grade what it makes or (on a material-only recipe) only to fix the spend order"
            );
            // **A GRADE IS GATED ON WHAT THE RECIPE MAKES, not only on what it reads.** This arm was
            // once unconditional, on the claim that *"every shipped recipe makes equipment, and a
            // graded output needs a reading"* — `hurdles` does not make equipment, and a material
            // batch has nowhere to carry a grade.
            if recipe.outputs_only_materials() {
                assert_eq!(
                    recipe.grade_for(READING_MIN, &materials),
                    None,
                    "recipe '{id}' makes only materials, so there is nothing for a grade to be a \
                     property of - quoting one would promise an outcome no batch can carry"
                );
            } else {
                assert!(
                    recipe.grade_for(READING_MIN, &materials).is_some(),
                    "recipe '{id}' leaves the bottom of the reading range ungraded"
                );
            }
        }
        // **LIVENESS: both arms are exercised by the shipped book.** With no material-only recipe the
        // first arm is vacuous and nothing pins the gate; with every recipe material-only the second
        // is, and a build that stopped grading altogether would pass.
        let material_only: Vec<&str> = recipes
            .recipes()
            .filter(|(_, recipe)| recipe.outputs_only_materials())
            .map(|(id, _)| id)
            .collect();
        assert_eq!(
            material_only,
            vec!["cordage", "hurdles", "hurdles_wattle", "leather", "timber"],
            "the shipped book's material-only recipes"
        );
        assert!(
            recipes.recipes().count() > material_only.len(),
            "…and the rest make equipment, or the graded arm above proves nothing"
        );
    }

    /// **THE ANCHOR GRADE IS THE SHIPPED NUMBER**, and the anchor is *derived*: the band the recipe's
    /// bench material's bare-handed `hand_working.quality_ceiling` falls in. So a bare-handed craft
    /// off the best material that band can work by hand reproduces today's game exactly, and a tool
    /// run dry drops back to the shipped rate rather than into a spiral.
    ///
    /// **Both directions, plus a liveness assertion.** *"Every anchor grade agrees with its item"* is
    /// trivially true of a book whose grades declare nothing, so the rungs either side must be seen
    /// to genuinely bracket it — one strictly below and one strictly above, on the shipped book.
    ///
    /// **Each recipe is bracketed against ITS OWN OUTPUT TIER**, not against the item's default: a
    /// flint spear's ladder fans around `26` and a bone one's around `20`, and pinning both to
    /// `tiers[0]` would demand the two be the same weapon.
    #[test]
    fn the_anchor_grade_reproduces_the_shipped_item_and_the_others_bracket_it() {
        let equipment = EquipmentConfig::builtin();
        let materials = MaterialsConfig::builtin();
        let (mut saw_anchor, mut saw_below, mut saw_above) = (false, false, false);
        for (id, recipe) in builtin().recipes() {
            let Some(item) = recipe
                .outputs
                .iter()
                .find_map(|output| output.equipment_id())
                .and_then(|item| equipment.item(item))
            else {
                continue;
            };
            let output_tier = recipe
                .output_tier_id()
                .and_then(|tier| item.tier(tier))
                .unwrap_or_else(|| item.default_tier());
            let anchor = anchor_band(recipe, &materials)
                .unwrap_or_else(|| panic!("recipe '{id}' works a hand-workable material"));
            let anchor_index = materials
                .band_index_of(anchor)
                .expect("the anchor is a declared band");
            for (index, name, grade) in recipe.grades_by_band(&materials) {
                for effect in &grade.effects {
                    let shipped = output_tier
                        .effects
                        .iter()
                        .find(|tier| tier.stat == effect.stat)
                        .map(|tier| tier.tier.value())
                        .unwrap_or_else(|| {
                            panic!(
                                "recipe '{id}' grade '{name}' declares a stat the tier it makes \
                                 ('{}') does not",
                                output_tier.id
                            )
                        });
                    let value = effect.tier.value();
                    match index.cmp(&anchor_index) {
                        std::cmp::Ordering::Equal => {
                            saw_anchor = true;
                            assert_eq!(
                                value, shipped,
                                "recipe '{id}' grade '{name}' is the anchor and must reproduce the \
                                 shipped item exactly"
                            );
                        }
                        std::cmp::Ordering::Less => {
                            saw_below = true;
                            assert!(
                                value < shipped,
                                "recipe '{id}' grade '{name}' sits below the anchor and must cost \
                                 something: {value} vs {shipped}"
                            );
                        }
                        std::cmp::Ordering::Greater => {
                            saw_above = true;
                            assert!(
                                value > shipped,
                                "recipe '{id}' grade '{name}' sits above the anchor and must buy \
                                 something: {value} vs {shipped}"
                            );
                        }
                    }
                }
            }
        }
        assert!(
            saw_anchor && saw_below && saw_above,
            "the shipped book must actually BRACKET its anchor - saw anchor {saw_anchor}, below \
             {saw_below}, above {saw_above}; without all three the agreement above is vacuous"
        );
    }

    /// **A reading is graded by the BAND it falls in** — the same table that rates the hide it was
    /// made from, with no seams of the recipe's own.
    #[test]
    fn a_reading_is_graded_by_the_band_it_falls_in() {
        let recipes = builtin();
        let materials = MaterialsConfig::builtin();
        let sled = recipes.recipe("sled").expect("the sled is shipped");
        for (reading, expected) in [
            (READING_MIN, "poor"),
            (0.29, "poor"),
            (0.30, "fair"),
            (0.55, "good"),
            (READING_MAX, "excellent"),
        ] {
            assert_eq!(
                sled.grade_for(reading, &materials),
                Some(expected),
                "a reading of {reading} is '{expected}' on the rail and on the sled alike"
            );
        }
    }

    /// **A BAND A RECIPE DOES NOT DECLARE INHERITS THE ONE BELOW IT.** Exercised by a fixture,
    /// because every shipped recipe either declares all four rungs or declares none — so nothing in
    /// the book reaches this rule, exactly as nothing reaches `materials.json`'s varieties or
    /// `equipment.json`'s bronze tier.
    #[test]
    fn a_band_a_recipe_does_not_declare_inherits_the_one_below_it() {
        let materials = MaterialsConfig::builtin();
        let equipment = EquipmentConfig::builtin();
        let recipes = RecipesConfig::from_json_str(
            r#"{
                "crafting": { "progress_per_worker_turn": 1.0 },
                "recipes": {
                    "spears": {
                        "craft": "bone_working",
                        "work": 6.0,
                        "crafters_per_item": 1,
                        "inputs": [ { "material": "bone", "amount": 1.0, "reads": "density" } ],
                        "outputs": [
                            { "equipment": "spears", "amount": 1.0, "tier": "plain" }
                        ],
                        "grades": {
                            "poor": { "effects": [ { "stat": "attack", "equipped": 15.0 } ] },
                            "good": { "effects": [ { "stat": "attack", "equipped": 20.0 } ] }
                        }
                    }
                }
            }"#,
        )
        .expect("a two-rung ladder is a legal book");
        recipes
            .validate_against(&materials, &equipment)
            .expect("its lowest rung is the first band and its anchor is `good`");
        let spears = recipes.recipe("spears").expect("shipped in the fixture");
        let value_at = |band: &str| {
            spears
                .grade_effects_for(band, &materials)
                .iter()
                .map(|effect| effect.tier.value())
                .collect::<Vec<_>>()
        };
        assert_eq!(value_at("poor"), vec![15.0]);
        assert_eq!(
            value_at("fair"),
            vec![15.0],
            "an undeclared band takes the effects of the highest rung at or below it"
        );
        assert_eq!(value_at("good"), vec![20.0]);
        assert_eq!(
            value_at("excellent"),
            vec![20.0],
            "and inheritance only ever looks DOWN - there is nothing above `good` to reach for"
        );
        // **The stamp is the band regardless**, which is what makes the grade a property of the
        // object rather than of the recipe's authoring.
        assert_eq!(
            spears.grade_for(READING_MAX, &materials),
            Some("excellent"),
            "a craft off excellent bone reads `excellent` even where the recipe declares nothing \
             there"
        );
    }

    #[test]
    fn validate_rejects_an_empty_book() {
        let err = mutated(|json| json["recipes"] = serde_json::json!({}));
        assert!(
            matches!(&err, RecipesConfigError::InvalidBook { reason } if reason.contains("empty")),
            "got {err}"
        );
    }

    #[test]
    fn validate_rejects_a_non_positive_work() {
        let err = mutated(|json| json["recipes"]["sled"]["work"] = serde_json::json!(0.0));
        assert!(
            matches!(&err, RecipesConfigError::Invalid { field, .. } if field == "recipes.sled.work"),
            "got {err}"
        );
    }

    #[test]
    fn validate_rejects_zero_crafters_per_item() {
        let err =
            mutated(|json| json["recipes"]["sled"]["crafters_per_item"] = serde_json::json!(0));
        assert!(
            matches!(&err, RecipesConfigError::ZeroCraftersPerItem { recipe } if recipe == "sled"),
            "got {err}"
        );
    }

    #[test]
    fn a_missing_crafters_per_item_fails_to_parse() {
        let err = mutated(|json| {
            json["recipes"]["sled"]
                .as_object_mut()
                .expect("sled is an object")
                .remove("crafters_per_item");
        });
        assert!(matches!(err, RecipesConfigError::Parse(_)), "got {err}");
    }

    #[test]
    fn shipped_recipes_read_their_crafters_per_item() {
        let book = builtin();
        assert!(
            book.recipes
                .values()
                .all(|r| r.crafters_per_item >= MIN_CRAFTERS_PER_ITEM),
            "every shipped recipe names at least one crafter"
        );
        // Pinned values so a field defaulted everywhere cannot pass.
        assert_eq!(book.recipes["sled"].crafters_per_item, 2);
        assert_eq!(book.recipes["loom"].crafters_per_item, 2);
        assert_eq!(book.recipes["spears"].crafters_per_item, 1);
        assert_eq!(book.recipes["spears_flint"].crafters_per_item, 1);
    }

    #[test]
    fn validate_rejects_a_second_input_that_also_reads() {
        let err = mutated(|json| {
            let inputs = json["recipes"]["sled"]["inputs"]
                .as_array_mut()
                .expect("the sled has inputs");
            for input in inputs.iter_mut() {
                input["reads"] = serde_json::json!(input["material"]
                    .as_str()
                    .map(|m| if m == "hide" { "toughness" } else { "strength" })
                    .unwrap_or("strength"));
            }
        });
        assert!(
            matches!(&err, RecipesConfigError::InvalidBook { reason } if reason.contains("exactly one input")),
            "got {err}"
        );
    }

    /// **A GRADE KEY THAT IS NOT A BAND IS REJECTED** — the whole of *"one quality ladder"*, and a
    /// cross-config check because this table does not carry the rating vocabulary.
    #[test]
    fn validate_against_rejects_a_grade_key_that_is_not_a_band() {
        let err = reconciled(|json| {
            let grades = json["recipes"]["spears"]["grades"]
                .as_object_mut()
                .expect("spears declares grades");
            let excellent = grades.remove("excellent").expect("the top rung");
            grades.insert("fine".to_string(), excellent);
        });
        assert!(
            matches!(&err, RecipesConfigError::InvalidBook { reason } if reason.contains("not a `characteristic_bands` rung")),
            "got {err}"
        );
    }

    /// **SOMETHING MUST ANSWER FOR A READING OF `0.0`.** Inheritance only ever looks down, so a
    /// ladder whose lowest rung is not the first band leaves the bottom of the range with nothing to
    /// inherit.
    #[test]
    fn validate_against_rejects_a_grade_ladder_that_does_not_open_at_the_first_band() {
        let err = reconciled(|json| {
            json["recipes"]["spears"]["grades"]
                .as_object_mut()
                .expect("spears declares grades")
                .remove("poor");
        });
        assert!(
            matches!(&err, RecipesConfigError::InvalidBook { reason } if reason.contains("not the first one")),
            "got {err}"
        );
    }

    /// **THE ANCHOR IS DERIVED FROM THE BENCH MATERIAL'S BARE-HANDED CEILING**, so retuning that
    /// ceiling into a different band moves which rung has to reproduce the shipped item — and the
    /// book that agreed at `good` no longer agrees at `fair`.
    #[test]
    fn validate_against_rejects_an_anchor_grade_that_disagrees_with_the_shipped_item() {
        use crate::materials_config::BUILTIN_MATERIALS_CONFIG;

        let equipment = EquipmentConfig::builtin();
        let recipes = builtin();
        let mut json: serde_json::Value =
            serde_json::from_str(BUILTIN_MATERIALS_CONFIG).expect("the materials table is json");
        json["materials"]["bone"]["hand_working"]["quality_ceiling"] = serde_json::json!(0.4);
        let materials = MaterialsConfig::from_json_str(&json.to_string())
            .expect("a lower bare-handed ceiling is a legal table");
        let err = recipes
            .validate_against(&materials, &equipment)
            .expect_err("the anchor moved to `fair`, which is not the shipped spear");
        assert!(
            matches!(&err, RecipesConfigError::InvalidBook { reason } if reason.contains("anchor band 'fair'")),
            "got {err}"
        );
    }

    #[test]
    fn validate_rejects_grades_on_a_recipe_that_reads_nothing() {
        let err = mutated(|json| {
            let inputs = json["recipes"]["spears"]["inputs"]
                .as_array_mut()
                .expect("spears has inputs");
            for input in inputs.iter_mut() {
                input.as_object_mut().expect("an input row").remove("reads");
            }
        });
        assert!(
            matches!(&err, RecipesConfigError::InvalidBook { reason } if reason.contains("reads no characteristic")),
            "got {err}"
        );
    }

    #[test]
    fn validate_rejects_an_output_naming_both_a_material_and_an_item() {
        let err = mutated(|json| {
            json["recipes"]["sled"]["outputs"][0]["material"] = serde_json::json!("hide");
        });
        assert!(
            matches!(&err, RecipesConfigError::InvalidBook { reason } if reason.contains("exactly one")),
            "got {err}"
        );
    }

    /// The cross-config rejections — the `UnknownItem` debt, paid at the composition seam.
    #[test]
    fn validate_against_rejects_an_unknown_material_item_or_axis() {
        let materials = MaterialsConfig::builtin();
        let equipment = EquipmentConfig::builtin();

        let rebuilt = |mutate: &dyn Fn(&mut serde_json::Value)| -> RecipesConfigError {
            let mut json: serde_json::Value =
                serde_json::from_str(BUILTIN_RECIPES_CONFIG).expect("builtin parses as json");
            mutate(&mut json);
            let config =
                RecipesConfig::from_json_str(&json.to_string()).expect("still self-consistent");
            config
                .validate_against(&materials, &equipment)
                .expect_err("the cross-config check must reject it")
        };

        let unknown_material = rebuilt(&|json| {
            json["recipes"]["sled"]["inputs"][0]["material"] = serde_json::json!("unobtanium");
        });
        assert!(
            matches!(unknown_material, RecipesConfigError::UnknownMaterial { .. }),
            "got {unknown_material}"
        );

        let unknown_item = rebuilt(&|json| {
            json["recipes"]["sled"]["outputs"][0]["equipment"] = serde_json::json!("spearz");
            // Renaming the output leaves `sled` the only recipe making `spearz` and `sled_framed`
            // the only one still making `sled`, and a lone recipe may not carry a label — drop
            // both, so the book is still self-consistent and the check this arm is about (the
            // unknown item) is the one that fires.
            json["recipes"]["sled"]
                .as_object_mut()
                .expect("a recipe row")
                .remove("label");
        });
        assert!(
            matches!(unknown_item, RecipesConfigError::UnknownItem { .. }),
            "got {unknown_item}"
        );

        let unknown_axis = rebuilt(&|json| {
            json["recipes"]["sled"]["inputs"][0]["reads"] = serde_json::json!("sheen");
        });
        assert!(
            matches!(&unknown_axis, RecipesConfigError::InvalidBook { reason } if reason.contains("not an axis")),
            "got {unknown_axis}"
        );
    }

    /// **A copied output axis is checked against the recipe's own inputs and the material's axes**,
    /// and every axis the output material declares must be named. Each rejection is paired with the
    /// shipped `leather` recipe validating, so a validator that refused everything would not pass.
    #[test]
    fn a_copied_output_axis_must_name_a_real_input_and_axis_and_every_axis_is_named() {
        let materials = MaterialsConfig::builtin();
        let equipment = EquipmentConfig::builtin();
        builtin()
            .validate_against(&materials, &equipment)
            .expect("the shipped book, with its copied axes, reconciles");

        let unnamed = reconciled(|json| {
            json["recipes"]["leather"]["outputs"][0]["characteristics"]
                .as_object_mut()
                .expect("characteristics")
                .remove("suppleness");
        });
        assert!(
            format!("{unnamed}").contains("suppleness") || format!("{unnamed}").contains("axes"),
            "an unnamed axis is rejected, got {unnamed}"
        );
        let unknown_input = reconciled(|json| {
            json["recipes"]["leather"]["outputs"][0]["characteristics"]["toughness"] =
                serde_json::json!("fibre.strength");
        });
        assert!(
            format!("{unknown_input}").contains("own input"),
            "a copy from a material the recipe does not take is rejected, got {unknown_input}"
        );
        let unknown_axis = reconciled(|json| {
            json["recipes"]["leather"]["outputs"][0]["characteristics"]["toughness"] =
                serde_json::json!("hide.sheen");
        });
        assert!(
            format!("{unknown_axis}").contains("own input"),
            "a copy of an axis the input does not declare is rejected, got {unknown_axis}"
        );
        let extra_axis = reconciled(|json| {
            json["recipes"]["leather"]["outputs"][0]["characteristics"]["sheen"] =
                serde_json::json!(0.5);
        });
        assert!(
            format!("{extra_axis}").contains("sheen"),
            "an axis the material does not declare is rejected, got {extra_axis}"
        );
    }

    /// A malformed reference (neither a number nor `material.axis`) fails at parse.
    #[test]
    fn a_malformed_output_reading_is_a_parse_error() {
        let mut json: serde_json::Value =
            serde_json::from_str(BUILTIN_RECIPES_CONFIG).expect("builtin parses as json");
        json["recipes"]["leather"]["outputs"][0]["characteristics"]["toughness"] =
            serde_json::json!("hide");
        assert!(RecipesConfig::from_json_str(&json.to_string()).is_err());
    }

    /// **A bench tool serves a craft line**: the tanning frame is the tool for hide AND leather.
    #[test]
    fn a_tanning_bench_serves_both_hide_and_leather() {
        let materials = MaterialsConfig::builtin();
        let equipment = EquipmentConfig::builtin();
        let hide = equipment
            .bench_tool_for(materials.craft_of("hide").expect("hide has a craft"))
            .map(|(id, _)| id);
        let leather = equipment
            .bench_tool_for(materials.craft_of("leather").expect("leather has a craft"))
            .map(|(id, _)| id);
        assert_eq!(hide, Some("tanning_frame"));
        assert_eq!(hide, leather);
    }

    /// **Every recipe that works wood is a woodworking recipe served by the carpenter's bench**, and
    /// the bench itself is knapped, never made of wood or timber.
    #[test]
    fn wood_recipes_go_to_the_carpenters_bench() {
        let materials = MaterialsConfig::builtin();
        let equipment = EquipmentConfig::builtin();
        let book = builtin();
        let mut worked = 0;
        for (id, recipe) in book.recipes() {
            let Some(bench) = recipe.bench_material() else {
                continue;
            };
            if bench == "wood" || bench == "timber" {
                worked += 1;
                assert_eq!(recipe.craft, "woodworking", "{id}");
                let craft = materials.craft_of(bench).expect("wood has a craft");
                assert_eq!(
                    equipment.bench_tool_for(craft).map(|(tool, _)| tool),
                    Some("carpenters_bench"),
                    "{id}"
                );
            }
        }
        assert!(worked >= 6, "the shipped book has wood and timber recipes");
        let bench = book
            .recipe("carpenters_bench")
            .expect("the bench has a recipe");
        assert_eq!(bench.requires_knowledge, vec!["woodworking".to_string()]);
        assert!(bench
            .inputs
            .iter()
            .all(|input| input.material != "wood" && input.material != "timber"));
    }

    /// `hurdles_wattle` closes #841: a hurdle that needs no hide.
    #[test]
    fn wattle_hurdles_need_no_hide() {
        let wattle = builtin();
        let recipe = wattle.recipe("hurdles_wattle").expect("shipped");
        assert!(recipe.inputs.iter().all(|input| input.material != "hide"));
        assert_eq!(recipe.craft, "woodworking");
    }

    /// The made-material item tiers last longer than `plain`, and nothing else differs.
    #[test]
    fn the_leather_and_corded_tiers_carry_their_durability() {
        let equipment = EquipmentConfig::builtin();
        for (item, tier) in [("sled", "leather"), ("traps", "corded")] {
            let def = equipment.item(item).expect("item");
            let made = def.tier(tier).expect("the made-material tier is shipped");
            assert_eq!(made.starting_durability, 140.0, "{item} {tier}");
            assert_eq!(
                def.tier("plain").expect("plain").starting_durability,
                100.0,
                "{item} keeps its plain life"
            );
        }
    }

    /// Validates the builtin book after `edit` rewrites its JSON.
    fn tool_book_error(edit: &dyn Fn(&mut serde_json::Value)) -> Option<RecipesConfigError> {
        let mut json: serde_json::Value =
            serde_json::from_str(BUILTIN_RECIPES_CONFIG).expect("builtin parses as json");
        edit(&mut json);
        RecipesConfig::from_json_str(&json.to_string())
            .expect("still self-consistent")
            .validate_against(&MaterialsConfig::builtin(), &EquipmentConfig::builtin())
            .err()
    }

    /// **A bench tool is gated on the craft of the material it bounds, and nothing else.** The four
    /// shipped tools are the positive case: each requires exactly `[craft(bounded)]`.
    #[test]
    fn a_tool_gated_on_the_craft_of_the_material_it_bounds_validates() {
        let materials = MaterialsConfig::builtin();
        let equipment = EquipmentConfig::builtin();
        let book = builtin();
        book.validate_against(&materials, &equipment)
            .expect("the shipped book validates");
        let mut tools_checked = 0;
        for (id, recipe) in book.recipes() {
            let Some(bounded) = recipe
                .output_equipment_id()
                .and_then(|item| equipment.item(item))
                .and_then(|def| def.bounds_craft())
            else {
                continue;
            };
            tools_checked += 1;
            assert_eq!(
                recipe.requires_knowledge,
                vec![bounded.to_string()],
                "tool recipe '{id}' must require exactly the craft '{bounded}' it serves"
            );
        }
        assert_eq!(
            tools_checked, 5,
            "LIVENESS: the five bench tools were swept"
        );
    }

    /// **The old shape - gated on an input's craft - is rejected.** The loom (bounds fibre) reading
    /// "Needs Tanning" because it takes hide is the backwards gate this rule replaced.
    #[test]
    fn validate_against_rejects_a_tool_gated_on_an_input_craft() {
        let err = tool_book_error(&|json| {
            json["recipes"]["loom"]["requires_knowledge"] =
                serde_json::json!(["bone_working", "tanning"]);
        })
        .expect("a loom gated on its inputs' crafts is refused");
        assert!(
            matches!(&err, RecipesConfigError::InvalidBook { reason } if reason.contains("must require exactly")),
            "got {err}"
        );
    }

    /// **A tool with no gate, or one extra craft beside the right one, is rejected.**
    #[test]
    fn validate_against_rejects_a_tool_missing_its_gate() {
        for gate in [
            serde_json::json!([]),
            serde_json::json!(["weaving", "tanning"]),
        ] {
            let err = tool_book_error(&|json| {
                json["recipes"]["loom"]["requires_knowledge"] = gate.clone();
            })
            .expect("a loom whose gate is not exactly weaving is refused");
            assert!(
                matches!(&err, RecipesConfigError::InvalidBook { reason } if reason.contains("must require exactly")),
                "got {err}"
            );
        }
    }

    /// **A tool bounding a material nothing can hand-work is rejected**: its craft could not be
    /// learned before the tool exists, so the gate would deadlock (`metal`'s shape).
    #[test]
    fn validate_against_rejects_a_tool_bounding_a_material_with_no_hand_working() {
        let mut materials_json: serde_json::Value =
            serde_json::from_str(include_str!("data/materials.json")).expect("materials parse");
        // Weaving is worked by fibre AND cordage, so the loom's craft has no hand-workable material
        // only once both lose their `hand_working`.
        for material in ["fibre", "cordage"] {
            materials_json["materials"][material]
                .as_object_mut()
                .expect("a material is an object")
                .remove("hand_working");
        }
        let materials = MaterialsConfig::from_json_str(&materials_json.to_string())
            .expect("a material without hand_working is legal");
        let err = builtin()
            .validate_against(&materials, &EquipmentConfig::builtin())
            .expect_err("the loom bounds a material that cannot be worked by hand");
        assert!(
            matches!(&err, RecipesConfigError::InvalidBook { reason } if reason.contains("hand-workable")),
            "got {err}"
        );
    }

    /// **A recipe naming a tier its output item does not declare is rejected** — the `UnknownItem`
    /// debt one field further in: a tier id is a `String`, so `flnt` would parse, validate, and then
    /// stamp every batch with a rung the roster does not carry.
    #[test]
    fn validate_against_rejects_an_output_tier_the_item_does_not_declare() {
        let err = reconciled(|json| {
            json["recipes"]["spears"]["outputs"][0]["tier"] = serde_json::json!("obsidian");
        });
        assert!(
            matches!(&err, RecipesConfigError::InvalidBook { reason } if reason.contains("which \
                 that item does not declare")),
            "got {err}"
        );
    }

    /// **A recipe for a multi-tier item MUST name the tier it makes.** This is the load-bearing
    /// half: `craftable_tier` answers the *last* satisfiable rung, so a bone recipe that named
    /// nothing would deliver flint spears the moment the flint tier existed. Making the field
    /// mandatory makes that unrepresentable rather than merely avoided.
    #[test]
    fn validate_against_rejects_a_multi_tier_item_whose_recipe_names_no_tier() {
        let err = reconciled(|json| {
            json["recipes"]["spears"]["outputs"][0]
                .as_object_mut()
                .expect("an output row")
                .remove("tier");
        });
        assert!(
            matches!(&err, RecipesConfigError::InvalidBook { reason } if reason.contains("without naming one")),
            "got {err}"
        );
    }

    /// **…and a SINGLE-tier item's recipe may still name none**, which is what keeps the ten
    /// unchanged rows unchanged. The pair is the point: *"a tier is required"* on its own would pass
    /// on a book that demanded one everywhere.
    #[test]
    fn a_single_tier_items_recipe_needs_no_tier() {
        let equipment = EquipmentConfig::builtin();
        let baskets = equipment.item("baskets").expect("the baskets are shipped");
        assert_eq!(
            baskets.tiers.len(),
            1,
            "the premise: the baskets have one tier"
        );
        assert_eq!(
            builtin()
                .recipe("baskets")
                .expect("the baskets recipe is shipped")
                .output_tier_id(),
            None,
            "and its recipe names none"
        );
        builtin()
            .validate_against(&MaterialsConfig::builtin(), &equipment)
            .expect("which is legal");
    }

    /// **A tier on a MATERIAL output is rejected** — the mirror of `characteristics` being rejected
    /// on an equipment one. A material batch carries a characteristic vector and has nowhere to put
    /// a tier, so the word would be read by nothing.
    #[test]
    fn validate_rejects_a_tier_on_a_material_output() {
        let err = mutated(|json| {
            json["recipes"]["hurdles"]["outputs"][0]["tier"] = serde_json::json!("plain");
        });
        assert!(
            matches!(&err, RecipesConfigError::InvalidBook { reason } if reason.contains("names a tier")),
            "got {err}"
        );
    }

    /// **A RECIPE WITH SIBLINGS MUST CARRY A LABEL** — two routes to one item are told apart by it,
    /// and an unlabelled one would be a choice in the Make-picker with no word beside it.
    #[test]
    fn validate_rejects_a_recipe_with_siblings_and_no_label() {
        let err = mutated(|json| {
            json["recipes"]["spears_flint"]
                .as_object_mut()
                .expect("a recipe row")
                .remove("label");
        });
        assert!(
            matches!(&err, RecipesConfigError::InvalidBook { reason } if reason.contains("declares no label")),
            "got {err}"
        );
    }

    /// **…AND A LONE RECIPE MAY NOT CARRY ONE** — the loom is the only recipe making a loom, so
    /// nothing could ever show its label, and a label there is dead config. The pair is the claim:
    /// *"labels are required"* alone would pass on a rule that demanded one everywhere.
    #[test]
    fn validate_rejects_a_label_on_the_only_recipe_making_its_output() {
        let err = mutated(|json| {
            json["recipes"]["loom"]["label"] = serde_json::json!("Bone");
        });
        assert!(
            matches!(&err, RecipesConfigError::InvalidBook { reason } if reason.contains("only recipe")),
            "got {err}"
        );
    }

    /// **The shipped book labels exactly the recipes that have siblings.** Liveness for the two
    /// rejections above: both halves of the rule are exercised by real rows, not only by mutations.
    #[test]
    fn the_shipped_book_labels_exactly_the_recipes_with_siblings() {
        let book = builtin();
        let mut makers: BTreeMap<&str, usize> = BTreeMap::new();
        for (_, recipe) in book.recipes() {
            *makers
                .entry(
                    recipe
                        .row_key()
                        .expect("every shipped recipe makes something"),
                )
                .or_default() += 1;
        }
        let (mut labelled, mut lone) = (0, 0);
        for (id, recipe) in book.recipes() {
            let siblings = makers[recipe.row_key().expect("a row key")] > SOLE_RECIPE;
            assert_eq!(
                recipe.label.is_some(),
                siblings,
                "recipe '{id}': a label exactly where there are siblings"
            );
            if siblings {
                labelled += 1;
            } else {
                lone += 1;
            }
        }
        assert!(
            labelled > 0 && lone > 0,
            "the shipped book must carry both kinds of row, or one half of the rule is vacuous"
        );
    }

    /// **THE ROW'S NAME IS THE ITEM'S, and every recipe making the item gives the same one.** The
    /// name moved off the recipe book — `Spears` and `Spears (flint)` used to both claim to name one
    /// item. A mutated item name is what reaches the row, which is what proves where it is read from.
    #[test]
    fn a_rows_name_is_the_items_own_and_its_recipes_share_it() {
        let book = builtin();
        let equipment = EquipmentConfig::builtin();
        let bone = book.recipe("spears").expect("the bone spear recipe");
        let flint = book
            .recipe("spears_flint")
            .expect("the knapped spear recipe");
        assert_eq!(bone.row_name(&equipment), "Spears");
        assert_eq!(flint.row_name(&equipment), bone.row_name(&equipment));
        assert_eq!(flint.full_name(&equipment), "Spears (Flint)");
        assert_eq!(
            book.recipe("hurdles")
                .expect("the material recipe")
                .row_name(&equipment),
            "Hurdles",
            "a material recipe is named by its material"
        );

        let mut json: serde_json::Value =
            serde_json::from_str(crate::equipment_config::BUILTIN_EQUIPMENT_CONFIG)
                .expect("the TOE is json");
        json["items"]["spears"]["display_name"] = serde_json::json!("Pointed sticks");
        let renamed = EquipmentConfig::from_json_str(&json.to_string()).expect("a legal table");
        assert_eq!(
            flint.row_name(&renamed),
            "Pointed sticks",
            "the row reads the ITEM's name — renaming the item renames the row, the recipe untouched"
        );
    }

    /// **THE ANCHOR IS THE RECIPE'S OWN OUTPUT TIER — the load-bearing one.** Two recipes make
    /// `spears`, at two tiers with two different `attack` numbers, and each must reproduce **its
    /// own** tier at the anchor band. Asserted as a pairing: the shipped flint row validates against
    /// `flint`'s `26`, and re-anchoring it on `plain`'s `20` is rejected — a one-sided assertion
    /// would pass on a check that had stopped resolving the tier at all.
    #[test]
    fn a_grade_is_anchored_against_the_tier_its_own_recipe_makes() {
        let materials = MaterialsConfig::builtin();
        let equipment = EquipmentConfig::builtin();
        let spears = equipment.item("spears").expect("the spears are shipped");
        let plain = spears.tier("plain").expect("the opening tier");
        let flint = spears.tier("flint").expect("the knapped tier");
        let attack_of = |tier: &crate::equipment_config::EquipmentTier| {
            tier.effects
                .iter()
                .find(|effect| effect.stat == crate::equipment_config::EquipmentStat::Attack)
                .expect("both tiers declare attack")
                .tier
                .value()
        };
        assert_ne!(
            attack_of(plain),
            attack_of(flint),
            "the premise: the two tiers hit differently, or nothing below distinguishes them"
        );

        // The shipped book already anchors each row on its own tier.
        builtin()
            .validate_against(&materials, &equipment)
            .expect("both spear recipes reproduce the tier they make");

        // Anchoring the flint row on the PLAIN tier's number is what must be refused.
        let err = reconciled(|json| {
            json["recipes"]["spears_flint"]["grades"]["good"]["effects"][0]["equipped"] =
                serde_json::json!(attack_of(plain));
        });
        assert!(
            matches!(&err, RecipesConfigError::InvalidBook { reason } if reason.contains("anchor band")),
            "got {err}"
        );
    }

    /// **A grade may only name a stat the OUTPUT TIER declares**, not one some other tier of the
    /// same item carries. A grade replaces what *that* tier bought.
    #[test]
    fn validate_against_rejects_a_grade_naming_a_stat_the_output_tier_does_not_declare() {
        let err = reconciled(|json| {
            json["recipes"]["spears_flint"]["grades"]["good"]["effects"][0]["stat"] =
                serde_json::json!("forage_carry");
            json["recipes"]["spears_flint"]["grades"]["poor"]["effects"][0]["stat"] =
                serde_json::json!("forage_carry");
            json["recipes"]["spears_flint"]["grades"]["fair"]["effects"][0]["stat"] =
                serde_json::json!("forage_carry");
            json["recipes"]["spears_flint"]["grades"]["excellent"]["effects"][0]["stat"] =
                serde_json::json!("forage_carry");
        });
        assert!(
            matches!(&err, RecipesConfigError::InvalidBook { reason } if reason.contains("does not declare")),
            "got {err}"
        );
    }

    /// **A graded `build_work` must restate its tier's `branch` verbatim** — the mass-bounds rule one
    /// bound over. Both breakages: a grade naming the OTHER web (the crook's excellent rung turned
    /// into a plant tool), and a grade naming NONE, which [`EquipmentEffect::serves_build`] reads
    /// as serving every web.
    #[test]
    fn validate_against_rejects_a_grade_whose_build_branch_differs_from_the_tiers() {
        let other_web = reconciled(|json| {
            json["recipes"]["crook"]["grades"]["excellent"]["effects"][0]["branch"] =
                serde_json::json!("plant");
        });
        let dropped = reconciled(|json| {
            json["recipes"]["hoes"]["grades"]["excellent"]["effects"][0]
                .as_object_mut()
                .expect("the hoes' excellent grade is an effect object")
                .remove("branch")
                .expect("the shipped grade restates its branch");
        });
        for err in [other_web, dropped] {
            assert!(
                matches!(&err, RecipesConfigError::InvalidBook { reason } if reason.contains("`branch`/`rung`")),
                "got {err}"
            );
        }
    }

    /// **A tool made from the material it bounds is rejected.** The other half of the same rule.
    #[test]
    fn validate_against_rejects_a_tool_made_from_the_material_it_bounds() {
        let mut json: serde_json::Value =
            serde_json::from_str(BUILTIN_RECIPES_CONFIG).expect("builtin parses as json");
        json["recipes"]["loom"]["inputs"] = serde_json::json!([
            { "material": "fibre", "amount": 4.0, "reads": "strength" }
        ]);
        json["recipes"]["loom"]["craft"] = serde_json::json!("weaving");
        json["recipes"]["loom"]["requires_knowledge"] = serde_json::json!([]);
        let config =
            RecipesConfig::from_json_str(&json.to_string()).expect("still self-consistent");
        let err = config
            .validate_against(&MaterialsConfig::builtin(), &EquipmentConfig::builtin())
            .expect_err("a loom made of fibre is the thing the rule forbids");
        assert!(
            matches!(&err, RecipesConfigError::InvalidBook { reason } if reason.contains("stretches")),
            "got {err}"
        );
    }

    /// **A recipe whose `craft` is not the craft of the material it works is rejected** — the
    /// one-home-per-fact guard on a field that exists only to be readable.
    #[test]
    fn validate_against_rejects_a_craft_that_is_not_the_worked_materials() {
        let mut json: serde_json::Value =
            serde_json::from_str(BUILTIN_RECIPES_CONFIG).expect("builtin parses as json");
        json["recipes"]["sled"]["craft"] = serde_json::json!("weaving");
        let config =
            RecipesConfig::from_json_str(&json.to_string()).expect("still self-consistent");
        let err = config
            .validate_against(&MaterialsConfig::builtin(), &EquipmentConfig::builtin())
            .expect_err("a hide recipe cannot practise weaving");
        assert!(
            matches!(&err, RecipesConfigError::InvalidBook { reason } if reason.contains("whose craft is")),
            "got {err}"
        );
    }

    /// **Varieties and material outputs are parsed and validated but nothing ships one**, exactly as
    /// the materials table treats varieties — so the alloy shape is exercised by a fixture rather
    /// than by a row nobody can reach.
    #[test]
    fn an_alloy_recipe_needs_no_reads_and_no_grades() {
        let materials = MaterialsConfig::from_json_str(
            r#"{
                "characteristic_bands": [
                    { "name": "poor", "from": 0.0 }, { "name": "good", "from": 0.5 }
                ],
                "materials": {
                    "metal": {
                        "craft": "smithing",
                        "characteristics": ["hardness", "working_temp"],
                        "weight": 4.0,
                        "varieties": {
                            "bronze": { "hardness": 0.55, "working_temp": 0.30 },
                            "copper": { "hardness": 0.25, "working_temp": 0.20 },
                            "tin":    { "hardness": 0.10, "working_temp": 0.05 }
                        }
                    }
                }
            }"#,
        )
        .expect("the materials fixture validates");
        let recipes = RecipesConfig::from_json_str(
            r#"{
                "crafting": { "progress_per_worker_turn": 1.0 },
                "recipes": {
                    "bronze": {
                        "craft": "smithing",
                        "work": 4.0,
                        "crafters_per_item": 1,
                        "inputs": [
                            { "material": "metal", "variety": "copper", "amount": 9.0 }
                        ],
                        "outputs": [
                            { "material": "metal", "amount": 9.0,
                              "characteristics": { "hardness": 0.55, "working_temp": 0.30 } }
                        ]
                    }
                }
            }"#,
        )
        .expect("an alloy with no reads and no grades is legal");
        recipes
            .validate_against(&materials, &EquipmentConfig::builtin())
            .expect("the alloy reconciles");
        let bronze = recipes.recipe("bronze").expect("shipped in the fixture");
        assert_eq!(bronze.reads_axis(), None);
        assert_eq!(
            bronze.grade_for(READING_MAX, &materials),
            None,
            "a recipe that reads no characteristic resolves no grade - an alloy has no quality to \
             name"
        );
    }
}
