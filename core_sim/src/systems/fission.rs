//! **Band fission — a band splits in two where it stands** (`docs/plan_band_fission.md`, issue #511).
//!
//! The whole verb is *form a band, then move it*. The new band is a [`ResidentBand`] from the moment
//! the command resolves: it eats, ages, forages, births and starves on the same systems as every
//! other band, on its first turn. There is no party, no walk, no arrival and no second decision.
//!
//! **The player's one input is a worker count**, and every other quantity divides on the share that
//! implies (`docs/plan_band_fission.md` §Q3). That is the model, not an economy on top of it — see
//! [`split_band_from_parent`] for why a per-bracket choice is the thing being avoided.

use std::collections::BTreeMap;

use bevy::prelude::*;

use crate::band_names::BandNameCatalogHandle;
use crate::carry::{carry_capacity, CarryLoad};
use crate::components::{
    BandEquipment, BandId, DemographicFlowAccumulator, LaborAllocation, LocalStore, MaterialDraw,
    MoraleCause, MoraleContributions, PopulationCohort, ResidentBand, StartingUnit, Tile,
    TransferCause, TransferCounterparty, TransferDirection, TransferLedger,
};
use crate::culture::CultureManager;
use crate::equipment_config::{EquipmentConfig, EquipmentConfigHandle};
use crate::expedition_config::SettleConfig;
use crate::orders::FactionId;
use crate::provinces::ProvinceMap;
use crate::resources::{BandIdAllocator, BandNameAllocator, SimulationConfig};
use crate::scalar::{scalar_from_f32, scalar_zero, Scalar};
use crate::starting_loadout::{
    KitAllocation, LoadoutSupply, LoadoutWindow, MaterialAllocation, SplitDowry, StartingLoadout,
};

/// **Why a split was refused.**
///
/// **A refusal refuses the SPLIT, never the band.** Every arm leaves the parent exactly as it stood,
/// so nothing the player has invested is lost by asking.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SplitRefusal {
    /// The named entity is not a resident band — an expedition, or nothing at all.
    NotAResidentBand,
    /// Nobody was asked to go. A band of no workers is not a band.
    EmptySplit,
    /// The parent does not have that many workers to give.
    NotEnoughWorkers { asked: u32, available: u32 },
    /// The **new** band would open below [`SettleConfig::min_founding_workers`].
    NewBandTooSmall { workers: u32, required: u32 },
    /// The **parent** would be left below [`SettleConfig::parent_min_workers`].
    ParentTooSmall { remaining: u32, required: u32 },
}

impl SplitRefusal {
    /// The stable log token (`.claude/rules/core_sim/event-feed.md` — tokens are matched, prose is
    /// read).
    pub fn token(&self) -> &'static str {
        match self {
            SplitRefusal::NotAResidentBand => "not_a_resident_band",
            SplitRefusal::EmptySplit => "empty_split",
            SplitRefusal::NotEnoughWorkers { .. } => "not_enough_workers",
            SplitRefusal::NewBandTooSmall { .. } => "new_band_too_small",
            SplitRefusal::ParentTooSmall { .. } => "parent_too_small",
        }
    }

    /// A lowercase sentence fragment, so refusals join into one line without a capital mid-sentence.
    pub fn explanation(&self) -> String {
        match self {
            SplitRefusal::NotAResidentBand => "that is not a band that can split.".to_string(),
            SplitRefusal::EmptySplit => "a new band needs workers to be a band.".to_string(),
            SplitRefusal::NotEnoughWorkers { asked, available } => {
                format!("it has {available} workers to give and {asked} were asked for.")
            }
            SplitRefusal::NewBandTooSmall { workers, required } => format!(
                "a new band starts with {required} workers and this one would have {workers}."
            ),
            SplitRefusal::ParentTooSmall {
                remaining,
                required,
            } => format!(
                "the home band would keep {remaining} workers, below its floor of {required}."
            ),
        }
    }
}

/// Every applicable refusal, in a stable order.
///
/// **All of them, never the first one.** A split that is both too small and leaves the parent short
/// has two things to fix, and reporting one at a time teaches the rules one refusal at a time — the
/// player fixes it, presses again, and discovers the next.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct SplitRefusals(Vec<SplitRefusal>);

impl SplitRefusals {
    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }

    /// Comma-joined tokens for the structured log line — one field, so the whole set survives a
    /// whitespace-split log reader. (Its sibling [`explanation`](Self::explanation) joins with
    /// spaces because that one is a sentence.)
    pub fn tokens(&self) -> String {
        self.0
            .iter()
            .map(|refusal| refusal.token())
            .collect::<Vec<_>>()
            .join(",")
    }

    /// The whole set as one sentence for the feed.
    pub fn explanation(&self) -> String {
        self.0
            .iter()
            .map(|refusal| refusal.explanation())
            .collect::<Vec<_>>()
            .join(" ")
    }
}

impl From<Vec<SplitRefusal>> for SplitRefusals {
    fn from(refusals: Vec<SplitRefusal>) -> Self {
        Self(refusals)
    }
}

impl std::ops::Deref for SplitRefusals {
    type Target = [SplitRefusal];

    fn deref(&self) -> &Self::Target {
        &self.0
    }
}

/// What a split produced — the facts the feed line needs and nothing else.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SplitBand {
    /// The id the new band was allocated.
    pub band: BandId,
    /// Where both halves now stand. A split is co-located until the player moves one.
    pub at: UVec2,
    /// Workers that went with it — the player's one input, echoed back as resolved.
    pub workers: u32,
    /// The fraction every other quantity divided on.
    pub share: f32,
    /// Provisions the new band opened with.
    pub provisions: Scalar,
}

/// **The gate, evaluated against numbers rather than a world** — so the command and any forecast
/// that wants to answer the same question ahead of time run one rule set rather than two that agree
/// by habit.
///
/// `parent_workers` is the parent's **assignable** worker count ([`available_workers`](crate::components::available_workers)), which is
/// what the player is choosing from; the fractional remainder of the cohort is not on the table.
pub fn split_refusals(asked: u32, parent_workers: u32, settle: &SettleConfig) -> Vec<SplitRefusal> {
    let mut refusals = Vec::new();
    if asked == 0 {
        refusals.push(SplitRefusal::EmptySplit);
        // Every floor below is a statement about a band that would exist. With nobody going there is
        // no such band, so they would all fire at once and say the same thing five ways.
        return refusals;
    }
    if asked > parent_workers {
        refusals.push(SplitRefusal::NotEnoughWorkers {
            asked,
            available: parent_workers,
        });
        // Same reasoning: the floors below are evaluated against a split that cannot be made.
        return refusals;
    }
    if asked < settle.min_founding_workers {
        refusals.push(SplitRefusal::NewBandTooSmall {
            workers: asked,
            required: settle.min_founding_workers,
        });
    }
    let remaining = parent_workers - asked;
    if remaining < settle.parent_min_workers {
        refusals.push(SplitRefusal::ParentTooSmall {
            remaining,
            required: settle.parent_min_workers,
        });
    }
    refusals
}

/// **Split `parent` in two, and return the new band.**
///
/// The player names a worker count; `share = asked ÷ parent_workers` divides everything else —
/// children, elders and every store the band holds. **The new band is a smaller copy of the one it
/// came from, not a party with a composition of its own**, and that is the design rather than a
/// simplification of it (`docs/plan_band_fission.md` §Q3): per-bracket allocation would let a band
/// that cannot feed itself shed the people who cannot feed it, splitting off the elders and keeping
/// the workers. A proportional split takes the same share of mouths as of hands, so the parent's
/// dependency ratio comes out exactly where it went in and that move does not exist. The exploit is
/// closed by the shape of the model, which is why no ratio ceiling appears anywhere in this file.
///
/// **The exact fraction moves.** `3.27` children is an ordinary [`Scalar`] and transferring it
/// exactly is what keeps the two cohorts conserved with no rounding rule and no leftover to
/// reconcile. Whole bodies are a *display* concern, settled by `HudFormat.apportion_people` on the
/// client, where the same apportionment already renders every band's PEOPLE block.
///
/// Everything is checked before anything is written, so a refusal leaves the parent untouched.
pub fn split_band_from_parent(
    world: &mut World,
    parent: Entity,
    asked: u32,
    settle: &SettleConfig,
) -> Result<SplitBand, SplitRefusals> {
    let split = split_band_from_parent_with(world, parent, asked, settle, LineDivision::Partition)?;
    credit_commanded_split(world, parent, split.band);
    mark_founding_walk(world, split.band);
    Ok(split)
}

