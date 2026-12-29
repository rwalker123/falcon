//! **What a crew can be put to work on** — the source vocabulary `Food` ranks and `Land` shares:
//! a forage patch or a huntable herd, its expected take for a crew, and the two eligibility
//! accessors both specialists must ask the same way.

use sim_runtime::{
    ForagePatchState, HerdTelemetryState, KitOptionState, LaborAssignmentState,
    PopulationCohortState, TerrainTags, WarnSourceState, WARN_SOURCE_HERD, WARN_SOURCE_TILE,
};

use super::ledger::{regrowth_at, BEST_FLOOR};
use super::{Food, ROLE_FORAGE, ROLE_HUNT};
use crate::geometry::Tile;
use crate::oracle::CrewTakeCurve;
use crate::view::{band_tile, row_key, SeatMemory, SeatView};

/// **What one worker would take off `patch` this turn** — the rate the band has realized on that
/// ground, else the web's prior, else the frame's forecast ([`Food::rate`]).
///
/// ⛔ **This, not `carrying_capacity`, is what ground is worth to a crew.** The capacity is the
/// stand's standing biomass `K`; the two disagree by more than 2× on the shipped bench seeds, and in
/// the wrong direction — the richest stand in a neighbourhood can be the worst ground to work. Both
/// `Food` (ranking sources) and `Land` (ranking ground to move onto) read this one quantity, so the
/// two specialists cannot disagree about what a tile pays.
pub(crate) fn patch_per_worker_yield(
    memory: &SeatMemory,
    band: &PopulationCohortState,
    patch: &ForagePatchState,
) -> f32 {
    Food::rate(
        memory,
        band,
        &SourceKey::Patch(Tile::new(patch.x, patch.y)),
        patch.per_worker_yield,
    )
}

/// **A gathering site**: the plant rung's `site_requirement` (`plant_rung_site_refusal`,
/// `core_sim/src/bin/server.rs`) is the tile carrying a food module, and a patch row is published
/// for ground that carries none — a crew sent there is refused *"nobody gathers here"*.
///
/// ⛔ **`Food` AND `Land` MUST ASK THIS THE SAME WAY.** `Food` filters its sources on it, so ground
/// off a food module is ground the band cannot work; `Land` ranking a move on a patch that fails it
/// walks the band onto ground it will then be refused every assignment on, and counts the same patch
/// as *"something better in view"* so the `land_short` alarm never fires. One accessor, both
/// callers — the divergence [`patch_per_worker_yield`] already closed for the rate.
pub(crate) fn is_food_site(view: &SeatView, tile: Tile) -> bool {
    view.snapshot
        .food_modules
        .iter()
        .any(|site| site.x == tile.x && site.y == tile.y)
}

/// **The patch on `tile` a crew could actually be put to work on**: the published forage row, but
/// only where [`is_food_site`] holds. Bare ground and ground off a food module read the same way —
/// as nothing — because a crew takes nothing off either.
pub(crate) fn workable_patch_at(view: &SeatView, tile: Tile) -> Option<&ForagePatchState> {
    view.patch_at(tile).filter(|_| is_food_site(view, tile))
}

/// **The hunting kits `band` could actually send a crew out under** — the roster's hunt-job kits
/// (`WorldSnapshot::kits`, `jobs` includes `hunt`) whose resolved `attack` on *this* band
/// (`PopulationCohortState::kit_tiers`, joined on `kit_id`) is above the bare hand's. The bare
/// hand is read off the same list: the hunt-job kit that carries no items (`equipment.json`'s
/// `none`), whose row resolves to the `creatures.json` `person` attack because there is nothing to
/// add to it. A roster without one, or a cohort with no tiers published, reads `0`.
///
/// **Why the tiers and not the batches.** `BandKitTiersState` is *"the RESOLVED answer. A client
/// must not re-derive it … 'all items dry' keeps it at full tier with only the sled left"*: a kit's
/// `item_ids` says what it carries, not which item is its weapon, so a band holding a sled and no
/// spear counted as armed by the batches and reads bare here — the sim resolved `big_game` to the
/// intrinsic attack because nothing it holds declares one.
///
/// ⛔ **NO KIT, NO HUNT.** `equipment.json`: *"A SPAWNING BAND OWNS NO EQUIPMENT AT ALL … HUNTING
/// YIELDS NOTHING AT ANY CREW SIZE until a spear is crafted"*, and a seat whose loadout grants no
/// hunting kit plays bare-handed (the demand board asks for one only when a herd in reach can be
/// brought down with it — `Food::outfit_demands`; a window closed with nothing applied leaves the
/// band bare, `starting_loadout::close_opening_window`). So a herd is not a source for a band that
/// reads `0` here, whatever the herd is forecast to pay: before this, twelve hands sent to it were
/// rejected next turn as *no useful crew*, every turn, for the first ten-odd turns of every bench
/// seed.
pub(crate) fn hunting_kits_held(view: &SeatView, band: &PopulationCohortState) -> u32 {
    let hunt_kits: Vec<&KitOptionState> = view
        .snapshot
        .kits
        .iter()
        .filter(|kit| kit.jobs.iter().any(|job| job == ROLE_HUNT))
        .collect();
    let attack_under = |kit: &KitOptionState| {
        band.kit_tiers
            .iter()
            .find(|tier| tier.kit_id == kit.id)
            .map(|tier| tier.attack)
    };
    let Some(bare) = hunt_kits
        .iter()
        .filter(|kit| kit.item_ids.is_empty())
        .find_map(|kit| attack_under(kit))
    else {
        return 0;
    };
    hunt_kits
        .iter()
        .filter(|kit| !kit.item_ids.is_empty())
        .filter(|kit| attack_under(kit).is_some_and(|attack| attack > bare))
        .count() as u32
}

/// **The kit a herd is hunted under** — the row's own `HerdTelemetryState::default_kit_id` (*"the
/// one `assign_labor … hunt <herd> <n>` resolves when the player names none"*), else the hunt
/// job's default, `WorldSnapshot::default_hunt_kit_id` — the same fall-back the wire doc names
/// for a herd whose species the roster cannot resolve.
pub(crate) fn herd_kit_id<'v>(view: &'v SeatView, herd: &'v HerdTelemetryState) -> &'v str {
    if herd.default_kit_id.is_empty() {
        &view.snapshot.default_hunt_kit_id
    } else {
        &herd.default_kit_id
    }
}

