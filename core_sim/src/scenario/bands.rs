//! **The `bands` section of a scenario** (`docs/plan_scenarios.md` section 2.3, slice 1): where a
//! faction's bands stand, how many people, their age shape, founding lines, larder and opening outfit.
//!
//! The file's shape, the name resolution (pass 1), and the setup resource worldgen reads while it
//! spawns the bands. The spawn itself lives in `systems/worldgen.rs`, because a scenario band is
//! spawned by the very function that spawns a profile's, with no special case after it.

use std::collections::{BTreeMap, BTreeSet};

use bevy::prelude::*;
use serde::{Deserialize, Serialize};

use super::bench::BenchEntry;
use super::labor::LaborEntry;
use super::tiles::TileOverride;
use super::{
    band_scenario_id, round_export, ExportIds, ExportedBand, ScenarioContext, ScenarioRefusal,
};
use crate::belief::BeliefRegistry;
use crate::components::{
    BandBench, BandEquipment, BandId, Expedition, LaborAllocation, PopulationCohort, ResidentBand,
    Tile, FODDER,
};
use crate::culture::{CultureManager, CultureOwner, CultureTraitAxis};
use crate::dealings::PendingDealings;
use crate::demographics_config::DemographicsConfigHandle;
use crate::equipment_config::{EquipmentConfig, EquipmentConfigHandle};
use crate::goodwill::Goodwill;
use crate::intensification::{knows, LadderConfigHandle};
use crate::leader_names::LeaderNameCatalogHandle;
use crate::leaders::{
    self, Deeds, Leader, LeaderClock, LeaderHome, LeaderId, LeaderMaking, LeaderPost,
    LeaderRegistry, LeaderSpecialty, NewLeader,
};
use crate::leadership::{emergence_entry, BandLeadership};
use crate::leadership_config::LeadershipConfigHandle;
use crate::materials_config::{MaterialsConfigHandle, READING_MAX, READING_MIN};
use crate::orders::{FactionId, FactionRegistry};
use crate::recipes_config::RecipesConfigHandle;
use crate::resources::{
    CommandEventLog, DiscoveryProgressLedger, SimulationConfig, SimulationTick, TileRegistry,
};
use crate::scalar::scalar_from_f32;
use crate::settlement;
use crate::settlement_stage_config::SettlementStageConfigHandle;
use crate::start_profile::{ActiveStartProfile, StartProfileKnowledgeTagsHandle};
use crate::starting_loadout::{
    allocation_load, expand_kits, faction_carry, party_held_items, window_people, KitAllocation,
    LoadoutSupply, LoadoutWindow, OPENING_MATERIAL_READING,
};
use crate::supply_network_config::SupplyNetworkConfigHandle;
use crate::treaties::Treaties;
use crate::tribe::TribeRegistry;
use crate::TileImprovementRegistry;

/// How far the three age shares may sit from summing to one. Shares are written by hand to two
/// decimals, so a sum of `0.99` or `1.01` is a typo to forgive, and `0.9` is a mistake to name.
pub const AGES_SUM_TOLERANCE: f32 = 0.011;

/// One faction's section.
#[derive(Debug, Clone, Deserialize, Serialize, schemars::JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct FactionSection {
    /// The faction index (`0` is the human).
    pub faction: u32,
    /// Knowledge tags the faction already has, added to its archetype's `starting_knowledge_tags`.
    pub knowledge: Vec<String>,
    /// The faction's bands, in spawn order. The FIRST holds the faction's opening outfit window.
    pub bands: Vec<BandEntry>,
    /// The faction's bench commands, replayed in file order. A required key: `[]` for none.
    pub bench: Vec<BenchEntry>,
    /// Improvements the faction already holds and builds already declared (`rungs.rs`).
    pub rungs: Vec<super::rungs::RungEntry>,
    /// The faction's opening work rows, replayed in order through `assign_labor` and `work_priority`.
    /// A required key: `[]` for none.
    pub labor: Vec<LaborEntry>,
    /// The faction's pen verbs, replayed after the builds. A required key: `[]` for none.
    pub pens: Vec<super::pens::PenEntry>,
    /// The road rungs the faction holds at the start (`roads.rs`). A required key: `[]` for none.
    pub roads: Vec<super::roads::RoadEntry>,
    /// Tribes founded at load (`tribes.rs`). Optional: absent founds none.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub tribes: Option<Vec<super::tribes::TribeEntry>>,
    /// The unit sizes the faction's army has already learned beyond the Squad (#968): each one is
    /// `army.battles_per_size` battles fought, registered through the game's own
    /// `OrderOfBattle::register_battle`, so `1` opens a people that knows the second word of its
    /// ladder (the Hundred, on the decimal ladder) and its guard grows to it under its government's
    /// cap. Absent leaves the army knowing only the first size. `0` is refused: leave the key out;
    /// a faction with no `tribes` entry has no guard to grow and is refused.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub army_sizes_learned: Option<u32>,
    /// Leaders of the faction waiting in its pool at load, in order ([`apply_leader_pool`]); each is
    /// one its home band has earned, so it raises the price of that band's next leader. Absent waits
    /// nobody.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub leader_pool: Option<Vec<PoolLeader>>,
}

/// **What a leader has done**, in battle points, which their statistics are read from. Each at
/// least 0; a figure left out is 0.
#[derive(Debug, Clone, Copy, Default, PartialEq, Deserialize, Serialize, schemars::JsonSchema)]
#[serde(deny_unknown_fields, default)]
pub struct ScenarioDeeds {
    /// Points earned on the attacking side.
    #[serde(skip_serializing_if = "is_zero")]
    pub attacked: f64,
    /// Points earned defending.
    #[serde(skip_serializing_if = "is_zero")]
    pub defended: f64,
    /// Points earned commanding from a headquarters.
    #[serde(skip_serializing_if = "is_zero")]
    pub commanded: f64,
}

fn is_zero(value: &f64) -> bool {
    *value == 0.0
}

impl ScenarioDeeds {
    fn deeds(self) -> Deeds {
        Deeds {
            attacked: self.attacked,
            defended: self.defended,
            commanded: self.commanded,
        }
    }

    /// What an export writes: nothing for somebody with no deeds.
    fn exported(deeds: Deeds) -> Option<Self> {
        (!deeds.is_empty()).then_some(Self {
            attacked: deeds.attacked,
            defended: deeds.defended,
            commanded: deeds.commanded,
        })
    }

    fn check(self, path: &str, refusals: &mut Vec<ScenarioRefusal>) {
        for (name, value) in [
            ("attacked", self.attacked),
            ("defended", self.defended),
            ("commanded", self.commanded),
        ] {
            check_leader_points(value, format!("{path}.{name}"), refusals);
        }
    }
}

/// One leader waiting in a faction's pool.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, schemars::JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct PoolLeader {
    /// The scenario id of the band the leader was earned by: a band of this faction.
    #[schemars(extend("x-pick" = "band"))]
    pub home: String,
    /// The leader's experience, of their kind: at least 0.
    pub experience: f64,
    /// Their experience in kinds other than their own, by the kind's name: each at least 0.
    #[serde(
        default,
        deserialize_with = "unique_keys",
        skip_serializing_if = "BTreeMap::is_empty"
    )]
    #[schemars(with = "BTreeMap<String, f64>")]
    pub other_experience: BTreeMap<String, f64>,
    /// The turns from the load until they are middle aged; `0` or less, already. Absent: drawn.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub middle_in: Option<i32>,
    /// The turns from the load until they are old; `0` or less, already. Absent: drawn.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub old_in: Option<i32>,
    /// What they have done. Absent: nothing.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub deeds: Option<ScenarioDeeds>,
    /// What they were earned by. Absent: `civic`.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub kind: Option<PoolLeaderKind>,
}

/// A waiting leader's kind, as a scenario spells it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize, Serialize, schemars::JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum PoolLeaderKind {
    /// Organising work.
    Civic,
    /// Fighting.
    Military,
    /// Keeping and working a standing monument.
    Religious,
    /// Crafting.
    Engineer,
    /// Teaching.
    Education,
}

impl PoolLeaderKind {
    fn specialty(self) -> LeaderSpecialty {
        match self {
            Self::Civic => LeaderSpecialty::Civic,
            Self::Military => LeaderSpecialty::Military,
            Self::Religious => LeaderSpecialty::Religious,
            Self::Engineer => LeaderSpecialty::Engineer,
            Self::Education => LeaderSpecialty::Education,
        }
    }

    /// `None` for the kind an absent key means.
    fn exported(specialty: LeaderSpecialty) -> Option<Self> {
        match specialty {
            LeaderSpecialty::Civic => None,
            LeaderSpecialty::Military => Some(Self::Military),
            LeaderSpecialty::Religious => Some(Self::Religious),
            LeaderSpecialty::Engineer => Some(Self::Engineer),
            LeaderSpecialty::Education => Some(Self::Education),
        }
    }
}

impl PoolLeader {
    fn specialty(&self) -> LeaderSpecialty {
        specialty_of(self.kind)
    }
}

/// The kind a `kind` or `leader_kind` key states.
fn specialty_of(kind: Option<PoolLeaderKind>) -> LeaderSpecialty {
    kind.map_or(LeaderSpecialty::Civic, PoolLeaderKind::specialty)
}