/// **A commanded split's new band starts on its founding walk** (`docs/plan_far_kin.md` §2): the
/// marker makes the tiles its first move order crosses bank a full trail
/// ([`crate::components::FoundingWalk`]). Set here, in the wrapper the player's `split_band` verb
/// runs, and not in [`split_band_from_parent_with`]: the breeding break-off and the independence
/// break-away are nobody's walk to a better land.
fn mark_founding_walk(world: &mut World, child: BandId) {
    let child_entity = world
        .query::<(Entity, &BandId)>()
        .iter(world)
        .find(|(_, id)| **id == child)
        .map(|(entity, _)| entity);
    if let Some(entity) = child_entity {
        world
            .entity_mut(entity)
            .insert(crate::components::FoundingWalk);
    }
}

/// **A commanded split is work that needs an organiser, for BOTH bands**
/// (`crate::leadership`): one organises what the leavers take, the other needs someone to lead it
/// away. Credited here, in the wrapper the player's `split_band` verb runs, and not in
/// [`split_band_from_parent_with`] -- the breeding break-off and the independence break-away call
/// that one, and nobody ordered them. The splinter was spawned with a default record, so it is
/// credited after, and starts with the split's points and no leader.
fn credit_commanded_split(world: &mut World, parent: Entity, child: BandId) {
    let config = world
        .get_resource::<crate::leadership_config::LeadershipConfigHandle>()
        .map_or_else(
            crate::leadership_config::LeadershipConfig::builtin,
            |handle| handle.get(),
        );
    let child_entity = world
        .query::<(Entity, &BandId)>()
        .iter(world)
        .find(|(_, id)| **id == child)
        .map(|(entity, _)| entity);
    for entity in [Some(parent), child_entity].into_iter().flatten() {
        let Some(mut leadership) = world
            .get::<crate::leadership::BandLeadership>(entity)
            .cloned()
        else {
            continue;
        };
        leadership.credit_split(&config);
        // A split is ordered between turns, so the holder's experience is handed over at once.
        if let Some(mut leaders) = world.get_resource_mut::<crate::leaders::LeaderRegistry>() {
            crate::leaders::flush_experience(&mut leaders, &mut leadership);
        }
        world.entity_mut(entity).insert(leadership);
    }
}

/// **How a split divides the founding lines.**
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LineDivision {
    /// The player's split: the lines are PARTITIONED on the worker share and leave the parent
    /// ([`crate::lineage::FoundingLines::split_off_share`]) — both halves are one people, and only
    /// holders within one people divide a line's `K`.
    Partition,
    /// The sim's breeding break-off (#690): the child is about to become a DIFFERENT people, which
    /// counts a shared line whole, so it takes a COPY — enough lines to hold its own people at
    /// `people_per_line` (`K`) — and the parent keeps all of its own
    /// ([`crate::lineage::FoundingLines::copy_to_hold`]). Partitioning would leave the parent still
    /// over its ceiling and break off again next turn.
    Copy {
        people_per_line: std::num::NonZeroU16,
    },
}

