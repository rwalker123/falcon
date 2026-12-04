//! ⛔ **WHAT ONE ROW'S CREW CLAIMS OF THE BAND'S TAKE GEAR** (`docs/plan_site_crews.md` §2.3).
//!
//! A take kit is carried by the **take hands** — the crew less the hands its keeping takes — and a
//! row claims a kit only for the take hands that would take something with it. The claim is
//! **planned as if equipped**, exactly as the keeping claim is: the take hands that reach what the
//! site yields at the row's floor at one fully equipped hand's rate. A hand past that point claims
//! nothing and works bare.
//!
//! # One function of state, read by everyone
//!
//! The turn settles its take gear on these claims **before** any take runs, and every surface that
//! prices a crew between turns — the capture, the assign-time seed, the compose-sheet query, the
//! crew curves, the caravan pricing, the extraction quote — strikes the same claims through the same
//! functions. Between turns the source is read **regrow-first** ([`ProjectionStart`]), so a quote
//! and the next turn's settlement read one stock.
//!
//! The site's room per equipped hand is each web's own function
//! ([`crate::forage::forage_useful_take_hands`], [`crate::fauna::hunt_useful_take_hands`],
//! [`crate::extraction::deposit_useful_take_hands`]); the planned keep hands are the prospective
//! keeping split every quote already strikes ([`crate::systems::prospective_keep_hands`] through each
//! web's seam) — a plan, never the settlement it plans for.

use std::borrow::Cow;

use bevy::prelude::World;
use glam::UVec2;

use crate::combat::CombatStats;
use crate::combat_config::CombatConfig;
use crate::components::{
    BandEquipment, BuildSource, LaborAllocation, LaborAssignment, LaborTarget, Tile,
};
use crate::equipment_config::{EquipmentConfig, KitChoice, Quarry, NO_CLAIMING_HANDS};
use crate::extraction::{DepositRegistry, DepositSource};
use crate::extraction_config::ExtractionConfig;
use crate::fauna::{Herd, HerdRegistry, ProjectionStart};
use crate::fauna_config::FaunaConfig;
use crate::flora_config::FloraConfig;
use crate::forage::{ForagePatch, ForageRegistry};
use crate::intensification::LadderConfig;
use crate::labor_config::LaborConfig;
use crate::ladder_ids::RungId;
use crate::materials_config::MaterialsConfig;

/// **A ROLE'S WHOLE CREW CARRIES ITS KIT** — a scout's or a warrior's gear is used by every hand
/// on the role, so no room caps the claim.
const EVERY_HAND_USES_IT: f32 = f32::INFINITY;

/// **NOBODY IS ON THE ROW** — the crew below which a staffing stamp claims nothing.
const NO_STAFFED_CREW: u32 = 0;

/// **WHAT THE CLAIM IS STRUCK FROM** — the world's sources and the tables their rates come from,
/// borrowed once by each surface that settles a band's take gear.
pub struct ClaimSources<'a> {
    pub forage: &'a ForageRegistry,
    pub herds: &'a HerdRegistry,
    pub deposits: &'a DepositRegistry,
    /// **The ground under a tile**, `None` off the map — a patch's basket and a working's capacity.
    pub ground_of: &'a dyn Fn(UVec2) -> Option<Tile>,
    /// **The tile's gathering season** — its food module's `seasonal_weight`, or
    /// [`crate::forage::NO_FORAGE_SEASON`].
    pub season_of: &'a dyn Fn(UVec2) -> f32,
    pub map_seed: u64,
    pub labor: &'a LaborConfig,
    pub flora: &'a FloraConfig,
    pub fauna: &'a FaunaConfig,
    pub equipment: &'a EquipmentConfig,
    pub extraction: &'a ExtractionConfig,
    pub ladder: &'a LadderConfig,
    pub materials: &'a MaterialsConfig,
    pub combat: &'a CombatConfig,
    /// The `person` roster row — what a hunter is before any gear.
    pub person: CombatStats,
    /// **Whether the band's people know `drives`** (#799) — the hunt arm resolves its party with it,
    /// so a claim is struck at the reach the turn's take will have.
    pub drives_known: bool,
    /// **When the surface reads the source** — inside the turn after its regrowth, or between turns
    /// before the next one.
    pub start: ProjectionStart,
}