/// One band.
#[derive(Debug, Clone, Deserialize, Serialize, schemars::JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct BandEntry {
    /// The band's id inside this file. Every later entry names its band by it.
    pub id: String,
    /// The tile the band stands on, `[x, y]`. Used exactly: no offset, no nearest-land search.
    #[schemars(extend("x-pick" = "tile"))]
    pub at: [u32; 2],
    /// Head count.
    pub size: u32,
    pub ages: Ages,
    /// `L`: the founding lines the band is founded with.
    pub founding_lines: u16,
    /// The larder, exactly: an empty list is an empty larder.
    pub larder: Vec<LarderEntry>,
    /// The ONE optional key. Absent keeps the default outfit fitted to the faction's FIRST band's size;
    /// a later band has no default outfit (shipped `start_stock_fraction` is `0.0`), so it opens with
    /// no gear unless it states `stock`.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub outfit: Option<Outfit>,
    /// `true` gives the band a leader ([`apply_leaders`]); absent leaves it to emergence. The file names
    /// neither the leader's name nor whether they are a chief or a council.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub leader: Option<bool>,
    /// What that leader was earned by, their specialty: only valid beside `leader: true`. Absent:
    /// `civic`.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub leader_kind: Option<PoolLeaderKind>,
    /// The leader's experience, of their kind: at least 0, and only valid beside `leader: true`.
    /// Absent gives an untried leader.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub leader_experience: Option<f64>,
    /// The leader's experience in kinds other than their own, by the kind's name: each at least 0,
    /// and only valid beside `leader: true`.
    #[serde(
        default,
        deserialize_with = "unique_keys",
        skip_serializing_if = "BTreeMap::is_empty"
    )]
    #[schemars(with = "BTreeMap<String, f64>")]
    pub other_experience: BTreeMap<String, f64>,
    /// The turns from the load until the leader is middle aged; `0` or less, already. Only valid
    /// beside `leader: true`. Absent: drawn.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub leader_middle_in: Option<i32>,
    /// The turns from the load until the leader is old, as `leader_middle_in`.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub leader_old_in: Option<i32>,
    /// What the leader has done: only valid beside `leader: true`. Absent: nothing.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub leader_deeds: Option<ScenarioDeeds>,
    /// The practice banked toward the band's NEXT leader at load ([`apply_leadership_practice`]): at
    /// least 0. At or over that leader's price, one rises on the first turn. Absent leaves what the
    /// build turn banked.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub leadership_practice: Option<f64>,
    /// Points banked toward the band's next leader of each kind but Civic (`leadership_practice` is
    /// Civic's), by the kind's name: each at least 0 ([`apply_leadership_practice`]). A kind left out
    /// keeps what the build turn banked.
    #[serde(
        default,
        deserialize_with = "unique_keys",
        skip_serializing_if = "BTreeMap::is_empty"
    )]
    #[schemars(with = "BTreeMap<String, f64>")]
    pub leader_banks: BTreeMap<String, f64>,
    /// The band's militia count (`warrior_settings militia=<n>`): the workers that answer when its
    /// camp is attacked. Absent leaves the opening share the build turn gave it.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub militia: Option<u32>,
    /// The soldiers the band's government keeps standing at load (#968): the want of the band's
    /// Squad in its tribe's (or city's) guard, filled by the levy at load. Valid only on a band in
    /// a `tribes` entry that is the home of the guard's Squad ([`apply_soldiers`]). Absent leaves
    /// the Squad empty, as a new tribe opens.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub soldiers: Option<u32>,
    /// Soldiers of the band wounded at load (#1052), so a playtest opens with a unit that cannot
    /// fight: `count` of its Warrior row are wounded for `turns` turns
    /// ([`apply_wounded_soldiers`]). Absent wounds nobody.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub wounded_soldiers: Option<WoundedSoldiers>,
    /// Absent leaves the band's bench auto-craft off, `true` switches it
    /// on after the outfit, as the server's `set_auto_craft` does.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub auto_craft: Option<bool>,
    /// A settled stock the band holds at load, on top of its outfit: kits, loose equipment items
    /// (the bench tools no kit names) and materials, written straight into the band's inventory,
    /// outside the carry cap. Applied after the outfitting windows close, so it is valid whether
    /// `opening` is true or false. Absent adds nothing; this is how a band other than the faction's
    /// first is equipped.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub stock: Option<Stock>,
}

/// The shares of a band in each age bracket.
#[derive(Debug, Clone, Copy, PartialEq, Deserialize, Serialize, schemars::JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct Ages {
    pub children: f32,
    pub working: f32,
    pub elders: f32,
}

impl Ages {
    /// The three shares divided by their sum, so they total exactly one. Pass 1 has already refused a
    /// negative share and a sum outside `AGES_SUM_TOLERANCE` of one, so the sum is never zero.
    pub fn normalised(&self) -> [f32; 3] {
        let sum = self.children + self.working + self.elders;
        [self.children / sum, self.working / sum, self.elders / sum]
    }
}

/// Food of one keeping class.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, schemars::JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct LarderEntry {
    pub class: String,
    pub amount: f32,
}

/// An opening outfit, as `SetStartingLoadout` carries it.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, schemars::JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct Outfit {
    #[serde(deserialize_with = "unique_keys")]
    #[schemars(with = "BTreeMap<String, u32>")]
    pub kits: BTreeMap<String, u32>,
    #[serde(deserialize_with = "unique_keys")]
    #[schemars(with = "BTreeMap<String, u32>")]
    pub materials: BTreeMap<String, u32>,
}

/// A band's settled stock. Every key is required (`{}` for none); counts are whole and never negative.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, schemars::JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct Stock {
    /// Whole kits: each expands to the items it is made of, as an outfit's does.
    #[serde(deserialize_with = "unique_keys")]
    #[schemars(with = "BTreeMap<String, u32>")]
    pub kits: BTreeMap<String, u32>,
    /// Loose equipment items by id (`loom`, `tanning_frame`, `bone_awl`, ...): the gear no kit names.
    /// A bare count mints fresh units at the item's default tier; `{ count, tier, wear }` names the
    /// tier and the wear on the unit in hand.
    #[serde(deserialize_with = "unique_keys")]
    #[schemars(with = "BTreeMap<String, ItemStock>")]
    pub items: BTreeMap<String, ItemStock>,
    /// Material by id, any material the roster names. A bare count deposits that many units at the
    /// opening reading; a list of batches deposits each at the readings it states.
    #[serde(deserialize_with = "unique_keys")]
    #[schemars(with = "BTreeMap<String, MaterialStock>")]
    pub materials: BTreeMap<String, MaterialStock>,
}

/// One stocked item: a bare count of fresh default-tier units, or a count at a stated tier and wear.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, schemars::JsonSchema)]
#[serde(untagged)]
pub enum ItemStock {
    /// `n` fresh units at the item's default tier.
    Count(u32),
    /// `count` units of `tier`, the one in hand carrying `wear` (the config's 0-100 condition scale,
    /// below the tier's `starting_durability`).
    Worn(WornItems),
}

/// A stocked item at a stated tier and wear.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, schemars::JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct WornItems {
    pub count: u32,
    /// A tier id the item declares.
    pub tier: String,
    /// Condition already spent on the unit in hand: at least 0, below the tier's durability.
    pub wear: f32,
}

/// One stocked material: a bare unit count at the opening reading, or batches at stated readings.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, schemars::JsonSchema)]
#[serde(untagged)]
pub enum MaterialStock {
    /// `n` units at the opening reading on every axis.
    Units(u32),
    /// Each batch deposited on its own, so batches merge by band as a crafted one does.
    Batches(Vec<MaterialBatchStock>),
}

/// A batch of a material at stated readings.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, schemars::JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct MaterialBatchStock {
    /// Whole units, above zero.
    pub units: u32,
    /// Reading per axis in `[0, 1]`; an axis left out keeps the opening reading.
    #[serde(deserialize_with = "unique_keys")]
    #[schemars(with = "BTreeMap<String, f32>")]
    pub readings: BTreeMap<String, f32>,
}

/// **A JSON object into a map that REFUSES a repeated key.** serde_json's own map handling keeps the
/// last of two equal keys without a word, so a scenario that names a kit twice would load the later
/// count and drop the earlier one. The error carries serde_json's `line L, column C`.
pub fn unique_keys<'de, D, T>(deserializer: D) -> Result<BTreeMap<String, T>, D::Error>
where
    D: serde::Deserializer<'de>,
    T: Deserialize<'de>,
{
    struct UniqueKeys<T>(std::marker::PhantomData<T>);
    impl<'de, T: Deserialize<'de>> serde::de::Visitor<'de> for UniqueKeys<T> {
        type Value = BTreeMap<String, T>;

        fn expecting(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
            f.write_str("an object of name to value")
        }

        fn visit_map<A>(self, mut access: A) -> Result<Self::Value, A::Error>
        where
            A: serde::de::MapAccess<'de>,
        {
            let mut map = BTreeMap::new();
            while let Some((key, value)) = access.next_entry::<String, T>()? {
                if map.contains_key(&key) {
                    return Err(serde::de::Error::custom(format!("'{key}' is listed twice")));
                }
                map.insert(key, value);
            }
            Ok(map)
        }
    }
    deserializer.deserialize_map(UniqueKeys(std::marker::PhantomData))
}