/// **How many crews `band` can send out under `kit`** — the units of the kit it holds: over the
/// kit's `item_ids` (`KitOptionState`, *"WHICH ITEMS THIS KIT ACTUALLY CARRIES"*), the least of
/// the summed `count` of the band's `equipment_batches` rows for each item, since a party needs
/// every item of the kit. `None` for a kit that carries nothing (`none`): a bare crew is not
/// bounded by gear. `Some(0)` for a kit the roster does not list — nothing to send anyone with.
///
/// ⛔ **A herd's crew is bounded by the kit units held, not by the herd.** The band holding one
/// `big_game` kit read a deer row at `0.8` a hunter and rule 1 multiplied by twelve hands; the
/// sim's own reading on that row was three useful hunters, then one. Hands past the units held
/// hunt with nothing and take nothing.
pub(crate) fn kit_units_held(
    view: &SeatView,
    band: &PopulationCohortState,
    kit_id: &str,
) -> Option<u32> {
    let kit = view.snapshot.kits.iter().find(|kit| kit.id == kit_id);
    let Some(kit) = kit else {
        return Some(0);
    };
    if kit.item_ids.is_empty() {
        return None;
    }
    kit.item_ids
        .iter()
        .map(|item| {
            band.equipment_batches
                .iter()
                .filter(|batch| &batch.item_id == item)
                .map(|batch| batch.count)
                .sum::<u32>()
        })
        .min()
}

/// **The hands on `row` its crew did not need** — `workers − workers_needed`, the frame's own
/// overstaffing signal: `LaborAssignmentState::workers_needed` is the minimum workers that would
/// have produced this turn's take **plus the hands the row's site kept with** (a site's crew keeps
/// first, `docs/plan_site_crews.md` §4), so `workers > workers_needed` ⇒ the extra workers were
/// idle. They cost nothing to move, because the row's take and keeping are what the needed hands
/// do.
///
/// `0` when `workers_needed` is `0`: that is the sim's *"the source produced nothing"* and a fresh
/// row the turn has not resolved yet alike, and neither is an overstaffing signal — a row nobody
/// was useful on is *negative income*'s to empty, not surplus to skim.
pub(crate) fn surplus_hands(row: &LaborAssignmentState) -> u32 {
    if row.workers_needed == 0 {
        0
    } else {
        row.workers.saturating_sub(row.workers_needed)
    }
}

/// **A site a band keeps** — a patch under its forage row or a herd under its hunt row, read
/// through the four upkeep fields both tables publish alike (`docs/plan_site_crews.md` §4).
#[derive(Debug, Clone, Copy)]
pub(crate) enum KeptSite<'v> {
    Patch(&'v ForagePatchState),
    Herd(&'v HerdTelemetryState),
}

impl KeptSite<'_> {
    /// `upkeepWorkersNeeded` — the keeping's own count, in bare keepers.
    pub(crate) fn workers_needed(&self) -> u32 {
        match self {
            KeptSite::Patch(patch) => patch.upkeep_workers_needed,
            KeptSite::Herd(herd) => herd.upkeep_workers_needed,
        }
    }

    /// `upkeepHands` — the crew's hands spent keeping this turn.
    pub(crate) fn hands(&self) -> f32 {
        match self {
            KeptSite::Patch(patch) => patch.upkeep_hands,
            KeptSite::Herd(herd) => herd.upkeep_hands,
        }
    }

    /// `upkeepShortfall` — the bill left unpaid.
    pub(crate) fn shortfall(&self) -> f32 {
        match self {
            KeptSite::Patch(patch) => patch.upkeep_shortfall,
            KeptSite::Herd(herd) => herd.upkeep_shortfall,
        }
    }
}

/// **The whole hands `row`'s own site spent keeping this turn** — the source's published
/// `upkeepHands`, rounded up (`docs/plan_site_crews.md` §4) — the floor `Food::draw` never takes a
/// row below, since a hand drawn under it comes out of the keeping and rots the site. It is summed across every band on the
/// source, so a row sharing its site reads the whole crew's keeping: the conservative direction,
/// which holds a hand back from a draw rather than letting one go that the keeping needed. `0` for
/// a role row and for a source the frame does not carry.
pub(crate) fn keeping_hands(view: &SeatView, row: &LaborAssignmentState) -> u32 {
    let hands = match row.kind.as_str() {
        ROLE_FORAGE => view
            .patch_at(Tile::new(row.target_x, row.target_y))
            .map(|patch| patch.upkeep_hands),
        ROLE_HUNT => view
            .snapshot
            .herds
            .iter()
            .find(|herd| herd.id == row.fauna_id)
            .map(|herd| herd.upkeep_hands),
        _ => None,
    };
    hands.unwrap_or_default().max(0.0).ceil() as u32
}

/// Whether a band of another faction than `faction` stands on `tile`. **Ground under a rival is
/// not ground to work or walk to.** Contact alone hands nothing over — but a live tie between two
/// bands is the precondition for the sim's cross-faction trickle (`advance_population_migration`,
/// `.claude/rules/core_sim/factions.md` → "Defection is the unhappy trickle with the same-people
/// filter lifted"): a band camped in a rival's camp is both tied to it and within
/// `migration.base_reach`, so the moment its morale falls below `migration.morale_threshold` its
/// people start leaving for the rival, and a move that leaves it below `settle.parent_min_workers`
/// takes the remnant over too. Standing elsewhere keeps that door shut for a band that is not
/// already unhappy.
pub(crate) fn foreign_band_at(view: &SeatView, faction: u32, tile: Tile) -> bool {
    view.snapshot
        .populations
        .iter()
        .any(|cohort| cohort.faction != faction && band_tile(cohort) == tile)
}