/// [`split_band_from_parent`] with the line division named — the one body both callers run.
pub fn split_band_from_parent_with(
    world: &mut World,
    parent: Entity,
    asked: u32,
    settle: &SettleConfig,
    line_division: LineDivision,
) -> Result<SplitBand, SplitRefusals> {
    if world.get::<ResidentBand>(parent).is_none() {
        return Err(SplitRefusals::from(vec![SplitRefusal::NotAResidentBand]));
    }
    let Some(cohort) = world.get::<PopulationCohort>(parent) else {
        return Err(SplitRefusals::from(vec![SplitRefusal::NotAResidentBand]));
    };
    let parent_workers = cohort.work_pool();
    let refusals = split_refusals(asked, parent_workers, settle);
    if !refusals.is_empty() {
        return Err(SplitRefusals::from(refusals));
    }

    // The share is taken against the cohort's **whole** working value, not the assignable count it
    // was chosen from: the fractional remainder is real people who eat, and dividing by the rounded
    // figure would hand the new band a slightly different slice of children than of workers.
    let mut child = cohort.clone();
    // The wounded stay with the band that bore them.
    child.wounds = Default::default();
    let share = if cohort.working > scalar_zero() {
        scalar_from_f32(asked as f32) / cohort.working
    } else {
        return Err(SplitRefusals::from(vec![SplitRefusal::NotEnoughWorkers {
            asked,
            available: 0,
        }]));
    };

    let site_tile = cohort.current_tile;
    let Some(site) = world.get::<Tile>(site_tile).map(|tile| tile.position) else {
        return Err(SplitRefusals::from(vec![SplitRefusal::NotAResidentBand]));
    };

    // ---- Divide the people ----
    // Workers are the number the player chose, exactly. Dependants are the share of what the parent
    // held, which is what makes the two halves the same band in miniature.
    let taken_working = scalar_from_f32(asked as f32);
    let taken_children = child.children * share;
    let taken_elders = child.elders * share;

    child.working = taken_working;
    child.children = taken_children;
    child.elders = taken_elders;

    // ---- Divide the founding lines ----
    // On the same people share, and (for a player's split) PARTITIONED: the lines that walk off
    // leave the parent, which is what lowers both halves' ceilings (`crate::lineage`). A breeding
    // break-off COPIES instead ([`LineDivision::Copy`]) — the parent below is rewritten with the
    // very set it started with. Taken off a copy here and written to the parent below, with the
    // rest of what leaves it.
    let mut parent_lines = cohort.founding_lines.clone();
    child.founding_lines = match line_division {
        LineDivision::Partition => parent_lines.split_off_share(share),
        LineDivision::Copy { people_per_line } => parent_lines.copy_to_hold(
            taken_working + taken_children + taken_elders,
            people_per_line,
        ),
    };

    // ---- What the splinter can CARRY ----
    // **One rule on every turn: a departing band takes what its workers can carry**
    // ([`carry_capacity`] — dependants add nothing). **Goods load first, and food fills the
    // room they leave** (#732): the proportional larder share is the most food the splinter may take
    // (its `food_share`), and how much of it crosses is resolved against the goods on its card —
    // here for the default, and again on every revision (`starting_loadout::resolve_split_food`).
    // Taking fewer tools brings more food, which is the player's food dial without a food row.
    // **The pack as the parent's people carry it** (#799): a people that has learned travois sends
    // its splinter out with the lifted load, so the split, the long move and the panel agree.
    let faction_pack = crate::starting_loadout::faction_carry(world, cohort.faction);
    let carry_cfg = &faction_pack;
    let carry_cap = carry_capacity(asked, carry_cfg);
    let food_share = cohort.stores.get(crate::components::FOOD) * share;
    let fodder_share = cohort.stores.get(crate::components::FODDER) * share;
    let food_share_mass = CarryLoad {
        food: food_share,
        fodder: fodder_share,
        ..CarryLoad::default()
    }
    .food_mass(carry_cfg);

    // ---- Divide the stores ----
    // Every other good, on the same share. **The food and hay do not move here** — the splinter
    // opens with an empty larder and its dowry is loaded once its card's goods are known, in the
    // parent's own class proportions (#706), so the composition that leaves is the composition that
    // was there.
    let mut child_stores = LocalStore::new();
    let taken: Vec<(String, Scalar)> = cohort
        .stores
        .iter()
        .filter(|(item, _)| *item != crate::components::FOOD && *item != crate::components::FODDER)
        .map(|(item, amount)| (item.to_string(), amount * share))
        .collect();
    for (item, amount) in &taken {
        if *amount > scalar_zero() {
            child_stores.add(item, *amount);
        }
    }
    child.stores = child_stores;

    // ---- What this band's own life starts as ----
    // `age_turns` is how many turns THIS band has been simulated; a band formed this turn is new,
    // whatever age the parent it came out of had reached.
    child.age_turns = 0;
    child.home = site_tile;
    child.current_tile = site_tile;
    // **Grievance is INHERITED, not zeroed.** These are the same people who were unhappy a moment
    // ago, and a split that reset it would make forming a band a way to launder discontent — the
    // same class of move the proportional share exists to close.
    // Derived per-turn readings are the *parent's*, copied by the clone. They are all recomputed next
    // turn, but a split publishes a frame before then, and the new band would open by narrating
    // somebody else's morale swing, meal and migration.
    child.last_food_consumption = 0.0;
    // ⛔ **Cleared with the meal it is measured against.** The published shortfall is
    // `need − consumption`, so zeroing the meal alone left the parent's whole need standing against
    // a meal of nothing, and a fresh splinter with a full larder read "people are starving".
    child.last_food_need = 0.0;
    child.last_food_spoiled = 0.0;
    child.last_food_into_store = 0.0;
    child.last_food_miscounted = 0.0;
    child.last_food_from_store = 0.0;
    child.last_food_kept = 0.0;
    // The dowry is booked on the *allocation's* accumulator below, which is what the next turn
    // capture copies here; carrying the parent's published pair over would have the new band open by
    // reporting a transfer it was not party to.
    child.last_turn_food_transfers = TransferLedger::default();
    child.last_turn_fodder_transfers = TransferLedger::default();
    child.last_turn_transfer_crossings = Vec::new();
    child.last_morale_delta = scalar_zero();
    child.last_morale_cause = MoraleCause::default();
    child.last_morale_contributions = MoraleContributions::default();
    child.last_belief_relay_hops = crate::belief_relay::DIRECT_HOPS as u8;
    child.last_cohesion = crate::components::CohesionReading::default();
    child.last_leadership = Default::default();
    // `belief_anchor` is deliberately NOT reset: the splinter is the same people with the same dead,
    // so it remembers the parent's ancestors' place (`belief.md` → "The culture morale term").
    child.last_fertility_factors = crate::components::FertilityFactors::default();
    // The parent's breeding population is not the splinter's until a turn says which network it is
    // in; it reads "no reading yet" until then, like the fertility factors above.
    child.last_breeding = crate::lineage::BreedingReading::default();
    child.discontent_fraction = scalar_zero();
    child.last_emigrated = 0;
    child.last_immigrated = 0;
    child.sync_size();

    // ---- Take it off the parent ----
    // Subtraction rather than a second multiply, so the two halves sum to what the band held however
    // the share rounds in fixed point.
    {
        let Some(mut parent_cohort) = world.get_mut::<PopulationCohort>(parent) else {
            return Err(SplitRefusals::from(vec![SplitRefusal::NotAResidentBand]));
        };
        parent_cohort.working -= taken_working;
        parent_cohort.children -= taken_children;
        parent_cohort.elders -= taken_elders;
        for (item, amount) in &taken {
            parent_cohort.stores.take(item, *amount);
        }
        parent_cohort.founding_lines = parent_lines;
        parent_cohort.sync_size();
    }

    // ---- WHICH WAY THIS SPLIT PAYS FOR THE SPLINTER ----
    //
    // ⛔ **A GRANT SPLIT PARTITIONS THE GRANT AND MOVES NOTHING; A TAKE SPLIT MOVES GOODS.** They are
    // two ways of paying for one splinter and doing **both** charges the parent twice — which is what
    // shipped: the manifest walked out of the parent's ledger *and* the splinter's slots and points
    // came off the parent's budget. A player who had spent 28 of 30 points and split 5 hands off 17
    // watched their card read **`-6 / 22 left`**, and the negative meter was only the visible edge:
    // the parent's standing allocation was never re-fitted, so its next revision — an apply is a
    // replacement built from empty — **re-minted all 28 units** while the 8 that had walked stayed
    // with the splinter. Material out of nothing, on every turn-one split.
    //
    // The rule is decided **before anything moves**, because it decides whether anything moves at
    // all. `grants()` is *open, and still holding an unspent grant*; see
    // [`open_splinter_loadout_window`] for what each arm then does.
    let parent_grants = world
        .get::<BandId>(parent)
        .copied()
        .and_then(|id| {
            world
                .get_resource::<StartingLoadout>()
                .and_then(|loadout| loadout.window(id).map(LoadoutWindow::grants))
        })
        .unwrap_or(false);

    // ---- Divide the MATERIALS ----
    // **A second account, and it was never divided at all until now.** `LocalStore::iter` walks the
    // commodity bag only, so a splinter of a band sitting on twenty hides used to open with none of
    // them. The batches move through [`LocalStore::take_material_batches`] — the store's-own-order
    // twin of `take_material`, deliberately **not** the axis-sorted one: a split names no axis, and
    // each draw carries its source batch's exact reading, so nothing is re-graded on the way across.
    //
    // ⛔ **WHOLE UNITS, because the take is PUBLISHED as an allocation.** The default take opens the
    // splinter's outfitting card, and a card states `units:u32` — so a fractional `share × total`
    // could not be shown, and re-sending what the card showed would hand the remainder back. A whole
    // floored share is what makes an untouched *"Set out"* an exact no-op.
    //
    // **Skipped entirely when the parent still grants** — see the callout above. That arm's band is
    // not left empty-handed: it **mints** its own default against its own carry
    // ([`outfit_grant_splinter`]), which takes no goods off the parent.
    //
    // ⛔ **AND THE DEFAULT TAKE IS THE SPLINTER'S PROPORTIONAL SHARE OF THE KITS, THEN FOOD, THEN
    // MATERIALS — FITTED BEFORE ANYTHING MOVES** ([`crate::starting_loadout::split_default_outfit`]). The source is everything
    // the parent holds, expressed in kits, so the take follows the parent's own mix and never claims
    // more than it has; the take that crosses always fits the window's cap, and re-sending it
    // unchanged is still an exact no-op.
    let equipment_config = world
        .get_resource::<EquipmentConfigHandle>()
        .map(|handle| handle.get())
        .unwrap_or_else(EquipmentConfig::builtin);
    let materials_cfg = world
        .get_resource::<crate::materials_config::MaterialsConfigHandle>()
        .map(|handle| handle.get())
        .unwrap_or_else(crate::materials_config::MaterialsConfig::builtin);
    let (default_kits, default_materials) = if parent_grants {
        (Vec::new(), Vec::new())
    } else {
        // **What the parent holds, in whole kits and whole units** — the source the splinter's
        // proportional share is drawn from, and its cap.
        let kits = parent_kit_holdings(&equipment_config, world.get::<BandEquipment>(parent));
        let materials = parent_material_holdings(
            world
                .get::<PopulationCohort>(parent)
                .map(|cohort| &cohort.stores),
        );
        let target = splinter_kit_target(&kits, asked, parent_workers);
        let fitted = crate::starting_loadout::split_default_outfit(
            &kits,
            &materials,
            target,
            food_share_mass,
            carry_cap,
            &equipment_config,
            carry_cfg,
            &materials_cfg,
        );
        (
            crate::starting_loadout::kit_rows_from(fitted.kits),
            crate::starting_loadout::material_rows_from(fitted.materials),
        )
    };
    let mut moved_materials: Vec<(String, Vec<MaterialDraw>)> = Vec::new();
    {
        let Some(mut parent_cohort) = world.get_mut::<PopulationCohort>(parent) else {
            return Err(SplitRefusals::from(vec![SplitRefusal::NotAResidentBand]));
        };
        for allocation in &default_materials {
            let drawn = parent_cohort.stores.take_material_batches(
                &allocation.material_id,
                scalar_from_f32(allocation.units as f32),
            );
            if !drawn.is_empty() {
                moved_materials.push((allocation.material_id.clone(), drawn));
            }
        }
    }
    let mut taken_materials: BTreeMap<String, Scalar> = BTreeMap::new();
    for (material, draws) in &moved_materials {
        let mut moved = scalar_zero();
        for draw in draws {
            child.stores.deposit_material(
                material,
                draw.band.clone(),
                draw.amount,
                &draw.characteristics,
            );
            moved += draw.amount;
        }
        taken_materials.insert(material.clone(), moved);
    }

    // ---- Divide the KIT ----
    //
    // **The kit is inherited WORN** (`docs/plan_band_fission.md` §Q4). `BandEquipment` is a wear
    // ledger, so handing the new band a `default()` would mint a fresh kit out of nothing every time
    // a band splits, permanently — which trivially defeats the pull into the crafting economy that
    // running your kit dry is supposed to be.
    //
    // ⛔ **AND IT IS MOVED, NOT COPIED.** This used to `clone()` the whole ledger onto the splinter
    // and never debit the parent, which minted a second full kit on every split — strictly better
    // than the `default()` the comment above rules out, and duplication all the same. Moved with
    // [`BandEquipment::take_units`]: **the freshest units leave** and the parent keeps the worn
    // stock, because a new venture is outfitted properly.
    //
    // ⛔ **AND IT IS DENOMINATED IN KITS** — see [`parent_kit_holdings`]. The manifest was a bare
    // per-item `floor(share × count_of(item))`, which no kit allocation could express, so the
    // splinter's outfitting card opened **empty** while the band held the gear: an untouched
    // *"Set out"* then ordered *take nothing* and handed the whole dowry straight back. What moves
    // here is `expand_kits(default_kits)` — the **one** expansion rule, shared with every take a
    // player composes — so what the card shows and what the band holds are the same object.
    //
    // ⛔ **AND NOTHING MOVES AT ALL WHEN THE PARENT STILL GRANTS** — the splinter mints from slots
    // carved out of the parent's budget instead, and moving gear on top of that charged the parent
    // twice. See the callout above the material divide. **This list is the MOVED gear only**, so the
    // splinter's default — which is minted, not moved — cannot resurrect the double charge: on the
    // grant arm this stays empty and it is the only list `expand_kits` walks. It was resolved and
    // fitted to the carry beside the materials, above.
    // What the default take weighs, priced from its rows exactly as a re-sent order is, so the food
    // it leaves room for is the food an untouched re-send leaves room for.
    let moved_goods = crate::starting_loadout::allocation_load(
        &equipment_config,
        carry_cfg,
        &materials_cfg,
        &default_kits
            .iter()
            .map(|row| (row.kit_id.clone(), row.count))
            .collect(),
        &default_materials
            .iter()
            .map(|row| (row.material_id.clone(), row.units))
            .collect(),
    );
    let mut equipment = BandEquipment::default();
    let mut taken_items: BTreeMap<String, u32> = BTreeMap::new();
    if let Some(mut parent_equipment) = world.get_mut::<BandEquipment>(parent) {
        for (item, units) in crate::starting_loadout::expand_kits(&equipment_config, &default_kits)
        {
            if units == 0 {
                continue;
            }
            let batches = parent_equipment.take_units(&item, units);
            let moved: u32 = batches.iter().map(|batch| batch.count).sum();
            equipment.place_batches(&item, batches);
            if moved > 0 {
                taken_items.insert(item, moved);
            }
        }
    }
    // **`StartingUnit` rides onto the splinter and MUST**, however little the outfitting window now
    // needs it: it is the *commandable unit* marker `resolve_starting_unit_entity` gates every
    // band-addressed order on, and one half of the vision-source query
    // (`visibility_systems::VisionCohorts`). A splinter without it is a band the player cannot order
    // and that sees nothing.
    let unit = world
        .get::<StartingUnit>(parent)
        .cloned()
        .unwrap_or_else(|| StartingUnit::new("band".to_string(), Vec::new()));

    let band = world.resource_mut::<BandIdAllocator>().allocate();

    // **The dowry is booked as a transfer, on both ends** — every material batch here, and the food
    // and hay where they are loaded (`starting_loadout::resolve_split_food`, which books its own
    // crossings, so a revision that moves food back books that too). A split is a command applied *between* two captures, so the
    // parent publishes a frame whose larder fell by the share it handed over — food that passed
    // through neither `food_income` nor `food_consumption`. Without this the published identity
    // (`LaborAllocation::last_food_transfers`) is simply false on the turn a band splits, short by
    // exactly the provisions; and the hay runway would read the parent's fallen store as a drain.
    //
    // **The cause is [`TransferCause::DowryOut`] / [`TransferCause::DowryIn`], on the
    // `TransferLink::Local` arm**: a splinter is camped where its parent is and nothing carried the
    // dowry anywhere — the same *standing together* crossing a logistics delivery is, and not the
    // route arm a party's pack takes. **Each end names the other** — the split is between two known
    // bands, as a delivery's two ends are. Booked here, after the splinter's id exists, so the parent's
    // row can name it.
    let parent_band = world.get::<BandId>(parent).copied();
    let child_faction = child.faction;
    let moved_draws: Vec<(String, MaterialDraw)> = moved_materials
        .into_iter()
        .flat_map(|(material, draws)| draws.into_iter().map(move |draw| (material.clone(), draw)))
        .collect();
    let book_dowry = |allocation: &mut LaborAllocation,
                      direction: TransferDirection,
                      cause: TransferCause,
                      other: Option<BandId>| {
        let counterparty = other.map(|band| TransferCounterparty {
            band,
            faction: child_faction,
        });
        allocation.book_material_draws(&moved_draws, direction, cause, counterparty, None);
    };
    if let Some(mut allocation) = world.get_mut::<LaborAllocation>(parent) {
        // Added, never assigned — a band can split, ship and balance inside one snapshot window.
        book_dowry(
            &mut allocation,
            TransferDirection::Out,
            TransferCause::DowryOut,
            Some(band),
        );
    }
    // The receiving half opens on the splinter's own allocation: its first published frame is the
    // one that has to account for what it walked out holding.
    let mut dowry_received = LaborAllocation::default();
    // **A splinter opens its militia the way every new band does**: a share of its own workers.
    if let Some(combat) = world.get_resource::<crate::combat_config::CombatConfigHandle>() {
        dowry_received.militia = crate::battle::orders::opening_militia(
            child.working.to_f32(),
            combat.get().battle.militia_opening_share,
        );
    }
    book_dowry(
        &mut dowry_received,
        TransferDirection::In,
        TransferCause::DowryIn,
        parent_band,
    );
    // **A splinter is a NEW band, so it mints a fresh name rather than inheriting the parent's.**
    // It walks out with the parent's food, kit and culture, but its identity is its own from the
    // first turn — the parent is still standing, and two living bands may not answer to one name.
    // Resolved before the spawn because minting borrows the world mutably.
    let map_seed = world
        .get_resource::<SimulationConfig>()
        .map(|config| config.map_seed)
        .unwrap_or_default();
    // A hand-rolled test `World` may install neither resource; the builtin pool is the very list
    // `include_str!` baked in, so falling back to it substitutes nothing.
    let catalog = world
        .get_resource::<BandNameCatalogHandle>()
        .map(BandNameCatalogHandle::get)
        .unwrap_or_else(crate::band_names::BandNameCatalog::builtin);
    let name = world
        .get_resource_mut::<BandNameAllocator>()
        .map(|mut names| names.mint(child_faction, map_seed, catalog.as_ref()))
        .unwrap_or_else(|| crate::components::BandName(String::new()));
    let child_entity = world
        .spawn((
            child,
            band,
            name,
            ResidentBand,
            // **Every resident band carries a flow accumulator** or its births and deaths are
            // unreportable (`demographic_events::every_resident_band_carries_a_flow_accumulator`).
            DemographicFlowAccumulator::default(),
            // **A splinter starts with no leader and no practice**: it carries nothing of the
            // parent's standing (`crate::leadership`).
            crate::leadership::BandLeadership::default(),
            // Labor assignments are the parent's intent about the parent's sources; the new band
            // starts idle and the player staffs it. The **receiving** half of the food ledger's
            // transfer terms opens on it, though: the dowry is food that crossed between larders, and
            // the new band's first published frame is the one that has to account for it.
            dowry_received,
            equipment,
            unit,
        ))
        .id();

    // **The culture the splinter walked out with is part of the dowry too.** Attached here rather
    // than left to `reconcile_band_culture_layers`, whose "resident band with no layer" case seeds
    // from the province the band stands in — which for a split is the parent's own province, so the
    // difference is invisible today and would become wrong the moment the new band moves before the
    // reconcile runs. Seeding from the parent is the rule a *walking* band already gets from
    // `set_band_parent`. Attaching now also means the reconcile finds a layer next turn and its
    // attach branch never fires, so there is one attach path and not two.
    if let Some(parent_band) = world.get::<BandId>(parent).copied() {
        let region_id =
            crate::culture::culture_region_at(world.get_resource::<ProvinceMap>(), site);
        let mut culture = world.resource_mut::<CultureManager>();
        let parent_region = culture.upsert_regional(region_id);
        culture.attach_band_from_source(band, parent_region, parent_band);
    }
    // **The two halves were ONE band a moment ago, so they start fully tied, both ways** — a split
    // is not two strangers finding each other. Without this the splinter would open with no tie at
    // all and the next turn's heart computation (`systems::independence`) — which runs before that
    // turn's sight sweep — would read it as cut off and tell the player they had lost touch with a
    // band standing on their own tile. The ties then bleed on the ordinary clock. The splinter also
    // inherits its parent's standing toward the heart, so its first turn has a previous reading.
    if let Some(parent_band) = parent_band {
        let turn = world
            .get_resource::<crate::resources::SimulationTick>()
            .map(|tick| tick.0)
            .unwrap_or_default();
        let parent_name = world
            .get::<crate::components::BandName>(parent)
            .map(|name| name.0.clone())
            .unwrap_or_default();
        let child_name = world
            .get::<crate::components::BandName>(child_entity)
            .map(|name| name.0.clone())
            .unwrap_or_default();
        if let Some(mut ledger) = world.get_resource_mut::<crate::connections::ConnectionLedger>() {
            // Both halves are one people, so each remembers the other under the parent's faction.
            ledger.insert_full_tie(
                crate::connections::ConnectionKey::new(parent_band, band),
                &crate::connections::Sighting::new(site, turn, child_name, child_faction),
                turn,
            );
            ledger.insert_full_tie(
                crate::connections::ConnectionKey::new(band, parent_band),
                &crate::connections::Sighting::new(site, turn, parent_name, child_faction),
                turn,
            );
        }
        if let Some(mut hearts) = world.get_resource_mut::<super::HeartLedger>() {
            hearts.inherit(band, parent_band);
        }
    }
    let parent_carry_after = world
        .get::<PopulationCohort>(parent)
        .map(|cohort| crate::carry::band_carry_capacity(cohort, carry_cfg))
        .unwrap_or_else(scalar_zero);
    let partitioned_a_grant = open_splinter_loadout_window(
        world,
        parent,
        band,
        SplinterCarry {
            carry_cap,
            parent_carry_after,
            dowry: parent_band.map(|parent| SplitDowry {
                parent,
                food_share,
                fodder_share,
                food_taken: scalar_zero(),
                fodder_taken: scalar_zero(),
            }),
        },
        SplinterTake {
            kits: default_kits,
            materials: default_materials,
            items: taken_items,
            material_amounts: taken_materials,
        },
    );
    if partitioned_a_grant {
        // ⛔ **THE SPLINTER HOLDS ITS DEFAULT FROM THE MOMENT IT EXISTS** — minted against its own
        // carry, through the same accepted-order path a player's own commit takes. A default the
        // player has to press a button to keep is a default that is lost the moment they do not.
        // Its food crosses with it, off the parent's larder.
        let minted = parent_band
            .and_then(|parent_band| {
                outfit_grant_splinter(
                    world,
                    child_faction,
                    band,
                    parent_band,
                    SplinterHands {
                        asked,
                        parent_hands_before: parent_workers,
                    },
                )
            })
            .unwrap_or_default();
        // ⛔ **A GRANT SPLIT PAYS ONCE: what the splinter minted comes OUT of the parent's standing
        // allocation**, so the pair holds exactly the parent's outfit — the same outcome the take
        // arm reaches by moving goods. The parent is then re-materialized from what remains and,
        // only if that is still over the smaller carry its larder leaves, re-fitted.
        if let Some(parent_band) = world.get::<BandId>(parent).copied() {
            rebalance_partitioned_grant(world, child_faction, parent_band, &minted);
        }
    } else {
        // **The take arm's food fills the room its default take left.**
        crate::starting_loadout::resolve_split_food(world, band, moved_goods);
    }
    debug_assert!(world.get::<PopulationCohort>(child_entity).is_some());
    let provisions = world
        .get::<PopulationCohort>(child_entity)
        .map(|cohort| cohort.stores.get(crate::components::FOOD))
        .unwrap_or_else(scalar_zero);
    // **THE PAIR LINKS NOW**, not at the turn's link pass: the full tie written above and the shared
    // hex hold a link by the turn's own rule, and the capture after the command publishes it, so
    // the parent is in reach of its splinter before End Turn.
    crate::supply::rebuild_supply_links(world);

    Ok(SplitBand {
        band,
        at: site,
        workers: asked,
        share: share.to_f32(),
        provisions,
    })
}