/// Pass 1 for the factions section: names resolved against the loaded configs, every fault collected.
pub(super) fn check(
    factions: &[FactionSection],
    ctx: &ScenarioContext,
    refusals: &mut Vec<ScenarioRefusal>,
) {
    let mut seen_factions: BTreeSet<u32> = BTreeSet::new();
    let mut seen_bands: BTreeSet<&str> = BTreeSet::new();
    for (i, section) in factions.iter().enumerate() {
        let at = format!("factions[{i}]");
        if !seen_factions.insert(section.faction) {
            refusals.push(ScenarioRefusal::new(
                format!("{at}.faction"),
                format!("faction {} is listed twice", section.faction),
            ));
        }
        if section.bands.is_empty() {
            refusals.push(ScenarioRefusal::new(
                format!("{at}.bands"),
                "a listed faction needs at least one band",
            ));
        }
        let mut seen_tags: BTreeSet<&str> = BTreeSet::new();
        for (k, tag) in section.knowledge.iter().enumerate() {
            if !seen_tags.insert(tag.as_str()) {
                refusals.push(ScenarioRefusal::new(
                    format!("{at}.knowledge[{k}]"),
                    format!("'{tag}' is listed twice"),
                ));
            }
            if ctx.tags.get(tag).is_none() {
                refusals.push(ScenarioRefusal::new(
                    format!("{at}.knowledge[{k}]"),
                    format!("'{tag}' is not a knowledge tag"),
                ));
            }
        }
        for (j, band) in section.bands.iter().enumerate() {
            let at = format!("{at}.bands[{j}]");
            if !seen_bands.insert(band.id.as_str()) {
                refusals.push(ScenarioRefusal::new(
                    format!("{at}.id"),
                    format!("band id '{}' is used twice", band.id),
                ));
            }
            check_band(band, &at, ctx, refusals);
        }
        for (k, pooled) in section.leader_pool.iter().flatten().enumerate() {
            let at = format!("factions[{i}].leader_pool[{k}]");
            if !section.bands.iter().any(|band| band.id == pooled.home) {
                refusals.push(ScenarioRefusal::new(
                    format!("{at}.home"),
                    format!("'{}' is not a band of this faction", pooled.home),
                ));
            }
            check_leader_points(pooled.experience, format!("{at}.experience"), refusals);
            check_other_experience(
                &pooled.other_experience,
                pooled.specialty(),
                &format!("{at}.other_experience"),
                refusals,
            );
            check_stage_order(
                pooled.middle_in,
                pooled.old_in,
                format!("{at}.middle_in"),
                "old_in",
                refusals,
            );
            if let Some(deeds) = pooled.deeds {
                deeds.check(&format!("{at}.deeds"), refusals);
            }
        }
    }
}

/// The kind of leader a map key names.
fn named_kind(name: &str) -> Option<LeaderSpecialty> {
    LeaderSpecialty::ALL
        .into_iter()
        .find(|specialty| specialty.token() == name)
}

/// The kind a `leader_banks` key names: any kind but Civic.
pub(super) fn banked_kind(name: &str) -> Option<LeaderSpecialty> {
    named_kind(name).filter(|specialty| *specialty != LeaderSpecialty::Civic)
}

/// An `other_experience` map: every key a kind other than the leader's `own`, every figure a number
/// of at least 0.
fn check_other_experience(
    experience: &BTreeMap<String, f64>,
    own: LeaderSpecialty,
    path: &str,
    refusals: &mut Vec<ScenarioRefusal>,
) {
    for (name, points) in experience {
        let path = format!("{path}.{name}");
        match named_kind(name) {
            None => refusals.push(ScenarioRefusal::new(
                path,
                format!("'{name}' is not a kind of leader"),
            )),
            Some(kind) if kind == own => refusals.push(ScenarioRefusal::new(
                path,
                format!("'{name}' is the leader's own kind, whose experience has its own key"),
            )),
            Some(_) => check_leader_points(*points, path, refusals),
        }
    }
}

/// A `leader_banks` map: every key a banked kind, every figure a number of at least 0.
pub(super) fn check_leader_banks(
    banks: &BTreeMap<String, f64>,
    path: &str,
    refusals: &mut Vec<ScenarioRefusal>,
) {
    for (name, points) in banks {
        let path = format!("{path}.{name}");
        if banked_kind(name).is_none() {
            refusals.push(ScenarioRefusal::new(
                path,
                format!("'{name}' is not a kind of leader that keeps a bank"),
            ));
            continue;
        }
        check_leader_points(*points, path, refusals);
    }
}

/// Where the file states both of a leader's stages, middle age begins before old age.
fn check_stage_order(
    middle_in: Option<i32>,
    old_in: Option<i32>,
    path: String,
    old_key: &str,
    refusals: &mut Vec<ScenarioRefusal>,
) {
    if let (Some(middle), Some(old)) = (middle_in, old_in) {
        if middle >= old {
            refusals.push(ScenarioRefusal::new(
                path,
                format!("middle age begins before old age, so this must be less than `{old_key}`"),
            ));
        }
    }
}

/// An experience or practice figure is a finite number, at least 0.
fn check_leader_points(value: f64, path: String, refusals: &mut Vec<ScenarioRefusal>) {
    if !value.is_finite() || value < 0.0 {
        refusals.push(ScenarioRefusal::new(
            path,
            format!("{value} must be a number of at least 0"),
        ));
    }
}

fn check_band(
    band: &BandEntry,
    at: &str,
    ctx: &ScenarioContext,
    refusals: &mut Vec<ScenarioRefusal>,
) {
    if band.size == 0 {
        refusals.push(ScenarioRefusal::new(
            format!("{at}.size"),
            "a band needs at least one person",
        ));
    }
    if let Some(experience) = band.leader_experience {
        let path = format!("{at}.leader_experience");
        if band.leader != Some(true) {
            refusals.push(ScenarioRefusal::new(
                path.clone(),
                "only a band with `leader: true` has a leader to give experience",
            ));
        }
        check_leader_points(experience, path, refusals);
    }
    if band.leader_kind.is_some() && band.leader != Some(true) {
        refusals.push(ScenarioRefusal::new(
            format!("{at}.leader_kind"),
            "only a band with `leader: true` has a leader to give a kind",
        ));
    }
    if !band.other_experience.is_empty() {
        let path = format!("{at}.other_experience");
        if band.leader != Some(true) {
            refusals.push(ScenarioRefusal::new(
                path.clone(),
                "only a band with `leader: true` has a leader to give experience",
            ));
        }
        check_other_experience(
            &band.other_experience,
            specialty_of(band.leader_kind),
            &path,
            refusals,
        );
    }
    for (given, key) in [
        (band.leader_middle_in.is_some(), "leader_middle_in"),
        (band.leader_old_in.is_some(), "leader_old_in"),
    ] {
        if given && band.leader != Some(true) {
            refusals.push(ScenarioRefusal::new(
                format!("{at}.{key}"),
                format!("`{key}` needs `leader: true`: there is no leader to give a stage"),
            ));
        }
    }
    if let Some(deeds) = band.leader_deeds {
        let path = format!("{at}.leader_deeds");
        if band.leader != Some(true) {
            refusals.push(ScenarioRefusal::new(
                path.clone(),
                "only a band with `leader: true` has a leader to give deeds",
            ));
        }
        deeds.check(&path, refusals);
    }
    check_stage_order(
        band.leader_middle_in,
        band.leader_old_in,
        format!("{at}.leader_middle_in"),
        "leader_old_in",
        refusals,
    );
    if let Some(practice) = band.leadership_practice {
        check_leader_points(practice, format!("{at}.leadership_practice"), refusals);
    }
    check_leader_banks(&band.leader_banks, &format!("{at}.leader_banks"), refusals);
    if band.founding_lines == 0 {
        refusals.push(ScenarioRefusal::new(
            format!("{at}.founding_lines"),
            "a band is founded with at least one line",
        ));
    }
    let ages = band.ages;
    let shares = [ages.children, ages.working, ages.elders];
    if shares
        .iter()
        .any(|share| !share.is_finite() || *share < 0.0)
    {
        refusals.push(ScenarioRefusal::new(
            format!("{at}.ages"),
            "an age share cannot be negative",
        ));
    } else if (shares.iter().sum::<f32>() - 1.0).abs() > AGES_SUM_TOLERANCE {
        refusals.push(ScenarioRefusal::new(
            format!("{at}.ages"),
            format!(
                "the shares sum to {:.3}, and must sum to 1",
                shares.iter().sum::<f32>()
            ),
        ));
    }
    let mut seen_classes: BTreeSet<&str> = BTreeSet::new();
    for (l, entry) in band.larder.iter().enumerate() {
        let at = format!("{at}.larder[{l}]");
        if !ctx
            .demographics
            .keeping
            .classes
            .iter()
            .any(|class| class.id == entry.class)
        {
            refusals.push(ScenarioRefusal::new(
                format!("{at}.class"),
                format!("'{}' is not a keeping class", entry.class),
            ));
        }
        if !seen_classes.insert(entry.class.as_str()) {
            refusals.push(ScenarioRefusal::new(
                format!("{at}.class"),
                format!("'{}' is listed twice", entry.class),
            ));
        }
        if !entry.amount.is_finite() || entry.amount < 0.0 {
            refusals.push(ScenarioRefusal::new(
                format!("{at}.amount"),
                "an amount cannot be negative",
            ));
        }
    }
    if let Some(stock) = &band.stock {
        check_stock(stock, &format!("{at}.stock"), ctx, refusals);
    }
    let Some(outfit) = &band.outfit else {
        return;
    };
    let at = format!("{at}.outfit");
    for kit in outfit.kits.keys() {
        match ctx.equipment.kit_definition(kit) {
            None => refusals.push(ScenarioRefusal::new(
                format!("{at}.kits.{kit}"),
                format!("'{kit}' is not a kit on the equipment roster"),
            )),
            Some(definition) if definition.uses.is_empty() => refusals.push(ScenarioRefusal::new(
                format!("{at}.kits.{kit}"),
                format!("'{kit}' carries no items, so allocating it would buy nothing"),
            )),
            Some(_) => {}
        }
    }
    for material in outfit.materials.keys() {
        if ctx.materials.material(material).is_none() {
            refusals.push(ScenarioRefusal::new(
                format!("{at}.materials.{material}"),
                format!("'{material}' is not a material"),
            ));
        }
    }
}

/// Pass 1 for a band's `stock`: every kit, item and material named must exist on its roster.
fn check_stock(
    stock: &Stock,
    at: &str,
    ctx: &ScenarioContext,
    refusals: &mut Vec<ScenarioRefusal>,
) {
    for kit in stock.kits.keys() {
        match ctx.equipment.kit_definition(kit) {
            None => refusals.push(ScenarioRefusal::new(
                format!("{at}.kits.{kit}"),
                format!("'{kit}' is not a kit on the equipment roster"),
            )),
            Some(definition) if definition.uses.is_empty() => refusals.push(ScenarioRefusal::new(
                format!("{at}.kits.{kit}"),
                format!("'{kit}' carries no items, so stocking it would add nothing"),
            )),
            Some(_) => {}
        }
    }
    check_stock_goods(&stock.items, &stock.materials, at, ctx, refusals);
}