/// **ONE BAND OF A PEOPLE PER SOURCE**: whether another band of `band`'s own people holds a row on
/// `key` while `band` holds none - a source the sim refuses `band` a new row on (`assign_labor` names
/// the other band), so no seat picks it. A band that already holds the source's row keeps it as a
/// candidate (an old-save duplicate is edited, never refused). Rival peoples' rows exclude nothing.
///
/// **A patch on the tile another own band camps on or is walking to is that band's too**, row or
/// not: a band goes to a tile to work the patch under it, and a band split to feed walks there and
/// opens its row a turn or two after it arrives. Without this the parent took the patch its child
/// was walking to (bench seed 3, t5: band 2 onto 68,36, band 4's settle target), and the child,
/// refused it, hunted fowl for 0.3 a turn. Between two bands bound for one tile the lower band id
/// keeps it, so a parent keeps the patch under its own camp while a fresh split still stands there.
pub(crate) fn worked_by_another_own_band(
    view: &SeatView,
    band: &PopulationCohortState,
    key: &SourceKey,
) -> bool {
    let holds = |cohort: &PopulationCohortState| {
        cohort
            .labor_assignments
            .iter()
            .any(|row| SourceKey::of_row(row).as_ref() == Some(key))
    };
    if holds(band) {
        return false;
    }
    let mut siblings = view.snapshot.populations.iter().filter(|other| {
        other.faction == band.faction && other.band_id != band.band_id && !other.is_expedition
    });
    if siblings.clone().any(holds) {
        return true;
    }
    let SourceKey::Patch(tile) = key else {
        return false;
    };
    let mine = bound_for(band, *tile);
    siblings.any(|other| bound_for(other, *tile) && (!mine || other.band_id < band.band_id))
}

/// **A source the seat promised to leave, or that soldiers hold against it, is not a source**
/// (`docs/plan_warn_off.md` §2, §3): the sim refuses every player order to work it and ends the
/// rows an automatic path opens, so no rule opens, restaffs or builds on it. `leave_promises` with
/// this people as promiser, and `held_sources` with it as the people held against. Dropping or
/// releasing a row on it stays allowed.
pub(crate) fn barred_by_warn_off(view: &SeatView, faction: u32, key: &SourceKey) -> bool {
    let warn = &view.snapshot.warn_off;
    warn.leave_promises
        .iter()
        .any(|promise| promise.promiser == faction && key.names(&promise.source))
        || warn
            .held_sources
            .iter()
            .any(|held| held.against == faction && key.names(&held.source))
}

/// **Whether this people holds a live claim on `key`**: a source it has demanded of another people
/// and is waiting on or has had refused, or one its soldiers hold. The `WarnOff` specialist opens
/// each of these and the sim ends the claimant's own row on it only when the claim is spent, so the
/// food rules never pick such a row as the merely lowest one to empty: dropping it would hand the
/// source back the turn after it was won. A live claim is any of: a pending `demand` dealing sent by
/// `faction` on the source (`snapshot.dealings`), a `refused_demands` record with `faction` as
/// demander, or a `held_sources` record with `faction` as holder.
pub(crate) fn has_live_claim(view: &SeatView, faction: u32, key: &SourceKey) -> bool {
    let snapshot = &view.snapshot;
    snapshot.dealings.iter().any(|dealing| {
        dealing.kind == crate::specialists::dealings::KIND_DEMAND
            && dealing.sender_faction == faction
            && key.names(&dealing.source)
    }) || snapshot
        .warn_off
        .refused_demands
        .iter()
        .any(|refusal| refusal.demander == faction && key.names(&refusal.source))
        || snapshot
            .warn_off
            .held_sources
            .iter()
            .any(|held| held.holder == faction && key.names(&held.source))
}

/// **Whether `key` is closed to `band`** — the one question every place that picks a source asks:
/// another band of its own people works it ([`worked_by_another_own_band`]), or the seat promised to
/// leave it or soldiers hold it against the seat ([`barred_by_warn_off`]).
pub(crate) fn source_closed_to(
    view: &SeatView,
    band: &PopulationCohortState,
    key: &SourceKey,
) -> bool {
    worked_by_another_own_band(view, band, key) || barred_by_warn_off(view, band.faction, key)
}

/// Whether `cohort` camps on `tile` or is walking to it.
fn bound_for(cohort: &PopulationCohortState, tile: Tile) -> bool {
    band_tile(cohort) == tile
        || (cohort.is_traveling
            && Tile::new(cohort.travel_target_x, cohort.travel_target_y) == tile)
}

/// **Whether a band may stand on `tile`** — the sim's own rule for a `move_band`, restated:
/// `ensure_land_tile` (`core_sim/src/bin/server.rs`) refuses a tile whose
/// `terrain_tags.contains(TerrainTags::WATER)` as `water_tile`. A tile the frame carries no row
/// for cannot be judged and is not offered.
pub(crate) fn is_walkable(view: &SeatView, tile: Tile) -> bool {
    view.snapshot
        .tiles
        .iter()
        .find(|row| row.x == tile.x && row.y == tile.y)
        .is_some_and(|row| !row.terrain_tags.contains(TerrainTags::WATER))
}

/// Whether a source is dead in this seat's memory — `Food::is_dead`, handed in as a closure so
/// `Land`, which holds none of `Food`'s levers, reads the same cluster with no dead-row judgement.
pub(crate) type IsDead<'a> = dyn Fn(&SourceKey) -> bool + 'a;

/// What a band would take, per turn, from **every** workable site within its `work_range` of a
/// standing tile ([`cluster_take`]).
#[derive(Debug, Clone, PartialEq)]
pub(crate) struct ClusterTake {
    /// The takes summed over `sites`.
    pub total: f32,
    /// Each site dealt hands: its tile, the hands dealt, and what those hands take there.
    pub sites: Vec<(Tile, u32, f32)>,
}

/// **The hands a site needs at the Best floor's sustained regrowth**:
/// the floor's regrowth in provisions over what one hand takes, rounded up; `0` for a patch whose
/// curve was not sent.
pub(crate) fn sustained_hands(patch: &ForagePatchState, rate: f32) -> u32 {
    let sustained = regrowth_at(&patch.regrowth_samples, BEST_FLOOR) * patch.provisions_per_biomass;
    if rate <= 0.0 || sustained <= 0.0 {
        return 0;
    }
    (sustained / rate).ceil() as u32
}