/// **The whole units a proportional share of `held` comes to** — `floor(held × asked ÷ workers)`,
/// for a `held` that is already a whole count.
///
/// Computed from the **ratio** rather than from the already-rounded `share`, and that is not a
/// micro-optimisation: `share` is a fixed-point quotient, so a third stores as `0.333333` and
/// `0.333333 × 3` floors to **0** — the third of three spears the player asked for, gone.
fn whole_share(held: u32, asked: u32, workers: Scalar) -> u32 {
    whole_share_of(Scalar::from_u32(held), asked, workers)
}

/// **The `Scalar`-valued sibling of [`whole_share`]** — `floor(held × asked ÷ workers)` for a `held`
/// the parent stores in fixed point (a material total).
///
/// # ⛔ THE DIVISION IS THE WHOLE POINT — IT NEVER GOES THROUGH FLOATING POINT
///
/// This is the one site the quantised division is done, and it is done in **exact integers**: both
/// operands are fixed point at the same `SCALE`, so the scale cancels and `held.raw() × asked ÷
/// workers.raw()` *is* the quotient, floored, with no rounding step to lose. Every f32 hop on the
/// way defeats it in one of two directions, and both have shipped as bugs:
///
/// - a non-dyadic count rounds **up** — `held = 101, asked = 1, workers = 10.1` answered **9**
///   instead of 10, and the `min(held)` clamp cannot see a quotient that is too *small*;
/// - a caller that multiplies by the already-rounded `share` floors an exact quotient one short —
///   15 workers splitting 5 off 30 units gives `share = 0.333333`, `30 × 0.333333 = 9.99999`,
///   floor **9** where the manifest owes 10.
///
/// So callers pass the **ratio** (`asked`, `workers`), never a share, and `i128` carries the product
/// because a whole-unit `held` scaled by `SCALE` and multiplied by `asked` overflows `i64`.
///
/// A zero worker count divides nothing: the caller has already refused that split, and answering `0`
/// here keeps the helper total.
fn whole_share_of(held: Scalar, asked: u32, workers: Scalar) -> u32 {
    let (held, workers) = (held.raw(), workers.raw());
    if held <= 0 || asked == 0 || workers <= 0 {
        return 0;
    }
    let quotient = i128::from(held) * i128::from(asked) / i128::from(workers);
    // A share cannot exceed the whole: `asked > workers` is refused upstream, but the clamp keeps
    // the helper total rather than trusting that.
    let whole_held = i128::from(held) / i128::from(Scalar::SCALE);
    quotient.clamp(0, whole_held) as u32
}