/// Pass 1 for loose items and materials: each id must exist on its roster and each tier, wear,
/// batch and reading must be one the roster allows. A band's `stock` and a held store's contents
/// are checked through this one function.
pub(super) fn check_stock_goods(
    items: &BTreeMap<String, ItemStock>,
    materials: &BTreeMap<String, MaterialStock>,
    at: &str,
    ctx: &ScenarioContext,
    refusals: &mut Vec<ScenarioRefusal>,
) {
    for (item, entry) in items {
        let Some(definition) = ctx.equipment.item(item) else {
            refusals.push(ScenarioRefusal::new(
                format!("{at}.items.{item}"),
                format!("'{item}' is not an item on the equipment roster"),
            ));
            continue;
        };
        let ItemStock::Worn(worn) = entry else {
            continue;
        };
        let Some(tier) = definition.tier(&worn.tier) else {
            refusals.push(ScenarioRefusal::new(
                format!("{at}.items.{item}.tier"),
                format!("'{}' is not a tier of '{item}'", worn.tier),
            ));
            continue;
        };
        if !(worn.wear >= 0.0 && worn.wear < tier.starting_durability) {
            refusals.push(ScenarioRefusal::new(
                format!("{at}.items.{item}.wear"),
                format!(
                    "wear {} must be at least 0 and below the '{}' tier's durability {}",
                    worn.wear, worn.tier, tier.starting_durability
                ),
            ));
        }
    }
    for (material, entry) in materials {
        let Some(definition) = ctx.materials.material(material) else {
            refusals.push(ScenarioRefusal::new(
                format!("{at}.materials.{material}"),
                format!("'{material}' is not a material"),
            ));
            continue;
        };
        let MaterialStock::Batches(batches) = entry else {
            continue;
        };
        for (index, batch) in batches.iter().enumerate() {
            let batch_at = format!("{at}.materials.{material}[{index}]");
            if batch.units == 0 {
                refusals.push(ScenarioRefusal::new(
                    format!("{batch_at}.units"),
                    "a batch holds at least one unit",
                ));
            }
            for (axis, reading) in &batch.readings {
                if !definition.characteristics.contains(axis) {
                    refusals.push(ScenarioRefusal::new(
                        format!("{batch_at}.readings.{axis}"),
                        format!("'{axis}' is not an axis of '{material}'"),
                    ));
                } else if !(READING_MIN..=READING_MAX).contains(reading) {
                    refusals.push(ScenarioRefusal::new(
                        format!("{batch_at}.readings.{axis}"),
                        format!("reading {reading} must lie in [{READING_MIN}, {READING_MAX}]"),
                    ));
                }
            }
        }
    }
}

/// **Write every band's `stock` into its inventory**, after the outfitting windows. Kits expand to
/// their items; each item is stocked as its own fresh batch at its default tier with the grade a
/// bare-handed craft comes out at, and each material is deposited at the opening reading. Nothing
/// here is checked against the carry cap: it is a settled stock, not a loadout.
pub(super) fn apply_stock(world: &mut World, setup: &ScenarioSetup) {
    let equipment = world.resource::<EquipmentConfigHandle>().get();
    let recipes = world.resource::<RecipesConfigHandle>().get();
    let materials_table = world.resource::<MaterialsConfigHandle>().get();
    for faction_setup in &setup.factions {
        for entry in &faction_setup.bands {
            let Some(stock) = &entry.stock else {
                continue;
            };
            let Some(band) = setup.spawned.get(&entry.id).copied() else {
                continue;
            };
            let Some(entity) = band_entity_of(world, band) else {
                continue;
            };
            let kits: Vec<KitAllocation> = stock
                .kits
                .iter()
                .map(|(kit_id, count)| KitAllocation {
                    kit_id: kit_id.clone(),
                    count: *count,
                })
                .collect();
            let items = expand_kits(&equipment, &kits);
            let mut ledger = world
                .get::<BandEquipment>(entity)
                .cloned()
                .unwrap_or_default();
            for (item_id, count) in items {
                let Some(item) = equipment.item(&item_id) else {
                    continue;
                };
                ledger.stock(
                    &item_id,
                    count,
                    &item.default_tier().id,
                    BandEquipment::anchor_grade(&recipes, &materials_table, &item_id),
                );
            }
            deposit_items(
                &mut ledger,
                &stock.items,
                &equipment,
                &recipes,
                &materials_table,
            );
            world.entity_mut(entity).insert(ledger);
            let Some(mut cohort) = world.get_mut::<PopulationCohort>(entity) else {
                continue;
            };
            deposit_materials(&mut cohort.stores, &stock.materials, &materials_table);
        }
    }
}

/// **Mint stocked items into a ledger**, each a batch at its tier with the wear on the unit in hand.
/// A band's `stock` and a held store's contents both write through this.
pub(super) fn deposit_items(
    ledger: &mut BandEquipment,
    items: &BTreeMap<String, ItemStock>,
    equipment: &EquipmentConfig,
    recipes: &crate::recipes_config::RecipesConfig,
    materials_table: &crate::materials_config::MaterialsConfig,
) {
    for (item_id, entry) in items {
        let Some(item) = equipment.item(item_id) else {
            continue;
        };
        let (count, tier, wear) = match entry {
            ItemStock::Count(count) => (*count, item.default_tier().id.as_str(), 0.0),
            ItemStock::Worn(worn) => (worn.count, worn.tier.as_str(), worn.wear),
        };
        ledger.stock_worn(
            item_id,
            count,
            tier,
            BandEquipment::anchor_grade(recipes, materials_table, item_id),
            wear,
        );
    }
}

/// **Deposit stocked materials into a store** at the opening reading or the batches' stated readings.
/// A band's `stock` and a held store's contents both write through this.
pub(super) fn deposit_materials(
    store: &mut crate::components::LocalStore,
    materials: &BTreeMap<String, MaterialStock>,
    materials_table: &crate::materials_config::MaterialsConfig,
) {
    for (material_id, entry) in materials {
        let Some(def) = materials_table.material(material_id) else {
            continue;
        };
        let opening: BTreeMap<String, f32> = def
            .characteristics
            .iter()
            .map(|axis| (axis.clone(), OPENING_MATERIAL_READING))
            .collect();
        let batches: Vec<(u32, BTreeMap<String, f32>)> = match entry {
            MaterialStock::Units(units) => vec![(*units, opening)],
            MaterialStock::Batches(batches) => batches
                .iter()
                .map(|batch| {
                    let mut readings = opening.clone();
                    readings.extend(batch.readings.clone());
                    (batch.units, readings)
                })
                .collect(),
        };
        for (units, readings) in batches {
            let Some(key) = materials_table.band_key(material_id, &readings) else {
                continue;
            };
            store.deposit_material(material_id, key, scalar_from_f32(units as f32), &readings);
        }
    }
}

fn band_entity_of(world: &mut World, band: BandId) -> Option<Entity> {
    let mut query = world.query::<(Entity, &BandId)>();
    query
        .iter(world)
        .find(|(_, id)| **id == band)
        .map(|(entity, _)| entity)
}

/// **What worldgen reads, while it spawns, to put a scenario's bands in place of a profile's.**
///
/// Installed before `Startup` and **removed once applied** ([`super::finish_scenario`]): it is not
/// `SimState`, it is never saved and it is never on a frame, so nothing scenario-only survives into
/// the running world.
#[derive(Resource, Debug, Clone, Default)]
pub struct ScenarioSetup {
    /// The listed factions, in file order.
    pub factions: Vec<FactionSetup>,
    /// The file's tile overrides, applied by `apply_scenario_tile_overrides` during Startup.
    pub tiles: Vec<TileOverride>,
    /// The scenario id each spawned band answers to, for the sections that name one.
    pub(super) spawned: BTreeMap<String, BandId>,
    /// Which (faction section, band entry) a spawned band came from, for the demographics seeding.
    by_band: BTreeMap<BandId, (usize, usize)>,
    /// Faults only the built world can see (a tile that is water), collected as worldgen goes.
    refusals: Vec<ScenarioRefusal>,
}

/// One listed faction, resolved.
#[derive(Debug, Clone)]
pub struct FactionSetup {
    /// Its position in the file's `factions` array, for refusal paths.
    pub file_index: usize,
    pub faction: FactionId,
    pub knowledge: Vec<String>,
    pub bands: Vec<BandEntry>,
    pub bench: Vec<BenchEntry>,
    pub rungs: Vec<super::rungs::RungEntry>,
    pub labor: Vec<LaborEntry>,
    /// The faction's pen verbs, replayed after the builds. A required key: `[]` for none.
    pub pens: Vec<super::pens::PenEntry>,
    pub roads: Vec<super::roads::RoadEntry>,
    pub tribes: Option<Vec<super::tribes::TribeEntry>>,
    pub army_sizes_learned: Option<u32>,
    pub leader_pool: Option<Vec<PoolLeader>>,
}

impl ScenarioSetup {
    pub fn from_sections(sections: &[FactionSection], tiles: &[TileOverride]) -> Self {
        Self {
            tiles: tiles.to_vec(),
            factions: sections
                .iter()
                .enumerate()
                .map(|(file_index, section)| FactionSetup {
                    file_index,
                    faction: FactionId(section.faction),
                    knowledge: section.knowledge.clone(),
                    bands: section.bands.clone(),
                    bench: section.bench.clone(),
                    rungs: section.rungs.clone(),
                    labor: section.labor.clone(),
                    pens: section.pens.clone(),
                    roads: section.roads.clone(),
                    tribes: section.tribes.clone(),
                    army_sizes_learned: section.army_sizes_learned,
                    leader_pool: section.leader_pool.clone(),
                })
                .collect(),
            ..Self::default()
        }
    }