/// **The food a band could take from every workable site within `work_range` of `standing`** —
/// the reading `Land` ranks a standing tile on and `Food` deals free hands by
/// (`docs/plan_ai_driver.md` §4, *"`Land` positions by the cluster, not the patch"*). A site is a
/// discovered forage patch that is a gathering site ([`workable_patch_at`]), forecast above zero,
/// unowned or the band's own, under no foreign band, and not dead; it is rated by [`Food::rate`]
/// (the realized rate first) with the ceiling [`Source`] carries. `hands` are dealt greedily, the
/// best rate first, each site up to its **plateau** — the smallest crew `n` with `crew_take(n) ==
/// crew_take(n + 1)`, which for `min(n × rate, ceiling)` is `ceil(ceiling / rate)` — and then the
/// next site. `existing(tile)` is the crew already on a site, which counts against its plateau and
/// whose take is not counted again; `None` strikes the site out (a row the hands are leaving).
pub(crate) fn cluster_take_over(
    view: &SeatView,
    memory: &SeatMemory,
    band: &PopulationCohortState,
    standing: Tile,
    hands: u32,
    is_dead: &IsDead<'_>,
    existing: &dyn Fn(Tile) -> Option<u32>,
) -> ClusterTake {
    cluster_take_by(
        view,
        memory,
        band,
        standing,
        hands,
        is_dead,
        existing,
        Ceiling::Standing,
        WITH_HERDS,
    )
}

/// [`cluster_take_by`]'s `with_herds` for the reading `Land` ranks ground on: the herds a camp on
/// `standing` could hunt count beside the patches.
const WITH_HERDS: bool = true;
/// ... and for the readings that deal hands onto patch rows alone (`Food`'s free-hand deal, the
/// bench's sustained ground measure): a herd is hunted through its own rules, never dealt a tile.
const PATCHES_ONLY: bool = false;

/// **What a site's take is capped at** when a cluster is dealt.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Ceiling {
    /// The standing biomass — everything on the ground this turn (`biomass ×
    /// provisions_per_biomass`); the reading `Land` moves on.
    Standing,
    /// The Best floor's regrowth — what the site gives every turn without being drawn down
    /// ([`sustained_hands`]); the reading that says whether ground can *feed* a band, and the
    /// first pass of `Food`'s free-hand deal ([`deal_free_hands`]).
    Sustained,
    /// **The room above the Best floor** — `max(0, biomass − BEST_FLOOR × carrying_capacity) ×
    /// provisions_per_biomass`, what the stand above the floor is worth this turn; the second
    /// pass of the free-hand deal. Its plateau is `ceil(room / rate)` **on top of the sustained
    /// crew**: only the hands above [`sustained_hands`] count against it, so a patch at or below
    /// its floor has no room and takes no hand here. Dealt by the standing stock instead, a
    /// patch stripped to its floor still looked able to use twelve hands (bench seed 19, t6–t9:
    /// seventeen on a patch needing two, then eight "surplus" dealt onto a patch at its floor).
    Surplus,
}

/// The room above the Best floor on `patch`, in provisions — [`Ceiling::Surplus`]'s ceiling.
pub(crate) fn surplus_room(patch: &ForagePatchState) -> f32 {
    (patch.biomass - BEST_FLOOR * patch.carrying_capacity).max(0.0) * patch.provisions_per_biomass
}

/// **What `patch` can give a crew this turn at the Best floor**, in provisions: the room above
/// the floor plus the floor's regrowth — [`Ceiling::Surplus`] and [`Ceiling::Sustained`]
/// summed, the two passes of the free-hand deal. A patch [`Source`]'s `ceiling`, and the cap on
/// what a worked patch row is forecast (`SeatMemory`): a patch standing at its floor expects
/// only its regrowth, which is what it pays. Not the standing stock (`biomass ×
/// provisions_per_biomass`, the take at a zero floor): ranked on that, a patch at its floor read
/// as having room for one more hand while the frame read the hand as surplus, and rule 1
/// shuffled it between 47,5 and 49,5 every turn of seed 23's t45–t52.
pub(crate) fn honest_ceiling(patch: &ForagePatchState) -> f32 {
    surplus_room(patch)
        + regrowth_at(&patch.regrowth_samples, BEST_FLOOR) * patch.provisions_per_biomass
}