/// **What the splinter walked out carrying, and what that leaves for goods** — the two numbers the
/// window's carry cap is struck from.
struct SplinterCarry {
    /// `carry_capacity(asked)` — the splinter's whole carry, on both arms.
    carry_cap: Scalar,
    /// The parent's own carry after the split, [`crate::carry::band_carry_capacity`] — what a
    /// granting parent that is itself a splinter has its struck carry recomputed to. A parent with a
    /// fixed larder reads its carry live instead.
    parent_carry_after: Scalar,
    /// The splinter's food share, recorded on its window so every order can re-resolve the food.
    dowry: Option<SplitDowry>,
}

/// **Open the splinter's own outfitting window** (`crate::starting_loadout`).
///
/// Every band gets one, and what bounds it is a fact about the **parent's** state rather than about
/// the turn:
///
/// | the parent's window | the splinter's window |
/// |---|---|
/// | still holds an unspent **grant** (turn one) | a grant of its own: its whole carry, `carry_capacity(asked)`, with its food filling what its minted goods leave. The parent's grant is **recomputed** to its own carry after the split ([`crate::carry::band_carry_capacity`]) less its fixed larder — carry is linear in workers, so the two carries add up to the parent's before the split. Nothing is moved off the parent but the splinter's food; the splinter **mints its default** the moment the window exists — its proportional share of the parent's kits in the parent's mix, its full food share, then materials ([`outfit_grant_splinter`]) — and [`rebalance_partitioned_grant`] re-fits the parent to what it is left. |
/// | holds no grant (every later turn) | a **take** on the parent: the cap is what the parent can supply **and** the splinter's whole carry (`carry_capacity(asked)`), and the kit allocation just moved — its proportional share of the kits the parent holds, in their mix, then food, then materials ([`crate::starting_loadout::split_default_outfit`]) — is the window's **accepted allocation**, so the card opens on it. Its picks MOVE. |
///
/// Nothing here is a literal: every cap is a number the split itself just resolved.
///
/// Returns **whether it partitioned a grant**, which is what the caller needs to know to run the
/// re-fit — the budgets have moved by then, so *"did the parent grant"* is no longer answerable.
fn open_splinter_loadout_window(
    world: &mut World,
    parent: Entity,
    band: BandId,
    carry: SplinterCarry,
    take: SplinterTake,
) -> bool {
    let Some(parent_band) = world.get::<BandId>(parent).copied() else {
        return false;
    };
    let Some(mut loadout) = world.get_resource_mut::<StartingLoadout>() else {
        return false;
    };
    let parent_grants = loadout
        .window(parent_band)
        .is_some_and(|window| window.grants());
    let (supply, kits, materials) = match parent_grants {
        true => {
            // **Each band's grant is its own carry, recomputed — not a slice of the parent's.** The
            // parent keeps what its remaining workers carry; the splinter gets `carry_capacity(asked)`.
            // Carry is linear in workers, so the two add up to the parent's carry before the split
            // and no load unit is minted twice or lost.
            // A parent whose larder is fixed reads its own carry live; a parent that is itself a
            // splinter keeps a struck carry, recomputed to what its remaining workers carry.
            if let Some(window) = loadout.window_mut(parent_band) {
                let carry_budget = window.dowry.is_some().then_some(carry.parent_carry_after);
                window.supply = LoadoutSupply::Grant { carry_budget };
            }
            // **The rows open empty and are filled by an APPLY, not by an assignment** — the
            // caller runs [`outfit_grant_splinter`] as soon as the
            // window exists, which materializes the default on the band and sets these rows as a
            // consequence. Writing them here would publish an outfit the band does not hold, and a
            // card the player never commits would lose it.
            (
                LoadoutSupply::Grant {
                    carry_budget: Some(carry.carry_cap),
                },
                Vec::new(),
                Vec::new(),
            )
        }
        false => (
            LoadoutSupply::Parent {
                parent: parent_band,
                items: take.items,
                materials: take.material_amounts,
                carry_budget: carry.carry_cap,
            },
            take.kits,
            take.materials,
        ),
    };
    // ⛔ **THE WINDOW OPENS AT THE ALLOCATION, NOT AT ZERO.** The rows are the accepted allocation
    // this band's card draws itself from, and they were empty on a splinter for the whole first cut
    // of this arc: the card showed nothing while the band held its dowry, so an untouched
    // *"Set out"* re-sent an empty order — which is a **real** order (*take nothing*, the same as it
    // is on a grant) and handed the lot back. The card is no longer empty when the take is not, and
    // an empty tail keeps its meaning.
    let partitioned_a_grant = matches!(supply, LoadoutSupply::Grant { .. });
    let mut window = LoadoutWindow::opened(supply);
    window.kits = kits;
    window.materials = materials;
    window.dowry = carry.dowry;
    loadout.open(band, window);
    partitioned_a_grant
}