impl ClaimSources<'_> {
    /// The patch as the next take will find it.
    pub(crate) fn patch(&self, tile: UVec2) -> Option<Cow<'_, ForagePatch>> {
        let patch = self.forage.patch(tile)?;
        Some(match self.start {
            ProjectionStart::AfterRegrowth => Cow::Borrowed(patch),
            ProjectionStart::BeforeRegrowth => {
                Cow::Owned(crate::forage::next_turns_stand(patch, &self.labor.forage))
            }
        })
    }

    /// The herd as the next take will find it.
    pub(crate) fn herd(&self, id: &str) -> Option<Cow<'_, Herd>> {
        let herd = self.herds.find(id)?;
        Some(match self.start {
            ProjectionStart::AfterRegrowth => Cow::Borrowed(herd),
            ProjectionStart::BeforeRegrowth => {
                Cow::Owned(crate::fauna::next_turns_quarry(herd, self.fauna))
            }
        })
    }

    /// The working and its ground as the next take will find them — the live working, or the one
    /// a crew put on fresh ground would open ([`crate::extraction::projected_working`]).
    pub(crate) fn working(&self, tile: UVec2, material: &str) -> Option<(DepositSource, Tile)> {
        let ground = (self.ground_of)(tile)?;
        let mut working = crate::extraction::projected_working(
            self.deposits,
            tile,
            material,
            &ground,
            self.extraction,
            self.ladder,
        )?;
        if self.start == ProjectionStart::BeforeRegrowth {
            crate::extraction::renew_deposit(&mut working, &ground, self.extraction, self.ladder);
        }
        Some((working, ground))
    }
}