#[allow(clippy::too_many_arguments)]
fn cluster_take_by(
    view: &SeatView,
    memory: &SeatMemory,
    band: &PopulationCohortState,
    standing: Tile,
    hands: u32,
    is_dead: &IsDead<'_>,
    existing: &dyn Fn(Tile) -> Option<u32>,
    ceiling: Ceiling,
    with_herds: bool,
) -> ClusterTake {
    let grid = view.grid();
    // Per site: tile, rate, ceiling, the hands already counted against the plateau, the plateau,
    // and for a herd the stream its curve lands.
    let mut sites: Vec<(Tile, f32, f32, u32, u32, Option<HerdStream<'_>>)> = view
        .snapshot
        .forage_patches
        .iter()
        .filter(|patch| patch.per_worker_yield > 0.0)
        .filter(|patch| patch.owner.is_none_or(|owner| owner == band.faction))
        .filter_map(|patch| {
            let tile = Tile::new(patch.x, patch.y);
            let key = SourceKey::Patch(tile);
            (view.is_discovered(tile)
                && grid.distance(standing, tile) <= band.work_range
                && !foreign_band_at(view, band.faction, tile)
                && !source_closed_to(view, band, &key)
                && !is_dead(&key))
            .then(|| workable_patch_at(view, tile))
            .flatten()
            .and_then(|patch| {
                existing(tile).map(|already| {
                    let rate = patch_per_worker_yield(memory, band, patch);
                    let hands_for = |ceiling: f32| {
                        if rate > 0.0 {
                            (ceiling / rate).ceil() as u32
                        } else {
                            0
                        }
                    };
                    let (ceiling, already, plateau) = match ceiling {
                        Ceiling::Standing => {
                            let ceiling = patch.biomass * patch.provisions_per_biomass;
                            // The plateau: `ceil(ceiling / rate)`, the standing biomass included.
                            (ceiling, already, hands_for(ceiling))
                        }
                        Ceiling::Sustained => (
                            regrowth_at(&patch.regrowth_samples, BEST_FLOOR)
                                * patch.provisions_per_biomass,
                            already,
                            sustained_hands(patch, rate),
                        ),
                        Ceiling::Surplus => {
                            let room = surplus_room(patch);
                            // The sustained crew stands first; only the hands above it draw on
                            // the room.
                            let above = already.saturating_sub(sustained_hands(patch, rate));
                            (room, above, hands_for(room))
                        }
                    };
                    (tile, rate, ceiling, already, plateau, None)
                })
            })
        })
        .filter(|(_, rate, _, _, _, _)| *rate > 0.0)
        .collect();
    if with_herds && ceiling == Ceiling::Standing {
        for stream in herd_streams(view, memory, band, standing, is_dead) {
            if let Some(already) = existing(stream.tile) {
                let rate = stream.take(1);
                let plateau = stream.crew;
                if rate > 0.0 {
                    sites.push((stream.tile, rate, 0.0, already, plateau, Some(stream)));
                }
            }
        }
    }
    sites.sort_by(
        |(a_tile, a_rate, _, _, _, _), (b_tile, b_rate, _, _, _, _)| {
            b_rate
                .total_cmp(a_rate)
                .then_with(|| (a_tile.y, a_tile.x).cmp(&(b_tile.y, b_tile.x)))
        },
    );
    let mut left = hands;
    let mut dealt = Vec::new();
    for (tile, rate, ceiling, already, plateau, herd) in sites {
        if left == 0 {
            break;
        }
        let room = plateau.saturating_sub(already).min(left);
        if room == 0 {
            continue;
        }
        let taking = |crew: u32| match &herd {
            Some(stream) => stream.take(crew),
            None => crew_take(crew, rate, ceiling),
        };
        let take = taking(already + room) - taking(already);
        dealt.push((tile, room, take));
        left -= room;
    }
    ClusterTake {
        // Folded from `0.0`: `f32::sum` of nothing is `-0.0`, which a reason would print.
        total: dealt.iter().fold(0.0, |total, (_, _, take)| total + take),
        sites: dealt,
    }
}

/// **A herd a camp on `standing` could hunt, as the cluster reads it**: its tile, the most hands it
/// is dealt (the crew that carries its regrowth, within the kit units held), and the curve the take
/// is read off with the band's stream cap.
pub(crate) struct HerdStream<'v> {
    pub tile: Tile,
    /// The sustained crew: the smallest crew whose kept take reaches the herd's regrowth at Best,
    /// else where the curve stops rising - bounded by the kit units held.
    pub crew: u32,
    curve: &'v CrewTakeCurve,
    /// Read the curve's take at the source (a camp inside the apron) rather than home (the band's
    /// own tile, where the curve was struck).
    at_source: bool,
    eat_cap: f32,
    /// The measured share of the forecast ([`SeatMemory::herd_realization`]).
    realization: f32,
}

impl HerdStream<'_> {
    /// The turns until the sustained crew, camped here, brings its first kill home: the turns one
    /// kill takes. `None` when it takes nothing.
    pub fn first_food_turns(&self) -> Option<u32> {
        let take = self.take(self.crew);
        (take > 0.0).then(|| (self.curve.body_food / take).ceil().max(1.0) as u32)
    }

    /// What a crew of `crew` lands that the band eats ([`kept_stream`]).
    pub fn take(&self, crew: u32) -> f32 {
        let crew = crew.min(self.crew);
        let likely = if self.at_source {
            self.curve.source_likely(crew)
        } else {
            self.curve.likely(crew)
        };
        kept_stream(likely * self.realization, self.eat_cap)
    }
}

/// How many of the kit's units the band's other hunt rows leave this herd: the units are the
/// band's, so one spear arms one hunter on one herd, not one on each ([`Food::reachable_sources`]).
pub(crate) fn committed_elsewhere(
    view: &SeatView,
    band: &PopulationCohortState,
    herd: &HerdTelemetryState,
    kit: &str,
) -> u32 {
    band.labor_assignments
        .iter()
        .filter(|row| row.kind == ROLE_HUNT && row.fauna_id != herd.id)
        .filter(|row| {
            view.snapshot
                .herds
                .iter()
                .find(|other| other.id == row.fauna_id)
                .map(|other| herd_kit_id(view, other))
                == Some(kit)
        })
        .map(|row| row.workers.min(row.hunt_useful_workers))
        .sum()
}

/// **THE HERDS A CAMP ON `standing` COULD HUNT** - the one accessor `Land` (through [`cluster_take`])
/// ranks ground by, priced the way `Food` prices a herd source ([`Food::reachable_sources`]): the
/// sim's crew-take curve, the kit units held, the sustained crew, and the band's stream cap
/// ([`net_eat_rate`]). **A herd contributes only where the sim has priced it for that tile**, never
/// by a guess: from the band's own tile the curve is the one it asked (the take that lands home),
/// and from a tile within `work_range` of the herd the take is a camp kill's - the curve's
/// at-source take, which is the same at every distance and the very number the sim lands home
/// inside the apron. From any other tile the curve says nothing about the walk, so the herd counts
/// for nothing there. A herd with no curve counts for nothing anywhere.
pub(crate) fn herd_streams<'v>(
    view: &'v SeatView,
    memory: &'v SeatMemory,
    band: &PopulationCohortState,
    standing: Tile,
    is_dead: &IsDead<'_>,
) -> Vec<HerdStream<'v>> {
    let grid = view.grid();
    let here = band_tile(band);
    view.snapshot
        .herds
        .iter()
        .filter(|herd| herd.huntable && herd.per_worker_yield > 0.0)
        .filter_map(|herd| {
            let tile = Tile::new(herd.x, herd.y);
            let at_source = standing != here;
            let in_reach = if at_source {
                grid.distance(standing, tile) <= band.work_range
            } else {
                grid.distance(here, tile) <= memory.hunt_reach(band)
            };
            let key = SourceKey::Herd(herd.id.clone());
            if !in_reach || is_dead(&key) || source_closed_to(view, band, &key) {
                return None;
            }
            let curve = memory.crew_take(band.band_id, &herd.id)?;
            // What this seat has measured the herd landing scales it, and a herd whose completed
            // window landed nothing is dead: it counts for nothing while the record is remembered
            // (`Land` passes no dead-row judgement of its own, so the record is read here).
            let realization = memory
                .herd_realization(band.band_id, &herd.id)
                .unwrap_or(NO_RECORD_YET);
            if realization <= 0.0 {
                return None;
            }
            let kit = herd_kit_id(view, herd);
            let units = kit_units_held(view, band, kit)
                .map(|units| units.saturating_sub(committed_elsewhere(view, band, herd, kit)));
            if units == Some(0) {
                return None;
            }
            let plateau = curve.plateau();
            let cap = plateau;
            let eat_cap = net_eat_rate(band, Some(&herd.id));
            let kept = |likely: f32| kept_stream(likely * realization, eat_cap);
            let sustained = regrowth_at(&herd.regrowth_samples, BEST_FLOOR).max(0.0)
                * herd.provisions_per_biomass;
            let read = |crew: u32| {
                if at_source {
                    curve.source_likely(crew)
                } else {
                    curve.likely(crew)
                }
            };
            let crew = if sustained > 0.0 {
                curve
                    .rows
                    .iter()
                    .find(|row| kept(read(row.crew)) >= sustained.min(eat_cap))
                    .map_or(cap, |row| row.crew.min(cap))
            } else {
                0
            };
            (crew > 0).then_some(HerdStream {
                tile,
                crew,
                curve,
                at_source,
                eat_cap,
                realization,
            })
        })
        .collect()
}