    /// The listing for `faction`, if the scenario names it.
    pub fn faction(&self, faction: FactionId) -> Option<&FactionSetup> {
        self.factions.iter().find(|setup| setup.faction == faction)
    }

    /// The scenario's own entry for a spawned band, if it came from one.
    pub fn band_entry(&self, band: BandId) -> Option<&BandEntry> {
        let (faction, entry) = self.by_band.get(&band)?;
        self.factions.get(*faction)?.bands.get(*entry)
    }

    /// Record a spawned band against the entry it came from.
    pub fn record_band(&mut self, file_index: usize, entry: usize, id: &str, band: BandId) {
        self.spawned.insert(id.to_string(), band);
        self.by_band.insert(band, (file_index, entry));
    }

    /// Record a fault only the built world could see.
    pub fn refuse(&mut self, path: impl Into<String>, reason: impl Into<String>) {
        self.refusals.push(ScenarioRefusal::new(path, reason));
    }

    /// Refuse every listed faction the built world does not have.
    pub fn refuse_absent_factions(&mut self, roster: &[FactionId]) {
        let absent: Vec<(usize, FactionId)> = self
            .factions
            .iter()
            .filter(|setup| !roster.contains(&setup.faction))
            .map(|setup| (setup.file_index, setup.faction))
            .collect();
        for (index, faction) in absent {
            self.refuse(
                format!("factions[{index}].faction"),
                format!(
                    "the world has no faction {} (it was built with {} factions)",
                    faction.0,
                    roster.len()
                ),
            );
        }
    }

    pub(super) fn take_refusals(&mut self) -> Vec<ScenarioRefusal> {
        std::mem::take(&mut self.refusals)
    }
}

// =================================================================================================
// EXPORT (docs/plan_scenarios.md section 2.10)
// =================================================================================================

/// **The bands the export will name**, per faction in ascending `BandId` order, each with its
/// positional scenario id. A faction the world seats beyond the `world.archetypes` counts (a people
/// that broke away mid-game) and a faction with no band are left out and noted: a listed faction
/// needs at least one band, and the roster comes only from the archetype counts.
pub(super) fn export_ids(world: &World, notes: &mut Vec<String>) -> ExportIds {
    let config = world.resource::<SimulationConfig>();
    let seated = config
        .start_archetype_assignment
        .counts(config.start_profile_overrides.archetypes.len())
        .iter()
        .sum::<u32>()
        + 1;
    let roster: Vec<FactionId> = world
        .get_resource::<FactionRegistry>()
        .map(|registry| registry.factions().to_vec())
        .unwrap_or_else(|| vec![FactionId(0)]);
    let mut by_faction: BTreeMap<FactionId, Vec<(BandId, Entity)>> = BTreeMap::new();
    for entity in world.iter_entities() {
        let (Some(id), Some(cohort), Some(_)) = (
            entity.get::<BandId>(),
            entity.get::<PopulationCohort>(),
            entity.get::<ResidentBand>(),
        ) else {
            continue;
        };
        if world.get::<Tile>(cohort.current_tile).is_none() {
            notes.push(format!(
                "band {} stands on no tile and is not exported",
                id.0
            ));
            continue;
        }
        by_faction
            .entry(cohort.faction)
            .or_default()
            .push((*id, entity.id()));
    }
    let mut ids = ExportIds::default();
    for faction in &roster {
        let mut bands = by_faction.remove(faction).unwrap_or_default();
        if faction.0 >= seated {
            notes.push(format!(
                "faction {}: a people the world gained after it was built cannot be named by \
                 world.archetypes, so its {} bands are not exported",
                faction.0,
                bands.len()
            ));
            continue;
        }
        if bands.is_empty() {
            notes.push(format!(
                "faction {} has no band, and a listed faction needs one: it is not exported",
                faction.0
            ));
            continue;
        }
        bands.sort_by_key(|(id, _)| *id);
        let mut listed = Vec::new();
        for (index, (id, entity)) in bands.into_iter().enumerate() {
            let scenario_id = band_scenario_id(*faction, index);
            ids.bands.insert(id, scenario_id.clone());
            listed.push(ExportedBand {
                entity,
                scenario_id,
            });
        }
        ids.faction_bands.insert(*faction, listed);
    }
    ids
}

/// The experience of a scenario leader the file states none for.
const UNTRIED_EXPERIENCE: f64 = 0.0;

/// **The `leader` setter**: each band the file says holds a leader is given one through
/// [`leaders::raise_first_band_leader`], the body emergence runs, so chief or council is the band's
/// own `HierarchicalEgalitarian` reading's and the person is a real one in the registry, of the
/// band's `leader_kind`, with its `leader_experience` and `other_experience`. The band has earned one
/// leader of that kind. A band that already
/// has one (the build turn can make one) is left alone, and the practice bar is not touched. A band
/// with no culture layer yet is refused: there is no axis to read, and nothing is defaulted. The same
/// `LeaderEmerged` feed line emergence writes is pushed.
pub(super) fn apply_leaders(
    world: &mut World,
    setup: &ScenarioSetup,
    refusals: &mut Vec<ScenarioRefusal>,
) {
    let tick = world.resource::<SimulationTick>().0;
    let map_seed = world.resource::<SimulationConfig>().map_seed;
    let names = world.resource::<LeaderNameCatalogHandle>().get();
    let clock = scenario_clock(world);
    for faction_setup in &setup.factions {
        for (j, entry) in faction_setup.bands.iter().enumerate() {
            if entry.leader != Some(true) {
                continue;
            }
            let Some(band) = setup.spawned.get(&entry.id).copied() else {
                continue;
            };
            let path = format!("factions[{}].bands[{j}].leader", faction_setup.file_index);
            let axis = world
                .resource::<CultureManager>()
                .band_layer_by_owner(CultureOwner::from_band(band))
                .map(|layer| {
                    layer.traits.values()[CultureTraitAxis::HierarchicalEgalitarian.index()]
                        .to_f32()
                });
            let Some(axis) = axis else {
                refusals.push(ScenarioRefusal::new(
                    path,
                    "the band has no culture layer yet, so there is no hierarchical/egalitarian \
                     axis to read its leader's kind from",
                ));
                continue;
            };
            let Some(entity) = world
                .query::<(Entity, &BandId)>()
                .iter(world)
                .find(|(_, id)| **id == band)
                .map(|(entity, _)| entity)
            else {
                continue;
            };
            let Some(leadership) = world.get::<BandLeadership>(entity) else {
                refusals.push(ScenarioRefusal::new(
                    path,
                    "the band carries no leadership record",
                ));
                continue;
            };
            if leadership.leader.is_some() {
                continue;
            }
            let mut leadership = leadership.clone();
            let specialty = specialty_of(entry.leader_kind);
            let earned = match specialty {
                LeaderSpecialty::Civic => &mut leadership.leaders_earned,
                specialty => &mut leadership.banks.entry(specialty).or_default().earned,
            };
            *earned = (*earned).max(1);
            let leader = leaders::raise_first_band_leader(
                &mut world.resource_mut::<LeaderRegistry>(),
                LeaderMaking {
                    catalog: &names,
                    map_seed,
                    clock,
                },
                &mut leadership,
                band,
                faction_setup.faction,
                specialty,
                axis,
                entry.leader_experience.unwrap_or(UNTRIED_EXPERIENCE),
                tick,
            );
            let mut registry = world.resource_mut::<LeaderRegistry>();
            add_other_experience(&mut registry, leader.id, &entry.other_experience);
            registry.set_stages(leader.id, tick, entry.leader_middle_in, entry.leader_old_in);
            registry.add_deeds(leader.id, entry.leader_deeds.unwrap_or_default().deeds());
            world.entity_mut(entity).insert(leadership);
            world
                .resource_mut::<CommandEventLog>()
                .push(emergence_entry(tick, faction_setup.faction, band, &leader));
        }
    }
}

/// **The `leader_pool` setter**: each entry is a person minted into the faction's pool through
/// [`LeaderRegistry::mint`], in file order and after the bands' own leaders. The home band has earned
/// them, as it has a leader [`BandLeadership::earn`] paid for, so its count of that kind earned (and the
/// price of its next one) rises by one each. No feed line is written.
pub(super) fn apply_leader_pool(world: &mut World, setup: &ScenarioSetup) {
    let tick = world.resource::<SimulationTick>().0;
    let map_seed = world.resource::<SimulationConfig>().map_seed;
    let names = world.resource::<LeaderNameCatalogHandle>().get();
    let clock = scenario_clock(world);
    for faction_setup in &setup.factions {
        for pooled in faction_setup.leader_pool.iter().flatten() {
            let Some(band) = setup.spawned.get(&pooled.home).copied() else {
                continue;
            };
            let Some(entity) = band_entity_of(world, band) else {
                continue;
            };
            let mut registry = world.resource_mut::<LeaderRegistry>();
            let id = registry.mint(
                LeaderMaking {
                    catalog: &names,
                    map_seed,
                    clock,
                },
                NewLeader {
                    faction: faction_setup.faction,
                    specialty: pooled.specialty(),
                    home: LeaderHome::Band(band),
                    experience: pooled.experience,
                    turn: tick,
                },
            );
            add_other_experience(&mut registry, id, &pooled.other_experience);
            registry.set_stages(id, tick, pooled.middle_in, pooled.old_in);
            registry.add_deeds(id, pooled.deeds.unwrap_or_default().deeds());
            if let Some(mut leadership) = world.get_mut::<BandLeadership>(entity) {
                match pooled.specialty() {
                    LeaderSpecialty::Civic => leadership.leaders_earned += 1,
                    specialty => leadership.banks.entry(specialty).or_default().earned += 1,
                }
            }
        }
    }
}

/// What a scenario's leaders draw their lives from: the world's own levers.
fn scenario_clock(world: &World) -> LeaderClock {
    LeaderClock::new(&world.resource::<LeadershipConfigHandle>().get())
}