/// **[`ClaimSources`] OFF A WHOLE WORLD, BETWEEN TURNS** — the shape the assign-time seed and the
/// compose-sheet query hold. Read regrow-first, as every between-turns quote is.
///
/// A world missing a registry or a config — a hand-built fixture — reads it as empty or as the
/// shipped table, the reading every surface already gives such a world: no source to claim, and the
/// shipped dials.
pub fn with_world_sources<R>(
    world: &World,
    faction: crate::orders::FactionId,
    read: impl FnOnce(&ClaimSources<'_>) -> R,
) -> R {
    fn config<H: bevy::prelude::Resource, T>(
        world: &World,
        get: impl Fn(&H) -> std::sync::Arc<T>,
        builtin: impl Fn() -> std::sync::Arc<T>,
    ) -> std::sync::Arc<T> {
        world.get_resource::<H>().map_or_else(builtin, get)
    }
    let tiles = world.get_resource::<crate::resources::TileRegistry>();
    let ground_of = |pos: UVec2| {
        tiles?
            .index(pos.x, pos.y)
            .and_then(|entity| world.get::<Tile>(entity))
            .cloned()
    };
    let labor = config(world, crate::LaborConfigHandle::get, LaborConfig::builtin);
    let ladder_for_season = config(
        world,
        crate::LadderConfigHandle::get,
        crate::intensification::LadderConfig::builtin,
    );
    // Gathering is site-bound: a wild patch on ground the wild rung refuses has no gather season
    // (`forage::gather_season`), exactly as the labor arm reads it.
    let season_of = |pos: UVec2| {
        let entity = tiles.and_then(|tiles| tiles.index(pos.x, pos.y));
        let season = entity
            .and_then(|entity| world.get::<crate::food::FoodModuleTag>(entity))
            .map_or(crate::forage::NO_FORAGE_SEASON, |module| {
                module.seasonal_weight.max(crate::forage::NO_FORAGE_SEASON)
            });
        let refused = entity
            .and_then(|entity| world.get::<Tile>(entity))
            .is_some_and(|ground| {
                crate::forage::wild_ground_refuses_gathering(
                    &ladder_for_season,
                    &labor.forage,
                    ground,
                    world
                        .get_resource::<crate::FoodSiteRegistry>()
                        .is_some_and(|sites| sites.is_site(pos)),
                )
            });
        crate::forage::gather_season(
            season,
            world
                .get_resource::<crate::forage::ForageRegistry>()
                .and_then(|registry| registry.patch(pos)),
            refused,
        )
    };
    let flora = config(world, crate::FloraConfigHandle::get, FloraConfig::builtin);
    let fauna = config(world, crate::FaunaConfigHandle::get, FaunaConfig::builtin);
    let equipment = config(
        world,
        crate::EquipmentConfigHandle::get,
        EquipmentConfig::builtin,
    );
    let extraction = config(
        world,
        crate::ExtractionConfigHandle::get,
        ExtractionConfig::builtin,
    );
    let ladder = config(world, crate::LadderConfigHandle::get, LadderConfig::builtin);
    let materials = config(
        world,
        crate::MaterialsConfigHandle::get,
        MaterialsConfig::builtin,
    );
    let combat = config(world, crate::CombatConfigHandle::get, CombatConfig::builtin);
    let person = config(
        world,
        crate::CreaturesConfigHandle::get,
        crate::creatures_config::CreaturesConfig::builtin,
    )
    .person();
    let no_forage = ForageRegistry::default();
    let no_herds = HerdRegistry::default();
    let no_deposits = DepositRegistry::default();
    read(&ClaimSources {
        forage: world.get_resource::<ForageRegistry>().unwrap_or(&no_forage),
        herds: world.get_resource::<HerdRegistry>().unwrap_or(&no_herds),
        deposits: world
            .get_resource::<DepositRegistry>()
            .unwrap_or(&no_deposits),
        ground_of: &ground_of,
        season_of: &season_of,
        map_seed: world
            .get_resource::<crate::SimulationConfig>()
            .map_or(crate::HARNESS_MAP_SEED, |config| config.map_seed),
        labor: &labor,
        flora: &flora,
        fauna: &fauna,
        equipment: &equipment,
        extraction: &extraction,
        ladder: &ladder,
        materials: &materials,
        combat: &combat,
        person,
        drives_known: crate::roaming_skills::world_faction_knows(
            world,
            faction,
            crate::roaming_skills::DRIVES_DISCOVERY_ID,
        ),
        start: ProjectionStart::BeforeRegrowth,
    })
}

/// ⛔ **THE TAKE HANDS THAT WOULD TAKE SOMETHING WITH `kit` ON `target`** — the room the row's floor
/// leaves, over what one fully equipped hand takes of it, through each web's own function. A
/// property of the site and the band's gear, never of the crew, which is what keeps a claim still
/// while the player steps the crew.
///
/// A band-wide role answers every hand; a source no longer on the map answers none.
pub fn useful_take_hands(
    sources: &ClaimSources<'_>,
    band_kit: &BandEquipment,
    target: &LaborTarget,
    kit: &KitChoice,
) -> f32 {
    let equipment = sources.equipment;
    let hand = equipment.one_equipped_hand(kit, band_kit);
    match target {
        LaborTarget::Forage {
            tile,
            floor,
            take_species,
            ..
        } => {
            let Some(patch) = sources.patch(*tile) else {
                return NO_CLAIMING_HANDS;
            };
            let composition: Vec<crate::flora_config::FloraShare> = (sources.ground_of)(*tile)
                .map(|ground| {
                    crate::forage::tile_flora_composition(
                        sources.flora,
                        &sources.labor.forage,
                        &ground,
                        sources.map_seed,
                    )
                    .into_owned()
                })
                .unwrap_or_default();
            crate::forage::forage_useful_take_hands(
                &patch,
                &composition,
                sources.flora,
                &sources.labor.forage,
                take_species,
                *floor,
                hand.weighted_rate(|crew| {
                    equipment.forage_per_worker_biomass_capacity(
                        sources.labor.forage.per_worker_biomass_capacity,
                        crew,
                        band_kit,
                    )
                }),
                (sources.season_of)(*tile),
            )
        }
        LaborTarget::Hunt {
            fauna_id, floor, ..
        } => {
            let Some(herd) = sources.herd(fauna_id) else {
                return NO_CLAIMING_HANDS;
            };
            crate::fauna::hunt_useful_take_hands(
                &herd,
                sources.fauna,
                *floor,
                hand.weighted_rate(|crew| {
                    equipment.hunt_per_worker_biomass_capacity(
                        sources.labor.hunt.per_worker_biomass_capacity,
                        crew,
                        band_kit,
                    )
                }),
                &crate::fauna::PartyResolution {
                    equipment,
                    coverage: &hand,
                    wear: band_kit,
                    intrinsic: sources.person,
                    tuning: sources.combat.tuning(),
                    hunt_injury_damage_per_animal: sources.combat.hunt_injury_damage_per_animal,
                    drives_known: sources.drives_known,
                }
                .party_against(Quarry::Mass(herd.body_mass)),
            )
        }
        LaborTarget::Extract {
            tile,
            material,
            floor,
        } => {
            let Some((working, ground)) = sources.working(*tile, material) else {
                return NO_CLAIMING_HANDS;
            };
            crate::extraction::deposit_useful_take_hands(
                equipment,
                band_kit,
                kit,
                &working,
                &ground,
                sources.extraction,
                sources.ladder,
                crate::extraction::DepositCarry::of(sources.labor, sources.materials, material)
                    .as_ref(),
                *floor,
            )
        }
        _ => EVERY_HAND_USES_IT,
    }
}

/// **THE RUNG THE BAND'S DECLARED BUILD ON `target` DECLARES** — what the keeping seams resolve the
/// verb against, `None` for no entry or a job that raises no rung.
pub fn declared_on(allocation: &LaborAllocation, target: &LaborTarget) -> Option<RungId> {
    let source = BuildSource::of(target)?;
    allocation.build_declaration(&source)?.declared.climb()
}

/// **THE HANDS A CREW OF `crew` ON `target` WOULD SPEND KEEPING IT** — each web's prospective
/// keeping split (`docs/plan_site_crews.md` §2.1), the reading every quote strikes its take hands
/// on. None for a role or a source that keeps nothing.
pub fn planned_keep_hands(
    sources: &ClaimSources<'_>,
    band_kit: &BandEquipment,
    declared: Option<RungId>,
    target: &LaborTarget,
    crew: u32,
) -> f32 {
    match target {
        LaborTarget::Forage { tile, .. } => {
            sources
                .patch(*tile)
                .map_or(crate::fauna::NO_HANDS, |patch| {
                    crate::fauna::crew_keep_hands(
                        crate::forage::patch_crew_keeping(
                            &patch,
                            sources.ladder,
                            &sources.labor.forage,
                            (sources.ground_of)(*tile).map(|ground| {
                                crate::forage::tile_forage_capacity(&sources.labor.forage, &ground)
                            }),
                            declared,
                        ),
                        sources.equipment,
                        band_kit,
                        crew,
                    )
                })
        }
        LaborTarget::Hunt { fauna_id, .. } => {
            sources
                .herd(fauna_id)
                .map_or(crate::fauna::NO_HANDS, |herd| {
                    crate::fauna::crew_keep_hands(
                        crate::fauna::herd_crew_keeping(
                            &herd,
                            sources.fauna,
                            sources.ladder,
                            declared,
                        ),
                        sources.equipment,
                        band_kit,
                        crew,
                    )
                })
        }
        LaborTarget::Extract { tile, material, .. } => {
            match (
                sources.deposits.source(*tile, material),
                (sources.ground_of)(*tile),
            ) {
                (Some(working), Some(ground)) => crate::extraction::crew_keep_hands(
                    sources.equipment,
                    band_kit,
                    working,
                    &ground,
                    sources.extraction,
                    sources.ladder,
                    crew,
                ),
                _ => crate::fauna::NO_HANDS,
            }
        }
        _ => crate::fauna::NO_HANDS,
    }
}

/// **THE TAKE HANDS OF A CREW OF `crew`** — the crew less its keeping, never below none.
pub fn take_hands(crew: f32, keep_hands: f32) -> f32 {
    (crew - keep_hands).max(NO_CLAIMING_HANDS)
}

/// **ONE ROW'S PLANNED SPLIT AT ONE CREW** — the hands its keeping takes and the hands that claim
/// its take kit ([`take_kit_claim`]).
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct CrewClaim {
    /// The planned keep hands ([`planned_keep_hands`]).
    pub keep_hands: f32,
    /// The take hands that would take something with the kit — never the head count.
    pub claim: f32,
}

impl CrewClaim {
    /// The crew's take hands — what its take kit is spread over.
    pub fn take_hands(&self, crew: u32) -> f32 {
        take_hands(crew as f32, self.keep_hands)
    }
}

/// ⛔ **THE PLANNED SPLIT OF A CREW OF `crew` ON `target` CARRYING `kit`** — its planned take hands,
/// and the claim: those take hands capped at the ones that would take something with the kit. The
/// one claim every committed and prospective row is settled on
/// ([`crate::equipment_config::BandItemBudget`]).
pub fn take_kit_claim(
    sources: &ClaimSources<'_>,
    band_kit: &BandEquipment,
    declared: Option<RungId>,
    target: &LaborTarget,
    kit: &KitChoice,
    crew: u32,
) -> CrewClaim {
    let keep_hands = planned_keep_hands(sources, band_kit, declared, target, crew);
    CrewClaim {
        keep_hands,
        claim: take_hands(crew as f32, keep_hands)
            .min(useful_take_hands(sources, band_kit, target, kit)),
    }
}

/// **EVERY ROW'S PLANNED SPLIT**, index-aligned with `allocation.assignments`. A standing pool keeps
/// and claims nothing here: its tools are settled with the keeping.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct RowClaims {
    /// What [`LaborAllocation::item_budget`] and [`LaborAllocation::rows_excluding_source`] settle on.
    pub claims: Vec<f32>,
    /// The planned keep hands each claim was struck less.
    pub keep_hands: Vec<f32>,
    /// **WHAT EACH ROW WOULD ASK FOR if its crew were armed as planned** (#871) - the planned-rule
    /// claim, which for a staffed row is struck at the crew the staffing WANTED
    /// (`StaffedCrew::useful_crew`), not the hands present, and is not what the passes granted
    /// (`claims`).
    /// It is the `required` of a row's published `kitToe`, so the shortfall the staffing left
    /// (`filled < required`) is still stated by item.
    pub asks: Vec<f32>,
}