/// One site dealt free hands by [`deal_free_hands`]: the hands up to its sustained crew, the
/// hands onto its surplus room, and what both take there this turn.
#[derive(Debug, Clone, PartialEq)]
pub(crate) struct DealtSite {
    pub tile: Tile,
    /// Hands dealt in the first pass, up to the site's [`sustained_hands`].
    pub sustained: u32,
    /// Hands dealt in the second pass, onto the room above the floor ([`Ceiling::Surplus`]).
    pub surplus: u32,
    /// What the dealt hands take there this turn, both passes summed.
    pub take: f32,
}

impl DealtSite {
    pub fn hands(&self) -> u32 {
        self.sustained + self.surplus
    }
}

/// **`Food`'s free-hand deal — two passes over the sites in reach.** Pass one deals `hands`
/// across the sites up to each site's **sustained** crew ([`Ceiling::Sustained`], best rate
/// first, as [`cluster_take_over`] deals); pass two deals the hands left across the same sites
/// up to each site's **surplus** crew ([`Ceiling::Surplus`]) with pass one's hands already
/// standing. Each pass keeps a site only where `improves(tile, hands, take)` holds (the caller's
/// guard); hands neither pass can place are not placed — they stay idle, which is the honest
/// reading of ground that cannot use them and what *split to feed* reads next. `existing(tile)`
/// is as for [`cluster_take_over`]: the crew already on a site, `None` striking it out.
///
/// Dealt in one pass by the standing stock, a patch at its floor still looked able to use
/// twelve hands (bench seed 19: t6 put seventeen on a patch needing two, t9 dealt eight
/// "surplus" onto a patch at its floor, which took nothing extra).
#[allow(clippy::too_many_arguments)]
pub(crate) fn deal_free_hands(
    view: &SeatView,
    memory: &SeatMemory,
    band: &PopulationCohortState,
    standing: Tile,
    hands: u32,
    is_dead: &IsDead<'_>,
    existing: &dyn Fn(Tile) -> Option<u32>,
    improves: &dyn Fn(Tile, u32, f32) -> bool,
) -> Vec<DealtSite> {
    let sustained = cluster_take_by(
        view,
        memory,
        band,
        standing,
        hands,
        is_dead,
        existing,
        Ceiling::Sustained,
        PATCHES_ONLY,
    );
    let mut dealt: Vec<DealtSite> = sustained
        .sites
        .into_iter()
        .filter(|(tile, hands, take)| improves(*tile, *hands, *take))
        .map(|(tile, hands, take)| DealtSite {
            tile,
            sustained: hands,
            surplus: 0,
            take,
        })
        .collect();
    let placed: u32 = dealt.iter().map(DealtSite::hands).sum();
    let left = hands.saturating_sub(placed);
    if left == 0 {
        return dealt;
    }
    let standing_now = |tile: Tile| {
        existing(tile).map(|already| {
            already
                + dealt
                    .iter()
                    .find(|site| site.tile == tile)
                    .map_or(0, DealtSite::hands)
        })
    };
    let surplus = cluster_take_by(
        view,
        memory,
        band,
        standing,
        left,
        is_dead,
        &standing_now,
        Ceiling::Surplus,
        PATCHES_ONLY,
    );
    for (tile, hands, take) in surplus.sites {
        if !improves(tile, hands, take) {
            continue;
        }
        match dealt.iter_mut().find(|site| site.tile == tile) {
            Some(site) => {
                site.surplus += hands;
                site.take += take;
            }
            None => dealt.push(DealtSite {
                tile,
                sustained: 0,
                surplus: hands,
                take,
            }),
        }
    }
    dealt
}

/// **The sites a cluster is made of**: every workable patch within `work_range` of `standing`
/// that [`cluster_take_over`] would deal to, with the rate it is dealt at — for a caller that
/// prices the sites itself ([`super::Food::outfit_split`]).
pub(crate) fn cluster_sites<'v>(
    view: &'v SeatView,
    memory: &SeatMemory,
    band: &PopulationCohortState,
    standing: Tile,
    is_dead: &IsDead<'_>,
) -> Vec<(&'v ForagePatchState, f32)> {
    let grid = view.grid();
    view.snapshot
        .forage_patches
        .iter()
        .filter(|patch| patch.per_worker_yield > 0.0)
        .filter(|patch| patch.owner.is_none_or(|owner| owner == band.faction))
        .filter_map(|patch| {
            let tile = Tile::new(patch.x, patch.y);
            let key = SourceKey::Patch(tile);
            (view.is_discovered(tile)
                && grid.distance(standing, tile) <= band.work_range
                && !foreign_band_at(view, band.faction, tile)
                && !source_closed_to(view, band, &key)
                && !is_dead(&key))
            .then(|| workable_patch_at(view, tile))
            .flatten()
        })
        .map(|patch| (patch, patch_per_worker_yield(memory, band, patch)))
        .filter(|(_, rate)| *rate > 0.0)
        .collect()
}

/// [`cluster_take_over`] with every site empty: what a band of `hands` would take standing at
/// `standing` — the reading `Land` compares tiles on.
pub(crate) fn cluster_take(
    view: &SeatView,
    memory: &SeatMemory,
    band: &PopulationCohortState,
    standing: Tile,
    hands: u32,
    is_dead: &IsDead<'_>,
) -> ClusterTake {
    cluster_take_over(view, memory, band, standing, hands, is_dead, &|_| Some(0))
}