/// Give a leader the experience an `other_experience` key states.
fn add_other_experience(
    registry: &mut LeaderRegistry,
    id: LeaderId,
    experience: &BTreeMap<String, f64>,
) {
    for (name, points) in experience {
        if let Some(specialty) = named_kind(name) {
            registry.add_experience(id, specialty, *points);
        }
    }
}

/// **The `leadership_practice` setter**: the band's bank is exactly the file's figure, held as
/// finished-build practice, and the settlement stage the band stands in is marked paid, so neither
/// the build turn's banking nor the first turn's stage credit moves it. Runs on the finished world
/// (the held rungs and builds the stage reads are in place). Each `leader_banks` figure is set the
/// same way, as exactly that kind's points.
pub(super) fn apply_leadership_practice(world: &mut World, setup: &ScenarioSetup) {
    apply_leader_banks(world, setup);
    let ladder = world.resource::<LadderConfigHandle>().get();
    let demographics = world.resource::<DemographicsConfigHandle>().get();
    let stages = world.resource::<SettlementStageConfigHandle>().get();
    let mut query = world.query_filtered::<(&BandId, &PopulationCohort), With<ResidentBand>>();
    let camps: std::collections::BTreeMap<BandId, UVec2> = query
        .iter(world)
        .filter_map(|(band, cohort)| {
            Some((*band, world.get::<Tile>(cohort.current_tile)?.position))
        })
        .collect();
    let credit = settlement::tribe_store_credit(
        world.get_resource::<TileImprovementRegistry>(),
        world.resource::<TribeRegistry>(),
        &camps,
        world
            .resource::<SupplyNetworkConfigHandle>()
            .get()
            .reach_tiles,
        world.resource::<TileRegistry>().width,
        world
            .resource::<SimulationConfig>()
            .map_topology
            .wrap_horizontal,
    );
    let readings = settlement::read_bands(
        query.iter(world),
        world.get_resource::<TileImprovementRegistry>(),
        &credit,
        &ladder,
        &demographics.keeping,
    );
    for faction_setup in &setup.factions {
        for entry in &faction_setup.bands {
            let Some(practice) = entry.leadership_practice else {
                continue;
            };
            let Some(band) = setup.spawned.get(&entry.id).copied() else {
                continue;
            };
            let Some(entity) = band_entity_of(world, band) else {
                continue;
            };
            let paid = readings.get(&band).map(|reading| {
                settlement::band_stage(
                    reading,
                    world.resource::<BeliefRegistry>(),
                    &ladder,
                    &stages,
                )
            });
            if let Some(mut leadership) = world.get_mut::<BandLeadership>(entity) {
                leadership.from_builds = practice;
                leadership.from_splits = 0.0;
                leadership.from_herd = 0.0;
                leadership.from_stages = 0.0;
                leadership.from_tribe = 0.0;
                leadership.stages_paid = leadership.stages_paid.max(paid.unwrap_or_default());
            }
        }
    }
}

/// **The `militia` setter**: each band the file gives a militia count has it written onto its labor
/// allocation, as `warrior_settings militia=<n>` does (the muster clamps it to the workers in camp).
pub(super) fn apply_militia(world: &mut World, setup: &ScenarioSetup) {
    for faction_setup in &setup.factions {
        for entry in &faction_setup.bands {
            let Some(count) = entry.militia else {
                continue;
            };
            let Some(band) = setup.spawned.get(&entry.id).copied() else {
                continue;
            };
            let mut query = world.query::<(&BandId, &mut LaborAllocation)>();
            for (id, mut allocation) in query.iter_mut(world) {
                if *id == band {
                    allocation.militia = count;
                }
            }
        }
    }
}

/// The `wounded_soldiers` key: how many of a band's soldiers are wounded at load, and for how many
/// turns. Both are required inside the key.
#[derive(Debug, Clone, Copy, Serialize, Deserialize, schemars::JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct WoundedSoldiers {
    pub count: u32,
    pub turns: u32,
}

/// **The `wounded_soldiers` setter** (#1052): after the soldiers are dealt, `count` of the band's
/// Warrior-row soldiers are wounded for `turns` turns through the game's own wound seam
/// (`PopulationCohort::apply_wounded`, every one of them a warrior). Refused when `count` or
/// `turns` is 0, or `count` is more than the soldiers the band stands.
pub(super) fn apply_wounded_soldiers(
    world: &mut World,
    setup: &ScenarioSetup,
    refusals: &mut Vec<ScenarioRefusal>,
) {
    for faction_setup in &setup.factions {
        for (j, entry) in faction_setup.bands.iter().enumerate() {
            let Some(wounded) = entry.wounded_soldiers else {
                continue;
            };
            let Some(band) = setup.spawned.get(&entry.id).copied() else {
                continue;
            };
            let path = format!(
                "factions[{}].bands[{j}].wounded_soldiers",
                faction_setup.file_index
            );
            if wounded.turns == 0 || wounded.count == 0 {
                refusals.push(ScenarioRefusal::new(
                    path,
                    "`count` and `turns` must both be at least 1: a band with no wounded leaves the key out",
                ));
                continue;
            }
            let mut query = world.query::<(&BandId, &LaborAllocation, &mut PopulationCohort)>();
            for (id, allocation, mut cohort) in query.iter_mut(world) {
                if *id != band {
                    continue;
                }
                let soldiers = allocation.workers_on(&crate::components::LaborTarget::Warrior);
                if wounded.count > soldiers {
                    refusals.push(ScenarioRefusal::new(
                        path.clone(),
                        format!(
                            "{} soldiers cannot be wounded: the band stands only {soldiers}",
                            wounded.count
                        ),
                    ));
                    continue;
                }
                let people = crate::scalar::Scalar::from_u32(wounded.count);
                cohort.apply_wounded(people, people, wounded.turns);
            }
        }
    }
}

/// **The `army_sizes_learned` setter** (#968): the faction's army has fought `n` x
/// `army.battles_per_size` battles, each counted through the game's own
/// `OrderOfBattle::register_battle` (so the learned size is capped at the top of the ladder as in
/// play). Runs after the cities stand and before [`apply_soldiers`]; the sync that follows grows
/// each guard to the size its people learned, under its government's cap (`guard_cap_tribe`,
/// `guard_cap_city`).
pub(super) fn apply_army_learning(world: &mut World, setup: &ScenarioSetup) {
    for faction_setup in &setup.factions {
        let Some(sizes) = faction_setup.army_sizes_learned else {
            continue;
        };
        let config = world
            .get_resource::<crate::army_config::ArmyConfigHandle>()
            .map(|handle| handle.get())
            .unwrap_or_default();
        crate::army::sync_order_of_battle_world(world);
        let mut oob = world.resource_mut::<crate::army::OrderOfBattle>();
        for _ in 0..sizes.saturating_mul(config.battles_per_size) {
            oob.register_battle(faction_setup.faction, &config);
        }
        crate::army::sync_order_of_battle_world(world);
    }
}

/// **The `soldiers` setter** (#968): a band the file gives `soldiers: n` has a Squad homed at it in
/// its government's guard asked for `n` (`unit_resize`, the verb's own body) and the tribe's levy
/// pass then writes the band's Warrior row and staffs it (`rerun_and_restaff`, as every tribe verb
/// does), so the Squad opens holding its soldiers instead of waiting turns for the levy. Runs after
/// `tribes::apply` and [`apply_army_learning`].
///
/// A guard of size 0 is itself one Squad, standing at the tribe's band with the most working hands:
/// only that band may carry `soldiers` (any other is refused at `factions[i].bands[j].soldiers`).
/// A guard that has grown holds many Squads: a band with no Squad of its own gets a new one through
/// `unit_new` (the verb's own body; it homes the Squad at the tribe's busiest band, so the loader
/// re-homes it at the band the file names).
pub(super) fn apply_soldiers(
    world: &mut World,
    setup: &ScenarioSetup,
    refusals: &mut Vec<ScenarioRefusal>,
) {
    for faction_setup in &setup.factions {
        for (j, entry) in faction_setup.bands.iter().enumerate() {
            let Some(soldiers) = entry.soldiers else {
                continue;
            };
            let Some(band) = setup.spawned.get(&entry.id).copied() else {
                continue;
            };
            let path = format!("factions[{}].bands[{j}].soldiers", faction_setup.file_index);
            crate::army::sync_order_of_battle_world(world);
            let tribe = world
                .resource::<crate::tribe::TribeRegistry>()
                .tribe_of(band)
                .map(|tribe| tribe.id);
            let Some(tribe) = tribe else {
                refusals.push(ScenarioRefusal::new(
                    path,
                    "this band is in no tribe: soldiers are a tribe's or city's guard",
                ));
                continue;
            };
            let squad = match squad_for(world, faction_setup.faction, tribe, band) {
                Ok(squad) => squad,
                Err(reason) => {
                    refusals.push(ScenarioRefusal::new(path, reason));
                    continue;
                }
            };
            if let Err(refusal) = crate::army::orders::apply_unit_resize(
                world,
                faction_setup.faction,
                squad.0,
                soldiers,
            ) {
                refusals.push(ScenarioRefusal::new(path, refusal.to_string()));
                continue;
            }
            crate::tribe_levy::rerun_and_restaff(world, tribe);
        }
    }
}