/// The crew a no-Max row that got nobody asks a kit for: one head's worth ("you need at least one").
const ONE_HEAD_ASKED: u32 = 1;

/// **THE CREW A STAFFED ROW'S KIT ASK IS STRUCK AT** - `None` leaves the ask on the hands present.
/// It mirrors the client's short-crew warning (`HudWorkVocab.crew_shortfall`), so the kit a row
/// is told it lacks is the kit of the crew it was denied:
/// - a row with a Max asks at `min(Max, useful_crew)` (the staffing already caps `useful_crew` at
///   the Max), so a row the pool starved still names its kit;
/// - a row with no Max where an unarmed hand adds nothing (`StaffedCrew::bare_idle`: a quarry bare
///   hands cannot wound) asks at `max(hands present, hold_crew)` - the crew that holds the source at
///   its floor, which the band would field if it had the kit. Bare hands cannot fill the gap, so
///   asking only the hands present would hide the shortage;
/// - a **player** row with no Max that got nobody, where a crew would be useful, asks at one head;
/// - a **chief** row (one the band's order lists) that got nobody asks at one head only when
///   `chief_hand_dealt` - the band had an idle hand the staffing left unused and [`row_claims`]
///   dealt it to this row - and asks nothing otherwise, so a reserve site the chief cannot staff
///   never inflates the kit the band is told it lacks;
/// - any other row asks at the hands present - a no-Max `useful_crew` is the take curve's ceiling,
///   never a crew the band would field.
///
/// Read only while the staffing stamp is current (`total() == workers`), as the grant is.
pub fn wanted_ask_crew(
    assignment: &LaborAssignment,
    hands_present: u32,
    is_chief_row: bool,
    chief_hand_dealt: bool,
) -> Option<u32> {
    if is_chief_row && hands_present == NO_STAFFED_CREW && !chief_hand_dealt {
        return None;
    }
    let staffing = &assignment.staffing;
    if !assignment.target.is_staffed()
        || staffing.total() != assignment.workers
        || staffing.useful_crew == NO_STAFFED_CREW
    {
        return None;
    }
    match assignment.max_workers {
        Some(max) if max > NO_STAFFED_CREW => Some(max.min(staffing.useful_crew)),
        _ if staffing.bare_idle && staffing.hold_crew > NO_STAFFED_CREW => {
            Some(hands_present.max(staffing.hold_crew))
        }
        _ if hands_present == NO_STAFFED_CREW => Some(ONE_HEAD_ASKED),
        _ => None,
    }
}