/// **What the ground would feed a band standing on `standing`, every turn**: [`cluster_take`]
/// with each site capped at the Best floor's regrowth and dealt hands only up to
/// [`sustained_hands`] — the standing biomass is left out, so the total is what the sites give
/// without being drawn down. The bench's *ground* measures read this off the first observation
/// (`instruments::observations`): ground whose sustained cluster is at or near the band's
/// consumption can feed it, and a seed there measures the rules and not the start's luck.
pub(crate) fn cluster_take_sustained(
    view: &SeatView,
    memory: &SeatMemory,
    band: &PopulationCohortState,
    standing: Tile,
    hands: u32,
) -> ClusterTake {
    cluster_take_by(
        view,
        memory,
        band,
        standing,
        hands,
        &|_| false,
        &|_| Some(0),
        Ceiling::Sustained,
        PATCHES_ONLY,
    )
}

/// **The best sustained cluster within `horizon_tiles` of the band** ([`cluster_take_sustained`]
/// over every discovered, walkable tile with no foreign band on it, the band's own tile
/// included) — the best ground the band could walk to, by what it would feed.
pub(crate) fn best_sustained_cluster_within(
    view: &SeatView,
    memory: &SeatMemory,
    band: &PopulationCohortState,
    horizon_tiles: u32,
) -> f32 {
    let grid = view.grid();
    let here = band_tile(band);
    grid.disk(here, horizon_tiles)
        .into_iter()
        .filter(|tile| {
            view.is_discovered(*tile)
                && is_walkable(view, *tile)
                && !foreign_band_at(view, band.faction, *tile)
        })
        .map(|tile| cluster_take_sustained(view, memory, band, tile, band.working_age).total)
        .fold(0.0, f32::max)
}

/// **What a crew of `hands` takes off a source in one turn**: `min(hands × rate, ceiling)`, the
/// ceiling being the take at a zero escapement floor (`biomass × provisions_per_biomass`; see the
/// module docs). A per-turn quantity on both sides, so it may be compared with a per-turn demand.
pub(crate) fn crew_take(hands: u32, per_worker_yield: f32, ceiling: f32) -> f32 {
    (hands as f32 * per_worker_yield).min(ceiling)
}

/// [`Source::realization`] for a herd with no completed window on record: the forecast stands.
pub(crate) const NO_RECORD_YET: f32 = 1.0;

/// [`Source::eat_cap`] on a source nothing caps: a patch (a plant keeps), and a herd for a band whose
/// need the frame does not carry yet.
pub(crate) const NO_EAT_CAP: f32 = f32::INFINITY;

/// **WHAT THE BAND EATS EACH TURN BEYOND ITS OTHER ROWS** - `food_need` less the steady income
/// (`realized_yield`) of every row but the hunt row on `except_herd`: the most meat a new crew on
/// that herd can add to the band's table, because a kill the band cannot eat inside the flesh's
/// shelf life rots (`.claude/rules/core_sim/ai-driver.md` -> "The stream keep"). [`NO_EAT_CAP`] for a
/// band whose frame carries no `food_need` yet (a splinter's first frame, before any meal).
pub(crate) fn net_eat_rate(band: &PopulationCohortState, except_herd: Option<&str>) -> f32 {
    if band.food_need <= 0.0 {
        return NO_EAT_CAP;
    }
    let others: f32 = band
        .labor_assignments
        .iter()
        .filter(|row| {
            !(row.kind == ROLE_HUNT && except_herd.is_some_and(|herd| row.fauna_id == herd))
        })
        .map(eaten_realized)
        .sum();
    (band.food_need - others).max(0.0)
}

/// **A ROW'S STEADY YIELD AS THE BAND CAN EAT IT** - `realized_yield` (the walk's rot alone, the
/// row's display figure) less the share of it the band cannot eat before it spoils
/// (`eaten_shortfall`). What every valuation reads.
pub(crate) fn eaten_realized(row: &LaborAssignmentState) -> f32 {
    row.realized_yield * (1.0 - row.eaten_shortfall)
}

/// The turns until a patch a band starts working pays it.
pub(crate) const PATCH_FIRST_FOOD_TURNS: u32 = 1;

/// **THE SHARE OF A LANDING STREAM THE BAND EATS BEFORE IT SPOILS** - `min(1, net_eat / likely)`:
/// a crew landing `likely` a turn feeds a band that eats `net_eat` a turn of it, and the rest
/// expires in the larder. `1` for a stream that lands nothing.
pub(crate) fn stream_keep(net_eat: f32, likely: f32) -> f32 {
    if likely <= 0.0 {
        return 1.0;
    }
    (net_eat / likely).clamp(0.0, 1.0)
}

/// What a stream of `likely` a turn lands that the band eats: `likely x` [`stream_keep`].
pub(crate) fn kept_stream(likely: f32, net_eat: f32) -> f32 {
    likely * stream_keep(net_eat, likely)
}

/// A source a band can be assigned to.
#[derive(Debug, Clone, PartialEq)]
pub enum SourceKey {
    Patch(Tile),
    Herd(String),
}

impl SourceKey {
    /// The intent subject: `x,y` for a patch, the herd id for a herd.
    pub(super) fn subject(&self) -> String {
        match self {
            SourceKey::Patch(tile) => format!("{},{}", tile.x, tile.y),
            SourceKey::Herd(id) => id.clone(),
        }
    }

    /// The source as the decision log names it: `forage 5,4` / `hunt herd_9`.
    pub(super) fn describe(&self) -> String {
        match self {
            SourceKey::Patch(_) => format!("{ROLE_FORAGE} {}", self.subject()),
            SourceKey::Herd(_) => format!("{ROLE_HUNT} {}", self.subject()),
        }
    }