/// **The workers a split sends and the parent's whole hands before it** — what a splinter's kit
/// target is struck from.
#[derive(Debug, Clone, Copy)]
struct SplinterHands {
    asked: u32,
    parent_hands_before: u32,
}

/// **How many kits a splinter's default carries — always its proportional share**:
/// `floor(source kits × asked ÷ the parent's WHOLE working hands)`, on the ratio in exact integers
/// ([`whole_share`]). The denominator is whole hands ([`available_workers`](crate::components::available_workers)), not the fractional
/// working value: a parent with a kit per hand (17 on 17, splitting 6) gives exactly 6, where 17.85
/// would floor to 5. A parent short of kits (12 on 17) gives 4 and keeps 8; a parent with spares
/// (20 on 17) gives 7 — the spares are shared too, so there is no cap at `asked`.
fn splinter_kit_target(source_kits: &BTreeMap<String, u32>, asked: u32, parent_hands: u32) -> u32 {
    let kits: u32 = source_kits.values().sum();
    whole_share(kits, asked, Scalar::from_u32(parent_hands))
}

/// **Outfit a grant splinter from its parent's standing allocation** — its proportional share of
/// the parent's kits in the parent's mix ([`splinter_kit_target`]), its full food share, and
/// materials in what is left
/// ([`crate::starting_loadout::split_default_outfit`]). Minted through
/// [`crate::starting_loadout::apply_starting_loadout`], the path a player's own commit takes, which
/// also loads its food. A refusal is structurally impossible — the outfit fits its carry by
/// construction and its ids came from the parent's accepted order — so one is logged rather than
/// handled.
fn outfit_grant_splinter(
    world: &mut World,
    faction: FactionId,
    band: BandId,
    parent_band: BandId,
    hands: SplinterHands,
) -> Option<MintedRows> {
    let loadout = world.get_resource::<StartingLoadout>()?;
    let (Some(parent_window), Some(window)) = (loadout.window(parent_band), loadout.window(band))
    else {
        return None;
    };
    let source_kits: BTreeMap<String, u32> = parent_window
        .kits
        .iter()
        .map(|row| (row.kit_id.clone(), row.count))
        .collect();
    let source_materials: BTreeMap<String, u32> = parent_window
        .materials
        .iter()
        .map(|row| (row.material_id.clone(), row.units))
        .collect();
    let carry = window.supply.struck_carry()?;
    let pack = crate::starting_loadout::faction_carry(world, faction);
    let food = window
        .dowry
        .as_ref()
        .map_or_else(scalar_zero, |dowry| dowry.share_mass(&pack));
    let equipment = world
        .get_resource::<EquipmentConfigHandle>()
        .map(|handle| handle.get())
        .unwrap_or_else(EquipmentConfig::builtin);
    let materials_cfg = world
        .get_resource::<crate::materials_config::MaterialsConfigHandle>()
        .map(|handle| handle.get())
        .unwrap_or_else(crate::materials_config::MaterialsConfig::builtin);
    // The splinter's goods are its opening allowance, not its carry: game start is not a carry.
    let goods_cap = crate::starting_loadout::opening_goods_allowance(carry, &pack);
    let fitted = crate::starting_loadout::split_default_outfit_within(
        &source_kits,
        &source_materials,
        splinter_kit_target(&source_kits, hands.asked, hands.parent_hands_before),
        food,
        carry,
        goods_cap,
        &equipment,
        &pack,
        &materials_cfg,
    );
    let minted = MintedRows {
        kits: fitted.kits.iter().cloned().collect(),
        materials: fitted.materials.iter().cloned().collect(),
    };
    let kits = crate::starting_loadout::kit_rows_from(fitted.kits);
    let materials = crate::starting_loadout::material_rows_from(fitted.materials);
    if let Err(reason) =
        crate::starting_loadout::apply_starting_loadout(world, faction, band, &kits, &materials)
    {
        warn!(
            target: "shadow_scale::campaign",
            band = band.0,
            %reason,
            "starting_loadout.split_default.refused=a split default must always fit"
        );
        return None;
    }
    Some(minted)
}