/// **WHICH UNSTAFFED CHIEF ROWS THE BAND'S IDLE HANDS ARE DEALT TO** - index-aligned with
/// `allocation.assignments`. `idle` is the band's free hands after the staffing (the published
/// `idleWorkers`); they are dealt one per chief row that got nobody, in the staffing's own row order
/// (priority High to Low, ties by row index), so at most `idle` such rows are `true`. These are the
/// rows a chief would have sent a hand to had the kit been there.
fn chief_rows_dealt_an_idle_hand(allocation: &LaborAllocation, idle: u32) -> Vec<bool> {
    let mut dealt = vec![false; allocation.assignments.len()];
    let mut order: Vec<usize> = (0..allocation.assignments.len()).collect();
    order.sort_by_key(|&i| (std::cmp::Reverse(allocation.assignments[i].priority), i));
    let mut hands_left = idle;
    for i in order {
        if hands_left == NO_STAFFED_CREW {
            break;
        }
        let row = &allocation.assignments[i];
        if allocation.row_order(&row.target).is_some()
            && allocation.hands_present_on(row) == NO_STAFFED_CREW
        {
            dealt[i] = true;
            hands_left -= ONE_HEAD_ASKED;
        }
    }
    dealt
}

/// No idle hands: what [`row_claims`] strikes its (non-authoritative) asks with.
const NO_IDLE_HANDS: u32 = 0;