    /// The `assign_labor` role — the web — this source is worked under.
    pub(super) fn role(&self) -> &'static str {
        match self {
            SourceKey::Patch(_) => ROLE_FORAGE,
            SourceKey::Herd(_) => ROLE_HUNT,
        }
    }

    /// The memory key of this source's row on `band` ([`crate::view::row_key`]).
    pub(super) fn row_key(&self, band_id: u64) -> String {
        match self {
            SourceKey::Patch(tile) => row_key(band_id, ROLE_FORAGE, tile.x, tile.y, ""),
            SourceKey::Herd(id) => row_key(band_id, ROLE_HUNT, 0, 0, id),
        }
    }

    /// Whether this source is the one a warn-off record names (a tile, or a herd by id).
    pub(crate) fn names(&self, source: &WarnSourceState) -> bool {
        match self {
            SourceKey::Patch(tile) => {
                source.kind == WARN_SOURCE_TILE && source.x == tile.x && source.y == tile.y
            }
            SourceKey::Herd(id) => source.kind == WARN_SOURCE_HERD && source.herd_id == *id,
        }
    }

    pub(super) fn of_row(row: &LaborAssignmentState) -> Option<Self> {
        match row.kind.as_str() {
            ROLE_FORAGE => Some(SourceKey::Patch(Tile::new(row.target_x, row.target_y))),
            ROLE_HUNT => Some(SourceKey::Herd(row.fauna_id.clone())),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub(super) struct Source {
    pub key: SourceKey,
    /// Where the source stands — the patch's tile, or the herd's this frame.
    pub tile: Tile,
    /// The rate a crew is ranked on. A patch: what this band has **realized** on it, if it has
    /// worked it, else the web's prior, else the frame's forecast ([`Food::rate`]). A herd: the
    /// smallest crew's likely take off the sim's curve (`likely(1)`), so a caller reading a
    /// per-hand rate reads something honest — never the wire's `per_worker_yield`, which is the
    /// kit's carry.
    pub per_worker_yield: f32,
    /// The most a crew takes here this turn. A patch: the room above the Best floor plus the
    /// floor's regrowth ([`honest_ceiling`]). A herd: the standing stock, `biomass ×
    /// provisions_per_biomass` — unread, since a herd's take is the curve's.
    pub ceiling: f32,
    /// **The most hands this source credits** — for a herd, the curve's plateau (the crew past
    /// which the sim's own curve says another hand buys nothing, unarmed beaters included);
    /// `None` for a patch.
    pub crew_cap: Option<u32>,
    /// **The sim's crew-take curve**, in food per turn — a herd's forecast
    /// (`SeatMemory::crew_take`); `None` on a patch, whose take is `min(hands × rate, ceiling)`.
    pub curve: Option<CrewTakeCurve>,
    /// **The most food a turn the band eats of this source's take** ([`net_eat_rate`]) - a herd's
    /// curve is struck by it ([`stream_keep`]); [`NO_EAT_CAP`] on a patch.
    pub eat_cap: f32,
    /// **The share of the forecast this seat has measured this herd landing**
    /// ([`SeatMemory::herd_realization`]); `1` with no record yet and on a patch.
    pub realization: f32,
}

impl Source {
    /// What a crew of `hands` takes: the curve's likely at that crew for a herd, `min(hands ×
    /// rate, ceiling)` for a patch — the hands past [`Self::crew_cap`] counting for nothing.
    pub fn expected(&self, hands: u32) -> f32 {
        let hands = self.crew_cap.map_or(hands, |cap| hands.min(cap));
        match &self.curve {
            Some(curve) => kept_stream(curve.likely(hands) * self.realization, self.eat_cap),
            None => crew_take(hands, self.per_worker_yield, self.ceiling),
        }
    }

    /// **What a crew of `hands` lands a turn**, eaten or not: a herd's curve at the rate that
    /// lands home, never cut by what the band has room to eat; a patch's take.
    pub fn landing(&self, hands: u32) -> f32 {
        let hands = self.crew_cap.map_or(hands, |cap| hands.min(cap));
        match &self.curve {
            Some(curve) => curve.likely(hands) * self.realization,
            None => self.expected(hands),
        }
    }

    /// **The turns until a crew of `hands` first puts food in the larder**: a patch pays the turn
    /// it is worked; a herd's first load lands after its walk (`first_load`) and then the turns
    /// one kill takes. `None` when the crew lands nothing.
    pub fn first_food_turns(&self, hands: u32) -> Option<u32> {
        let hands = self.crew_cap.map_or(hands, |cap| hands.min(cap));
        let landing = self.landing(hands);
        if landing <= 0.0 {
            return None;
        }
        Some(match &self.curve {
            Some(curve) => {
                let walk = curve.row(hands).map_or(0, |row| row.first_load);
                walk + (curve.body_food / landing).ceil().max(1.0) as u32
            }
            None => PATCH_FIRST_FOOD_TURNS,
        })
    }

    /// The source as a reason names it with a crew of `hands` on it: a patch as
    /// [`SourceKey::describe`]; a herd with its curve quoted — `hunt herd_9: 5 hunters, likely
    /// 0.30/turn (sim crew take, low 0.00 high 0.72)` — so the log says what the sim said.
    pub fn describe_for(&self, hands: u32) -> String {
        let hands = self.crew_cap.map_or(hands, |cap| hands.min(cap));
        match self.curve.as_ref().and_then(|curve| curve.row(hands)) {
            Some(row) => format!(
                "{}: {hands} hunters, likely {:.2}/turn (sim crew take, low {:.2} high {:.2})",
                self.key.describe(),
                row.likely,
                row.low,
                row.high
            ),
            None => self.key.describe(),
        }
    }

    /// What `more` hands add on top of `existing` already on this source — the marginal take,
    /// which is what a reassignment onto it gains.
    pub fn marginal(&self, existing: u32, more: u32) -> f32 {
        self.expected(existing + more) - self.expected(existing)
    }

    /// **How many of `more` hands this source can use** on top of `existing`: all of them on a
    /// patch, and on a herd only up to the kit units held — the hands a rule sends, so a herd
    /// is never assigned a crew its gear cannot arm.
    pub fn usable(&self, existing: u32, more: u32) -> u32 {
        self.crew_cap
            .map_or(more, |cap| cap.saturating_sub(existing).min(more))
    }

    /// The reach a band works this source from: `work_range` for a patch, the seat's
    /// [`SeatMemory::hunt_reach`] for a herd.
    pub fn reach(&self, band: &PopulationCohortState, memory: &SeatMemory) -> u32 {
        match self.key {
            SourceKey::Patch(_) => band.work_range,
            SourceKey::Herd(_) => memory.hunt_reach(band),
        }
    }
}