/// **What a grant splinter minted out of its parent's allocation** — the rows the parent's
/// standing allocation gives up so the pair holds exactly the parent's outfit.
#[derive(Debug, Clone, Default)]
struct MintedRows {
    kits: BTreeMap<String, u32>,
    materials: BTreeMap<String, u32>,
}

/// `rows − taken`, row by row, saturating at zero; rows that reach zero are dropped.
fn rows_less(rows: &BTreeMap<String, u32>, taken: &BTreeMap<String, u32>) -> BTreeMap<String, u32> {
    rows.iter()
        .map(|(id, count)| {
            (
                id.clone(),
                count.saturating_sub(taken.get(id).copied().unwrap_or(0)),
            )
        })
        .filter(|(_, count)| *count > 0)
        .collect()
}

/// **Settle the parent of a grant split: give up what the splinter minted, then fit what remains.**
///
/// # ⛔ A GRANT SPLIT PAYS ONCE — THE PAIR HOLDS EXACTLY THE PARENT'S OUTFIT
///
/// The splinter **mints** its default ([`outfit_grant_splinter`]) out of the parent's standing
/// allocation, and exactly those rows (`minted`) leave the parent's allocation here. Nothing
/// physical moves on a grant, but the pair ends holding the parent's outfit and no more — the same
/// outcome the take arm reaches by moving goods. Minting the splinter's share on top of a parent that
/// kept everything would have the pair hold more kits than the parent ever chose.
///
/// # ⛔ THE METER MUST NEVER BE ABLE TO READ NEGATIVE
///
/// A grant split also reduces the parent's carry, and its fixed larder still counts against it, so
/// what remains may still sit over the smaller allowance. Only then is it cut by
/// [`crate::starting_loadout::fit_to_carry`] — materials first, then kits. Either way the parent is
/// **re-materialized** from the result, so its ledger, its store and its meter state one thing.
///
/// **A parent that gave up nothing and still fits is left untouched.** That is not merely an
/// optimisation: re-materializing rebuilds a ledger from **empty** (an apply is a replacement), so
/// running it on a parent with no standing allocation would destroy gear that never came from one.
///
/// It re-materializes through **`apply_starting_loadout`**, the same path a player's own commit
/// takes, so there is one materialization rule and the refusals it enforces are the ones that apply
/// here too. A refusal is structurally impossible — a fitted allocation fits by construction and its
/// ids came from an order that was already accepted — so one is logged rather than handled.
fn rebalance_partitioned_grant(
    world: &mut World,
    faction: FactionId,
    parent_band: BandId,
    minted: &MintedRows,
) {
    let Some(loadout) = world.get_resource::<StartingLoadout>() else {
        return;
    };
    let Some(parent_window) = loadout.window(parent_band) else {
        return;
    };
    let standing_kits: BTreeMap<String, u32> = parent_window
        .kits
        .iter()
        .map(|row| (row.kit_id.clone(), row.count))
        .collect();
    let standing_materials: BTreeMap<String, u32> = parent_window
        .materials
        .iter()
        .map(|row| (row.material_id.clone(), row.units))
        .collect();
    // What the splinter minted leaves the parent's allocation — the grant pays once.
    let parent_kits = rows_less(&standing_kits, &minted.kits);
    let parent_materials = rows_less(&standing_materials, &minted.materials);
    let gave_up = parent_kits != standing_kits || parent_materials != standing_materials;
    let parent_window = parent_window.clone();
    let equipment = world
        .get_resource::<EquipmentConfigHandle>()
        .map(|handle| handle.get())
        .unwrap_or_else(EquipmentConfig::builtin);
    let pack = crate::starting_loadout::faction_carry(world, faction);
    let materials_cfg = world
        .get_resource::<crate::materials_config::MaterialsConfigHandle>()
        .map(|handle| handle.get())
        .unwrap_or_else(crate::materials_config::MaterialsConfig::builtin);
    let Some(parent_entity) = world
        .query::<(Entity, &BandId)>()
        .iter(world)
        .find(|(_, band)| **band == parent_band)
        .map(|(entity, _)| entity)
    else {
        return;
    };
    let Some(parent_budget) = crate::starting_loadout::window_people(world, parent_entity, &pack)
        .map(|people| parent_window.goods_allowance(&people, &pack))
    else {
        return;
    };

    let standing = crate::starting_loadout::allocation_load(
        &equipment,
        &pack,
        &materials_cfg,
        &parent_kits,
        &parent_materials,
    );
    if standing <= parent_budget && !gave_up {
        // Still inside its reduced carry — but a parent that is itself a splinter has less room for
        // food now, so its own food is re-resolved against the goods it keeps.
        let goods = crate::starting_loadout::allocation_load(
            &equipment,
            &pack,
            &materials_cfg,
            &parent_kits,
            &parent_materials,
        );
        crate::starting_loadout::resolve_split_food(world, parent_band, goods);
        return;
    }
    // **What remains is re-materialized; over its allowance it is also cut to fit** — materials
    // first, then kits ([`crate::starting_loadout::fit_to_carry`], which keeps an allocation that
    // fits whole). Its larder is already out of `parent_budget`.
    let fitted = crate::starting_loadout::fit_to_carry(
        &parent_kits,
        &parent_materials,
        parent_budget,
        &equipment,
        &pack,
        &materials_cfg,
    );

    let kits: Vec<KitAllocation> = crate::starting_loadout::kit_rows_from(fitted.kits);
    let materials: Vec<MaterialAllocation> =
        crate::starting_loadout::material_rows_from(fitted.materials);
    if let Err(reason) = crate::starting_loadout::apply_starting_loadout(
        world,
        faction,
        parent_band,
        &kits,
        &materials,
    ) {
        warn!(
            target: "shadow_scale::campaign",
            band = parent_band.0,
            %reason,
            "starting_loadout.grant_partition.refused=a fitted allocation must always fit"
        );
    }
}

/// **The dowry a split hands its splinter, in both denominations at once.**
///
/// The `kits` / `materials` halves are what the window PUBLISHES — the accepted allocation the
/// player's card opens on and re-sends unchanged; `items` / `material_amounts` are what actually
/// crossed, which is the bookkeeping a later revision is priced against. They are two readings of one
/// move (`items == expand_kits(kits)` by construction), carried together so no call site can pass one
/// without the other.
struct SplinterTake {
    kits: Vec<KitAllocation>,
    materials: Vec<MaterialAllocation>,
    items: BTreeMap<String, u32>,
    material_amounts: BTreeMap<String, Scalar>,
}