/// [`RowClaims`] for every row of `allocation`, at each row's own crew, for a caller that reads
/// only the GRANTS (`claims`, `keep_hands`) - the item budget, the competing-rows ledger. Neither
/// depends on the band's idle hands, so this strikes the asks with none; **`asks` read off this
/// are not the published ask** - a reader of `asks` (the `kitToe` lines, craft suggestions,
/// auto-craft) calls [`row_claims_with_idle`].
pub fn row_claims(
    sources: &ClaimSources<'_>,
    allocation: &LaborAllocation,
    band_kit: &BandEquipment,
) -> RowClaims {
    row_claims_with_idle(sources, allocation, band_kit, NO_IDLE_HANDS)
}

/// [`RowClaims`] for every row of `allocation`, at each row's own crew. `idle` is the band's free
/// hands after the staffing (`BandWorkforce::idle`, the published `idleWorkers`): it decides which
/// unstaffed chief rows still ask for a head's kit ([`wanted_ask_crew`]).
pub fn row_claims_with_idle(
    sources: &ClaimSources<'_>,
    allocation: &LaborAllocation,
    band_kit: &BandEquipment,
    idle: u32,
) -> RowClaims {
    let mut rows = RowClaims::default();
    let dealt = chief_rows_dealt_an_idle_hand(allocation, idle);
    for (index, assignment) in allocation.assignments.iter().enumerate() {
        // The kit claim is struck on the hands PRESENT at the source: the row's crew less its
        // rejoining walkers (`LaborAllocation::hands_present_on`).
        let mut split = if assignment.target.is_standing_pool() {
            CrewClaim::default()
        } else {
            take_kit_claim(
                sources,
                band_kit,
                declared_on(allocation, &assignment.target),
                &assignment.target,
                &assignment.kit_choice(sources.equipment),
                allocation.hands_present_on(assignment),
            )
        };
        // **THE ASK IS STRUCK AT THE CREW THE ROW WAS DENIED** ([`wanted_ask_crew`]): a row the
        // pool starved still states the kit it lacked, and a row with no Max never asks for the
        // take curve's ceiling.
        let mut planned_claim = split.claim;
        let is_chief_row = allocation.row_order(&assignment.target).is_some();
        // **A COMMITTED FOOD JOB ASKS FOR THE KIT OF THE CREW IT WAS TAKEN ON AT**: the commitment deal reserved that crew and
        // the crafters of the gear it lacks, so the bench must be told to make that gear while the row, with no kit to arm
        // its heads, stands below it. Otherwise nothing suggests the order and the reserved crafters stand idle.
        let hands_present = allocation.hands_present_on(assignment);
        let taken_on = is_chief_row
            .then(|| crate::keep_on_hand::source_key(&assignment.target))
            .flatten()
            .and_then(|key| allocation.commit_crews.get(&key).copied())
            .filter(|taken_on| *taken_on > hands_present);
        let ask_crew = match (
            wanted_ask_crew(assignment, hands_present, is_chief_row, dealt[index]),
            taken_on,
        ) {
            (Some(crew), Some(taken_on)) => Some(crew.max(taken_on)),
            (None, Some(taken_on)) if assignment.target.is_staffed() => Some(taken_on),
            (crew, _) => crew,
        };
        if let Some(crew) = ask_crew {
            planned_claim = take_kit_claim(
                sources,
                band_kit,
                declared_on(allocation, &assignment.target),
                &assignment.target,
                &assignment.kit_choice(sources.equipment),
                crew,
            )
            .claim;
        }
        // **A STAFFED ROW CLAIMS EXACTLY THE HANDS THE STAFFING ARMED** (#871): the passes already
        // decided who holds a kit, across rows and priorities, out of this very ledger, so the
        // walk's rationing must hand each row those units and no more or less. Read only while the
        // stamp is current (its total is the crew on the row); a row nobody has staffed yet claims
        // by the old planned rule.
        if assignment.target.is_sim_staffed()
            && assignment.staffing.total() == assignment.workers
            && assignment.workers > NO_STAFFED_CREW
        {
            // **Plus the take hands a keeper's last whole hand leaves** - the keeping takes a
            // fraction of its last keeper and the rest of that hand gathers, so the walk may arm
            // it (up to what the planned rule asked for) rather than leave it basketless.
            let keeper_remainder =
                (assignment.staffing.keepers as f32 - split.keep_hands).max(NO_CLAIMING_HANDS);
            let armed = assignment.staffing.kitted as f32;
            split.claim = armed.max(split.claim.min(armed + keeper_remainder));
        }
        rows.claims.push(split.claim);
        rows.keep_hands.push(split.keep_hands);
        rows.asks.push(planned_claim.max(split.claim));
    }
    rows
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::components::{SourcePriority, StaffedCrew};

    const HOLD_CREW: u32 = 8;
    const USEFUL_CREW: u32 = 12;
    const HANDS_PRESENT: u32 = 2;
    const PLAYERS_MAX: u32 = 5;

    /// A staffed hunt row whose stamp is current for `HANDS_PRESENT` hands.
    fn hunt_row(max: Option<u32>, bare_idle: bool) -> LaborAssignment {
        LaborAssignment {
            party: None,
            muster_crew: 0,
            planned_crew: 0,
            scouting_range: 0,
            scouting_reach: 0,
            for_tribe: None,
            scouting_stretch: 1.0,
            max_workers: max,
            staffing: StaffedCrew {
                kitted: HANDS_PRESENT,
                hold_crew: HOLD_CREW,
                useful_crew: USEFUL_CREW,
                bare_idle,
                ..StaffedCrew::default()
            },
            target: LaborTarget::Hunt {
                fauna_id: "herd".to_string(),
                floor: 0.5,
                move_with_herd: false,
            },
            workers: HANDS_PRESENT,
            kit: None,
            priority: SourcePriority::default(),
        }
    }

    /// A row bare hands cannot work asks for the crew that would hold the source.
    #[test]
    fn a_row_bare_hands_cannot_work_asks_at_its_hold_crew() {
        assert_eq!(
            wanted_ask_crew(&hunt_row(None, true), HANDS_PRESENT, false, false),
            Some(HOLD_CREW)
        );
    }

    /// The control: where bare hands work, a no-Max row keeps asking at the hands present.
    #[test]
    fn a_row_bare_hands_can_work_keeps_the_hands_present_ask() {
        assert_eq!(
            wanted_ask_crew(&hunt_row(None, false), HANDS_PRESENT, false, false),
            None
        );
    }

    /// A Max keeps the existing `min(Max, useful_crew)` rule, bare hands or not.
    #[test]
    fn a_max_keeps_its_rule_even_where_bare_hands_cannot_work() {
        assert_eq!(
            wanted_ask_crew(
                &hunt_row(Some(PLAYERS_MAX), true),
                HANDS_PRESENT,
                false,
                false
            ),
            Some(PLAYERS_MAX)
        );
    }

    /// A row already holding more hands than its hold crew asks for the hands it has.
    #[test]
    fn the_ask_is_never_below_the_hands_present() {
        let mut row = hunt_row(None, true);
        row.workers = HOLD_CREW + 1;
        row.staffing.kitted = HOLD_CREW + 1;
        assert_eq!(
            wanted_ask_crew(&row, HOLD_CREW + 1, false, false),
            Some(HOLD_CREW + 1)
        );
    }
}