/// The Squad `soldiers` is asked of for `band` of `tribe`: the one already homed there, or (in a
/// guard that holds more than one Squad) a new one raised through `unit_new` and homed at `band`.
fn squad_for(
    world: &mut World,
    faction: FactionId,
    tribe: crate::tribe::TribeId,
    band: BandId,
) -> Result<crate::army::UnitId, String> {
    let oob = world.resource::<crate::army::OrderOfBattle>();
    if let Some(&squad) = oob.home_squads(band).first() {
        return Ok(squad);
    }
    // The unit the guard's Squads stand in; a size-0 guard is itself the one Squad and has none.
    let parent = oob
        .guard_of(tribe)
        .filter(|guard| oob.get(*guard).is_some_and(|unit| unit.level > 0))
        .and_then(|guard| {
            oob.units
                .values()
                .find(|unit| unit.holds_soldiers() && oob.guard_above(unit.id) == Some(guard))
                .and_then(|squad| squad.parent)
        });
    let Some(parent) = parent else {
        return Err(
            "this band is not the home of a Squad of its government's guard: the guard \
             is one Squad (its people has learned no size beyond the first) and it stands at the \
             tribe's band with the most working hands; give the faction `army_sizes_learned` \
             to hold more than one"
                .to_string(),
        );
    };
    let made = crate::army::orders::apply_unit_new(world, faction, parent.0)
        .map_err(|refusal| refusal.to_string())?;
    if let Some(unit) = world
        .resource_mut::<crate::army::OrderOfBattle>()
        .units
        .get_mut(&made.unit)
    {
        unit.band = Some(band);
    }
    Ok(made.unit)
}

/// The shares of a band's brackets, rounded to the export precision. The elders share is the remainder,
/// so the three always sum to one and the loader's division by their sum changes nothing.
fn export_ages(cohort: &PopulationCohort) -> Ages {
    let children = cohort.children.to_f32();
    let working = cohort.working.to_f32();
    let elders = cohort.elders.to_f32();
    let total = children + working + elders;
    if total <= 0.0 {
        return Ages {
            children: 0.0,
            working: 1.0,
            elders: 0.0,
        };
    }
    let children = round_export(children / total);
    let working = round_export(working / total);
    let elders = round_export((1.0 - children - working).max(0.0));
    Ages {
        children,
        working,
        elders,
    }
}

/// The items a band owns, `item -> units`, its detached parties' gear counted back in (a party's kit
/// is the band's, as the outfitting window counts it).
fn band_items(world: &World, entity: Entity) -> BTreeMap<String, u32> {
    let mut items: BTreeMap<String, u32> = BTreeMap::new();
    if let Some(ledger) = world.get::<BandEquipment>(entity) {
        for (item, batches) in ledger.batches() {
            let units: u32 = batches.iter().map(|batch| batch.count).sum();
            if units > 0 {
                *items.entry(item.to_string()).or_default() += units;
            }
        }
    }
    for (item, units) in party_held_items(world, entity) {
        if units > 0 {
            *items.entry(item).or_default() += units;
        }
    }
    items
}

/// **Whole kits a band's items are made of**, greedy in roster order. Each kit takes as many copies
/// as every one of its items still allows, so expanding the result reproduces the items it covers
/// and a second pass over that expansion finds the same kits. The items no kit covers come back too.
fn kits_of(
    equipment: &EquipmentConfig,
    items: &BTreeMap<String, u32>,
) -> (BTreeMap<String, u32>, BTreeMap<String, u32>) {
    let mut remaining = items.clone();
    let mut kits: BTreeMap<String, u32> = BTreeMap::new();
    for kit in &equipment.kits {
        if kit.uses.is_empty() {
            continue;
        }
        let count = kit
            .uses
            .iter()
            .map(|item| remaining.get(item).copied().unwrap_or(0))
            .min()
            .unwrap_or(0);
        if count == 0 {
            continue;
        }
        for item in &kit.uses {
            if let Some(units) = remaining.get_mut(item) {
                *units -= count;
            }
        }
        kits.insert(kit.id.clone(), count);
    }
    remaining.retain(|_, units| *units > 0);
    (kits, remaining)
}

/// The whole units of each material the band holds.
fn band_materials(cohort: &PopulationCohort) -> BTreeMap<String, u32> {
    cohort
        .stores
        .materials()
        .filter_map(|(material, _)| {
            let units = cohort.stores.material_total(material).to_f32().round() as u32;
            (units > 0).then(|| (material.to_string(), units))
        })
        .collect()
}

/// Does any unit the band holds differ from a fresh one: worn, or made at a tier other than the
/// item's default? A scenario's gear always arrives fresh.
fn gear_is_worn(world: &World, entity: Entity, equipment: &EquipmentConfig) -> bool {
    let Some(ledger) = world.get::<BandEquipment>(entity) else {
        return false;
    };
    ledger.batches().any(|(item, batches)| {
        let default_tier = equipment
            .item(item)
            .map(|def| def.default_tier().id.clone());
        batches
            .iter()
            .any(|batch| batch.wear > 0.0 || default_tier.as_deref() != Some(batch.tier.as_str()))
    })
}

/// Would the load of `kits` and `materials` be refused `OverCarry` on the opening window, with the
/// band's larder counted against its carry? Asked of the same functions the window asks.
fn over_carry(
    world: &World,
    faction: FactionId,
    entity: Entity,
    kits: &BTreeMap<String, u32>,
    materials: &BTreeMap<String, u32>,
) -> bool {
    let equipment = world.resource::<EquipmentConfigHandle>().get();
    let carry_cfg = faction_carry(world, faction);
    let window = LoadoutWindow::opened(LoadoutSupply::Grant { carry_budget: None });
    let Some(people) = window_people(world, entity, &carry_cfg) else {
        return false;
    };
    let capacity = window.goods_allowance(&people, &carry_cfg);
    let materials_cfg = world
        .resource::<crate::materials_config::MaterialsConfigHandle>()
        .get();
    allocation_load(&equipment, &carry_cfg, &materials_cfg, kits, materials) > capacity
}

/// One band's entry: its position, size, ages, larder, outfit, and `leader: true` (with its
/// experience), banked practice and `auto_craft: true` where it has them. Every band carries its own
/// outfit.
fn export_band(
    world: &World,
    faction: FactionId,
    band: &ExportedBand,
    notes: &mut Vec<String>,
) -> Option<BandEntry> {
    let cohort = world.get::<PopulationCohort>(band.entity)?;
    let at = world.get::<Tile>(cohort.current_tile)?.position;
    let equipment = world.resource::<EquipmentConfigHandle>().get();
    let larder: Vec<LarderEntry> = cohort
        .stores
        .food()
        .iter()
        .map(|(class, amount)| LarderEntry {
            class: class.to_string(),
            amount: round_export(amount.to_f32()),
        })
        .filter(|entry| entry.amount > 0.0)
        .collect();
    if cohort.stores.get(FODDER) > crate::scalar::scalar_zero() {
        notes.push(format!(
            "{}: its hay store is not exported (a scenario larder is food only)",
            band.scenario_id
        ));
    }
    let items = band_items(world, band.entity);
    let materials = band_materials(cohort);
    let (kits, uncovered) = kits_of(&equipment, &items);
    if gear_is_worn(world, band.entity, &equipment) {
        notes.push(format!(
            "{}: gear wear and crafted tiers are not exported (every unit comes back fresh)",
            band.scenario_id
        ));
    }
    // The grant takes only the materials the human archetype's pick list names (the loader's own
    // rule), so what no outfit can say (gear no kit is made of, a crafted or gathered material)
    // is written as the band's `stock`, which can.
    let pickable: Vec<String> = world
        .resource::<ActiveStartProfile>()
        .profile()
        .overrides()
        .human_archetype()
        .map(|archetype| archetype.opening_loadout.pickable_materials.clone())
        .unwrap_or_default();
    let (materials, unpickable): (BTreeMap<String, u32>, BTreeMap<String, u32>) = materials
        .into_iter()
        .partition(|(material, _)| pickable.contains(material));
    let stock = (!uncovered.is_empty() || !unpickable.is_empty()).then(|| Stock {
        kits: BTreeMap::new(),
        items: uncovered
            .iter()
            .map(|(item, count)| (item.clone(), ItemStock::Count(*count)))
            .collect(),
        materials: unpickable
            .into_iter()
            .map(|(material, units)| (material, MaterialStock::Units(units)))
            .collect(),
    });
    if over_carry(world, faction, band.entity, &kits, &materials) {
        notes.push(format!(
            "{}: its larder and outfit exceed what its carry allows, so it will be refused \
             OverCarry on load; trim by hand",
            band.scenario_id
        ));
    }
    let outfit = Some(Outfit { kits, materials });
    let auto_craft = world
        .get::<BandBench>(band.entity)
        .is_some_and(|bench| bench.auto)
        .then_some(true);
    let militia = world
        .get::<LaborAllocation>(band.entity)
        .map(|allocation| allocation.militia)
        .filter(|count| *count > 0);
    let leadership = world.get::<BandLeadership>(band.entity);
    let holder = leadership.and_then(|leadership| leadership.leader.as_ref());
    let leader = holder.is_some().then_some(true);
    let person = holder.and_then(|holder| world.resource::<LeaderRegistry>().get(holder.id));
    let leader_kind = person.and_then(|person| PoolLeaderKind::exported(person.specialty));
    let tick = world.resource::<SimulationTick>().0;
    let leader_middle_in = person.map(|person| turns_until(tick, person.middle_turn));
    let leader_old_in = person.map(|person| turns_until(tick, person.old_turn));
    let leader_deeds = person.and_then(|person| ScenarioDeeds::exported(person.deeds));
    // Points earned since the last hand-over to the holder are experience too.
    let experience_in = |person: &Leader, kind: LeaderSpecialty| {
        person.experience_in(kind)
            + leadership
                .and_then(|leadership| leadership.unposted_experience.get(&kind))
                .copied()
                .unwrap_or_default()
    };
    let leader_experience = person
        .map(|person| experience_in(person, person.specialty))
        .filter(|experience| *experience > 0.0);
    let other_experience = person.map_or_else(BTreeMap::new, |person| {
        exported_other_experience(person.specialty, |kind| experience_in(person, kind))
    });
    // A led band states its bank even at 0: without the key a reload would pay its stage again.
    let leadership_practice = leadership
        .map(BandLeadership::practice)
        .filter(|practice| holder.is_some() || *practice > 0.0);
    let leader_banks = leadership.map_or_else(BTreeMap::new, |leadership| {
        leadership
            .banks
            .iter()
            .filter(|(_, bank)| bank.practice > 0.0)
            .map(|(specialty, bank)| (specialty.token().to_string(), bank.practice))
            .collect()
    });
    if holder.is_some() {
        notes.push(format!(
            "{}: its leader's name, and whether they are a chief or a council, are derived again on \
             load (the name from the new leader's id, the other from the culture axis then), so they \
             can differ from this game's",
            band.scenario_id
        ));
    }
    Some(BandEntry {
        id: band.scenario_id.clone(),
        at: [at.x, at.y],
        size: cohort.size,
        ages: export_ages(cohort),
        founding_lines: u16::try_from(cohort.founding_lines.len()).unwrap_or(u16::MAX),
        larder,
        outfit,
        auto_craft,
        leader,
        leader_kind,
        leader_experience,
        other_experience,
        leader_middle_in,
        leader_old_in,
        leader_deeds,
        leadership_practice,
        leader_banks,
        militia,
        soldiers: None,
        wounded_soldiers: None,
        stock,
    })
}