/// **What the parent holds, DENOMINATED IN KITS** — the source a take splinter's default is drawn
/// from (its proportional share, in this mix, [`crate::starting_loadout::split_default_outfit`]).
///
/// # Why kits and not items
///
/// The picker is kit-denominated by design: a player composes kits, never bare items. So a default
/// take expressed per item is one the card **cannot show and cannot adjust** — which is exactly what
/// shipped, and what made an untouched *"Set out"* forfeit the whole dowry.
///
/// # ⛔ A BENCH TOOL DOES NOT WALK OUT, AND THAT FALLS OUT OF THE DENOMINATION
///
/// `bone_awl`, `loom` and `tanning_frame` are the only three items no kit `uses`
/// ([`EquipmentConfig::item_is_kit_carried`]), and they are the knowledge-gated bench tools. Because
/// the take is composed of kits they can never appear in one — **shop equipment stays with the
/// workshop that built it**, rather than moving invisibly with a band that cannot see it on the card,
/// adjust it, or choose to keep it.
///
/// # The fullest kits are composed first
///
/// Items are shared between kits (`sled` is in `big_game`, `trapping`, `sledding` and the cutting
/// kits), so the ledger has more than one reading as kits. **Kits are composed in tiers by how many
/// items they use, the fullest first**, and a smaller kit takes only what the fuller ones left: a
/// band holding four spears, four traps and eight sleds holds 4 `big_game` and 4 `trapping`, not two
/// of each and four lone sleds. Read all at once, the one-item `sledding` kit competed for the sleds
/// the two-item kits were built around and the splinter walked off with a sled as a "kit".
///
/// Within a tier, two clamps, because the tier's kits can still share an item:
///
/// 1. **The kit's own ceiling** — the complete kits' worth of it the remaining items afford.
/// 2. **The shared-item clamp** — where the tier's combined demand for an item exceeds what remains,
///    every kit that uses it is scaled by `remaining ÷ demand` and floored.
///
/// Proportional rather than first-come, on [`crate::starting_loadout::fit_to_carry`]'s stated
/// reasoning: the roster has no author's order to consume in, so "declaration order" would really be
/// *id* order and make `big_game` beat `trapping` because `b` sorts first — an arbitrary winner
/// dressed as a rule.
fn parent_kit_holdings(
    equipment: &EquipmentConfig,
    parent: Option<&BandEquipment>,
) -> BTreeMap<String, u32> {
    let Some(parent) = parent else {
        return BTreeMap::new();
    };
    let carried: Vec<&crate::equipment_config::KitDefinition> = equipment
        .kits()
        .iter()
        .filter(|kit| !kit.uses.is_empty())
        .collect();
    let mut remaining: BTreeMap<&str, u32> = BTreeMap::new();
    for kit in &carried {
        for item in &kit.uses {
            remaining
                .entry(item.as_str())
                .or_insert_with(|| parent.count_of(item));
        }
    }
    let mut sizes: Vec<usize> = carried.iter().map(|kit| kit.uses.len()).collect();
    sizes.sort_unstable_by(|a, b| b.cmp(a));
    sizes.dedup();
    let mut holdings: BTreeMap<String, u32> = BTreeMap::new();
    for size in sizes {
        let tier: Vec<&crate::equipment_config::KitDefinition> = carried
            .iter()
            .copied()
            .filter(|kit| kit.uses.len() == size)
            .collect();
        // 1. Each kit's own ceiling: the complete kits' worth the remaining items afford.
        let wanted: BTreeMap<&str, u32> = tier
            .iter()
            .map(|kit| {
                let ceiling = kit
                    .uses
                    .iter()
                    .map(|item| remaining.get(item.as_str()).copied().unwrap_or(0))
                    .min()
                    .unwrap_or(0);
                (kit.id.as_str(), ceiling)
            })
            .collect();
        // 2. The shared-item clamp: an item two kits of the tier both want is scaled proportionally.
        let mut demand: BTreeMap<&str, u32> = BTreeMap::new();
        for kit in &tier {
            let count = wanted.get(kit.id.as_str()).copied().unwrap_or(0);
            for item in &kit.uses {
                *demand.entry(item.as_str()).or_default() += count;
            }
        }
        let composed: Vec<(&crate::equipment_config::KitDefinition, u32)> = tier
            .iter()
            .filter_map(|kit| {
                let count = wanted.get(kit.id.as_str()).copied().unwrap_or(0);
                let scale = kit
                    .uses
                    .iter()
                    .filter_map(|item| {
                        let wants = demand.get(item.as_str()).copied().unwrap_or(0);
                        let has = remaining.get(item.as_str()).copied().unwrap_or(0);
                        (wants > has).then(|| f64::from(has) / f64::from(wants))
                    })
                    .fold(1.0_f64, f64::min);
                let scaled = (f64::from(count) * scale).floor().max(0.0) as u32;
                (scaled > 0).then_some((*kit, scaled))
            })
            .collect();
        for (kit, count) in composed {
            for item in &kit.uses {
                if let Some(left) = remaining.get_mut(item.as_str()) {
                    *left -= count;
                }
            }
            *holdings.entry(kit.id.clone()).or_default() += count;
        }
    }
    holdings
}

/// **What the parent holds of each material, in WHOLE UNITS** — the material source a take
/// splinter's default draws from, and its cap.
///
/// **Floored to whole units** for the same reason the kits are denominated in kits: the card states
/// `units:u32`, so a fractional take is one it cannot show and re-sending what it showed would hand
/// the remainder back. The floor is taken in exact fixed point ([`whole_share_of`] at a ratio of
/// one), never through `f32`, which would round a non-dyadic total up past the unit it owns.
fn parent_material_holdings(parent: Option<&LocalStore>) -> BTreeMap<String, u32> {
    let Some(parent) = parent else {
        return BTreeMap::new();
    };
    parent
        .materials()
        .filter_map(|(material, _)| {
            let units = whole_share_of(parent.material_total(material), 1, Scalar::one());
            (units > 0).then(|| (material.to_string(), units))
        })
        .collect()
}

#[cfg(test)]
mod fission_tests {
    use super::*;

    /// ⛔ **THE SHARE IS DIVIDED IN EXACT INTEGERS, IN BOTH DIRECTIONS IT CAN GO WRONG.**
    ///
    /// `held = 101, asked = 1, workers = 10.1` is the round-up case: `10.1` has no exact `f32`, so
    /// the old division answered **9** for a tenth of 101, and `min(held)` cannot catch a quotient
    /// that is too *small*. `held = 30, asked = 5, workers = 15` is the round-down twin — a third of
    /// thirty is exactly 10, which any hop through the rounded `share` (`0.333333`) floors to 9.
    #[test]
    fn whole_share_divides_exactly_rather_than_through_floating_point() {
        assert_eq!(whole_share(101, 1, Scalar::from_f32(10.1)), 10);
        assert_eq!(whole_share(30, 5, Scalar::from_i64(15)), 10);
        assert_eq!(
            whole_share_of(Scalar::from_i64(101), 1, Scalar::from_f32(10.1)),
            10
        );
    }

    /// The helper stays **total**: nothing to divide, nobody to divide among, and a share that would
    /// exceed the whole all answer without panicking.
    #[test]
    fn whole_share_is_total_at_its_edges() {
        assert_eq!(whole_share(0, 4, Scalar::from_i64(8)), 0);
        assert_eq!(whole_share(9, 0, Scalar::from_i64(8)), 0);
        assert_eq!(whole_share(9, 4, Scalar::zero()), 0);
        assert_eq!(whole_share(9, 40, Scalar::from_i64(8)), 9);
        assert_eq!(
            whole_share_of(Scalar::from_f32(2.5), 4, Scalar::from_i64(2)),
            2
        );
    }
}