/// **The band `leader_banks` setter** ([`apply_leadership_practice`]).
fn apply_leader_banks(world: &mut World, setup: &ScenarioSetup) {
    for faction_setup in &setup.factions {
        for entry in &faction_setup.bands {
            if entry.leader_banks.is_empty() {
                continue;
            }
            let Some(entity) = setup
                .spawned
                .get(&entry.id)
                .and_then(|band| band_entity_of(world, *band))
            else {
                continue;
            };
            if let Some(mut leadership) = world.get_mut::<BandLeadership>(entity) {
                for (name, points) in &entry.leader_banks {
                    if let Some(specialty) = banked_kind(name) {
                        leadership.banks.entry(specialty).or_default().practice = *points;
                    }
                }
            }
        }
    }
}

/// **The knowledge tags a faction holds at completion**, sorted. A tag with partial progress is
/// noted: a scenario names a tag known or not at all.
fn export_knowledge(world: &World, faction: FactionId, notes: &mut Vec<String>) -> Vec<String> {
    let tags = world.resource::<StartProfileKnowledgeTagsHandle>().get();
    let threshold = world
        .resource::<LadderConfigHandle>()
        .get()
        .knowledge
        .completion_threshold;
    let ledger = world.resource::<DiscoveryProgressLedger>();
    let mut held = Vec::new();
    for (tag, definition) in tags.iter() {
        let progress = ledger.get_progress(faction, definition.discovery_id());
        if knows(ledger, faction, definition.discovery_id(), threshold) {
            held.push(tag.to_string());
        } else if progress > crate::scalar::scalar_zero() {
            notes.push(format!(
                "faction {}: knowledge '{tag}' is part-learned ({:.2}) and is not exported",
                faction.0,
                progress.to_f32()
            ));
        }
    }
    held.sort();
    held
}

/// **Every faction's section, with its bands and knowledge**; the other keys are the section modules'.
pub(super) fn export(
    world: &World,
    ids: &ExportIds,
    notes: &mut Vec<String>,
) -> Vec<FactionSection> {
    ids.faction_bands
        .iter()
        .map(|(faction, listed)| FactionSection {
            leader_pool: export_leader_pool(world, *faction, listed, ids, notes),
            faction: faction.0,
            knowledge: export_knowledge(world, *faction, notes),
            bands: listed
                .iter()
                .filter_map(|band| export_band(world, *faction, band, notes))
                .collect(),
            bench: Vec::new(),
            rungs: Vec::new(),
            labor: Vec::new(),
            pens: Vec::new(),
            roads: Vec::new(),
            tribes: None,
            army_sizes_learned: None,
        })
        .collect()
}

/// **The faction's waiting leaders** whose home is one of its exported bands, in id order. A band
/// whose reload would count a different number of earned leaders than it has is noted.
fn export_leader_pool(
    world: &World,
    faction: FactionId,
    listed: &[ExportedBand],
    ids: &ExportIds,
    notes: &mut Vec<String>,
) -> Option<Vec<PoolLeader>> {
    let registry = world.resource::<LeaderRegistry>();
    let tick = world.resource::<SimulationTick>().0;
    let pool: Vec<PoolLeader> = registry
        .pool_of(faction)
        .filter_map(|person| {
            let LeaderHome::Band(home) = person.home else {
                return None;
            };
            Some(PoolLeader {
                home: exported_home(ids, faction, home)?.to_string(),
                experience: person.experience_in(person.specialty),
                other_experience: exported_other_experience(person.specialty, |kind| {
                    person.experience_in(kind)
                }),
                middle_in: Some(turns_until(tick, person.middle_turn)),
                old_in: Some(turns_until(tick, person.old_turn)),
                deeds: ScenarioDeeds::exported(person.deeds),
                kind: PoolLeaderKind::exported(person.specialty),
            })
        })
        .collect();
    for band in listed {
        let Some(leadership) = world.get::<BandLeadership>(band.entity) else {
            continue;
        };
        let waiting = |specialty: LeaderSpecialty| {
            pool.iter()
                .filter(|pooled| pooled.home == band.scenario_id && pooled.specialty() == specialty)
                .count() as u32
        };
        let held = leadership
            .leader
            .as_ref()
            .and_then(|holder| registry.get(holder.id))
            .map(|person| person.specialty);
        for specialty in LeaderSpecialty::ALL {
            let earned = leadership.earned_of(specialty);
            let holds = held == Some(specialty);
            let reloaded = u32::from(holds) + waiting(specialty);
            if reloaded != earned {
                let who = specialty.title();
                notes.push(format!(
                    "{}: it has earned {earned} {who}(s) and reloads having earned {reloaded}, so \
                     its next {who}'s price differs",
                    band.scenario_id
                ));
            }
        }
    }
    (!pool.is_empty()).then_some(pool)
}

/// The signed turns from `tick` until `turn`, as a scenario states a stage.
fn turns_until(tick: u64, turn: i64) -> i32 {
    let until = turn.saturating_sub(i64::try_from(tick).unwrap_or(i64::MAX));
    i32::try_from(until).unwrap_or(if until < 0 { i32::MIN } else { i32::MAX })
}

/// The `other_experience` key of a leader whose kind is `own`: every other kind they have any in.
fn exported_other_experience(
    own: LeaderSpecialty,
    experience_in: impl Fn(LeaderSpecialty) -> f64,
) -> BTreeMap<String, f64> {
    LeaderSpecialty::ALL
        .into_iter()
        .filter(|kind| *kind != own)
        .map(|kind| (kind.token().to_string(), experience_in(kind)))
        .filter(|(_, points)| *points > 0.0)
        .collect()
}

/// The scenario id of `home` as a band of `faction`'s own section, if the file lists it there.
fn exported_home(ids: &ExportIds, faction: FactionId, home: BandId) -> Option<&str> {
    ids.faction_bands
        .get(&faction)?
        .iter()
        .any(|band| ids.band(home) == Some(band.scenario_id.as_str()))
        .then(|| ids.band(home))
        .flatten()
}

/// **The leaders the file cannot say**: a tribe's settled leader, and a waiting leader whose home is
/// a tribe, a city or a band the file does not list under their people.
pub(super) fn export_unexpressed_leaders(world: &World, ids: &ExportIds, notes: &mut Vec<String>) {
    for person in world.resource::<LeaderRegistry>().iter() {
        let why = match (person.post, person.home) {
            (Some(LeaderPost::Band(_)), _) => continue,
            (Some(LeaderPost::Tribe(_)), _) => "leads a tribe",
            (None, LeaderHome::Tribe(_)) => "waits with a tribe as home",
            (None, LeaderHome::City(_)) => "waits with a city as home",
            (Some(LeaderPost::Unit(_)), _) => "leads a unit",
            (None, LeaderHome::Unit(_)) => "waits with a unit as home",
            (None, LeaderHome::Band(home)) => {
                if exported_home(ids, person.faction, home).is_some() {
                    continue;
                }
                "waits with a home band that is not exported"
            }
        };
        notes.push(format!(
            "faction {}: leader {} {why} and is not exported",
            person.faction.0, person.name
        ));
    }
}

/// **What no section owns**: parties in the field, pending dealings, treaties, goodwill, the
/// improvements a tile or a band holds. One line each, counted (a band's leader and the pool are written by their keys, not noted).
pub(super) fn export_unexpressed(world: &World, notes: &mut Vec<String>) {
    let mut parties: BTreeMap<FactionId, usize> = BTreeMap::new();
    for entity in world.iter_entities() {
        if entity.get::<Expedition>().is_some() {
            if let Some(cohort) = entity.get::<PopulationCohort>() {
                *parties.entry(cohort.faction).or_default() += 1;
            }
        }
    }
    for (faction, count) in parties {
        notes.push(format!(
            "faction {}: {count} party(ies) out in the field are not exported",
            faction.0
        ));
    }
    if let Some(dealings) = world.get_resource::<PendingDealings>() {
        if !dealings.is_empty() {
            notes.push(format!(
                "{} pending dealing(s) are not exported",
                dealings.len()
            ));
        }
    }
    if let Some(treaties) = world.get_resource::<Treaties>() {
        if !treaties.is_empty() {
            notes.push(format!("{} treaty(ies) are not exported", treaties.len()));
        }
    }
    if let Some(goodwill) = world.get_resource::<Goodwill>() {
        if !goodwill.is_empty() {
            notes.push(format!(
                "{} goodwill opinion(s) between peoples are not exported",
                goodwill.len()
            ));
        }
    }
    if let Some(word) = world.get_resource::<crate::word::PeoplesWord>() {
        if !word.is_empty() {
            notes.push(format!(
                "{} word record(s) between peoples are not exported",
                word.len()
            ));
        }
    }
    if let Some(improvements) = world.get_resource::<TileImprovementRegistry>() {
        if !improvements.is_empty() || !improvements.bands().is_empty() {
            notes.push(format!(
                "{} tile improvement(s) and {} band improvement(s) are not exported",
                improvements.len(),
                improvements.bands().len()
            ));
        }
    }
}
