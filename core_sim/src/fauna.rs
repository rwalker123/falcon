use serde::{Deserialize, Serialize};
use std::cmp::Ordering;
use std::collections::{BTreeMap, HashSet};
use std::f32::consts::TAU;

use bevy::prelude::*;
use rand::{rngs::SmallRng, seq::SliceRandom, Rng, SeedableRng};
use sim_runtime::TerrainTags;
use tracing::info;

use std::hash::{Hash, Hasher};

use crate::{
    combat::{
        self, CombatStats, CombatTuning, Contingent, ContingentId, DamageLedger, FightPayload,
        Force, ForceId, Posture,
    },
    components::{
        take_overdraws, BandId, LaborAllocation, LaborTarget, PopulationCohort, ResidentBand,
        SourceYield, Tile, YieldRange,
    },
    fauna_config::{
        default_loiter_radius, Diet, EcologyConfig, FaunaConfig, FaunaConfigHandle, GrazeConfig,
        HuntYield, ShoreRequirement, SizeClass, SpeciesDef, YieldAccounts, YieldAxis,
        DEFAULT_HUSBANDRY_DENSITY, NO_GRAZE_CAPACITY,
    },
    food::{classify_food_module, FoodModule},
    graze::GrazeRegistry,
    grid_utils::{
        hex_distance_wrapped, hex_neighbor, hex_neighbors_wrapped, hex_range_tiles,
        HEX_DIRECTION_COUNT,
    },
    hashing::FnvHasher,
    intensification::{
        interpolate, interpolate_built, CostScale, LadderConfig, LadderConfigHandle, RungDef,
        RungId, RungMovement, RungStanding, RungTrait, RungTraits, SizeTier, SourceKind,
        NEGLECT_NONE, NO_BUILD_GEAR, NO_CREW_ON_THIS_ACTIVITY, NO_NEGLECT_GRACE, NO_RUNG_BUILT,
        NO_RUNG_WORK_BANKED, NO_UPKEEP_DECAY, NO_UPKEEP_DEMAND, RUNG_COST_UNSCALED, RUNG_UNSTARTED,
    },
    mapgen::WorldGenSeed,
    orders::FactionId,
    resources::{
        CommandEventEntry, CommandEventKind, CommandEventLog, SimulationConfig, SimulationTick,
        StartLocation, TileRegistry,
    },
    systems::workers_needed_for_take,
};

/// RNG salt for per-turn immigration, kept distinct from the initial-spawn salt so the
/// two streams don't correlate.
const IMMIGRATION_SEED_SALT: u64 = 0xFA1A_B0B0;

/// RNG salt for per-turn herd graze-wander / loiter movement, distinct from the immigration
/// stream. Combined with `map_seed ^ tick ^ hash(herd.id)` so each herd's wander is deterministic
/// under rollback (mirrors `repopulate_fauna`'s seeding).
const HERD_MOVEMENT_SEED_SALT: u64 = 0x4D0E_9A17_C0FF_EE21;

/// XOR sub-seed salt for the **retreat** draw (`docs/plan_hunt_through_combat.md` §6.2), following
/// the repo's domain-subseed convention (cf. [`HERD_MOVEMENT_SEED_SALT`], `PALETTE_SEED_SALT`).
///
/// **The draw is seeded per EVENT, never taken from a shared stream**, and that is a hard
/// requirement rather than a style choice: a shared stream makes every draw order-dependent, so
/// adding or reordering one hunt shifts every downstream result and rollback stops reproducing.
/// Composed from `(map_seed, tick, herd, party)` by [`retreat_seed`], which is order-independent.
const RETREAT_SEED_SALT: u64 = 0x5CA7_7E12_D00D_1E55;

/// XOR sub-seed salt for the **fight's** strike draws, applied by [`HuntDraw::seed`] on top of the
/// retreat's own seed — so the two stochastic stages of one hunt draw from **independent** streams.
///
/// # Why one value cannot feed both stages
///
/// Every draw site here reseeds a *fresh* `SmallRng` from a `u64`; nothing hands one advancing stream
/// down the pipeline. So [`animals_that_stay`] and [`crate::combat::landed_strikes`] handed the *same*
/// `u64` do not take turns on one stream — they replay the **same underlying uniforms in the same
/// order**. The k-th retreat Bernoulli and the k-th strike Bernoulli then compare one uniform against
/// two thresholds, which makes *"animal k stayed"* and *"hunter k landed"* nested events rather than
/// independent ones, and the two counts become rank-correlated for every draw.
///
/// `docs/plan_hunt_through_combat.md` §4.7 asks for variance **binomial in force size**, which is a
/// statement about two independent stages: a party that reaches few animals *and* misses them is a
/// different distribution from one where the two coincide by construction. The defect is invisible at
/// a fight that lands every blow — and every blow lands with `attack / (attack + defense)` now, so
/// the fight always draws and the two stages must never share a stream.
const FIGHT_SEED_SALT: u64 = 0xF16E_5EED_C0DE_1A75;

/// RNG salt for the per-turn neglect-escape shed jitter (`docs/plan_fauna_neglect_escape.md` §3.1),
/// kept distinct from the movement/immigration streams so the shed's ±band doesn't correlate with a
/// herd's wander. Combined with `map_seed ^ tick ^ hash(herd.id)`, exactly like the movement RNG, so
/// the shed is deterministic under rollback (never a wall-clock `rand`).
const ESCAPE_SEED_SALT: u64 = 0x5CA9_E5CA_9EFE_A100;

/// **The whole-animal convergence floor** (`docs/plan_fauna_neglect_escape.md` §3.3): when an
/// under-contained herd's overage is `>= 1` animal, **at least one** animal leaves — otherwise a
/// shrinking overage rounds down to zero and the herd stalls one or two head over its labor capacity
/// forever. Named per the no-magic-numbers rule.
const MIN_ESCAPE_ANIMALS: f32 = 1.0;

/// Id prefix marking a **feral** wild-game group spawned by the neglect-escape shed
/// (`docs/plan_fauna_neglect_escape.md` §2.3). Deliberately **not** [`GAME_ID_PREFIX`]: player-caused
/// ferals must not count against `abundance.max_total_game` (which would both suppress the shed itself
/// and throttle later immigration — §5 item 2), so they carry their own prefix the immigration cap
/// scan skips.
const FERAL_ID_PREFIX: &str = "feral_";

/// Id prefix marking a short-range wild-game group (migratory herds use `herd_`). The
/// `abundance.max_total_game` cap applies to these groups only — both at initial spawn
/// (`placed.len()`) and per-turn immigration.
const GAME_ID_PREFIX: &str = "game_";

/// Id prefix marking a **predator pack** (Predators Phase 1a), distinct from both the short-range
/// `game_` groups and the migratory `herd_` walkers. Predators are seeded by their own
/// [`spawn_predators`] pass, so they do **not** count against `abundance.max_total_game` (which filters
/// on [`GAME_ID_PREFIX`]) and telemetry/tests can find them by this prefix.
const PREDATOR_ID_PREFIX: &str = "pred_";

pub const HERD_DENSITY_REFERENCE_BIOMASS: f32 = 8_000.0;

/// Discovery id for the faction-level **Herding** knowledge — the animal ladder's **rung-2** gate
/// (`docs/plan_intensification_ladder.md` §2a/§4.3), and the mirror of
/// `forage::CULTIVATION_DISCOVERY_ID`. Knowledge is **earned by doing**: working a **wild** herd under
/// a stewardship policy teaches it (`RungDef::knowledge_earned`, driven by the `animal:wild` rung's
/// `earns_knowledge`) — you learn to herd by managing wild herds. It gates the **`Tame`** verb.
/// Declared as a start-profile knowledge tag (`herding` → this id in
/// `data/start_profile_knowledge_tags.json`) purely so it is mappable; it is deliberately **not**
/// listed in any start profile's `starting_knowledge_tags`, so no faction starts knowing it.
///
/// **Herding no longer gates `Corral`** (the §4.3 reshuffle, slice 4): one knowledge per transition,
/// so rung 3 moved onto its own [`PENNING_DISCOVERY_ID`] and this one is `Tame`'s gate alone. The old
/// "mobile domestication stays ungated" asymmetry vs. Cultivation is likewise gone — both webs now
/// gate rung 2 on the knowledge rung 1 teaches. Next free id after `cultivation` (2003).
pub const HERDING_DISCOVERY_ID: u32 = 2004;

/// Discovery id for the faction-level **Penning** knowledge — the animal ladder's **rung-3** gate
/// (`docs/plan_intensification_ladder.md` §2a/§4.3), and the twin of
/// `forage::SEED_SELECTION_DISCOVERY_ID`.
///
/// **Earned by practising rung 2**: working a *pastoral* (tamed) herd under a stewardship policy
/// teaches it (`RungDef::knowledge_earned`, driven by the `animal:pastoral` rung's `earns_knowledge`)
/// — §4's rule exactly, *"you learn herding by managing wild herds; penning by managing tamed ones"*.
/// It gates the **`Corral`** verb (and, riding the same `animal:pen` rung, `ExtendPen`), which
/// **Herding** used to gate. Declared as a start-profile knowledge tag (`penning` → this id in
/// `data/start_profile_knowledge_tags.json`) purely so it is mappable, and deliberately **not**
/// listed in any start profile's `starting_knowledge_tags` — nothing on the ladder is start-granted.
///
/// **Knowledge is general; the husbandry ceiling is per-species** (§4.2): taming a `pastoral`-ceiling
/// Steppe Runner still teaches Penning — you just spend it on a boar, since the runner itself can
/// never be fenced. Next free id after `seed_selection` (2005).
pub const PENNING_DISCOVERY_ID: u32 = 2006;

/// **The discovery id of `selective_breeding`** (`start_profile_knowledge_tags.json`) - taught only
/// by keeping a Ranch-sized pen (the `animal:pen` rung's `size_tiers` entry), and the key of the pen's
/// `knowledge_gains`: holding it lifts the regrowth of every penned herd of the people that knows it.
pub const SELECTIVE_BREEDING_DISCOVERY_ID: u32 = 2023;

/// Coarse ecological health band derived from a group's biomass vs its carrying
/// capacity (thresholds in `EcologyConfig`). Surfaced to the client as an early
/// overhunting warning, and the seam the later domestication / industrialized-hunting
/// arc keys off (e.g. a long Sustain-follow on a `Thriving` herd → husbandry progress).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub enum EcologyPhase {
    /// At or above the stressed band — a healthy, self-sustaining group.
    #[default]
    Thriving,
    /// Depleted but above the collapse threshold — still able to recover if left alone.
    Stressed,
    /// Below the Allee threshold — non-viable and crashing to local extinction
    /// regardless of whether hunting continues (the point of no return).
    Collapsing,
}

impl EcologyPhase {
    /// Stable string key (also the snapshot `ecologyPhase` field).
    pub fn as_str(self) -> &'static str {
        match self {
            EcologyPhase::Thriving => "thriving",
            EcologyPhase::Stressed => "stressed",
            EcologyPhase::Collapsing => "collapsing",
        }
    }

    /// Parse the stable string key back into a phase (inverse of `as_str`; the rollback restore
    /// path). Unknown/empty strings resolve to the `Default` (`Thriving`).
    pub fn from_key(key: &str) -> Self {
        match key {
            "stressed" => EcologyPhase::Stressed,
            "collapsing" => EcologyPhase::Collapsing,
            _ => EcologyPhase::Thriving,
        }
    }
}

/// Classify a group's ecological phase from its biomass fraction of carrying capacity.
pub(crate) fn classify_ecology_phase(
    biomass: f32,
    cap: f32,
    ecology: &EcologyConfig,
) -> EcologyPhase {
    if cap <= 0.0 {
        return EcologyPhase::Collapsing;
    }
    let frac = biomass / cap;
    if frac < ecology.collapse_fraction {
        EcologyPhase::Collapsing
    } else if frac < ecology.stressed_fraction {
        EcologyPhase::Stressed
    } else {
        EcologyPhase::Thriving
    }
}

/// A herd's per-turn movement mode (graze-wander + loiter-then-migrate, `advance_herds`).
/// Game groups graze-wander their local cluster forever; migratory groups alternate loitering near
/// a route anchor and a directed 1-hex/turn migration to the next anchor. See
/// `docs/plan_wildlife_hunting_overlay.md` "Herd Movement".
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum RoamState {
    /// Wild game (`Big`/`Small`): permanent graze-wander toward the current cluster waypoint.
    GrazeWander,
    /// Migratory: loitering near the current anchor for `turns_left` more turns.
    Loiter { turns_left: u32 },
    /// Migratory: a directed leg toward the next anchor at 1 hex/turn, no grazing pause.
    Migrate,
}

/// Stable string keys for `RoamState`, paired with [`RoamState::from_mode`] so the mapping between
/// the live enum and its string spelling lives in one place.
const ROAM_MODE_GRAZE_WANDER: &str = "graze_wander";
const ROAM_MODE_LOITER: &str = "loiter";
const ROAM_MODE_MIGRATE: &str = "migrate";

impl RoamState {
    /// Stable string key for the movement mode (inverse of [`RoamState::from_mode`]).
    pub fn mode_key(self) -> &'static str {
        match self {
            RoamState::GrazeWander => ROAM_MODE_GRAZE_WANDER,
            RoamState::Loiter { .. } => ROAM_MODE_LOITER,
            RoamState::Migrate => ROAM_MODE_MIGRATE,
        }
    }

    /// The loiter countdown (`0` for graze-wander / migrate).
    pub fn loiter_turns_left(self) -> u32 {
        match self {
            RoamState::Loiter { turns_left } => turns_left,
            _ => 0,
        }
    }

    /// Reconstruct from the stable string key + loiter countdown (rollback restore; inverse of
    /// `mode_key` + `loiter_turns_left`). Unknown/empty keys resolve to `GrazeWander`.
    pub fn from_mode(mode: &str, loiter_turns_left: u32) -> Self {
        match mode {
            ROAM_MODE_LOITER => RoamState::Loiter {
                turns_left: loiter_turns_left,
            },
            ROAM_MODE_MIGRATE => RoamState::Migrate,
            _ => RoamState::GrazeWander,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Herd {
    pub id: String,
    pub label: String,
    /// Species display name (also the snapshot `species` string; drives the client
    /// icon via keyword match). Sourced from the data-driven `fauna_config.json`.
    pub species: String,
    /// Coarse size band (snapshot `size_class`); lets the client offer the right verbs.
    pub size_class: SizeClass,
    /// Sparse anchor list (was a dense per-turn path). Game: the small local cluster it wanders;
    /// migratory: the loiter anchors a migration cycles through. `step_index` is the current one.
    pub route: Vec<UVec2>,
    pub step_index: usize,
    /// Live position — walked one hex per move by `advance_herds` (no longer `route[step_index]`).
    pub current_pos: UVec2,
    /// **Where the herd stood at the end of the turn before** - stamped at the top of `advance_herds`,
    /// before the herd moves. What a battle's surprise rule reads (`battle::is_surprised`): sight is
    /// judged at the end of the previous turn, so the attacker's position then, never its position now.
    pub previous_pos: UVec2,
    /// Grazing pause countdown (graze-wander cadence); moves only when this hits 0.
    pub dwell_remaining: u32,
    /// Current movement mode (graze-wander for game, loiter/migrate for migratory).
    pub roam: RoamState,
    /// Next intended hex (client heading arrow): the tile a `Migrate` leg heads to next, else `None`
    /// (loitering/grazing herds show no arrow).
    pub next_pos: Option<UVec2>,
    pub biomass: f32,
    /// Per-species carrying capacity (= table biomass max) that biomass regrows toward.
    pub carrying_capacity: f32,
    /// Per-species **fodder demand per unit biomass** (Grazing Phase 2b-i), cached from the
    /// `SpeciesDef` at spawn exactly as `carrying_capacity` is. Each turn a mobile herd draws
    /// `fodder_per_biomass × biomass ÷ density gain` graze from the tiles in its range (`advance_herd_grazing`).
    /// `0.0` for a non-grazing species. **Inert on carrying capacity this slice** — the eating only
    /// draws the graze layer down (visible on the pasture overlay); `K` is still the species constant.
    pub fodder_per_biomass: f32,
    /// Per-species **wild logistic regrowth rate** (Grazing Phase 2b-ii), cached from the `SpeciesDef`
    /// at spawn (mirroring `fodder_per_biomass`), resolved via `SpeciesDef::regrowth_rate_or` so a row
    /// that omits it falls back to `fauna.ecology.regrowth_rate`. [`herd_ecology`] folds it into the
    /// herd's **wild** ecology (fast small game breeds hot, slow megafauna cold); a domesticated
    /// (pastoral) or penned herd ignores it and keeps its rung's own faster `r`. Rewound by rollback with
    /// the rest of the cloned registry (sim-side only — not on the client wire).
    pub regrowth_rate: f32,
    /// **The biomass of ONE animal** ([`crate::fauna_config::SpeciesDef::body_mass`]), cached from the
    /// `SpeciesDef` at spawn exactly as `regrowth_rate` / `fodder_per_biomass` are. The quantum every
    /// hunt take is floored to ([`quantise_animal_take`]): a herd holds `biomass / body_mass` animals,
    /// **derived on demand, never stored** — biomass stays the authoritative stock.
    ///
    /// Rewound by rollback with the rest of the cloned registry (sim-side only — not on the client
    /// wire) so a restored herd keeps its quantum rather than reading `0` and being stripped whole in
    /// one turn.
    pub body_mass: f32,
    /// **The kill-credit accumulator** — biomass a hunting **party** has *earned toward its next
    /// whole animal* but not yet spent, in `[0, biomass]`.
    ///
    /// **THE RESIDENT BAND NO LONGER BANKS** (`docs/plan_harvest_floor.md` §1). Its ceiling is
    /// [`hunt_escapement_ceiling`], a **stock** — the biomass standing above the floor — and banking a
    /// stock compounds it: the herd would offer its whole surplus every turn *plus* everything it had
    /// already handed over. The accumulator that role needed is the herd's own standing biomass, which
    /// crosses one `body_mass` on exactly the cadence the bank used to meter.
    ///
    /// **Nor is it what a sub-body REACH banks in.** Since [`animals_engaged`] became a plain
    /// `w × engage_rate`, a crew below `1 / engage_rate` engages a *fraction* of an animal and would
    /// floor to nothing every turn — but the quantity that has to carry between those turns is the
    /// party's **fight progress**, which [`crate::combat::DamageLedger`] on [`Herd::wounds`] already
    /// banks, one accumulator for every party working the herd. Restoring a second bank here would
    /// meter the same wait twice.
    ///
    /// Its one remaining writer is the hunting **expedition** (`systems::expedition_take_biomass`),
    /// where it banks a different quantity: the *party's* per-turn processing throughput, metering
    /// **when** the next whole animal is ready for a body heavier than one turn's work. That bank is
    /// capped at the herd's standing surplus, so it can never fund a kill below the raid's floor.
    ///
    /// Authoritative sim state — rewound by rollback with the cloned registry (sim-side only, not on
    /// the client wire), so a rollback rewinds a herd's progress toward its next kill rather than
    /// resetting the wait.
    pub hunt_credit: f32,
    /// **How far up the husbandry ladder this herd's species can climb** (Grazing 2d-δ), cached from
    /// the `SpeciesDef` at spawn (mirroring `regrowth_rate` / `fodder_per_biomass`). Gates the three
    /// husbandry seams without re-resolving config: taming accrual + the `tame` command (a `Wild` herd
    /// never tames), and the `corral` / `extend_pen` paths (only a `Pen` herd pens).
    /// Rewound by rollback with the cloned registry and exported as `husbandryCeiling`.
    pub husbandry_ceiling: Option<RungId>,
    /// Coarse health band (Thriving/Stressed/Collapsing), recomputed each turn from
    /// biomass vs `carrying_capacity`. Surfaced to the client and the domestication hook.
    pub ecology_phase: EcologyPhase,
    /// **THE HERD'S ONE POSITION ON THE ANIMAL BRANCH**, in work units, cumulative across every rung
    /// (`docs/plan_standing_upkeep.md` §2.8/§4.10) — the animal twin of
    /// [`crate::forage::ForagePatch::ladder_position`].
    ///
    /// # It replaced TWO unconnected meters, and that is what let the rung interpolate
    ///
    /// A herd used to carry `domestication_progress`/`domestication_cost` and
    /// `corral_progress`/`corral_cost` as four independent numbers. Nothing related them, so every
    /// payout had to ask a **boolean** — `is_corralled()`, else `is_domesticated()`, else wild — and a
    /// herd one work unit short of tame paid exactly what a wild one paid. §4.10 landed the
    /// one-position model on the plant web and skipped this one; this is that restructure, arriving
    /// late.
    ///
    /// **Read through [`Self::standing`], never raw.** The position is a coordinate; the standing is
    /// what it *means*, and it is stamped on the same write so no call site re-derives it.
    ladder_position: f32,
    /// **WHAT THE POSITION MEANS** — held rung, rung being raised, and how far into it
    /// ([`RungStanding`]), re-derived on every [`Self::set_ladder_position`] so the pair can never be
    /// half-written. The `credit` term is already zeroed for an `on_completion` rung, which is what
    /// keeps `animal:pen` a step while `animal:pastoral` slides.
    standing: RungStanding,
    /// **WHAT TAMING THIS SPECIES COSTS, AS A MULTIPLE OF THE RUNG'S OWN `work_cost`** — the species'
    /// `taming_cost_multiplier`, stamped at spawn beside [`Self::body_mass`] and
    /// [`Self::husbandry_ceiling`] and for the same reason: the herd must be able to resolve its own
    /// [`Self::standing`] from a ladder alone, and a per-species price is not in the ladder.
    ///
    /// A Steppe Runner's `animal:pastoral` boundary sits at 250 work units where an aurochs' sits at
    /// 50, so a ladder-wide reading would put every herd's rung edges in the wrong place.
    pub taming_cost_multiplier: f32,
    /// Faction tending/owning this group — `Some` from the **first** `Tame` accrual
    /// ([`Self::accrue_domestication`] records it before any work is banked), and cleared only
    /// when a managed herd sheds its last animal. So it is *not* a reading of
    /// [`Self::ladder_position`]: a herd one work unit up the pastoral rung already has an owner,
    /// and an owner is what puts it in the managed set (`is_corralled() || owner.is_some()`) that
    /// pays keeping and sheds.
    pub owner: Option<FactionId>,
    /// **The band whose work last advanced this herd's build meter** (Tame, Corral, a pen's
    /// extension) — set by the labor pass beside the owner, so a foreign build can be named by band.
    pub builder_band: Option<crate::components::BandId>,
    /// Corral (Rung 1c): the tile a **penned** herd is fixed at, or `None` for a mobile herd.
    /// `Some` = the herd does NOT roam (`advance_herds` skips its movement — it stays put) and is
    /// paid its keeper **place-local** at the higher corral rate (via the tending Hunt assignment in
    /// `advance_labor_allocation`), not the mobile even-split husbandry yield. Only a *domesticated*
    /// herd whose owner knows **Penning** can be corralled (`corral` command). Authoritative sim state —
    /// rewound by rollback with the cloned registry. The animal mirror of a cultivated patch being a
    /// fixed tended patch;
    /// contrast the deliberate asymmetry — an *un*corralled domesticated herd stays mobile
    /// (pastoralism travels with the band).
    pub corralled_at: Option<UVec2>,
    /// **The pen's footprint radius** (Grazing 2d) — the hex range, centred on `corralled_at`, of the
    /// *fenced land* a penned herd grazes and derives its `K` over (`hex_range_tiles(corralled_at,
    /// pen_radius)`). `0` = today's single tile; each ring the `ExtendPen` command (2d-β) works off
    /// raises it. Read by **all** the pen-footprint logic (K, grazing, the pasture share of the feed,
    /// the wire count) so β only has to grow it. Authoritative sim state — rewound by rollback with the cloned
    /// registry.
    pub pen_radius: u32,
    /// **WHERE THE PEN WILL GO** - the tile [`choose_pen_site`] picked when a Corral was queued: the
    /// best-grazing land within the keeping band's work range, not wherever the herd happens to
    /// stand. A herd is penned in one place, so one band holds its Corral and the site is that
    /// band's. Set at queue time, read by every projection of the pen's footprint
    /// ([`herd_footprint_at`]), consumed by [`Self::corral_at`] (which pens the herd there and clears
    /// it) and cleared when the Corral leaves the queue ([`cancel_dropped_rings`]). `None` = no
    /// Corral queued. Authoritative sim state, rewound by rollback with the cloned registry.
    pub pen_site: Option<UVec2>,
    /// **THE REGROWTH MULTIPLIER THE OWNER'S LESSONS GIVE THIS HERD'S MANAGED `r`** - the product of
    /// every `knowledge_gains` entry (on the rungs the herd holds) whose lesson the owning people
    /// holds, `1.0` for a herd nobody owns or whose owner knows none. Stamped at the head of each Logistics
    /// fauna chain by [`stamp_breeding_gains`] (so a lesson the Population stage taught reaches
    /// that turn's regrowth and the capture alike) and read by the ONE managed-rate function
    /// ([`rung_regrowth_rate`]), so the ecology, the forecast and the quotes agree. Authoritative
    /// sim state, rewound with the registry.
    pub breeding_gain: f32,
    /// Pen-**extension** build progress **in absolute work units** for the in-flight ring (the
    /// `ExtendPen` labor ladder, 2d-β), accrued each turn the keeper tends an *extending* pen at that
    /// crew's own work output; at [`Self::pen_extend_cost`] the ring completes (`pen_radius += 1`,
    /// this meter and its cost reset, `pen_extending` clears). Authoritative sim state, alongside
    /// `pen_radius`.
    ///
    /// **It is not a `0..1` fraction** — it was one before `docs/plan_standing_upkeep.md` §4.8 priced
    /// improvements in work — so it is exported as `penExtendProgress` **together with its
    /// denominator** `penExtendCost`, and a "Fencing N%" badge is the quotient of the two. A ring
    /// rides the *same* `animal:pen` rung as the pen it widens, so its cost cannot drift from the
    /// initial build's.
    pub pen_extend_progress: f32,
    /// **What the in-flight fence ring costs, in work units** — the `animal:pen` rung's own
    /// `work_cost`, stamped when the ring is worked. Reset with the meter when a ring completes.
    pub pen_extend_cost: f32,
    /// **HOW MUCH OF ITSELF THIS HERD IS COMMITTED TO STANDING OUTPUT** — `f ∈ [0, 1]`, the milk /
    /// eggs / wool half (`docs/plan_pen_standing_yield.md` §1). The meat take is the existing take
    /// `× (1 − f)`; the standing yield is the species' per-head rates `× head count × f ×
    /// rung_fraction`.
    ///
    /// **`0.0` is today's all-meat behaviour, byte for byte** — nothing changes until a player
    /// commits, which they do by paying for a [`crate::components::BuildJob::SetHerdOutput`] job.
    ///
    /// At `f = 1` the herd is taken from not at all, so it rides at `K` and its surplus births are
    /// self-limiting: **the cull IS the meat take**, and moving `f` below `1` is how it is performed.
    /// There is no separate culling mechanism and none is needed.
    ///
    /// **ONE fraction, not one per output.** A herd that gives milk *and* wool gives both at `f`,
    /// because only meat trades off — only meat is paid for by killing the animal, and a shorn sheep
    /// is still milked. Splitting `f` per output would model a tradeoff that does not exist.
    ///
    /// Authoritative sim state — rewound by rollback with the cloned registry.
    pub standing_output_fraction: f32,
    /// **THE FRACTION THE PLAYER HAS ORDERED AND IS PAYING FOR**, `None` when no commitment is in
    /// flight — the `SetHerdOutput` job's twin of [`Self::pen_extending`], carrying its target rather
    /// than only a flag because *what* was ordered is the whole of what the job delivers.
    ///
    /// One field rather than a `bool` beside a target for the reason this file states everywhere
    /// else: two statements of one fact can drift. `is_some()` **is** the in-flight test.
    pub standing_output_target: Option<f32>,
    /// Output-**recommit** build progress in absolute work units for the in-flight
    /// [`Self::standing_output_target`], accrued exactly as [`Self::pen_extend_progress`] is; at
    /// [`Self::output_recommit_cost`] the job completes and the target becomes the live fraction.
    pub output_recommit_progress: f32,
    /// **What the in-flight commitment costs, in work units** — the herd's *current* rung's
    /// `build.work_cost` scaled by `husbandry.output_recommit_work_fraction`, stamped when the job
    /// is worked so the meter always ships with the denominator it completes against. Reset with the
    /// meter on completion.
    pub output_recommit_cost: f32,
    /// **How many more turns a build on this herd needs, at the crew, floor and kit that worked it
    /// this turn** — stamped by the labor arm (Tame or Corral) and published as
    /// `HerdTelemetryState.buildTurnsRemaining`.
    ///
    /// **It is a PROJECTION when nothing is being built** — the same rule `corralYield` beside it
    /// follows, and for the same reason: the pre-commit Corral row is by definition looking at a herd
    /// nobody is penning yet. With a verb in
    /// flight it is [`crate::intensification::build_turns_remaining`] on the running meter; with none
    /// it is [`crate::intensification::LadderConfig::projected_build_turns`] on the rung this herd
    /// would climb next.
    ///
    /// `None` = **no estimate**, and it means there is genuinely no answer: the herd is penned (the
    /// top of the animal ladder), the next rung's own ceiling/knowledge/ownership gates refuse it for
    /// this faction, or the crew produced nothing and a running build is stalled. The client cannot
    /// compute any of it (it holds neither the crew's output, nor the floor multiplier, nor the kit),
    /// so the sim answers — the *sim answers, the client does no arithmetic* discipline. Transient
    /// per-turn scratch on
    /// `tamed_this_turn`'s cycle: written in Population, cleared by `advance_husbandry` the next turn.
    /// `None` is the wire's [`sim_schema::NO_BUILD_TURNS_ESTIMATE`],
    /// [`crate::intensification::BuildTurns::Holding`] its [`sim_schema::BUILD_METER_HOLDS`] and
    /// [`crate::intensification::BuildTurns::Rotting`] its [`sim_schema::BUILD_METER_ROTS`] — see
    /// `ForagePatch::build_turns_remaining` for why the three are separate answers.
    pub build_turns_remaining: Option<crate::intensification::BuildTurns>,
    /// **What the keepers' TOOLS ADD to this herd's running build, per turn**, in work units —
    /// [`crate::intensification::gear_work_supply`] over the pool, published as
    /// `HerdTelemetryState.buildWorkFromGear`.
    ///
    /// **It is an ADDEND on the pool's output, never a deduction from the job**
    /// (`docs/plan_standing_upkeep.md` §4.8) — a `Tame` costs its species' whole
    /// `work_cost × taming_cost_multiplier` with handling gear and without.
    ///
    /// [`crate::intensification::NO_BUILD_GEAR`] when no build is in flight or the crew left the
    /// handling gear at camp. Transient per-turn scratch on [`Self::build_turns_remaining`]'s cycle,
    /// and for its reason: the kit is re-read every turn, so no state may record *"this build was
    /// geared"*.
    pub build_work_from_gear: f32,
    /// **THE ESTIMATE-PASS STAMP** — `ESTIMATE_PASS_RAN` (`systems::labor`) once the estimate
    /// pass has dated a declared build on this source this turn, else
    /// [`crate::intensification::NOT_IN_ANY_BUILD_QUEUE`] (`-1`, the neutral). It is what separates
    /// "no pass has run for this build yet" from "the pass ran and had no number"
    /// (`docs/plan_standing_upkeep.md` §4.6b).
    ///
    /// **It rides the same winner as [`Self::build_turns_remaining`] and
    /// [`Self::build_work_from_gear`]** — the three are read as one set, so a date from one band
    /// beside another band's stamp would be two answers pretending to be one.
    ///
    /// Transient per-turn scratch on [`Self::build_turns_remaining`]'s cycle, and for its reason.
    pub build_queue_position: i32,
    /// **WHY THE BAND'S BUILDERS ARE STUCK ON THIS HERD** — the plant twin's rationale in full is on
    /// [`crate::forage::ForagePatch::build_blocked_reason`]. The conjunct of the rung's own gate that
    /// refused ([`crate::intensification::BuildGate`]), or
    /// [`crate::intensification::BuildGate::Open`] (wire key `""`) when this herd is not a blocked
    /// build.
    ///
    /// **The animal web is where the sentinel bites hardest**: an unkept flock's suppressed regrowth
    /// pins it at the hunters' floor, so the `Tame`'s escapement gate never reopens and nothing on
    /// the build line can move it (`.claude/rules/core_sim/husbandry.md` → "THE REGROWTH SUPPRESSION
    /// CLOSES A LOOP").
    ///
    /// Transient per-turn scratch on [`Self::build_turns_remaining`]'s cycle, and for its reason.
    pub build_blocked_reason: crate::intensification::BuildGate,
    /// **WHERE THE QUEUED ENTRY IS TAKING THIS SOURCE** — the destination rung, `None` when no band
    /// has queued it (`docs/plan_standing_upkeep.md` §2.8). The entry retires when the source reaches
    /// this rung's **top**, not when an intermediate rung fills.
    ///
    /// Transient per-turn scratch on [`Self::build_turns_remaining`]'s cycle, and for its reason.
    pub build_destination: Option<crate::intensification::RungId>,
    /// **THE LEGS THE ENTRY STILL HAS TO LAY**, in climb order, first-incomplete first, each with its
    /// own **chained** turns ([`crate::intensification::BuildLeg`] plus the chain the publish pass
    /// stamps). Empty when the source is not queued, or has already arrived.
    ///
    /// Transient per-turn scratch on [`Self::build_turns_remaining`]'s cycle, and for its reason.
    pub build_legs: Vec<crate::intensification::PublishedBuildLeg>,

    /// **The `ExtendPen` "extending" state** (2d-β): `true` while a keeper is fencing the next ring
    /// (`pen_extend_progress` accruing, the harvest dipped to `corralling_yield_fraction`), the animal
    /// mirror of a herd's under-construction `corral_progress`. Set by the `ExtendPen` command, cleared
    /// when the ring completes. A rollback rewinds an in-flight extension rather than stranding a
    /// half-progress meter that never completes.
    pub pen_extending: bool,
    /// **The herd's biomass at the START of this turn, before Logistics regrowth** — captured at the
    /// top of [`regrow_biomass`].
    ///
    /// **It is the basis every `sustainable_yield` PROJECTION is taken on**, never a take: the take
    /// runs *after* regrowth, so evaluating a constant-*catch* rate at the current (grown) biomass
    /// takes slightly more than the herd actually grew (`regen(B_post) > regen(B_pre)`) — a slow leak
    /// that drifts a below-`K/2` herd *down* instead of letting it recover. Its readers are
    /// [`hunt_forecast`]'s rung payoffs (`managed_yield` / `pastoral_yield`) and the forward
    /// projections' Sustain-rate basis.
    ///
    /// **The take path stopped reading it** when the harvest floor made every stance constant
    /// escapement ([`hunt_escapement_ceiling`]): `B − floor·K` is the stock standing above the floor
    /// whenever it is measured, so there is no leak for a pre-regrowth basis to correct.
    ///
    /// Re-stamped every turn at the top of `regrow_biomass`, so it is never more than one turn old;
    /// sim-side only — not on the client wire. Defaults to `biomass` at construction so a herd that has
    /// never regrown reads a sane pre-regrowth value.
    pub biomass_before_regrowth: f32,
    /// **The biomass predators drew off this herd this turn** (`advance_predation`, Logistics) — the
    /// drain that sits between the regrowth stamp and the band's take, and so the reason
    /// [`Self::growth_this_turn`] reads smaller than the herd grew. Reset where
    /// `regrow_biomass` re-stamps [`Self::biomass_before_regrowth`], so the two describe the same
    /// turn. It exists so a build refused for want of room can say *"wolves ate the growth"* rather
    /// than blame the player's floor (`BuildGate::PredatorsAteGrowth`).
    pub predator_eaten_this_turn: f32,
    /// The predator species KEY (`fauna_config.json`'s `species` key, e.g. `wolf`) that took the
    /// largest share of [`Self::predator_eaten_this_turn`]; the first met in `HerdRegistry` order on
    /// a tie. `None` when nothing preyed on the herd this turn.
    pub predator_eaten_by: Option<String>,
    /// **How hungry a wild carnivore is** (Predators Phase 4): `clamp(1 - reachable_prey / demand,
    /// 0, 1)`, written by `advance_predation` each turn — `0` well fed (its game meets its needs),
    /// `1` starving (none in reach). Always `0` for a herbivore and for a carnivore with no demand.
    /// Saved with the herd.
    pub hunger: f32,
    /// **The camp a pack has set off for** (Predators Phase 4): set by `roll_predator_raids`, read by
    /// the movement dispatch (walk to the camp, ignore the watched ring) and by the battle gate (a
    /// battle opens only against a pack set off for that band). Cleared when the battle ends or the
    /// band is gone. Saved with the herd.
    pub raid_target: Option<BandId>,
    /// Transient per-turn scratch: the graze biomass this herd actually drew from its footprint this
    /// turn (`advance_herd_grazing`, Logistics), read the same turn by the hay settlement in
    /// `advance_labor_allocation` (Population). For a penned herd it is what the fenced footprint fed
    /// the pen; for a tamed herd it is what its roam range fed it. Hay is asked for the remainder
    /// ([`herd_eats_hay`]); a pen's shortfall starves the herd — **the keeper's larder is not asked**,
    /// because human food is not animal feed. Recomputed each turn; sim-side only — not on the client
    /// wire.
    pub footprint_intake: f32,
    /// Transient per-turn scratch: the share of a penned herd's feed its footprint covered last FEED
    /// (`footprint_intake / (fodder_per_biomass × biomass ÷ density gain)`, clamped `[0, 1]`; Grazing 2d §2.3). `1.0`
    /// = the pasture feeds the pen for free; `0.0` = a barren footprint must be fed entirely on hay,
    /// and starves for whatever the hay does not cover. Exported as `penPastureFraction`, and it is
    /// the LAND half of the feed split — hay is the rest ([`Self::fodder_draw`]), in the same fodder
    /// units, against the same `fodder_per_biomass × biomass ÷ density gain` demand. `0.0` for a wild herd; a tamed herd's
    /// range plays the footprint's part.
    pub pen_pasture_fraction: f32,
    /// Transient per-turn scratch: the hay this pen or tamed herd drew from its keeper band's `FODDER`
    /// store last FEED (Flora Roster F3, §5.2), in fodder units. Written by `advance_labor_allocation`
    /// (Population); `0.0` for a wild herd, a store holding no hay, or a herd whose grass already fed it. Exported as `fodderDraw` — with
    /// [`Self::pen_pasture_fraction`] it is the whole of the feed split ("fed by pasture NN% · hay
    /// X.X"), both in fodder units against one demand. Recomputed each turn — it records what was
    /// drawn, while the hay itself lives in the keeper's `LocalStore`.
    pub fodder_draw: f32,
    // **RETIRED: `pen_hay_need`** — the hay a pen needed per turn, `max(0, fodder_per_biomass ×
    // biomass − footprint_intake)`, stamped here by the corral arm and exported as `penHayNeed`. It
    // was **write-only on both sides**: the client rendered [`Self::pen_fodder_shortfall`] below
    // (*how much MORE* the pen needs, which is the number a player acts on), and the sim's own two
    // readers of the quantity — that shortfall and the band's `last_fodder_need` roll-up — take it
    // from the settlement's local `hay_need` on the same pass rather than from a stamped field. So
    // the quantity is still computed and still summed; only the copy on the herd is gone, and
    // `penHayNeed` is off the wire.
    /// Transient per-turn scratch: **how much more fodder this pen needs per turn** —
    /// `max(0, hay_need − fodder_draw)`, in fodder units, where `hay_need` is the gap the pen's own
    /// fenced footprint leaves (`max(0, fodder_per_biomass × biomass ÷ density gain − footprint_intake)`). Written
    /// by the corral-tend branch of `advance_labor_allocation` (Population) on the **same pass** as
    /// both its terms, so the difference can never describe a different turn from them. Exported as
    /// `penFodderShortfall`.
    ///
    /// **It is the readout number, and the only one of the pair published.** The gap is what the
    /// *land* leaves and [`Self::fodder_draw`] is what the keeper actually carried in; this is what
    /// is still missing, which is the figure the player acts on — a pen row states *"40% pasture · 7%
    /// fodder · needs 11.3 more/turn"* rather than making a reader subtract two numbers on the same
    /// line.
    ///
    /// **A fixed footprint under a growing herd is a rising shortfall**, which is the slow trap it
    /// surfaces in advance: a pen's carrying capacity is fixed and its herd is not, so a pen that
    /// feeds itself today becomes hay-dependent long before any animal dies of it.
    ///
    /// With an empty `FODDER` store the draw is nothing and the shortfall is the herd's *whole* need —
    /// the case where the herd is dying and the remedy is hay, which is precisely the case this field
    /// exists for.
    ///
    /// **Clamped at zero.** `settle_pen_hay` never settles a pen more hay than its own gap, so the
    /// difference is non-negative by construction; the clamp is against the
    /// `Scalar` quantisation of the draw, which can round a fully-served pen's take a
    /// fraction of a unit above its own need. `0.0` for an unpenned herd and for a pen its own
    /// footprint feeds.
    pub pen_fodder_shortfall: f32,
    // **RETIRED: `pen_larder_bill` and `pen_hay_food`** — the two FOOD-unit terms of the old
    // three-way feed split (`gross × pen_pasture_fraction + pen_hay_food + pen_larder_bill == gross`).
    // Both existed only to price a pen's feed in the units the PEOPLE eat in: the larder bill was the
    // human food a keeper handed its livestock, and `pen_hay_food` was hay converted into the food it
    // *displaced* from that bill. A pen is fed grass and hay and nothing else now, so the feed split
    // is `footprint_intake + fodder_draw` against `fodder_per_biomass × biomass ÷ density gain` — one quantity in one
    // unit, and [`Self::pen_pasture_fraction`] is the whole of the land/hay share the client needs.
    /// Transient per-turn scratch: the **sustained fodder inflow** in range of this pen's (or tamed
    /// herd's) keeper band
    /// — the per-turn hay output of the band's fodder Fields (Flora Roster F3, §5.3). Written *after*
    /// the assignment loop in `advance_labor_allocation` (Population) and read the **next** turn by
    /// `ecological_carrying_capacity` (Logistics) as the `K_pen` fodder-flow term. It is the **flow**,
    /// deliberately NOT the store's **stock**: raising `K` off a built-up buffer would spike K → the
    /// herd grows → the store empties → K collapses → starvation, an oscillation. The flow is what the
    /// farming sustainably delivers, so the loop settles. `0.0` for a wild herd or one no hay
    /// reaches; sim-side only — not on the client wire (the *draw* it produces rides `fodderDraw`).
    /// Split evenly across the pens and tamed herds a band keeps.
    pub fodder_delivery_rate: f32,
    /// Transient per-turn flag: a Hunt assignment tended this corralled herd this turn (set in
    /// `advance_labor_allocation`, Population). `advance_husbandry` (Logistics, the *next* turn —
    /// Logistics runs before Population) reads it: a corralled herd tended this turn is spared, an
    /// untended one **escapes** (reverts to mobile). Mirrors `ForagePatch::tended_this_turn`. **Not**
    /// on the client wire (derived), but it **does survive a rollback**: the checkpoint clones the
    /// whole `HerdRegistry` (`SimState::herds`), so a restored pen resumes with exactly the tended flag
    /// it was captured with. That is what keeps the first post-restore Logistics escape pass — which
    /// runs before the labor arm can re-mark a pen its keeper is tending — from escaping a pen a keeper
    /// tends every turn (which would clear `corralled_at`/`pen_radius` and throw away the whole
    /// rebuild).
    pub corralled_tended_this_turn: bool,
    /// Transient per-turn flag: the fraction of the pen's **feed** demand its grass and hay covered
    /// last turn — `(footprint_intake + fodder_draw) / (fodder_per_biomass × biomass ÷ density gain)`, clamped
    /// `[0, 1]`; `1.0` = fully fed, and the value when nothing was demanded. **One quantity in one
    /// unit**: it used to add a fodder-unit land share to a food-unit larder payment, which is how
    /// human food came to be animal feed at all.
    /// Written by the corral-tend branch of `advance_labor_allocation` (Population) and read one turn
    /// later by `advance_husbandry` (Logistics), which **starves** an underfed pen — the same
    /// deliberate one-turn lag as `corralled_tended_this_turn`, and reset to `1.0` after reading.
    /// Exported as `penFedFraction`.
    pub pen_fed_fraction: f32,
    /// Transient edge-gate for the starving-pen feed line: `true` while the herd is *already known* to
    /// be starving, so `advance_husbandry` announces the famine **once** on the turn it starts rather
    /// than every turn it continues. Cleared when the pen is fed again (so a *second* famine is
    /// announced afresh). Off the client wire — the *notice* is what the player sees, not the gate —
    /// and a rollback rewinds the gate rather than re-announcing a famine already reported.
    pub pen_starving: bool,
    /// **Was this herd actively TAMED this turn** — set by the `Tame` arm of
    /// `advance_labor_allocation`, read by `advance_husbandry` to spare it from `decay_domestication`.
    /// The animal twin of `ForagePatch::tended_this_turn`, with the same **deliberate one-turn lag**
    /// (Logistics reads what Population wrote last turn) and the same rule: a herd under active taming
    /// neither goes feral nor bleeds its partial progress, so the investment accrues at the **full**
    /// crew output rather than net-of-decay. It is set even when a gate lapses mid-run
    /// (mirroring the plant side) — a crew that showed up and worked keeps the herd from reverting.
    ///
    /// Distinct from a plain hunt at any other policy: a Sustain hunt *harvests* a herd, it does not
    /// tame it, so it must not hold the taming meter up.
    ///
    /// Cleared every turn in `advance_husbandry` after it is read, so it can never go stale; sim-side
    /// only — not on the client wire.
    pub tamed_this_turn: bool,
    /// **The hysteresis-stabilized herder requirement** — the remembered `herders_needed` for a
    /// *managed* herd (`0` for a wild one). The raw `ceil(animals / animals_per_herder)` flickers ±1
    /// every turn when a Sustain-hunted herd's biomass breathes across an `animals_per_herder`
    /// multiple (the lumpy whole-animal kill), trapping the player in a "staff all 1 / staff all 2"
    /// churn that costs them their tameness. This field breaks the flicker with an **asymmetric
    /// deadband** ([`Herd::stabilize_herders_needed`], run every turn in [`advance_husbandry`]):
    /// **up immediately** (under-herding is harmful), **down only once the herd has clearly shrunk**
    /// below the lower rung's ceiling by more than `animals_per_herder ×
    /// husbandry.herders_hysteresis_fraction`. So a herd bumped to 2 holds at 2 across a one-animal
    /// dip and drops only on a genuine multi-band fall.
    ///
    /// It is **the source every consumer reads** ([`herd_herders_needed`] → the `herded_fraction`
    /// decay, and the `herdersNeeded` snapshot field). **Authoritative sim state** (like
    /// `corral_progress`), so a rollback restores the remembered requirement rather than
    /// re-flickering for a turn. `0` also means "not yet stabilized" — a freshly-tamed or
    /// newly-spawned managed herd, for which [`herd_herders_needed`] falls back to the raw ceil
    /// until the next `advance_husbandry` seeds this.
    pub herders_needed: u32,
    /// **Edge-gate for the under-herded feed line** (neglect-escape slice 2,
    /// `docs/plan_fauna_neglect_escape.md` §4 item 1): `true` while the herd is *already known* to be
    /// under-contained — too few herders to hold all its animals, so it is shedding this turn. Set on
    /// the `false → true` transition (`advance_husbandry` fires the notice **once**), cleared the turn
    /// it recovers (fully staffed / no overage) so a later relapse re-announces. The herder-shortfall
    /// twin of `pen_starving`, and like it a rollback rewinds the edge rather than re-firing the
    /// notice.
    pub under_herded: bool,
    /// **How many consecutive turns this managed herd's keepers have failed to hold it** — the
    /// neglect counter the shed is gated on, and the exact twin of `ForagePatch::neglect_turns`.
    /// Reset to [`NEGLECT_NONE`] on any turn the herd's upkeep requirement is met (its assigned
    /// herders reach `herders_needed`, i.e. `herded_fraction == FULLY_HERDED`) **and on any turn it is
    /// not a managed herd at all** — a wild herd is nobody's to neglect. Incremented on every other
    /// turn.
    ///
    /// **Damage the engaged animals are carrying from earlier turns of an ongoing hunt**
    /// (`docs/plan_hunt_through_combat.md` §4.2) — the cross-turn accumulator that makes the fight's
    /// gate **steep instead of absolute**: twenty hunters with weak spears wear a mammoth down over
    /// several turns rather than bouncing off it forever, and a party of 62 (one short of the
    /// stateless threshold) is not condemned to take casualties for nothing on every turn of the
    /// campaign.
    ///
    /// **A herd-level fact, not a party-level one** — the animal does not care who wounded it, so two
    /// bands working the same herd wear it down together. It heals in [`advance_herds`] on any turn
    /// nobody is in contact ([`crate::combat::DamageLedger::recover`]).
    ///
    /// **This is not `hunt_credit` coming back.** That bank was deleted because the escapement
    /// ceiling is a *stock* and accumulating a stock compounds it; damage is a **flow**, and an
    /// accumulator is the correct integral of a rate — see [`crate::combat::DamageLedger`], which
    /// carries the long form because it is the objection every reader will raise.
    ///
    /// Authoritative sim state — rewound by rollback with the cloned registry (sim-side only, not on
    /// the client wire), so a restored herd resumes the hunt exactly as wounded as it was.
    pub wounds: DamageLedger,
    /// Animals leave only while this **exceeds** the herd's current rung's
    /// [`RungDef::upkeep_grace_turns`] — `animal:pastoral`'s for a tamed herd, `animal:pen`'s for a
    /// penned one, which is why the grace is per-rung: the fence holds a flock without a keeper for
    /// far longer than habit holds an unfenced one. The under-herded *notice* is deliberately **not**
    /// gated on it (see `advance_husbandry`): the grace is exactly when the player can still act.
    ///
    /// Rides the checkpoint with the rest of the registry, so a rollback rewinds a spent grace rather
    /// than handing the herd a fresh one.
    pub neglect_turns: u16,
    /// **HOW FRAYED THIS HERD'S ATTACHMENT HAS BECOME** — the herd's *condition*, and the meter the
    /// escape rate accelerates on. **Not** a count of turns, and deliberately not
    /// [`Self::neglect_turns`].
    ///
    /// # ⛔ THE THREE QUANTITIES ARE DIFFERENT AND ONLY THIS ONE DECAYS
    ///
    /// - **Damage** — animals lost, rung lost — is *gone*, and keeping never repairs it. Only work
    ///   does: re-breeding, re-taming, re-queueing the build.
    /// - **The grace** ([`Self::neglect_turns`]) is a *forgiveness window* — how long before the
    ///   penalty starts — and it **resets outright** when the bill is met. You tended, you earned the
    ///   window back. Unchanged, on both webs.
    /// - **This** is what makes the shed accelerate, and it **decays slowly rather than resetting**.
    ///
    /// If the acceleration keyed off the grace, one tended turn in every N would erase it completely
    /// and a herd could be held for ever on token attention — measured before this meter existed, a
    /// herd survived indefinitely on **one tended turn in fourteen**, at *above* its starting size.
    ///
    /// **Rises by the SHORTFALL FRACTION**, so half-staffed keeping frays it at half speed — the
    /// *"I tend it, but not enough"* case, and the same proportionality the shed and the plant rot
    /// already use. **Falls by `husbandry.neglect_recovery_rate`** on any turn the bill is met, and
    /// deliberately slower than it rose: that asymmetry **is** the cost of neglect.
    ///
    /// Sim-side only; floored at zero and never negative.
    pub neglect_pressure: f32,
    /// **WHAT THE AT-RISK METER'S OWN CREW SUPPLIED THIS TURN**, in work units — the **keepers**
    /// once that rung is built and the **builders** while it is not
    /// ([`herd_upkeep_supply`], `docs/plan_standing_upkeep.md` §2.4), summed over every band working
    /// the herd.
    ///
    /// **IT IS THE ONE STORED FACT OF THE KEEPING**, and it carries what the retired
    /// `herded_fraction` did: the published ratio ([`herd_herded_fraction`]), the shortfall
    /// ([`herd_upkeep_shortfall`]) and the animals nobody can hold ([`uncontained_overage`]) are all
    /// derived from it, so no two of them can describe different staffings. *"Zero keepers last
    /// turn"* — the total-abandonment gate `regrow_biomass` and the bleed-out read — is simply
    /// `upkeep_supplied <= 0`.
    ///
    /// **Transient per-turn scratch on [`Self::build_turns_remaining`]'s cycle, and for its reason**:
    /// it describes *this* turn's crew, so a herd the player took the hands off must stop publishing
    /// a figure a crew that is no longer there paid. `advance_husbandry` clears it once per turn
    /// after everything downstream has read it, and the labor arm re-stamps it in Population.
    pub upkeep_supplied: f32,
    /// **THE CREW HANDS SPENT KEEPING THIS SOURCE THIS TURN** — fractional, summed across the bands
    /// whose crews keep it (`docs/plan_site_crews.md` §2.1): each crew keeps its share first and
    /// collects with the rest, so this is what the row's `keeps N of M` reads and what the take was
    /// struck less. Published as `upkeepHands`. Accumulates beside [`Self::upkeep_supplied`] and is
    /// cleared on its cycle.
    pub upkeep_hands: f32,
    /// **WHICH KEEPING TOOLS THE CREWS KEEPING THIS SOURCE WERE SHORT OF, BY NAME** — one
    /// [`crate::components::KeepingToolLine`] per `(faction, tool)` claimed, summed over that
    /// people's crews. Published as `upkeepToe`, a viewer's own lines only, and the row's
    /// `upkeepToolsShort` is read off them; cleared on `upkeep_supplied`'s cycle.
    pub upkeep_toe: Vec<crate::components::KeepingToolLine>,
    /// **THE BILL THIS HERD'S KEEPERS WERE HANDED** — the demand [`herd_upkeep_demand`] answered when
    /// the site's keeping was claimed, stamped by the labor arm and cleared each turn by
    /// `advance_husbandry`. `None` = no band answered for this herd this turn.
    ///
    /// # ⛔ IT EXISTS BECAUSE THE DEMAND MOVED WITHIN THE TURN
    ///
    /// The animal twin of `ForagePatch::upkeep_demanded`, and it arrived with the same mechanic: the
    /// keeping demand **interpolates on the position** now, and the build accrual raises that position
    /// *after* `site_keeping_claims` has already struck the claim against it. Judging the lagged
    /// supply against a demand that has since risen makes a fully-staffed keeping read permanently
    /// short — on the turn a Tame banks its first work, most sharply of all, where the share is
    /// struck at a demand of `0` and the capture reads a live one.
    ///
    /// **First write wins**, for the plant twin's reason: several bands may work one herd, the shares
    /// were all struck at the pre-accrual position, so the bill has to be too.
    pub upkeep_demanded: Option<f32>,
    /// **THE MATERIAL HALF OF THE SAME STAMPED BILL**, per material id — the animal twin of
    /// `ForagePatch::upkeep_materials_demanded`, present for the identical reason: the material
    /// demand interpolates on the same position and rides the same Population→Logistics carry, so a
    /// re-derived live value judges the settled draw against a bill nobody was handed.
    ///
    /// On the shipped ladder this is the pen's **hurdles**, and it is what the fence frays at
    /// (`docs/plan_standing_upkeep.md` §2.7). **First write wins**, on the work stamp's own rule.
    pub upkeep_materials_demanded: BTreeMap<String, f32>,
    /// **WHAT THE BAND'S STORE ACTUALLY PAID TOWARD THAT BILL**, per material id — the material twin
    /// of [`Self::upkeep_supplied`], **accumulated** across the bands keeping this herd and cleared
    /// once a turn by `advance_husbandry`.
    pub upkeep_materials_supplied: BTreeMap<String, f32>,
}

impl Herd {
    // A constructor that mirrors the herd's identity + spawn-state fields (id/species/size/route/
    // biomass/K/fodder/regrowth/body_mass) — bundling them into a struct would just move the noise.
    #[allow(clippy::too_many_arguments)]
    pub fn new(
        id: String,
        species_display: String,
        size_class: SizeClass,
        route: Vec<UVec2>,
        biomass: f32,
        carrying_capacity: f32,
        fodder_per_biomass: f32,
        regrowth_rate: f32,
        body_mass: f32,
        root: RungStanding,
    ) -> Self {
        let label = format!("{} ({})", species_display, id);
        let current_pos = route.first().copied().unwrap_or_else(|| UVec2::new(0, 0));
        // Migratory groups start loitering at their spawn anchor (the caller samples the real
        // `turns_left` from the species' `loiter_turns`); game groups graze-wander their cluster.
        let roam = if size_class == SizeClass::Migratory {
            RoamState::Loiter { turns_left: 0 }
        } else {
            RoamState::GrazeWander
        };
        Self {
            id,
            label,
            species: species_display,
            size_class,
            route,
            step_index: 0,
            current_pos,
            previous_pos: current_pos,
            dwell_remaining: 0,
            roam,
            next_pos: None,
            biomass,
            carrying_capacity,
            fodder_per_biomass,
            regrowth_rate,
            body_mass,
            // A fresh herd has earned no kill-credit yet (slice 8b).
            hunt_credit: 0.0,
            // No regrowth has run yet — pre-regrowth == current (slice 8b).
            biomass_before_regrowth: biomass,
            predator_eaten_this_turn: 0.0,
            predator_eaten_by: None,
            hunger: 0.0,
            raid_target: None,
            // Full ladder by default; the real spawn resolves the species' ceiling from its `SpeciesDef`
            // right after construction (`spawn_short_range_game` / the migratory spawn). A test-built
            // herd keeps the default `Pen` = the pre-2d-δ universal-full-ladder behaviour.
            husbandry_ceiling: None,
            // Refreshed against the ecology config at spawn/each turn; Thriving until then.
            ecology_phase: EcologyPhase::Thriving,
            ladder_position: RUNG_UNSTARTED,
            standing: root,
            taming_cost_multiplier: RUNG_COST_UNSCALED,
            owner: None,
            builder_band: None,
            corralled_at: None,
            pen_radius: 0,
            pen_site: None,
            breeding_gain: NO_BREEDING_GAIN,
            pen_extend_progress: RUNG_UNSTARTED,
            pen_extend_cost: RUNG_UNSTARTED,
            // A fresh herd is all-meat, which is every herd's behaviour before a player pays to
            // change it (see [`Self::standing_output_fraction`]).
            standing_output_fraction: NO_STANDING_COMMITMENT,
            standing_output_target: None,
            output_recommit_progress: RUNG_UNSTARTED,
            output_recommit_cost: RUNG_UNSTARTED,
            build_turns_remaining: None,
            build_work_from_gear: NO_BUILD_GEAR,
            build_queue_position: crate::intensification::NOT_IN_ANY_BUILD_QUEUE,
            build_blocked_reason: crate::intensification::BuildGate::Open,
            build_destination: None,
            build_legs: Vec::new(),
            pen_extending: false,
            footprint_intake: 0.0,
            pen_pasture_fraction: 0.0,
            fodder_draw: 0.0,
            pen_fodder_shortfall: 0.0,
            fodder_delivery_rate: 0.0,
            corralled_tended_this_turn: false,
            pen_fed_fraction: PEN_FULLY_FED,
            pen_starving: false,
            tamed_this_turn: false,
            // A fresh herd is wild (no owner, no pen), so it needs no keepers; `stabilize_herders_needed`
            // seeds the real requirement the first turn it becomes managed. `0` = "not yet stabilized".
            herders_needed: 0,
            // A fresh herd is fully contained (nothing to hold yet).
            under_herded: false,
            // Nobody has laid a hand on it yet.
            wounds: DamageLedger::default(),
            neglect_turns: NEGLECT_NONE,
            neglect_pressure: NO_NEGLECT_PRESSURE,
            upkeep_supplied: NO_UPKEEP_DEMAND,
            upkeep_hands: NO_HANDS,
            upkeep_toe: Vec::new(),
            upkeep_demanded: None,
            upkeep_materials_demanded: BTreeMap::new(),
            upkeep_materials_supplied: BTreeMap::new(),
        }
    }

    /// Recompute `ecology_phase` from the current biomass against **the ecology this herd actually
    /// lives under** ([`herd_ecology`]) and **the capacity that actually bounds it**
    /// ([`herd_capacity`]) — never the raw wild ecology, or a penned herd would be classified against
    /// a curve it does not follow.
    pub fn refresh_ecology_phase(&mut self, fauna: &FaunaConfig) {
        self.ecology_phase = classify_ecology_phase(
            self.biomass,
            herd_capacity(self, fauna),
            &herd_ecology(self, fauna),
        );
    }

    /// **WHAT THIS HERD GREW THIS TURN**, in biomass — `biomass − biomass_before_regrowth`, floored
    /// at zero.
    ///
    /// **It is realized, not projected.** Logistics regrows before Population takes, so by the time
    /// any take or build gate asks, the growth has already happened and this is a measurement rather
    /// than a forecast. `biomass_before_regrowth` is re-stamped at the top of every `regrow_biomass`,
    /// so it is never more than one turn old.
    ///
    /// Floored because a herd that **shrank** (a shed, a raid, a predator) grew nothing to share —
    /// and [`growth_share`] must never hand a take a negative bound.
    pub fn growth_this_turn(&self) -> f32 {
        (self.biomass - self.biomass_before_regrowth).max(0.0)
    }

    /// **WHAT HAS BEEN SUNK INTO THIS HERD**, in work units — the animal twin of
    /// `ForagePatch::ladder_position`. `RUNG_UNSTARTED` for a wild herd.
    pub fn ladder_position(&self) -> f32 {
        self.ladder_position
    }

    /// **WHERE THIS HERD STANDS ON THE ANIMAL BRANCH** — held rung, rung being raised, credit into
    /// it. Every payout and every cost reads this (through
    /// [`crate::intensification::interpolate`]); nothing re-derives it from a meter.
    pub fn standing(&self) -> RungStanding {
        self.standing
    }

    /// **⛔ THE ONE MUTATOR — it writes the position AND re-derives the standing, together.** The
    /// animal twin of `ForagePatch::set_ladder_position`, and separate for the same reason: the
    /// standing is what every ladder-free reader sees, and a stale one is a herd paying a rung its
    /// position no longer reaches.
    ///
    /// Floored at [`RUNG_UNSTARTED`]. **Ownership is NOT reconciled here**, unlike the plant twin: a
    /// herd's owner lapses when it sheds its last animal (`advance_husbandry`), never when its
    /// position moves, because taming is monotone-up — neglect sheds *animals*, not tameness.
    pub fn set_ladder_position(&mut self, position: f32, ladder: &LadderConfig) {
        let was = self.standing.held;
        // **Snapped onto a rung boundary it is within `f32` round-off of**, on this herd's own
        // prices — the same seam the plant twin uses.
        self.ladder_position = crate::intensification::snap_to_rung_boundary(
            ladder,
            ladder.branch_of_kind(SourceKind::Herd),
            position,
            |rung| self.rung_price(rung),
        );
        self.standing = self.standing_at(self.ladder_position, ladder);
        // **A FINISHED RUNG STARTS WITH ITS FULL GRACE** ([`crate::intensification::rung_rose`]) —
        // a Tame or a pen completed by keepers short of the bill does not shed on the next turn.
        if crate::intensification::rung_rose(ladder, was, self.standing.held) {
            self.neglect_turns = crate::intensification::NEGLECT_NONE;
        }
    }

    /// [`RungStanding::at`] with **this herd's own prices** — the species' taming multiplier on the
    /// pastoral rung, [`RUNG_COST_UNSCALED`] on the pen (a fence is a fence, whatever it holds).
    fn standing_at(&self, position: f32, ladder: &LadderConfig) -> RungStanding {
        RungStanding::at(
            ladder,
            ladder.branch_of_kind(SourceKind::Herd),
            position,
            |rung| self.rung_price(rung),
        )
    }

    /// **THIS HERD'S PRICE FOR `rung`** — the one resolver [`Self::standing_at`] and the boundary
    /// snap in [`Self::set_ladder_position`] both read, so they can never disagree about where a
    /// boundary is.
    fn rung_price(&self, rung: &RungDef) -> Option<f32> {
        rung.build_cost(match rung.cost_scale {
            CostScale::SpeciesTaming => self.taming_cost_multiplier,
            _ => RUNG_COST_UNSCALED,
        })
    }

    /// **WHAT THIS HERD'S `rung` METER READS**, in work units — the position read into that rung's
    /// own span **through this herd's standing**
    /// ([`crate::intensification::rung_work_done`]), the animal twin of
    /// `forage::patch_rung_work_done`. This is what the two retired `*_progress` fields stored, now
    /// derived from the one position so they cannot drift apart — and asked of the standing rather
    /// than subtracted, so a **held** rung's meter cannot read short of full by a rounding while
    /// `is_corralled()` says the fence is closed.
    pub fn rung_work_done(&self, rung: RungId, ladder: &LadderConfig) -> f32 {
        crate::intensification::rung_work_done(
            self.standing,
            ladder.rung(rung),
            self.ladder_position,
            self.rung_span(rung, ladder),
        )
    }

    /// **WHAT THIS HERD'S `rung` COSTS**, in work units — its width on this herd's own price list.
    /// The animal twin of the plant web's live `build_cost` reads, and what the two retired `*_cost`
    /// fields stored.
    pub fn rung_cost(&self, rung: RungId, ladder: &LadderConfig) -> f32 {
        self.rung_span(rung, ladder).1
    }

    /// `(base, width)` of `rung` on this herd's own price list.
    pub(crate) fn rung_span(&self, rung: RungId, ladder: &LadderConfig) -> (f32, f32) {
        let multiplier = self.taming_cost_multiplier;
        crate::intensification::rung_span(ladder, ladder.rung(rung), &|def| {
            def.build_cost(match def.cost_scale {
                CostScale::SpeciesTaming => multiplier,
                _ => RUNG_COST_UNSCALED,
            })
        })
    }

    /// **HOW FAR UP `rung` THIS HERD IS, AS A FRACTION** — `1.0` once it is held, the standing's own
    /// `credit` while it is being raised, `0` before. **Ladder-free**, because it reads the standing
    /// rather than a pair of work numbers: the wire and the client's meters want a fraction, and this
    /// is the one place the division happens.
    ///
    /// It honours `partial_credit` for free — `animal:pen` is `on_completion`, so its credit is
    /// already zero and this reads `0` until the fence closes and `1` after.
    pub fn rung_fraction(&self, rung: &RungDef) -> f32 {
        if self.standing.holds_at_or_above(rung) {
            WHOLE_RUNG
        } else if self.standing.raising == Some(rung.rung_id()) {
            self.standing.credit
        } else {
            RUNG_UNSTARTED
        }
    }

    /// **HOW FAR UP ITS OWN LADDER THIS HERD STANDS, `0.0..=1.0`** — the position over the total
    /// cost of the whole animal branch **at this herd's prices**.
    ///
    /// # ⛔ RAW POSITIONS ARE NOT COMPARABLE ACROSS SPECIES, AND THAT IS WHAT THIS IS FOR
    ///
    /// `taming_cost_multiplier` scales `animal:pastoral` and nothing else ([`Herd::standing_at`]
    /// passes `RUNG_COST_UNSCALED` for the pen), so a **fully penned rabbit** sits at `50 + 75 =
    /// 125` work units while a **merely tamed Steppe Runner** sits at `250`. Any ordering on the raw
    /// position therefore ranks the un-penned steppe runner above the finished rabbit pen — which is
    /// the one case a species-picking reader (`telling::nouns::most_domesticated_species`) ever
    /// sees. Dividing by the branch's own total makes the comparison apples-to-apples: the rabbit
    /// reads `1.0`, the steppe runner `0.77`.
    ///
    /// The branch top is walked from the root through `LadderConfig::above_id` rather than named, so
    /// appending a rung moves this with the ladder.
    pub fn ladder_fraction(&self, ladder: &LadderConfig) -> f32 {
        let top = ladder
            .rungs_of(ladder.branch_of_kind(SourceKind::Herd))
            .last()
            .map(|rung| rung.rung_id())
            .expect("validate requires the herd branch to have rungs");
        let (base, width) = self.rung_span(top, ladder);
        let whole_ladder = base + width;
        if whole_ladder <= RUNG_UNSTARTED {
            // A branch that costs nothing to climb is wholly climbed by standing on it — there is no
            // ratio to take, and `0/0` is not an answer.
            return WHOLE_RUNG;
        }
        (self.ladder_position / whole_ladder).clamp(RUNG_UNSTARTED, WHOLE_RUNG)
    }

    /// **⛔ CLEAR THE PER-TURN BUILD SCRATCH — the ONE definition of what that scratch IS**, the
    /// animal twin of [`crate::forage::ForagePatch::clear_build_estimate`]; see it for the rule and
    /// for why the snapshot's foreign-builder redaction spends the same seam the decay pass does.
    pub(crate) fn clear_build_estimate(&mut self) {
        self.build_turns_remaining = None;
        self.build_work_from_gear = NO_BUILD_GEAR;
        self.build_queue_position = crate::intensification::NOT_IN_ANY_BUILD_QUEUE;
        self.build_blocked_reason = crate::intensification::BuildGate::Open;
        self.build_destination = None;
        self.build_legs = Vec::new();
    }

    /// The plant twin's rule — see [`crate::forage::ForagePatch::has_build_estimate`].
    pub(crate) fn has_build_estimate(&self) -> bool {
        self.build_turns_remaining.is_some()
            || self.build_work_from_gear != NO_BUILD_GEAR
            || self.build_queue_position != crate::intensification::NOT_IN_ANY_BUILD_QUEUE
            || self.build_blocked_reason != crate::intensification::BuildGate::Open
            || self.build_destination.is_some()
            || !self.build_legs.is_empty()
    }

    /// The plant twin's rule — see [`crate::forage::ForagePatch::without_build_estimate`].
    pub(crate) fn without_build_estimate(&self) -> Self {
        let mut withheld = self.clone();
        withheld.clear_build_estimate();
        withheld
    }

    /// A fully-tamed (managed livestock) group: yields provisions each turn and is
    /// immune to the overhunting collapse.
    ///
    /// **`cost > RUNG_UNSTARTED` is load-bearing**: a wild herd carries `0` in both fields, and
    /// `0 >= 0` would read every animal on the map as tame.
    pub fn is_domesticated(&self) -> bool {
        self.standing.has(RungTrait::Domesticated)
    }

    /// **Can this herd be tamed** (Grazing 2d-δ)? Gated by the species' `husbandry_ceiling` — a `Wild`
    /// species is hunt-only, so domestication accrual and the `tame` verb no-op / reject.
    pub fn can_domesticate(&self, ladder: &LadderConfig) -> bool {
        self.can_reach_trait(ladder, RungTrait::Domesticated)
    }

    /// **Can this herd be penned** (Grazing 2d-δ)? Only a `Pen`-ceiling species; the `corral` /
    /// `extend_pen` paths and the `Corral` policy accrual reject a `Wild` or `Pastoral` species.
    pub fn can_pen(&self, ladder: &LadderConfig) -> bool {
        self.can_reach_trait(ladder, RungTrait::Enclosed)
    }

    /// **Does the species' ceiling reach the first herd rung carrying `trait_`?** The one question
    /// `can_domesticate` and `can_pen` each ask of a different trait.
    fn can_reach_trait(&self, ladder: &LadderConfig, trait_: RungTrait) -> bool {
        ladder.ceiling_reaches(
            self.husbandry_ceiling,
            ladder.first_rung_with(SourceKind::Herd, trait_).rung_id(),
        )
    }

    /// Accrue taming progress for `faction` (the band working this herd with
    /// the `tame` verb in flight).
    /// Sets ownership on the first accrual; only the owner makes progress. Clamped to 1.0
    /// (auto-domestication at the job's own `cost`). Mirrors
    /// `ForagePatch::accrue_cultivation`.
    ///
    /// **A `Wild`-ceiling species never accrues** (Grazing 2d-δ) — self-guarded here so the "hunt-only"
    /// invariant holds regardless of the call site (and no wild herd ever picks up an `owner`).
    ///
    /// **`pub` so tests can build a tamed herd** by running the *real* path to completion
    /// ([`Self::tame_outright`]). It replaces the retired `claim_domestication`,
    /// which snapped progress to `1.0` for the `domesticate` early-claim: with that command gone the
    /// primitive had no production caller, and a "skip the investment" method left lying in the API
    /// is precisely what the ladder exists to delete. Going through the accrual instead means a test
    /// fixture obeys the husbandry ceiling like everything else — you cannot fabricate a
    /// domesticated `wild` herd.
    ///
    /// **Returns `true` only when THIS call finished the rung**, matching [`Herd::accrue_corral`] and
    /// `ForagePatch::accrue_cultivation`: `handle_tame` sets the verb on every band hunting the herd,
    /// so a post-hoc `is_domesticated()` test would push one "Tamed the …" feed line per band.
    pub fn accrue_domestication(
        &mut self,
        faction: FactionId,
        amount: f32,
        cost_multiplier: f32,
        ladder: &LadderConfig,
    ) -> bool {
        if self.is_domesticated() || !self.can_domesticate(ladder) {
            return false;
        }
        if self.owner.is_none() {
            self.owner = Some(faction);
        }
        if self.owner != Some(faction) {
            return false;
        }
        // **The cost is the species' own price for this rung**, and it is stamped on the herd rather
        // than re-derived per call, because `standing_at` needs it to place every rung boundary.
        self.taming_cost_multiplier = cost_multiplier;
        // **BANK ONTO THE ONE POSITION, CAPPED AT THE PASTORAL RUNG'S OWN TOP** — the animal twin of
        // `ForagePatch::accrue_toward`. Capping here is what stops a Tame overspilling into the pen's
        // span and fabricating a fence nobody built.
        let (base, width) = self.rung_span(herd_rung_with(ladder, RungTrait::Domesticated), ladder);
        let capped = (self.ladder_position + amount).min(base + width);
        self.set_ladder_position(capped, ladder);
        self.is_domesticated()
    }

    /// **BANK WORK ON `rung`, whichever herd rung it is** - dispatched on what the rung IS (its
    /// traits), the way the payoff tables are: an `enclosed` rung is a pen, laid and seated through
    /// [`Self::accrue_corral`] at `tile`; a `domesticated` one is taming, through
    /// [`Self::accrue_domestication`] at the species' own price where the rung's `cost_scale` says
    /// so. Returns whether THIS call completed the rung, the feed line's trigger. A herd rung with
    /// neither trait has no completion hook and banks nothing.
    pub fn accrue_rung(
        &mut self,
        faction: FactionId,
        amount: f32,
        rung: &RungDef,
        fauna: &FaunaConfig,
        ladder: &LadderConfig,
        tile: UVec2,
    ) -> bool {
        let traits = rung.trait_set();
        if traits.has(RungTrait::Enclosed) {
            self.accrue_corral(faction, amount, ladder, tile)
        } else if traits.has(RungTrait::Domesticated) {
            let multiplier = match rung.cost_scale {
                CostScale::SpeciesTaming => fauna.taming_cost_multiplier_for(&self.species),
                _ => self.taming_cost_multiplier,
            };
            self.accrue_domestication(faction, amount, multiplier, ladder)
        } else {
            false
        }
    }

    /// **WHAT A REAL COMPLETION OF `rung` LEAVES ON THIS HERD**: [`Self::accrue_rung`] offered more
    /// work than any rung costs (every accrual caps the position at the rung's own top), so owner,
    /// the species' taming price, the position, the fence and the reset grace are exactly what the
    /// labor arm's accrual leaves. `pen_tile` is where a pen stands, as the arm resolves it.
    /// Returns whether the rung is now held.
    pub fn complete_rung_as_built(
        &mut self,
        faction: FactionId,
        rung: &RungDef,
        fauna: &FaunaConfig,
        ladder: &LadderConfig,
        pen_tile: UVec2,
    ) -> bool {
        self.accrue_rung(faction, f32::MAX, rung, fauna, ladder, pen_tile);
        ladder.at_or_above(self.standing.held, rung.rung_id())
    }

    /// **A fixture's already-tamed herd.** Runs the *real* accrual against
    /// [`crate::intensification::FABRICATED_BUILD_COST`], so the husbandry ceiling and the
    /// owner-lock still apply — you cannot fabricate a domesticated `wild` herd. It replaces the
    /// `accrue_domestication(f, RUNG_COMPLETE)` spelling, which stopped meaning anything the moment
    /// a job had a size.
    pub fn tame_outright(&mut self, faction: FactionId, ladder: &LadderConfig) -> bool {
        // Enough work to clear the pastoral rung's whole span at this species' own price, whatever
        // that price is — the position is capped at the rung's top, so overshooting is free and a
        // fabricated job cannot spill into the pen.
        let span = self.rung_span(herd_rung_with(ladder, RungTrait::Domesticated), ladder);
        self.accrue_domestication(
            faction,
            span.0 + span.1,
            self.taming_cost_multiplier,
            ladder,
        )
    }

    // `decay_domestication` is DELETED (`docs/plan_fauna_neglect_escape.md` §2.1). Its only caller was
    // the retired `decay_under_herded` tameness-bleed; [`Self::ladder_position`] is monotone-up
    // (earned via `Tame`, never lost to neglect), and ownership clears only when a managed herd sheds
    // to zero animals (`advance_husbandry`), not when the position falls.

    /// **IS THE PEN METER FULL?** — `corral_progress >= corral_cost`, the *building vs maintaining*
    /// state test (`docs/plan_standing_upkeep.md` §2.4) and **not** the same question as
    /// [`Self::is_corralled`], which is the stored fence flag.
    ///
    /// The two agree on every herd the sim can reach today (a pen is raised by filling this meter and
    /// nothing bleeds it), and they are still separate because they answer different questions: the
    /// meter says *who supplies the maintenance rate*, the flag says *is this herd penned*.
    ///
    /// `cost > RUNG_UNSTARTED` is load-bearing for `is_domesticated`'s reason: a wild herd carries
    /// `0` in both fields and `0 >= 0` would read it as finished.
    pub fn corral_meter_full(&self) -> bool {
        self.standing.has(RungTrait::Enclosed)
    }

    /// A **corralled** (penned) herd: fixed at `corralled_at`, doesn't roam, and is paid its keeper
    /// place-local at the higher corral rate. The animal mirror of `ForagePatch::is_cultivated`
    /// gating the tended-patch behaviour.
    pub fn is_corralled(&self) -> bool {
        self.corralled_at.is_some()
    }

    /// Pen the herd at `tile` — called when `corral_progress` reaches `1.0` (the pen is finished).
    /// Fixes its position and grants a one-turn "tended" grace (`corralled_tended_this_turn = true`)
    /// so the first `advance_husbandry` pass after penning spares it — the keeper's Hunt assignment
    /// then re-marks it tended each Population stage to keep it penned.
    ///
    /// **Returns `false` and pens NOTHING if the species' `husbandry_ceiling` forbids a pen**
    /// (Grazing 2d-δ). The ceiling was enforced at the *commands* (`validate_labor_policy`,
    /// `handle_extend_pen`) and at the `Corral` accrual, but **not here — at the state mutation** —
    /// so this method would happily pen a **mammoth**: `wild`-ceiling, so `accrue_domestication`
    /// early-returns and it can never be tamed or owned, yet `corralled_at`/`corral_progress` were
    /// set unconditionally and the tend branch only checks `is_corralled()`. That produced a **wild,
    /// unowned, penned herd** — a state the real sim cannot reach, which a test fixture nonetheless
    /// stood on for real. This is the same hole slice 3a found when the `domesticate` early-claim let
    /// you claim a mammoth, and it is closed the same way: **`accrue_domestication` self-guards on
    /// `can_domesticate()`, so `corral_at` self-guards on `can_pen()`** — the invariant is structural
    /// and holds regardless of call site.
    ///
    /// **Loud in debug, honest in release**, the `hunt_expedition_ceiling` convention: every shipped
    /// path already gates on `can_pen()`, so reaching here with a non-`pen` species is a bug and a
    /// debug build screams; release refuses rather than fabricating the impossible state. It returns
    /// `bool` rather than no-op'ing silently — a caller left believing it penned something is worse
    /// than a loud failure.
    #[must_use = "a pen may be refused by the species' husbandry ceiling — do not assume it was built"]
    pub fn corral_at(&mut self, tile: UVec2, ladder: &LadderConfig) -> bool {
        if !self.can_pen(ladder) {
            debug_assert!(
                false,
                "{} cannot be penned (husbandry_ceiling = {:?}) — every corral path must gate on \
                 `can_pen()` before reaching `corral_at`",
                self.species, self.husbandry_ceiling
            );
            return false;
        }
        self.corralled_at = Some(tile);
        self.pen_site = None;
        self.current_pos = tile;
        self.next_pos = None;
        // **The pen is finished, so the position stands at the top of the branch.** A fixture that
        // pens a herd outright never banked the work, so it is placed here — one write, and the
        // standing follows it, where the retired pair of `corral_*` fields had to be kept in step.
        let (base, width) = self.rung_span(herd_rung_with(ladder, RungTrait::Enclosed), ladder);
        self.set_ladder_position(base + width, ladder);
        self.corralled_tended_this_turn = true;
        self.debug_assert_pen_in_step();
        true
    }

    /// **THE STORED FENCE AND THE STANDING'S `Enclosed` TRAIT ARE ONE FACT.** `corralled_at` carries
    /// the fence tile, so it stays what [`Self::is_corralled`] reads; the trait is stamped from the
    /// held rung. [`Self::corral_at`] is the writer that keeps them in step (it sets the tile and
    /// then seats the position on the pen's top), and this is the tripwire for a writer that does
    /// not. Debug builds only.
    fn debug_assert_pen_in_step(&self) {
        debug_assert_eq!(
            self.corralled_at.is_some(),
            self.standing.has(RungTrait::Enclosed),
            "herd {} has corralled_at {:?} but its standing {} the `enclosed` trait",
            self.id,
            self.corralled_at,
            if self.standing.has(RungTrait::Enclosed) {
                "carries"
            } else {
                "lacks"
            }
        );
    }

    /// Accrue pen-construction progress for `faction` (the keeper band, working the herd with
    /// the `corral` verb in flight); at `1.0` the pen is finished and the
    /// herd is penned at `tile`. Only
    /// the herd's owner builds (a domesticated herd always has one). Returns `true` on the turn the
    /// pen completes, so the caller can announce it. The animal mirror of
    /// `ForagePatch::accrue_cultivation` (which latches via `is_cultivated`); called **after** the
    /// turn's take so the pre-commit forecast can't lie about which yield this turn pays.
    pub(crate) fn accrue_corral(
        &mut self,
        faction: FactionId,
        amount: f32,
        ladder: &LadderConfig,
        tile: UVec2,
    ) -> bool {
        if self.is_corralled() || self.owner != Some(faction) {
            return false;
        }
        // **ONE POSITION, CAPPED AT THE BRANCH'S TOP.** A `Corral` on a herd that is not yet tame
        // therefore lays the pastoral leg first — the same two-leg climb a `Sow` on untended ground
        // makes on the plant web.
        let (base, width) = self.rung_span(herd_rung_with(ladder, RungTrait::Enclosed), ladder);
        let top = base + width;
        self.set_ladder_position((self.ladder_position + amount).min(top), ladder);
        if self.corral_meter_full() {
            // The ceiling is already gated upstream (the `Corral` policy accrual + the commands), so
            // this can only refuse on a bug — and then the pen is genuinely not built, so say so.
            return self.corral_at(tile, ladder);
        }
        false
    }

    /// **HOW MUCH OF THE TAKE IS STILL MEAT** — `1 − standing_output_fraction`, clamped to the unit
    /// range, and the **one place** the split's meat side is expressed
    /// (`docs/plan_pen_standing_yield.md` §1).
    ///
    /// It is a method rather than a subtraction at each call site because the take reads it in four
    /// places (the live take, the crew curve, the realized projection and the arrival schedule) and a
    /// fifth that computed `1 - f` itself could disagree about the clamp.
    pub fn meat_take_fraction(&self) -> f32 {
        WHOLE_TAKE_IS_MEAT
            - self
                .standing_output_fraction
                .clamp(NO_STANDING_COMMITMENT, WHOLE_HERD)
    }

    /// **Begin a `SetHerdOutput` commitment** — enter the recommitting state with a fresh meter, the
    /// exact twin of [`Herd::begin_pen_extension`]. Requires a **managed** herd (the rung is what
    /// prices the job, and a wild herd stands on none) with **no commitment already in flight**, and
    /// a target inside `[0, 1]`; returns `false` (a no-op) otherwise, so the command handler's
    /// validation and this guard can never disagree.
    ///
    /// **Committing to the fraction already held is refused**, because it would charge the player
    /// the rung's work for a state change that is not one.
    pub fn begin_output_recommit(&mut self, target: f32) -> bool {
        let managed = self.is_corralled() || self.is_domesticated();
        let sane = target.is_finite()
            && (NO_STANDING_COMMITMENT..=WHOLE_HERD).contains(&target)
            && target != self.standing_output_fraction;
        if !managed || self.standing_output_target.is_some() || !sane {
            return false;
        }
        self.standing_output_target = Some(target);
        self.output_recommit_progress = RUNG_UNSTARTED;
        self.output_recommit_cost = RUNG_UNSTARTED;
        true
    }

    /// Accrue one turn of output-**recommit** progress, the exact twin of
    /// [`Herd::accrue_pen_extension`]: while a target is in flight, add `amount` (**work units**) and
    /// **stamp `cost`**, so the meter always ships with the denominator it completes against; at
    /// `cost` the commitment lands — [`Self::standing_output_fraction`] becomes the target, the
    /// target clears and both meter and cost reset. Returns `true` on the completion turn so the
    /// caller can announce it. Called **after** the turn's take, mirroring `accrue_pen_extension`.
    pub(crate) fn accrue_output_recommit(&mut self, amount: f32, cost: f32) -> bool {
        let Some(target) = self.standing_output_target else {
            return false;
        };
        self.output_recommit_cost = cost;
        self.output_recommit_progress =
            crate::forage::banked_up_to_cost(self.output_recommit_progress + amount, cost);
        if self.output_recommit_progress >= cost {
            self.standing_output_fraction = target;
            self.standing_output_target = None;
            self.output_recommit_progress = RUNG_UNSTARTED;
            self.output_recommit_cost = RUNG_UNSTARTED;
            return true;
        }
        false
    }

    /// **STOP AN UNFINISHED COMMITMENT AND CLEAR ITS METER** — the state a recommit leaves behind
    /// when its declared build goes, and [`Herd::cancel_pen_extension`]'s twin in every respect
    /// including the discarded progress: [`Self::begin_output_recommit`] resets the meter on every
    /// start, so preserved progress could never be resumed by any path the game has. The live
    /// fraction is untouched — a withdrawn order leaves the herd producing exactly what it was.
    /// Idempotent.
    pub(crate) fn cancel_output_recommit(&mut self) {
        self.standing_output_target = None;
        self.output_recommit_progress = RUNG_UNSTARTED;
        self.output_recommit_cost = RUNG_UNSTARTED;
    }

    /// Begin an `ExtendPen` extension (Grazing 2d-β): enter the "extending" state with a fresh ring
    /// meter. Requires a **built pen with room to grow** (`is_corralled()` and `pen_radius <
    /// radius_max`) and **no extension already in flight** — returns `false` (a no-op) otherwise, so the
    /// command handler's validation and this guard can never disagree. The animal mirror of the `Corral`
    /// policy's under-construction state, but on an *already-penned* herd.
    pub fn begin_pen_extension(&mut self, radius_max: u32) -> bool {
        if !self.is_corralled() || self.pen_extending || self.pen_radius >= radius_max {
            return false;
        }
        self.pen_extending = true;
        self.pen_extend_progress = RUNG_UNSTARTED;
        self.pen_extend_cost = RUNG_UNSTARTED;
        true
    }

    /// Accrue one turn of pen-**extension** progress (2d-β), the twin of [`Herd::accrue_corral`] on
    /// an already-penned herd: while `pen_extending`, add `amount` (**work units**) to
    /// `pen_extend_progress` and **stamp `cost` into [`Self::pen_extend_cost`]**, so the meter
    /// always ships with the denominator it completes against; at `cost` the ring completes —
    /// `pen_radius += 1` (saturating at `radius_max`), both meter and cost reset and the extending
    /// state clears. Returns `true` on the completion turn so the caller can announce it. Called
    /// **after** the turn's (dipped) take, mirroring `accrue_corral`.
    pub(crate) fn accrue_pen_extension(&mut self, amount: f32, cost: f32, radius_max: u32) -> bool {
        if !self.pen_extending {
            return false;
        }
        self.pen_extend_cost = cost;
        self.pen_extend_progress =
            crate::forage::banked_up_to_cost(self.pen_extend_progress + amount, cost);
        if self.pen_extend_progress >= cost {
            self.pen_radius = (self.pen_radius + 1).min(radius_max);
            self.pen_extend_progress = RUNG_UNSTARTED;
            self.pen_extend_cost = RUNG_UNSTARTED;
            self.pen_extending = false;
            return true;
        }
        false
    }

    /// **STOP AN UNFINISHED RING AND CLEAR ITS METER** — the state a ring leaves behind when its
    /// declared build goes ([`crate::fauna::cancel_dropped_rings`]).
    ///
    /// # THE BANKED PROGRESS IS DISCARDED, AND THAT IS THE HONEST STATE
    ///
    /// `unqueue`'s contract is that it leaves the source's meter alone, which argues for keeping
    /// `pen_extend_progress`. But [`Self::begin_pen_extension`] **resets that meter to
    /// [`RUNG_UNSTARTED`] on every start**, so a preserved ring meter could never be resumed by any
    /// path the game has — it would be a number nothing can read. Clearing both says what is true:
    /// the ring stopped, and the next one starts from nothing.
    ///
    /// Idempotent, so the completion path — which clears the same three fields itself — may pass
    /// through it without a second rule.
    pub fn cancel_pen_extension(&mut self) {
        self.pen_extending = false;
        self.pen_extend_progress = RUNG_UNSTARTED;
        self.pen_extend_cost = RUNG_UNSTARTED;
    }

    /// **Update the hysteresis-stabilized keeper requirement for this herd** and return it — run once
    /// per turn for every herd in [`advance_husbandry`]. `band` is the deadband in **animals**
    /// (`animals_per_herder × husbandry.herders_hysteresis_fraction`).
    ///
    /// **`raw` is passed in rather than recomputed**, because the keeper count has exactly one
    /// definition since it became an upkeep ([`raw_herders_needed`], the rung's own
    /// `upkeep_crew_needed` at this herd's keeper load). A second `ceil` here would be a copy that
    /// could drift from the ladder the moment a rung's rate moved.
    ///
    /// A **wild** herd isn't yours to maintain, so it stays `0` (the `herd_herders_needed` wild gate).
    /// A **managed** herd's requirement moves **asymmetrically**:
    /// - **up immediately** when the raw need rises — under-herding is harmful, respond at once;
    /// - **down only when the herd has clearly shrunk** — drop below `current` only once
    ///   `animals ≤ (current − 1) × animals_per_herder − band`, i.e. genuinely past the lower rung's
    ///   ceiling by more than the deadband, so a ±1-animal oscillation across a head-count multiple
    ///   can't churn the requirement;
    /// - a not-yet-stabilized managed herd (`herders_needed == 0`, e.g. the turn it was tamed) seeds
    ///   straight to the raw ceil so it is correct from its first stabilized turn.
    ///
    /// Never below `1` for a managed herd that still has animals (the raw `ceil` floor); an emptied
    /// managed herd reads `0`.
    pub fn stabilize_herders_needed(
        &mut self,
        raw: u32,
        animals_per_herder: f32,
        band: f32,
    ) -> u32 {
        if !(self.is_corralled() || self.owner.is_some()) {
            self.herders_needed = 0;
            return 0;
        }
        let current = self.herders_needed;
        let animals = crate::fauna::herd_head_count(self.biomass, self.body_mass);
        let next = if current == 0 || raw > current {
            // First stabilized turn, or a rise: respond at once.
            raw
        } else if animals <= (current - 1) as f32 * animals_per_herder - band {
            // A genuine fall well below the lower rung's ceiling — step down to the raw need.
            raw
        } else {
            // Breathing across the boundary: hold.
            current
        };
        self.herders_needed = next;
        next
    }

    /// The **grazing range radius** (hex distance from `current_pos`) the herd eats each turn
    /// (Grazing Phase 2b-i). It is the footprint the herd already *occupies*, keyed off `size_class`:
    /// - **Small** game (a warren, `route_len == 1`) sits on its one tile → `R = 0`.
    /// - **Big** game roams a couple of tiles → `R = 1` (its tile + the 6 neighbours).
    /// - **Migratory** herds graze their whole current loiter cluster → `R = loiter_radius` (the same
    ///   radius their loiter-wander is confined to, so the range they eat is exactly the range they
    ///   roam — not the whole baked route, which they only pass through).
    ///
    /// Resolving from `size_class` (rather than adding a new lever) keeps the range tied to the
    /// existing footprint the design §4 identified as *already* the grazing range. `def` supplies the
    /// migratory `loiter_radius`; a `None` (unresolved species) falls back to the same default the
    /// loiter-wander uses.
    pub fn graze_range_radius(&self, def: Option<&SpeciesDef>) -> u32 {
        match self.size_class {
            SizeClass::Small => 0,
            SizeClass::Big => 1,
            SizeClass::Migratory => def
                .map(|d| d.loiter_radius)
                .unwrap_or(default_loiter_radius()),
        }
    }

    /// The herd's live tile — walked one hex per move by `advance_herds` (graze-wander /
    /// loiter-migrate), no longer a teleport to `route[step_index]`.
    pub fn position(&self) -> UVec2 {
        self.current_pos
    }

    pub fn route_length(&self) -> usize {
        self.route.len()
    }

    /// The herd's next intended hex — the client heading arrow. `Some` only during a `Migrate` leg
    /// (one hex toward the target anchor); `None` while loitering/grazing (no misleading arrow).
    pub fn next_position(&self) -> Option<UVec2> {
        self.next_pos
    }
}

/// A fully-fed pen (`paid == demand`, or nothing demanded). The neutral value of
/// `Herd::pen_fed_fraction`, so an un-penned or newly-spawned herd never starves.
pub(crate) const PEN_FULLY_FED: f32 = 1.0;

/// A pen with **no keeper at all** — unfed (`docs/plan_fauna_neglect_escape.md` §2.4). `advance_husbandry`
/// stamps this on an abandoned pen so next turn's `regrow_biomass` scales its growth to zero: without it
/// a fast breeder's regrowth (`r` up to 1.0) cancels the ~10%/turn shed and the pen leaks strays forever
/// instead of shedding to zero and losing the pen. It is the "nobody is bringing food" reading, distinct
/// from a *keeper who cannot pay* (which flows through `starve_underfed_pen`, unchanged).
pub(crate) const PEN_NOT_FED: f32 = 0.0;

/// **The first herd rung carrying `trait_`** - how the engine names "the pastoral rung" or "the
/// pen" without naming either (`LadderConfig::first_rung_with`).
pub(crate) fn herd_rung_with(ladder: &LadderConfig, trait_: RungTrait) -> RungId {
    ladder.first_rung_with(SourceKind::Herd, trait_).rung_id()
}

/// **WHICH OF THE HERD PAYOFF TABLES A RUNG SELECTS** - derived from what the rung *is* (its
/// traits), never from which rung it is: a rung carrying `enclosed` pays the pen block, one that is
/// `domesticated` and not `enclosed` the pastoral block, anything below neither.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HerdPayoff {
    /// Nothing built: the wild herd.
    Wild,
    /// The `domesticated` block.
    Pastoral,
    /// The `enclosed` block.
    Pen,
}

impl HerdPayoff {
    /// The block a rung with `traits` pays.
    pub fn of(traits: RungTraits) -> Self {
        if traits.has(RungTrait::Enclosed) {
            HerdPayoff::Pen
        } else if traits.has(RungTrait::Domesticated) {
            HerdPayoff::Pastoral
        } else {
            HerdPayoff::Wild
        }
    }
}

/// **THE ecology a herd actually lives under** — the one place the husbandry ladder's
/// rung → growth-rate mapping lives (`docs/plan_corral_managed_population.md` §3). Management buys a
/// *growth rate*, and nothing else:
///
/// - **wild** (`fauna.ecology`, `r` = 0.05) — hunted, predated, winter-killed;
/// - **pastoral** (`husbandry.pastoral.ecology`, `r` = 0.25) — tamed but still roaming;
/// - **pen** (`husbandry.pen.ecology`, `r` = 0.90) — corralled: sheltered, guarded, and **fed**.
///
/// Every consumer of a herd's ecology — regrowth, the MSY/policy ceilings, the phase classification,
/// the forecast, the expedition — resolves it *here*. **No call site may re-derive it**: a second copy
/// of this mapping is exactly how a forecast starts promising a number the take won't pay.
/// Returns an **owned** `EcologyConfig` (cheap — five `f32`s, `Copy`) rather than a borrow, because a
/// **wild** herd's curve now runs at the herd's own **per-species `regrowth_rate`** (Grazing Phase
/// 2b-ii): the wild ecology with only its `regrowth_rate` swapped for `herd.regrowth_rate`, leaving the
/// shared phase bands (`collapse_fraction`/`stressed_fraction`/`extinction_floor`) intact. The
/// pastoral/pen rungs keep their own faster `r` verbatim. This stays THE single seam — every consumer
/// (regrowth, MSY/policy ceilings, phase classification, forecast, expedition) reads the folded rate
/// here and nowhere re-derives it, so a wild rabbit and a wild mammoth breed at different rates without
/// a second copy of the mapping.
pub fn herd_ecology(herd: &Herd, fauna: &FaunaConfig) -> EcologyConfig {
    // **THE RATE INTERPOLATES; THE PHASE BANDS STEP.** `r` is a *payout* — how fast the flock
    // breeds — so a half-tamed herd breeds part-way between wild and pastoral, exactly as a
    // half-raised Field grows part-way between tended and Field (`forage::patch_ecology`). The
    // **bands** (`collapse_fraction` / `stressed_fraction` / `extinction_floor`) are the phase
    // classifier's cut points, not a payout: they come from the rung the herd **holds**, because
    // "Collapsing" is a word about a state and blending two definitions of it would invent a third.
    EcologyConfig {
        regrowth_rate: interpolate(&herd.standing(), |mark| {
            rung_regrowth_rate(HerdPayoff::of(mark.traits), herd, fauna)
        }),
        ..rung_ecology_bands(HerdPayoff::of(herd.standing().traits), fauna)
    }
}

/// **THE BREEDING RATE A RUNG BUYS**, asked about a rung the herd may not stand on — the animal twin
/// of `forage::rung_regrowth_gain`, and the seam [`herd_ecology`] interpolates over.
fn rung_regrowth_rate(rung: HerdPayoff, herd: &Herd, fauna: &FaunaConfig) -> f32 {
    match rung {
        HerdPayoff::Pen => managed_regrowth_rate(
            herd.regrowth_rate,
            fauna.husbandry.pen_gain * herd.breeding_gain,
            fauna,
        ),
        HerdPayoff::Pastoral => {
            managed_regrowth_rate(herd.regrowth_rate, fauna.husbandry.pastoral_gain, fauna)
        }
        HerdPayoff::Wild => herd.regrowth_rate,
    }
}

/// **A HERD THAT KNOWS NO BREEDING LESSON** - the multiplicative identity [`Herd::breeding_gain`] is
/// born with and falls back to.
pub const NO_BREEDING_GAIN: f32 = 1.0;

/// **EVERY BREEDING GAIN THE HERD'S OWNER'S LESSONS EARN IT** - the product of each `knowledge_gains`
/// entry on a rung the herd holds (or has passed) whose lesson `knows` reports held. Pure; the one
/// place the config's gains are folded, so [`stamp_breeding_gains`] is just this per herd.
pub fn herd_breeding_gain(herd: &Herd, ladder: &LadderConfig, knows: &dyn Fn(&str) -> bool) -> f32 {
    let held = herd.standing().held;
    ladder
        .rungs_of(held.branch)
        .into_iter()
        .filter(|rung| ladder.at_or_above(held, rung.rung_id()))
        .flat_map(|rung| rung.knowledge_gains.iter())
        .filter(|gain| knows(&gain.knowledge))
        .map(|gain| gain.regrowth_gain)
        .product()
}

/// **RE-STAMP EVERY HERD'S BREEDING GAIN** from what its owning people now knows - at the head of the
/// Logistics fauna chain, after the Population stage (where lessons are credited) of the turn before,
/// so it is current for this turn's regrowth and for the capture. An unowned herd earns nothing.
pub fn stamp_breeding_gains(
    mut registry: ResMut<HerdRegistry>,
    ladder: Res<crate::intensification::LadderConfigHandle>,
    discovery: Res<crate::resources::DiscoveryProgressLedger>,
) {
    let ladder = ladder.get();
    let threshold = ladder.knowledge.completion_threshold;
    for herd in registry.herds.iter_mut() {
        let gain = match herd.owner {
            Some(owner) => herd_breeding_gain(herd, &ladder, &|name| {
                crate::intensification::knows_lesson(&discovery, owner, name, threshold)
            }),
            None => NO_BREEDING_GAIN,
        };
        herd.breeding_gain = gain;
    }
}

/// **THE PHASE BANDS A RUNG CLASSIFIES AGAINST** — the ecology block whose cut points a herd holding
/// `rung` is judged by. Stepped rather than interpolated: see [`herd_ecology`].
fn rung_ecology_bands(rung: HerdPayoff, fauna: &FaunaConfig) -> EcologyConfig {
    match rung {
        HerdPayoff::Pen => fauna.husbandry.pen.ecology,
        HerdPayoff::Pastoral => fauna.husbandry.pastoral.ecology,
        HerdPayoff::Wild => fauna.ecology,
    }
}

/// The **pastoral** ecology a herd would live under: its per-species managed rate
/// (`min(husbandry_regrowth_cap, wild_r × pastoral_gain)`, Grazing 2d §3) folded into the pastoral
/// rung's shared phase bands. Retires the flat `pastoral.ecology.regrowth_rate`.
fn pastoral_ecology_for(herd: &Herd, fauna: &FaunaConfig) -> EcologyConfig {
    EcologyConfig {
        regrowth_rate: managed_regrowth_rate(
            herd.regrowth_rate,
            fauna.husbandry.pastoral_gain,
            fauna,
        ),
        ..fauna.husbandry.pastoral.ecology
    }
}

/// The **pen** ecology a herd would live under *if penned* — its per-species managed rate
/// (`min(husbandry_regrowth_cap, wild_r × pen_gain)`) folded into the pen rung's phase bands.
///
/// **Its only caller is [`hunt_forecast`]** — the *"what would this pay once penned?"* projection for
/// a herd that is not penned yet. A **live** penned herd never reaches it: [`herd_ecology`] assembles
/// the same ecology in its own right, interpolating [`rung_regrowth_rate`] over the herd's standing
/// and taking its bands from [`rung_ecology_bands`]. So this is a **second, independent expression of
/// one formula**, and what keeps the projection and the living herd agreeing is that both bottom out
/// in [`managed_regrowth_rate`] and the same `husbandry.pen.ecology` block — a retune that changes how
/// either side is *assembled*, rather than what those two seams say, parts them.
fn pen_ecology_for(herd: &Herd, fauna: &FaunaConfig) -> EcologyConfig {
    EcologyConfig {
        regrowth_rate: managed_regrowth_rate(
            herd.regrowth_rate,
            fauna.husbandry.pen_gain * herd.breeding_gain,
            fauna,
        ),
        ..fauna.husbandry.pen.ecology
    }
}

/// A managed rung's per-species growth rate (Grazing 2d §3): the herd's own wild `r` scaled by the
/// rung's `gain`, clamped to the stable-band cap so a fast breeder cannot be pushed into an
/// oscillating discrete-logistic rate. The one place the `wild_r × gain → capped r` mapping lives.
fn managed_regrowth_rate(wild_r: f32, gain: f32, fauna: &FaunaConfig) -> f32 {
    (wild_r * gain).min(fauna.husbandry.husbandry_regrowth_cap)
}

/// **THE capacity that actually bounds a herd** — its cached `carrying_capacity`. For a **mobile** herd
/// that is the range's ecological `K` (Grazing 2b-ii); for a **penned** herd it is the fenced
/// footprint's `K` (Grazing 2d — `capacity_fraction` is retired, a penned herd is no longer scaled off
/// the range). The twin of [`herd_ecology`] — same rule: no call site re-derives it.
pub fn herd_capacity(herd: &Herd, _fauna: &FaunaConfig) -> f32 {
    herd.carrying_capacity
}

/// **The per-species density (K) multiplier a husbandry STANDING buys** — domestication makes the land
/// hold *more* animals, non-linearly by species (the density ladder, orthogonal to the r-gains
/// `herd_ecology` folds in). A **corralled** herd multiplies its footprint `K` by the species'
/// [`SpeciesDef::pen_density`], a **mobile-tamed** herd by its [`SpeciesDef::pastoral_density`], and a
/// **wild** herd by [`DEFAULT_HUSBANDRY_DENSITY`] (`1.0`, so its `K` is byte-identical). Mirrors
/// `herd_ecology`'s rung dispatch exactly.
///
/// **The standing is a PARAMETER, and that is what keeps the two readings one expression.** The live
/// `K` passes the herd's own ([`CapacityStanding::live`]); the destination quote passes the standing
/// the build is climbing toward ([`herd_destination_capacity`]). A destination assembled out of a
/// second formula would agree with the sim only until one of them was retuned.
///
/// Resolved **live** by display name (`pen_density_for` / `pastoral_density_for`, the `taming_cost_multiplier_for`
/// path), never cached on the `Herd`, so a config retune reaches herds already on the map. Applied at
/// the single K seam [`ecological_carrying_capacity`] (the one place `herd.carrying_capacity` is
/// written), covering both the graze-derived and the fallback constant K.
pub fn herd_density_gain(standing: &RungStanding, herd: &Herd, fauna: &FaunaConfig) -> f32 {
    interpolate(standing, |mark| {
        rung_density_gain(HerdPayoff::of(mark.traits), herd, fauna)
    })
}

/// **WHAT A HERD EATS: `fodder_per_biomass × biomass ÷ density gain`** — the one expression for a herd's
/// feed demand, read by the grazing draw ([`advance_herd_grazing`]) and by the pen / tamed-herd hay
/// settlement (`systems::labor::settle_pen_hay`). Domestication lets the land hold `density_gain ×` more
/// animals ([`herd_density_gain`], applied at the K seam), and it does so by lowering each animal's
/// appetite by the same factor, so a herd standing at its `K` is fed by the land that sets that `K` and
/// hay covers only what poorer ground or a herd above `K` leaves. The gain is the herd's **live**
/// standing (`Herd::standing`), the one `CapacityStanding::live` hands the K seam. A wild herd's gain
/// is [`DEFAULT_HUSBANDRY_DENSITY`] (`1.0`), so its demand is the plain `fodder_per_biomass × biomass`.
pub fn herd_feed_demand(herd: &Herd, fauna: &FaunaConfig) -> f32 {
    let gain = herd_density_gain(&herd.standing(), herd, fauna);
    // Validation requires every density `>= 1.0`; a non-positive gain is unreachable, but a divide by
    // it would poison the demand, so it reads as the neutral gain.
    let gain = if gain > 0.0 {
        gain
    } else {
        DEFAULT_HUSBANDRY_DENSITY
    };
    (herd.fodder_per_biomass * herd.biomass / gain).max(0.0)
}

/// **THE DENSITY GAIN A RUNG BUYS**, asked about a rung the herd may not stand on — the animal twin
/// of `forage::rung_capacity_gain`, and the per-rung seam [`herd_density_gain`] interpolates over.
fn rung_density_gain(rung: HerdPayoff, herd: &Herd, fauna: &FaunaConfig) -> f32 {
    match rung {
        HerdPayoff::Pen => fauna.pen_density_for(&herd.species),
        HerdPayoff::Pastoral => fauna.pastoral_density_for(&herd.species),
        HerdPayoff::Wild => DEFAULT_HUSBANDRY_DENSITY,
    }
}

// **RETIRED: `pen_upkeep`** — `upkeep_per_biomass × biomass`, the food a pen drew from its keeper's
// larder, answered for every herd (a projection when unpenned) and exported as `penUpkeep`. **Human
// food is not animal feed.** A pen eats what a herd always ate — `fodder_per_biomass × biomass ÷ density gain` of
// grass, off its fenced footprint and out of the hay store — so there is no food-unit running cost
// left to quote, and nothing to subtract from `corral_yield` in a pre-commit preview. What a pen can
// still cost its keeper is *work* (`herders_needed`, the `animal:pen` rung's standing upkeep) and the
// hay a fodder Field has to grow; what it can never cost is bread.

// **RETIRED: `managed_yield_biomass`** — `(biomass − capacity × MSY_BIOMASS_FRACTION)`, the
// escapement ceiling with the floor nailed to Sustain and the ecology argument unused. See
// `pen_yield_biomass`'s gravestone: it is the whole reason the pen's re-expression is exact.

/// **The herders a managed herd demands, every turn** (intensification ladder slice 8):
/// `ceil((biomass / body_mass) / animals_per_herder)`, at least 1 for any herd that still has an
/// animal in it.
///
/// *Just because you aren't killing an animal doesn't mean you aren't tending them, making sure they
/// don't run off, repairing fences.* Before this, a pen of 2 and a pen of 200 needed the same single
/// keeper — only the **feed** scaled with the herd.
///
/// # ONE need, not two — the herders mind the herd AND slaughter it
///
/// A managed rung has **no separate harvest-side worker need**. The crew standing in the pen is the
/// crew that butchers, so `workers_needed` on a pastoral/penned source *is* this number, and the
/// standing cost is owed on **wait turns** too (a herd that cannot spare an animal still has to be
/// fed, watched and fenced). Contrast [`quantise_animal_take`]'s `carryable`, which is a *hunt*
/// concept.
///
/// # Wild hunting has NO maintenance, and that asymmetry is deliberate — do not "unify" them
///
/// A wild herd isn't yours: you don't mind it, you *find* it. So a wild hunt pays no standing cost —
/// and keeps its **carry cap** (`workers × per_worker_biomass_capacity`), because you must haul the
/// kill home across the range. A managed herd is the mirror: you pay every turn to keep it, and the
/// meat is already standing where your people are. **The models differ because the products differ:**
///
/// ```text
/// hunt    = reach + carry
/// harvest = maintain + take
/// ```
///
/// Collapsing them would either charge a hunter rent on an animal they do not own, or hand a rancher
/// their herd for free.
///
/// # Herding is HEADS, not tonnes
///
/// The denominator is per-**animal** ([`SpeciesDef::animals_per_herder`]), never per-biomass: a
/// shepherd minds ~300 sheep and a cowherd ~80 cattle, because you watch individuals and a heavier
/// beast is not proportionally more work. See that field for the unit error this replaced.
///
/// A herd with no `body_mass` (impossible — `validate()` requires it positive) or no animals left
/// presents no load at all.
///
/// # It is a MEASURE, not a demand — the ladder turns it into one
///
/// **The keeper count is an `upkeep` now** (`docs/plan_standing_upkeep.md` §2.4): the rung declares
/// `work_per_turn: 1.0, scaled_by: source_load`, so `upkeep_demand = loads` work units and
/// `upkeep_crew_needed = ceil(loads)` — which is the `ceil((biomass/body_mass)/animals_per_herder)`
/// this used to compute directly, hand for hand on every species. The arithmetic did not move; the
/// *authority* did, so a herd's standing cost is quoted in the same work units as everything else on
/// the ladder and the `max(1)` floor is gone as redundant (any positive load ceils to at least one).
pub fn herd_keeper_loads(biomass: f32, body_mass: f32, animals_per_herder: f32) -> f32 {
    // NaN-safe by construction: every guard is a positive test, so a NaN input falls through to `0`
    // (no load) rather than sneaking past a negated comparison.
    let sane = biomass > 0.0 && body_mass > 0.0 && animals_per_herder > 0.0;
    if !sane {
        return NO_KEEPER_LOAD;
    }
    herd_head_count(biomass, body_mass) / animals_per_herder
}

/// **HOW MANY ANIMALS ARE STANDING THERE** — `biomass / body_mass`, and the **one** place that
/// division is written.
///
/// # It is arithmetic, not a rate basis — read the note this revives
///
/// A function of this name was retired (see [`herd_rung_key`]) because it was being used as the
/// *scale term a rung's upkeep was quoted against*, which is the measurement error
/// [`crate::fauna_config::SpeciesDef::animals_per_herder`] exists to prevent: *"one keeper per 100
/// fowl but one per 2 boar"*. **That reading stays retired** — [`herd_keeper_loads`] still quotes
/// keeping per keeper-**load**, and this is simply the division inside it.
///
/// What legitimately *is* per head is a **standing yield**: a cow gives the same milk whatever the
/// crew size, so `docs/plan_pen_standing_yield.md`'s rates are per head by derivation rather than by
/// convention. Both readers go through here so no second `biomass / body_mass` can appear.
///
/// A herd with no animals, or the impossible non-positive `body_mass` (`FaunaConfig::validate` pins
/// it positive), presents [`NO_HEADS`]. NaN-safe by the same positive-test construction its caller
/// uses.
pub fn herd_head_count(biomass: f32, body_mass: f32) -> f32 {
    if !(biomass > 0.0 && body_mass > 0.0) {
        return NO_HEADS;
    }
    biomass / body_mass
}

/// **AN EMPTY HERD** — the head count of a herd with nothing standing in it. Named for
/// [`NO_KEEPER_LOAD`]'s reason: a bare `0.0` in a count position reads as a missing value rather
/// than *"there is nothing here"*.
pub const NO_HEADS: f32 = 0.0;

/// **AN UNFRAYED HERD** — the floor of [`Herd::neglect_pressure`], and the reading of a herd whose
/// keeping has been met long enough to work off every turn of neglect. Named rather than a bare `0.0`
/// because "no pressure" is a state the recovery rate is *aimed* at, not merely an initial value.
pub const NO_NEGLECT_PRESSURE: f32 = 0.0;

/// **THE WHOLE HERD** — the ceiling on a shed fraction: you cannot lose more animals than are
/// standing there. Named because the accelerating rate reaches it quickly by design, so the clamp is
/// a reachable state rather than a defensive rail. Also the top of
/// [`Herd::standing_output_fraction`]'s range, where it means *"every head is kept for milk"*.
const WHOLE_HERD: f32 = 1.0;

/// **AN ALL-MEAT HERD** — the floor of [`Herd::standing_output_fraction`], and every herd's reading
/// before a player pays to change it. Named rather than a bare `0.0` because *"nothing is committed
/// to standing output"* is a deliberate state and the arc's byte-identical baseline, not an unset
/// value.
pub const NO_STANDING_COMMITMENT: f32 = 0.0;

/// **NOTHING IS HELD BACK FOR MILK** — [`Herd::meat_take_fraction`] at
/// [`NO_STANDING_COMMITMENT`], which is what every source on the map reads until a player pays to
/// change one. Named because a bare `1.0` in a multiplier position says nothing about what it
/// leaves alone.
pub const WHOLE_TAKE_IS_MEAT: f32 = 1.0;

/// **A herd that presents nothing to mind** — an empty herd, or one whose species declares no
/// `animals_per_herder`. Named because a bare `0.0` in a load position reads as a missing value
/// rather than the deliberate *"there is nothing here to keep"* it is.
pub const NO_KEEPER_LOAD: f32 = 0.0;

/// **ONE keeper-load** — the measure at which a rung's `upkeep.work_per_turn` is quoted, so
/// `rung.upkeep_demand(ONE_KEEPER_LOAD)` reads back *"the work one keeper-load costs"*. It is the
/// animal branch's twin of [`crate::forage::ONE_TENDER_LOAD`], and the divisor that turns a
/// shortfall in **work** back into a shortfall in **loads**.
pub const ONE_KEEPER_LOAD: f32 = 1.0;

/// **THE SIZE TIER THIS HERD'S FENCE HAS REACHED** - read off its footprint (`pen_radius`, the
/// extension rings) against the `size_tiers` of the highest rung it holds that declares any. `None`
/// below the first tier, on a herd holding no tiered rung, and on a wild or merely tamed herd. A
/// derived standing, recomputed every time it is asked: nothing is stored, so there is nothing to
/// go stale. (A fence's radius only ever grows - `accrue_pen_extension` is its one mutator - so a
/// herd never falls out of a tier it has reached.)
pub fn herd_size_tier<'a>(herd: &Herd, ladder: &'a LadderConfig) -> Option<&'a SizeTier> {
    let held = herd.standing().held;
    ladder
        .rungs_of(held.branch)
        .into_iter()
        .rev()
        .filter(|rung| ladder.at_or_above(held, rung.rung_id()))
        .find(|rung| !rung.size_tiers.is_empty())
        .and_then(|rung| rung.size_tier_for(herd.pen_radius))
}

/// **THE KEEPER LOAD THE WORK TERM OF A HERD'S KEEPING IS STRUCK AT** - [`herd_keeper_load`] divided
/// by the size tier's `keeper_ratio_gain` (a Ranch minds more head per keeper), and the raw load for
/// a herd in no tier. **Only the work term reads this**: the fence-mending (material) term keeps
/// scaling with [`herd_keeper_load`] itself, because a fence needs mending in proportion to the herd
/// it holds however few hands tend it.
pub fn herd_work_keeper_load(herd: &Herd, fauna: &FaunaConfig, ladder: &LadderConfig) -> f32 {
    let gain =
        herd_size_tier(herd, ladder).map_or(NO_KEEPER_RATIO_GAIN, |tier| tier.keeper_ratio_gain);
    herd_keeper_load(herd, fauna) / gain
}

/// A herd in no size tier minds the head per keeper its species always did.
const NO_KEEPER_RATIO_GAIN: f32 = 1.0;

/// [`herd_keeper_loads`] for a herd, resolving its species' `animals_per_herder` live off the config.
pub fn herd_keeper_load(herd: &Herd, fauna: &FaunaConfig) -> f32 {
    herd_keeper_loads(
        herd.biomass,
        herd.body_mass,
        fauna.animals_per_herder_for(&herd.species),
    )
}

/// [`Herd::herders_needed`] for a herd, resolving its species' `animals_per_herder` live off the
/// config (the `taming_cost_multiplier_for` path — a retune reaches herds already on the map). `0`
/// for a herd that is not on a managed rung: a **wild** herd has no keepers, by design (see
/// [`Herd::herders_needed`]).
///
/// # "Managed" is `is_corralled() || owner.is_some()` — a herd you have STARTED to tame, not only a
/// finished one
///
/// **Herders set how large a tame flock you can HOLD; `Tame` is what earns the tameness.** Scoping the
/// requirement to `is_domesticated()` (progress *exactly* `1.0`) instead looks right and is a trap:
/// the flag is a **threshold**, so a herd still mid-taming (an `owner`, but progress `< 1.0`) would owe
/// no keepers and never shed — yet it is just as much your herd to hold. A managed herd whose herders
/// cannot hold all its animals **sheds the overage to the wild web** (`shed_uncontained_animals`); it
/// does **not** bleed tameness — tameness is permanent, it leaves only *with the animals that leave*
/// (neglect sheds animals, not the meter). Full abandonment sheds the whole flock and the empty herd
/// despawns. Pinned by `fauna_husbandry::neglect_never_un_tames_a_herd` and
/// `the_shed_is_bounded_by_the_true_overage_near_a_ceil_boundary`.
///
/// `owner.is_some()` is exactly "somebody's herd" — a **wild** herd (no owner, no pen) reads `0` and is
/// untouched. `corral_at` does **not** require domestication (it gates on `can_pen()` only), so the
/// `is_corralled()` half keeps a penned-but-untamed fixture staffed.
///
/// # ⛔ IT DOES NOT INTERPOLATE, AND IT IS NOT THE KEEPING BILL'S CREW
///
/// This is the **standing requirement**: how many keepers a flock of this species and this size wants,
/// read off the rung's own rate at the herd's keeper load. It is a function of *head count*, not of how
/// far up a rung the herd has been worked — deliberately, because everything downstream of it needs it
/// that way. The hysteresis ([`Herd::stabilize_herders_needed`], seeded from [`raw_herders_needed`])
/// exists to damp the **head count** breathing across an `animals_per_herder` multiple, and a term
/// sliding with a build meter underneath it would be a second, undamped source of the same flicker.
/// [`would_be_herders_needed`] must state a crew for
/// a herd at position **zero**, where an interpolated answer is `0` — the whole startup lag it was
/// written to close. And the wire's `herdersNeeded` is read by the client as *"is this a managed herd
/// that owes keepers at all"*, with `herdersNeededIfManaged == herdersNeeded` pinned on every managed
/// herd; interpolating here would break that on every herd mid-`Tame`.
///
/// **The hands the bill takes is [`herd_upkeep_workers_needed`]** (`ceil` of [`herd_keeping_basis`]),
/// which is what `upkeepWorkersNeeded` publishes and what the compose sheet's `KEEPERS` row quotes.
/// The two agree at the top of a rung and diverge below it.
pub fn herd_herders_needed(herd: &Herd, fauna: &FaunaConfig, ladder: &LadderConfig) -> u32 {
    if !(herd.is_corralled() || herd.owner.is_some()) {
        return 0;
    }
    // **The hysteresis-stabilized requirement is the source of truth** (`Herd::herders_needed`,
    // seeded every turn by `stabilize_herders_needed` in `advance_husbandry`). A `> 0` value is a
    // real, deadband-stabilized count — return it so the requirement doesn't flicker ±1 as the herd
    // breathes across an `animals_per_herder` multiple.
    if herd.herders_needed > 0 {
        return herd.herders_needed;
    }
    // `0` = not yet stabilized: a herd the turn it becomes managed (before the next `advance_husbandry`
    // seeds it) or a test-built managed herd. Fall back to the raw count so it is never wrong for a
    // turn — **through the ladder**, which owns the definition since the demand became an upkeep.
    raw_herders_needed(herd, fauna, ladder)
}

/// **THE unstabilized keeper count** — the rung's own `upkeep_crew_needed` at this herd's keeper
/// load, and the single definition of *how many hands a herd wants*
/// (`docs/plan_standing_upkeep.md` §2.4). [`herd_herders_needed`] prefers the hysteresis-stabilized
/// field and falls back to this; [`Herd::stabilize_herders_needed`] is *seeded* from it.
///
/// `0` for a herd standing on no keeping rung, and for one whose rung declares no upkeep.
pub fn raw_herders_needed(herd: &Herd, fauna: &FaunaConfig, ladder: &LadderConfig) -> u32 {
    herd_keeping_rung(herd, ladder).map_or(0, |rung| {
        rung.upkeep_crew_needed(herd_work_keeper_load(herd, fauna, ladder))
    })
}

/// **The crew this herd WOULD owe if it were managed** — ownership-INDEPENDENT (fauna neglect-escape,
/// the taming-startup-lag fix). Identical to [`herd_herders_needed`] **except the gate**: it returns `0`
/// only for a species that can never be tamed (`!can_domesticate()` — a `Wild` husbandry ceiling), where
/// `herd_herders_needed` returns `0` for any herd not *yet* owned/corralled.
///
/// On the turn a **Tame/Corral** (investment) assignment starts, ownership has not been set yet
/// (`accrue_domestication` runs later, in Population), so the ownership-gated count reads `0` and the crew
/// collapses to the take-side hauler count — the herd reads "1 of N working" on a full crew for a turn. An
/// investment assignment *means* the herd is being managed, so its herder requirement is the
/// biomass-derived crew regardless of whether ownership is recorded yet. Call this for an investment
/// policy, [`herd_herders_needed`] for an extractive one (a wild Sustain-hunted herd must stay
/// ownership-gated to `0`, or its `herded_fraction` would drop below `1` and it would falsely read
/// under-herded and shed). Both the labor arm and the `herdersNeededIfManaged` wire field resolve through
/// this — one definition.
///
/// **Prefers the hysteresis-stabilized `Herd::herders_needed`** exactly as `herd_herders_needed` does, so
/// an *already-managed* herd (owner set — e.g. a corralled herd under `Corral`) returns the stabilized
/// count and does not re-flicker ±1; only a not-yet-owned tameable herd (field `0`) falls back to the raw
/// ceil. So for every managed herd this equals `herd_herders_needed` — they diverge only where the
/// ownership gate does.
pub fn would_be_herders_needed(herd: &Herd, fauna: &FaunaConfig, ladder: &LadderConfig) -> u32 {
    if !herd.can_domesticate(ladder) {
        return 0;
    }
    if herd.herders_needed > 0 {
        return herd.herders_needed;
    }
    // **The rung it WOULD stand on**, since it may not stand on one yet: an unowned tameable herd
    // has no keeping rung, so asking `raw_herders_needed` would answer `0` — the very startup lag
    // this function exists to close.
    ladder
        .rung(herd_rung_with(
            ladder,
            if herd.is_corralled() {
                RungTrait::Enclosed
            } else {
                RungTrait::Domesticated
            },
        ))
        .upkeep_crew_needed(herd_work_keeper_load(herd, fauna, ladder))
}

/// A fully-kept managed herd — the neutral value of [`herd_herded_fraction`], and what a herd with no
/// keeper demand reads. Mirrors [`PEN_FULLY_FED`].
pub const FULLY_HERDED: f32 = 1.0;

/// **A managed herd nobody kept** — the floor of [`herd_herded_fraction`], and the reading a herd
/// whose keepers never showed up gets. A *wild* herd reads [`FULLY_HERDED`] instead: it demands no
/// keepers, so "unstaffed" would be a lie that sheds it for free.
pub const NOT_HERDED: f32 = 0.0;

// **RETIRED: `pen_yield_biomass`** — the pen's own managed production. Its whole body was
// `managed_yield_biomass`, i.e. the escapement ceiling at a **hardcoded** `MSY_BIOMASS_FRACTION`
// floor, which is precisely why re-expressing it as the ordinary floor-live draw changed the settled
// yield by **nothing at Sustain** and everything at every other floor: the pen was already taking an
// escapement ceiling, it just refused to read the player's dial.

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct HerdTelemetryEntry {
    pub id: String,
    pub label: String,
    pub species: String,
    pub size_class: String,
    pub huntable: bool,
    /// Ecological health band string (see `EcologyPhase::as_str`).
    pub ecology_phase: String,
    /// Husbandry progress as a `[0.0, 1.0]` **fraction** of this herd's own taming job
    /// ([`crate::intensification::build_fraction`]) — the meter itself is in absolute work units, and
    /// the sim divides here so the wire keeps the range every shipped readout already renders.
    pub domestication: f32,
    /// Rung 1c corral state: `true` iff the herd is penned (`Herd::is_corralled`). Client shows a
    /// place-bound corral indicator distinct from a mobile domesticated herd.
    pub corralled: bool,
    /// Pen-construction progress as a `[0.0, 1.0]` **fraction** of this herd's own pen job — the
    /// client's "pen building N%" meter while a keeper works the herd with the `Corral` improvement
    /// in flight. Divided at capture, like `domestication` above.
    pub corral_progress: f32,
    pub position: UVec2,
    pub biomass: f32,
    pub route_length: u32,
    pub next_position: Option<UVec2>,
}

#[derive(Resource, Debug, Clone, Default, Serialize, Deserialize)]
pub struct HerdRegistry {
    pub herds: Vec<Herd>,
}

impl HerdRegistry {
    /// **CLEAR EVERY SOURCE'S PER-TURN BUILD SCRATCH - what a restore does so a load never republishes
    /// a stale date.** The scratch is stamped by the labor pass and cleared by the decay pass each
    /// turn, yet the checkpoint carries it, so a loaded world's first frame repeated the last
    /// turn's stamp (a pre-fix 2,101,109-turn date outlived the fix that removed it). Cleared here
    /// the frame reads "not yet estimated" until the first turn restamps it.
    pub(crate) fn clear_build_scratch(&mut self) {
        for herd in &mut self.herds {
            herd.clear_build_estimate();
        }
    }

    pub fn clear(&mut self) {
        self.herds.clear();
    }

    pub fn find(&self, id: &str) -> Option<&Herd> {
        self.herds.iter().find(|herd| herd.id == id)
    }

    pub fn entries(&self) -> &[Herd] {
        &self.herds
    }

    pub fn snapshot_entries(&self, ladder: &LadderConfig) -> Vec<HerdTelemetryEntry> {
        self.herds
            .iter()
            .map(|herd| to_entry(herd, ladder))
            .collect()
    }

    /// Number of domesticated groups owned by `faction`. The seam the future
    /// `SedentarizationScore` reads for its "domestication progress" input.
    pub fn domesticated_count(&self, faction: FactionId) -> usize {
        self.herds
            .iter()
            .filter(|herd| herd.is_domesticated() && herd.owner == Some(faction))
            .count()
    }
}

#[derive(Resource, Debug, Clone, Default, Serialize, Deserialize)]
pub struct HerdTelemetry {
    pub entries: Vec<HerdTelemetryEntry>,
}

#[derive(Resource, Debug, Clone, Default)]
pub struct HerdDensityMap {
    pub width: u32,
    pub height: u32,
    samples: Vec<f32>,
}

impl HerdDensityMap {
    pub fn rebuild(&mut self, grid_size: UVec2, registry: &HerdRegistry) {
        let samples: Vec<(UVec2, f32)> = registry
            .herds
            .iter()
            .map(|herd| (herd.position(), herd.biomass))
            .collect();
        self.rebuild_from_samples(grid_size, &samples);
    }

    pub fn rebuild_from_samples(&mut self, grid_size: UVec2, herds: &[(UVec2, f32)]) {
        let width = grid_size.x.max(1);
        let height = grid_size.y.max(1);
        let total = width.saturating_mul(height).max(1);
        if self.width != width || self.height != height || self.samples.len() != total as usize {
            self.width = width;
            self.height = height;
            self.samples = vec![0.0; total as usize];
        } else {
            self.samples.fill(0.0);
        }

        for (pos, biomass) in herds {
            if pos.x >= self.width || pos.y >= self.height {
                continue;
            }
            let idx = (pos.y as usize) * self.width as usize + pos.x as usize;
            self.samples[idx] += *biomass;
        }
    }

    pub fn density_at(&self, pos: UVec2) -> f32 {
        if self.samples.is_empty() || pos.x >= self.width || pos.y >= self.height {
            return 0.0;
        }
        let idx = (pos.y as usize) * self.width as usize + pos.x as usize;
        self.samples.get(idx).copied().unwrap_or(0.0)
    }

    pub fn normalized_density_at(&self, pos: UVec2) -> f32 {
        normalize_density(self.density_at(pos))
    }

    pub fn normalized_pair_average(&self, a: UVec2, b: UVec2) -> f32 {
        let avg = 0.5 * (self.density_at(a) + self.density_at(b));
        normalize_density(avg)
    }

    pub fn normalized_average(&self) -> f32 {
        normalize_density(self.average_density())
    }

    pub fn average_density(&self) -> f32 {
        if self.samples.is_empty() {
            return 0.0;
        }
        let total: f32 = self.samples.iter().copied().sum();
        total / (self.samples.len() as f32)
    }

    pub fn max_density(&self) -> f32 {
        self.samples
            .iter()
            .copied()
            .fold(0.0f32, |acc, value| acc.max(value))
    }
}

fn normalize_density(value: f32) -> f32 {
    if value <= 0.0 {
        0.0
    } else {
        (value / HERD_DENSITY_REFERENCE_BIOMASS).clamp(0.0, 1.0)
    }
}

/// **Why a species cannot stand on a tile** - the ONE habitat predicate ([`habitat_refusal`]) the
/// initial spawn, the predator spawn and a scenario's placed herd all ask, so a placed herd is fitted
/// by exactly the rules worldgen seats one by.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum HabitatRefusal {
    /// The tile is water (the terrain it is), or off the map (`None`).
    NotLand(Option<sim_runtime::TerrainType>),
    /// The tile's food module (`None`: it has none) is not among the species' `host_biomes`.
    DoesNotHost(Option<FoodModule>),
    /// The species' `adjacent_water` rule is not met by the tile's shore.
    NeedsShore(ShoreRequirement),
    /// A carnivore's prey-derived `K` here is under its smallest spawn size.
    TooLittlePrey,
}

impl std::fmt::Display for HabitatRefusal {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            HabitatRefusal::NotLand(Some(terrain)) => write!(f, "tile is {terrain:?}"),
            HabitatRefusal::NotLand(None) => write!(f, "tile is off the map"),
            HabitatRefusal::DoesNotHost(Some(module)) => {
                write!(f, "does not host {}", module.as_str())
            }
            HabitatRefusal::DoesNotHost(None) => write!(f, "does not host a tile with no module"),
            HabitatRefusal::NeedsShore(ShoreRequirement::Salt) => {
                write!(f, "needs salt water beside it")
            }
            HabitatRefusal::NeedsShore(ShoreRequirement::Fresh) => {
                write!(f, "needs fresh water beside it")
            }
            HabitatRefusal::NeedsShore(_) => write!(f, "needs water beside it"),
            HabitatRefusal::TooLittlePrey => write!(f, "too little prey in reach"),
        }
    }
}

/// The prey a carnivore's spawn gate measures against: the herbivore index and the sensing radius.
#[derive(Debug, Clone, Copy)]
pub struct PreyReach<'a> {
    pub index: &'a [PreyDatum],
    pub radius: u32,
}

impl PreyReach<'static> {
    /// No prey at all - for a caller whose species are herbivores, which never read it.
    pub const NONE: PreyReach<'static> = PreyReach {
        index: &[],
        radius: 0,
    };
}

/// **THE HABITAT PREDICATE**: `None` when `def` may stand on `pos`, else the first reason it cannot.
///
/// In order: the tile is land; its food module is one the species hosts (migratory species too: their
/// anchors read `host_biomes` as suitability); the `adjacent_water` shore rule; and, for a carnivore,
/// the prey gate (`carnivore_k_at >= min_spawn_biomass`). It draws no random numbers, so the spawn can
/// ask it per candidate without moving a draw.
#[allow(clippy::too_many_arguments)]
pub fn habitat_refusal(
    def: &SpeciesDef,
    pos: UVec2,
    width: u32,
    height: u32,
    wrap: bool,
    registry: &TileRegistry,
    tiles: &Query<&Tile>,
    prey: &PreyReach,
) -> Option<HabitatRefusal> {
    if !is_land_tile(pos, registry, tiles) {
        return Some(HabitatRefusal::NotLand(tile_terrain(pos, registry, tiles)));
    }
    site_refusal(def, pos, width, height, wrap, registry, tiles, prey)
}

/// **[`habitat_refusal`] without the land test**: the hosted module, the shore rule and the prey gate.
///
/// The spawn passes filter their candidate species through THIS, not the whole predicate: a lake or an
/// inland sea carries a food module, so a water tile is still a winner there, and the spawn has always
/// drawn its species and route length on it before `build_short_route` finds it is not land. Asking the
/// land test first would end that tile's draws early and move every placement after it. Land stays
/// enforced by `build_short_route` in the spawn, by [`habitat_refusal`] everywhere else.
#[allow(clippy::too_many_arguments)]
pub fn site_refusal(
    def: &SpeciesDef,
    pos: UVec2,
    width: u32,
    height: u32,
    wrap: bool,
    registry: &TileRegistry,
    tiles: &Query<&Tile>,
    prey: &PreyReach,
) -> Option<HabitatRefusal> {
    let module = module_at(pos, registry, tiles);
    if !module.is_some_and(|module| def.hosts_biome(module.as_str())) {
        return Some(HabitatRefusal::DoesNotHost(module));
    }
    if def.adjacent_water.is_required() {
        let (has_salt, has_fresh) = adjacent_water_kinds(pos, width, height, wrap, registry, tiles);
        if !def.adjacent_water.satisfied_by(has_salt, has_fresh) {
            return Some(HabitatRefusal::NeedsShore(def.adjacent_water));
        }
    }
    if def.diet == Diet::Carnivore
        && carnivore_k_at(
            pos,
            def.combat.attack,
            def.prey_per_biomass,
            prey.index,
            prey.radius,
            width,
            wrap,
        ) < def.min_spawn_biomass()
    {
        return Some(HabitatRefusal::TooLittlePrey);
    }
    None
}

/// **The one construction of a freshly spawned herd of a species**: the `Herd::new` call, the cached
/// husbandry ceiling and the first ecology phase. The three spawn passes and a scenario's placed herd
/// all build through it.
pub fn herd_from_species(
    id: String,
    def: &SpeciesDef,
    route: Vec<UVec2>,
    biomass: f32,
    carrying_capacity: f32,
    fauna: &FaunaConfig,
    root: RungStanding,
) -> Herd {
    let mut herd = Herd::new(
        id,
        def.display_name.clone(),
        def.size_class,
        route,
        biomass,
        carrying_capacity,
        def.fodder_per_biomass,
        def.regrowth_rate_or(fauna.ecology.regrowth_rate),
        def.body_mass,
        root,
    );
    // Cache the species' husbandry ceiling (Grazing 2d-δ) so the gates read a herd field.
    herd.husbandry_ceiling = def.husbandry_ceiling;
    herd.refresh_ecology_phase(fauna);
    herd
}

/// **Is this herd standing above the biomass `advance_herds` disperses a herd under?** The one
/// expression: the herd's own rung ecology's `extinction_floor` times its capacity. (The caller adds
/// the exemptions for a penned or owned herd.)
pub fn herd_above_extinction_floor(herd: &Herd, fauna: &FaunaConfig) -> bool {
    herd.biomass > herd_ecology(herd, fauna).extinction_floor * herd_capacity(herd, fauna)
}

/// Where a migratory route's home range is seeded: on a tile drawn from the suitable list (the
/// spawn), or on a tile the caller names (a scenario's placed herd, which must stand where it said).
#[derive(Debug, Clone, Copy)]
pub(crate) enum SeedTile {
    Drawn,
    At(UVec2),
}

/// Every land tile bucketed by its food module, in `(y, x)` scan order, so each species' suitable-tile
/// slice is a cheap concat ([`suitable_tiles_for`]).
pub(crate) fn suitable_tiles_by_module(
    width: u32,
    height: u32,
    registry: &TileRegistry,
    tiles: &Query<&Tile>,
) -> BTreeMap<FoodModule, Vec<UVec2>> {
    let mut by_module: BTreeMap<FoodModule, Vec<UVec2>> = BTreeMap::new();
    for y in 0..height {
        for x in 0..width {
            let pos = UVec2::new(x, y);
            if let Some(module) = module_at(pos, registry, tiles) {
                by_module.entry(module).or_default().push(pos);
            }
        }
    }
    by_module
}

/// One herd worldgen spawned: its runtime id, species display name and spawn tile (the first step of
/// its route).
#[derive(Debug, Clone)]
pub struct WorldgenHerdRecord {
    pub id: String,
    pub species: String,
    pub spawn: UVec2,
}

/// **Every herd `spawn_initial_herds` made, as it made them** - the record a scenario export reads to
/// find a worldgen herd that has since died out (the registry no longer holds it, and a reload would
/// spawn it again). Written once by the fresh-spawn branch; absent on a world whose herds were
/// restored from a save, which never ran the spawn. Never part of `SimState`, a save or a snapshot.
#[derive(Resource, Debug, Clone, Default)]
pub struct WorldgenHerdRoster {
    pub herds: Vec<WorldgenHerdRecord>,
}

#[allow(clippy::too_many_arguments)]
pub fn spawn_initial_herds(
    mut commands: Commands,
    mut registry: ResMut<HerdRegistry>,
    mut telemetry: ResMut<HerdTelemetry>,
    mut density: ResMut<HerdDensityMap>,
    config: Res<SimulationConfig>,
    start_location: Res<StartLocation>,
    tile_registry: Res<TileRegistry>,
    tiles: Query<&Tile>,
    world_seed: Option<Res<WorldGenSeed>>,
    fauna_config: Res<FaunaConfigHandle>,
    ladder_config: Res<LadderConfigHandle>,
) {
    let ladder = ladder_config.get();
    if !registry.herds.is_empty() {
        telemetry.entries = registry
            .herds
            .iter()
            .map(|herd| to_entry(herd, &ladder))
            .collect();
        density.rebuild(config.grid_size, &registry);
        return;
    }

    let fauna = fauna_config.get();
    // **Every fresh herd starts at the herd ladder's root** - the ladder is read once, here.
    let root = RungStanding::unstarted_on(&ladder, ladder.branch_of_kind(SourceKind::Herd));
    let seed = world_seed
        .map(|seed| seed.0)
        .unwrap_or_else(|| config.map_seed);
    let mut rng = if seed == 0 {
        SmallRng::from_entropy()
    } else {
        SmallRng::seed_from_u64(seed ^ 0xFA1A_FEED)
    };

    let width = config.grid_size.x.max(4);
    let height = config.grid_size.y.max(4);
    let wrap = config.map_topology.wrap_horizontal;
    // **The migratory anchor is a property of the MAP, not of a people.** Long-range herds range
    // across the whole world, so their anchor asks where the best ground turned out to be — the
    // lowest-id faction's start, which in a one-faction world is the only one there is.
    let base = start_location
        .anchor_position()
        .unwrap_or(UVec2::new(width / 2, height / 2));

    let mut herds = Vec::new();
    // 1. Long-range migratory herds — anchored on host-biome-suitable tiles across the map, with
    //    each species drawn from the config's migratory rows.
    spawn_migratory_herds(
        &fauna,
        base,
        width,
        height,
        &tile_registry,
        &tiles,
        &mut rng,
        &mut herds,
        wrap,
        root,
    );
    // 2. Short-range wild game — biome-density placement across the whole map.
    spawn_short_range_game(
        &fauna,
        width,
        height,
        wrap,
        &tile_registry,
        &tiles,
        &mut rng,
        &mut herds,
        root,
    );
    // 3. Predator packs — a dedicated, capped, well-spaced pass (Predators Phase 1a) so predators are
    //    rare and do NOT consume the `max_total_game` prey budget. Runs AFTER the herbivore pool so it
    //    does not perturb its RNG draws (a carnivore-free config seats nothing here).
    spawn_predators(
        &fauna,
        width,
        height,
        wrap,
        &tile_registry,
        &tiles,
        &mut rng,
        &mut herds,
        root,
    );

    commands.insert_resource(WorldgenHerdRoster {
        herds: herds
            .iter()
            .map(|herd| WorldgenHerdRecord {
                id: herd.id.clone(),
                species: herd.species.clone(),
                spawn: herd
                    .route
                    .first()
                    .copied()
                    .unwrap_or_else(|| herd.position()),
            })
            .collect(),
    });
    registry.herds = herds;
    telemetry.entries = registry.snapshot_entries(&ladder);
    density.rebuild(config.grid_size, &registry);
}

fn log_herd_spawn(herd: &Herd) {
    let position = herd.position();
    info!(
        target: "shadow_scale::analytics",
        event = "herd_spawn",
        herd = %herd.id,
        label = %herd.label,
        species = %herd.species,
        x = position.x,
        y = position.y,
        biomass = herd.biomass,
        route_length = herd.route_length(),
    );
}

/// **A MIGRATORY HERD'S WHOLE CORRIDOR**, anchor to anchor round the cycle (last → first included),
/// traced one hex at a time with [`best_land_neighbor_toward`] — the very step a `Migrate` leg takes
/// in [`advance_herd_roam`], against the same land and graze layer — so the tiles are the ones the
/// live herd walks from its anchors.
///
/// **Each leg is bounded**: every step strictly closes the hex distance to the next anchor, so a leg
/// is at most that distance long, and a leg with no land step that gets closer is **hemmed** — it
/// stops where it stands, exactly as the live herd does (`!moved` ends a Migrate leg), and the next
/// leg sets out from there. Returns the tiles in walk order (duplicates where legs share ground) and
/// how many legs were hemmed short.
///
/// ⛔ **It traces from the ANCHORS, and the live herd starts each leg from wherever its loiter left
/// it** (up to `loiter_radius` off the anchor). The two converge on the same target and share most of
/// the corridor, but the first few hexes of a live leg can differ from the traced ones.
#[allow(clippy::too_many_arguments)]
pub fn migratory_corridor_tiles(
    herd: &Herd,
    registry: &TileRegistry,
    tiles: &Query<&Tile>,
    graze: &GrazeRegistry,
    roads: Option<&crate::routes::RoadRegistry>,
    width: u32,
    height: u32,
    wrap: bool,
) -> (Vec<UVec2>, usize) {
    let mut walked = Vec::new();
    let mut hemmed_legs = 0;
    let anchors = &herd.route;
    if anchors.len() < MIN_CORRIDOR_ANCHORS {
        return (walked, hemmed_legs);
    }
    // **The walk is continuous across legs**: a hemmed leg ends where the herd stands, and the live
    // herd starts its next leg from there, not from the anchor it never reached.
    let mut cursor = anchors[0];
    walked.push(cursor);
    for i in 0..anchors.len() {
        let target = anchors[(i + 1) % anchors.len()];
        while cursor != target {
            match best_land_neighbor_toward(
                cursor, target, registry, tiles, graze, roads, width, height, wrap,
            ) {
                Some(next) => {
                    cursor = next;
                    walked.push(cursor);
                }
                None => {
                    hemmed_legs += 1;
                    break;
                }
            }
        }
    }
    (walked, hemmed_legs)
}

/// The fewest anchors a route needs to have a corridor at all — two distinct grounds to walk between.
const MIN_CORRIDOR_ANCHORS: usize = 2;

/// **THE GAME TRAILS THE HERDS WORE BEFORE THE GAME BEGAN** (issue #215) — every migratory herd's
/// corridor stamped as a full `route:trail` at world creation.
///
/// The herds did not come into existence at turn 0; they have walked these corridors for
/// generations. Worn in live, a corridor took ~300 turns to become a trail, by which time the map
/// has built roads and the herds may be hunted out — so the world starts with the trails already in
/// the ground: position at [`crate::routes::traffic_ceiling`] (the top of the free floor, never
/// a billed road), no keeper, a fresh idle count, and `herd_idle_turns` at `Some(0)` so the game
/// trail's own disuse grace starts now. A tile already above the ceiling keeps its position.
///
/// **It runs once, in the Startup worldgen chain after the graze layer** — the live Migrate step
/// reads that layer, so the trace must too — and so never on a load (`save::worldgen_wanted`
/// suppresses the chain; the saved `RoadRegistry` carries the trails) and never for a herd that
/// arrives mid-game, which wears its trail in live. **It draws no random numbers**: a pure function
/// of the herds' routes and the land, so no seeded roll anywhere shifts.
#[allow(clippy::too_many_arguments)]
pub fn stamp_migratory_game_trails(
    herds: Res<HerdRegistry>,
    mut roads: ResMut<crate::routes::RoadRegistry>,
    ladder_config: Res<LadderConfigHandle>,
    config: Res<SimulationConfig>,
    tile_registry: Res<TileRegistry>,
    tiles: Query<&Tile>,
    graze: Option<Res<GrazeRegistry>>,
) {
    let ladder = ladder_config.get();
    let ceiling = crate::routes::traffic_ceiling(&ladder);
    let width = config.grid_size.x.max(1);
    let height = config.grid_size.y.max(1);
    let wrap = config.map_topology.wrap_horizontal;
    let empty_graze = GrazeRegistry::default();
    let graze = graze.as_deref().unwrap_or(&empty_graze);
    // ⛔ **EVERY CORRIDOR IS TRACED BEFORE ANY IS STAMPED**, against the roads as they stood before
    // this pass — `trace_path`'s rule. The trace prefers a road among equally good steps, so stamping
    // herd by herd would let the first herd's trail steer the second's trace, making the corridors
    // depend on the order the registry lists the herds. At world creation the registry is empty, so
    // every trace is the bare land walk.
    let traced: Vec<(&Herd, Vec<UVec2>, usize)> = herds
        .herds
        .iter()
        .filter(|herd| herd.size_class == SizeClass::Migratory)
        .map(|herd| {
            let (corridor, hemmed_legs) = migratory_corridor_tiles(
                herd,
                &tile_registry,
                &tiles,
                graze,
                Some(&roads),
                width,
                height,
                wrap,
            );
            (herd, corridor, hemmed_legs)
        })
        .collect();
    for (herd, corridor, hemmed_legs) in traced {
        for tile in &corridor {
            let road = roads.road_or_trail(*tile, &ladder);
            let worn = road.position().max(ceiling);
            road.set_position(worn, &ladder);
            road.idle_turns = crate::intensification::NEGLECT_NONE;
            road.herd_idle_turns = Some(crate::intensification::NEGLECT_NONE);
        }
        info!(
            target: "shadow_scale::analytics",
            event = "herd_corridor_stamped",
            herd = %herd.id,
            tiles = corridor.len(),
            hemmed_legs,
        );
    }
}

/// Long-range migratory herds: a handful of cross-region walkers, as many as
/// `abundance.migratory` budgets for the map size, species drawn from the config's migratory rows.
///
/// **`host_biomes` is LIVE for migratory species** (it was previously ignored): a herd's loiter
/// anchors sit on tiles suitable for its species (`module_at ∈ host_biomes`), drawn from a regional
/// home range, and the migration legs cross whatever less-suitable ground lies between — so a herd
/// lives in its biome range across the map rather than clustered at the player start. A species whose
/// host biomes the map lacks falls back to the start-anchored spiral (`build_migratory_route`), so it
/// still spawns somewhere.
#[allow(clippy::too_many_arguments)]
fn spawn_migratory_herds(
    fauna: &FaunaConfig,
    base: UVec2,
    width: u32,
    height: u32,
    tile_registry: &TileRegistry,
    tiles: &Query<&Tile>,
    rng: &mut SmallRng,
    herds: &mut Vec<Herd>,
    wrap: bool,
    root: RungStanding,
) {
    let migratory = fauna.migratory_species();
    if migratory.is_empty() {
        return;
    }
    // Bucket every land tile by its host food module once (deterministic (y, x) scan order → ordered
    // Vecs), so each herd's per-species suitable-tile slice is a cheap concat instead of an O(w·h)
    // rescan. A tile has exactly one module, so buckets are disjoint (no cross-bucket duplicates).
    let suitable_by_module = suitable_tiles_by_module(width, height, tile_registry, tiles);
    let herd_target = fauna.abundance.migratory.herds_for_map(width, height);
    // `idx` is the *seated* herd count, not the attempt count: a `build_migratory_route` failure used
    // to `continue` the `0..herd_target` loop, which consumed the slot and left the map one migratory
    // herd short (measured: 1 map in 120). The budget names how many herds a map should HOLD, so a
    // failure re-draws instead — bounded by `MIGRATORY_ROUTE_ATTEMPTS_PER_HERD` so a map that can seat
    // none (no land, or every migratory row's route unbuildable) still terminates rather than spinning.
    let mut idx = 0u32;
    let mut attempts_left = herd_target.saturating_mul(MIGRATORY_ROUTE_ATTEMPTS_PER_HERD);
    while idx < herd_target && attempts_left > 0 {
        attempts_left -= 1;
        let (key, def) = migratory[rng.gen_range(0..migratory.len())];
        let steps = def.sample_route_len(rng);
        let suitable = suitable_tiles_for(def, &suitable_by_module);
        let Some(route) = build_migratory_route(
            base,
            width,
            height,
            tile_registry,
            tiles,
            &fauna.graze,
            &suitable,
            SeedTile::Drawn,
            rng,
            steps,
            wrap,
        ) else {
            continue;
        };
        let biomass = def.sample_biomass(rng);
        let carrying_capacity = def.carrying_capacity();
        let id = format!("herd_{key}_{idx:02}");
        let mut herd = herd_from_species(id, def, route, biomass, carrying_capacity, fauna, root);
        // Start loitering at the spawn anchor for a randomized window (rather than migrating off
        // immediately from `Loiter { turns_left: 0 }`).
        herd.roam = RoamState::Loiter {
            turns_left: def.sample_loiter_turns(rng),
        };
        log_herd_spawn(&herd);
        herds.push(herd);
        idx += 1;
    }
    if idx < herd_target {
        // UNDER-FILL AND REPORT, never relax the budget — the same contract the tag solver's
        // `mapgen.tag_solver.under_filled_climate_gated` states. Every migratory row's route was
        // unbuildable often enough to exhaust the retries, which means the map genuinely cannot seat
        // the budget (no land, or no host biome anywhere). Silence here is what made the retired
        // slot-eating `continue` cost a herd per ~120 maps with nothing to read.
        info!(
            target: "shadow_scale::fauna",
            shortfall = herd_target - idx,
            target = herd_target,
            seated = idx,
            "fauna.migratory.under_filled"
        );
    }
}

/// How many `build_migratory_route` attempts each migratory slot is allowed before the slot is given
/// up (`spawn_migratory_herds`). A route failure re-draws rather than eating the slot, so this is the
/// loop's termination bound: on a map where no migratory row can build a route (no land at all) the
/// pass must still finish. Small — a failure is rare (1 map in 120 measured), so the retries are
/// nearly free, and a slot that fails this many times in a row is genuinely unseatable.
const MIGRATORY_ROUTE_ATTEMPTS_PER_HERD: u32 = 8;

/// Short-range wild game (big + small): iterate land tiles, roll the per-biome
/// abundance, then greedily place bounded, spaced-out groups from a shuffled pool
/// so placement is spread across the map rather than clustered by scan order.
#[allow(clippy::too_many_arguments)] // Bevy resources + grid bounds + topology; a struct would only move the noise
fn spawn_short_range_game(
    fauna: &FaunaConfig,
    width: u32,
    height: u32,
    wrap: bool,
    tile_registry: &TileRegistry,
    tiles: &Query<&Tile>,
    rng: &mut SmallRng,
    herds: &mut Vec<Herd>,
    root: RungStanding,
) {
    // Collect every tile where the abundance roll succeeds (map-wide).
    let mut winners: Vec<(UVec2, &'static str)> = Vec::new();
    for y in 0..height {
        for x in 0..width {
            let pos = UVec2::new(x, y);
            let Some(module) = module_at(pos, tile_registry, tiles) else {
                continue;
            };
            let module_key = module.as_str();
            let prob = fauna.abundance.probability_for(module_key);
            if prob <= 0.0 {
                continue;
            }
            if rng.gen::<f32>() < prob {
                winners.push((pos, module_key));
            }
        }
    }
    // Shuffle so the cap + spacing thin the pool uniformly, not top-to-bottom.
    winners.shuffle(rng);

    let max_total = fauna.abundance.max_total_game;
    let min_spacing = fauna.abundance.min_spacing;
    let mut placed: Vec<UVec2> = Vec::new();
    let mut game_idx = 0u32;
    for (pos, module_key) in winners {
        if placed.len() >= max_total {
            break;
        }
        if placed
            .iter()
            .any(|p| chebyshev_distance(*p, pos) < min_spacing)
        {
            continue;
        }
        let Some(herd) = spawn_game_group_at(
            pos,
            module_key,
            game_idx,
            fauna,
            width,
            height,
            wrap,
            tile_registry,
            tiles,
            rng,
            root,
        ) else {
            continue;
        };
        game_idx += 1;
        log_herd_spawn(&herd);
        placed.push(pos);
        herds.push(herd);
    }
}

/// Build a single short-range game group at `pos`: pick a species hosting `module_key`,
/// roll its route/biomass, and stamp its initial `ecology_phase`. Returns `None` if no
/// species hosts the biome or the origin is not land. Shared by initial spawn and
/// per-turn immigration.
// Placement needs the config, grid bounds, both tile resources, and the RNG; grouping
// them into a struct would just move the noise without improving clarity.
#[allow(clippy::too_many_arguments)]
fn spawn_game_group_at(
    pos: UVec2,
    module_key: &str,
    game_idx: u32,
    fauna: &FaunaConfig,
    width: u32,
    height: u32,
    wrap: bool,
    tile_registry: &TileRegistry,
    tiles: &Query<&Tile>,
    rng: &mut SmallRng,
    root: RungStanding,
) -> Option<Herd> {
    // **Site-filter the candidate list BEFORE the pick.** A species carrying a site rule may only
    // be drawn where the ground satisfies it, so a cold *inland* tile whose only candidate is a
    // marine forager correctly spawns nothing rather than seating a seal on the tundra. Candidates
    // may ask for *different kinds* of water, so the neighbour scan still runs once for the tile and
    // each candidate is tested against its own requirement; the draw stays exactly one `gen_range`
    // — only its bound changes.
    let mut candidates = fauna.game_species_for_biome(module_key);
    candidates.retain(|(_, def)| {
        site_refusal(
            def,
            pos,
            width,
            height,
            wrap,
            tile_registry,
            tiles,
            &PreyReach::NONE,
        )
        .is_none()
    });
    if candidates.is_empty() {
        return None;
    }
    let (key, def) = candidates[rng.gen_range(0..candidates.len())];
    let steps = def.sample_route_len(rng);
    let route = build_short_route(pos, steps, width, height, tile_registry, tiles, rng)?;
    let biomass = def.sample_biomass(rng);
    let carrying_capacity = def.carrying_capacity();
    let id = format!("{GAME_ID_PREFIX}{key}_{game_idx:02}");
    Some(herd_from_species(
        id,
        def,
        route,
        biomass,
        carrying_capacity,
        fauna,
        root,
    ))
}

/// **The dedicated predator spawn pass** (Predators Phase 1a, `docs/plan_predators.md`) — same
/// winner-collection → shuffle → greedy-spaced placement as [`spawn_short_range_game`], drawing **only
/// carnivore** species, so predators are rare and do not consume the `abundance.max_total_game` prey
/// budget. Called from [`spawn_initial_herds`] **after** both prey passes (migratory + short-range), so
/// the full prey base is present when the target is counted; it seeds predators **once** (a collapsed
/// prey base dies out and does not respawn — there is no predator immigration path, by design).
///
/// **The cap is prey-derived, not an absolute.** Instead of a single `predators.max_packs`, each
/// carnivore species carries a **target** = `round(eligible_prey_herds × prey_ratio)` (its own prey set
/// × its own ratio — a predator population is *defined by* its prey base). A winning tile seats one of
/// the carnivore species hosting its biome **whose per-species target is not yet met** (uniformly among
/// them, as before), and the loop ends when every species' target is met or the winners are exhausted.
/// For the single shipped carnivore this is exactly "place up to `target` packs", but it generalizes to
/// N predators.
// Predators carry no shore/site rule (there is no wrap-aware neighbour scan to run), but the **prey
// gate** (Predators Phase 1a) measures each candidate's prey-derived `K` over a wrap-aware sensing disk,
// so this pass now needs `wrap` for that distance test.
#[allow(clippy::too_many_arguments)] // mirrors `spawn_short_range_game`'s Bevy-resource plumbing
fn spawn_predators(
    fauna: &FaunaConfig,
    width: u32,
    height: u32,
    wrap: bool,
    tile_registry: &TileRegistry,
    tiles: &Query<&Tile>,
    rng: &mut SmallRng,
    herds: &mut Vec<Herd>,
    root: RungStanding,
) {
    let predators = &fauna.predators;
    // **Count the prey base now** (both prey passes have run) and derive each carnivore species' pack
    // target. Keyed by display name (the value a `Herd` stores in `species`), so the placement loop can
    // read a built herd's target back without a second lookup.
    let prey_index = build_prey_index(herds, fauna);
    let targets: BTreeMap<String, usize> = fauna
        .carnivore_species()
        .into_iter()
        .map(|(_, def)| (def.display_name.clone(), predator_target(def, &prey_index)))
        .collect();
    if targets.values().all(|&t| t == 0) {
        return;
    }

    // Every tile where the predator abundance roll succeeds (map-wide).
    let mut winners: Vec<(UVec2, &'static str)> = Vec::new();
    for y in 0..height {
        for x in 0..width {
            let pos = UVec2::new(x, y);
            let Some(module) = module_at(pos, tile_registry, tiles) else {
                continue;
            };
            let module_key = module.as_str();
            let prob = predators.probability_for(module_key);
            if prob <= 0.0 {
                continue;
            }
            if rng.gen::<f32>() < prob {
                winners.push((pos, module_key));
            }
        }
    }
    // Shuffle so the targets + spacing thin the pool uniformly, not top-to-bottom (the game-pass idiom).
    winners.shuffle(rng);

    let mut placed: Vec<UVec2> = Vec::new();
    let mut placed_by_species: BTreeMap<String, usize> = BTreeMap::new();
    let mut pack_idx = 0u32;
    let all_targets_met = |placed_by_species: &BTreeMap<String, usize>| {
        targets.iter().all(|(species, target)| {
            placed_by_species.get(species).copied().unwrap_or(0) >= *target
        })
    };
    for (pos, module_key) in winners {
        if all_targets_met(&placed_by_species) {
            break;
        }
        if placed
            .iter()
            .any(|p| chebyshev_distance(*p, pos) < predators.min_spacing)
        {
            continue;
        }
        let Some(herd) = spawn_predator_group_at(
            pos,
            module_key,
            pack_idx,
            fauna,
            width,
            height,
            wrap,
            tile_registry,
            tiles,
            &targets,
            &placed_by_species,
            &prey_index,
            rng,
            root,
        ) else {
            continue;
        };
        pack_idx += 1;
        *placed_by_species.entry(herd.species.clone()).or_default() += 1;
        log_herd_spawn(&herd);
        placed.push(pos);
        herds.push(herd);
    }
}

/// Build a single predator pack at `pos`: pick a **carnivore** species hosting `module_key` **whose
/// per-species target is not yet met** *and* whose **prey-derived `K` at this tile reaches its minimum
/// spawn biomass**, roll its route/biomass, and stamp its initial `ecology_phase` — the carnivore twin
/// of [`spawn_game_group_at`], with a distinct [`PREDATOR_ID_PREFIX`]. Returns `None` if no such species
/// qualifies (all hosting species are at target, none host the biome, or none has enough prey in reach)
/// or the origin is not land. Predators carry no shore rule, so there is no site filter here.
///
/// **The prey gate** (Predators Phase 1a): a pack must land where the local prey base can sustain at
/// least its smallest form. Placing on prey-sparse ground gives a stranded pack `K → 0` that despawns
/// almost immediately (idea 6 applied at spawn), so a species is a candidate only when
/// [`carnivore_k_at`]`(pos, …) >= def.min_spawn_biomass()` — the *same* prey-derived K formula the live
/// per-turn K reads, so the spawn gate and the running K never disagree. On prey-sparse maps this can
/// place fewer than the derived target; a viable pack near game beats a stillborn one.
#[allow(clippy::too_many_arguments)] // mirrors `spawn_game_group_at`'s Bevy-resource plumbing
fn spawn_predator_group_at(
    pos: UVec2,
    module_key: &str,
    pack_idx: u32,
    fauna: &FaunaConfig,
    width: u32,
    height: u32,
    wrap: bool,
    tile_registry: &TileRegistry,
    tiles: &Query<&Tile>,
    // The per-species prey-derived targets + the running placed counts (both keyed by display name), so
    // a winning tile only seats a species that still has room under its target.
    targets: &BTreeMap<String, usize>,
    placed_by_species: &BTreeMap<String, usize>,
    // The map-wide prey index (start-of-spawn herbivore herds) the prey gate measures `K` against.
    prey_index: &[PreyDatum],
    rng: &mut SmallRng,
    root: RungStanding,
) -> Option<Herd> {
    let reach = PreyReach {
        index: prey_index,
        radius: fauna.predators.prey_sense_radius,
    };
    let candidates: Vec<(&String, &SpeciesDef)> = fauna
        .carnivore_species_for_biome(module_key)
        .into_iter()
        .filter(|(_, def)| {
            let target = targets.get(&def.display_name).copied().unwrap_or(0);
            let placed = placed_by_species
                .get(&def.display_name)
                .copied()
                .unwrap_or(0);
            if placed >= target {
                return false;
            }
            // The shared habitat predicate: a hosted module, the shore rule and the prey gate (enough prey in
            // reach to sustain at least the pack's smallest size).
            site_refusal(def, pos, width, height, wrap, tile_registry, tiles, &reach).is_none()
        })
        .collect();
    if candidates.is_empty() {
        return None;
    }
    let (key, def) = candidates[rng.gen_range(0..candidates.len())];
    let steps = def.sample_route_len(rng);
    let route = build_short_route(pos, steps, width, height, tile_registry, tiles, rng)?;
    // A predator group is one pack: `pack_size` bodies, never the rolled herd range.
    let biomass = def.pack_biomass();
    let carrying_capacity = def.carrying_capacity();
    let id = format!("{PREDATOR_ID_PREFIX}{key}_{pack_idx:02}");
    Some(herd_from_species(
        id,
        def,
        route,
        biomass,
        carrying_capacity,
        fauna,
        root,
    ))
}

#[allow(clippy::too_many_arguments)] // Bevy system parameters require explicit resource access
pub fn advance_herds(
    mut registry: ResMut<HerdRegistry>,
    mut telemetry: ResMut<HerdTelemetry>,
    mut density: ResMut<HerdDensityMap>,
    config: Res<SimulationConfig>,
    fauna_config: Res<FaunaConfigHandle>,
    // **The wound-recovery rate** (`CombatTuning::wound_recovery_rate`) — a herd nobody is fighting
    // knits its accumulated damage back together here, in the same Logistics pass that regrows it.
    combat_config: Res<crate::combat_config::CombatConfigHandle>,
    // The ladder decides **how a herd moves**: each herd's rung declares its `behavior.movement`
    // primitive (§3's proximity spine `roam` → `drift_to_owner` → `fixed`), and this system is the
    // first consumer of the behavior schema (slice 3b).
    ladder_config: Res<LadderConfigHandle>,
    tick: Res<SimulationTick>,
    world_seed: Option<Res<WorldGenSeed>>,
    tile_registry: Res<TileRegistry>,
    tiles: Query<&Tile>,
    // The camps a `drift_to_owner` herd drifts toward. `With<ResidentBand>`: the herd seeks its
    // owner's *settled* bands, not a detached expedition party that happens to be passing (the
    // positive-marker isolation convention — see `components::ResidentBand`).
    // Beside the cohort, the band's id and labor rows: which band KEEPS a herd (a Hunt row on it
    // with workers) is the camp it drifts to (`herd_camp_targets`).
    mut bands: HerdCampBands,
    // Optional so the many hand-built fauna test harnesses that run `advance_herds` in isolation
    // don't have to stand up a graze layer; a `None`/empty registry falls back to plain land movement
    // (the pre-2b-i behaviour). The live app always carries a seeded `GrazeRegistry`.
    graze: Option<Res<GrazeRegistry>>,
    // **Game trails** (issue #215): a migratory herd's step along a `Migrate` leg is route traffic,
    // recorded here and banked by `routes::advance_roads` later this same Logistics stage. Optional
    // for the graze layer's reason — the many isolated fauna harnesses need not stand up the route
    // branch; the live app always carries the log.
    mut route_traffic: Option<ResMut<crate::routes::RouteTrafficLog>>,
    // **The trails a `Migrate` step prefers** (issue #215) — the roads as last turn's `advance_roads`
    // left them. Optional for the graze layer's reason; with none, every step ranks alike.
    road_registry: Option<Res<crate::routes::RoadRegistry>>,
    // **The local range a band's watched ring is measured from** (`reach_tiles`) - optional for the
    // graze layer's reason; with none, no band watches anything.
    supply_config: Option<Res<crate::supply_network_config::SupplyNetworkConfigHandle>>,
) {
    if registry.herds.is_empty() {
        for (mut cohort, ..) in bands.iter_mut() {
            cohort.predators_kept_off = NO_PACKS_KEPT_OFF;
        }
        telemetry.entries.clear();
        density.width = 0;
        density.height = 0;
        density.samples.clear();
        return;
    }
    // **The end of last turn's positions**, before anything moves this turn.
    for herd in registry.herds.iter_mut() {
        herd.previous_pos = herd.current_pos;
    }
    let fauna = fauna_config.get();
    let ladder = ladder_config.get();
    let combat_tuning = combat_config.get().tuning();
    let width = config.grid_size.x.max(1);
    let height = config.grid_size.y.max(1);
    let wrap = config.map_topology.wrap_horizontal;
    let base_seed = world_seed.map(|s| s.0).unwrap_or(config.map_seed) ^ tick.0;
    // A `None`/empty graze layer → plain land movement (pre-2b-i); a seeded one → graze-aware roam.
    let empty_graze = GrazeRegistry::default();
    let graze = graze.as_deref().unwrap_or(&empty_graze);
    let roads = road_registry.as_deref();
    let owner_camps = owner_camp_tiles(&bands, &tiles);
    let keeper_camps = keeper_camp_tiles(bands.iter().filter_map(|(cohort, id, allocation)| {
        let tile = tiles.get(cohort.current_tile).ok()?;
        Some((*id?, cohort.faction, tile.position, allocation?))
    }));
    // **The prey index** (Predators Phase 1a) — a start-of-turn snapshot of every herbivore herd, built
    // in this immutable pass *before* the mutable loop below so a carnivore's `K` (computed inside that
    // loop, which cannot read the other live herds) can read it. It reads start-of-turn prey biomass,
    // the same one-turn lag a herbivore's graze `K` has. Byte-identical to before on a carnivore-free
    // map: nothing reads it unless a herd's species is a carnivore.
    let prey_index = build_prey_index(&registry.herds, &fauna);
    // **The ground the bands' scouts watch** - built once, from the labor rows as the player left
    // them, so no pack's move depends on the order the herds are visited in.
    let watched = WatchedGround::of(bands.iter().filter_map(|(cohort, id, allocation)| {
        let reach = allocation?.scouting_reach_tiles();
        let radius = crate::visibility_systems::watched_radius(
            supply_config.as_deref()?.get().reach_tiles,
            reach,
        );
        let camp = tiles.get(cohort.current_tile).ok()?.position;
        Some((*id?, camp, radius))
    }));
    // **Where every resident band camps**, in `BandId` order: the tile a pack that has set off walks
    // to, and what a starving pack with no prey steers toward (Predators Phase 4).
    let camps: Vec<(BandId, UVec2)> = {
        let mut camps: Vec<(BandId, UVec2)> = bands
            .iter()
            .filter_map(|(cohort, id, _)| {
                Some((*id?, tiles.get(cohort.current_tile).ok()?.position))
            })
            .collect();
        camps.sort_by_key(|(id, _)| *id);
        camps
    };
    let camp_tiles: Vec<UVec2> = camps.iter().map(|(_, tile)| *tile).collect();
    // Per band: the distinct packs its ring changed the move of this turn.
    let mut kept_off: BTreeMap<BandId, u32> = BTreeMap::new();
    for herd in registry.herds.iter_mut() {
        // Deterministic per-herd, per-turn RNG (rollback-stable): map_seed ^ tick ^ salt ^ id-hash.
        let mut hasher = FnvHasher::new();
        herd.id.hash(&mut hasher);
        let mut rng =
            SmallRng::seed_from_u64(base_seed ^ HERD_MOVEMENT_SEED_SALT ^ hasher.finish());
        // Movement cadence levers for this species (fall back to a slow game default if unresolved).
        let def = fauna.species_by_display(&herd.species);
        // **A herd nobody fought last turn knits back together** (`docs/plan_hunt_through_combat.md`
        // §4.2). Logistics runs before Population, so this reads the contact the *previous* turn's
        // take recorded: a party that keeps hunting never lets a turn of healing through, and one
        // that breaks off gets a single turn of grace before the ledger starts draining. An
        // unresolvable species falls back to the neutral body, whose `durability` is what the ledger
        // was banked against anyway.
        let quarry_body = def.map_or_else(CombatStats::default, |d| d.combat);
        herd.wounds
            .recover(combat_tuning.wound_recovery_rate, &quarry_body);
        // **The movement primitive comes from the herd's RUNG (diet-adjusted), not from
        // `is_domesticated()`** — the ladder's `behavior.movement` is config (§5), and this is the
        // first place the engine reads it. §3's proximity spine falls out of the shipped records: wild
        // `roam` → pastoral `drift_to_owner` → pen `fixed`; `movement_primitive` overlays the one
        // diet-resolved case, a wild carnivore's `pursue`.
        let migration_step = match movement_primitive(herd, def, &ladder) {
            // A `fixed` source does not roam — today's penned herd, pinned at `corralled_at` (Rung
            // 1c). It still grazes/regrows (ecology is independent of movement); only its wander is
            // skipped.
            RungMovement::Fixed => {
                herd.next_pos = None;
                None
            }
            RungMovement::Roam => advance_herd_roam(
                herd,
                def,
                None, // no attractor: a wild herbivore roams its own full range
                &tile_registry,
                &tiles,
                graze,
                roads,
                &mut rng,
                width,
                height,
                wrap,
                None,
            ),
            // `drift_to_owner`: the herd biases its step toward its owner's nearest camp. No owner,
            // or an owner with no bands → `None`, i.e. a plain roam (the fallback is the `Option`).
            RungMovement::DriftToOwner => {
                let camps = herd_camp_targets(herd, herd.owner, &owner_camps, &keeper_camps);
                advance_herd_roam(
                    herd,
                    def,
                    (!camps.is_empty()).then_some(camps),
                    &tile_registry,
                    &tiles,
                    graze,
                    roads,
                    &mut rng,
                    width,
                    height,
                    wrap,
                    None,
                )
            }
            // `pursue`: a wild carnivore steps toward the nearest **clearable prey in pursuit range**.
            // Prey come from the start-of-turn `prey_index` + the single `attack_clears_defense` rule
            // (NOT the `HerdDensityMap`, which counts every herd — uneatable mammoths, other predators
            // — a *second* prey definition). One prey rule shared with carnivore-`K` and predation, so
            // a wolf chases only prey it can actually eat. Positions are start-of-turn (the same
            // one-turn lag carnivore-`K` reads: a herbivore processed later this turn hasn't moved yet
            // from the index's view — consistent and deterministic). No prey in range → `None` → plain
            // graze-roam (re-acquire next turn), so a carnivore-free-of-prey map is byte-identical to
            // today's roam. The target list is tie-broken downstream by `resource_step_order`, so its
            // build order can't leak into the step.
            RungMovement::Pursue => {
                // **A pack keeps off a band's watched ground** (#875) - a simple push, no extra
                // speed: the cadence below is the species' own.
                let mut changed_by: Option<BandId> = None;
                // **A pack that has set off** walks to its target's camp at its own pace and is
                // exempt from the watched ring (no push-out, no refused step).
                let set_off_camp = herd.raid_target.and_then(|target| {
                    camps
                        .iter()
                        .find(|(id, _)| *id == target)
                        .map(|(_, tile)| *tile)
                });
                let movement = if let Some(camp) = set_off_camp {
                    // A pack that cannot make one step toward its camp gives the raid up; it
                    // resumes its ordinary movement from the next turn.
                    if march_on_camp(
                        herd,
                        def,
                        camp,
                        &tile_registry,
                        &tiles,
                        graze,
                        width,
                        height,
                        wrap,
                    ) {
                        herd.raid_target = None;
                    }
                    None
                } else if let Some(ring) = watched.covering(herd.current_pos, width, wrap) {
                    step_out_of_watch(
                        herd,
                        def,
                        ring,
                        &tile_registry,
                        &tiles,
                        graze,
                        width,
                        height,
                        wrap,
                        &mut changed_by,
                    );
                    None
                } else {
                    let pred_attack = def.map(|d| d.combat.attack).unwrap_or(0.0);
                    let pursuit_radius = fauna.predators.pursuit_radius;
                    let in_range: Vec<UVec2> = prey_index
                        .iter()
                        .filter(|p| {
                            attack_clears_defense(pred_attack, p.defense)
                                && hex_distance_wrapped(herd.current_pos, p.pos, width, wrap)
                                    <= pursuit_radius
                        })
                        .map(|p| p.pos)
                        .collect();
                    // Prey standing inside a watched ring is not chased.
                    let targets: Vec<UVec2> = in_range
                        .iter()
                        .copied()
                        .filter(|&pos| watched.covering(pos, width, wrap).is_none())
                        .collect();
                    if targets.len() != in_range.len() {
                        changed_by = in_range
                            .iter()
                            .filter_map(|&pos| watched.covering(pos, width, wrap))
                            .map(|ring| ring.band)
                            .min();
                    }
                    // **A starving pack that finds no prey steers toward the nearest camp** instead
                    // of roaming (the ring still binds it); a fed pack is unchanged.
                    let attractor: &[UVec2] = if !targets.is_empty() {
                        &targets
                    } else if herd.hunger > 0.0 {
                        &camp_tiles
                    } else {
                        &[]
                    };
                    let before = herd.current_pos;
                    let step = advance_herd_roam(
                        herd,
                        def,
                        (!attractor.is_empty()).then_some(attractor),
                        &tile_registry,
                        &tiles,
                        graze,
                        roads,
                        &mut rng,
                        width,
                        height,
                        wrap,
                        Some((&watched, &mut changed_by)),
                    );
                    // A roam step that ends inside a ring is refused: the pack stays where it stood.
                    if herd.current_pos != before {
                        if let Some(ring) = watched.covering(herd.current_pos, width, wrap) {
                            herd.current_pos = before;
                            hem_in_refused_step(herd, def, &mut rng);
                            changed_by.get_or_insert(ring.band);
                            None
                        } else {
                            step
                        }
                    } else {
                        step
                    }
                };
                if let Some(band) = changed_by {
                    *kept_off.entry(band).or_default() += 1;
                }
                movement
            }
        };
        // **THE CORRIDOR WEARS IN** (issue #215) — only a step on a `Migrate` leg (`RoamState::Migrate`
        // is entered from `Loiter`, and only the migratory spawn seats a herd in `Loiter`), and only
        // by an **OWNERLESS** herd. Per herd, never per unit of biomass.
        //
        // ⛔ **THE ROAM STATE IS NOT THE WHOLE GATE.** Taming leaves `roam` untouched, so a tamed
        // migratory herd keeps its `Migrate` leg: under `drift_to_owner` the attractor holds it at its
        // owner's camp, the turn falls through to the roam machine, the leg steps it one hex toward its
        // old wild anchor, and next turn the attractor pulls it back — a trail spoke worn out of the
        // camp and held by the herd grace. A kept herd follows its people, not a migration corridor,
        // so it banks nothing: `owner.is_none()` is the gate (taming and penning both set an owner,
        // so an ownerless herd is a wild one).
        if let (Some(step), Some(log), true) = (
            migration_step,
            route_traffic.as_deref_mut(),
            herd.owner.is_none(),
        ) {
            log.herd_passed(step.from, step.to, &ladder);
        }
        // **K is ecological — the MEAN over the land the herd ranges over** (Grazing 2b-ii + 2d §2.1):
        // for a wild herd the footprints at its route anchors, for a PENNED herd its one fenced
        // footprint ([`herd_wander_points`]). Recomputed each turn (penned herds are no longer frozen)
        // from today's graze, so nothing downstream changes: `herd_capacity` still reads this cached
        // field. Computed AFTER movement and BEFORE `regrow_biomass` (the herd grows toward this K).
        // It is a fact about the land, not about the hex the herd stands on this turn, so a step does
        // not move it; `advance_herd_grazing` still eats only the footprint at `current_pos`.
        //
        // **A penned herd on a WHOLLY-BARREN footprint keeps its frozen K and lives entirely on hay** —
        // §2.3's "today's behaviour, preserved as the worst case". `ecological_carrying_capacity`
        // returns `Some(0.0)` for a zero-graze footprint, which would crush the pen to zero; a rock pen
        // instead holds its herd on whatever its keeper carries in, and starves for the rest. A grazeable footprint (`k > 0`) gives the pen its
        // ecological K and it self-feeds. (A *mobile* herd keeps the 2b-ii behaviour — it shrinks toward
        // `Some(0)` on barren ground, which its graze-aware roam is meant to keep it off of.)
        herd.carrying_capacity = settled_capacity(
            ecological_carrying_capacity(
                herd,
                def,
                graze,
                &prey_index,
                &fauna,
                width,
                height,
                wrap,
                CapacityStanding::live(herd),
                herd_camp_targets(herd, herd.owner, &owner_camps, &keeper_camps),
            ),
            herd.is_corralled(),
            herd.carrying_capacity,
        );
        regrow_biomass(herd, &fauna);
        let position = herd.position();
        info!(
            target: "shadow_scale::analytics",
            event = "herd_migrate",
            herd = %herd.id,
            label = %herd.label,
            x = position.x,
            y = position.y,
            step_index = herd.step_index,
            route_length = herd.route_length(),
            biomass = herd.biomass,
            ecology_phase = herd.ecology_phase.as_str(),
        );
    }
    // **The readout**: reset every band's count, then write what this turn's rings changed - stored
    // on the cohort so a recapture after a command republishes the same value.
    for (mut cohort, id, _) in bands.iter_mut() {
        cohort.predators_kept_off = id
            .and_then(|id| kept_off.get(id).copied())
            .unwrap_or(NO_PACKS_KEPT_OFF);
    }
    // Local extinction: a group hunted to zero, or a collapsing remnant that has fallen below the
    // viability floor, **disperses** and despawns — measured against the ecology/capacity the herd
    // actually lives under (`herd_ecology`/`herd_capacity`), never the raw wild pair.
    //
    // A **penned** herd is exempt: dispersal is the mechanism of local extinction, and a corralled
    // herd is confined — it cannot disperse. A starved pen instead withers to a remnant at its
    // extinction floor (`advance_husbandry`) and **recovers when fed again**, keeping the pen. That is
    // deliberate: a recoverable famine the player can watch and fix is better play than silently
    // voiding a 25-turn investment, and it keeps starvation out of this despawn path entirely.
    //
    // An **owned** (managed) herd is likewise exempt (`docs/plan_fauna_neglect_escape.md` §2.4): a
    // managed herd does not *disperse* — it is held by its keepers, and the only way it leaves play is
    // the neglect-escape **bleed-out**, which `advance_husbandry` resolves by shedding it into the wild
    // web and despawning the empty entity itself. Without this exemption a fully-abandoned pastoral herd
    // would be despawned here the moment it dipped below the extinction floor, stranding ~a floor's
    // worth of biomass instead of shedding it out — the animals would vanish rather than go feral.
    registry.herds.retain(|herd| {
        herd.is_corralled() || herd.owner.is_some() || herd_above_extinction_floor(herd, &fauna)
    });
    telemetry.entries = registry.snapshot_entries(&ladder);
    density.rebuild(config.grid_size, &registry);
}

/// The **graze's sustainable flow** at biomass `G` (Grazing Phase 2b-ii) — one turn's regrowth at the
/// MSY-clamped biomass (`min(G, cap/2)`), **pure logistic, without the Allee cutoff**. This is the
/// graze counterpart of [`sustainable_yield`], but deliberately *not* that helper: `sustainable_yield`
/// runs through `net_biomass_delta`, which zeroes the flow below `collapse_fraction` (the animal Allee
/// crash) — yet **grass has no depensation** (`advance_graze_regrowth` runs pure logistic, and the
/// design promises a pasture always recovers). Using `sustainable_yield` here would make a heavily-but-
/// recoverably grazed tile read `K = 0` and crash its herd to zero on ground that in fact regrows — the
/// exact "crash on recoverable ground" the convergence gate forbids. This flow peaks at
/// `r_graze·cap/4` for `G ≥ cap/2` (so `K` is flat while the range holds above its MSY point) and
/// declines smoothly to `0` as `G → 0` (so overgrazing lowers `K` continuously, no cliff).
/// **The tiles a herd grazes / derives its `K` over** (Grazing 2d §2.1) — a single seam so the K
/// computation, the graze draw-down and the wire's footprint count all read one definition. Returns
/// the `(anchor, radius)` for `hex_range_tiles`:
/// - a **penned** herd → its **fenced footprint** `(corralled_at, pen_radius)` (a pen is a piece of
///   fenced land; it does not roam);
/// - a **mobile** herd → its **roam range** `(current_pos, graze_range_radius)` (Grazing 2b-i).
///
/// `pen_radius = 0` (today) is the single corralled tile; the `ExtendPen` command (2d-β) grows it.
fn herd_footprint(herd: &Herd, def: Option<&SpeciesDef>) -> (UVec2, u32) {
    herd_footprint_at(herd, def, herd.corralled_at.is_some())
}

/// [`herd_footprint`] asked about a fencing the herd may not have yet — the **destination** reading's
/// half of the footprint question ([`herd_destination_capacity`]).
///
/// A herd climbing toward a pen has no `corralled_at` yet, and `corral_at` anchors the pen on the
/// site [`choose_pen_site`] stamped as `Herd::pen_site` when the Corral was queued, so *"the pen
/// site, at `pen_radius`"* is the projection (the herd's own tile only when no site is chosen). It
/// matters because a pen's footprint is a fraction of a roam range: quoting a Corral's `K` over the
/// range the herd walks today would overstate it by the whole ratio between them, which
/// `pen_density` only partly gives back.
fn herd_footprint_at(herd: &Herd, def: Option<&SpeciesDef>, penned: bool) -> (UVec2, u32) {
    match (penned, herd.corralled_at) {
        (true, pen) => (
            pen.or(herd.pen_site).unwrap_or(herd.current_pos),
            herd.pen_radius,
        ),
        (false, _) => (herd.current_pos, herd.graze_range_radius(def)),
    }
}

/// **THE POINTS A HERD'S `K` IS AVERAGED OVER** — each an `(anchor, radius)` footprint for
/// `hex_range_tiles`. `K` is a fact about the land a herd ranges over, not the hex it stands on this
/// turn, so [`ecological_carrying_capacity`] takes the **mean** of the per-point `K`s:
///
/// - a **fenced** herd (`penned`) → its one pen footprint ([`herd_footprint_at`]); the mean over one
///   point is that point, so extending the fence still raises `K` through the radius;
/// - a **tamed but unfenced** (pastoral) herd → the **camp it drifts to**: `drift_to_owner` pulls it
///   to its owner's nearest `ResidentBand` camp and it grazes around that camp, so its one point is
///   [`nearest_camp`] (the same distance the drift steers by) at the roam radius. An owner with no
///   bands is the case where `drift_to_owner` falls back to plain roam, and the point is
///   `current_pos`;
/// - a **wild** herd with a route → every anchor of [`Herd::route`] (the game cluster's waypoints, or
///   a migration's loiter anchors), each at the roam radius;
/// - a herd with an **empty route** → `current_pos`.
fn herd_wander_points(
    herd: &Herd,
    def: Option<&SpeciesDef>,
    at: &CapacityStanding,
    owner_camps: &[UVec2],
    width: u32,
    wrap: bool,
) -> Vec<(UVec2, u32)> {
    if at.penned {
        return vec![herd_footprint_at(herd, def, true)];
    }
    let radius = herd.graze_range_radius(def);
    if at.pastoral {
        let camp = nearest_camp(herd.current_pos, owner_camps, width, wrap);
        return vec![(camp.unwrap_or(herd.current_pos), radius)];
    }
    if herd.route.is_empty() {
        return vec![(herd.current_pos, radius)];
    }
    herd.route.iter().map(|anchor| (*anchor, radius)).collect()
}

/// **EVERYTHING THE PEN-SITE CHOOSER READS BESIDE THE HERD** - the ground and the configs, handed in
/// by whichever system or command asks, so there is one chooser and no caller restates it.
pub struct PenSiteScene<'a> {
    pub graze: &'a GrazeRegistry,
    pub fauna: &'a FaunaConfig,
    pub ladder: &'a LadderConfig,
    /// Whether a tile is land (the roam's own predicate, `is_land_tile`).
    pub is_land: &'a dyn Fn(UVec2) -> bool,
    pub width: u32,
    pub height: u32,
    pub wrap: bool,
    /// The keeping band's `band_work_range` - the radius candidate tiles are drawn from.
    pub work_range: u32,
}

/// **THE TILE A NEW PEN GOES ON** - the best-grazing tile within `scene.work_range` of the keeping
/// band at `band_tile`, not wherever the herd stands.
///
/// Candidates are the land tiles of `hex_range_tiles(band_tile, work_range)` that the roam could stand
/// on ([`acceptable_steps`]' rule: land, and - once a graze layer is seeded - not barren) and that no
/// other herd's pen holds. `taken` lists those tiles (every other herd's `corralled_at`).
///
/// **Scored through the ONE K seam** - [`ecological_carrying_capacity`] at the pen standing, over the
/// single-tile footprint `hex_range_tiles(site, pen_radius)`, on a clone with the tile as its
/// `pen_site` - so the score is exactly the `K` the herd is handed once it is penned there. The order
/// is total: score descending, then hex distance to the band, then `y`, then `x`.
pub fn choose_pen_site(
    herd: &Herd,
    band_tile: UVec2,
    taken: &[UVec2],
    scene: &PenSiteScene<'_>,
) -> Option<UVec2> {
    let def = scene.fauna.species_by_display(&herd.species);
    let pen = herd_rung_with(scene.ladder, RungTrait::Enclosed);
    let graze_aware = !scene.graze.is_empty();
    let mut probe = herd.clone();
    probe.corralled_at = None;
    scene_candidates(band_tile, scene)
        .into_iter()
        .filter(|tile| !taken.contains(tile))
        .filter(|tile| (scene.is_land)(*tile))
        .filter(|tile| !graze_aware || tile_graze_capacity(scene.graze, *tile) > NO_GRAZE_CAPACITY)
        .map(|tile| {
            probe.pen_site = Some(tile);
            let at = CapacityStanding::arrived_at(scene.ladder, pen, &probe);
            let score = ecological_carrying_capacity(
                &probe,
                def,
                scene.graze,
                &[],
                scene.fauna,
                scene.width,
                scene.height,
                scene.wrap,
                at,
                &[],
            )
            .unwrap_or(0.0);
            let distance = hex_distance_wrapped(band_tile, tile, scene.width, scene.wrap);
            (tile, score, distance)
        })
        .min_by(|a, b| {
            b.1.partial_cmp(&a.1)
                .unwrap_or(std::cmp::Ordering::Equal)
                .then(a.2.cmp(&b.2))
                .then(a.0.y.cmp(&b.0.y))
                .then(a.0.x.cmp(&b.0.x))
        })
        .map(|(tile, _, _)| tile)
}

fn scene_candidates(band_tile: UVec2, scene: &PenSiteScene<'_>) -> Vec<UVec2> {
    hex_range_tiles(
        band_tile,
        scene.work_range,
        scene.width,
        scene.height,
        scene.wrap,
    )
}

/// **A SITE STILL GOOD AT COMPLETION** - no other herd has penned on it since it was chosen.
pub fn pen_site_is_free(site: UVec2, taken: &[UVec2]) -> bool {
    !taken.contains(&site)
}

/// **EVERY TILE ONE HERD CLAIMS FOR ITS PEN** - the whole fenced footprint of a standing pen
/// (`hex_range_tiles(corralled_at, pen_radius)`, so a Ranch's outer rings count) plus the site a
/// queued Corral has stamped.
pub fn pen_tiles_claimed_by(herd: &Herd, width: u32, height: u32, wrap: bool) -> Vec<UVec2> {
    let mut claimed = herd.corralled_at.map_or_else(Vec::new, |centre| {
        hex_range_tiles(centre, herd.pen_radius, width, height, wrap)
    });
    claimed.extend(herd.pen_site);
    claimed
}

/// **EVERY TILE SOME OTHER HERD'S PEN OR QUEUED PEN HOLDS** - the one `taken` list [`choose_pen_site`]
/// takes, for the queue-time stamp and the completion re-pick alike.
pub fn taken_pen_tiles(
    herds: &[Herd],
    id: &str,
    width: u32,
    height: u32,
    wrap: bool,
) -> Vec<UVec2> {
    herds
        .iter()
        .filter(|herd| herd.id != id)
        .flat_map(|herd| pen_tiles_claimed_by(herd, width, height, wrap))
        .collect()
}

/// **THE SITE THE CHOOSER PICKS FOR `herd` KEPT BY THE BAND AT `band_tile`, READ OFF THE WORLD** - the
/// one entry every caller outside the work pass goes through (the queue-time stamp in `bin/server.rs`
/// and the compose sheet's *once corralled* quote), so the scene is assembled in one place: the graze
/// layer, the configs, the roam's land test and the band's `band_work_range`. `None` when nothing
/// within range is open ground.
pub fn pen_site_in_world(world: &World, herd: &Herd, band_tile: UVec2) -> Option<UVec2> {
    let fauna = world.resource::<FaunaConfigHandle>().get();
    let ladder = world.resource::<LadderConfigHandle>().get();
    let work_range = world
        .resource::<crate::labor_config::LaborConfigHandle>()
        .get()
        .band_work_range;
    let tiles = world.resource::<TileRegistry>();
    let is_land = |position: UVec2| {
        tiles
            .index(position.x, position.y)
            .and_then(|entity| world.get::<Tile>(entity))
            .is_some_and(|tile| !tile.terrain_tags.contains(TerrainTags::WATER))
    };
    let wrap = world
        .resource::<SimulationConfig>()
        .map_topology
        .wrap_horizontal;
    let taken = taken_pen_tiles(
        &world.resource::<HerdRegistry>().herds,
        &herd.id,
        tiles.width,
        tiles.height,
        wrap,
    );
    choose_pen_site(
        herd,
        band_tile,
        &taken,
        &PenSiteScene {
            graze: world.resource::<GrazeRegistry>(),
            fauna: &fauna,
            ladder: &ladder,
            is_land: &is_land,
            width: tiles.width,
            height: tiles.height,
            wrap: world
                .resource::<SimulationConfig>()
                .map_topology
                .wrap_horizontal,
            work_range,
        },
    )
}

/// **The camp a `drift_to_owner` herd drifts to** — the nearest of its owner's camps from `from` by
/// the hex distance the drift steers by ([`nearest_target_distance`]), ties broken by `(y, x)` so the
/// answer never depends on the list's order. `None` when the owner has no camps.
fn nearest_camp(from: UVec2, camps: &[UVec2], width: u32, wrap: bool) -> Option<UVec2> {
    camps.iter().copied().min_by_key(|&camp| {
        (
            hex_distance_wrapped(from, camp, width, wrap),
            camp.y,
            camp.x,
        )
    })
}

/// **HOW MUCH BIOMASS PHYSICALLY FITS ON A FOOTPRINT**, and [`NO_SPACE_CAP_AT_ALL`] when the dial is
/// unset — which is **not** the shipped state: `hex_space_budget` ships **on**, at
/// [`crate::fauna_config::HusbandryConfig::hex_space_budget`]'s `2530.3`, so this term is live and
/// the `min` below binds wherever the ground is tighter than the feed.
///
/// The **space** half of `K = min(feed_K, space_K)`
/// ([`crate::fauna_config::HusbandryConfig::hex_space_budget`]). Neither the fodder flow nor the
/// husbandry density gain reaches it: hay does not make the field bigger and neither does
/// domestication, so both stay on the feed path and this term is purely *how much ground there is*.
///
/// # ⛔ AN AREA BUDGET, SPENT AT `body_mass^(2/3)` PER ANIMAL
///
/// A hex holds the same **area** of animal, not the same **mass** of it: footprint scales with the
/// 2/3 power of mass (area goes as length², mass as length³), so a fowl at 1/900th an aurochs'
/// weight takes about 1/95th of its floor space. The two steps below are deliberately left
/// unsimplified — `budget / body^(2/3)` animals, then `× body` kilograms each — because the
/// algebraically equal `budget × body^(1/3)` reads as a bare cube root that states nothing about
/// why.
///
/// **`tiles` is the herd's own footprint** — the fenced disk for a pen, the roam disk for a mobile
/// herd — counted by the same `hex_range_tiles` the feed sum walks, so a footprint clipped by a map
/// edge really is smaller.
///
/// A non-positive `body_mass` (unreachable — `FaunaConfig::validate` pins it positive) answers
/// [`NO_SPACE_CAP_AT_ALL`] rather than dividing by zero: *"the roster does not describe this animal"*
/// is not *"no animal fits"*.
pub fn herd_space_capacity(footprint_tiles: usize, body_mass: f32, fauna: &FaunaConfig) -> f32 {
    let Some(budget) = fauna.husbandry.hex_space_budget else {
        return NO_SPACE_CAP_AT_ALL;
    };
    if !body_mass.is_finite() || body_mass <= 0.0 {
        return NO_SPACE_CAP_AT_ALL;
    }
    // **How many of THIS animal one hex has room for** — the area each one occupies is its mass to
    // the 2/3, and the budget is how much of that area a hex has to spend.
    let animals_per_tile = budget / body_mass.powf(ANIMAL_FOOTPRINT_EXPONENT);
    // …and the biomass that many animals come to, over the whole footprint.
    animals_per_tile * body_mass * footprint_tiles as f32
}

/// **AREA FROM VOLUME** — an animal's floor space grows as the 2/3 power of its mass, because area
/// goes as length² and mass as length³. Named rather than written `2.0 / 3.0` inline so the relation
/// is stated where it is used.
const ANIMAL_FOOTPRINT_EXPONENT: f32 = 2.0 / 3.0;

/// **SPACE DOES NOT BIND** — what [`herd_space_capacity`] answers while the dial is unset, which
/// makes the `min` against the feed term an identity and leaves `K` at the feed number alone.
///
/// ⛔ **That is the dial's OFF state, not its shipped one.** `hex_space_budget` ships `Some(2530.3)`
/// ([`crate::fauna_config::HusbandryConfig::hex_space_budget`] and `fauna_config.json`), so
/// `K = min(feed_K, space_K)` is live on **both** diet branches and this constant is reached only
/// by an override that clears the dial (or by a `body_mass` the roster does not describe).
pub const NO_SPACE_CAP_AT_ALL: f32 = f32::INFINITY;

pub(crate) fn graze_sustainable_flow(biomass: f32, cap: f32, graze_eco: &EcologyConfig) -> f32 {
    logistic_regrowth(
        biomass.min(cap * MSY_BIOMASS_FRACTION),
        cap,
        graze_eco.regrowth_rate,
    )
}

/// **A prey herd's sustainable meat flow** (Predators Phase 1a) — the carnivore counterpart of
/// [`graze_sustainable_flow`], and the term a carnivore's prey-limited `K` sums over its prey-sensing
/// disk (`K_pred = Σ_prey prey_sustainable_flow / prey_per_biomass`). Exactly the graze flow's shape —
/// one turn's **pure logistic** regrowth at the MSY-clamped biomass (`min(B, cap/2)`), *without* the
/// Allee cutoff — but computed against the prey herd's **own** per-species `regrowth_rate` (each prey
/// herd carries its own `r`, fast small game vs slow megafauna). Reads the prey's **current** (drawn-
/// down) biomass, so a thinned prey base yields less flow → lowers `K_pred` (the coupled feedback that
/// makes a predator decline as it eats its prey out).
pub(crate) fn prey_sustainable_flow(biomass: f32, cap: f32, regrowth_rate: f32) -> f32 {
    logistic_regrowth(biomass.min(cap * MSY_BIOMASS_FRACTION), cap, regrowth_rate)
}

/// **A snapshot of one prey herd** (Predators Phase 1a) — the immutable prey datum a carnivore's `K`
/// reads. `advance_herds` builds a `Vec<PreyDatum>` over every **herbivore** herd in one pass *before*
/// its `iter_mut` loop, resolving the cross-herd borrow: `ecological_carrying_capacity` runs inside
/// that loop and so cannot read the other live herds, but it can read this start-of-turn snapshot (the
/// same one-turn lag a herbivore's graze `K` has). Carnivores are excluded here so a lone seeded pack
/// can never count itself (or another predator) as prey.
#[derive(Debug, Clone, Copy)]
pub struct PreyDatum {
    /// The prey herd's live tile (the centre the predator measures its sensing-disk distance to).
    pub pos: UVec2,
    /// Start-of-turn biomass — the drawn-down stock, so a thinned prey base lowers `K_pred`.
    pub biomass: f32,
    /// The prey herd's carrying capacity (the `cap` its MSY-clamped flow is computed against).
    pub carrying_capacity: f32,
    /// The prey herd's **own** per-species wild regrowth rate.
    pub regrowth_rate: f32,
    /// The prey species' `combat.defense` — a predator counts it as prey only if its `attack` clears
    /// this (idea 7: wolves can't crack a mammoth's defense).
    pub defense: f32,
}

/// Build the [`PreyDatum`] index over every **herbivore** herd in `herds`, resolving each herd's
/// species via `fauna.species_by_display`. A herd whose species resolves to a **carnivore** is not
/// prey and is skipped; an unresolved species (an isolated test fixture) is treated as a herbivore
/// with the default `combat.defense`. Called once at the top of [`advance_herds`], before the mutable
/// herd loop.
pub fn build_prey_index(herds: &[Herd], fauna: &FaunaConfig) -> Vec<PreyDatum> {
    let default_defense = crate::combat::CombatStats::default().defense;
    herds
        .iter()
        .filter_map(|herd| {
            let def = fauna.species_by_display(&herd.species);
            if def.map(|d| d.diet) == Some(Diet::Carnivore) {
                return None;
            }
            Some(PreyDatum {
                pos: herd.current_pos,
                biomass: herd.biomass,
                carrying_capacity: herd.carrying_capacity,
                regrowth_rate: herd.regrowth_rate,
                defense: def.map_or(default_defense, |d| d.combat.defense),
            })
        })
        .collect()
}

/// **The clearance half of the prey rule** (Predators Phase 1a, idea 7): a predator counts a herbivore
/// herd as prey only if its `attack` reaches the herd's `defense`. This is the single spelling of that
/// comparison — shared by the carnivore `K` ([`carnivore_carrying_capacity`]), the predation draw
/// ([`advance_predation`]) and the prey-derived spawn count ([`eligible_prey_herds`]) — so "prey" has
/// one definition (herbivore, via [`build_prey_index`]/[`PreyDatum`], + this clearance) and never a
/// second, divergent predicate.
#[inline]
fn attack_clears_defense(attack: f32, defense: f32) -> bool {
    defense <= attack
}

/// **The map-wide count of a predator's prey** (Predators Phase 1a) — every herbivore herd this
/// predator's `attack` clears, across the whole map (no sensing-disk filter: the disk sizes a *live*
/// pack's `K`, this sizes the *population*). Counting the full prey set including small game is
/// intended — a wolf's `attack 3` clears rabbit/fowl at the default `defense 1`, consistent with the
/// model's `attack ≥ defense` rule. Reads the same [`PreyDatum`] index the carnivore `K` does, so the
/// "prey" definition is not duplicated.
fn eligible_prey_herds(predator_attack: f32, prey: &[PreyDatum]) -> usize {
    prey.iter()
        .filter(|p| attack_clears_defense(predator_attack, p.defense))
        .count()
}

/// **A carnivore species' prey-derived pack target** (Predators Phase 1a) —
/// `round(eligible_prey_herds × species.prey_ratio)`. A predator population is *defined by* its prey
/// base, so the pack count is derived from the prey the species can take, not a fixed cap. `prey_ratio`
/// is guaranteed finite `> 0` for a carnivore by [`FaunaConfig::validate`].
fn predator_target(species: &SpeciesDef, prey: &[PreyDatum]) -> usize {
    let eligible = eligible_prey_herds(species.combat.attack, prey);
    (eligible as f32 * species.prey_ratio).round() as usize
}

/// **The ecological carrying capacity** (Grazing Phase 2b-ii, `docs/plan_grazing_2b.md` §2/§3): the
/// number of animals the sustainable graze flow on the land a herd ranges over can feed. For each of
/// the herd's wander points ([`herd_wander_points`]) sum the graze flow ([`graze_sustainable_flow`],
/// at each tile's **current — drawn-down —** biomass) over the footprint's tiles
/// ([`hex_range_tiles`]), denominate into animals by the herd's per-species `fodder_per_biomass`,
/// and take the **mean** over the points:
///
/// ```text
/// K = mean_points( Σ_footprint graze_sustainable_flow(G_tile, G_cap_tile, graze.ecology) / fodder_per_biomass )
/// ```
///
/// `K` is a fact about the land the herd ranges over, not the hex it stands on this turn, so one step
/// between a rich patch and a poor one does not move it. [`advance_herd_grazing`] still eats only the
/// footprint at `current_pos`; only `K` is averaged.
///
/// Reading the graze's **current** biomass is the whole feedback loop (§2.1): a range grazed below its
/// MSY point yields less flow, so `K` falls and the herd shrinks (the emergent overgrazing spiral); a
/// range at/above its MSY point yields the full flow, so `K` is maximal and a herd at `K` eats exactly
/// that flow, holding the pasture at the most productive grazing intensity — carrying capacity falls
/// out of the loop, it is not a number anyone set.
///
/// Returns `None` (→ the caller keeps the herd's frozen constant `K`) for a **non-grazing** herd
/// (`fodder_per_biomass <= 0`, e.g. a legacy config or a species that omits it) or when the graze
/// layer is **absent/empty** (the isolated fauna test harnesses run `advance_herds` without a graze
/// registry) — nothing regresses. A genuinely barren/overgrazed range yields `Some(small)` down toward
/// `Some(0.0)`; the herd shrinks toward it (movement, §4.1, keeps herds off zero-graze ground so this
/// is the overgrazing tail, not a stranding).
// The herd + its resolved def + the two food layers (graze registry, prey index) + grid bounds; the
// carnivore branch adds the prey index. Bundling into a struct would only move the noise.
#[allow(clippy::too_many_arguments)]
fn ecological_carrying_capacity(
    herd: &Herd,
    def: Option<&SpeciesDef>,
    graze: &GrazeRegistry,
    prey: &[PreyDatum],
    fauna: &FaunaConfig,
    width: u32,
    height: u32,
    wrap: bool,
    at: CapacityStanding,
    owner_camps: &[UVec2],
) -> Option<f32> {
    // **K IS THE MEAN OVER THE HERD'S WANDER POINTS** ([`herd_wander_points`]): the `K` a footprint
    // anchored at each point would give, from today's (drawn-down) graze and the roam or pen radius,
    // averaged. One step between a rich patch and a poor one therefore does not move the number.
    // Everything below is applied PER POINT before the mean — the feed sum, the fodder inflow, the
    // density gain and the `min` against that point's own space.
    let points = herd_wander_points(herd, def, &at, owner_camps, width, wrap);
    // **Diet branches the ONE K seam** (Predators Phase 1a). A carnivore's food layer is *other herds*
    // (the prey index), not the per-tile `GrazeRegistry` — so it ignores graze / `fodder_per_biomass`
    // / `fodder_delivery_rate` entirely and its feed is the prey disk around its live position; only
    // the space half is per point, so a wolf's ground is measured by the same expression a cow's is.
    let carnivore_feed = if def.map(|d| d.diet) == Some(Diet::Carnivore) {
        Some(carnivore_carrying_capacity(
            herd,
            def.unwrap(),
            prey,
            fauna,
            width,
            wrap,
        )?)
    } else {
        None
    };
    if carnivore_feed.is_none() && (herd.fodder_per_biomass <= 0.0 || graze.is_empty()) {
        return None;
    }
    let density_gain = herd_density_gain(&at.standing, herd, fauna);
    let mut total = 0.0;
    for (anchor, radius) in &points {
        let range = hex_range_tiles(*anchor, *radius, width, height, wrap);
        // **THE SPACE HALF, AND IT APPLIES TO EVERY DIET AND EVERY RUNG** — how much biomass this
        // point's physical footprint holds ([`herd_space_capacity`]). Feed is soft and fodder may
        // offset it; space is hard and nothing offsets it, so the two are `min`'d rather than blended.
        let space = herd_space_capacity(range.len(), herd.body_mass, fauna);
        if let Some(feed) = carnivore_feed {
            total += feed.min(space);
            continue;
        }
        let mut flow = 0.0;
        for tile in range {
            if let Some(patch) = graze.patch(tile) {
                flow += graze_sustainable_flow(
                    patch.biomass,
                    patch.carrying_capacity,
                    &fauna.graze.ecology,
                );
            }
        }
        // **The fodder-flow term** (Flora Roster F3, §5.3): delivered hay enters `K` at exactly the
        // point graze does, because hay *is* feed. `fodder_delivery_rate` is the SUSTAINED inflow of
        // the keeper band's hay Fields (written by `advance_labor_allocation`), NOT the store's stock
        // — reading a built-up buffer would spike K and oscillate the coupled loop. It is `0.0`
        // unless a keeper band stamps it on a pen or a tamed herd, so a wild herd's `K` is
        // footprint-only. Added once per point: the mean of a constant is itself, so it enters `K`
        // exactly as it did over a single footprint, and a barren footprint (`flow = 0`) is carried
        // entirely by delivered hay.
        flow += herd.fodder_delivery_rate.max(0.0);
        // **The per-species husbandry DENSITY gain** (the density ladder): domestication makes the
        // land hold *more* animals — each eats `1 / density_gain` as much ([`herd_feed_demand`]), so a
        // herd at this `K` is fed by the land that sets it. It scales the feed side ONLY, above the
        // `min` — it does not enlarge the ground. A wild herd's `×1.0` leaves this untouched;
        // recomputed fresh each turn from `flow`, so it never compounds.
        total += (flow / herd.fodder_per_biomass * density_gain).min(space);
    }
    Some(total / points.len() as f32)
}

/// **THE K A WILD HERD WILL LIVE UNDER ON ITS FIRST TURN** — [`ecological_carrying_capacity`] at the
/// live standing with no owner camps, exactly the reading [`advance_herds`] writes into
/// `herd.carrying_capacity` for an ownerless herd. `None` is the seam's own "cannot resolve" (a
/// non-grazing species or an absent graze layer), left to the caller because a scenario must refuse a
/// herd it cannot size rather than fall back to the species table's K.
#[allow(clippy::too_many_arguments)]
pub fn wild_herd_capacity(
    herd: &Herd,
    def: Option<&SpeciesDef>,
    graze: &GrazeRegistry,
    prey: &[PreyDatum],
    fauna: &FaunaConfig,
    width: u32,
    height: u32,
    wrap: bool,
) -> Option<f32> {
    ecological_carrying_capacity(
        herd,
        def,
        graze,
        prey,
        fauna,
        width,
        height,
        wrap,
        CapacityStanding::live(herd),
        &[],
    )
}

/// **THE RUNG A CAPACITY READING IS STRUCK AT** — the two things [`ecological_carrying_capacity`]
/// takes off the husbandry ladder rather than off the land: *where does this herd stand* (which
/// [`herd_density_gain`]) and *is it behind a fence* (which [`herd_footprint_at`]).
///
/// It exists so the **live** `K` and the **destination** `K` are the same call with a different
/// standing. The pair is carried together because they are not independent — a herd at
/// `animal:pen` is by construction fenced — but they are not derivable from each other either: a
/// fixture may seat a position without anchoring a pen, and the live reading must keep answering
/// off `corralled_at` the way it always has.
#[derive(Debug, Clone, Copy)]
struct CapacityStanding {
    /// The ladder standing the per-rung gain is interpolated on.
    standing: RungStanding,
    /// Whether the reading is taken over a **fenced footprint** rather than a roam range.
    penned: bool,
    /// Whether the herd stands on the pastoral rung unfenced — the rung whose `drift_to_owner`
    /// movement holds it at its owner's camp, so its `K` is struck over that camp.
    pastoral: bool,
}

impl CapacityStanding {
    /// **WHERE THE HERD STANDS NOW** — the live reading `advance_herds` writes. `penned` is
    /// `corralled_at`, which is what the footprint seam has always branched on.
    fn live(herd: &Herd) -> Self {
        Self {
            standing: herd.standing(),
            penned: herd.corralled_at.is_some(),
            pastoral: herd.corralled_at.is_none() && herd.is_domesticated(),
        }
    }

    /// **WHERE THE HERD WILL STAND ONCE IT ARRIVES AT `rung`.** A pen already built stays a pen (a
    /// destination cannot un-fence a herd), so the fencing is *either* — which is also what keeps an
    /// `extend_pen` entry, whose destination is the rung it already holds, reading over its fence.
    fn arrived_at(ladder: &LadderConfig, rung: RungId, herd: &Herd) -> Self {
        Self {
            standing: RungStanding::arrived_at(ladder, rung),
            penned: herd.corralled_at.is_some()
                || ladder.at_or_above(rung, herd_rung_with(ladder, RungTrait::Enclosed)),
            pastoral: herd.corralled_at.is_none()
                && !ladder.at_or_above(rung, herd_rung_with(ladder, RungTrait::Enclosed))
                && ladder.at_or_above(rung, herd_rung_with(ladder, RungTrait::Domesticated)),
        }
    }
}

/// **THE RULE THAT TURNS A COMPUTED `K` INTO THE ONE A HERD ACTUALLY CARRIES**, stated once so the
/// live write and the destination quote cannot apply different ones:
///
/// - the seam answering `None` — a **non-grazing** species or an absent graze layer — keeps the
///   herd's frozen constant `K`, and a rung therefore buys it nothing;
/// - a **penned** herd on a wholly-barren footprint (`Some(0)`) likewise keeps it, Grazing 2d §2.3's
///   "a rock pen holds its herd on the granary" — crushing a pen to zero is the state that guard
///   exists to prevent.
///
/// `standing_capacity` is what the herd is carrying today, which is what both arms fall back to.
fn settled_capacity(computed: Option<f32>, penned: bool, standing_capacity: f32) -> f32 {
    match computed {
        Some(k) if !(penned && k <= 0.0) => k,
        _ => standing_capacity,
    }
}

/// **THE CAPACITY THIS HERD WILL CARRY AT THE RUNG ITS BUILD IS HEADING FOR** — `None` when no band
/// has queued it, because then there is **no destination to quote**, which is a different statement
/// from a capacity of zero (a barren range, which is a real reading a real herd can have).
///
/// # ⛔ IT IS THE ONE `K` SEAM AT A SECOND STANDING — never a second formula
///
/// [`ecological_carrying_capacity`] is the only place `herd.carrying_capacity` is written, and this
/// calls **it**, with [`CapacityStanding::arrived_at`] in place of the live standing and
/// [`settled_capacity`] applying the same write rule. So the number advertised while the build runs
/// is the number the herd is handed when it lands.
///
/// **The rung moves; the land does not.** The flow is summed over the graze as it stands **today**,
/// exactly as the live `K` is — a projection of a future range would be inventing pasture. So this
/// answers *"what would this herd hold if it stood on that rung right now"*, which is the only
/// question with an exact answer; the delivered figure differs by however much the land itself moved
/// in the meantime, the same way the live `K` moves turn to turn.
///
/// **The pen leg projects its FOOTPRINT too** ([`herd_footprint_at`]), because a Corral does not
/// merely multiply the range's `K` by `pen_density` — it swaps a roam range for a fenced one.
#[allow(clippy::too_many_arguments)]
pub fn herd_destination_capacity(
    herd: &Herd,
    def: Option<&SpeciesDef>,
    graze: &GrazeRegistry,
    prey: &[PreyDatum],
    fauna: &FaunaConfig,
    ladder: &LadderConfig,
    width: u32,
    height: u32,
    wrap: bool,
    builder_camps: &[UVec2],
) -> Option<f32> {
    let destination = herd.build_destination?;
    let at = CapacityStanding::arrived_at(ladder, destination, herd);
    Some(settled_capacity(
        ecological_carrying_capacity(
            herd,
            def,
            graze,
            prey,
            fauna,
            width,
            height,
            wrap,
            at,
            builder_camps,
        ),
        at.penned,
        herd.carrying_capacity,
    ))
}

/// **A carnivore's prey-limited carrying capacity** (Predators Phase 1a) — the trophic transpose of
/// the herbivore path above: `K_pred = Σ_prey prey_sustainable_flow(prey) / def.prey_per_biomass` over
/// the prey herds inside the predator's **prey-sensing disk**
/// (`fauna.predators.prey_sense_radius`, wider than a graze footprint because prey are sparse points).
/// A herd counts as prey only if it is a herbivore (already true of every [`PreyDatum`]) **and** its
/// `defense <= the predator's attack` (idea 7 — a wolf's `attack 3` never counts a mammoth's
/// `defense 12`). Graze / fodder / `herd_density_gain` are ignored (a wild predator's density gain is
/// `×1.0` anyway; the branch keeps it clean). `prey_per_biomass > 0` is guaranteed for a carnivore by
/// `FaunaConfig::validate`, so the division is safe; a thinned or absent prey base yields
/// `Some(small)`→`Some(0.0)`, which drives the pack down (and, past its extinction floor, despawns it).
fn carnivore_carrying_capacity(
    herd: &Herd,
    def: &SpeciesDef,
    prey: &[PreyDatum],
    fauna: &FaunaConfig,
    width: u32,
    wrap: bool,
) -> Option<f32> {
    // A pack never grows past a pack: the prey-derived K is capped at one pack's biomass.
    Some(
        carnivore_k_at(
            herd.current_pos,
            def.combat.attack,
            def.prey_per_biomass,
            prey,
            fauna.predators.prey_sense_radius,
            width,
            wrap,
        )
        .min(def.pack_biomass()),
    )
}

/// **The position-parameterized prey-derived `K`** (Predators Phase 1a) — the one formula for a
/// carnivore's prey-limited carrying capacity, shared by the live per-turn K
/// ([`carnivore_carrying_capacity`]) and the prey-gated spawn ([`spawn_predator_group_at`]) so the two
/// can never diverge (DRY): `K = Σ_prey prey_sustainable_flow(prey) / prey_per_biomass` over the prey
/// herds inside `radius` of `pos` whose `defense` the predator's `attack` clears
/// ([`attack_clears_defense`], the single prey rule). `prey_per_biomass > 0` is guaranteed for a
/// carnivore by [`FaunaConfig::validate`], so the division is safe.
pub fn carnivore_k_at(
    pos: UVec2,
    attack: f32,
    prey_per_biomass: f32,
    prey: &[PreyDatum],
    radius: u32,
    width: u32,
    wrap: bool,
) -> f32 {
    let flow: f32 = prey
        .iter()
        .filter(|p| {
            attack_clears_defense(attack, p.defense)
                && hex_distance_wrapped(pos, p.pos, width, wrap) <= radius
        })
        .map(|p| prey_sustainable_flow(p.biomass, p.carrying_capacity, p.regrowth_rate))
        .sum();
    flow / prey_per_biomass
}

/// **The graze draw-down** (Grazing Phase 2b-i, `docs/plan_grazing_2b.md` §3). Each **mobile,
/// non-corralled** herd eats the graze on the tiles in its range, lowering the `GrazeRegistry` — the
/// animal-edible mirror of `forage::forage_take`. A corralled herd eats its **fenced footprint**
/// instead (`advance_pen_grazing`), on a different draw, so it is skipped here.
///
/// Per herd: enumerate its **range** = [`hex_range_tiles`]`(current_pos, graze_range_radius)`, demand
/// `fodder_per_biomass × biomass ÷ density gain` fodder, and draw it from the range's patches ([`graze_take`]),
/// **proportional to each tile's available graze** and floored at the **overgrazing escapement floor**
/// (never below `overgraze_escapement_fraction × capacity` — 2b-ii's convergence discipline; a barren
/// tile with no patch contributes nothing).
///
/// **Deterministic under rollback.** Herds are drawn **sequentially in `HerdRegistry` order** — that
/// Vec is itself rollback-persisted in a fixed order (the checkpoint clones the registry whole), and
/// `advance_herds`' `retain` / immigration's `push` both preserve it — so two herds sharing a tile
/// always draw in the same order, and the eaten state is reproducible.
///
/// **This is one half of the coupled model (2b-ii).** The draw-down lowers the range's graze, which is
/// what [`ecological_carrying_capacity`] reads next turn to size the herd — so eating a range down
/// *lowers `K`* (the overgrazing feedback), and the escapement floor is what stops that feedback from
/// running away. (In 2b-i this was inert on `K`; 2b-ii activates it.)
///
/// Turn order: registered **after `advance_herds`** (herds have roamed to their new tile *and* had `K`
/// recomputed + grown toward it) and **before `advance_graze_regrowth`** (so the eaten state is what
/// regrows — a herd can't eat grass that regrew the same turn).
pub fn advance_herd_grazing(
    mut herds: ResMut<HerdRegistry>,
    mut graze: ResMut<GrazeRegistry>,
    config: Res<SimulationConfig>,
    fauna_config: Res<FaunaConfigHandle>,
) {
    if herds.herds.is_empty() || graze.is_empty() {
        return;
    }
    let fauna = fauna_config.get();
    let width = config.grid_size.x.max(1);
    let height = config.grid_size.y.max(1);
    let wrap = config.map_topology.wrap_horizontal;
    // Grazing draws down to the **overgrazing escapement floor** (2b-ii), not the reseed floor: the
    // constant-escapement discipline that keeps the herd↔graze loop convergent (validated `>` the
    // reseed floor, so it is the binding one). Below it a range collapses into a stripped remnant.
    let escapement_floor_fraction = fauna.graze.overgraze_escapement_fraction;
    for herd in herds.herds.iter_mut() {
        // **Penned herds graze too now (Grazing 2d §2.2)** — a pen is a piece of fenced *land*, and the
        // herd draws it down over its footprint exactly like a wild herd (escapement-floored). The grass
        // it draws (`footprint_intake`) is the pasture share of its feed this turn (§2.3, read in
        // `advance_labor_allocation`); hay covers what it leaves, and a shortfall starves the herd. `herd_footprint` picks the fenced footprint for a penned herd,
        // the roam range for a mobile one.
        // The herd's appetite: `fodder_per_biomass × biomass ÷ density gain` ([`herd_feed_demand`]).
        let demand = herd_feed_demand(herd, &fauna);
        if demand <= 0.0 {
            herd.footprint_intake = 0.0;
            continue;
        }
        let def = fauna.species_by_display(&herd.species);
        let (anchor, radius) = herd_footprint(herd, def);
        let range = hex_range_tiles(anchor, radius, width, height, wrap);
        herd.footprint_intake = graze_take(&mut graze, &range, demand, escapement_floor_fraction);
    }
}

/// Draw `demand` fodder from the graze patches on `range`, **proportional to each tile's available
/// graze** (biomass above `floor_fraction × capacity`) and clamped so no patch drops below that floor.
/// The animal-edible counterpart of `forage::forage_take`'s subtract-and-clamp discipline.
///
/// `floor_fraction` is the **overgrazing escapement floor** (2b-ii, `graze.overgraze_escapement_fraction`)
/// — grazing may draw a patch down to it but no further, the constant-escapement discipline that keeps
/// the coupled herd↔graze loop convergent (a deeper draw would let a range collapse into a stripped
/// remnant it cannot climb back out of; `docs/plan_grazing_2b.md` §2.2). It sits *above* the reseed
/// lift, so it is the binding floor.
///
/// Proportional distribution (not an even split) is order-independent within a single herd's take and
/// spreads the pressure toward the richer tiles in the range; a tile with no patch (barren) simply
/// isn't in the sum and contributes nothing. If the whole range's available graze is below `demand`
/// the herd eats all of it (down to the floors) and no further — the range is grazed out for the turn.
/// The `ecology_phase` is left stale here on purpose: `advance_graze_regrowth` (the very next system)
/// regrows every patch and refreshes its phase, exactly as `forage_take` defers to `regrow_patch`.
///
/// **Returns the biomass actually drawn** (`min(demand, total_available)`), which the pen feed
/// settlement (Grazing 2d §2.3) reads as the herd's `footprint_intake` — the share the footprint fed
/// the pen.
fn graze_take(graze: &mut GrazeRegistry, range: &[UVec2], demand: f32, floor_fraction: f32) -> f32 {
    // Total graze available across the range (each tile's biomass above the escapement floor).
    let mut total_available = 0.0;
    for &tile in range {
        if let Some(patch) = graze.patch(tile) {
            let floor = floor_fraction * patch.carrying_capacity;
            total_available += (patch.biomass - floor).max(0.0);
        }
    }
    if total_available <= 0.0 {
        return 0.0;
    }
    let taken_fraction = (demand / total_available).min(1.0);
    for &tile in range {
        if let Some(patch) = graze.patch_mut(tile) {
            let floor = floor_fraction * patch.carrying_capacity;
            let available = (patch.biomass - floor).max(0.0);
            patch.biomass -= available * taken_fraction;
        }
    }
    // **A demand the range covers is returned as it was asked**, not rebuilt as
    // `(demand / available) x available`: that product is an ulp off the demand for some pairs, and
    // `footprint_intake / demand` is the pen's fed fraction, so the ulp read as a famine.
    if demand <= total_available {
        demand.max(0.0)
    } else {
        total_available
    }
}

/// **The predation draw-down** (Predators Phase 1a, `docs/plan_predators.md`) — the trophic transpose
/// of [`advance_herd_grazing`]: each turn every **carnivore** herd eats prey biomass from the
/// herbivore herds inside its prey-sensing disk, exactly as an herbivore draws its range's graze down.
/// The "layer" is the prey herds themselves, so this operates on the `HerdRegistry` in place.
///
/// Per predator: demand `prey_per_biomass × biomass`, drawn from the prey herds in
/// `predators.prey_sense_radius` whose `combat.defense <= the predator's combat.attack`, **proportional
/// to each prey herd's available biomass** (biomass above the functional-response floor
/// `predators.predation_escapement_fraction × prey.carrying_capacity`) and clamped so no prey herd
/// drops below that floor — the taper that makes the pack take less as prey thins and stop before zero
/// (the discrete analog of a Lotka–Volterra oscillation). Predation credits **no food to anyone** this
/// phase (a wolf's dinner is abstracted biomass, not a player yield) and sets no `footprint_intake`.
///
/// **Index-based over the Vec** (predator `i` mutates prey `j`, always distinct — a carnivore is never
/// its own prey) to satisfy the borrow checker, and **deterministic in `HerdRegistry` order**:
/// predators are drawn sequentially, and the proportional split within one predator's take is
/// order-independent (the exact discipline `advance_herd_grazing` uses for shared graze). Registered in
/// Logistics **after `advance_herd_grazing`** and **before `advance_graze_regrowth`**, so the eaten
/// prey state is what regrows next turn's `advance_herds` (symmetric to grazing).
pub fn advance_predation(
    mut herds: ResMut<HerdRegistry>,
    config: Res<SimulationConfig>,
    fauna_config: Res<FaunaConfigHandle>,
) {
    if herds.herds.is_empty() {
        return;
    }
    let fauna = fauna_config.get();
    let width = config.grid_size.x.max(1);
    let wrap = config.map_topology.wrap_horizontal;
    let radius = fauna.predators.prey_sense_radius;
    let default_defense = crate::combat::CombatStats::default().defense;
    let len = herds.herds.len();
    // Per prey herd: what each predator species drew off it this turn, in the order the predators
    // were met — the ledger `predator_eaten_by` is read off (largest share, first met on a tie).
    let mut eaten_by_species: Vec<Vec<(String, f32)>> = vec![Vec::new(); len];
    for i in 0..len {
        // Read predator `i`: resolve its species; a non-carnivore (or unresolved) herd is not a hunter.
        let (pred_pos, attack, demand, pred_key) = {
            let pred = &herds.herds[i];
            let Some(def) = fauna.species_by_display(&pred.species) else {
                continue;
            };
            if def.diet != Diet::Carnivore {
                continue;
            }
            let demand = (def.prey_per_biomass * pred.biomass).max(0.0);
            let key = fauna
                .species_key_by_display(&pred.species)
                .unwrap_or_default();
            (pred.current_pos, def.combat.attack, demand, key.to_string())
        };
        if demand <= 0.0 {
            herds.herds[i].hunger = 0.0;
            continue;
        }
        // Collect the prey herds in range whose defense this predator's attack clears, and their total
        // available biomass (above the escapement floor). `j != i` by construction (a carnivore is not
        // a herbivore), but the diet check below also excludes any *other* carnivore.
        let mut prey_indices: Vec<usize> = Vec::new();
        let mut total_available = 0.0;
        for (j, prey) in herds.herds.iter().enumerate() {
            if j == i {
                continue;
            }
            let pdef = fauna.species_by_display(&prey.species);
            if pdef.map(|d| d.diet) == Some(Diet::Carnivore) {
                continue;
            }
            let defense = pdef.map_or(default_defense, |d| d.combat.defense);
            if !attack_clears_defense(attack, defense) {
                continue;
            }
            if hex_distance_wrapped(pred_pos, prey.current_pos, width, wrap) > radius {
                continue;
            }
            let floor = predation_escapement_floor(prey, &fauna);
            let available = (prey.biomass - floor).max(0.0);
            if available <= 0.0 {
                continue;
            }
            prey_indices.push(j);
            total_available += available;
        }
        // **Hunger** (Predators Phase 4): the share of its demand the reachable prey cannot meet.
        herds.herds[i].hunger = (1.0 - total_available / demand).clamp(0.0, 1.0);
        if total_available <= 0.0 {
            continue;
        }
        let drawn_fraction = (demand / total_available).min(1.0);
        for j in prey_indices {
            let prey = &mut herds.herds[j];
            let floor = predation_escapement_floor(prey, &fauna);
            let available = (prey.biomass - floor).max(0.0);
            let drawn = available * drawn_fraction;
            prey.biomass -= drawn;
            prey.predator_eaten_this_turn += drawn;
            let ledger = &mut eaten_by_species[j];
            match ledger.iter_mut().find(|(key, _)| *key == pred_key) {
                Some((_, share)) => *share += drawn,
                None => ledger.push((pred_key.clone(), drawn)),
            }
        }
    }
    for (prey, ledger) in herds.herds.iter_mut().zip(eaten_by_species) {
        // Strictly greater, so the first species met keeps a tie.
        let mut largest: Option<(String, f32)> = None;
        for (key, share) in ledger {
            if largest.as_ref().is_none_or(|(_, best)| share > *best) {
                largest = Some((key, share));
            }
        }
        prey.predator_eaten_by = largest.map(|(key, _)| key);
    }
}

/// Salt of the raid roll's per-`(herd, band)` seeded draw (the repo's domain-subseed convention).
const RAID_ROLL_SEED_SALT: u64 = 0xA1D5_0FF0_9ACE_4B01;

/// **How close a pack stands to a camp, as a share of the way in**: `1` adjacent, falling to `0` at
/// `pursuit_radius` and beyond (`clamp((pursuit_radius - d) / (pursuit_radius - 1), 0, 1)`). A
/// `pursuit_radius` of 1 or less leaves no band between "adjacent" and "out of range", so it reads `1`
/// at distance 1 or less and `0` past it.
pub fn raid_proximity(distance: u32, pursuit_radius: u32) -> f32 {
    if pursuit_radius <= 1 {
        return if distance <= pursuit_radius { 1.0 } else { 0.0 };
    }
    ((pursuit_radius as f32 - distance as f32) / (pursuit_radius as f32 - 1.0)).clamp(0.0, 1.0)
}

/// **The chance a pack sets off for a camp this turn** (Predators Phase 4):
/// `clamp(w_p·proximity + w_h·hunger + w_x·proximity·hunger, 0, 1)`.
pub fn raid_probability(
    predators: &crate::fauna_config::PredatorConfig,
    proximity: f32,
    hunger: f32,
) -> f32 {
    (predators.raid_proximity_weight * proximity
        + predators.raid_hunger_weight * hunger
        + predators.raid_interaction_weight * proximity * hunger)
        .clamp(0.0, 1.0)
}

/// The rollback-stable uniform draw in `[0, 1)` for one `(herd, band)` pair on one turn: a pure
/// function of `(map_seed, tick, herd id, band id)`, no shared stream.
pub fn raid_draw(map_seed: u64, tick: u64, herd_id: &str, band: BandId) -> f32 {
    let mut hasher = FnvHasher::new();
    herd_id.hash(&mut hasher);
    let seed = map_seed
        ^ tick
        ^ RAID_ROLL_SEED_SALT
        ^ hasher.finish()
        ^ crate::hashing::splitmix64(band.0);
    SmallRng::seed_from_u64(seed).gen::<f32>()
}

/// **The raid roll** (Predators Phase 4, `docs/plan_predators.md`): each turn a wild carnivore with
/// `aggression > 0` and no target rolls once for every resident band within `predators.pursuit_radius`,
/// in `BandId` order; the first band whose draw falls under [`raid_probability`] becomes its
/// `raid_target` (the pack has *set off*). A target whose band no longer exists is cleared first, so
/// the pack rolls again from the same turn. Runs right after `advance_predation`, which leaves each
/// pack's `hunger` for it to read.
pub fn roll_predator_raids(
    mut herds: ResMut<HerdRegistry>,
    config: Res<SimulationConfig>,
    fauna_config: Res<FaunaConfigHandle>,
    tick: Res<SimulationTick>,
    bands: Query<(&BandId, &PopulationCohort), With<ResidentBand>>,
    tiles: Query<&Tile>,
) {
    if herds.herds.is_empty() {
        return;
    }
    let fauna = fauna_config.get();
    let width = config.grid_size.x.max(1);
    let wrap = config.map_topology.wrap_horizontal;
    let predators = &fauna.predators;
    let camps: BTreeMap<BandId, UVec2> = bands
        .iter()
        .filter_map(|(id, cohort)| Some((*id, tiles.get(cohort.current_tile).ok()?.position)))
        .collect();
    for herd in herds.herds.iter_mut() {
        if herd
            .raid_target
            .is_some_and(|band| !camps.contains_key(&band))
        {
            herd.raid_target = None;
        }
        if herd.raid_target.is_some() || herd.owner.is_some() || herd.is_corralled() {
            continue;
        }
        let Some(def) = fauna.species_by_display(&herd.species) else {
            continue;
        };
        if def.diet != Diet::Carnivore
            || def.aggression <= 0.0
            || def.body_mass <= 0.0
            || herd.biomass < def.body_mass
        {
            continue;
        }
        for (&band, &camp) in &camps {
            let distance = hex_distance_wrapped(herd.current_pos, camp, width, wrap);
            if distance > predators.pursuit_radius {
                continue;
            }
            let chance = raid_probability(
                predators,
                raid_proximity(distance, predators.pursuit_radius),
                herd.hunger,
            );
            if raid_draw(config.map_seed, tick.0, &herd.id, band) < chance {
                herd.raid_target = Some(band);
                break;
            }
        }
    }
}

/// **ONE STEP ALONG A MIGRATION CORRIDOR** — what [`advance_herd_roam`] reports back when the turn's
/// move was a `RoamState::Migrate` leg step, the only herd movement that is route traffic
/// (`routes::RouteTrafficLog::herd_passed`, issue #215).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct MigrationStep {
    from: UVec2,
    to: UVec2,
}

/// One turn of graze-wander / loiter-migrate movement (`docs/plan_wildlife_hunting_overlay.md`
/// "Herd Movement"). Deterministic under the per-turn seeded `rng`. Mutates the herd's
/// `current_pos` / `dwell_remaining` / `roam` / `step_index` / `next_pos`. `def` supplies the
/// species' cadence levers (`None` → a slow game default). Movement is ≤ 1 hex/turn and land-clamped;
/// it never touches `biomass` (ecology stays independent — a loitering herd still grazes/regrows).
///
/// **`attractor`** carries the herd's resource-seeking primitive — the ONE attractor path both
/// `drift_to_owner` (pastoral → owner camps) and `pursue` (wild carnivore → clearable prey tiles)
/// ride: `Some(tiles)` = this herd's rung/diet says it steers toward the nearest of `tiles`. The two
/// are mutually exclusive (a pastoral herbivore drifts, a wild carnivore pursues, a wild herbivore
/// does neither), so the *same* block serves both — the only difference (which tiles, and any range
/// gate) is built in `advance_herds`. It **composes with, and does not replace, the wild roam**: the
/// pre-empt only takes a turn it can genuinely get *closer* to an attractor. Once the herd is as near
/// as it can get — at the tile, or hemmed in — the turn falls through to the normal state machine, so
/// a tamed herd grazes around its people (and a pack around its prey) instead of freezing on the tile.
/// `None` (a wild herbivore, an unowned pastoral herd, or a carnivore with no prey in range) is
/// exactly today's roam.
///
/// **Returns the [`MigrationStep`] when the herd stepped along a `Migrate` leg** — and `None` for
/// every other turn (a graze-wander step, a loiter nudge, an attractor pre-empt, a hemmed-in leg),
/// because only the corridor between anchors wears a trail in.
// Args are the herd + its cadence levers + the grid/tile context needed to land-clamp a hex step;
// bundling them adds noise without clarity (matches the other fauna spawn/movement helpers).
#[allow(clippy::too_many_arguments)]
fn advance_herd_roam(
    herd: &mut Herd,
    def: Option<&SpeciesDef>,
    attractor: Option<&[UVec2]>,
    registry: &TileRegistry,
    tiles: &Query<&Tile>,
    graze: &GrazeRegistry,
    roads: Option<&crate::routes::RoadRegistry>,
    rng: &mut SmallRng,
    width: u32,
    height: u32,
    wrap: bool,
    // The watched ground a wild predator keeps off, and where to note that it changed the pack's step
    // (`None` for every herd that is not a wild carnivore).
    mut watch: Option<(&WatchedGround, &mut Option<BandId>)>,
) -> Option<MigrationStep> {
    let dwell_turns = def.map(|d| d.dwell_turns).unwrap_or(1);
    let loiter_radius = def.map(|d| d.loiter_radius).unwrap_or(2);
    herd.next_pos = None;

    // **The attractor pre-empt** — a herd whose rung/diet seeks a resource (a tamed herd its owner's
    // camp, a wild carnivore its prey) steers toward the nearest attractor tile *before* the roam
    // state machine, and takes the turn when it can close the distance. The species' own `dwell_turns`
    // cadence still applies: taming an animal — and pursuing prey — makes it *near*, not *faster* (a
    // wolf is not quicker than a deer).
    if let Some(targets) = attractor.filter(|targets| !targets.is_empty()) {
        if wait_out_dwell(herd) {
            return None;
        }
        if relocate_toward_resource(
            herd,
            targets,
            registry,
            tiles,
            graze,
            width,
            height,
            wrap,
            watch
                .as_mut()
                .map(|(ground, changed_by)| (*ground, &mut **changed_by)),
        ) {
            restart_dwell(herd, def);
            return None;
        }
        // Already at the target (or no acceptable step gets nearer) → fall through to the normal roam.
    }

    match herd.roam {
        RoamState::GrazeWander => {
            // Wild game: graze `dwell_turns`, then step one hex toward the current cluster
            // waypoint, advancing to the next when reached (a route_len==1 group stays put).
            if herd.dwell_remaining > 0 {
                herd.dwell_remaining -= 1;
                return None;
            }
            let target = herd
                .route
                .get(herd.step_index)
                .copied()
                .unwrap_or(herd.current_pos);
            if herd.current_pos == target && !herd.route.is_empty() {
                herd.step_index = (herd.step_index + 1) % herd.route.len();
            }
            let target = herd
                .route
                .get(herd.step_index)
                .copied()
                .unwrap_or(herd.current_pos);
            // A graze-wander step mills about its ground and follows no trail.
            step_herd_toward(
                herd, target, registry, tiles, graze, None, width, height, wrap,
            );
            herd.dwell_remaining = dwell_turns;
            None
        }
        RoamState::Loiter { turns_left } => {
            if turns_left == 0 {
                // Loiter expired — commit to migrating to the next anchor (starts next turn).
                herd.roam = RoamState::Migrate;
                return None;
            }
            let anchor = herd
                .route
                .get(herd.step_index)
                .copied()
                .unwrap_or(herd.current_pos);
            // Graze-wander confined to `loiter_radius` of the anchor: dwell, then a ≤1-hex nudge.
            if herd.dwell_remaining > 0 {
                herd.dwell_remaining -= 1;
            } else {
                wander_near_anchor(
                    herd,
                    anchor,
                    loiter_radius,
                    registry,
                    tiles,
                    graze,
                    rng,
                    width,
                    height,
                    wrap,
                );
                herd.dwell_remaining = dwell_turns;
            }
            herd.roam = RoamState::Loiter {
                turns_left: turns_left - 1,
            };
            None
        }
        RoamState::Migrate => {
            // Directed leg to the next anchor at 1 hex/turn, no grazing pause.
            let next_index = next_route_index(herd);
            let target = herd
                .route
                .get(next_index)
                .copied()
                .unwrap_or(herd.current_pos);
            let from = herd.current_pos;
            let moved = step_herd_toward(
                herd, target, registry, tiles, graze, roads, width, height, wrap,
            );
            // **The step it took is the corridor** — arriving counts, a hemmed-in turn walked nothing.
            let step = moved.then_some(MigrationStep {
                from,
                to: herd.current_pos,
            });
            if herd.current_pos == target || !moved {
                // Arrived (or hemmed in) → loiter at the new anchor for a fresh window.
                end_migrate_leg(herd, def, rng);
            } else {
                // Heading arrow: where it will step next turn.
                herd.next_pos = best_land_neighbor_toward(
                    herd.current_pos,
                    target,
                    registry,
                    tiles,
                    graze,
                    roads,
                    width,
                    height,
                    wrap,
                );
            }
            step
        }
    }
}

/// The route index a `Migrate` leg is heading for: the anchor after the one the herd last loitered at.
fn next_route_index(herd: &Herd) -> usize {
    if herd.route.is_empty() {
        0
    } else {
        (herd.step_index + 1) % herd.route.len()
    }
}

/// End a `Migrate` leg at its target anchor: the herd takes the anchor as its own and loiters there
/// for a fresh window. Both an arrival and a hemmed-in turn (and a watched-ground refusal, see
/// [`hem_in_refused_step`]) end the leg this way. Clears the heading: a leg that has ended points nowhere.
fn end_migrate_leg(herd: &mut Herd, def: Option<&SpeciesDef>, rng: &mut SmallRng) {
    herd.step_index = next_route_index(herd);
    let turns = def.map(|d| d.sample_loiter_turns(rng)).unwrap_or(16);
    herd.roam = RoamState::Loiter { turns_left: turns };
    herd.dwell_remaining = 0;
    herd.next_pos = None;
}

/// **A roam step refused by a watched ring counts as the pack being hemmed in** (#875), so the roam
/// machine moves on exactly as it does when no step is possible: a graze-wanderer advances to its
/// next waypoint (the advance it makes on arrival), a `Migrate` leg ends. Without this the pack would
/// retry the same refused step every move turn, frozen at the ring's edge with a heading into the
/// ring. A `Loiter` nudge is random and expires on its own, so it needs nothing.
fn hem_in_refused_step(herd: &mut Herd, def: Option<&SpeciesDef>, rng: &mut SmallRng) {
    match herd.roam {
        RoamState::GrazeWander => {
            if !herd.route.is_empty() {
                herd.step_index = (herd.step_index + 1) % herd.route.len();
            }
        }
        RoamState::Migrate => end_migrate_leg(herd, def, rng),
        RoamState::Loiter { .. } => {}
    }
    herd.next_pos = None;
}

/// Step the herd one hex toward `target`, choosing the land neighbour that most reduces hex
/// distance (deterministic tie-break by direction order). Returns whether it moved (`false` = no
/// land neighbour gets closer, so it stays — avoids marching into water / off the map).
#[allow(clippy::too_many_arguments)]
fn step_herd_toward(
    herd: &mut Herd,
    target: UVec2,
    registry: &TileRegistry,
    tiles: &Query<&Tile>,
    graze: &GrazeRegistry,
    roads: Option<&crate::routes::RoadRegistry>,
    width: u32,
    height: u32,
    wrap: bool,
) -> bool {
    if herd.current_pos == target {
        return false;
    }
    match best_land_neighbor_toward(
        herd.current_pos,
        target,
        registry,
        tiles,
        graze,
        roads,
        width,
        height,
        wrap,
    ) {
        Some(next) => {
            herd.current_pos = next;
            true
        }
        None => false,
    }
}

/// The land neighbour of `from` that best steps toward `target` — **graze-aware** (Grazing 2b-i
/// §4.1). A candidate must be land, **grazeable** (a `GrazeRegistry` patch with positive capacity —
/// never barren glacier / rock / desert, where a grazer would starve on ground it should never cross),
/// and strictly closer to `target` than `from` (so a herd never oscillates, backtracks, or wanders
/// away from its anchor). The order is **distance → road rung → graze capacity → direction**: the
/// closest wins; among equally close steps — **only when `roads` is handed in** — the tile holding
/// the higher road rung; then the richer pasture (higher graze capacity), so a herd drifts along
/// fertile ground; and direction order breaks the rest. `None` = no grazeable step gets closer, so
/// the herd stays put — a herd hemmed in by barren does not cross it.
///
/// ⛔ **A HERD FOLLOWS ITS OWN TRAIL, AND NEVER DETOURS TO REACH ONE** (issue #215) — the rule
/// `routes::trace_path` states for people, in `trace_path`'s own order (distance, then road). The
/// road test is `routes::tile_rank`, the one `trace_path` reads.
///
/// - **Distance first is the no-detour guarantee**: a trail is only ever chosen among steps that
///   close the distance equally, so a herd never takes a worse step to reach one.
/// - **The trail beats the richer pasture because a migrating herd is TRAVELLING, not grazing** — a
///   `Migrate` leg has no dwell, so the pasture of the tile it passes through feeds it nothing. A
///   worn trail among equally close steps keeps the herd on the corridor it wore; ranking pasture
///   first let an adjacent richer tile pull it off (measured: ~71% of live migrating steps on a
///   seeded trail with pasture first, ~75% with the trail first).
///
/// **`roads` is `Some` for a `Migrate` leg only** — the step itself, its heading arrow and the
/// corridor trace (`migratory_corridor_tiles`). A graze-wandering game group passes `None`: it mills
/// about its ground rather than walking a line, so it has no trail to follow.
#[allow(clippy::too_many_arguments)]
fn best_land_neighbor_toward(
    from: UVec2,
    target: UVec2,
    registry: &TileRegistry,
    tiles: &Query<&Tile>,
    graze: &GrazeRegistry,
    roads: Option<&crate::routes::RoadRegistry>,
    width: u32,
    height: u32,
    wrap: bool,
) -> Option<UVec2> {
    let cur_dist = hex_distance_wrapped(from, target, width, wrap);
    let rank =
        |tile: UVec2| roads.map_or(NO_TRAIL_PREFERENCE, |r| crate::routes::tile_rank(r, tile));
    // (pos, hex distance to target, graze capacity, road rank) — closest, then the best-worn road,
    // then richest. Replacing only on a strictly better step leaves direction order holding a tie.
    let mut best: Option<(UVec2, u32, f32, u32)> = None;
    for (np, cap) in acceptable_steps(from, registry, tiles, graze, width, height, wrap) {
        let d = hex_distance_wrapped(np, target, width, wrap);
        if d >= cur_dist {
            continue;
        }
        let road = rank(np);
        let better = match best {
            None => true,
            Some((_, best_dist, best_cap, best_road)) => {
                d < best_dist
                    || (d == best_dist && road > best_road)
                    || (d == best_dist && road == best_road && cap > best_cap)
            }
        };
        if better {
            best = Some((np, d, cap, road));
        }
    }
    best.map(|(pos, _, _, _)| pos)
}

/// **Every step ranks alike when no road registry is consulted** — the graze-wander step's reading,
/// so its tie-break is exactly the pasture-then-direction order it always had.
const NO_TRAIL_PREFERENCE: u32 = 0;

/// **The steps a herd may take at all** — the acceptance filter *every* movement primitive orders
/// within (Grazing 2b-i §4.1), so `roam` and `drift_to_owner` can never disagree about what ground is
/// crossable. A candidate must be a hex neighbour, **land**, and — when a graze layer is seeded —
/// **not barren** (no patch, or zero capacity: dead ground a grazer would starve on and must never
/// cross). Returned in hex-direction order, each paired with its tile's graze **capacity** — the
/// land's stable fertility, which is the preference the primitives order by (never the live biomass;
/// chasing *receding* grass is the deferred 2c dynamic).
///
/// With no seeded graze layer (the isolated fauna test harnesses / pre-graze worldgen) every land
/// neighbour is acceptable at capacity `0` — the pre-2b-i behaviour, unchanged.
fn acceptable_steps(
    from: UVec2,
    registry: &TileRegistry,
    tiles: &Query<&Tile>,
    graze: &GrazeRegistry,
    width: u32,
    height: u32,
    wrap: bool,
) -> Vec<(UVec2, f32)> {
    let graze_aware = !graze.is_empty();
    let mut steps = Vec::new();
    for dir in 0..HEX_DIRECTION_COUNT {
        let Some((nx, ny)) = hex_neighbor(from.x, from.y, dir, width, height, wrap) else {
            continue;
        };
        let np = UVec2::new(nx, ny);
        if !is_land_tile(np, registry, tiles) {
            continue;
        }
        let cap = tile_graze_capacity(graze, np);
        if graze_aware && cap <= NO_GRAZE_CAPACITY {
            continue;
        }
        steps.push((np, cap));
    }
    steps
}

/// **The shared prey-/owner-seeking primitive** (`relocate_toward_resource`) — one step toward the
/// **nearest** of `targets`. It is the mechanism the design calls the trophic transpose: `drift_to_owner`
/// hands it its owner's camps, `pursue` hands it the clearable prey tiles, and the body is identical.
/// Returns whether the herd moved — `false` = it is already as near as it can get (standing on a target,
/// or no acceptable step closes the distance), and the caller falls through to the herd's normal roam,
/// so a tamed herd grazes *around* its people (and a pack around its prey) rather than freezing on the
/// tile.
///
/// **It composes with the roam, it does not replace it.** The candidates are exactly
/// [`acceptable_steps`] — the roam's own land + barren-avoidance filter — and the roam's fertility
/// preference survives as the second sort key. What the primitive changes is only the herd's
/// *attractor*: the target set instead of its wild route anchor.
///
/// **The order is TOTAL and hasher-independent**: `(target distance ASC, graze capacity DESC, y ASC,
/// x ASC)`. The last two keys exist because the first two can genuinely tie (two neighbours the same
/// distance out on the same biome) and a tie broken by anything incidental is a flake waiting to
/// happen — the lesson of `GrazeRegistry::richest_patch`'s `HashMap`-order tie.
/// [`nearest_target_distance`] mins over the targets, so the target list's order cannot leak in either.
///
/// **There is no attractor-strength lever, deliberately** — this is a preference *ordering*, not a
/// weight: one step per turn toward the resource, and nothing to tune.
#[allow(clippy::too_many_arguments)]
fn relocate_toward_resource(
    herd: &mut Herd,
    targets: &[UVec2],
    registry: &TileRegistry,
    tiles: &Query<&Tile>,
    graze: &GrazeRegistry,
    width: u32,
    height: u32,
    wrap: bool,
    // Watched ground the step may not end inside, and where to note that it refused the best one.
    watch: Option<(&WatchedGround, &mut Option<BandId>)>,
) -> bool {
    let current = nearest_target_distance(herd.current_pos, targets, width, wrap);
    if current == 0 {
        // Standing on a target tile: nothing to close, so the normal roam takes the turn.
        return false;
    }
    let mut best: Option<(u32, f32, UVec2)> = None;
    // The best step ignoring the watched ground: when it differs from `best`, the ring refused it.
    let mut best_ignoring_watch: Option<(u32, f32, UVec2)> = None;
    for (np, cap) in acceptable_steps(
        herd.current_pos,
        registry,
        tiles,
        graze,
        width,
        height,
        wrap,
    ) {
        let d = nearest_target_distance(np, targets, width, wrap);
        // Only a step that genuinely closes the distance counts; anything else is roaming, and
        // roaming is the fall-through's job.
        if d >= current {
            continue;
        }
        let candidate = (d, cap, np);
        if best_ignoring_watch
            .is_none_or(|best| resource_step_order(candidate, best) == Ordering::Less)
        {
            best_ignoring_watch = Some(candidate);
        }
        if watch
            .as_ref()
            .is_some_and(|(ground, _)| ground.covering(np, width, wrap).is_some())
        {
            continue;
        }
        let better = best.is_none_or(|best| resource_step_order(candidate, best) == Ordering::Less);
        if better {
            best = Some(candidate);
        }
    }
    if let (Some((ground, changed_by)), Some((_, _, wanted))) = (watch, best_ignoring_watch) {
        if best.map(|(_, _, pos)| pos) != Some(wanted) {
            if let Some(ring) = ground.covering(wanted, width, wrap) {
                changed_by.get_or_insert(ring.band);
            }
        }
    }
    match best {
        Some((_, _, pos)) => {
            herd.current_pos = pos;
            true
        }
        None => false,
    }
}

/// No pack was kept off: the readout's zero.
pub const NO_PACKS_KEPT_OFF: u32 = 0;

/// **How many map steps a herd takes on a move turn** - the one seam for a pack's map pace. Every
/// species takes one today; a faster species changes this body and nothing that asks. The set-off walk
/// ([`march_on_camp`], which keeps the species' dwell cadence like roaming and pursuit) and the
/// drive-off ([`drive_pack_off`]) both ask it. Not the in-battle speed
/// (`movement::hexes_this_turn`).
pub fn map_steps_this_turn(_def: Option<&SpeciesDef>) -> u32 {
    MAP_STEPS_PER_MOVE_TURN
}

/// The map steps every species takes on a move turn today.
const MAP_STEPS_PER_MOVE_TURN: u32 = 1;

/// **Wait out the species' dwell** - a herd with `dwell_remaining > 0` spends the turn standing (the
/// counter ticks down) and returns `true`; the caller then does not move it. The one pace every
/// attractor step shares: roaming, pursuit and a set-off pack's walk.
fn wait_out_dwell(herd: &mut Herd) -> bool {
    if herd.dwell_remaining > 0 {
        herd.dwell_remaining -= 1;
        true
    } else {
        false
    }
}

/// **Restart the species' dwell after a move** (`dwell_turns`, falling back to one without a def).
fn restart_dwell(herd: &mut Herd, def: Option<&SpeciesDef>) {
    herd.dwell_remaining = def.map_or(1, |d| d.dwell_turns);
}

/// **A set-off pack walks to its target camp**: [`map_steps_this_turn`] steps toward `camp`, stopping on
/// its tile. It keeps the species' own dwell cadence - the same pace as roaming and pursuit, a wolf has
/// one speed: a turn with dwell left is spent standing, and a move restarts the dwell. It is exempt from
/// the watched ring, and the camp's own tile is always a legal step (the pack is coming to attack it,
/// whatever the tile grazes). Standing on the camp it stays.
///
/// Returns `true` when the pack is **stuck**: it is due to move, is not on the camp and no step toward the
/// camp exists (water or barren ground between), so the caller gives the raid up.
#[allow(clippy::too_many_arguments)]
fn march_on_camp(
    herd: &mut Herd,
    def: Option<&SpeciesDef>,
    camp: UVec2,
    registry: &TileRegistry,
    tiles: &Query<&Tile>,
    graze: &GrazeRegistry,
    width: u32,
    height: u32,
    wrap: bool,
) -> bool {
    herd.next_pos = None;
    if wait_out_dwell(herd) {
        return false;
    }
    let before = herd.current_pos;
    march_steps(herd, def, camp, registry, tiles, graze, width, height, wrap);
    if herd.current_pos != before {
        restart_dwell(herd, def);
        return false;
    }
    herd.current_pos != camp
}

/// The steps of one march turn, with no dwell bookkeeping.
#[allow(clippy::too_many_arguments)]
fn march_steps(
    herd: &mut Herd,
    def: Option<&SpeciesDef>,
    camp: UVec2,
    registry: &TileRegistry,
    tiles: &Query<&Tile>,
    graze: &GrazeRegistry,
    width: u32,
    height: u32,
    wrap: bool,
) {
    for _ in 0..map_steps_this_turn(def) {
        let current = hex_distance_wrapped(herd.current_pos, camp, width, wrap);
        if current == 0 {
            return;
        }
        let mut steps = acceptable_steps(
            herd.current_pos,
            registry,
            tiles,
            graze,
            width,
            height,
            wrap,
        );
        if current == 1
            && is_land_tile(camp, registry, tiles)
            && !steps.iter().any(|(pos, _)| *pos == camp)
        {
            steps.push((camp, tile_graze_capacity(graze, camp)));
        }
        let best = steps
            .into_iter()
            .map(|(pos, cap)| (hex_distance_wrapped(pos, camp, width, wrap), cap, pos))
            .filter(|(distance, _, _)| *distance < current)
            .min_by(|a, b| resource_step_order(*a, *b));
        match best {
            Some((_, _, pos)) => herd.current_pos = pos,
            None => return,
        }
    }
}

/// **A pack that ended a battle goes away**: it takes its ordinary map move
/// ([`map_steps_this_turn`] steps) away from `camp`, each [`step_out_of_watch`]'s step (the one the
/// watched ring pushes a wild carnivore by), stopping early when no step increases the distance. The
/// battle itself is the pack's pause, so this one move away is taken at once (any dwell left is cleared)
/// and the species' dwell is restarted after it, as a roam step restarts it; from then on the pack keeps
/// its ordinary dwell cadence like every other step.
#[allow(clippy::too_many_arguments)]
pub(crate) fn drive_pack_off(
    herd: &mut Herd,
    def: Option<&SpeciesDef>,
    band: BandId,
    camp: UVec2,
    registry: &TileRegistry,
    tiles: &Query<&Tile>,
    graze: &GrazeRegistry,
    width: u32,
    height: u32,
    wrap: bool,
) {
    let ring = WatchedRing {
        band,
        camp,
        radius: crate::visibility_systems::NO_WATCHED_RADIUS,
    };
    let mut changed_by: Option<BandId> = None;
    for _ in 0..map_steps_this_turn(def) {
        herd.dwell_remaining = 0;
        let before = herd.current_pos;
        step_out_of_watch(
            herd,
            def,
            &ring,
            registry,
            tiles,
            graze,
            width,
            height,
            wrap,
            &mut changed_by,
        );
        if herd.current_pos == before {
            break;
        }
    }
}

/// **One band's watched ring** (#875): the band, where it camps and how far it watches
/// ([`crate::visibility_systems::watched_radius`]).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct WatchedRing {
    band: BandId,
    camp: UVec2,
    radius: u32,
}

/// **Every ground a band's scouts watch this turn**, in `BandId` order. Wild carnivores keep off it:
/// a pack standing inside steps out on its move turns, and neither `pursue` nor the roam takes a step
/// that ends inside. Empty without scouts, so a world with none moves exactly as it did before.
#[derive(Debug, Default)]
struct WatchedGround {
    rings: Vec<WatchedRing>,
}

impl WatchedGround {
    /// The rings of `(band, camp, radius)`; a radius of [`crate::visibility_systems::NO_WATCHED_RADIUS`]
    /// is no ring.
    fn of(bands: impl Iterator<Item = (BandId, UVec2, u32)>) -> Self {
        let mut rings: Vec<WatchedRing> = bands
            .filter(|&(_, _, radius)| radius > crate::visibility_systems::NO_WATCHED_RADIUS)
            .map(|(band, camp, radius)| WatchedRing { band, camp, radius })
            .collect();
        rings.sort_by_key(|ring| ring.band);
        Self { rings }
    }

    /// The **nearest watching camp** whose ring covers `pos` (ties to the lower `BandId`).
    fn covering(&self, pos: UVec2, width: u32, wrap: bool) -> Option<&WatchedRing> {
        self.rings
            .iter()
            .filter_map(|ring| {
                let distance = hex_distance_wrapped(pos, ring.camp, width, wrap);
                (distance <= ring.radius).then_some((distance, ring))
            })
            .min_by_key(|(distance, ring)| (*distance, ring.band))
            .map(|(_, ring)| ring)
    }
}

/// **A pack inside a watched ring steps out of it** - on its move turns (the species' own
/// `dwell_turns` cadence still applies: no extra speed), the greedy one-hex step that increases its
/// distance from the watching camp, over the roam's own [`acceptable_steps`]. The order is total:
/// `(distance from camp DESC, graze capacity DESC, y ASC, x ASC)`, the style of
/// [`resource_step_order`]. If no step increases the distance it stays. Notes the ring's band in
/// `changed_by` when the pack moved.
#[allow(clippy::too_many_arguments)]
fn step_out_of_watch(
    herd: &mut Herd,
    def: Option<&SpeciesDef>,
    ring: &WatchedRing,
    registry: &TileRegistry,
    tiles: &Query<&Tile>,
    graze: &GrazeRegistry,
    width: u32,
    height: u32,
    wrap: bool,
    changed_by: &mut Option<BandId>,
) {
    herd.next_pos = None;
    if herd.dwell_remaining > 0 {
        herd.dwell_remaining -= 1;
        return;
    }
    let current = hex_distance_wrapped(herd.current_pos, ring.camp, width, wrap);
    let mut best: Option<(u32, f32, UVec2)> = None;
    for (np, cap) in acceptable_steps(
        herd.current_pos,
        registry,
        tiles,
        graze,
        width,
        height,
        wrap,
    ) {
        let distance = hex_distance_wrapped(np, ring.camp, width, wrap);
        if distance <= current {
            continue;
        }
        let better = best.is_none_or(|(best_distance, best_cap, best_pos)| {
            distance
                .cmp(&best_distance)
                .reverse()
                .then_with(|| best_cap.total_cmp(&cap))
                .then_with(|| np.y.cmp(&best_pos.y))
                .then_with(|| np.x.cmp(&best_pos.x))
                == Ordering::Less
        });
        if better {
            best = Some((distance, cap, np));
        }
    }
    if let Some((_, _, pos)) = best {
        herd.current_pos = pos;
        herd.dwell_remaining = def.map_or(1, |d| d.dwell_turns);
        changed_by.get_or_insert(ring.band);
    }
}

/// The attractor step's **total** candidate order: nearest the target, then the richer pasture, then a
/// deterministic `(y, x)` tie-break. Shared by drift and pursue. See [`relocate_toward_resource`] on
/// why the last key is not optional.
fn resource_step_order(a: (u32, f32, UVec2), b: (u32, f32, UVec2)) -> Ordering {
    a.0.cmp(&b.0)
        .then_with(|| b.1.total_cmp(&a.1))
        .then_with(|| a.2.y.cmp(&b.2.y))
        .then_with(|| a.2.x.cmp(&b.2.x))
}

/// Hex distance from `from` to the **nearest** of `targets` (wrap-aware). A `min` over the list, so the
/// list's order cannot change the answer — the primitive's determinism rests on this. An empty list
/// never reaches here (the caller filters it into a plain roam).
fn nearest_target_distance(from: UVec2, targets: &[UVec2], width: u32, wrap: bool) -> u32 {
    targets
        .iter()
        .map(|&target| hex_distance_wrapped(from, target, width, wrap))
        .min()
        .unwrap_or(u32::MAX)
}

/// The resident bands a herd's camp target is read from: the cohort (people, tile), the band id and
/// its labor rows (whether it keeps a herd).
type HerdCampBands<'w, 's> = Query<
    'w,
    's,
    (
        // Mutable for one write only: the band's `predators_kept_off` readout.
        &'static mut PopulationCohort,
        Option<&'static BandId>,
        Option<&'static LaborAllocation>,
    ),
    With<ResidentBand>,
>;

/// **Where a tamed herd's KEEPER stands** — herd id → owning faction → the camp tile of the band
/// that keeps it. Derived each turn from the bands' labor rows, never checkpointed.
pub type KeeperCamps = BTreeMap<String, BTreeMap<FactionId, UVec2>>;

/// **The keeping band of each herd, per faction.** A band keeps a herd when its `LaborAllocation`
/// holds a Hunt row on it with workers (a near crew and a far work party alike). Per `(herd,
/// faction)` the keeper is the band with the most workers on the herd, ties to the lower `BandId`.
/// Fed `(band, faction, camp tile, allocation)` for every resident band, in any order.
pub fn keeper_camp_tiles<'a>(
    bands: impl IntoIterator<Item = (BandId, FactionId, UVec2, &'a LaborAllocation)>,
) -> KeeperCamps {
    // Per (herd, faction): the best keeper so far as (workers, band, camp).
    let mut best: BTreeMap<String, BTreeMap<FactionId, (u32, BandId, UVec2)>> = BTreeMap::new();
    for (band, faction, camp, allocation) in bands {
        let mut on_herd: BTreeMap<&str, u32> = BTreeMap::new();
        for assignment in &allocation.assignments {
            if let LaborTarget::Hunt { fauna_id, .. } = &assignment.target {
                if assignment.workers > 0 {
                    *on_herd.entry(fauna_id.as_str()).or_default() += assignment.workers;
                }
            }
        }
        for (herd, workers) in on_herd {
            let slot = best
                .entry(herd.to_string())
                .or_default()
                .entry(faction)
                .or_insert((workers, band, camp));
            // More workers wins; equal workers go to the lower band id.
            if (workers, std::cmp::Reverse(band)) > (slot.0, std::cmp::Reverse(slot.1)) {
                *slot = (workers, band, camp);
            }
        }
    }
    best.into_iter()
        .map(|(herd, by_faction)| {
            let camps = by_faction
                .into_iter()
                .map(|(faction, (_, _, camp))| (faction, camp))
                .collect();
            (herd, camps)
        })
        .collect()
}

/// **THE CAMP A TAMED HERD DRIFTS TO — the one resolver.** The drift (`advance_herds`), the range
/// the pastoral `K` is struck over ([`herd_wander_points`]) and the snapshot's destination quote all
/// read their targets through this, so they cannot name different camps. `faction` is the people
/// whose camps count (the herd's owner; a herd being tamed passes the builder). With a keeping band
/// of that people (`keepers`) the target is that one camp; otherwise every camp of the people, from
/// which the drift and [`nearest_camp`] pick the nearest; with no people, none.
pub fn herd_camp_targets<'a>(
    herd: &Herd,
    faction: Option<FactionId>,
    owner_camps: &'a BTreeMap<FactionId, Vec<UVec2>>,
    keepers: &'a KeeperCamps,
) -> &'a [UVec2] {
    let Some(faction) = faction else {
        return &[];
    };
    if let Some(camp) = keepers
        .get(herd.id.as_str())
        .and_then(|by_faction| by_faction.get(&faction))
    {
        return std::slice::from_ref(camp);
    }
    owner_camps.get(&faction).map_or(&[][..], Vec::as_slice)
}

/// Every faction's **camps** — the tiles its resident bands stand on this turn, which is what a
/// `drift_to_owner` herd steers by. Keyed by faction for an O(1) lookup per herd; each faction's
/// Vec order is irrelevant by construction ([`nearest_target_distance`] mins over it).
fn owner_camp_tiles(
    bands: &HerdCampBands,
    tiles: &Query<&Tile>,
) -> BTreeMap<FactionId, Vec<UVec2>> {
    let mut camps: BTreeMap<FactionId, Vec<UVec2>> = BTreeMap::new();
    for (cohort, ..) in bands.iter() {
        if let Ok(tile) = tiles.get(cohort.current_tile) {
            camps.entry(cohort.faction).or_default().push(tile.position);
        }
    }
    camps
}

/// **The rung a herd stands on** — the animal ladder resolved for one herd: penned → `animal:pen`,
/// tamed → `animal:pastoral`, else `animal:wild`. THE seam between herd state and the ladder config:
/// a system asks for the rung and reads its declared primitives, instead of re-deriving behaviour
/// from `is_domesticated()` at the call site (which is how the ladder stops being data).
///
/// Two systems resolve a herd through it: `advance_herds` (which movement primitive to run) and the
/// Hunt arm of `advance_labor_allocation` (**which knowledge this herd's rung teaches** —
/// `RungDef::knowledge_earned`, slice 4). The plant twin is `forage::patch_rung_key`.
pub(crate) fn herd_rung<'a>(herd: &Herd, ladder: &'a LadderConfig) -> &'a RungDef {
    ladder.rung(herd_rung_key(herd))
}

/// **DOES THIS HERD EAT THE KEEPER BAND'S HAY?** — the one predicate the hay settlement and the
/// corral/tame arms share. A **penned** herd always does (it is confined and fed grass and hay). A
/// **tamed** (pastoral, unfenced) herd does when the asking faction owns it: it grazes its roam range
/// and the hay covers the gap, under the pen's own rule. A **wild** herd never does.
pub fn herd_eats_hay(herd: &Herd, faction: FactionId) -> bool {
    herd.is_corralled() || (herd.is_domesticated() && herd.owner == Some(faction))
}

/// **[`herd_rung`] without the ladder** — the same reading answered as the key, for the callers that
/// walk the ladder from it (`LadderConfig::above_id`) rather than read a record's dials. The plant twin is
/// `forage::patch_rung_key`, and it exists for the same reason: the "penned → pen, tamed → pastoral,
/// else wild" test has exactly one home.
///
/// **RETIRED beside it: `herd_head_count`** — `biomass / body_mass`, briefly the scale term the
/// animal rungs' upkeep was quoted against. **A per-HEAD rate is the measurement error
/// `animals_per_herder` exists to prevent**, one level up: it says *"one keeper per 100 fowl but one
/// per 2 boar"* and invents a 45-herder steppe megaherd that is a pure artifact of the unit. The
/// rungs quote per **keeper-load** instead ([`herd_keeper_loads`] — `head count /
/// animals_per_herder`), which folds the species' own ratio in before the ladder sees it, so one rate
/// covers a shepherd's 300 sheep and a cowherd's 80 cattle.
pub fn herd_rung_key(herd: &Herd) -> RungId {
    herd.standing().held
}

/// **The movement primitive a herd actually runs** — the herd's rung movement ([`herd_rung`]),
/// EXCEPT a **wild carnivore**, which [`RungMovement::Pursue`]s the nearest prey it can eat instead of
/// roaming toward grass. Resolved **diet-aware here**, not from a rung record, because the husbandry
/// rungs are diet-orthogonal: `animal:wild` is one rung shared by a deer and a wolf, so a carnivore's
/// food-seeking movement cannot be a rung-record field today. Only a *wild* carnivore pursues — a
/// future tamed wolf→dog would keep its rung's `drift_to_owner`; all shipped carnivores are
/// `wild`-ceiling, so this is always `Pursue` for them. An unresolved/`None` `def` is not a carnivore,
/// so it falls to its rung's movement.
fn movement_primitive(
    herd: &Herd,
    def: Option<&SpeciesDef>,
    ladder: &LadderConfig,
) -> RungMovement {
    // "Wild" = neither tamed nor penned — exactly `herd_rung`'s `animal:wild` branch.
    let is_wild = !herd.is_corralled() && !herd.is_domesticated();
    if is_wild && def.map(|d| d.diet) == Some(Diet::Carnivore) {
        return RungMovement::Pursue;
    }
    herd_rung(herd, ladder).behavior.movement
}

/// A tile's graze **capacity** (the land's stable fertility, not its live biomass) — `0` where no
/// patch exists (barren biome). 2b-i's movement keys off capacity, not the eaten-down live biomass,
/// on purpose: chasing *receding* grass (leaving a cluster because it was grazed out) is the emergent
/// 2c dynamic, deliberately deferred. Here herds only *avoid barren* and *prefer fertile* ground.
fn tile_graze_capacity(graze: &GrazeRegistry, tile: UVec2) -> f32 {
    graze
        .patch(tile)
        .map(|patch| patch.carrying_capacity)
        .unwrap_or(NO_GRAZE_CAPACITY)
}

/// Nudge the herd ≤1 hex within `loiter_radius` of `anchor` — **graze-aware** (Grazing 2b-i §4.1).
/// Candidates must be land, within the loiter radius, **and grazeable** (a positive-capacity patch);
/// the herd never wanders onto barren ground and, if hemmed in by it, stays put. The step is chosen
/// **weighted by graze capacity** (richer pasture more likely), folding graze into the *existing*
/// per-turn seeded `rng` (one draw — no second RNG), so it stays deterministic under rollback.
#[allow(clippy::too_many_arguments)]
fn wander_near_anchor(
    herd: &mut Herd,
    anchor: UVec2,
    loiter_radius: u32,
    registry: &TileRegistry,
    tiles: &Query<&Tile>,
    graze: &GrazeRegistry,
    rng: &mut SmallRng,
    width: u32,
    height: u32,
    wrap: bool,
) {
    // With no seeded graze layer (isolated test harnesses) fall back to plain land movement.
    let graze_aware = !graze.is_empty();
    // (tile, graze capacity) for each acceptable step inside the loiter radius.
    let mut options: Vec<(UVec2, f32)> = Vec::new();
    let mut total_capacity = 0.0;
    for (np, cap) in acceptable_steps(
        herd.current_pos,
        registry,
        tiles,
        graze,
        width,
        height,
        wrap,
    ) {
        if hex_distance_wrapped(np, anchor, width, wrap) > loiter_radius {
            continue;
        }
        options.push((np, cap));
        total_capacity += cap;
    }
    if options.is_empty() {
        return;
    }
    if !graze_aware {
        // Pre-2b-i behaviour: a uniform random land neighbour (same RNG draw as before).
        herd.current_pos = options[rng.gen_range(0..options.len())].0;
        return;
    }
    // Capacity-weighted pick over the one existing RNG draw (all-positive weights, so this always
    // lands on an option; the final fallback covers f32 rounding at the top of the range).
    let mut threshold = rng.gen::<f32>() * total_capacity;
    for (tile, cap) in &options {
        threshold -= cap;
        if threshold <= 0.0 {
            herd.current_pos = *tile;
            return;
        }
    }
    herd.current_pos = options[options.len() - 1].0;
}

/// Per-turn immigration: with probability `immigration.chance_per_turn`, respawn one
/// short-range game group up to the abundance cap so an overhunted map slowly
/// replenishes (early forager play stays game-rich). Samples up to
/// `immigration.max_attempts` random land tiles hosting game, respecting `min_spacing`
/// from existing groups. Runs in `TurnStage::Logistics` right after `advance_herds`.
// Bevy system signature: each param is a distinct resource/query the immigration roll
// needs (registry + telemetry/density outputs, config, tick+seed for the RNG, tiles);
// they can't be collapsed without a container resource that adds no clarity.
#[allow(clippy::too_many_arguments)]
pub fn repopulate_fauna(
    mut registry: ResMut<HerdRegistry>,
    mut telemetry: ResMut<HerdTelemetry>,
    mut density: ResMut<HerdDensityMap>,
    config: Res<SimulationConfig>,
    fauna_config: Res<FaunaConfigHandle>,
    tick: Res<SimulationTick>,
    world_seed: Option<Res<WorldGenSeed>>,
    tile_registry: Res<TileRegistry>,
    tiles: Query<&Tile>,
    ladder_config: Res<LadderConfigHandle>,
) {
    let fauna = fauna_config.get();
    let ladder = ladder_config.get();
    let root = RungStanding::unstarted_on(&ladder, ladder.branch_of_kind(SourceKind::Herd));
    let imm = &fauna.immigration;
    // `max_total_game` caps short-range game groups only (matching spawn's `placed`
    // counter); migratory `herd_*` are spawned separately and don't count against it.
    let game_count = registry
        .herds
        .iter()
        .filter(|herd| herd.id.starts_with(GAME_ID_PREFIX))
        .count();
    if imm.chance_per_turn <= 0.0 || game_count >= fauna.abundance.max_total_game {
        return;
    }

    let width = config.grid_size.x.max(4);
    let height = config.grid_size.y.max(4);
    let seed = world_seed.map(|s| s.0).unwrap_or(config.map_seed);
    let mut rng = SmallRng::seed_from_u64(seed ^ tick.0 ^ IMMIGRATION_SEED_SALT);

    // Roll the per-turn immigration chance.
    if rng.gen::<f32>() >= imm.chance_per_turn {
        return;
    }

    // Ids past the initial cap + tick keep immigrants from colliding with spawn ids
    // (only one group immigrates per turn, so `tick` disambiguates across turns).
    let idx = fauna.abundance.max_total_game as u32 + tick.0 as u32;
    let min_spacing = fauna.abundance.min_spacing;
    let existing: Vec<UVec2> = registry.herds.iter().map(|herd| herd.position()).collect();

    for _ in 0..imm.max_attempts {
        let pos = UVec2::new(rng.gen_range(0..width), rng.gen_range(0..height));
        let Some(module) = module_at(pos, &tile_registry, &tiles) else {
            continue;
        };
        let module_key = module.as_str();
        if fauna.abundance.probability_for(module_key) <= 0.0 {
            continue;
        }
        if existing
            .iter()
            .any(|p| chebyshev_distance(*p, pos) < min_spacing)
        {
            continue;
        }
        if let Some(herd) = spawn_game_group_at(
            pos,
            module_key,
            idx,
            &fauna,
            width,
            height,
            config.map_topology.wrap_horizontal,
            &tile_registry,
            &tiles,
            &mut rng,
            root,
        ) {
            info!(
                target: "shadow_scale::analytics",
                event = "immigration",
                herd = %herd.id,
                species = %herd.species,
                x = pos.x,
                y = pos.y,
                biomass = herd.biomass,
            );
            registry.herds.push(herd);
            telemetry.entries = registry.snapshot_entries(&ladder);
            density.rebuild(config.grid_size, &registry);
            return;
        }
    }
}

/// Per-turn husbandry (`TurnStage::Logistics`, after `advance_herds`): the pen **feed** check and the
/// shared **shed** mechanic for every managed (pastoral or penned) herd. Runs before the same turn's
/// `Tame` accrual in `advance_labor_allocation` (`Population`), the deliberate one-turn lag.
///
/// **NEGLECT SHEDS ANIMALS, IT DOES NOT UN-TAME THEM** (`docs/plan_fauna_neglect_escape.md`). This
/// pass **replaced both** the tameness-bleed (`decay_under_herded`) and the binary corral escape with
/// **one** mechanic: an under-contained managed herd sheds whole animals over its labor capacity into a
/// nearby **wild** herd of the same species ([`shed_uncontained_animals`] → [`place_shed_animals`]),
/// and [`Herd::ladder_position`] is **never** decayed by neglect (it is monotone-up, earned via
/// `Tame`, and no animal rung declares a `meter_decay`).
/// Total abandonment falls out as the `herded_fraction == 0` limit: the whole flock **bleeds out** to
/// the wild web over turns, and when the herd can no longer shed a whole animal the empty managed entity
/// is **despawned** (Phase 3; the pen, if any, is announced lost via [`announce_pen_lost`] first, §2.4).
/// The pen's **feed** (`starve_underfed_pen`) is orthogonal and unchanged (§2.5).
///
/// **PASSIVE-FREE PASTORAL IS RETIRED — this pass pays NOTHING** (slice 3b,
/// `docs/plan_intensification_ladder.md` §3: *every* rung is worker-driven). A tamed herd used to pay
/// its owner its pastoral MSY here with **no worker at all**, split across the owner's bands. It no
/// longer does: a pastoral herd yields **only** through a normal `Hunt` assignment, exactly like a
/// wild one. The taming payoff is **yield per worker**, delivered for free by the existing
/// [`herd_ecology`] seam — a tamed herd lives on the pastoral ecology (`r` = wild × `pastoral_gain`
/// 1.5), so the *same* hunters take ~1.5× the sustainable food from the same `K`. That is the "buy
/// freedom" thesis delivered granularly (surplus workers are freed for other tasks) instead of as a
/// binary "pastoral = zero workers", and it is what keeps the pen's **investment dip** a real cost:
/// with no passive rung there is no second payment for the same animals to stack on it, so the
/// `worked_this_turn` no-double-pay flag is gone with the payout it guarded.
///
/// **Corral (Rung 1c).** A **corralled** herd's keeper harvests the *pen's* MSY place-locally
/// (`advance_labor_allocation`); this pass runs its feed check and the shared shed. Logistics runs
/// before Population, so both flags were written **last** turn (the deliberate one-turn lag, mirroring
/// `ForagePatch::tended_this_turn`):
/// - **Under-contained → shed, ONCE THE GRACE IS SPENT** (§2.2). Too few keepers (or none) sheds
///   animals over the labor capacity into the wild web, per-rung rate (`pen_escape_fraction` <
///   `pastoral_escape_fraction` — the fence buys time). The pen is lost only on shed-to-zero, not on
///   the first untended turn.
///
///   **The shed no longer bites on the first under-herded turn.** [`Herd::neglect_turns`] counts
///   consecutive turns the herd's keepers failed to hold it, and animals leave only while that
///   exceeds the herd's rung's `upkeep.grace_turns` ([`RungDef::upkeep_grace_turns`] — `animal:pen`'s for a
///   penned herd, `animal:pastoral`'s otherwise). The plant twin is the same counter gating the feral
///   bleed in [`crate::forage::advance_cultivation`]: one trigger, two penalties.
///
///   **The under-herded NOTICE is deliberately not gated on the grace** — it fires on the turn the
///   herd genuinely becomes under-contained, which is precisely the window in which the player can
///   still send hands and lose nothing. Warning only once the animals are already leaving would spend
///   the grace on silence.
/// - **A keeper who cannot pay the feed → starvation** (unchanged, §2.5). An underfed pen
///   (`pen_fed_fraction < 1`) **shrinks** by `pen.starve_shrink_rate × (1 − fed) × biomass`, floored at
///   `pen.ecology.extinction_floor × K_pen`. It does **not** despawn and does **not** lose the pen: the
///   herd withers to a remnant and **recovers when fed again** — a recoverable famine (edge-gated feed
///   line on the first starving turn). Starving your animals to feed your people is a *decision*.
///
/// The animal mirror of `forage::advance_cultivation`'s feral pass.
#[allow(clippy::too_many_arguments)] // Bevy system parameters require explicit resource access
pub fn advance_husbandry(
    mut registry: ResMut<HerdRegistry>,
    config: Res<SimulationConfig>,
    fauna_config: Res<FaunaConfigHandle>,
    mut event_log: ResMut<CommandEventLog>,
    tick: Res<SimulationTick>,
    // The shed jitter draws from the world seed stream (deterministic under rollback), so this pass
    // now needs the seed + grid geometry + the tiles, exactly like `advance_herds`.
    world_seed: Option<Res<WorldGenSeed>>,
    tile_registry: Res<TileRegistry>,
    tiles: Query<&Tile>,
    // The neglect grace is a ladder dial (the rung's `build.grace_turns`), read here for the same
    // reason `advance_cultivation` reads it: the penalty differs per web, the trigger does not.
    ladder_config: Res<LadderConfigHandle>,
) {
    let fauna = fauna_config.get();
    let ladder = ladder_config.get();
    let root = RungStanding::unstarted_on(&ladder, ladder.branch_of_kind(SourceKind::Herd));
    let width = config.grid_size.x.max(1);
    let height = config.grid_size.y.max(1);
    let wrap = config.map_topology.wrap_horizontal;
    // Mirrors `advance_herds`' seeding: `map_seed ^ tick`, per-herd salted below.
    let base_seed = world_seed.map(|s| s.0).unwrap_or(config.map_seed) ^ tick.0;

    // **Phase 1 — shed.** While we hold `&mut` on each managed herd we reduce its biomass in place and
    // record where the escapees came from; we cannot mutate/add OTHER herds mid-iteration, so the
    // placement of that biomass into the wild web is a second pass (Phase 2) over the whole registry.
    let mut shed_events: Vec<ShedEvent> = Vec::new();
    // Herds that bled out entirely this turn (fully abandoned, shed below one animal) — despawned in
    // Phase 3, after placement, so the Phase-2 source indices stay valid.
    let mut despawn_ids: Vec<String> = Vec::new();
    for (source_index, herd) in registry.herds.iter_mut().enumerate() {
        // **Stabilize the herder requirement** (slice: herder hysteresis) — once per turn, before the
        // labor arm (Population, next stage) reads it via `herd_herders_needed`. A wild herd stays `0`;
        // a managed one moves up immediately but down only past a deadband, so a Sustain-hunted herd
        // breathing ±1 animal across an `animals_per_herder` multiple doesn't flicker the requirement
        // (and with it the `herded_fraction` / tameness). See `Herd::stabilize_herders_needed`.
        let animals_per_herder = fauna.animals_per_herder_for(&herd.species);
        // **The raw count is the LADDER's** (`raw_herders_needed` — the keeping rung's
        // `upkeep_crew_needed` at this herd's keeper load), passed in so the hysteresis stabilizes
        // one definition rather than keeping a second `ceil` of its own.
        let raw = raw_herders_needed(herd, &fauna, &ladder);
        herd.stabilize_herders_needed(
            raw,
            animals_per_herder,
            animals_per_herder * fauna.husbandry.herders_hysteresis_fraction,
        );
        // The `tamed_this_turn` flag is still cleared each turn so it can never go stale — but its one
        // consumer, the retired tameness decay, is GONE (`docs/plan_fauna_neglect_escape.md` §2.1):
        // the herd's ladder position is monotone-up now, never bled by neglect.
        herd.tamed_this_turn = false;
        // **And the turns estimate with it**, on the same one-turn cycle: a build the keeper walked
        // away from must stop publishing a finish date, and the labor arm re-stamps it this turn if a
        // crew is still on it (Logistics runs before Population).
        //
        // **Through [`Herd::clear_build_estimate`]**, the one definition of what that scratch is —
        // shared with the snapshot's foreign-builder redaction, so the two cannot come to hold
        // different ideas of which fields the labor arm stamps.
        herd.clear_build_estimate();
        // **HOW WELL THE HERD WAS KEPT LAST TURN** — the same Population→Logistics lag
        // `pen_fed_fraction` runs on. Everything downstream of the staffing is resolved into locals
        // **here, before the field is cleared**, so the whole turn judges one reading: what went
        // unmet, how many animals that leaves uncontained, and whether anybody was on it at all. A
        // herd nobody worked reads the `0` its keeper never wrote, which is exactly right.
        //
        // It is derived from the one stored fact rather than kept in a second field beside it
        // (`herd_herded_fraction` for the published ratio), so the number the wire showed and the
        // shed the sim applies can never describe different staffings.
        let supplied_last_turn = herd.upkeep_supplied;
        let shortfall_last_turn = herd_upkeep_shortfall(herd, &fauna, &ladder);
        let overage_last_turn = uncontained_overage(herd, &fauna, &ladder);
        // **HOW SHORT THE KEEPING FELL, CAPTURED BEFORE THE FIELDS THAT SAY SO ARE CLEARED.** The
        // neglect pressure below rides this, and `upkeep_supplied` / `upkeep_demanded` are both wiped
        // a few lines down — reading it after would score every turn as wholly unkept and the
        // pressure could never fall.
        // **The worst of the two currencies**, exactly as [`uncontained_overage`] takes it, so the
        // pressure and the shed it accelerates ride one reading.
        let shortfall_fraction_last_turn = crate::intensification::keeping_shortfall_fraction(
            herd_keeping_basis(herd, &fauna, &ladder),
            herd.upkeep_supplied,
            &herd_material_keeping_basis(herd, &fauna, &ladder),
            &herd.upkeep_materials_supplied,
        );
        // **And the field is cleared now**, on the one-turn cycle the plant twin runs: it describes
        // the keepers that held the herd, so a herd whose keepers have gone must stop reporting what
        // they paid. Clearing it is what re-arms the shed — next turn's shortfall is the whole demand
        // again unless somebody restates it. (`advance_herds`' `regrow_biomass` reads it earlier in
        // the same Logistics stage, so its abandonment gate still sees last turn's value.)
        herd.upkeep_supplied = NO_UPKEEP_DEMAND;
        herd.upkeep_hands = NO_HANDS;
        herd.upkeep_toe.clear();
        // …and the bill it was judged against, so "already stamped" always means *this* turn.
        herd.upkeep_demanded = None;
        // **The material half rides the same cycle**, and for the same reason: it is this turn's bill
        // and this turn's payment, so next turn's shortfall is the whole demand again unless a band
        // restates it.
        herd.upkeep_materials_demanded.clear();
        herd.upkeep_materials_supplied.clear();
        // **Only a MANAGED herd sheds / feeds.** A wild herd is nobody's to keep, so it is neither fed
        // nor loses animals to under-containment — it simply roams. (Same scope the
        // retired tameness decay used: `is_corralled() || owner.is_some()`, never `is_domesticated()`,
        // which is a `>= 1.0` threshold that would drop a herd out of the managed set the moment it
        // dipped.)
        if !(herd.is_corralled() || herd.owner.is_some()) {
            continue;
        }

        // **FEED (§2.5).** A penned herd whose keeper tended it last turn was — or was not — fed, off
        // its footprint's grass and its keeper's hay. This is orthogonal to *herding*: a pen can be
        // fully fed AND under-contained in the same turn (a keeper with the feed, but with too few
        // hands to hold the whole flock).
        // `starve_underfed_pen`, `herders_needed`, and the hysteresis are untouched by this arc.
        if herd.is_corralled() {
            if herd.corralled_tended_this_turn {
                herd.corralled_tended_this_turn = false;
                starve_underfed_pen(herd, &fauna, &mut event_log, tick.0);
            } else {
                // **No keeper → unfed** (§2.4). Stamping `NOT_FED` zeroes next turn's `regrow_biomass`,
                // which is what lets the shed actually drive an abandoned pen to zero: a fast breeder's
                // regrowth would otherwise cancel the ~10%/turn shed and the pen would leak strays
                // forever. Distinct from a keeper who cannot pay (that runs `starve_underfed_pen`,
                // unchanged) — nobody is bringing food at all.
                herd.pen_fed_fraction = PEN_NOT_FED;
            }
        }

        // **SHED (the arc, §2.2).** An under-contained managed herd sheds whole animals over its labor
        // capacity into the wild web — the one mechanic that replaced BOTH the tameness-bleed and the
        // binary corral escape. The jitter draws from a per-herd seeded RNG (`map_seed ^ tick ^ salt ^
        // fnv(id)`, the `advance_herds` recipe) so it is deterministic under rollback.
        let mut rng = {
            let mut hasher = FnvHasher::new();
            herd.id.hash(&mut hasher);
            SmallRng::seed_from_u64(base_seed ^ ESCAPE_SEED_SALT ^ hasher.finish())
        };
        //
        // **The overage is measured first and the shed is gated second**, because the two answer
        // different questions: *is this herd under-contained* (which drives the notice, and must be
        // true during the grace — that is when the player can still fix it) versus *do animals leave
        // this turn* (which the grace suppresses).
        let under_contained = herd_is_neglected(overage_last_turn);
        // **The neglect counter** — the animal twin of `ForagePatch::neglect_turns`. A herd whose
        // keepers can hold it is forgiven outright, so the grace measures *consecutive* neglect.
        if under_contained {
            herd.neglect_turns = herd.neglect_turns.saturating_add(1);
        } else {
            herd.neglect_turns = NEGLECT_NONE;
        }
        // **THE PRESSURE — a different quantity from the grace above, and the only one that decays.**
        // The grace is *forgiveness* and resets outright; this is the herd's **condition**, and it is
        // what the escape rate accelerates on. Keying the acceleration off the grace would let one
        // tended turn in every N erase it completely — measured, a herd survived indefinitely on one
        // tended turn in fourteen, at above its starting size.
        //
        // **It rises by the SHORTFALL FRACTION**, so half-staffed keeping frays it at half speed (the
        // *"I tend it, but not enough"* case), and **falls by the recovery rate** — slower than it
        // rose, which is the cost of neglect — on any turn the bill is met. It never resets on one
        // good turn.
        //
        // # ⛔ IT RISES ON THE SAME PREDICATE THE GRACE DOES, AND THAT IS WHAT BOUNDS IT
        //
        // It rose on `shortfall_fraction > 0` while the grace counted [`herd_is_neglected`], and the
        // two are not the same test: a **3-head herd kept at 90%** has an overage of `0.3` of an
        // animal, so the grace resets every turn and nothing ever sheds — while the pressure climbed
        // `+0.1` a turn, for ever, with nothing to spend it. It is the exponent in
        // `rate × (1 + escape_acceleration)^pressure`, so the turn that herd finally grew past the
        // one-animal gate the first shed fired at a rate clamped to the **whole flock**: a herd its
        // keeper had held at 90% for three hundred turns, and which had never once been
        // under-contained, lost everything in a single turn.
        //
        // Sharing the predicate is the whole fix, and no cap is wanted on top of it: while the herd
        // *is* neglected the counter climbs too, so the shed fires the moment the grace runs out and
        // spends the pressure it has accumulated. A herd cannot bank pressure it is not shedding
        // against.
        herd.neglect_pressure = if under_contained {
            herd.neglect_pressure + shortfall_fraction_last_turn
        } else {
            (herd.neglect_pressure - fauna.husbandry.neglect_recovery_rate.max(0.0))
                .max(NO_NEGLECT_PRESSURE)
        };
        // The rung whose keeping obligation this herd is under, through the one seam the wire's
        // countdown reads too ([`herd_keeping_rung`]).
        let grace = herd_keeping_rung(herd, &ladder)
            .map_or(NO_NEGLECT_GRACE, |rung| rung.upkeep_grace_turns());
        if u32::from(herd.neglect_turns) > grace {
            if let Some(overage) = overage_last_turn {
                if let Some(event) = shed_uncontained_animals(
                    herd,
                    source_index,
                    overage,
                    herd.neglect_pressure,
                    &fauna,
                    &mut rng,
                ) {
                    shed_events.push(event);
                }
            }
        }

        // **UNDER-HERDED EDGE NOTICE (slice 2, `docs/plan_fauna_neglect_escape.md` §4 item 1).** Fire a
        // command-feed line the turn a managed herd **becomes** under-contained — edge-gated on the
        // persisted `under_herded` bool so it fires **once** on the `false → true` transition, not every
        // turn it stays under-contained, and re-fires after a recovery + relapse. Cleared the turn the
        // herd is no longer shedding (fully staffed / within capacity). Distinct from the pen-*lost*
        // (`announce_pen_lost`) and pen-*starving* (`starve_underfed_pen`) edges — this is the
        // herder-shortfall edge, and it fires for pastoral herds too. The precedent is the pen-starving
        // edge gate (`Herd::pen_starving`); like it, this bool rewinds with a rollback rather than
        // re-firing the notice.
        if under_contained {
            if !herd.under_herded {
                herd.under_herded = true;
                if let Some(owner) = herd.owner {
                    let pos = herd.position();
                    event_log.push(CommandEventEntry::new(
                        tick.0,
                        CommandEventKind::HerdUnderHerded,
                        owner,
                        format!(
                            "The {} has too few herders — animals are drifting off",
                            herd.species
                        ),
                        Some(format!(
                            "status=under_herded short={:.2} needed={} herd={} x={} y={}",
                            shortfall_last_turn, herd.herders_needed, herd.id, pos.x, pos.y
                        )),
                    ));
                }
            }
        } else {
            herd.under_herded = false;
        }

        // **BLEED-OUT ON TOTAL ABANDONMENT (§2.4).** A herd with ZERO keepers last turn keeps
        // shedding — regrowth already suppressed
        // (`regrow_biomass`), and for a pen unfed above — until it can no longer shed a whole animal
        // (`biomass < body_mass`). At that point it has **bled out entirely** into the wild web, so the
        // managed entity is **despawned** (Phase 3, after placement), NOT left as an ownerless-but-tame
        // husk. Ownership and the pen/fence state are **never cleared at a floor**: clearing `owner`
        // would drop the herd out of the managed set (`is_corralled() || owner.is_some()`) and stop the
        // shed, stranding exactly the husk this eliminates — so it stays owned/corralled and bleeds all
        // the way down, then vanishes with its (now-empty) fence. Tameness is never reset — it leaves
        // with the animals (each shed batch becomes a wild herd at domestication 0). Distinct from FEED
        // starvation, which floors a *fed* pen and keeps it (`starve_underfed_pen`, §2.5): a starving
        // pen has a keeper (`herded_fraction > 0`), so it never reaches this branch — only animals
        // *leaving* empty a herd.
        // **"Zero keepers last turn"** is `upkeep_supplied == 0` — the same reading the retired
        // `herded_fraction == NOT_HERDED` was, off the one field that now carries it.
        let body_mass = herd.body_mass;
        if supplied_last_turn <= NO_UPKEEP_DEMAND && body_mass > 0.0 && herd.biomass < body_mass {
            if herd.is_corralled() {
                // The pen dies with the entity — no fence reset needed (it despawns too). Announce it so
                // pen destruction is never silent.
                announce_pen_lost(herd, &mut event_log, tick.0);
            }
            despawn_ids.push(herd.id.clone());
        }
    }

    // **Phase 2 — place the shed biomass into the WILD web (§2.3).** Merge over the tile + adjacent
    // ring into a same-species wild herd, else spawn a fresh wild herd on an adjacent land tile.
    place_shed_animals(
        &mut registry,
        &shed_events,
        &fauna,
        base_seed,
        tick.0,
        width,
        height,
        wrap,
        &tile_registry,
        &tiles,
        root,
    );

    // **Phase 3 — despawn the herds that bled out (§2.4).** Their biomass is already in the wild web
    // via the shed, so the empty managed entity is removed. After placement so the Phase-2 source
    // indices stayed valid.
    if !despawn_ids.is_empty() {
        registry
            .herds
            .retain(|herd| !despawn_ids.contains(&herd.id));
    }
}

/// The escapees recorded by [`shed_uncontained_animals`] during Phase 1 of `advance_husbandry`, placed
/// into the wild web in Phase 2 ([`place_shed_animals`]). Carries the source species' cached traits so
/// the wild herd it merges into / spawns is byte-identical to a naturally-spawned one of that species.
struct ShedEvent {
    species: String,
    size_class: SizeClass,
    /// The managed herd's own tile — the merge/spawn centres on it and its adjacent ring.
    from_pos: UVec2,
    escaped_biomass: f32,
    fodder_per_biomass: f32,
    regrowth_rate: f32,
    body_mass: f32,
    husbandry_ceiling: Option<RungId>,
    /// Index of the herd that shed, excluded from being its own merge target (a herd that shed to zero
    /// and had its owner cleared is now a sub-viability wild residual at `from_pos` — merging the
    /// escapees back into it would defeat the drift-out).
    source_index: usize,
}

/// **The shared "animals leave" mechanic** (`docs/plan_fauna_neglect_escape.md` §2.2/§3.2) — an
/// under-contained managed herd sheds whole animals over its labor capacity into the wild web. It
/// replaced BOTH `decay_under_herded` (the tameness-bleed) and the binary corral escape: neglect now
/// costs the **visible** axis (herd size), never the invisible one ([`Herd::ladder_position`], which
/// is monotone-up and never touched here).
///
/// **THE SHED IS THE SHORTFALL PENALTY, and it is continuous in it** (`docs/plan_standing_upkeep.md`
/// §2.4): the animals nobody has hands for are the ones that drift off, so half the keepers a herd
/// wants sheds at half rate. It no longer gates on `herded_fraction < FULLY_HERDED`, which was a
/// threshold answering *whether* a herd was under-contained rather than *by how much* — the same
/// step the plant web's binary `tended_this_turn` flag took.
///
/// The overage is [`uncontained_overage`] — the upkeep shortfall converted back into animals. A
/// **fraction of the OVERAGE** leaves, not of the total, so as the herd shrinks toward its capacity
/// fewer leave and it **stops exactly** at `overage < 1` — no overshoot below the real labor capacity,
/// and none to zero unless capacity is `0` (total abandonment). The count is in **whole animals**,
/// with a **min-1 floor** when the overage is `≥ 1` so a small overage clears instead of asymptoting
/// one or two over forever.
///
/// The rate is **per-rung**: `pen_escape_fraction` for a corralled herd (slower — the fence),
/// `pastoral_escape_fraction` otherwise, each `× (1 + jitter)` from the caller's seeded RNG. It reads
/// `is_corralled()` rather than the keeping rung, deliberately: a half-raised pen has no fence yet,
/// so it leaks at the open-range rate while it owes the pen rung's longer grace. Reduces this herd's
/// biomass and returns the placement event, or `None` when nothing leaves this turn.
fn shed_uncontained_animals(
    herd: &mut Herd,
    source_index: usize,
    overage_animals: f32,
    // **The herd's accumulated neglect pressure** ([`Herd::neglect_pressure`]) — its *condition*, not
    // a count of turns. The rate compounds on this, which is what makes an abandoned herd terminate
    // rather than settle, and what one tended turn cannot erase.
    pressure: f32,
    fauna: &FaunaConfig,
    rng: &mut SmallRng,
) -> Option<ShedEvent> {
    let body_mass = herd.body_mass;
    let husbandry = &fauna.husbandry;
    let rate = if herd.is_corralled() {
        husbandry.pen_escape_fraction
    } else {
        husbandry.pastoral_escape_fraction
    };
    // **⛔ THE RATE ACCELERATES, AND WITHOUT THAT THE HERD NEVER LEAVES.** A constant fraction of the
    // overage balances against the growth curve — measured, a wholly unkept pastoral aurochs herd
    // settled at **64% of `K`, still owned, for ever**. The design is that it terminates: *"if no
    // herders are present, eventually, the entire herd leaves and you are left with nothing. The
    // longer you don't tend it, the quicker the remaining herd leaves, meaning it isn't linear."*
    //
    // **Compounding rather than a linear ramp**, because the ruling is about the *rate*: the overage
    // this multiplies is itself shrinking with the herd, so a linear ramp leaves a shallow tail that
    // a fast breeder can still out-run. `(1 + accel)^turns` cannot be out-run by any `r`.
    //
    // **The fence still buys time** — a pen starts from its own slower `pen_escape_fraction` and
    // accelerates from there, so it arrives at nothing *later*, not never.
    let rate = rate * (1.0 + husbandry.escape_acceleration.max(0.0)).powf(pressure.max(0.0));
    let jitter_band = husbandry.escape_fraction_jitter;
    let jitter = if jitter_band > 0.0 {
        rng.gen_range(-jitter_band..=jitter_band)
    } else {
        0.0
    };
    // **Clamped at the whole herd**: you cannot shed a larger share than is standing there, and an
    // accelerating rate reaches `1.0` quickly by design.
    //
    // **It is belt-and-braces, not load-bearing** — `escaped_biomass` below already takes
    // `.min(herd.biomass)`, so removing this changes no observable number and no test fails. It is
    // kept because an unclamped *fraction* is a nonsense reading for anything that later reads the
    // rate, and because the downstream `min` is a clamp on the wrong quantity to rely on.
    let jittered = (rate * (1.0 + jitter)).clamp(0.0, WHOLE_HERD);
    // Whole animals, min-1 floor (the overage is `>= 1` here, so at least one head always clears).
    let leaving = (jittered * overage_animals).floor().max(MIN_ESCAPE_ANIMALS);
    let escaped_biomass = (leaving * body_mass).min(herd.biomass);
    if escaped_biomass <= 0.0 {
        return None;
    }
    herd.biomass = (herd.biomass - escaped_biomass).max(0.0);
    herd.refresh_ecology_phase(fauna);
    Some(ShedEvent {
        species: herd.species.clone(),
        size_class: herd.size_class,
        from_pos: herd.position(),
        escaped_biomass,
        fodder_per_biomass: herd.fodder_per_biomass,
        regrowth_rate: herd.regrowth_rate,
        body_mass,
        husbandry_ceiling: herd.husbandry_ceiling,
        source_index,
    })
}

/// **Which rung's keeping obligation this herd is under** — `animal:pen` for a penned herd,
/// `animal:pastoral` for any other managed one, `None` for a wild herd (nobody's to keep, so it never
/// sheds and has no grace to spend).
///
/// **Deliberately not [`herd_rung`]**, which answers which rung the herd has *completed*: a half-tamed
/// herd is already owned and already sheds, and reading `animal:wild` there — a rung with no build and
/// therefore no `grace_turns` — would hand the herd in the middle of a 25-turn investment the least
/// forgiveness on the whole ladder.
///
/// **One seam, two readers**, the twin of `forage::patch_unwinding_rung`: `advance_husbandry` gates
/// the shed on this rung's grace and the snapshot publishes *that* rung's countdown.
///
/// **IT IS THE RUNG THE POSITION IS UNWINDING**, the twin of `forage::patch_unwinding_rung`: the
/// **newest** rung carrying work — the pen while it has any, then the pastoral rung under it —
/// and `None` on a herd nobody has worked, which is nobody's to neglect.
///
/// It reads the standing rather than a pair of meters, so it cannot fall a turn behind the payment
/// side the way the retired hand-written progress copy did.
pub fn herd_keeping_rung<'a>(herd: &Herd, ladder: &'a LadderConfig) -> Option<&'a RungDef> {
    let standing = herd.standing();
    if herd.ladder_position() <= RUNG_UNSTARTED {
        return None;
    }
    // The rung being raised owns the risk while it carries work; otherwise the held rung does.
    let key = standing
        .raising
        .filter(|_| standing.credit > NO_RUNG_CREDIT_HELD);
    Some(ladder.rung(key.unwrap_or(standing.held)))
}

/// **THE WHOLE OF A RUNG** — the fraction [`Herd::rung_fraction`] reports for a rung the herd holds.
/// Named rather than a bare `1.0` because it is a *completeness*, not a multiplier.
const WHOLE_RUNG: f32 = 1.0;

/// **A RUNG BEING RAISED THAT CARRIES NOTHING YET** — the credit below which the *held* rung is the
/// one at risk. Named rather than a bare `0.0` because an `on_completion` rung reads exactly this
/// while its meter fills, which is what keeps a herd fencing its range on the **pastoral** grace.
const NO_RUNG_CREDIT_HELD: f32 = 0.0;

/// **WHICH RUNG THIS HERD IS BUILDING** — the animal twin of `forage::patch_build_verb`, with the
/// same rule: the player declares for a meter at zero, and a meter carrying progress declares for
/// itself.
///
/// # BOTH ANIMAL METERS ARE MONOTONE, AND THAT READS CORRECTLY
///
/// [`Herd::ladder_position`] is monotone-up on both animal rungs (the neglect-escape arc retired the
/// taming bleed, and no animal rung declares a `meter_decay`), so a rung derived as *building* stays
/// that way **until it completes** — a half-tamed herd is permanently building. That is the honest reading rather than a
/// loop: it means the `Tame` is still in flight, which it is, and the herd accrues the moment
/// builders are staffed. Nothing re-declares anything, because nothing is written.
///
/// The consequence the plant web has — a completed rung eroding back into the building state — is
/// therefore unreachable here, which is why no animal rung declares a `meter_decay`.
pub fn herd_build_rung(
    herd: &Herd,
    ladder: &LadderConfig,
    declared: Option<RungId>,
) -> Option<RungId> {
    // **The rung the position is actually raising declares for itself**, which is the one-position
    // form of the retired newest-meter-first walk: a pen with work on it governs, so a `Tame`
    // declared on a herd already fencing is dead rather than stalled.
    //
    // # ⛔ IT IS THE WORK BANKED, NOT THE CREDIT - an `on_completion` rung has none
    //
    // The pen arm asked `standing.credit > 0`, and `animal:pen` is `partial_credit: on_completion`,
    // which `RungStanding::at` pins to `NO_RUNG_CREDIT` at **every** position short of full. So the
    // arm could never fire: a herd with real work banked on its fence and no live declaration (what
    // `banking.declared_on` answers once the declared build is gone) fell through and derived **no
    // verb**, where the retired two-meter walk answered `Corral`. `RungStanding::banked` is what a
    // meter carries rather than what it is worth, so it is positive from the first work banked on
    // either rung - which is also why one arm now serves both.
    let standing = herd.standing();
    if standing.banked > NO_RUNG_WORK_BANKED {
        if let Some(raising) = standing
            .raising
            .filter(|rung| ladder.rung(*rung).verb.is_some())
        {
            return Some(raising);
        }
    }
    // Nothing is part-way up a rung here, so a declaration is the player starting one: a rung of
    // this herd's ladder it does not already hold.
    declared.filter(|rung| {
        rung.branch == standing.held.branch && !ladder.at_or_above(standing.held, *rung)
    })
}

/// **THE VERB OF THE RUNG BEING RAISED** - [`herd_build_rung`] spelled as the verb the rung declares.
pub fn herd_build_verb(
    herd: &Herd,
    ladder: &LadderConfig,
    declared: Option<RungId>,
) -> Option<crate::components::VerbId> {
    herd_build_rung(herd, ladder, declared).and_then(|rung| ladder.rung(rung).verb_id())
}

/// **IS THE RUNG THIS DECLARED BUILD DECLARED ALREADY STANDING?** - the animal twin of
/// `forage::patch_rung_already_built`, and the test that retires a **dead** entry
/// (`docs/plan_standing_upkeep.md` §2.5).
///
/// It is the standing's own verdict - `held` at or above the declared rung - because
/// [`herd_build_rung`] asks the same thing and the two must never disagree about whether there is
/// work left. A rung the other web owns is never already built here (`at_or_above` is `false`
/// across branches).
pub fn herd_rung_already_built(herd: &Herd, ladder: &LadderConfig, declared: RungId) -> bool {
    ladder.at_or_above(herd.standing().held, declared)
}

/// **CANCEL EVERY RING NAMED BY AN ENTRY THAT JUST STOPPED BEING DECLARED.**
///
/// `extend_pen` sets `Herd::pen_extending` **before** it queues, and only completion cleared it — so
/// an entry dropped mid-ring left the flag set with nothing left to fund the ring, and
/// [`Herd::begin_pen_extension`] refuses while it is set. That is a **permanent** dead end on that
/// pen, one `✕` click away.
///
/// Handed the entries a drop produced (`LaborAllocation::prune_builds` returns them; the two
/// command seams below read theirs before dropping), so every exit passes through one rule rather
/// than each remembering it.
pub fn cancel_dropped_rings(
    herds: &mut HerdRegistry,
    dropped: &[crate::components::BuildDeclaration],
) {
    for entry in dropped {
        let crate::components::BuildSource::Herd(id) = &entry.source else {
            continue;
        };
        let Some(herd) = herds.herds.iter_mut().find(|herd| &herd.id == id) else {
            continue;
        };
        match entry.declared {
            crate::components::BuildJob::ExtendPen => herd.cancel_pen_extension(),
            // **A withdrawn output commitment is cancelled, not paused** — the ring's own rule, and
            // it belongs here for the ring's reason: both kinds set their in-flight state on the
            // *herd* before queueing, so an entry going away has to take that state with it or the
            // herd would sit "recommitting" for ever with nothing funding it. The live fraction is
            // untouched; only the order is dropped.
            crate::components::BuildJob::SetHerdOutput(_) => herd.cancel_output_recommit(),
            // **A Corral leaving the queue takes its chosen site with it**; a re-queue picks afresh.
            crate::components::BuildJob::Climb(_) => herd.pen_site = None,
        }
    }
}

/// **CANCEL THE IN-FLIGHT STATE OF A HERD JOB A NEW DECLARATION JUST REPLACED.**
///
/// A second verb on a source replaces the declaration in place
/// (`LaborAllocation::declare_build_replacing` returns the displaced entry), which takes the funding
/// from the old job exactly as a drop does, so the old job's herd state is cancelled by the same rule
/// ([`cancel_dropped_rings`]). **Only the old kind's state is cleared**: a job restated as the same
/// kind (`ExtendPen` again, one rung's `Climb` for another) cancels nothing, and the new job's own
/// state, set on the herd before it was queued, is never touched.
pub fn cancel_replaced_job(
    herds: &mut HerdRegistry,
    replaced: Option<crate::components::BuildDeclaration>,
    new: crate::components::BuildJob,
) {
    let Some(entry) = replaced else {
        return;
    };
    if std::mem::discriminant(&entry.declared) == std::mem::discriminant(&new) {
        return;
    }
    cancel_dropped_rings(herds, &[entry]);
}

/// **WITHDRAW A DECLARATION, AND STOP THE RING IT WAS FUNDING** — the `unqueue` command's whole
/// effect on one band. Returns whether an entry was there.
///
/// A `World`-level seam rather than a method on [`crate::components::LaborAllocation`] because the
/// ring lives on the **herd**, and an allocation holds no registry. It is what `handle_unqueue`
/// calls, so the command and the guard cannot come apart.
pub fn unqueue_build_and_cancel_ring(
    world: &mut World,
    band: Entity,
    source: &crate::components::BuildSource,
) -> bool {
    let Some(mut allocation) = world.get_mut::<crate::components::LaborAllocation>(band) else {
        return false;
    };
    let entry = allocation.build_declaration(source).cloned();
    if !allocation.stop_build(source) {
        return false;
    }
    cancel_dropped_rings(&mut world.resource_mut::<HerdRegistry>(), entry.as_slice());
    true
}

/// **PUT A HOLDING DOWN, AND STOP THE RING IT WAS FUNDING** — the `abandon` command's whole effect on
/// one band, and [`unqueue_build_and_cancel_ring`]'s twin. Returns whether the band held the source.
///
/// The row's entry goes with it (`LaborAllocation::drop_source_row` prunes on the same edge), so the
/// ring is read off the queue **before** the drop.
pub fn drop_holding_and_cancel_ring(
    world: &mut World,
    band: Entity,
    target: &crate::components::LaborTarget,
) -> bool {
    drop_holding_and_cancel_ring_losing(world, band, target, false)
}

/// [`drop_holding_and_cancel_ring`], optionally **losing the load lying at the source**
/// (`lose_load`): a crew scattered by soldiers (`docs/plan_warn_off.md` §3) walks home with its
/// hands, but what it had gathered and not yet carried stays and is lost. Packs already on the road
/// keep theirs.
pub fn drop_holding_and_cancel_ring_losing(
    world: &mut World,
    band: Entity,
    target: &crate::components::LaborTarget,
    lose_load: bool,
) -> bool {
    let Some(mut allocation) = world.get_mut::<crate::components::LaborAllocation>(band) else {
        return false;
    };
    let entry = crate::components::BuildSource::of(target)
        .and_then(|source| allocation.build_declaration(&source).cloned());
    let Some(mut row) = allocation.drop_source_row(target) else {
        return false;
    };
    if lose_load {
        if let Some(party) = row.party.as_mut() {
            party.load.clear();
        }
    }
    // **The holding's work party is stood down to walk home** — see `drop_source_row`.
    crate::systems::bring_the_dropped_party_home(world, band, &row);
    cancel_dropped_rings(&mut world.resource_mut::<HerdRegistry>(), entry.as_slice());
    true
}

// **RETIRED: `herd_is_maintaining`** — the animal twin of the retired `forage::patch_is_maintaining`,
// and retired for the same reason (`docs/plan_standing_upkeep.md` §4.6a). The meter's **fullness**
// decided who supplied the maintenance rate; nothing about how full a meter is decides who pays. The
// herd's own crew owes the rate for every meter carrying work, at any fullness, and a build
// crew supplies nothing toward it.

/// **WHAT HAS BEEN SUNK INTO THE METER AT RISK** — the animal twin of `forage::patch_at_risk_cost`,
/// and the ordering key of [`crate::intensification::UpkeepFundMode::Priority`]: a band short of
/// keepers holds its pen before its unfenced flock.
pub fn herd_at_risk_cost(herd: &Herd) -> f32 {
    herd.ladder_position()
}

/// **THE WORK THE AT-RISK METER WAS OWED THIS TURN, AND THE KEEPING POOL OWES ALL OF IT** — the
/// animal twin of `forage::patch_upkeep_supply` (`docs/plan_standing_upkeep.md` §2.4/§4.6a).
///
/// **A meter carrying work is billed to the herd's own crew at any fullness** — from the
/// first work banked until the last — and a build crew supplies nothing toward it. A `Tame` in
/// flight owes what a tamed herd owes, to the same hands.
///
/// `keeping_share` is this herd's slice of that pool; [`NO_UPKEEP_DEMAND`] where there is no meter
/// to hold and none being started.
pub fn herd_upkeep_supply(
    herd: &Herd,
    ladder: &LadderConfig,
    improvement: Option<crate::components::VerbId>,
    keeping_share: f32,
) -> f32 {
    if herd_claims_keeping(herd, ladder, improvement) {
        keeping_share
    } else {
        NO_UPKEEP_DEMAND
    }
}

/// **DOES THIS HERD DRAW ON THE BAND'S KEEPING POOL AT ALL?** — the animal twin of
/// `forage::patch_claims_keeping`: there is work on the ladder to hold, **or** a verb in flight that
/// is about to bank some.
///
/// # ⛔ THE VERB TERM IS THE ONE-TURN CARRY, AND IT IS ALL THAT SURVIVES OF `herd_keeping_meter`
///
/// `site_keeping_claims` runs **before** the turn's build accrual and the capture reads the herd
/// **after** it. On the turn a Tame banks its first work, a claim resolved on the position alone
/// reads zero, the share comes back zero, and the capture then publishes `supplied 0` against a live
/// demand on a **staffed** keeping. That is the defect the retired meter's `by_verb` term
/// was added for, and it survives here in the only form the interpolated demand still needs.
///
/// **Exhaustive on the verb, on purpose** — a new animal verb falling through to `false` would leave
/// its first turn unclaimed, which is precisely that bug.
pub fn herd_claims_keeping(
    herd: &Herd,
    ladder: &LadderConfig,
    improvement: Option<crate::components::VerbId>,
) -> bool {
    let by_position = herd.ladder_position() > RUNG_UNSTARTED;
    // A verb another branch owns can never be in flight on a herd: the verb's branch declares the
    // source kind it applies to.
    let by_verb =
        improvement.is_some_and(|verb| ladder.verb_source_kind(verb) == Some(SourceKind::Herd));
    by_position || by_verb
}

// **RETIRED: `herd_keeping_meter`** — *"which of the two meters this turn's keeping answers for"*,
// and the animal twin of the plant web's `patch_keeping_meter`, retired for the same reason
// (`docs/plan_standing_upkeep.md` §2.8/§4.10). It existed because the demand **stepped**: a herd was
// billed the whole pastoral rate the instant `accrue_domestication` recorded an owner, so the claim
// side and the payment side — split across the Population→Logistics carry — had to agree which side
// of that step they were on, and a verb term was the only thing that could tell them.
//
// **The demand interpolates now, so there is no step to straddle.** Its two remaining jobs split
// exactly as the plant web's did: *how much* is `herd_upkeep_demand`, which reads the standing and
// needs no verb, and *does this claim at all* is `herd_claims_keeping`, which keeps the verb term for
// the one-turn carry.
//
// **The pen's step did not need it either.** `animal:pen` is `partial_credit: on_completion`, so
// `RungStanding::credit` is already `0` for a pen in flight — a herd fencing its range interpolates
// between wild and *pastoral* and reaches the pen's rate only when the fence closes. That is the
// same "half a fence is not half a pen" rule the meter's old comment stated, now enforced by the
// standing rather than by a branch.

/// **WHAT THIS HERD'S AT-RISK METER WILL LOSE ON THE NEXT DECAY PASS**, in work units — the plant twin's
/// shape (`forage::patch_meter_rot`), through the same [`RungDef::meter_rot`] seam.
///
/// **IT IS ALWAYS `0` ON THE SHIPPED LADDER, AND THAT IS NOT AN OMISSION.** Neither animal rung
/// declares a `meter_decay`: an under-kept flock **sheds animals** at `fauna_config`'s own escape
/// fractions, which are already the rate, so a second one on the rung would be two numbers for one
/// mechanic. Nothing eats an animal build — a `Tame` or `Corral` with any crew on it publishes a real
/// finish date however short its keeping is, and the price of that shortfall is paid in animals
/// rather than in meter. The seam exists so the countdown and the wire read one number on both webs;
/// do not "fix" the missing red.
pub fn herd_meter_rot(herd: &Herd, fauna: &FaunaConfig, ladder: &LadderConfig) -> f32 {
    herd_keeping_rung(herd, ladder).map_or(NO_UPKEEP_DECAY, |rung| {
        rung.meter_rot(
            herd_work_keeper_load(herd, fauna, ladder),
            herd.upkeep_supplied,
            herd.neglect_turns,
        )
    })
}

/// **WHAT IT COSTS TO HOLD THIS HERD THIS TURN**, in work units — **interpolated on the herd's own
/// standing** at this herd's keeper load, and [`NO_UPKEEP_DEMAND`] on a wild herd, which is nobody's
/// to keep.
///
/// **THE one definition**, reached by the shed, the labor arm's stamp and the snapshot alike.
///
/// # ⛔ IT USED TO CHARGE 100% OF THE COST FROM DAY ONE FOR 0% OF THE BENEFIT
///
/// `Herd::accrue_domestication` sets `owner` on its **first** call, and the retired
/// `herd_keeping_meter` read *"owned ⇒ pastoral"* — so from the first turn of a 50-unit Tame the herd
/// owed the **whole** pastoral rate and went on owing exactly that until the meter filled, while
/// every payout waited for `is_domesticated()`. That is §2.8's asymmetry inverted: the cost arrives
/// whole and the benefit arrives last. Both now ride [`interpolate`] over the same standing, so a
/// herd 10% into a Tame owes 10% of the rate and breeds 10% of the way to pastoral.
///
/// **AND THE VERB TERM IS GONE WITH THE STEP.** It existed because the claim side
/// (`site_keeping_claims`, before the accrual) and the payment side (the capture, after it) had to
/// agree which meter they meant across a **discontinuity** — a herd that was wild when the shares
/// were split and owned when the bill was read. There is no step left to straddle: the demand is a
/// continuous function of the position, and at a position of zero it is `NO_UPKEEP_DEMAND` on both
/// sides of the accrual. This is the same deletion `forage::patch_upkeep_demand` made when the plant
/// demand began interpolating. What the verb still decides — *does this source claim a share at all
/// before it has banked anything* — is [`herd_claims_keeping`].
pub fn herd_upkeep_demand(herd: &Herd, fauna: &FaunaConfig, ladder: &LadderConfig) -> f32 {
    let load = herd_work_keeper_load(herd, fauna, ladder);
    interpolate_built(&herd.standing(), |mark| {
        ladder.rung(mark.id).upkeep_demand(load)
    })
}

/// **WHAT WENT UNMET THIS TURN**, in work units — [`herd_upkeep_demand`] less what the meter's own
/// crew supplied, floored at zero.
///
/// **Derived, never stored**, for the reason the plant twin is: the labor arm only visits herds some
/// band is assigned to, so a stored shortfall would read a tidy `0` on exactly the abandoned herds
/// that are shedding.
pub fn herd_upkeep_shortfall(herd: &Herd, fauna: &FaunaConfig, ladder: &LadderConfig) -> f32 {
    crate::intensification::upkeep_shortfall(
        herd_keeping_basis(herd, fauna, ladder),
        herd.upkeep_supplied,
    )
}

/// **THE BILL THE KEEPING IS JUDGED AGAINST** — [`Herd::upkeep_demanded`] where a band answered for
/// this herd, and the live [`herd_upkeep_demand`] where none did. The animal twin of
/// `forage::patch_keeping_basis`.
///
/// **One function, three readers** — the shed, the published shortfall and the published demand — so
/// what the sim sheds against, what the wire bills and what the player sees cannot be three numbers.
/// The `None` arm is what keeps an **abandoned** herd honest: nobody was handed a bill, so the whole
/// of the live one went unmet.
pub fn herd_keeping_basis(herd: &Herd, fauna: &FaunaConfig, ladder: &LadderConfig) -> f32 {
    herd.upkeep_demanded
        .unwrap_or_else(|| herd_upkeep_demand(herd, fauna, ladder))
}

/// **WHAT HOLDING THIS HERD SWALLOWS OF ONE MATERIAL, PER TURN** — the material twin of
/// [`herd_upkeep_demand`], interpolated over the same [`RungStanding`] and scaled by the same
/// keeper-load, because the rung reads one `scaled_by` for both currencies
/// (`docs/plan_standing_upkeep.md` §2.7). **A pen holding twice the herd mends twice the fence**,
/// exactly as it takes twice the hands.
///
/// [`NO_UPKEEP_DEMAND`] for a rung that names no material — which is `animal:pastoral` and both
/// `wild` rungs. `animal:pen` is the shipped ladder's only declarer, and its material is `hurdles`.
pub fn herd_upkeep_material_demand(
    herd: &Herd,
    fauna: &FaunaConfig,
    ladder: &LadderConfig,
    material: &str,
) -> f32 {
    let load = herd_keeper_load(herd, fauna);
    interpolate_built(&herd.standing(), |mark| {
        ladder.rung(mark.id).upkeep_material_demand(material, load)
    })
}

/// **EVERY MATERIAL THIS HERD'S KEEPING WILL BE BILLED FOR THIS TURN**, with the interpolated
/// per-turn amount — the settlement's claim list, and the map the labor pass stamps onto
/// [`Herd::upkeep_materials_demanded`]. The animal twin of `forage::patch_upkeep_material_demands`,
/// walking both standing endpoints for that function's stated reason.
pub fn herd_upkeep_material_demands(
    herd: &Herd,
    fauna: &FaunaConfig,
    ladder: &LadderConfig,
) -> BTreeMap<String, f32> {
    let standing = herd.standing();
    let mut demands = BTreeMap::new();
    for id in crate::intensification::standing_material_ids(&standing, ladder) {
        let amount = herd_upkeep_material_demand(herd, fauna, ladder, &id);
        if amount > NO_UPKEEP_DEMAND {
            demands.insert(id, amount);
        }
    }
    demands
}

/// **THE MATERIAL BILL THE KEEPING IS JUDGED AGAINST** — the stamped
/// [`Herd::upkeep_materials_demanded`] where a band answered for this herd, and the live
/// [`herd_upkeep_material_demands`] where none did. [`herd_keeping_basis`]' own rule in the second
/// currency, and for its reason.
pub fn herd_material_keeping_basis<'a>(
    herd: &'a Herd,
    fauna: &FaunaConfig,
    ladder: &LadderConfig,
) -> std::borrow::Cow<'a, BTreeMap<String, f32>> {
    if herd.upkeep_demanded.is_some() {
        std::borrow::Cow::Borrowed(&herd.upkeep_materials_demanded)
    } else {
        std::borrow::Cow::Owned(herd_upkeep_material_demands(herd, fauna, ladder))
    }
}

/// **HANDS TO MEET THIS HERD'S KEEPING BILL** — `ceil` of [`herd_keeping_basis`], and the animal twin
/// of [`crate::forage::patch_upkeep_workers_needed`], seam for seam.
///
/// # ⛔ IT IS NOT [`herd_herders_needed`], AND THE TWO ANSWER DIFFERENT QUESTIONS
///
/// This one asks *"how many hands does the bill this herd was handed take?"* — so it **moves with the
/// herd's ladder position**, because the bill does ([`herd_upkeep_demand`] interpolates on the
/// standing). [`herd_herders_needed`] asks *"how many keepers does a flock of this species and this
/// size want?"* — the head-count requirement at the rung's own rate, which is position-**independent**
/// by construction and is what the hysteresis stabilizes and what a pre-commit quote
/// ([`would_be_herders_needed`]) has to state before any position exists.
///
/// **Publishing the second one as the first is what this exists to stop.** The wire states the
/// identity `upkeepWorkersNeeded == ceil(upkeepDemand / PER_WORKER_OUTPUT)` and tells the client to do
/// no arithmetic of its own; `herd_herders_needed` reads the rung's **bare** rate, so a herd a tenth of
/// the way up a Tame was billed `0.185` work and told to staff **two** keepers — the card asking for a
/// crew twice the size of the bill for the whole middle of a Tame, and the player staffing it, because
/// the panel said so. The two agree again at the top of the rung, where the interpolation reaches the
/// rate; they diverge everywhere below it.
///
/// The `ceil` rounds **up**, so any live bill at all asks for at least one keeper: you cannot send a
/// fiftieth of a person. [`NO_CREW_ON_THIS_ACTIVITY`] on a herd that owes nothing — wild, or standing
/// on a rung that declares no upkeep.
pub fn herd_upkeep_workers_needed(herd: &Herd, fauna: &FaunaConfig, ladder: &LadderConfig) -> u32 {
    let demand = herd_keeping_basis(herd, fauna, ladder);
    if demand <= NO_UPKEEP_DEMAND {
        return NO_CREW_ON_THIS_ACTIVITY;
    }
    (demand / crate::intensification::PER_WORKER_OUTPUT).ceil() as u32
}

/// **HOW WELL THIS HERD IS KEPT** — `min(1, supplied / demand)`, the ratio the wire publishes and the
/// regrowth's abandonment gate used to read off a stored field.
///
/// Derived from the one stored fact ([`Herd::upkeep_supplied`]) rather than written beside it, so the
/// published ratio and the shed can never disagree about the same turn's staffing. A herd that owes
/// nothing — wild, or empty — is trivially [`FULLY_HERDED`].
pub fn herd_herded_fraction(herd: &Herd, fauna: &FaunaConfig, ladder: &LadderConfig) -> f32 {
    let demand = herd_keeping_basis(herd, fauna, ladder);
    if demand <= NO_UPKEEP_DEMAND {
        return FULLY_HERDED;
    }
    (herd.upkeep_supplied / demand).clamp(NOT_HERDED, FULLY_HERDED)
}

/// **Turns of neglect this herd can still absorb before its keepers start losing animals** — the wire's
/// countdown, resolved through [`herd_keeping_rung`] so it always describes the rung
/// [`advance_husbandry`] actually gates the shed on. `None` = a wild herd, with nothing at risk.
///
/// It reads the **upkeep's** grace ([`RungDef::upkeep_grace_turns`]), not the build's, exactly as
/// [`crate::forage::patch_neglect_grace_remaining`] does: on both webs the neglect trigger is an unmet
/// standing demand rather than an un-worked build, so every buildable rung declares
/// `build.grace_turns: null` and the live number lives in its `upkeep` block. Reading the build's
/// gave [`crate::intensification::NO_NEGLECT_GRACE`] for every herd, so a **fully kept** herd
/// published *"sheds in 1 turn"* forever while [`advance_husbandry`] gated the shed on a grace of 2.
pub fn herd_neglect_grace_remaining(herd: &Herd, ladder: &LadderConfig) -> Option<u32> {
    herd_keeping_rung(herd, ladder).map(|rung| {
        crate::intensification::neglect_grace_remaining(
            herd.neglect_turns,
            rung.upkeep_grace_turns(),
        )
    })
}

/// **How many whole animals this herd's keepers cannot hold** — the measurement half of
/// [`shed_uncontained_animals`], split out because *being* under-contained and *losing animals for it*
/// are two questions with two answers once a neglect grace sits between them: the under-herded feed
/// notice fires on the first, the shed only on the second.
///
/// `None` means the herd fits its labor capacity (or is within one animal of it) — the self-limiting
/// attractor — or has no measurable stock at all.
///
/// # It IS the upkeep shortfall, converted into animals
///
/// **The overage is `shortfall_in_loads × animals_per_herder`** (`docs/plan_standing_upkeep.md`
/// §2.4), which is the same number the retired `herded_fraction × herders_needed ×
/// animals_per_herder` capacity reconstruction produced and is now read off the one seam the whole
/// term goes through. It is continuous in the staffing by construction — half the keepers a herd
/// wants leaves half its animals uncontained, where the retired `herded_fraction < FULLY_HERDED`
/// gate was a threshold that said only *whether* a herd was under-contained.
///
/// **`MIN_ESCAPE_ANIMALS` is the animal branch's quantum, and it is why the counter can differ from
/// the plant web's.** A plant meter is continuous, so any shortfall bleeds; a herd loses **whole
/// animals**, so a shortfall of less than one animal is not under-containment at all — the herd is
/// within a head of its keepers' capacity and nothing can leave. That is the same whole-animal
/// discipline `quantise_animal_take` imposes on the take.
/// **⛔ IS THIS HERD NEGLECTED THIS TURN? — THE ONE PREDICATE, SHARED BY THE GRACE AND THE PRESSURE.**
///
/// A managed herd is neglected on a turn its keeping shortfall leaves at least one **whole animal**
/// uncontained ([`uncontained_overage`], whose [`MIN_ESCAPE_ANIMALS`] quantum is the animal branch's
/// own: a herd loses whole beasts, so a shortfall too small to free one is not under-containment).
///
/// **It exists because two things that must move together were driven by two tests.**
/// `Herd::neglect_turns` counted this one; `Herd::neglect_pressure` rose on any positive shortfall
/// fraction at all. A 3-head herd kept at 90% therefore reset its grace every turn — nothing ever
/// shed — while the pressure climbed for ever, and the turn the flock grew past the whole-animal gate
/// the first shed fired at a rate the accumulated exponent had clamped to the entire herd. One
/// function, called twice, is what makes that unrepresentable rather than merely fixed.
///
/// **It takes the overage rather than the herd**, because `advance_husbandry` captures that reading
/// *before* it clears `upkeep_supplied` and `upkeep_demanded` for the turn — re-resolving it
/// afterwards would score every herd as wholly unkept.
fn herd_is_neglected(overage_last_turn: Option<f32>) -> bool {
    overage_last_turn.is_some()
}

/// **Does the sim's neglect counter tick on this herd's keeping as it stands right now?** — the wire's
/// `upkeepNeglected`. It is [`herd_is_neglected`] over [`uncontained_overage`], the exact pair
/// [`advance_husbandry`] feeds `Herd::neglect_turns`, so the published flag and the counter are one
/// predicate. At snapshot time `upkeep_supplied` / `upkeep_demanded` hold the bill the labor arm has
/// just stamped for the *next* Logistics pass (the same reading the published `upkeepShortfall` takes),
/// so this says whether that pass will advance the counter.
pub fn herd_is_neglected_now(herd: &Herd, fauna: &FaunaConfig, ladder: &LadderConfig) -> bool {
    herd_is_neglected(uncontained_overage(herd, fauna, ladder))
}

fn uncontained_overage(herd: &Herd, fauna: &FaunaConfig, ladder: &LadderConfig) -> Option<f32> {
    let body_mass = herd.body_mass;
    if body_mass <= 0.0 || herd.biomass <= 0.0 {
        return None;
    }
    // **THE SHORTFALL FRACTION, STRAIGHT ONTO THE HEAD COUNT.** `shortfall_in_loads ×
    // animals_per_herder` *is* `shortfall_fraction × head count` — the loads cancel — so reading the
    // fraction says the same thing without reconstructing a per-load rate, and it keeps working when
    // the supplier is a **build crew** rather than the site's crew (a herd mid-`Tame` is owed the
    // same rate, from different hands).
    // **AND IT IS THE WORST OF THE TWO CURRENCIES** (`docs/plan_standing_upkeep.md` §4.9 item 12):
    // a pen fully staffed with no hurdles to mend the fence sheds at the hurdles' rate, one with
    // hurdles and no hands at the hands' rate, and one short of both at the worse. **No new
    // penalty** — the shed is reached exactly as it is today, with a fraction that can now come from
    // a good. The amounts stay separate, so a full store cannot paper over missing hands.
    let fraction = crate::intensification::keeping_shortfall_fraction(
        // **THE BILL THE KEEPERS WERE HANDED**, not the one the turn's own build has since raised —
        // see `Herd::upkeep_demanded`.
        herd_keeping_basis(herd, fauna, ladder),
        herd.upkeep_supplied,
        &herd_material_keeping_basis(herd, fauna, ladder),
        &herd.upkeep_materials_supplied,
    );
    let head_count = herd.biomass / body_mass;
    let overage_animals = (fraction * head_count).max(0.0);
    (overage_animals >= MIN_ESCAPE_ANIMALS).then_some(overage_animals)
}

/// **Announce a lost pen** (`docs/plan_fauna_neglect_escape.md` §2.4). A fully-abandoned pen has shed
/// its last animal and the managed entity is about to be despawned (its biomass is already in the wild
/// web via the shed), so there is **no fence state to reset** — it goes with the entity. Pushes the same
/// `CommandEventKind::Corral` line the pen's *completion* and old escape pushed — one kind for the pen's
/// whole life — so pen destruction is **never silent**. Reads `&Herd` (the caller despawns it next).
fn announce_pen_lost(herd: &Herd, event_log: &mut CommandEventLog, tick: u64) {
    info!(
        target: "shadow_scale::analytics",
        event = "corral_escape",
        herd = %herd.id,
        faction = herd.owner.map(|f| f.0).unwrap_or_default(),
    );
    if let Some(owner) = herd.owner {
        let (pen_x, pen_y) = herd.corralled_at.map(|t| (t.x, t.y)).unwrap_or_default();
        event_log.push(CommandEventEntry::new(
            tick,
            CommandEventKind::Corral,
            owner,
            format!(
                "The {} herd has drifted off — untended, the pen is lost",
                herd.species
            ),
            Some(format!(
                "status=escaped reason=untended action=corral herd={} x={} y={}",
                herd.id, pen_x, pen_y
            )),
        ));
    }
}

/// **Phase 2 of the shed** (`docs/plan_fauna_neglect_escape.md` §2.3): resolve each [`ShedEvent`] into
/// the wild web, over the full registry (which Phase 1 could not touch while iterating it mutably).
/// Merge over the tile + adjacent ring into a same-species wild herd, else spawn a fresh wild herd on
/// an adjacent land tile, falling back to the source tile only if hemmed in.
#[allow(clippy::too_many_arguments)]
fn place_shed_animals(
    registry: &mut HerdRegistry,
    events: &[ShedEvent],
    fauna: &FaunaConfig,
    base_seed: u64,
    tick: u64,
    width: u32,
    height: u32,
    wrap: bool,
    tile_registry: &TileRegistry,
    tiles: &Query<&Tile>,
    root: RungStanding,
) {
    if events.is_empty() {
        return;
    }
    // Every herd that shed is excluded from being a merge target: a still-managed source won't match
    // the wild filter anyway, and a shed-to-zero source is a dying residual we must not merge back into.
    let source_indices: HashSet<usize> = events.iter().map(|e| e.source_index).collect();
    for (seq, event) in events.iter().enumerate() {
        // 1. MERGE over the tile + adjacent ring — reinforce an existing wild population of the same
        //    species instead of proliferating herds (which also sidesteps `abundance.max_total_game`).
        if let Some(target) =
            nearest_wild_merge_target(registry, event, &source_indices, width, wrap)
        {
            registry.herds[target].biomass += event.escaped_biomass;
            registry.herds[target].refresh_ecology_phase(fauna);
            continue;
        }
        // 2/3. ELSE spawn a fresh wild herd on an adjacent land tile (fall back to the source tile only
        //      if every neighbour is water/off-map). Seeded per event so the drift-out is reproducible.
        let mut rng = {
            let mut hasher = FnvHasher::new();
            event.species.hash(&mut hasher);
            event.from_pos.x.hash(&mut hasher);
            event.from_pos.y.hash(&mut hasher);
            SmallRng::seed_from_u64(base_seed ^ ESCAPE_SEED_SALT ^ hasher.finish() ^ seq as u64)
        };
        let spawn_pos = pick_adjacent_land(
            event.from_pos,
            width,
            height,
            wrap,
            tile_registry,
            tiles,
            &mut rng,
        )
        .unwrap_or(event.from_pos);
        if let Some(herd) = spawn_feral_group(
            event,
            spawn_pos,
            fauna,
            tick,
            seq,
            width,
            height,
            tile_registry,
            tiles,
            &mut rng,
            root,
        ) {
            registry.herds.push(herd);
        }
    }
}

/// The nearest **wild** herd of the event's species on its tile or the adjacent ring — the merge
/// target for the shed (`docs/plan_fauna_neglect_escape.md` §2.3 step 1). "Wild" = unowned,
/// uncorralled, zero domestication; the source herd (and any other shedder) is excluded. Ordered
/// `(hex distance ASC, y ASC, x ASC, index ASC)` so the pick is total and hasher-independent.
fn nearest_wild_merge_target(
    registry: &HerdRegistry,
    event: &ShedEvent,
    source_indices: &HashSet<usize>,
    width: u32,
    wrap: bool,
) -> Option<usize> {
    registry
        .herds
        .iter()
        .enumerate()
        .filter(|(i, h)| {
            !source_indices.contains(i)
                && h.owner.is_none()
                && !h.is_corralled()
                && h.ladder_position() == RUNG_UNSTARTED
                && h.species == event.species
                && hex_distance_wrapped(h.position(), event.from_pos, width, wrap) <= 1
        })
        .min_by(|(ai, ah), (bi, bh)| {
            let da = hex_distance_wrapped(ah.position(), event.from_pos, width, wrap);
            let db = hex_distance_wrapped(bh.position(), event.from_pos, width, wrap);
            da.cmp(&db)
                .then_with(|| ah.position().y.cmp(&bh.position().y))
                .then_with(|| ah.position().x.cmp(&bh.position().x))
                .then_with(|| ai.cmp(bi))
        })
        .map(|(i, _)| i)
}

/// Pick an adjacent **land** tile to drift the escapees onto (`docs/plan_fauna_neglect_escape.md` §2.3
/// step 2), wrap-aware. Deterministic: land neighbours are sorted `(y, x)` then a seeded draw picks
/// one, so the drift-out is reproducible under rollback. `None` = hemmed in (every neighbour
/// water/off-map), which the caller turns into the same-tile fallback (step 3).
fn pick_adjacent_land(
    from: UVec2,
    width: u32,
    height: u32,
    wrap: bool,
    tile_registry: &TileRegistry,
    tiles: &Query<&Tile>,
    rng: &mut SmallRng,
) -> Option<UVec2> {
    let mut candidates: Vec<UVec2> = hex_neighbors_wrapped(from.x, from.y, width, height, wrap)
        .map(|(x, y)| UVec2::new(x, y))
        .filter(|p| is_land_tile(*p, tile_registry, tiles))
        .collect();
    if candidates.is_empty() {
        return None;
    }
    candidates.sort_by_key(|p| (p.y, p.x));
    Some(candidates[rng.gen_range(0..candidates.len())])
}

/// Construct the fresh **wild** herd a shed spawns (`docs/plan_fauna_neglect_escape.md` §2.3 step 2),
/// carrying the escapees' biomass at `owner = None` / `ladder_position = RUNG_UNSTARTED` /
/// `corralled_at = None` — a fresh wild group whatever its origin stock. Reuses the source species' cached traits and
/// the same `build_short_route` land-neighbour path `spawn_game_group_at` uses, so it is byte-identical
/// to a naturally-spawned herd of that species. **Exempt from `abundance.max_total_game`** (§5 item 2)
/// and carries the [`FERAL_ID_PREFIX`] the immigration cap scan skips.
#[allow(clippy::too_many_arguments)]
fn spawn_feral_group(
    event: &ShedEvent,
    spawn_pos: UVec2,
    fauna: &FaunaConfig,
    tick: u64,
    seq: usize,
    width: u32,
    height: u32,
    tile_registry: &TileRegistry,
    tiles: &Query<&Tile>,
    rng: &mut SmallRng,
    root: RungStanding,
) -> Option<Herd> {
    let def = fauna.species_by_display(&event.species);
    let steps = def.map(|d| d.sample_route_len(rng)).unwrap_or(1);
    let route = build_short_route(spawn_pos, steps, width, height, tile_registry, tiles, rng)
        .unwrap_or_else(|| vec![spawn_pos]);
    // A wild herd's `K` is recomputed from its range by `advance_herds` next turn; seed it with the
    // species' own wild carrying capacity so the interim readout is sane.
    let carrying_capacity = def
        .map(|d| d.carrying_capacity())
        .unwrap_or(event.escaped_biomass.max(1.0));
    let id = format!("{FERAL_ID_PREFIX}{tick}_{seq}");
    let mut herd = Herd::new(
        id,
        event.species.clone(),
        event.size_class,
        route,
        event.escaped_biomass,
        carrying_capacity,
        event.fodder_per_biomass,
        event.regrowth_rate,
        event.body_mass,
        root,
    );
    herd.husbandry_ceiling = event.husbandry_ceiling;
    herd.refresh_ecology_phase(fauna);
    Some(herd)
}

/// **A keeper who cannot pay the feed starves the herd.** Reads the `pen_fed_fraction` its keeper
/// wrote last turn (Population → Logistics, the deliberate one-turn lag) and, if the pen went hungry,
/// shrinks it by `starve_shrink_rate × (1 − fed) × biomass` — floored at
/// `pen.ecology.extinction_floor × K_pen`.
///
/// The herd **withers to a remnant and recovers when fed again**: it does not despawn (a penned herd
/// cannot disperse — see `advance_herds`' retention) and it does not lose the pen. Deliberate:
/// recoverable starvation is better play than silently voiding a 25-turn investment, and it keeps this
/// out of the escape/despawn paths entirely. The famine is announced **once**, on the turn it starts
/// (`pen_starving` edge-gates the feed line), so it is never silent and never spam.
///
/// Resets `pen_fed_fraction` to [`PEN_FULLY_FED`] after reading — the flag is a one-turn signal, so a
/// pen whose keeper walks off is handled by the *escape* branch, not by a stale starvation value.
fn starve_underfed_pen(
    herd: &mut Herd,
    fauna: &FaunaConfig,
    event_log: &mut CommandEventLog,
    tick: u64,
) {
    let fed = herd.pen_fed_fraction.clamp(0.0, PEN_FULLY_FED);
    herd.pen_fed_fraction = PEN_FULLY_FED;
    if fed >= PEN_FULLY_FED {
        // Fed again → a later famine is announced afresh.
        herd.pen_starving = false;
        return;
    }
    let pen = &fauna.husbandry.pen;
    let floor = pen.ecology.extinction_floor * herd_capacity(herd, fauna);
    let shrink = pen.starve_shrink_rate * (PEN_FULLY_FED - fed) * herd.biomass;
    herd.biomass = (herd.biomass - shrink).max(floor);
    herd.refresh_ecology_phase(fauna);
    info!(
        target: "shadow_scale::analytics",
        event = "pen_starving",
        herd = %herd.id,
        faction = herd.owner.map(|f| f.0).unwrap_or_default(),
        fed_fraction = fed,
        biomass = herd.biomass,
    );
    // Edge-gated: announce the famine on the turn it starts, not every turn it continues. A shrinking
    // herd whose yield is quietly falling must never be a mystery.
    if herd.pen_starving {
        return;
    }
    herd.pen_starving = true;
    if let Some(owner) = herd.owner {
        event_log.push(CommandEventEntry::new(
            tick,
            CommandEventKind::Corral,
            owner,
            format!(
                "The {} herd is starving — the pen has no feed",
                herd.species
            ),
            Some(format!(
                "status=starving fed={fed:.2} action=corral herd={}",
                herd.id
            )),
        ));
    }
}

/// Pre-commit **yield forecast** for one worked source (a herd or a forage patch), as the client
/// needs it to show "Expected yield: +X.XX /turn" and cap its worker stepper *while the player is
/// composing an assignment* — before anything is committed (the `SourceYield` telemetry is
/// post-hoc). Every field is **provisions (food) per turn** at the source's CURRENT biomass, with
/// the caller's `output_multiplier` already folded in (the snapshot exports it at `1.0`, so the
/// client scales by the band's `outputMultiplier` — a linear factor on every field, which leaves
/// `max_useful_workers` invariant).
///
/// The consumer composes:
/// - `expected(workers, floor) = min(workers × per_worker_yield, ceiling_at(floor))`
/// - `max_useful_workers(floor) = ceil(ceiling_at(floor) / per_worker_yield)`
///
/// [`SourceYieldForecast::ceiling_at`] answers **every** floor from the terms stored here and
/// applies the standing-stock clamp itself, so what a reader gets IS the take the sim pays. The
/// per-stance `ceiling_*` rows and the `stock_cap` beside them retired with the four harvest
/// stances; [`SourceYieldForecast::managed_production`] carries the discriminator they shared.
/// **Forecast == actual is an invariant**: the forecast and the take path (`hunt_take` /
/// `forage::forage_take`) share the same ceiling + conversion helpers ([`hunt_escapement_ceiling`]
/// × the species' `HuntYield`, `forage::forage_escapement_ceiling`/`forage_provisions`) — never
/// duplicate the formulas, or the UI will lie.
// **Clone, not `Copy`** — it carries a [`HuntingParty`], which carries the party's crews. A
// partly-equipped party is a list, so nothing holding one can be a bit-copy any more.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct SourceYieldForecast {
    /// **Every field is a [`YieldAccounts`] — every scalar account per turn, never a food scalar**
    /// (`docs/plan_hunt_yield_model.md`, issue #337).
    ///
    /// **Why vectorised rather than sibling per-account scalars.** Sibling scalars double the
    /// surface and let the halves drift apart under a retune; one vector per rung cannot, because
    /// `ceiling_at` hands every component to every reader at once.
    ///
    /// **The forecast is scalar-only, and a wolf therefore forecasts `0`** (arc #527). What an
    /// inedible species pays is **materials**, which are batches carrying a characteristic vector
    /// each and cannot be added, scaled or `min`'d the way this type's components are. A wolf's
    /// forecast reading `0 food` is honest — it is not food — but it is also *silent* about the
    /// pelts the take really banks. Projecting materials is its own arc.
    ///
    /// Food/turn one worker contributes at this source (throughput → provisions), before the policy
    /// ceiling binds. `0.0` means no worker can extract anything this turn (e.g. a zero seasonal
    /// weight) — consumers must not divide by it; ask [`SourceYieldForecast::ratio_axis`] instead.
    pub per_worker_yield: YieldAccounts,
    /// **The source's standing biomass**, and [`SourceYieldForecast::carrying_capacity`] beside it —
    /// the two terms an escapement ceiling is made of. Ignored on a managed source.
    ///
    /// **The forecast stores the TERMS, not a fixed set of rows, because the floor is continuous.**
    /// Four `ceiling_sustain`/`surplus`/`deplete`/`eradicate` fields could answer four questions; a
    /// player dragging a floor asks a different one every frame, and a row-per-answer surface can
    /// only be extended by adding rows that then have to be kept in step with the take. One
    /// computation ([`SourceYieldForecast::ceiling_at`]) answers every floor and cannot drift from
    /// itself.
    pub biomass: f32,
    /// The source's carrying capacity — the `K` a floor is a fraction *of*. Ignored on a managed
    /// source.
    pub carrying_capacity: f32,
    /// **THE GROWTH THE TAKE THIS FORECAST PRICES WILL SEE**, in biomass — the third term of
    /// [`take_room`], and the reason this type can hold the take's own backstop rather than a
    /// narrower reading of it.
    ///
    /// # ⛔ IT IS NEXT TURN'S GROWTH, NOT [`Herd::growth_this_turn`] READ WHERE THE FORECAST STANDS
    ///
    /// Every consumer of this type resolves it **after** the Population take — the capture publishes
    /// a row in the Snapshot stage, the assign-time seed answers a client between turns — and
    /// `growth_this_turn` is `biomass − biomass_before_regrowth`, with the take subtracted from
    /// `biomass` *after* `regrow_biomass` stamped the pair. On a source harvested at or above its
    /// growth that field reads **zero**, so a forecast reading it there would switch off precisely
    /// the backstop that exists to pay a source sitting on its floor.
    ///
    /// So both producers fill it from the **regrow-first projection** the crew curve already runs
    /// ([`next_turns_quarry`], `forage::next_turns_stand`) — the same rule
    /// [`hunt_crew_take_curve`]'s doc states at length: *a forecast regrows first, because the take
    /// it prices runs after Logistics.*
    ///
    /// `0.0` on a source that is not growing, which pays nothing through the backstop and leaves the
    /// escapement room to answer alone — the reading every forecast had before the backstop existed.
    pub growth: f32,
    /// **What ONE UNIT of this source's biomass is worth, in every account** — the patch's
    /// basket-averaged `provisions_per_biomass`, or the herd's [`crate::fauna_config::HuntYield`]
    /// vector, with the caller's `output_multiplier` already folded in exactly as it is into every
    /// other field here.
    ///
    /// It is the conversion half of `ceiling = room × rate`, kept as a *rate* rather than baked into
    /// pre-multiplied rows so that a ceiling at an arbitrary floor is one multiplication rather than
    /// a lookup that does not exist.
    pub per_biomass_yield: YieldAccounts,
    /// **`Some` on a rung-3 MANAGED source** (a Pen or a Field) — the production it hands over,
    /// which is what makes the floor axis honestly collapse there: the source is *yours*, you
    /// control its reproduction, and there is no wild stock left to stop short of. `None` on every
    /// drawn-down source, whose ceiling is the escapement room above the caller's floor.
    ///
    /// It replaced `stock_cap: Option<..>`, which carried the same discriminator (`None` = managed)
    /// alongside a clamp that an escapement ceiling can no longer need: `B − floor·K ≤ B` for any
    /// floor `≥ 0`, so the standing stock cannot bind. The clamp survives inside
    /// [`SourceYieldForecast::ceiling_at`] as belt-and-braces, derived from `biomass` rather than
    /// stored beside it, so there is no second statement of the same number to fall out of step.
    pub managed_production: Option<YieldAccounts>,
    /// Food/turn the source pays **once the improvement completes** — the tended-patch harvest
    /// (`tended_provisions`), or, for an **un-penned** herd, the pen's **sustained MSY** projected on
    /// the pen ecology (`sustainable_yield` at the pen `r`, the long-run rate that shows the ladder).
    /// A **penned** herd reads the same pen MSY: with the pen's harvest drawn down like every other
    /// rung's, that long-run rate is what the pen settles at, so the payoff line and the take agree
    /// at the operating point rather than being two shapes. Lets the client show the payoff
    /// ("preparing X → then Y") *before* the player commits to the dip.
    /// Crosses the wire as `ForagePatchState.tendedYield` / `HerdTelemetryState.corralYield`.
    pub managed_yield: YieldAccounts,
    /// Food/turn a herd pays **once tamed** — the **Tame rung's payoff**: the pastoral **sustained
    /// MSY** at the herd's current biomass (`sustainable_yield` at the pastoral `r`). The pastoral
    /// analog of [`SourceYieldForecast::managed_yield`]/`corralYield`: `ceiling_under(stance, Tame)`
    /// is Tame's *during-building dip*, this is what a Sustain hunt pays *after* the herd is tamed — so the
    /// client can render Tame as `→ +Y` (like Cultivate/Sow/Corral) instead of quoting only the dip.
    /// `0` on a source that never offers Tame: a forage patch (hunt-only verb), or a herd already
    /// penned or forage-tended. Crosses the wire as `HerdTelemetryState.pastoralYield`.
    pub pastoral_yield: YieldAccounts,
    /// **HOW MUCH OF ITSELF THIS SOURCE IS HOLDING BACK FROM THE KNIFE** — [`Herd::standing_output_fraction`]
    /// carried onto the forecast, so a pre-commit quote scales its room exactly as the live take
    /// scales its own ([`resolve_hunt_engagement`]). `0.0` on the whole plant web and on every
    /// uncommitted herd, which is every herd until a player pays to change one.
    ///
    /// # ⛔ IT IS STORED AS THE COMMITMENT, NOT AS ITS COMPLEMENT, SO `Default` IS NEUTRAL
    ///
    /// This type derives `Default` and several fixtures build one with `..Default::default()`. A
    /// field holding `1 − f` would default to `0.0` — *"take nothing, ever"* — and silently zero the
    /// ceiling of every forecast a fixture did not spell out. Storing `f` makes the neutral reading
    /// the zero one, which is a property of the representation rather than of anyone remembering.
    ///
    /// # ⛔ THIS one DOES belong in [`Self::ceiling_at`], and the flat term beside it does NOT
    ///
    /// A *fraction of the room* is unit-free: the quantiser divides the scaled ceiling by
    /// `body_mass_yield` and counts exactly the animals the live take's scaled room lets it kill —
    /// which is the whole point, since the live path applies the identical factor at the identical
    /// place. A *flat food term* is not unit-free and must never enter here; see
    /// [`Self::standing_provisions`] for what that would invent.
    pub standing_commitment: f32,
    /// **WHAT THIS SOURCE PAYS FOR STANDING THERE, PER TURN** — the milk, eggs and down of
    /// `docs/plan_pen_standing_yield.md`, already resolved into provisions at the band's output
    /// multiplier: `per_head × head count × f × rung_fraction`. `0.0` on the whole plant web and on
    /// every herd that is not a *kept* herd committed to standing output.
    ///
    /// # ⛔ IT IS FLAT, AND IT MUST NOT ENTER ANY EXPRESSION THAT SIZES A TAKE OR A CREW
    ///
    /// Three exclusions, each load-bearing and each easy to undo by accident:
    ///
    /// - **NOT in [`Self::ceiling_at`]**, which feeds the whole-animal quantiser
    ///   ([`animals_affordable`]) — a flat food term added to a ceiling that is then divided by
    ///   `body_mass_yield` would invent animals out of milk.
    /// - **NOT in [`Self::per_worker_yield`]**, because it does not scale with the crew. A cow gives
    ///   the same milk to one keeper as to six, so folding it in would make a second keeper appear
    ///   to double the dairy and would corrupt every staffing inversion taken on that rate.
    /// - **NOT in `production`**, so `wasted = production − actual` stays what it has always meant:
    ///   food this source gave up that the crew could not bring home. There is no carry waste on
    ///   milk.
    ///
    /// So it is added **once**, in [`forecast_source_yield`], to the row's `actual`, its
    /// `meat`/`standing` split, its `sustainable` and both `range` endpoints — after the take has
    /// been resolved in currency space. `low <= actual <= high` survives because the same constant
    /// is added to all three.
    pub standing_provisions: f32,
    /// **The BIOMASS [`Self::managed_yield`] and [`Self::pastoral_yield`] are the conversion of** —
    /// the two investment rungs' harvests before any rate is applied.
    ///
    /// **The MATERIAL account needs them and the scalar accounts do not**, which is the same
    /// asymmetry `forage::field_harvest_biomass` already states one web over: a material's
    /// `per_biomass` is a rate on the *carcass*, and an inedible species' currency components are
    /// all `0`, so there is no currency to scale off. Without these a wolf's Tame and Corral rungs
    /// could quote nothing at all — which is exactly what the retired `pastoralTrade`/`corralTrade`
    /// used to say and what their material replacements say now.
    ///
    /// `0.0` on a source that offers neither rung (a forage patch, a herd already penned), matching
    /// the `NO_PASTORAL_YIELD` convention beside it.
    pub managed_yield_biomass: f32,
    /// See [`Self::managed_yield_biomass`].
    pub pastoral_yield_biomass: f32,
    /// **One animal's worth of yield** — `body_mass` through the same species vector every other
    /// field here uses — or **[`YieldAccounts::ZERO`] for a source that does not quantise**
    /// (intensification ladder slice 8).
    ///
    /// It is what makes the *preview* lumpy in the same places the take is: [`forecast_expected_take`]
    /// runs [`quantise_animal_take`] against it, so the client's "Expected yield" shows the same
    /// pulse (and the same 0 on a waiting turn) the sim will pay.
    ///
    /// **"Does this source quantise?" is now `!body_mass_yield.is_zero()`, not
    /// `body_mass_yield.provisions > 0`.** It read the provisions component until #337, and that test
    /// is wrong for a wolf: an inedible species' food quantum is `0`, so the old test would call a
    /// pack of wolves *continuous* and hand back a smooth fraction of a wolf. Whole animals are a
    /// property of the animal, never of what it happens to be worth to you. Every source that existed
    /// before this arc reads identically (plants are `ZERO` in both components; edible game is
    /// positive on provisions), so this is a widening, not a change.
    ///
    /// The animal COUNT is taken on [`SourceYieldForecast::ratio_axis`] — the first component with a
    /// positive rate — which is the operational form of `quantise_animal_take`'s
    /// **never-divide-by-a-food-number-you-have-not-established-is-positive** rule.
    ///
    /// **`ZERO` = continuous, deliberately, and it is the plant web's value.** You harvest grain by
    /// the handful; you cannot half-kill a deer. Quantisation is animal-only because *the products
    /// differ* — the same reason seed travels and a herd doesn't. Do not "fix" this into a plant body
    /// mass.
    pub body_mass_yield: YieldAccounts,
    /// **The species' engagement throughput** ([`SpeciesDef::engage_rate`]) — how many animals one
    /// hunter can bring into contact per turn, so the forecast bounds the take the same way
    /// `hunt_take` does (`docs/plan_hunt_through_combat.md` §2). Without it a preview would promise a
    /// take the party could never reach, which is exactly the forecast-vs-actual split
    /// `.claude/rules/core_sim/yield-forecast.md` forbids.
    ///
    /// **[`f32::INFINITY`] on a continuous source** — a plant is not stalked, so there is no
    /// engagement stage at all. Same shape as `body_mass_yield`, which is likewise inert on the
    /// plant web.
    ///
    /// **A PEN CARRIES A REAL RATE**: the keepers' handling ([`herd_engage_rate`], the species' own
    /// rate times `husbandry.pen_engage_gain`), because the tend branch is bounded by how many
    /// animals a crew can walk out and butcher in a turn. An infinite bound was never *"a fenced
    /// animal is not stalked"*, it was no bound.
    pub engage_rate: f32,
    /// **The fight the take resolves through** (`docs/plan_hunt_through_combat.md` §4) — the party's
    /// per-hunter profile and the quarry's body, so the preview brings down exactly the animals the
    /// take will. Without it a forecast would promise a mammoth to a bare-handed party, which is the
    /// forecast-vs-actual split `.claude/rules/core_sim/yield-forecast.md` forbids.
    ///
    /// **`None` = there is no engagement to resolve at all** — every plant source. The same statement
    /// `engage_rate: f32::INFINITY` makes beside it.
    ///
    /// **A PEN CARRIES `Some`, and [`Self::slaughters`] is what marks it.** This tuple is read by the
    /// *retreat* as well as the fight — `quarry.profile.wariness` is the pen's own `pen_wariness` —
    /// and §4.10 ② gave the pen a real retreat deliberately. Nulling it to express *"no fight"* would
    /// delete the retreat with it, which is the blanket exemption that change retired.
    pub fight: Option<(HuntingParty, QuarryFight)>,
    /// **IS THE KILL ARM A SLAUGHTER RATHER THAN A FIGHT?** — `true` at `animal:pen` and nowhere else
    /// ([`herd_fight_stage`]).
    ///
    /// > *"No fight in a pen, you slaughter it."*
    ///
    /// Everything the keepers reach and that does not break off goes down: no attack-vs-defense gate,
    /// no durability grind, no wound ledger, no casualties, no weapon wear. **The engagement bound and
    /// the escapement clamp are untouched** — the take is still capped by the keepers' handling rate
    /// ([`herd_engage_rate`]) and by the room above the floor, and still quantised to whole animals.
    ///
    /// It is a field of its own rather than a `None` on [`Self::fight`] because the two facts are
    /// about different stages, and one of them is still live at a pen.
    pub slaughters: bool,
    /// **DOES CARRY BIND THIS SOURCE AT ALL?** — `true` only at `animal:pen`, and only while
    /// `husbandry.pen_is_a_larder` is on ([`herd_collection`]).
    ///
    /// A penned herd is a larder on the hoof: you slaughter what you need and the rest stays alive
    /// behind the fence, so nothing has to be hauled and nothing is left to rot. The forecast carries
    /// it because the preview must run the take's own bounds or it is quoting a different source
    /// (`.claude/rules/core_sim/yield-forecast.md`).
    ///
    /// It is separate from [`Self::slaughters`] for the reason that one is separate from
    /// [`Self::fight`]: they are different stages, and this one is behind a lever while that one is
    /// not.
    pub larder: bool,
    /// **IS THIS A CAMP KILL?** — a herd within `band_work_range` of the band, which posts no party
    /// and hauls nothing, so the pack bounds nothing: **no carry cap on the kill's count**. Only the
    /// fight and what the herd can spare decide it, and the sled tier moves neither count nor
    /// yield. A posted kill keeps its carry kill-stop (`false`).
    ///
    /// It is a field of its own rather than a second reading of [`Self::larder`] because the two
    /// answer different questions: `larder` also drops the haul term out of the staffing plan
    /// ([`hunt_take_workers`]), and a camp row's `workers_needed` must keep its carriers — a herd
    /// near camp today may be beyond reach tomorrow. This flag reaches the **quantiser** only.
    pub camp_kill: bool,
}

/// **The biomass an investment rung a source does not offer would harvest: none.** The biomass twin
/// of [`NO_PASTORAL_YIELD`], named rather than a bare `0.0` because it is the statement *"there is no
/// such rung here"* rather than a measurement of an empty one.
pub(crate) const NO_INVESTMENT_RUNG_BIOMASS: f32 = 0.0;

/// [`SourceYieldForecast::pastoral_yield`] for a source that never offers the `Tame` verb — a forage
/// patch, or a herd already penned/forage-tended. `0` = *no Tame payoff to advertise*, the pastoral
/// twin of `PLANTS_DO_NOT_QUANTISE`.
pub(crate) const NO_PASTORAL_YIELD: YieldAccounts = YieldAccounts::ZERO;

// **RETIRED: `NO_FIGHT_STAGE`** — the `Option<(HuntingParty, QuarryFight)>` sentinel a pen and a
// plant patch shared. The pen half went with the exemption it named (`docs/plan_standing_upkeep.md`
// §4.9 item 12b): every animal source resolves a fight now, at every rung. The plant half never
// needed a name — `forage.rs` writes a literal `fight: None` beside its `engage_rate:
// f32::INFINITY`, and *"a plant is not stalked"* is already stated there.

/// **The retreat term of a source that has no retreat stage** — the **plant web**, which
/// [`SourceYieldForecast::fight`] answers `None` for (a plant does not bolt).
///
/// `1.0` is the identity, and there it is the **answer** rather than a filler: nothing walks away
/// from a gatherer, so the whole of a patch's offer reaches the take. The plant web cannot reach a
/// stay at all in any case, its `engage_rate` being [`f32::INFINITY`].
///
/// **A PEN IS NO LONGER ONE OF THEM.** A fence *calms* the animals (`husbandry.pen_wariness`) rather
/// than deleting the stage — see [`herd_wariness`] — so a penned herd passes its own scaled retreat
/// like every other rung.
///
/// **It is not a stand-in for an unresolved party** — a hunting source must pass its own
/// [`HuntingParty::stay_fraction`], or the crew stops matching the take.
pub(crate) const NO_RETREAT_STAGE_STAY: f32 = 1.0;

/// **THE ANIMALS A QUANTISING SOURCE WITH NO FIGHT BRINGS DOWN: none.** Named rather than a bare
/// `0.0` because it states a *structural* fact rather than a measurement — since
/// `docs/plan_standing_upkeep.md` §4.9 item 12b every quantising source carries a
/// [`SourceYieldForecast::fight`] (the pen's exemption is retired), and the one producer that still
/// writes `fight: None` is the plant web, which does not quantise. So this arm is reachable only
/// from a hand-built fixture, and `0` is what such a source honestly takes.
pub(crate) const NO_QUANTISED_SOURCE_WITHOUT_A_FIGHT: f32 = 0.0;

/// The biomass a **per-unit rate** is the yield of — `1.0`, so `HuntYield::apply(ONE_UNIT_OF_BIOMASS)`
/// reads as *"what is one unit of this stock worth"* rather than as an unexplained `1.0` argument to
/// a function whose other callers pass a real take.
pub(crate) const ONE_UNIT_OF_BIOMASS: f32 = 1.0;

impl SourceYieldForecast {
    // **RETIRED: `NO_STANDING_STOCK_TO_DRAW_DOWN`** — the sentinel biomass a managed forecast
    // carried because it had no stock to stop short of. Every rung has one now.

    // **RETIRED: `SourceYieldForecast::managed`** — the constructor for a source whose take ignored
    // the floor. Both webs' rung-3 sources are drawn down now, so nothing builds one and
    // `managed_production` is always `None`.

    /// **THE yield/turn cap this source pays at `floor`** — the one computation every reader of this
    /// type goes through, and the exact twin of the take path's [`herd_take_room`] /
    /// `forage::patch_take_room`:
    ///
    /// ```text
    /// take_room(floor, B, K, growth) × per_biomass_yield
    /// ```
    ///
    /// # ⛔ IT IS [`take_room`], NOT [`escapement_ceiling`] — THE TAKE'S BOUND, WHOLE
    ///
    /// The room *or* the share of the turn's growth the floor leaves takeable, whichever is larger,
    /// through the very function `hunt_take`/`forage::forage_take` are bounded by. It read the bare
    /// escapement room while the take paths carried the backstop, and on a source at or below a
    /// floor its own build raised the two then said different things: the take handed over
    /// `growth × (1 − floor)` while the row published `actual 0`, `range 0` and no useful crew at
    /// all. The growth term rides on [`Self::growth`] precisely so this stays one function rather
    /// than a reimplementation that agrees today.
    ///
    /// **It answers ANY floor, which is why the four stance rows became a function.** The player
    /// drags a continuous dial; a forecast made of fixed rows can only answer the floors someone
    /// thought to store, and every row added is a second place the ceiling is computed. There is one
    /// place now, and `forecast == actual` is a property of the arithmetic rather than of keeping
    /// two lists in step.
    ///
    /// **A rung-3 MANAGED source ignores the floor entirely** and pays its `managed_production`: it
    /// is yours, so there is no wild stock to stop short of and the axis honestly collapses. That is
    /// a fact about the rung, not a special case in the caller — which is why the branch lives here
    /// and no take path repeats it.
    ///
    /// **IT TAKES NO `improvement`, and that is what makes the client able to draw the curve**
    /// (`docs/plan_harvest_floor.md` §3.1). The build dip moved onto crew throughput, so a ceiling is
    /// now purely the stock above the floor at the source's own per-biomass rates — linear, exact,
    /// and composable from the terms already on the wire. The dip still ships (`BuildDips`, the
    /// `*BuildFraction` fields); it multiplies `workers × perWorkerYield` instead, which is where
    /// [`forecast_expected_take`] applies it.
    ///
    /// The standing-stock clamp is belt-and-braces (`B − floor·K ≤ B` for any floor `≥ 0`) and kept
    /// because a future ceiling that *could* exceed the stock must not silently over-report.
    pub fn ceiling_at(&self, floor: f32) -> YieldAccounts {
        if let Some(production) = self.managed_production {
            return production;
        }
        // **THE STANDING SPLIT'S MEAT SIDE, ON THE ROOM** — the same `× (1 − f)`
        // [`resolve_hunt_engagement`] applies to the live take's ceiling, at the same place, so the
        // quote and the take offer the knife the same herd (`docs/plan_pen_standing_yield.md` §1).
        // A committed herd whose quote skipped this would promise meat the turn will not hand over
        // — and at `f = 1` would publish a whole cull for a herd nothing is ever taken from.
        let room = take_room(floor, self.biomass, self.carrying_capacity, self.growth)
            * (WHOLE_TAKE_IS_MEAT
                - self
                    .standing_commitment
                    .clamp(NO_STANDING_COMMITMENT, WHOLE_HERD));
        self.per_biomass_yield
            .scale(room)
            .min(self.per_biomass_yield.scale(self.biomass.max(0.0)))
    }

    /// **Does this source pay in whole animals?** [`SourceYieldForecast::body_mass_yield`] carries the
    /// quantum; a source that pays it in *neither* currency is continuous (every plant patch/Field).
    pub fn quantises(&self) -> bool {
        !self.body_mass_yield.is_zero()
    }

    /// **The component every RATIO in this forecast is counted on** — the animal count
    /// (`ceiling / one animal`) and the staffing inversions (`take / per-worker`) alike.
    ///
    /// Ratios are unit-free, so any component with a **positive** per-biomass rate gives the same
    /// answer; a component whose rate is `0` gives `0/0`. `Provisions` is preferred so every edible
    /// species divides exactly the numbers it divided before this arc — bit-identical, not merely
    /// equivalent — and a wolf falls through to `TradeGoods`. A source with no positive component at
    /// all yields nothing and has nothing to count.
    ///
    /// Resolved off the quantum first (it is the divisor that actually appears in `floor`), then the
    /// per-worker rate for a continuous source.
    pub fn ratio_axis(&self) -> Option<YieldAxis> {
        self.body_mass_yield
            .ratio_axis()
            .or_else(|| self.per_worker_yield.ratio_axis())
    }
}

/// **The expected take**: the food/turn `workers` will produce at this source under `policy`, and the
/// exact composition the take path pays — the client's "Expected yield" row, the assign-time telemetry
/// seed (`SourceYield`), and the forecast==actual tests all call it. The one place the formula lives.
///
/// **Two shapes, because the two food webs' products differ** (slice 8):
/// - **Continuous** (`body_mass_yield == 0` — every plant source): `min(collection, ceiling)`, the
///   composition `forage_take` pays. You gather grain by the handful.
/// - **Quantised** (an animal source): [`quantise_animal_take`]'s `carried`, the composition
///   `systems::hunt_take` / `expedition_take_biomass` / the pen's corral-tend branch pay. You take
///   whole animals — so the preview shows the same **pulse**, including the honest `0.00` on a turn
///   the herd cannot spare one, rather than a smooth average the sim never actually hands over.
///
/// `collection` is **`workers × per_worker_yield`** and `workers` is the **take** crew, so the whole
/// expression is
///
/// ```text
/// min(workers × per_worker_yield, ceiling_at(floor))
/// ```
///
/// which is also the composition the client draws its curve from: every term ships.
///
/// **THERE IS NO BUILD TERM, and that is why the function takes no `improvement`**
/// (`docs/plan_standing_upkeep.md` §2.2). A rung's `yield_fraction_while_building` is retired on both
/// webs: a build is staffed in its own right, so what these hands carry cannot depend on what the
/// builders beside them are doing. `forecast == actual` therefore holds through a build for the
/// stronger reason that neither side has a build term to get wrong.
///
/// Both branches are in **provisions**-space; the biomass→provisions conversion is linear and
/// positive, so it factors out of every `min`/`floor` and the quantised branch counts exactly the
/// animals the biomass-space take kills.
///
/// **This is the range's MIDDLE, not a promise** (`docs/plan_hunt_through_combat.md` §6.4) — see
/// [`forecast_take_range`] for what the readout reports around it, and for the restated
/// `forecast == actual`. Where nothing is stochastic (the shipped roster) the two are the same
/// number bit-for-bit, which is why every existing caller keeps this entry point unchanged.
pub fn forecast_expected_take(
    forecast: &SourceYieldForecast,
    workers: f32,
    floor: f32,
) -> YieldAccounts {
    forecast_production_and_take_at(forecast, workers, floor, TakeReading::Mean).1
}

/// **The pre-commit take as a DISTRIBUTION** — *"6–11, likely 9"*
/// (`docs/plan_hunt_through_combat.md` §6.4).
///
/// # `forecast == actual`, restated
///
/// The invariant it replaces read *"the forecast is the number the sim will pay"*, and that cannot
/// survive a stochastic take: [`retreat_seed`] is `(map_seed, tick, herd, party)` and a projection
/// cannot know a future tick, so a preview physically cannot draw the roll the live take will draw
/// (see [`HuntDraw`]). The honest form is:
///
/// > **[`Self::likely`] is the take's EXPECTATION over the seed, and the take the sim pays lies
/// > within `[low, high]`.** Where no stage is stochastic the distribution is degenerate and
/// > `low == likely == high == the take`, **bit-for-bit**.
///
/// **Both sentences are now live.** Slice 7 authored a non-zero `wariness` on every species
/// (`docs/plan_hunt_through_combat.md` §3.1), so the animal web's band is a real one — the first
/// sentence — while the **plant** web has no retreat and no fight at all,
/// so a gather stays a point. That degeneracy is not a coincidence to be re-derived at each
/// site: it falls out of [`animals_that_stay`] and [`crate::combat::attacks_landed_at`] sharing the
/// live path's own early returns, which is what keeps a wariness-`0` species (config-only now) and
/// the whole plant web bit-for-bit exact.
///
/// # One distribution, read three ways
///
/// The take is `min(engagement, floor, carry, fight)` put through [`quantise_animal_take`]'s
/// `floor()`, so it is **not** linear in the stages that vary: a ±20% band on the animals brought
/// down is not a ±20% band on the food, and on a slow breeder it is frequently *no* band at all
/// (both bounds land on the same whole animal). So the take is resolved at **every** outcome of the
/// retreat ([`retreat_outcomes`]) — each a head count a draw can actually produce — and `likely` is
/// the probability-weighted mean of those takes while `low`/`high` are [`retreat_band_edge`]'s
/// quantiles of them, at the fight's own `∓sigmas` draw. What holds is `low <= high`, each edge a
/// take some outcome produces ([`forecast_take_outcomes`]), and the mean inside the outcomes' span.
/// The mean is **not** bounded by the band: on a whole-body take one outcome can carry more than
/// `Φ(sigmas)` of the mass, and then both edges sit on it (see [`retreat_band_edge`]).
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct TakeRange {
    /// The pessimistic bound — the take's `Φ(−sigmas)` quantile over the retreat's outcomes, at the
    /// fight's `−sigmas` draw.
    pub low: YieldAccounts,
    /// **The expectation**, and the number every non-range reader still quotes
    /// ([`forecast_expected_take`]).
    pub likely: YieldAccounts,
    /// The optimistic bound — the matching `Φ(+sigmas)` quantile, at the fight's `+sigmas` draw.
    ///
    /// **A range is a POINT exactly when `low == likely == high`**, and that is a reading a consumer
    /// makes rather than a stored flag: the sim publishes the three numbers and *"say 9, not 6–11"*
    /// falls out of comparing them. It is the **shipped** case — `wariness 0` on a species the fight
    /// does not bind (a harmless quarry, a pen) makes every quantile the same identity — so a reader who does not know that renders a
    /// zero-width range on every source in the game.
    pub high: YieldAccounts,
}

/// [`TakeRange`] for one assignment — the same arithmetic [`forecast_expected_take`] runs, read as
/// the mean and the two edges of one distribution over the retreat's outcomes.
///
/// `sigmas` is `combat_config.forecast_range_sigmas`, a **readout width**: no resolution path reads
/// it, so widening the reported band cannot move a single animal.
pub fn forecast_take_range(
    forecast: &SourceYieldForecast,
    workers: f32,
    floor: f32,
    sigmas: f32,
) -> TakeRange {
    let at =
        |reading: TakeReading| forecast_production_and_take_at(forecast, workers, floor, reading).1;
    TakeRange {
        low: at(TakeReading::Edge {
            sigmas: -sigmas.abs(),
        }),
        likely: at(TakeReading::Mean),
        high: at(TakeReading::Edge {
            sigmas: sigmas.abs(),
        }),
    }
}

/// **The negligible-take floor (in biomass) that ends a `realized` forward projection.** Below this a
/// source is treated as *spent* — its herd extinct or its patch stripped to nothing — so the loop
/// stops and the average divides only by the turns that actually delivered. It is deliberately far
/// below any live source's one-turn take (the slowest wild MSY is ~`r·K/4` ≫ this on every species),
/// so a healthy source never trips it and a dead one always does.
///
/// **Biomass-space only** — that is what the argument above measures. The plant web's projection
/// breaks on an already-converted *provisions* take, so it carries its own sibling constant
/// (`forage::REALIZED_PROJECTION_PROVISIONS_EPSILON`) justified on the provisions scale, rather than
/// borrowing this one across a unit boundary its doc does not cover.
const REALIZED_PROJECTION_TAKE_EPSILON: f32 = 1e-4;

/// **The steady `realized` yield for a hunt source — a FORWARD PROJECTION.** The average food/turn
/// the herd delivers over the next `horizon` turns, computed by simulating it forward from its
/// CURRENT state under `policy` + `workers`, mirroring the real turn order (Logistics regrow →
/// Population take). It is a **pure function
/// of the passed herd state** — no history, no persistence — so the assign-time seed and the
/// resolved row compute the identical number (exact forecast == actual, the true no-jump).
///
/// **Simulated UNQUANTISED**: whole-animal rounding decides *when* the food arrives, never the N-turn
/// total, so simulating the smooth escapement take ([`hunt_escapement_ceiling`]) gives the smooth
/// average directly — which is the whole point, since the lumpy quantised take is what `actual`
/// already reports. A Sustain herd converges on `K/2` and reads flat at ~MSY; a Surplus/Deplete herd
/// declines to its floor within the horizon and the average honestly reflects it; a **corralled** herd
/// projects the collection its tend branch runs — the keepers' handling against the room, with no
/// retreat and no fight, since a penned beast is walked out rather than stalked. Reuses the shared
/// model helpers ([`regrow_biomass`], [`hunt_take_room`], [`herd_engage_rate`], [`HuntYield::apply`],
/// [`herd_ecology`]/[`herd_capacity`]) — no second copy of the ecology or take math.
///
/// # Unquantised is NOT unbounded — the engagement cap still binds here
///
/// Dropping the *quantiser* is sound because rounding is a timing effect. Dropping the **engagement
/// bound** ([`animals_engaged`]) would not be: it is a hard per-turn cap on how many animals a party
/// can reach at all, so it genuinely lowers the N-turn total. Two hunters on a rabbit warren can
/// never take more than `2 × engage_rate × body_mass` biomass in a turn however much room stands
/// above the floor, and a `realized` that ignored that would over-quote the steady food rate several
/// times over. So the per-turn take here is capped by `engaged × body_mass` alongside the crew's
/// carry and the standing stock — in biomass, unrounded, which is exactly the smooth reading of the
/// same cap the quantised path applies to whole animals.
// The projection needs the full take context (source, both configs, throughput, multiplier, crew,
// policy, horizon) — the same shape `hunt_source_yield_preview` already carries.
#[allow(clippy::too_many_arguments)]
pub fn project_realized_hunt(
    herd: &Herd,
    fauna: &FaunaConfig,
    per_worker_biomass_capacity: f32,
    // The party doing the hunting — the fight is a per-turn bound on the projected take exactly as
    // the engagement is (see the doc above).
    party: &HuntingParty,
    output_multiplier: f32,
    workers: f32,
    floor: f32,
    horizon: u32,
    // **Where in the turn `herd` is being read** — see [`ProjectionStart`].
    start: ProjectionStart,
) -> YieldAccounts {
    if horizon == 0 {
        // `LaborConfig::validate` pins `horizon > 0`; belt-and-braces against /0.
        return YieldAccounts::ZERO;
    }
    // **ONE PROJECTED TURN AT A TIME, through [`HuntProjection::step`]** — the same step a work
    // party's caravan forecast drives with a crew that changes turn to turn
    // (`crate::work_party::forecast_caravan`). Here the crew is constant, so the loop is exactly the
    // one this function always ran.
    let mut projection = HuntProjection::starting(herd, fauna, start);
    let mut total = YieldAccounts::ZERO;
    // The number of turns actually simulated. A self-terminating policy (Eradicate strips the herd in
    // ~1 turn, Deplete drives it extinct) breaks early, and the average divides by THIS — not the full
    // `horizon` — so the reported rate is what the player gets *while the source lasts*, never diluted
    // by dead turns after the herd is gone. Sustain never terminates, so it runs the full horizon.
    let mut turns = 0u32;
    for _ in 0..horizon {
        let Some(turn) = projection.step(
            fauna,
            per_worker_biomass_capacity,
            party,
            output_multiplier,
            workers,
            floor,
        ) else {
            break; // the herd is gone or the source is spent — stop before diluting the average.
        };
        total = total.plus(turn.yields);
        turns += 1;
    }
    if turns > 0 {
        total.scale(1.0 / turns as f32)
    } else {
        YieldAccounts::ZERO
    }
}

/// **ONE PROJECTED TURN OF A HUNT'S TAKE** — what [`HuntProjection::step`] hands back: the biomass
/// the crew keeps and what it is worth.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ProjectedHuntTurn {
    /// Biomass the crew keeps this turn — every animal killed ([`AnimalTake::killed_biomass`]), the
    /// carry unit a work party's pack is measured in.
    pub biomass: f32,
    /// The take's yield vector — the kept biomass valued, the standing half (milk, eggs) included.
    pub yields: YieldAccounts,
}

/// **A HUNT, PROJECTED FORWARD ONE TURN AT A TIME, AT WHATEVER CREW IS STANDING THERE.**
///
/// It is [`project_realized_hunt`]'s loop body lifted out whole, and that function is now a loop
/// over it — so the smooth headline and a work party's caravan forecast run **one** projection, not
/// two. The crew is an argument **per step** rather than once per run because a caravan's crew moves
/// every turn: hunters leave with a pack and rejoin after the round trip, and the take a far posting
/// makes is the take of whoever is present.
///
/// Every term that depends on the crew — the carry bound, the reach, the fight's `workers` — is
/// struck inside [`Self::step`]; every term that does not — the ecology, the capacity, the species'
/// yield, the wariness — is resolved once here, exactly as the loop always resolved it. Both crew
/// terms read only the crew and the herd's rung, and a projection never re-rungs a herd, so a
/// constant crew steps bit-for-bit what the hoisted loop computed.
pub struct HuntProjection {
    quarry: Herd,
    ecology: EcologyConfig,
    capacity: f32,
    hunt_yield: HuntYield,
    wariness: f32,
    /// The kill arm and its carry — the fight's wounds, or a slaughter's part body. See
    /// [`KillCarry`].
    kill: KillCarry,
    /// **Has this turn's Logistics regrowth already happened?** — `true` for a projection started
    /// in the middle of a turn ([`ProjectionStart::AfterRegrowth`]), so its first step is this
    /// turn's take and not a second regrowth of the same turn.
    regrown: bool,
}

/// **WHERE IN THE TURN A PROJECTION STARTS** — which decides whether its first step regrows.
///
/// Logistics regrows a source and Population takes from it, so a projection's step is
/// `regrow → take`. Started **between turns** (a seed, a query) the next thing that happens really
/// is a regrowth. Started **inside the turn**, from the source as the take is about to find it, the
/// regrowth has already happened: stepping it again credits one turn's growth twice over the
/// horizon, and a patch held at its floor read `0.94` food/turn against the `0.92` it paid.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ProjectionStart {
    /// Between turns — the first step regrows, as the next Logistics will.
    BeforeRegrowth,
    /// Between this turn's Logistics and its take — the first step is this turn's take.
    AfterRegrowth,
}

impl HuntProjection {
    /// Start a projection on a **private copy** of `herd` — the caller's live herd is never touched.
    pub fn new(herd: &Herd, fauna: &FaunaConfig) -> Self {
        let quarry = herd.clone();
        // Ecology and capacity cannot change under the projected take (the quarry is never
        // tamed/penned mid-run), so resolve them once, exactly as `systems::denial_forecast` does.
        let ecology = herd_ecology(&quarry, fauna);
        let capacity = herd_capacity(&quarry, fauna);
        // The species' yield vector — resolved once; the quarry is never re-speciated.
        let hunt_yield = herd_hunt_yield(&quarry, fauna);
        // **And so does the retreat** — [`herd_wariness`], the same stepped shape, so a fenced herd
        // breaks off `husbandry.pen_wariness ×` as often rather than not at all.
        let wariness = herd_wariness(&quarry, fauna);
        // **The FIGHT is resolved INSIDE the step, and it is the wounds that force that** (§4.2): a
        // sub-threshold party brings down nothing for several turns and then a whole animal, and a
        // projection that froze the first turn's answer would quote **zero forever** for exactly the
        // parties the accumulator exists to serve. **`None` AT A PEN** ([`herd_fight_stage`]).
        let kill = KillCarry::new(&quarry, fauna);
        Self {
            quarry,
            ecology,
            capacity,
            hunt_yield,
            wariness,
            kill,
            regrown: false,
        }
    }

    /// The projected herd as the last step left it — its stock, its wounds, its growth. A reader
    /// measuring a settled source over many steps reads the stock off this.
    pub fn herd(&self) -> &Herd {
        &self.quarry
    }

    /// [`Self::new`], started at `start` in the turn — see [`ProjectionStart`].
    pub fn starting(herd: &Herd, fauna: &FaunaConfig, start: ProjectionStart) -> Self {
        Self {
            regrown: start == ProjectionStart::AfterRegrowth,
            ..Self::new(herd, fauna)
        }
    }

    /// **Step one turn — Logistics regrowth, then the Population take by `workers`.** `None` is the
    /// loop's own `break`: the herd has gone extinct, or the source is spent (nothing standing above
    /// the floor and no standing yield either). A `Some` with a zero take is an honest wait turn.
    #[allow(clippy::too_many_arguments)] // the take's full context, per turn
    pub fn step(
        &mut self,
        fauna: &FaunaConfig,
        per_worker_biomass_capacity: f32,
        party: &HuntingParty,
        output_multiplier: f32,
        workers: f32,
        floor: f32,
    ) -> Option<ProjectedHuntTurn> {
        let quarry = &mut self.quarry;
        // **`workers` IS THE TAKE CREW** (`docs/plan_standing_upkeep.md` §2.2) — the same term
        // `systems::hunt_take` is paid at, so the projection and the take stay one model.
        let collection = herd_collection(quarry, fauna, workers, per_worker_biomass_capacity);
        // **The party's REACH, in animals** — how many it can bring into contact this turn
        // (`docs/plan_hunt_through_combat.md` §2). **A PEN HAS ONE TOO**: [`herd_engage_rate`]
        // folds `husbandry.pen_engage_gain` in and hands the wild rate back on an un-penned herd.
        let reach = animals_engaged(workers, herd_engage_rate(quarry, fauna, party.drives_known));
        // Logistics: regrow first (sets `quarry.biomass_before_regrowth`, then grows
        // `quarry.biomass`) — unless this turn's regrowth already happened ([`ProjectionStart`]),
        // in which case this turn's growth is already standing and `growth_this_turn` reads it.
        //
        // **A between-turns first step also takes last turn's predation**, exactly as
        // [`next_turns_quarry`] does (one helper), so the row's forecast and the crew curve read
        // the same stock. `regrow_biomass` zeroes the stamp on the clone, so only the first step
        // carries it; an `AfterRegrowth` start reads the turn's real post-predation stock.
        if !std::mem::take(&mut self.regrown) {
            let predated_last_turn = quarry.predator_eaten_this_turn.max(0.0);
            regrow_biomass(quarry, fauna);
            subtract_forecast_predation(quarry, predated_last_turn, fauna);
        }
        if quarry.biomass <= self.ecology.extinction_floor * self.capacity {
            return None; // `advance_herds` would despawn it here — the herd is gone.
        }
        // Population: the SMOOTH per-turn take (unquantised), capped by the crew's throughput, by
        // what the party can reach, and by the standing stock — **the same bound the take uses**
        // ([`hunt_take_room`]), on the meat side of the standing split. See
        // [`project_realized_hunt`] for why the engagement cap belongs here and the rounding does
        // not.
        let rate = hunt_take_room(
            floor,
            quarry.biomass,
            self.capacity,
            quarry.growth_this_turn(),
        ) * quarry.meat_take_fraction();
        // **Engagement, then the retreat, then the fight** — the take's three stages in the take's
        // order, at **every rung**. The reach is clamped by what the herd can spare *before* the
        // retreat ([`animals_affordable`]), because the retreat keeps a fraction of whatever it is
        // handed. The fight is resolved on **every way the retreat can come out** and averaged
        // ([`expected_kill_over_retreat`]) — never on the retreat's mean, which over-reads the take
        // (see [`retreat_outcomes`]) — and the expected bodies are banked into whole ones through
        // the kill arm's own carry.
        let brought_down = {
            let expected = expected_kill_over_retreat(
                Contact {
                    reach,
                    engaged: reach.min(animals_affordable(rate, quarry.body_mass)),
                },
                self.wariness,
                workers,
                party,
                self.kill.quarry(),
                quarry.wounds,
                EngagementQuantum::WholeAnimals,
            );
            self.kill.land(expected)
        };
        // **AND THE OTHER HALF OF THE SPLIT** — the milk, eggs and down the same herd pays for
        // standing there, at this turn's head count.
        let standing_provisions = herd_standing_provisions(quarry, fauna) * output_multiplier;
        // **The SOURCE-side offer is what decides whether the run is over** — the stock standing
        // above the floor. A zero take is not proof the source is spent (damage carries between
        // turns), so only a spent source breaks; and **a committed herd is not a spent one**, so
        // both halves have to be nothing before the run is over.
        let offered = rate.min(quarry.biomass).max(0.0);
        if offered <= REALIZED_PROJECTION_TAKE_EPSILON
            && standing_provisions <= crate::fauna_config::NO_STANDING_YIELD
        {
            return None; // the source is spent — stop before diluting the average with dead turns.
        }
        // **The live take's own quantiser** ([`quantise_animal_take`], the call `systems::hunt_take`
        // makes): the bodies the fight brought down, bounded by what the packs seat. **The herd loses
        // every animal KILLED and the crew keeps every animal killed** — every hunt keeps the whole
        // kill, so the projected herd and the live one lose and bank the same carcass.
        let take = quantise_animal_take(
            collection,
            quarry.body_mass,
            brought_down,
            EngagementStop::WhenPackFull,
        );
        quarry.biomass -= take.killed_biomass();
        let kept_biomass = take.killed_biomass();
        // **Both products are projected from the same simulated take**, so the steady trade
        // headline can never drift from the steady food one (`docs/plan_hunt_yield_model.md` §9).
        let yields = self
            .hunt_yield
            .apply(kept_biomass, output_multiplier)
            .plus(YieldAccounts {
                provisions: standing_provisions,
                // **Neither half of an animal's yield pays fodder** — the second account is the plant
                // web's, exactly as [`crate::fauna_config::HuntYield::apply`] states for the meat side.
                fodder: 0.0,
            });
        Some(ProjectedHuntTurn {
            biomass: kept_biomass,
            yields,
        })
    }
}

/// **WHEN the food lands for a hunt source — a FORWARD PROJECTION *with* the whole-animal
/// quantisation.** The discrete sibling of [`project_realized_hunt`]: the same forward simulation,
/// from the same herd state, under the same policy and crew — but run through
/// [`quantise_animal_take`] as the real take path is, recording what is delivered on each projected
/// turn.
///
/// Returns exactly `horizon` entries: **index `i` is the food delivered `i + 1` turns from now**, and
/// `0.0` is an honest *wait* turn (the herd could not yet spare a whole body), not a missing reading.
/// A source whose room clears a body every turn — fast game, and most pens — simply has a positive
/// value in every slot, which the client draws as a solid run.
///
/// # Why this and `realized` are two functions, not one
///
/// Rounding to whole animals decides *when* one lands, never *how much* lands over the window — so
/// `realized` omits it to get the smooth average directly, and this keeps it to get the timing. Their
/// totals agree: `Σ arrivals ≈ realized × horizon`, up to the partial body still standing at the end.
///
/// # Where it starts
///
/// From the herd's **real current biomass**, which since the harvest floor *is* the accumulator: the
/// wait between kills is the stock climbing back over one `body_mass` above the floor, so a herd six
/// turns into rebuilding a mammoth's worth of room delivers on turn 1, not turn 7. Callers pass the
/// **post-take** state so slot 0 is the *next* delivery rather than the one this turn already paid.
///
/// Simulated on a private clone (the caller's herd is never touched) through the same shared helpers
/// the take path uses ([`regrow_biomass`], [`hunt_take_room`], [`quantise_animal_take`],
/// [`resolve_hunt_fight`], [`HuntYield::apply`], [`herd_ecology`]/[`herd_capacity`]) —
/// **no second copy of the take math**, so the schedule is what the sim will really pay.
// Same shape as its `realized` sibling — the projection needs the full take context.
#[allow(clippy::too_many_arguments)]
pub fn project_arrivals_hunt(
    herd: &Herd,
    fauna: &FaunaConfig,
    per_worker_biomass_capacity: f32,
    // The party doing the hunting — the schedule runs the same fight the take does.
    party: &HuntingParty,
    output_multiplier: f32,
    workers: f32,
    floor: f32,
    horizon: u32,
) -> Vec<f32> {
    // `LaborConfig::validate` pins `horizon > 0`; a zero horizon yields an empty schedule, which the
    // client reads as "no data" exactly like an unprojected row.
    let mut schedule = vec![0.0_f32; horizon as usize];
    // The projection runs on a private copy. Ecology and capacity cannot change under the projected
    // take (the quarry is never tamed/penned mid-run), so resolve them once — as `project_realized_hunt`
    // and `systems::denial_forecast` both do.
    let mut quarry = herd.clone();
    let ecology = herd_ecology(&quarry, fauna);
    let capacity = herd_capacity(&quarry, fauna);
    // The species' yield vector — resolved once; the quarry is never re-speciated mid-projection.
    let hunt_yield = herd_hunt_yield(&quarry, fauna);
    // The party's **reach** — constant for the run, since the crew does not change size
    // mid-projection and the quarry is never re-speciated. The escapement clamp and the retreat that
    // follows it are not constant, so they sit in the loop below — see the twin in
    // `project_realized_hunt`.
    // **`workers` IS THE TAKE CREW** (`docs/plan_standing_upkeep.md` §2.2) — the same term
    // `systems::hunt_take` is paid at, so the projection and the take stay one model. A build on
    // this herd is its own allocation with its own hands and scales nothing here.
    //
    // **The keepers' handling on a pen** — [`herd_engage_rate`], which folds the pen gain in and
    // hands the wild rate back on an un-penned herd, so the twin in [`project_realized_hunt`] and
    // this one read one term at every rung. [`herd_wariness`] beside it is the retreat's own rung
    // seam, the same stepped shape.
    let reach = animals_engaged(
        workers,
        herd_engage_rate(&quarry, fauna, party.drives_known),
    );
    let wariness = herd_wariness(&quarry, fauna);
    // **The fight is resolved PER TURN, not once for the run**, because its wounds accumulate
    // (§4.2): a sub-threshold party lands nothing for several turns and then a whole animal, and that
    // pulse is exactly what this schedule exists to draw. Only the quarry's *body* is constant.
    // A forecast draws nothing, so the seed is inert (see [`FORECAST_FIGHT_SEED`]).
    // **`None` AT A PEN** ([`herd_fight_stage`]) — the projection runs the same kill arm the turn
    // does, so a pen projects a slaughter exactly as it resolves one.
    let mut kill = KillCarry::new(&quarry, fauna);
    let collection = herd_collection(&quarry, fauna, workers, per_worker_biomass_capacity);
    for slot in schedule.iter_mut() {
        // Logistics: regrow first (sets `quarry.biomass_before_regrowth`, then grows `quarry.biomass`).
        regrow_biomass(&mut quarry, fauna);
        if quarry.biomass <= ecology.extinction_floor * capacity {
            break; // `advance_herds` would despawn it here — the herd is gone, nothing more arrives.
        }
        // Population: the real take path, quantised to whole animals.
        //
        // **The completion test is the extinction floor ALONE — deliberately NOT the realized
        // projection's `take <= EPSILON` break.** There, a zero take means the source is spent and
        // would dilute an average; here a zero take is a *wait* turn, which is the entire mechanic
        // this schedule exists to show. Breaking on it would truncate every big-game schedule at its
        // first gap.
        // **ONE PATH AT EVERY RUNG.** The pen's separate managed arm — no bank, no policy axis, no
        // engagement bound — is retired with the model: a rung may change production, no rung changes
        // the draw.
        let carried = {
            // A wild/pastoral herd hands over the stock standing above its stance's floor, rounded to
            // whole animals — the `systems::hunt_take` sequence, helper for helper.
            // The meat side of the standing split, exactly as the live take and the realized
            // projection carry it.
            let ceiling =
                hunt_take_room(floor, quarry.biomass, capacity, quarry.growth_this_turn())
                    * quarry.meat_take_fraction();
            // Engagement clamped by what the herd can spare, **then** the retreat, then the fight —
            // the take's order at **every rung**, because the retreat keeps a fraction of whatever
            // it is handed and clamping after it would quote a take off a bigger party than the one
            // the sim sends ([`animals_affordable`]). The fight is averaged over the retreat's
            // outcomes and banked into whole bodies exactly as the realized twin does
            // ([`HuntProjection::step`]), so the two readings count the same animals.
            let brought_down = {
                let expected = expected_kill_over_retreat(
                    Contact {
                        reach,
                        engaged: reach.min(animals_affordable(ceiling, quarry.body_mass)),
                    },
                    wariness,
                    workers,
                    party,
                    kill.quarry(),
                    quarry.wounds,
                    EngagementQuantum::WholeAnimals,
                );
                kill.land(expected)
            };
            let take = quantise_animal_take(
                collection,
                quarry.body_mass,
                brought_down,
                EngagementStop::WhenPackFull,
            );
            quarry.biomass -= take.killed_biomass();
            take.killed_biomass()
        };
        // **Milk lands every turn, meat lands in lumps** — which is exactly what this schedule
        // exists to show, so the standing half is added to each slot rather than averaged into
        // one. A fully-committed herd reads a flat run instead of a row of zeros.
        *slot = hunt_yield.apply(carried, output_multiplier).provisions
            + herd_standing_provisions(&quarry, fauna) * output_multiplier;
    }
    schedule
}

/// **Which point of a take's distribution a forecast reads** — both over the retreat's discrete
/// outcomes ([`retreat_outcomes`]), so the middle and the edges describe one distribution.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum TakeReading {
    /// The probability-weighted mean, at the fight's expected draw — [`TakeRange::likely`].
    Mean,
    /// The quantile at the normal-CDF probability of `sigmas`, at the fight's own `sigmas` draw —
    /// [`TakeRange::low`] / [`TakeRange::high`].
    Edge { sigmas: f32 },
}

/// **What the source hands over, and what of it the crew keeps** — `(production, actual)`, the pair
/// [`forecast_expected_take`] and [`forecast_source_yield`] both need, resolved once so the take and
/// the waste can never be computed against different productions.
///
/// **`production` is what the source ACTUALLY GIVES UP this turn, not what it could offer** — and on a
/// quantised source those differ, which is the whole point of splitting this out (slice 8):
/// - **Continuous**: `production` is the policy ceiling. What the crew can't gather stays standing.
/// - **Quantised**: `production` is the **biomass of the animals killed**, not the escapement the herd
///   *could* have spared. An animal you didn't kill was never produced — it is still alive. So a lone
///   hunter on a fresh mammoth herd reports `production = 800` (one mammoth) and wastes 760, **not**
///   `production = 6000` (the whole escapement) wasting 5960, which would be a nonsense reading of a
///   herd standing peacefully on the range.
///
/// That keeps `wasted = production − actual` — slice 7's one formula — meaning exactly one thing at
/// every rung: *food this source gave up that the crew did not bring home*. On the drawn-down plant
/// rungs it stays in the stock and regrows; on an animal rung every kill is kept, so it is `0`.
///
/// **`reading` decides WHICH point of the take's distribution this is** — its mean over the
/// retreat's outcomes, or one edge of the reported range (§6.4), read by [`retreat_band_edge`] off
/// the same outcomes. See [`TakeReading`].
fn forecast_production_and_take_at(
    forecast: &SourceYieldForecast,
    workers: f32,
    floor: f32,
    reading: TakeReading,
) -> (YieldAccounts, YieldAccounts) {
    match reading {
        // The take's MEAN over the retreat — never the take at the retreat's mean, which the fight's
        // clamp and the whole-body floor both move.
        TakeReading::Mean => forecast_take_outcomes(forecast, workers, floor, HuntDraw::EXPECTED)
            .iter()
            .fold(
                (YieldAccounts::ZERO, YieldAccounts::ZERO),
                |(production, actual), outcome| {
                    (
                        production.plus(outcome.production.scale(outcome.probability)),
                        actual.plus(outcome.actual.scale(outcome.probability)),
                    )
                },
            ),
        // One edge of the band — the same outcome carries both halves of the pair, so
        // `production − actual` stays one outcome's waste.
        TakeReading::Edge { sigmas } => retreat_band_edge(
            forecast_take_outcomes(forecast, workers, floor, HuntDraw::Quantile { sigmas })
                .into_iter()
                .map(|outcome| (outcome.probability, outcome)),
            sigmas,
            |outcome| outcome.rank,
        )
        .map_or((YieldAccounts::ZERO, YieldAccounts::ZERO), |outcome| {
            (outcome.production, outcome.actual)
        }),
    }
}

/// **One way next turn's take can come out** — one retreat outcome, resolved through the kill arm,
/// the quantiser and both yield axes.
#[derive(Debug, Clone, Copy, PartialEq)]
pub(crate) struct ForecastTakeOutcome {
    /// The chance of this outcome.
    pub probability: f32,
    /// What the source gives up on this outcome — [`forecast_production_and_take_at`]'s first half.
    pub production: YieldAccounts,
    /// What the crew keeps on this outcome — its second half.
    pub actual: YieldAccounts,
    /// The take on the ratio axis, which is what a band edge ranks the outcomes by.
    pub rank: f32,
}

/// **Every outcome of next turn's take, with its probability** — the distribution
/// [`forecast_take_range`] reads its three numbers off, at the fight's `draw`.
///
/// A continuous source (the plant web) and a quantising source with no fight have one certain
/// outcome.
pub(crate) fn forecast_take_outcomes(
    forecast: &SourceYieldForecast,
    workers: f32,
    floor: f32,
    draw: HuntDraw,
) -> Vec<ForecastTakeOutcome> {
    // **`workers` IS THE TAKE CREW, and it is the only crew here** (`docs/plan_standing_upkeep.md`
    // §2.2): a build on this same source is its own allocation with its own hands, so a verb in
    // flight scales nothing about what these hunters carry. The `improvement` axis survives on this
    // signature because the *rung* still decides which ceiling the source offers, not because it
    // prices the crew.
    let collection = forecast.per_worker_yield.scale(workers);
    // The assignment's ceiling at its floor. Undipped: the source offers what stands above the floor
    // whether the crew is harvesting it or building on it.
    let ceiling = forecast.ceiling_at(floor);
    // **The animal count is taken on ONE axis and then valued in both.** `quantise_animal_take`
    // divides by the quantum, so it must run on a component whose per-biomass rate is positive —
    // `Provisions` for every edible species (bit-identical to the pre-#337 arithmetic), `TradeGoods`
    // for a wolf, whose food quantum is `0` and would make `floor(x / 0)` an infinity. The count is
    // the same number on either axis (a ratio is unit-free), so `rescaled_to` carries it back into
    // the other currency without re-running the quantiser or re-deriving the mix.
    match forecast
        .quantises()
        .then(|| forecast.ratio_axis())
        .flatten()
    {
        Some(axis) => {
            let quantum = forecast.body_mass_yield;
            // **What this crew can bring into contact in a turn** — a party's stalking reach on a
            // wild herd, the keepers' handling rate on a pen; one term either way, because
            // [`herd_engage_rate`] is what fills [`SourceYieldForecast::engage_rate`] at both rungs.
            let reach = animals_engaged(workers, forecast.engage_rate);
            // **Whole bodies down → what the source gave up and what the crew kept**, valued on
            // both axes.
            let pair_for = |brought_down: f32| {
                let take = quantise_animal_take(
                    // **A larder is not carried home** ([`SourceYieldForecast::larder`]), **and a
                    // camp kill is not hauled** ([`SourceYieldForecast::camp_kill`]) — the same
                    // infinity `herd_collection` hands the take path, so the preview and the turn
                    // agree about whether the sled is a bound at all.
                    if forecast.larder || forecast.camp_kill {
                        NO_CARRY_BOUND
                    } else {
                        collection.component(axis)
                    },
                    quantum.component(axis),
                    brought_down,
                    EngagementStop::WhenPackFull,
                );
                ForecastTakeOutcome {
                    probability: CERTAIN_OUTCOME,
                    production: quantum.rescaled_to(axis, take.killed_biomass()),
                    actual: quantum.rescaled_to(axis, take.killed_biomass()),
                    rank: take.killed_biomass(),
                }
            };
            // **Each source runs the stages ITS take path runs, and no others** — that is the whole
            // of `forecast == actual` on this web (`.claude/rules/core_sim/yield-forecast.md`), so
            // the fork is on the fight the forecast carries rather than on a rung read here.
            match &forecast.fight {
                // **Engagement, then retreat, then the fight** — the same three stages in the same
                // order `systems::hunt_take` runs (`docs/plan_hunt_through_combat.md` §1), through
                // the same helpers. The forecast cannot *draw* the retreat, so it reads the
                // retreat's whole distribution instead of guessing a seed (see [`HuntDraw`]); the
                // wariness is the quarry's own, off the fight the forecast already carries.
                Some((party, quarry)) => {
                    // **Restraint is free, and the forecast has to say so too** — the escapement
                    // floor bounds what the party *goes after*, exactly as `systems::hunt_take`
                    // bounds it (§1). Clamping here rather than leaving it to the quantiser is what
                    // keeps the retreat running on the same population the take retreats; see
                    // [`animals_affordable`]. Both terms are read on `axis`, and an animal count is a
                    // ratio, so the currency cancels.
                    let engaged = reach.min(animals_affordable(
                        ceiling.component(axis),
                        quantum.component(axis),
                    ));
                    let outcomes =
                        party.stayer_outcomes(Contact { reach, engaged }, quarry.profile.wariness);
                    // **The same kill arm the take runs** — a fight, or the pen's slaughter. A
                    // forecast that fought a pen the turn does not would be exactly the
                    // forecast-vs-actual split `yield-forecast.md` forbids. Whole bodies, off the
                    // herd's own wounds: this is next turn's take, not a rate.
                    let kill_stage = QuarryFight {
                        fenced: if forecast.slaughters {
                            WHOLE_HERD_FENCED
                        } else {
                            quarry.fenced
                        },
                        ..*quarry
                    };
                    let kills = OutcomeKills::resolve(
                        &outcomes,
                        workers,
                        party,
                        Some(&kill_stage),
                        quarry.wounds,
                        draw,
                    );
                    outcomes
                        .iter()
                        .map(|outcome| ForecastTakeOutcome {
                            probability: outcome.probability,
                            ..pair_for(kills.whole(outcome.stayed))
                        })
                        .collect()
                }
                // **UNREACHABLE BY CONSTRUCTION SINCE §4.9 item 12b**, and named rather than
                // resolved: every *quantising* source on the animal web carries a fight now — the
                // pen's exemption is retired — and the only `fight: None` producer left is the plant
                // web, which does not quantise and therefore takes the continuous arm below.
                //
                // Not an `unreachable!()`: a test fixture may legitimately assemble a quantising
                // forecast with no party in it, and the honest answer to *"how many animals did a
                // source with no fight bring down"* is none, not a panic.
                None => vec![pair_for(NO_QUANTISED_SOURCE_WITHOUT_A_FIGHT)],
            }
        }
        // Continuous (every plant source): component-wise, because both operands are the same biomass
        // through the same rates, so the two components agree on which side binds.
        None => {
            let actual = collection.min(ceiling);
            vec![ForecastTakeOutcome {
                probability: CERTAIN_OUTCOME,
                production: ceiling,
                actual,
                rank: actual.provisions,
            }]
        }
    }
}

/// **WHAT A CREW ON THIS HERD OWES FOR ITS KEEPING** — the rung it holds and its stamped bill, or
/// `None` when the herd claims no keeping (a wild herd, a meter at zero with nothing declared).
/// The one reading the seed, the crew curve and the compose-sheet query strike a prospective crew's
/// keeping hands from ([`crate::systems::prospective_keep_hands`], `docs/plan_site_crews.md` §2.2).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CrewKeeping {
    pub rung: RungId,
    pub demand: f32,
}

/// [`CrewKeeping`] for `herd`, the verb resolved off `declared` exactly as the turn resolves it.
///
/// ⛔ **THE DEMAND IS THE LIVE ONE, AT THE STATE THE NEXT TURN WILL FIND** — never the stamped bill
/// (`upkeep_demanded`). The stamp is struck before a turn's build accrual and stands until the next
/// turn's Logistics clears it, so between turns it describes the position the LAST turn started
/// from: a Cultivate in flight, or a pen that has just completed, would be quoted the old rung's bill
/// while the next turn bills the risen one. A quote is always about the next turn.
pub fn herd_crew_keeping(
    herd: &Herd,
    fauna: &FaunaConfig,
    ladder: &LadderConfig,
    declared: Option<RungId>,
) -> Option<CrewKeeping> {
    herd_claims_keeping(herd, ladder, herd_build_verb(herd, ladder, declared)).then(|| {
        CrewKeeping {
            rung: herd.standing().held,
            demand: herd_upkeep_demand(herd, fauna, ladder),
        }
    })
}

/// **[`herd_crew_keeping`] FOR A QUOTE BETWEEN TURNS** — read off the herd as the next turn's take
/// will find it ([`next_turns_quarry`]): a herd's bill rides its head count
/// ([`herd_keeper_load`]), so the Logistics regrowth the next turn runs first moves the bill the
/// turn settles. Every surface that quotes a crew before its turn reads this; the turn's own claim,
/// already past its regrowth, reads [`herd_crew_keeping`] directly.
pub fn herd_crew_keeping_next_turn(
    herd: &Herd,
    fauna: &FaunaConfig,
    ladder: &LadderConfig,
    declared: Option<RungId>,
) -> Option<CrewKeeping> {
    herd_crew_keeping(&next_turns_quarry(herd, fauna), fauna, ladder, declared)
}

/// **The hands a crew of `crew` spends keeping first** — `NO_HANDS` with nothing to keep.
pub fn crew_keep_hands(
    keeping: Option<CrewKeeping>,
    equipment: &crate::equipment_config::EquipmentConfig,
    band_kit: &crate::components::BandEquipment,
    crew: u32,
) -> f32 {
    keeping.map_or(NO_HANDS, |keeping| {
        crate::systems::prospective_keep_hands(
            equipment,
            band_kit,
            keeping.rung,
            keeping.demand,
            crew,
        )
    })
}

/// **THE ROW'S WHOLE NEEDED CREW** — the hands its take needs plus the hands its keeping spent
/// (`docs/plan_site_crews.md` §4). A site's row is one crew with one stepper that keeps first and
/// takes with the rest, so `workers > workers_needed` stays the overstaffing signal only if the
/// count carries both halves. `take_needed` is the take activity's own inversion; `keep_hands` is
/// fractional, so the sum is rounded up to whole workers. A row that keeps nothing is unchanged.
pub fn crew_needed_with_keeping(take_needed: u32, keep_hands: f32) -> u32 {
    if keep_hands <= NO_HANDS {
        return take_needed;
    }
    (take_needed as f32 + keep_hands).ceil() as u32
}

/// Compose the **seeded** `SourceYield` telemetry row for a source from its pre-commit forecast —
/// what the source *will* pay next turn under this staffing/policy, written at assign time so the
/// map annotation and the band panel never show `+0.00` for an assignment that has simply not been
/// resolved yet. Mirrors the rows `advance_labor_allocation` writes:
/// - `actual` = [`forecast_expected_take`],
/// - `sustainable` = the caller's MSY-based sustainable rate (`sustainable_yield × provisions ×
///   output_multiplier`, the same value the resolution path records) — except a **`managed`** source
///   (a rung-3 Field / Pen), whose harvest never draws the stock down, so `sustainable == actual`
///   (no ⚠), exactly as the Field/corral arms record it,
/// - `wasted` = the uncollected signal ([`forecast_production_and_take_at`]): the production the crew
///   could not carry home,
/// - `workers_needed` = **the row's whole needed crew** — the hands its keeping spends plus the
///   hands to haul the offer ([`crew_needed_with_keeping`], `docs/plan_site_crews.md` §4), the take
///   half inverted by the per-worker throughput (a ratio, so provisions-space matches the
///   resolution path's biomass-space result). It was `source_crew_needed(standing, take)`, a `max` blending a
///   herding headcount with a hauling one and a build's staffing floor, because one crew did every
///   job on a source and the row had one number to give. **Each activity is staffed on its own row
///   now** — the take on the source, the keeping and the building on the band
///   (`docs/plan_standing_upkeep.md` §2.5) — so each answers in its own unit,
/// - `overdraws` = whether this policy draws the stock below what it sustains — the ⚠
///   ([`SourceYield`]). **The caller hands it in already answered**, because the answer needs the
///   source's own growth curve and the two webs' curves are different functions: the animal web
///   answers through [`hunt_take_overdraws`], the plant web through
///   `forage::forage_take_overdraws`, and both of those are one call to
///   [`crate::components::take_overdraws`]. This function only applies the `managed` veto below.
///
/// **`managed` is rung 3 only** (slice 7): it marks "this source's harvest cannot overdraw", and only
/// the rungs you own qualify. A *tended* patch is still a wild stand on a better curve — it draws
/// down and can be over-farmed — so it takes the ordinary branch, ⚠ and all.
///
/// Every signal is computed for **every** rung, from the one expected take: the rung-kinds differ in
/// what their ceilings mean, never in whether the crew has to carry the food home.
#[allow(clippy::too_many_arguments)] // one row's worth of yield context — bundling it would just move the noise
pub(crate) fn forecast_source_yield(
    forecast: &SourceYieldForecast,
    sustainable: f32,
    managed: bool,
    // **The row's whole crew**, which the take-crew inversion below clamps to — persons.
    workers: u32,
    // **The hands that take** — the crew less the hands its keeping spent
    // (`docs/plan_site_crews.md` §2.1). Fractional; the take is linear in it.
    take_hands: f32,
    floor: f32,
    realized: f32,
    arrivals: Vec<f32>,
    // **THE ⚠, already answered** by the source's own web through
    // [`crate::components::take_overdraws`] — intent *and* the crew's ability to get there. This
    // function cannot re-derive it: the ability half reads a growth curve, and there are two of them.
    overdraws: bool,
    // How wide a band to report around the expected take (`combat_config.forecast_range_sigmas`) —
    // a **readout width**: nothing the sim resolves reads it, so it cannot move an animal.
    range_sigmas: f32,
) -> SourceYield {
    // **The row's scalars are the range's MIDDLE.** A telemetry row states one figure; the
    // distribution it sits in rides beside it as `range` (`docs/plan_hunt_through_combat.md` §6.4),
    // and on the shipped roster the three readings are the same number bit-for-bit.
    let range = forecast_take_range(forecast, take_hands, floor, range_sigmas);
    let (production, actual) =
        forecast_production_and_take_at(forecast, take_hands, floor, TakeReading::Mean);
    // **THE STANDING HALF, ADDED ONCE AND AFTER THE TAKE IS RESOLVED**
    // (`docs/plan_pen_standing_yield.md`). It is flat and worker-independent, so it is deliberately
    // absent from `production`, from `ceiling_at` and from `per_worker_yield` — see
    // [`SourceYieldForecast::standing_provisions`] for the three defects that would cause. What it
    // reaches is the four *readout* figures below: the row's total, its two-term split, its
    // sustainable line and both ends of its band.
    let standing = forecast.standing_provisions;
    // What ONE worker on this assignment moves — the whole `per_worker_yield`, because the take
    // crew is the only crew in the take. It was scaled by the retired build dip (and then by the
    // retired work budget's share); with the build staffed in its own right there is nothing left to
    // scale it by.
    SourceYield {
        // **The prospective split** — the hands this crew would spend keeping, its share of the
        // site's bill: everything the take does not use.
        keep_hands: (workers as f32 - take_hands).max(NO_HANDS),
        actual: actual.provisions + standing,
        // **THE SPLIT, ON THE PRE-COMMIT ROW TOO.** A seeded row is what the player reads on the
        // screen where they assign keepers, so a committed herd that quoted meat alone would say
        // *"this produces nothing"* about the very thing they are being asked to staff — and the
        // seed would then disagree with the row the turn resolves, which is the defect class this
        // arc exists to delete. Both terms are struck from the same forecast the take is, so
        // `meat + standing == actual` holds here exactly as it does on the resolved row.
        meat: actual.provisions,
        standing,
        // **The FEED currency, taken off the same take vector** (issue #449) — never a second
        // derivation. It is `0` today on both webs and for two different reasons: no animal pays
        // fodder at all, and the plant web's forecast is deliberately food-only
        // (`forage::plant_food_only`, the gap `PLANT_FODDER_FORECAST_NOT_YET_PROJECTED` names),
        // so a pre-commit row quotes no fodder until that projection lands. Reading the component
        // rather than writing a literal means it starts telling the truth the moment it does.
        fodder: actual.fodder,
        // **A pre-commit row quotes NO material, and that is a stated gap rather than a claim of
        // zero** (arc #527). Projecting materials needs the take in *biomass* — `credit_material_yield`
        // is paid off the whole kill, and this path resolves the take in currency space, where an
        // inedible species has no positive axis to count on. The **resolved** row does carry it
        // (`systems::labor` hands over exactly what the credit deposited), and the number a player
        // decides on rides the herd row's own `material_per_biomass` / `per_worker_material`, which
        // are rates and need no take at all.
        materials: Vec::new(),
        // The band `actual` sits in the middle of. Built from the SAME
        // `forecast_production_and_take_at`, three quantiles apart, so `low <= actual <= high` is a
        // property of the arithmetic rather than a clamp.
        // **The same flat term on BOTH ends**, which is what keeps `low <= actual <= high` a
        // property of the arithmetic: adding one constant to three ordered values preserves the
        // order. The milk is not a distribution — nothing about it is stochastic — so it widens
        // nothing, it shifts.
        range: YieldRange {
            low: range.low.provisions + standing,
            high: range.high.provisions + standing,
        },
        // **The standing half IS sustainable** — it is harvested without killing, so it is income
        // the source reproduces indefinitely. On a managed source this is `actual` and already
        // carries it; on a drawn-down one it joins the meat MSY, matching what the resolved Hunt
        // arm reports.
        sustainable: if managed {
            actual.provisions + standing
        } else {
            sustainable + standing
        },
        // The discrete twin of `realized`, from the same forward simulation run with the kill-credit
        // bank (`project_arrivals_hunt` / `project_arrivals_forage`) — also the caller's, for the same
        // reason: a pure function of the source state, so seed and resolved row agree.
        arrivals,
        // The steady headline: the forward-projected average food/turn over the next horizon turns
        // (`project_realized_hunt` / `project_realized_forage`), computed by the caller from the same
        // source state — a pure function of state, so the seed and the resolved row agree exactly.
        realized,
        eaten_fraction: 1.0,
        wasted: (production.provisions - actual.provisions).max(0.0),
        // **`workers_needed` IS THE TAKE ACTIVITY'S OWN COUNT — hands to haul the offer**
        // (`docs/plan_standing_upkeep.md` §2.2). It used to be `source_crew_needed(standing, take)`,
        // a `max` that blended a herding headcount, a hauling one and a build's staffing floor into
        // one number — because one crew did every job on a source and the row had one number to
        // give. **Each activity is staffed on its own row now** (`docs/plan_standing_upkeep.md`
        // §2.5), so each answers in its own unit: this one in haulers, the keeping's in
        // `upkeepWorkersNeeded`, and the building's on the band's own `builders` row. A `max` across
        // units was always the compromise a single allocation forced.
        //
        // The take side differs by whether the source is lumpy. A **whole-animal** (hunt) source uses
        // [`hunt_take_workers`] — the peak-drop crew that can both **reach** and **carry** the drop
        // the assignment's own escapement ceiling allows, which equals the client's
        // `_max_useful_workers`: `actual` is the quantised take — `0` on a wait turn for a slow
        // breeder whose room is lighter than one body — so inverting it collapses the count and
        // contradicts `wasted`. A **continuous** source (every plant patch/Field,
        // `body_mass_yield == 0`) is un-lumpy, so it keeps the ordinary overstaffing inversion.
        //
        // Both branches count on [`SourceYieldForecast::ratio_axis`] rather than on provisions: a
        // staffing count is a RATIO, and dividing a wolf's zero food take by its zero per-worker food
        // rate is the `0/0` the vector model exists to make impossible. Every edible species divides
        // exactly the numbers it divided before #337.
        workers_needed: crew_needed_with_keeping(
            match forecast.ratio_axis() {
                Some(axis) if forecast.quantises() => hunt_take_workers(
                    forecast.ceiling_at(floor).component(axis),
                    forecast.body_mass_yield.component(axis),
                    // **THE CARRY RATE THE TAKE WAS ACTUALLY BOUND BY** — [`NO_CARRY_BOUND`] where
                    // carry does not bind ([`SourceYieldForecast::larder`], the same flag
                    // [`forecast_production_and_take_at`] hands the quantiser two screens up), so the
                    // haul term drops out of the `max` and the keepers' handling crew answers alone.
                    // Inverting the sled here published *51 haulers* beside a five-keeper
                    // `huntUsefulWorkers` on the shipped penned aurochs: two surfaces, one question,
                    // opposite answers, for a haul that never happens.
                    if forecast.larder {
                        NO_CARRY_BOUND
                    } else {
                        forecast.per_worker_yield.component(axis)
                    },
                    // **The engagement term is the third unit** — `hunt_engage_workers` reads it exactly
                    // as `animals_engaged` does, so the crew inverts the bound the take was actually
                    // paid. On a pen that bound is the keepers' handling rate, so the term counts
                    // keepers; only the plant web's `f32::INFINITY` drops it entirely.
                    forecast.engage_rate,
                    // **The retreat, off THIS forecast's own party and quarry** — the same
                    // `stay_fraction` the take above was priced with, so the crew and the take can
                    // never be resolved at two different dispersions.
                    forecast
                        .fight
                        .as_ref()
                        .map_or(NO_RETREAT_STAGE_STAY, |(party, quarry)| {
                            party.stay_fraction(quarry.profile.wariness)
                        }),
                    // **The fight is a crew term too**, off the same party and quarry: a pen
                    // slaughters and so asks for none.
                    forecast
                        .fight
                        .as_ref()
                        .filter(|_| !forecast.slaughters)
                        .map_or(FightRate::NoFight, |(party, quarry)| {
                            FightRate::of(
                                party,
                                Some(quarry),
                                forecast.engage_rate * party.stay_fraction(quarry.profile.wariness),
                            )
                        }),
                ),
                Some(axis) => workers_needed_for_take(
                    actual.component(axis),
                    forecast.per_worker_yield.component(axis),
                    workers,
                ),
                // A source that yields nothing in either currency asks for no haulers.
                None => NO_CREW_ON_THIS_ACTIVITY,
            },
            workers as f32 - take_hands,
        ),
        // A **managed** source (rung 3 — a Field, a pen) takes at most its escapement MSY, so it
        // cannot overdraw whatever the dial and the crew say.
        overdraws: !managed && overdraws,
    }
}

/// The assign-time yield telemetry seed for a **Hunt** source: what staffing `herd` with `workers`
/// hunters under `policy` will pay next turn, in the same shape the Hunt arm of
/// `advance_labor_allocation` records after the take. Reuses `hunt_forecast` (hence `hunt_take`'s own
/// ceiling/conversion helpers) and the shared MSY `sustainable_yield`, so the seed is exactly the
/// number the turn then produces — no jump. The plant mirror is `forage::forage_source_yield_preview`.
// The seed composes the whole telemetry row, so it carries the full take context (see the sibling
// `project_realized_hunt`).
#[allow(clippy::too_many_arguments)]
pub fn hunt_source_yield_preview(
    herd: &Herd,
    fauna: &FaunaConfig,
    per_worker_biomass_capacity: f32,
    // The band's own party — kit and tuning — so the seed resolves the fight the turn will.
    party: &HuntingParty,
    output_multiplier: f32,
    workers: u32,
    // **The hands this crew spends keeping the herd first** (`docs/plan_site_crews.md` §2.2) —
    // [`crate::systems::prospective_keep_hands`] for a kept herd, [`NO_HANDS`] for one that owes
    // nothing. The take is quoted on the rest.
    keep_hands: f32,
    floor: f32,
    realized_horizon: u32,
    arrivals_horizon: u32,
    // `combat_config.forecast_range_sigmas` — how wide a band the seeded row reports around its
    // expected take (`docs/plan_hunt_through_combat.md` §6.4). Last, matching the forage twin.
    range_sigmas: f32,
    // **A camp kill** — the herd stands within `band_work_range` and no party is posted, so nothing
    // is hauled and the pack bounds nothing ([`SourceYieldForecast::camp_kill`]).
    camp_kill: bool,
) -> SourceYield {
    let take_hands = (workers as f32 - keep_hands).max(NO_HANDS);
    let mut forecast = hunt_forecast(
        herd,
        fauna,
        per_worker_biomass_capacity,
        party,
        output_multiplier,
    );
    forecast.camp_kill = camp_kill;
    // The carry the KILL is bounded by — unbounded for a camp kill, the sled for a posted one. The
    // staffing plan (`workers_needed`) is struck off the real carry by the caller, deliberately.
    let kill_carry = kill_carry_rate(camp_kill, per_worker_biomass_capacity);
    let sustainable = herd_hunt_yield(herd, fauna)
        .apply(
            sustainable_yield(
                herd.biomass,
                herd_capacity(herd, fauna),
                &herd_ecology(herd, fauna),
            ),
            output_multiplier,
        )
        .provisions;
    // The steady headline is the forward projection from THIS herd state — the same computation the
    // resolved Hunt arm runs. A seed is struck between turns, so its first step regrows; the resolved
    // arm reads the herd after that regrowth and starts one step later in the same trajectory.
    let realized = project_realized_hunt(
        herd,
        fauna,
        kill_carry,
        party,
        output_multiplier,
        take_hands,
        floor,
        realized_horizon,
        ProjectionStart::BeforeRegrowth,
    );
    // The discrete twin, from the same herd state: when each of the next `arrivals_horizon` deliveries
    // lands, bank and all.
    let arrivals = project_arrivals_hunt(
        herd,
        fauna,
        kill_carry,
        party,
        output_multiplier,
        take_hands,
        floor,
        arrivals_horizon,
    );
    // **The herder term no longer rides `workers_needed`** — a keeping crew and a hauling crew are
    // different jobs in different units, and each activity states its own count now
    // (`docs/plan_standing_upkeep.md` §2.2). `herders_needed` keeps its own wire field
    // (`HerdTelemetryState::herdersNeeded`, with the ownership-independent
    // `herdersNeededIfManaged` beside it) and is untouched by this row.
    forecast_source_yield(
        &forecast,
        sustainable,
        herd.is_corralled(),
        workers,
        take_hands,
        floor,
        realized.provisions,
        arrivals,
        // The ⚠, off this herd's own curve and this party's own reach — see [`hunt_take_overdraws`].
        hunt_take_overdraws(
            herd,
            fauna,
            herd.biomass,
            kill_carry,
            party,
            take_hands,
            floor,
        ),
        range_sigmas,
    )
}

/// **THE biomass a hunt may take from a herd this turn** — **constant escapement**. The animal web's
/// half of `docs/plan_harvest_floor.md` §1, and the exact twin of
/// `forage::forage_escapement_ceiling`:
///
/// ```text
/// max(0, B − floor·K)
/// ```
///
/// | floor | herd |
/// |---|---|
/// | `0.50` = [`MSY_BIOMASS_FRACTION`] | settles ON `K/2`, the most productive biomass |
/// | `0.30` | drawn down, still above the Allee brink |
/// | `0.15` = `ecology.collapse_fraction` | drawn to the brink; depensation finishes it |
/// | `0` | the whole stock — under `extinction_floor`, and gone |
///
/// **THE BUILD DIP IS NOT HERE — it multiplies the CREW** (`docs/plan_harvest_floor.md` §3.1). See
/// `forage::forage_escapement_ceiling` for why: dipping the ceiling made a deep floor build for
/// free, because a fraction of a bigger stock still filled the crew's baskets.
///
/// # It is a STOCK, not a rate — which is why the kill-credit bank left this path
///
/// The four stances used to be four ascending **multiples of MSY** banked into
/// [`Herd::hunt_credit`] until the bank cleared one `body_mass`. A ceiling that is already a
/// *stock* must not be banked: adding it to an accumulator would offer the herd's whole surplus
/// **plus everything it had already handed over**, compounding a quantity that was never a flow. So
/// [`crate::systems::hunt_take`] neither reads nor advances `hunt_credit`, and the accumulator the
/// bank provided is the herd's **own standing biomass**: a mammoth held at floor `0.5` regrows
/// ~120/turn against an 800 body mass, so `B − 0.5·K` crosses one body after ~7 turns and
/// [`quantise_animal_take`] pays exactly the wait-then-one pulse the bank used to produce. Same
/// cadence, one fewer piece of state.
///
/// **There are no arms at all any more.** "Take everything" was once its own branch, because it was a
/// stock while the other three stances were rates; it is now simply `floor = 0` of the one
/// expression, which is what let the stance axis be replaced by the number it always stood for.
///
/// # `r`-INDEPENDENT — no ecology, no `FaunaConfig`, and that is structural
///
/// The escapement room does not depend on how fast the herd breeds ([`escapement_ceiling`]), so this
/// function cannot reach the growth curve at all: dropping the `ecology` + `fauna` parameters is what
/// makes *"the take never depends on `r`"* a property of the signature rather than a rule to
/// remember. [`sustainable_yield`] survives for **telemetry only** — the overdraw ⚠ and the
/// investment-payoff projections — and no take path may call it.
///
/// # It reads the CURRENT biomass
///
/// Not [`Herd::biomass_before_regrowth`]. That subtlety existed because a constant *catch* evaluated
/// after Logistics regrowth takes more than the stock grew, leaking a below-`K/2` herd down;
/// constant escapement has no such leak — `B_now − floor·K` is exactly the stock standing above the
/// floor, whenever it is measured.
///
/// `carrying_capacity` is **the herd's own**, resolved by [`herd_capacity`] — never the caller
/// reaching for `herd.carrying_capacity` past the seam.
///
/// `floor` is the **assignment's**, a fraction of `K` in `0.0..=1.0`
/// ([`crate::components::floor_is_valid`], enforced at the command boundary). It is not a stance and
/// not a lookup: the whole of what the player decides about pressure is this one number.
pub fn hunt_escapement_ceiling(floor: f32, biomass: f32, carrying_capacity: f32) -> f32 {
    escapement_ceiling(floor, biomass, carrying_capacity)
}

/// **WHAT A HUNTING PARTY MAY ACTUALLY TAKE FROM THIS HERD THIS TURN** — the animal web's
/// [`take_room`]: the escapement room, or the share of the turn's growth this floor leaves takeable,
/// whichever is larger.
///
/// # ⛔ THIS IS THE TAKE'S BOUND *AND* THE BUILD'S GATE — [`hunt_escapement_ceiling`] IS NEITHER
///
/// The two are deliberately separate functions rather than one with a flag, because they answer
/// different questions and exactly one of them may be widened:
/// - **This one** bounds `hunt_take` and answers *"is there anything here to work with"* for the
///   `Tame` build's eligibility. A herd pushed below its own floor by the `K` its taming raised is
///   still a herd, and it is still growing.
/// - **[`hunt_escapement_ceiling`]** stays the pure escapement room, and is what the **lesson** is
///   gated on. `intensification::learn_multiplier`'s doc makes that load-bearing: *"watching teaches
///   nothing"* at `floor = 1.0` is the self-limit that stops a near-`1.0` floor farming knowledge at
///   ×2 for free, and it self-limits **precisely because** the source must stand above the floor for
///   a take to exist. Widening the lesson's gate would open that; widening the build's does not
///   touch it.
pub fn hunt_take_room(floor: f32, biomass: f32, carrying_capacity: f32, growth: f32) -> f32 {
    take_room(floor, biomass, carrying_capacity, growth)
}

/// [`hunt_take_room`] for a herd, reading its own realized growth and its own resolved capacity —
/// the form every caller that holds a `&Herd` should use, so none of them re-derives either term.
pub fn herd_take_room(herd: &Herd, floor: f32, fauna: &FaunaConfig) -> f32 {
    hunt_take_room(
        floor,
        herd.biomass,
        herd_capacity(herd, fauna),
        herd.growth_this_turn(),
    )
}

/// **WHAT SHARE OF ITS STANDING RATES THIS HERD'S RUNG DELIVERS** — the `rung_fraction` of
/// `docs/plan_pen_standing_yield.md` §3, and the one place the husbandry ladder's answer to *"can
/// you milk this herd"* is stated.
///
/// [`crate::fauna_config::PEN_STANDING_RUNG_SHARE`] behind a fence, `husbandry.pastoral_standing_fraction`
/// on a halter, and [`crate::fauna_config::NO_STANDING_RUNG_SHARE`] wild — you do not milk an animal
/// that runs from you. It steps at the fence - milk is a payout, not handling, and only handling
/// grows with the build ([`herd_engage_rate`]) - and is resolved **live** off the config so a retune reaches herds already on the map.
pub fn herd_standing_rung_share(herd: &Herd, fauna: &FaunaConfig) -> f32 {
    if herd.is_corralled() {
        crate::fauna_config::PEN_STANDING_RUNG_SHARE
    } else if herd.is_domesticated() {
        fauna.husbandry.pastoral_standing_fraction
    } else {
        crate::fauna_config::NO_STANDING_RUNG_SHARE
    }
}

/// **THE QUANTITY EVERY STANDING RATE IS MULTIPLIED BY** — `head count × f × rung_fraction`, the
/// whole right-hand side of `docs/plan_pen_standing_yield.md` §1's standing-yield expression.
///
/// # ⛔ ONE SCALE, BOTH ACCOUNTS
///
/// The food rate and every material rate are per **head**, so they are all scaled by the same
/// number — which is why this is resolved once and handed to both
/// ([`crate::materials_config::credit_material_yield`] takes it exactly where a hunt hands it a
/// biomass). Two derivations of it are how a herd starts paying milk on one account and nothing on
/// the other.
///
/// `0` for a wild herd, for an uncommitted one (`f = 0`, every herd's default), and for an empty
/// one — three different reasons for the same honest nothing.
pub fn herd_standing_scale(herd: &Herd, fauna: &FaunaConfig) -> f32 {
    herd_head_count(herd.biomass, herd.body_mass)
        * herd
            .standing_output_fraction
            .clamp(NO_STANDING_COMMITMENT, WHOLE_HERD)
        * herd_standing_rung_share(herd, fauna)
}

/// **THE FOOD A KEPT HERD PAYS WITHOUT ANYTHING BEING KILLED**, per turn — the species' own
/// `standing_yield.provisions_per_head` at [`herd_standing_scale`], before the band's output
/// multiplier.
///
/// The material half cannot live here for [`crate::fauna_config::HuntYield::apply`]'s reason:
/// materials are per-material batches with a characteristic vector each, credited at the take site.
/// This is the flat, addable half, and [`herd_standing_scale`] is what keeps the two on one basis.
pub fn herd_standing_provisions(herd: &Herd, fauna: &FaunaConfig) -> f32 {
    fauna.standing_yield_for(&herd.species).provisions_per_head * herd_standing_scale(herd, fauna)
}

/// **One turn's whole-animal hunt take** — the result of [`quantise_animal_take`].
///
/// The herd loses [`AnimalTake::killed_biomass`], and **a hunt or a pen slaughter keeps all of it** —
/// within `band_work_range` the beast is a camp kill, beyond it the work party's porters ferry it
/// home. `carried` is what the pack seats and `wasted` the remainder: the split a **denial raid**
/// and an **expedition** still read, because their party walks away from the rest.
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct AnimalTake {
    /// Whole animals killed this turn. `0` = the herd could not spare one and the hunt **waited**.
    pub killed: u32,
    /// Biomass the pack seats — what a raid or an expedition carries home. A hunt or pen slaughter
    /// keeps [`Self::killed_biomass`], not this.
    pub carried: f32,
    /// Biomass killed but **not** seated in the pack. A raid's or an expedition's loss; a hunt or
    /// pen slaughter keeps it.
    pub wasted: f32,
}

impl AnimalTake {
    /// The biomass the **herd** loses: every animal killed, carried home or not.
    pub fn killed_biomass(&self) -> f32 {
        self.carried + self.wasted
    }
}

/// **Does the party's pack stop it engaging?** — the single line of behaviour that separates a
/// denial raid from a hunt (`docs/plan_denial_raid.md` §1), carried as a type so the difference is
/// stated once and read by [`quantise_animal_take`] and [`hunt_take_bound`] together.
///
/// ```text
/// hunt:    carried = min(killed × body_mass, carry_capacity, carry_room)
///          …and the party stops engaging once its pack is full
///
/// denial:  carried = min(killed × body_mass, carry_capacity, carry_room)   // identical
///          …and the party never stops engaging
/// ```
///
/// **It bounds the KILL, never the carry.** `carried` is the same expression under both, which is
/// why a raid still banks whatever it can haul on the way home — a rounding error against what it
/// killed, and the point of the mission. What denial removes is the clause that made
/// *"hunters do not kill what they cannot use"* true, because killing what you have no intention of
/// using is the entire premise.
///
/// **This is what `floor = 0` could never be** (§0). The escapement floor is a *number*; the pack is
/// a *bound*, and no value of the number reaches it — which is why denial is a mission
/// ([`crate::ExpeditionMission::Deny`]) rather than a preset on the assign dialog.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EngagementStop {
    /// **A hunt** — the pack is a bound on the kill as well as on the haul, so a nearly-full party
    /// kills fewer animals rather than slaughtering one it has no room for
    /// (`systems::hunt_take`'s original rule, and the right model of subsistence hunting).
    WhenPackFull,
    /// **A denial raid** — the pack bounds only what comes home. The party engages for as long as
    /// the herd can spare an animal and the fight can put it down.
    Never,
}

/// **Is this herd past the point of no return?** — biomass under `ecology.collapse_fraction × K`,
/// where [`net_biomass_delta`] zeroes the growth flow and the herd instead declines irreversibly at
/// `collapse_rate` with no further pressure on it (`docs/plan_denial_raid.md` §1.1).
///
/// **It is the denial raid's success condition, and that is why it is not "zero".** A raid's goal is
/// to push the herd under this line and walk away, not to kill every animal — which is what lets a
/// small party erase a large placid herd, and why ordinary subsistence hunting never does it by
/// accident: any escapement floor above `collapse_fraction` stops the take long before.
///
/// Read against the **same** comparison [`classify_ecology_phase`] makes ([`EcologyPhase::Collapsing`]),
/// so the raid's completion and the ecology band a client renders cannot disagree about where the
/// line is. A herd with no capacity is already non-viable.
pub fn herd_past_recovery(biomass: f32, carrying_capacity: f32, ecology: &EcologyConfig) -> bool {
    classify_ecology_phase(biomass, carrying_capacity, ecology) == EcologyPhase::Collapsing
}

/// **How many animals a party can bring into contact this turn** — the engagement stage of
/// `docs/plan_hunt_through_combat.md` §2, and the single definition of it, so no two hunters of a
/// herd can disagree about how many they could reach.
///
/// `workers × engage_rate`, **unrounded** — a reach is a *rate*, and rounding it is what made extra
/// hunters worthless. `floor(w × rate).max(1)` answered **one animal for every crew from 1 to 6** on
/// the Wild Boar (then shipped at `engage_rate 0.33`), so four hunters took exactly what one took
/// (`0.18 food/turn` either way, reported from play). The reach is now strictly increasing in the
/// crew, which is the property the whole engagement stage exists to have.
///
/// # Nothing here needs a floor of one, because nothing reaches zero
///
/// The retired `.max(1.0)` defended a headcount threshold standing in front of the
/// attack-vs-defense gate: with the floor removed, `floor(1 × 0.05)` would have been `0` and a lone
/// mammoth hunter would fail for the wrong reason. A plain multiply cannot produce that — a lone
/// mammoth hunter reaches `0.05`, not `0` — so the gate is still the fight's and the defence is no
/// longer needed. **A party of no workers engages nothing**, which is a different statement and is
/// the one arm kept.
///
/// # A fractional reach is progress, not a failure to arrive
///
/// A crew below `1 / engage_rate` reaches less than one body a turn, and what carries it between
/// turns is the fight's own accumulator: the retreat keeps the fraction ([`animals_that_stay`]) and
/// [`crate::combat::DamageLedger`] banks the damage struck at it, so a lone boar hunter finishes a
/// body roughly every fourth turn instead of flooring to zero forever. See [`Herd::wounds`].
///
/// # `workers` IS THE TAKE CREW — no build term, and no dip
///
/// It took a `build_dip` factor while one crew did every job on a source, on the reasoning that
/// hands spent gentling a herd are hands not hunting it. **The player allocates the two crews
/// separately now** (`docs/plan_standing_upkeep.md` §2.2), so the hunters here are only ever
/// hunters and the reach is simply theirs. The defect that factor guarded against
/// (`docs/plan_harvest_floor.md` §0.3, *"the harshest stance builds free"*) cannot recur, because
/// there is no shared crew for a build to ride for free.
pub fn animals_engaged(workers: f32, engage_rate: f32) -> f32 {
    if workers <= NO_HANDS {
        return 0.0;
    }
    workers * engage_rate.max(0.0)
}

/// **A CREW OF NO HANDS** — the zero a fractional take crew is tested against
/// (`docs/plan_site_crews.md` §2.1: a site crew keeps first, and a crew that spends every hand
/// keeping takes with none).
pub const NO_HANDS: f32 = 0.0;

/// **The per-event seed for a retreat draw** — `(map_seed, tick, herd, party)`, order-independent by
/// construction (`docs/plan_hunt_through_combat.md` §6.2). Two runs that resolve the same hunts in a
/// different order must produce identical outcomes, which a shared RNG stream cannot promise.
///
/// **The herd id is folded in with [`crate::hashing::FnvHasher`], never `DefaultHasher`** — the same
/// rule every other seed site in the sim follows. `std`'s hasher is SipHash-1-3 with an output the
/// library documents as *unspecified across releases*, so a checkpoint replayed on a different
/// toolchain would derive a different seed for the same `(map_seed, tick, herd, party)` and stop
/// reproducing the retreat — the exact property this function exists to guarantee.
pub fn retreat_seed(map_seed: u64, tick: u64, herd_id: &str, workers: u32) -> u64 {
    let mut hasher = FnvHasher::new();
    herd_id.hash(&mut hasher);
    map_seed ^ tick ^ RETREAT_SEED_SALT ^ hasher.finish() ^ (workers as u64)
}

/// **The retreat's one composition** — `clamp(wariness × dispersion, 0, 1)`, the probability an
/// engaged animal breaks off, with the kit's noise folded into the quarry's own flight response
/// ([`crate::equipment_config::EquipmentStat::Dispersion`]).
///
/// **Clamped into `0..=1` because both factors are authored**: a species may ship `wariness 0.85`
/// and a future kit a dispersion above `1.0` (a noisy drive), and a probability above one is not a
/// probability. `0` is the identity the retreat has always had — no draw is made at all.
///
/// Stated once so the drawn form ([`HuntingParty::stayers`]) and the closed form
/// ([`stay_fraction`], which [`per_hunter_take_biomass`] prices a kit with) cannot disagree about
/// how loud a party is.
pub fn effective_wariness(wariness: f32, dispersion: f32) -> f32 {
    (wariness * dispersion.max(0.0)).clamp(0.0, 1.0)
}

/// **The share of an engagement that stays**, `1 − effective_wariness` — the retreat as a *term*
/// rather than as a draw, for the closed forms that price a party without resolving a hunt
/// ([`per_hunter_take_biomass`], and the wire's `HerdTelemetryState::stay_fraction`, which is this
/// at the neutral `dispersion 1`).
///
/// # It prices the TAKE and the CREW, on the same rate
///
/// A hunter's real throughput is `engage_rate × stay` — what they reach times what stands — so this
/// term divides into a crew count ([`hunt_engage_workers`]) exactly as it multiplies into a biomass
/// rate ([`per_hunter_take_biomass`]). **A party that keeps one animal in
/// four needs four times the hands to draw the same stock down.** Any surface that sizes a hunting
/// crew reads it here, through the party's own [`HuntingParty::stay_fraction`], so a crew and the
/// take beside it cannot be resolved at different dispersions.
pub fn stay_fraction(wariness: f32, dispersion: f32) -> f32 {
    1.0 - effective_wariness(wariness, dispersion)
}

/// **How many of the engaged animals stay to be fought** — the retreat stage
/// (`docs/plan_hunt_through_combat.md` §3), between engagement and the fight.
///
/// Each engaged animal independently breaks off with probability `wariness`. **Escaped animals are
/// not dead**, so the herd loses nothing for them: a wary herd costs the party *hunter-turns*, never
/// herd biomass, and that pressure falls out with no extra rule.
///
/// Those hunter-turns are **priced**, not merely implied: the closed form of this draw
/// ([`stay_fraction`]) is a factor in the per-hunter rate, so a wary quarry raises the crew a
/// `workers_needed` names ([`hunt_engage_workers`]) by exactly the reciprocal of what stands.
///
/// # `wariness == 0` is an EXACT identity, and that is load-bearing
///
/// No draw is made and no randomness is consumed — not a `gen_bool(0.0)` that returns `false` while
/// advancing the stream. That is what lets the field ship inert across the whole roster and leaves
/// every existing yield test pinning the numbers it pins today, and it is asserted directly rather
/// than assumed.
///
/// # THE PART BODY IS RETREATED IN CLOSED FORM, and it has to be
///
/// [`animals_engaged`] is a **rate**, so an engagement is `3.4` animals as readily as `3` — and the
/// bodies-only reading floored that to `3` and threw the remainder away one stage before the fight
/// could bank it. A crew below `1 / engage_rate` then engaged `0.33` and retreated it to **zero, on
/// every turn forever**, which is the one shape the fractional reach must not produce.
///
/// So the whole bodies are drawn as they always were and the part body is kept in **expectation**,
/// `frac × (1 − wariness)`: you cannot roll a fraction of an animal breaking off, and the fraction
/// is *progress toward contact* rather than an animal standing there. An integral engagement has no
/// remainder, so every take that engaged whole bodies is bit-for-bit unchanged.
///
/// A non-finite `engaged` (a pen, a plant — no engagement stage at all) is returned unchanged: there
/// is nothing to retreat from, and iterating it would not terminate.
pub fn animals_that_stay(engaged: f32, wariness: f32, draw: HuntDraw) -> f32 {
    if wariness <= 0.0 || !engaged.is_finite() || engaged <= 0.0 {
        return engaged;
    }
    let stayers = engaged.floor();
    // The part body above the last whole one — kept at its expectation below, never drawn.
    let partial = (engaged - stayers).max(0.0);
    let stay_chance = 1.0 - wariness.min(1.0);
    let whole = match draw {
        HuntDraw::Seeded(seed) => {
            let odds = f64::from(wariness.min(1.0));
            let mut rng = SmallRng::seed_from_u64(seed);
            (0..stayers as u32).filter(|_| !rng.gen_bool(odds)).count() as f32
        }
        // **A forecast makes no draw** — it reads the same binomial analytically (see [`HuntDraw`]).
        HuntDraw::Quantile { sigmas } => {
            let mean = stayers * stay_chance;
            let deviation = (stayers * stay_chance * (1.0 - stay_chance)).sqrt();
            (mean + sigmas * deviation).clamp(0.0, stayers)
        }
    };
    whole + partial * stay_chance
}

/// **[`animals_that_stay`] ON A FRACTIONAL ENGAGEMENT** — the retreat as a rate
/// ([`EngagementQuantum::Rate`]), with the whole-animal floor removed.
///
/// The binomial's mean and standard deviation, `n·p` and `√(n·p·(1−p))`, are defined for a
/// fractional `n` and are the continuous extension of the same distribution — so this is the *same*
/// reading [`animals_that_stay`] takes, asked of an engagement that has not been rounded to bodies.
/// **`n` here is a rate, not a count**, which is the whole of why the floor is wrong for it: a party
/// engaging four fifths of an animal a turn keeps `0.8 × stay` of one a turn.
///
/// **A [`HuntDraw::Seeded`] draw falls back to the whole-animal form**, and that is not a shortcut:
/// a live take resolves *bodies* — you cannot roll a fraction of an animal breaking off — so a rate
/// has nothing to draw, and the fallback keeps the fraction in closed form for exactly that reason.
/// No caller reaches it (only the curve asks for a rate, and a curve never draws); the arm exists so
/// the function is total rather than panicking on an unreachable state.
///
/// The `wariness <= 0` and non-finite guards are [`animals_that_stay`]'s, unchanged: a calm quarry
/// and a source with no engagement stage at all answer their exact identities on both forms.
pub fn animals_that_stay_at_rate(engaged: f32, wariness: f32, draw: HuntDraw) -> f32 {
    if wariness <= 0.0 || !engaged.is_finite() || engaged <= 0.0 {
        return engaged;
    }
    match draw {
        HuntDraw::Seeded(_) => animals_that_stay(engaged, wariness, draw),
        HuntDraw::Quantile { sigmas } => {
            let stay_chance = 1.0 - wariness.min(1.0);
            let mean = engaged * stay_chance;
            let deviation = (engaged * stay_chance * (1.0 - stay_chance)).sqrt();
            (mean + sigmas * deviation).clamp(0.0, engaged)
        }
    }
}

/// **A retreat outcome below this probability is not resolved** — the binomial's far tails, which
/// together carry less than this share of the mass per term. Far below any rate a forecast reports
/// (a projected take is read to hundredths of a provision), and it keeps a hundred-hunter drive from
/// resolving a fight for every head count between zero and the whole engagement.
const NEGLIGIBLE_RETREAT_OUTCOME: f64 = 1e-9;

/// The probability of the one outcome a source with no stochastic stage has.
const CERTAIN_OUTCOME: f32 = 1.0;

/// **One way the retreat can come out** — how many animals stay to be fought, and how likely that is.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct RetreatOutcome {
    /// The chance of this outcome under the live draw.
    pub probability: f32,
    /// Animals standing to be fought — what [`animals_that_stay`] returns on the draws that land
    /// here.
    pub stayed: f32,
}

/// **EVERY WAY [`animals_that_stay`]'S LIVE DRAW CAN COME OUT, WITH ITS PROBABILITY** — the whole
/// distribution a [`HuntDraw::Seeded`] take samples one point of.
///
/// The same shape as the draw, term for term: each of the `floor(engaged)` whole bodies stays
/// independently with chance `1 − wariness` (a binomial over the whole bodies), and the part body
/// above them is kept at its expectation `frac × (1 − wariness)` on every outcome, exactly as the
/// live draw keeps it. `wariness <= 0`, a non-finite or an empty engagement is the one certain
/// outcome the draw's identity returns.
///
/// # Why a forecast needs the distribution and not its mean
///
/// The fight clamps each turn's blow to the bodies **actually standing** (`combat::damage_absorbed`,
/// `standing × durability`), and a clamp is concave: the average of `min(blow, standing)` over the
/// draw is **less** than `min(blow, average standing)`. Handing the fight the retreat's mean
/// (`HuntDraw::EXPECTED`) therefore over-reads every hunt the fight and the retreat both bind —
/// measured at 8 speared hunters, a Steppe Runner herd projected `5.09` food/turn against `4.58`
/// paid, an aurochs herd `5.38` against `4.70`. [`expected_kill_over_retreat`] resolves the fight on
/// each outcome instead, which is what makes a projection the take's expectation.
pub fn retreat_outcomes(engaged: f32, wariness: f32) -> Vec<RetreatOutcome> {
    let pmf = retreat_pmf(engaged, wariness);
    pmf.points
        .iter()
        .map(|&(bodies, probability)| RetreatOutcome {
            probability: probability as f32,
            stayed: bodies as f32 + pmf.kept_partial,
        })
        .collect()
}

/// **A retreat's distribution as whole bodies** - `stayed = bodies + kept_partial` with the
/// probability of each body count, in `f64` so [`retreat_outcomes_runs`] can convolve runs without
/// compounding `f32` error. The single place the binomial is walked.
struct RetreatPmf {
    /// The part body kept at its expectation on every outcome (or the whole engagement when no
    /// draw is made).
    kept_partial: f32,
    /// `(whole bodies that stayed, probability)`, ascending, tails below
    /// [`NEGLIGIBLE_RETREAT_OUTCOME`] dropped.
    points: Vec<(u32, f64)>,
}

/// [`retreat_outcomes`]' walk, as a distribution over whole bodies. See that function for the model.
fn retreat_pmf(engaged: f32, wariness: f32) -> RetreatPmf {
    if wariness <= 0.0 || !engaged.is_finite() || engaged <= 0.0 {
        return RetreatPmf {
            kept_partial: engaged,
            points: vec![(0, 1.0)],
        };
    }
    let bodies = engaged.floor();
    let partial = (engaged - bodies).max(0.0);
    let stay_chance = 1.0 - wariness.min(1.0);
    let kept_partial = partial * stay_chance;
    let whole = bodies as u32;
    if stay_chance <= 0.0 {
        // Everything breaks off - the draw's `gen_bool(1.0)` on every body.
        return RetreatPmf {
            kept_partial,
            points: vec![(0, 1.0)],
        };
    }
    // The binomial pmf, walked in log space so a large engagement cannot underflow its first term:
    // `ln P(0) = n*ln(1 - p)`, and each next term multiplies by `(n - k)/(k + 1) * p/(1 - p)`.
    let p = f64::from(stay_chance);
    let n = f64::from(whole);
    let (ln_p, ln_q) = (p.ln(), (1.0 - p).ln());
    let mut ln_pmf = n * ln_q;
    let mut points = Vec::new();
    for k in 0..=whole {
        if k > 0 {
            let k_f = f64::from(k);
            ln_pmf += ((n - k_f + 1.0) / k_f).ln() + ln_p - ln_q;
        }
        // `wariness > 0` was checked above, so `1 - p > 0` and `ln_q` is finite.
        let probability = ln_pmf.exp();
        if probability >= NEGLIGIBLE_RETREAT_OUTCOME {
            points.push((k, probability));
        }
    }
    RetreatPmf {
        kept_partial,
        points,
    }
}

/// **What a hunt reached, before the retreat** - the party's unclamped reach and the engagement the
/// herd's escapement room left of it.
///
/// The retreat is each CREW's own ([`HuntingParty::contacts`]), and splitting a clamped engagement
/// between crews needs the reach it was clamped from: when the room does not bind every crew gets its
/// whole reach, and when it does the quietest crews fill it first.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Contact {
    /// `workers x engage_rate` ([`animals_engaged`]) - what the party would reach with no room bound.
    pub reach: f32,
    /// The reach after the room clamped it - the animals actually brought into contact.
    pub engaged: f32,
}

impl Contact {
    /// An engagement the room did not clamp (a fixture, a closed form): `engaged == reach`.
    pub fn unclamped(engaged: f32) -> Self {
        Self {
            reach: engaged,
            engaged,
        }
    }
}

/// **One run of crews that retreat together** - the animals they brought into contact and the
/// effective wariness (`clamp(wariness x dispersion, 0, 1)`) they break off at.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CrewContact {
    pub engaged: f32,
    pub wariness: f32,
}

/// The seed offset a run after the first draws from, per position. Any odd 64-bit constant; named so
/// the draw's determinism is a stated property rather than an accident (the golden-ratio increment
/// `SplitMix64` uses).
const RUN_SEED_STRIDE: u64 = 0x9E37_79B9_7F4A_7C15;

/// **The runs' stayers, summed** - `draw_one` (the whole-animal or rate form of the single-binomial
/// draw) applied to each run and added.
///
/// - **One run** is `draw_one` itself, byte-for-byte.
/// - **A seeded draw** draws each run from the seed offset by its position, so the live take is
///   deterministic per event and the runs are independent.
/// - **A quantile** combines the runs as the sum of independent binomials does: means and variances
///   add, and the `sigmas` deviation is read once on the sum (clamped to `0..=Sigma engaged`) - not
///   once per run, which would widen the band by the number of runs.
fn animals_that_stay_runs(
    runs: &[CrewContact],
    draw: HuntDraw,
    draw_one: fn(f32, f32, HuntDraw) -> f32,
) -> f32 {
    if let [only] = runs {
        return draw_one(only.engaged, only.wariness, draw);
    }
    match draw {
        HuntDraw::Seeded(seed) => runs
            .iter()
            .enumerate()
            .map(|(index, run)| {
                let offset = RUN_SEED_STRIDE.wrapping_mul(index as u64);
                draw_one(
                    run.engaged,
                    run.wariness,
                    HuntDraw::Seeded(seed.wrapping_add(offset)),
                )
            })
            .sum(),
        HuntDraw::Quantile { sigmas } => {
            // Each run's mean and variance are read off its own zero-sigma and unit-sigma draws, so
            // the whole-animal / rate distinction and the identity guards stay `draw_one`'s.
            let (mut mean, mut variance, mut ceiling) = (0.0f32, 0.0f32, 0.0f32);
            for run in runs {
                let at_mean = draw_one(
                    run.engaged,
                    run.wariness,
                    HuntDraw::Quantile { sigmas: 0.0 },
                );
                let unit = draw_one(
                    run.engaged,
                    run.wariness,
                    HuntDraw::Quantile { sigmas: 1.0 },
                );
                mean += at_mean;
                variance += (unit - at_mean).powi(2);
                // A run's most is everything it reached.
                ceiling += run.engaged;
            }
            (mean + sigmas * variance.sqrt()).clamp(0.0, ceiling.max(mean))
        }
    }
}

/// **The sum of every run's own retreat** - [`retreat_outcomes`] of each run, convolved. One run is
/// [`retreat_outcomes`] exactly.
///
/// The body counts add, so the convolution is taken over body counts (the tails below
/// [`NEGLIGIBLE_RETREAT_OUTCOME`] are dropped after each run, exactly as one run drops them), and the
/// kept part bodies add into the offset every outcome carries. This is the distribution the live
/// take samples run by run, which is what keeps the band's edges ([`retreat_band_edge`]) the
/// quantiles of the take rather than of a stand-in.
pub fn retreat_outcomes_runs(runs: &[CrewContact]) -> Vec<RetreatOutcome> {
    if let [only] = runs {
        return retreat_outcomes(only.engaged, only.wariness);
    }
    let mut kept_partial = 0.0f32;
    let mut sum: Vec<f64> = vec![1.0];
    for run in runs {
        let pmf = retreat_pmf(run.engaged, run.wariness);
        kept_partial += pmf.kept_partial;
        let top = pmf.points.last().map_or(0, |&(bodies, _)| bodies) as usize;
        let mut next = vec![0.0f64; sum.len() + top];
        for (have, probability) in sum.iter().enumerate() {
            if *probability < NEGLIGIBLE_RETREAT_OUTCOME {
                continue;
            }
            for &(bodies, chance) in &pmf.points {
                next[have + bodies as usize] += probability * chance;
            }
        }
        sum = next;
    }
    let outcomes: Vec<RetreatOutcome> = sum
        .iter()
        .enumerate()
        .filter(|(_, probability)| **probability >= NEGLIGIBLE_RETREAT_OUTCOME)
        .map(|(bodies, probability)| RetreatOutcome {
            probability: *probability as f32,
            stayed: bodies as f32 + kept_partial,
        })
        .collect();
    if outcomes.is_empty() {
        // Every run's mass sat below the cutoff (a degenerate input); one certain outcome at the
        // expected head count is the honest answer.
        return vec![RetreatOutcome {
            probability: CERTAIN_OUTCOME,
            stayed: kept_partial,
        }];
    }
    outcomes
}

/// **THE KILL ARM'S EXPECTATION OVER THE RETREAT, in bodies a turn** — the long-run rate a live take
/// brings animals down at, which is what every forward projection must pay.
///
/// The kill arm ([`resolve_hunt_kill`], the one the take runs) weighted over
/// [`HuntingParty::stayer_outcomes`] through [`retreat_mean`], each outcome read by
/// [`OutcomeKills::projected`] — a fight at its absorbed rate, a slaughter at whole bodies or at a
/// rate as `quantum` names.
///
/// # ONE FIGHT PER CALL, NOT ONE PER OUTCOME
///
/// The damage a party deals its quarry does not depend on how many animals stand to take it — a hunt
/// fields **one** quarry contingent, so `combat::resolve_fight` hands it every attacker whatever its
/// count, and the one-sided arm never reads the count at all. The fight's only use of the standing
/// count is the per-turn clamp (`combat::damage_absorbed`: `min(damage, standing × durability)`).
/// So the fight is resolved **once**, at the largest outcome, and its reading `d` (bodies) is
/// `min(D / durability, most)`; every smaller outcome's reading is then `min(d, stayed)`, which is
/// `min(D / durability, stayed)` exactly. That is the whole of the saving — the retreat's
/// distribution is still visited in full, only the fight is not re-resolved for each point of it.
/// `fauna::tests::a_hunts_fight_reads_one_damage_at_every_standing_count` pins the property this
/// rests on, on both arms. **It holds only while a hunt fields a single quarry group**; a hunt that
/// split its quarry into several contingents would spread the damage by count and break it.
///
/// A slaughter has no fight to resolve and is cheap, so its arm visits every outcome through the kill
/// arm directly.
///
/// Fractional, deliberately: a projection that needs whole bodies banks it forward itself
/// ([`KillCarry`]), the same way the take's own ledger does.
pub fn expected_kill_over_retreat(
    contact: Contact,
    wariness: f32,
    workers: f32,
    party: &HuntingParty,
    quarry: Option<&QuarryFight>,
    wounds: DamageLedger,
    quantum: EngagementQuantum,
) -> f32 {
    let outcomes = party.stayer_outcomes(contact, wariness);
    let kills = OutcomeKills::resolve(
        &outcomes,
        workers,
        party,
        quarry,
        wounds,
        HuntDraw::EXPECTED,
    );
    retreat_mean(&outcomes, |stayed| kills.projected(stayed, quantum))
}

/// **[`expected_kill_over_retreat`] at any point of the take's band** — the mean at
/// [`TakeReading::Mean`], or [`retreat_band_edge`] over the same outcomes at [`TakeReading::Edge`],
/// each outcome read at the fight's own draw. The one seam a forward projection reads a band edge of
/// the kill through, so an edge is always a kill some retreat outcome produces.
#[allow(clippy::too_many_arguments)] // the kill arm's inputs, plus which reading of it
pub fn kill_over_retreat(
    contact: Contact,
    wariness: f32,
    workers: f32,
    party: &HuntingParty,
    quarry: Option<&QuarryFight>,
    wounds: DamageLedger,
    quantum: EngagementQuantum,
    reading: TakeReading,
) -> f32 {
    match reading {
        TakeReading::Mean => {
            expected_kill_over_retreat(contact, wariness, workers, party, quarry, wounds, quantum)
        }
        TakeReading::Edge { sigmas } => {
            let outcomes = party.stayer_outcomes(contact, wariness);
            let kills = OutcomeKills::resolve(
                &outcomes,
                workers,
                party,
                quarry,
                wounds,
                HuntDraw::Quantile { sigmas },
            );
            retreat_band_edge(
                outcomes.iter().map(|outcome| {
                    (
                        outcome.probability,
                        kills.projected(outcome.stayed, quantum),
                    )
                }),
                sigmas,
                |kill| *kill,
            )
            // `retreat_outcomes` always lists at least one outcome.
            .unwrap_or(NO_STAYERS)
        }
    }
}

/// **The retreat's mean head count** — `Σ probability × stayed`, the expectation of what
/// [`animals_that_stay`] draws. What a projection reports as the animals that stood, never what it
/// hands the fight.
pub fn expected_stayers(outcomes: &[RetreatOutcome]) -> f32 {
    retreat_mean(outcomes, |stayed| stayed)
}

/// No animal stands — the empty-distribution answer of a band edge.
const NO_STAYERS: f32 = 0.0;

/// **THE KILL ARM AT EVERY RETREAT OUTCOME** — what [`resolve_hunt_kill`] would answer at each
/// outcome's `stayed`.
///
/// On a fight the damage DOES depend on how many animals stand to take it: close combat
/// ([`combat::blows_reaching`]) caps how many blows fit round the bodies there, so a crowd against
/// half a body swings fewer blows than the same crowd against two. The fight is therefore resolved
/// at each outcome's own `stayed`, at the caller's `draw`. (Resolving it once at the largest outcome
/// and clamping, as a mean-swing clamp would, over-quotes by exactly the concavity of the crowd
/// curve.) A slaughter has no fight and is read per outcome directly.
pub struct OutcomeKills<'a> {
    workers: f32,
    party: &'a HuntingParty,
    quarry: Option<&'a QuarryFight>,
    wounds: DamageLedger,
    draw: HuntDraw,
}

impl<'a> OutcomeKills<'a> {
    /// Describe the kill arm for `outcomes` at `draw` — the fight's own quantile, which is how a
    /// band edge reads the fight's spread beside the retreat's.
    pub fn resolve(
        _outcomes: &[RetreatOutcome],
        workers: f32,
        party: &'a HuntingParty,
        quarry: Option<&'a QuarryFight>,
        wounds: DamageLedger,
        draw: HuntDraw,
    ) -> Self {
        Self {
            workers,
            party,
            quarry,
            wounds,
            draw,
        }
    }

    /// **Bodies a turn at `stayed`, un-floored** — [`HuntFight::expected_brought_down`].
    pub fn rate(&self, stayed: f32) -> f32 {
        match self.quarry {
            Some(fight) => {
                // The penned share goes down outright; the rest is the fight's, resolved at the
                // bodies it is still fought over.
                let penned = stayed * fight.fenced;
                let fought = stayed - penned;
                resolve_hunt_fight(
                    fought,
                    self.workers,
                    self.party,
                    &fight.unfenced(),
                    self.draw,
                )
                .expected_brought_down
                .min(fought)
                    + penned
            }
            None => self.slaughter(stayed).expected_brought_down,
        }
    }

    /// **Whole bodies down THIS turn at `stayed`** — [`HuntFight::brought_down`]: on a fight the
    /// rate banked onto the quarry's own wounds, so a herd already wounded finishes its body when the
    /// live take would.
    pub fn whole(&self, stayed: f32) -> f32 {
        match self.quarry {
            Some(fight) => {
                let mut wounds = fight.wounds;
                wounds.bank_units(self.rate(stayed), &fight.profile)
            }
            None => self.slaughter(stayed).brought_down,
        }
    }

    /// **What a forward projection pays at `stayed`**, in the unit `quantum` names:
    ///
    /// - **A fight** reads [`Self::rate`] — the blow the standing bodies absorbed, before the
    ///   whole-animal floor. That is exactly what the live take banks: the fight's [`DamageLedger`]
    ///   keeps every remainder, so bodies come down at the absorbed rate over any run of turns.
    /// - **A pen's slaughter** is a quarry with every animal fenced ([`herd_kill_stage`]), so it
    ///   banks on the wound ledger exactly as a fight does and reads [`Self::rate`] too.
    /// - **No quarry at all** (a caller that names none) reads [`Self::whole`] at
    ///   [`EngagementQuantum::WholeAnimals`] - a floor with no carry - and [`Self::rate`] at
    ///   [`EngagementQuantum::Rate`].
    pub fn projected(&self, stayed: f32, quantum: EngagementQuantum) -> f32 {
        match (self.quarry, quantum) {
            (None, EngagementQuantum::WholeAnimals) => self.whole(stayed),
            _ => self.rate(stayed),
        }
    }

    fn slaughter(&self, stayed: f32) -> HuntFight {
        resolve_hunt_kill(
            stayed,
            self.workers,
            self.party,
            None,
            self.wounds,
            HuntDraw::EXPECTED,
        )
    }
}

/// **The take's MEAN over the retreat** — `Σ probability × take(stayed)`, the one definition of the
/// middle of a band. See [`retreat_band_edge`] for its two edges.
pub fn retreat_mean(outcomes: &[RetreatOutcome], take: impl Fn(f32) -> f32) -> f32 {
    outcomes
        .iter()
        .map(|outcome| outcome.probability * take(outcome.stayed))
        .sum()
}

/// **ONE EDGE OF A TAKE'S BAND, OVER THE RETREAT'S OUTCOMES** — the quantile of the discrete
/// distribution of per-outcome takes at the normal-CDF probability of `sigmas`.
///
/// `weighted` is `(probability, take)` for each retreat outcome — each take resolved at the fight's
/// own `±sigmas` draw by the caller, so the edge carries both stages' spread — and `rank` is the
/// number a take is ordered by. The outcomes are ranked by that number rather than by `stayed`, so
/// the edge does not depend on the take being monotone in the stayers. **The edge is always one of
/// the takes handed in** — a value some outcome produces — and `None` only when none were.
///
/// # Why the quantile of the OUTCOMES and not the take at a quantile of the stayers
///
/// The retreat is a binomial over whole bodies. Reading it at `mean − σ·sd` (the continuous
/// extension the retired edges used) hands the fight a head count **no draw can produce**, and on a
/// thin engagement that count lands between the outcomes: a Thunder Mammoth crew of twenty engages
/// exactly one animal, whose only outcomes are `0` stayed (probability `0.1`) and `1` (`0.9`); the
/// continuous `−2σ` reading (`0.9 − 2 × 0.3`) put `0.3` of a mammoth in front of the spears, under
/// the fight's `0.32` blow, and published a `low` of `0.300` over a mean of `0.288`. The lowest
/// outcome carries a tenth of the mass, so it **is** the `−2σ` quantile, and the edge reads its `0`.
///
/// # A quantile is not bounded by the mean
///
/// An edge is a quantile and `likely` is a mean, so the mean can sit outside `[low, high]`: whenever
/// one outcome carries more than `Φ(sigmas)` of the mass, both edges land on it and the band is that
/// outcome alone, while the mean still weighs in the rarer outcomes around it. On a whole-body take
/// this is ordinary: a crew of eighteen on a fresh Wild Aurochs herd engages `3.06`, all three whole
/// bodies break off together with probability `0.2³ = 0.008`, and every other outcome — `0.992` of
/// the mass, above `Φ(2) ≈ 0.977` — brings down exactly one aurochs. The band is `7.2`–`7.2` food
/// and the mean `7.1424`. Both edges are correct quantiles; nothing clamps them.
///
/// Below [`NEGLIGIBLE_RETREAT_OUTCOME`] an outcome was never listed, so the cumulative walk is taken
/// against the listed mass rather than against `1`.
pub fn retreat_band_edge<T>(
    weighted: impl IntoIterator<Item = (f32, T)>,
    sigmas: f32,
    rank: impl Fn(&T) -> f32,
) -> Option<T> {
    let mut ranked: Vec<(f32, f32, T)> = weighted
        .into_iter()
        .map(|(probability, value)| (rank(&value), probability, value))
        .collect();
    ranked.sort_by(|a, b| a.0.total_cmp(&b.0));
    let listed_mass: f32 = ranked.iter().map(|(_, probability, _)| probability).sum();
    let target = normal_cdf(sigmas) * listed_mass;
    let mut cumulative = 0.0_f32;
    let mut edge = None;
    for (_, probability, value) in ranked {
        cumulative += probability;
        edge = Some(value);
        if cumulative >= target {
            break;
        }
    }
    edge
}

/// Abramowitz & Stegun 7.1.26's rational approximation to `erf` — absolute error under `1.5e-7`,
/// far below the resolution a band edge is read at. `t = 1 / (1 + P·x)`.
const ERF_P: f64 = 0.327_591_1;
/// The polynomial in `t`, lowest power first: `erf(x) ≈ 1 − (a1·t + … + a5·t⁵)·e^(−x²)`.
const ERF_COEFFICIENTS: [f64; 5] = [
    0.254_829_592,
    -0.284_496_736,
    1.421_413_741,
    -1.453_152_027,
    1.061_405_429,
];

/// **Φ(x), the standard normal CDF** — the probability mass a band edge `x` standard deviations out
/// stands at, so `−forecast_range_sigmas` names the same tail on a discrete distribution that it
/// names on a normal one.
fn normal_cdf(x: f32) -> f32 {
    let z = f64::from(x) / std::f64::consts::SQRT_2;
    let magnitude = z.abs();
    let t = 1.0 / (1.0 + ERF_P * magnitude);
    let polynomial = ERF_COEFFICIENTS
        .iter()
        .rev()
        .fold(0.0, |acc, coefficient| acc * t + coefficient)
        * t;
    let erf = 1.0 - polynomial * (-magnitude * magnitude).exp();
    let signed_erf = if z < 0.0 { -erf } else { erf };
    (0.5 * (1.0 + signed_erf)) as f32
}

/// **A PROJECTION'S WHOLE BODIES, OUT OF AN EXPECTED RATE** - the carry that turns
/// [`expected_kill_over_retreat`]'s fractional bodies-a-turn into the whole animals a projected turn
/// lands, keeping the remainder for the next turn.
///
/// **It is the herd's own [`DamageLedger`] at every rung**, banked through
/// [`DamageLedger::bank_units`] - the live take's carry, so a projection that starts from a herd
/// already wounded finishes its first body when the live take would. A closed pen banks on it too
/// ([`herd_kill_stage`]): a part body slaughtered one turn is the next turn's, exactly as a fought
/// one is, and a projection that floored the expectation every turn would report `1.6` bodies a
/// turn as `1`. A fractional flow becomes an event only on a whole-unit crossing.
pub struct KillCarry {
    quarry_fight: QuarryFight,
}

impl KillCarry {
    /// Start from the herd's own kill stage and the wounds it already carries.
    pub fn new(herd: &Herd, fauna: &FaunaConfig) -> Self {
        Self {
            quarry_fight: herd_kill_stage(herd, fauna),
        }
    }

    /// The kill stage this carry projects.
    pub fn quarry(&self) -> Option<&QuarryFight> {
        Some(&self.quarry_fight)
    }

    /// Bank this turn's expected bodies and hand back the whole ones that go down.
    pub fn land(&mut self, expected_bodies: f32) -> f32 {
        let profile = self.quarry_fight.profile;
        self.quarry_fight
            .wounds
            .bank_units(expected_bodies, &profile)
    }
}

/// **How a hunt resolves its two stochastic stages** — the retreat draw ([`animals_that_stay`]) and
/// the fight's per-unit attack rolls ([`crate::combat::StrikeDraw`]) — carried as one value so a
/// take path states its mode once and every stage downstream obeys it.
///
/// # A forecast cannot draw, and that is a fact about time rather than a limitation
///
/// [`retreat_seed`] is composed from `(map_seed, tick, herd, party)`; a projection is projecting into
/// ticks that have not happened, so **there is no tick for it to name**. Passing a stand-in (as the
/// retired `forecast_retreat_seed` did) does not make the preview reproduce the take — it makes it
/// draw a *different* sample with the same confidence, which is exactly the promise
/// `docs/plan_hunt_through_combat.md` §6.4 stops the forecast making.
///
/// So a forecast asks for a **quantile of the distribution the take will draw from** instead:
/// `sigmas = `[`crate::combat::EXPECTED_STRIKES`] is its point estimate, and `±forecast_range_sigmas`
/// are the bounds it reports as a range. Where there is no randomness — the plant web, a pen, or a
/// species held at `wariness 0` with no fight to roll — every stage takes its exact
/// identity whatever `sigmas` says, so low, likely and high collapse onto the one number the take
/// pays, **bit-for-bit**. On the animal web they no longer do: slice 7's authored `wariness` (§3.1)
/// is what makes the reported band real.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum HuntDraw {
    /// **A live hunt** — draw both stages from this per-event seed (§6.2), never a shared stream, so
    /// resolving the same hunts in a different order gives identical outcomes.
    Seeded(u64),
    /// **A forecast** — draw nothing; read both stages `sigmas` standard deviations from their means.
    Quantile { sigmas: f32 },
}

impl HuntDraw {
    /// The forecast's **point estimate** — the mean of every stage, and what `forecast == actual`
    /// now claims the take's expectation equals.
    pub const EXPECTED: Self = Self::Quantile {
        sigmas: combat::EXPECTED_STRIKES,
    };

    /// How the *fight* half resolves under this mode — the value a [`CombatTuning`] carries into
    /// [`combat::resolve_fight`], so the retreat and the fight cannot end up in different modes.
    pub fn strike(self) -> combat::StrikeDraw {
        match self {
            HuntDraw::Seeded(_) => combat::StrikeDraw::Seeded,
            HuntDraw::Quantile { sigmas } => combat::StrikeDraw::Quantile { sigmas },
        }
    }

    /// The stream seed a live fight draws from — **the event's seed salted apart from the retreat's**
    /// ([`FIGHT_SEED_SALT`]). A forecast makes no draw, so it hands over [`FORECAST_FIGHT_SEED`] and
    /// nothing reads it.
    ///
    /// **The salt is what makes the hunt's two stages independent.** Both stages reseed a fresh
    /// `SmallRng` from a `u64` rather than sharing one advancing stream, so handing the retreat's seed
    /// straight to the fight would replay the same uniforms in the same order and lock *"animal k
    /// stayed"* to *"hunter k landed"*. See [`FIGHT_SEED_SALT`] for why that matters because
    /// the fight rolls whether each blow lands.
    pub fn seed(self) -> u64 {
        match self {
            HuntDraw::Seeded(seed) => seed ^ FIGHT_SEED_SALT,
            HuntDraw::Quantile { .. } => FORECAST_FIGHT_SEED,
        }
    }
}

/// **The quarry's side of a hunt fight** — the species dials the resolver needs, resolved off
/// [`SpeciesDef`] by [`FaunaConfig::quarry_fight_for`] so no take path reaches past that seam.
///
/// `ferocity` is **not** part of [`CombatStats`] because it is not a body: it is *"does it fight back
/// or flee"*, and it composes into the animal's attack at the adapter (`docs/plan_predators.md`'s
/// strength-vs-behaviour split, §4.4 here). Everything else — `defense`, `durability`, the intrinsic
/// `attack` it scales — is the neutral combat body.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct QuarryFight {
    /// The species' intrinsic combat body: `defense` (the gate), `durability` (the attrition
    /// denominator) and the `attack` `ferocity` scales.
    pub profile: CombatStats,
    /// **Does it fight back, or flee** — `0` makes the engagement one-sided (§4.4/§4.6): the animal
    /// side contributes no attack at all, so nobody is hurt and no battle report is emitted.
    pub ferocity: f32,
    /// **What earlier turns of this hunt already did to it** ([`Herd::wounds`]) — the cross-turn
    /// accumulator, carried on the quarry because it is a fact about the animal rather than about the
    /// party (§4.2).
    ///
    /// Defaults empty, which is the un-hunted animal and the exact pre-accumulation behaviour; a live
    /// take path fills it from the herd with [`herd_quarry_fight`] and stores
    /// [`HuntFight::wounds`] back afterwards.
    pub wounds: DamageLedger,
    /// **THE SHARE OF WHAT STAYS THAT IS SLAUGHTERED RATHER THAN FOUGHT**, `0.0..=1.0` - the fenced
    /// share of a herd whose pen is part built ([`herd_fenced_share`]). `0` is every wild and every
    /// pastoral herd (all of it fought, exactly as before); a closed pen is not a `QuarryFight` at all
    /// ([`herd_fight_stage`] answers `None`), so `1` is never stored here.
    pub fenced: f32,
    /// **Food one whole body of this quarry is worth** - `body_mass x hunt.provisions_per_biomass`,
    /// at the GLOBAL meat rate whatever the species pays (an inedible quarry paid in pelts is judged
    /// on the same scale as meat). Read only by the viability reading ([`crew_worth_planning`]).
    pub food_per_body: f32,
}

/// **NO PART OF THE HERD IS FENCED** - [`QuarryFight::fenced`] on the range and at a halter.
pub const NOTHING_FENCED: f32 = 0.0;

impl QuarryFight {
    /// The same quarry with its fenced share set aside - the fight a [`resolve_hunt_fight`] runs on
    /// the animals that are still fought.
    fn unfenced(&self) -> Self {
        Self {
            fenced: NOTHING_FENCED,
            ..*self
        }
    }

    /// The same quarry, carrying the wounds a herd has already taken — the one seam between
    /// [`Herd::wounds`] and the fight.
    pub fn with_wounds(self, wounds: DamageLedger) -> Self {
        Self { wounds, ..self }
    }

    /// **What the animal actually swings** — `attack × ferocity`, the one composition
    /// (`docs/plan_predators.md`: *danger = strength × behaviour*). A fleeing deer barely scratches
    /// the party; a cornered mammoth is a real fight.
    pub fn effective_attack(&self) -> f32 {
        self.profile.attack * self.ferocity
    }

    /// The animal's profile **as it fights** — its body with the ferocity-scaled attack.
    pub fn fighting_profile(&self) -> CombatStats {
        CombatStats {
            attack: self.effective_attack(),
            ..self.profile
        }
    }
}

/// **The party's side of a hunt fight, resolved once per band/party** — the per-hunter profile with
/// the hunting kit composed in
/// ([`crate::equipment_config::EquipmentConfig::hunter_profile_against`]) and the resolver tuning
/// it fights at.
///
/// **Every take and forecast path takes this same struct**, which is the point: `hunt_take`, the
/// expedition raid, the arrivals schedule, the steady projection and the pre-commit preview all
/// resolve the *identical* fight, so `forecast == actual` per component cannot drift into two
/// answers.
/// **A partly-equipped party is SEVERAL parties**, which is why the profile is a list: see
/// [`HuntCrew`], and [`crate::equipment_config::EquipmentConfig::coverage`] for how the gear divides
/// the people.
///
/// **There is no party-wide dispersion.** The retreat is each crew's own
/// ([`HuntCrew::dispersion`], [`HuntingParty::contacts`]).
#[derive(Debug, Clone, PartialEq)]
pub struct HuntingParty {
    /// **The runs of hunters holding the same gear**, best-equipped first, and `Σ share == 1`.
    /// Never empty for a party that exists — a wholly bare party is one crew at the intrinsic tier.
    pub crews: Vec<HuntCrew>,
    /// The resolver severity dials this party fights at. An expedition passes the
    /// `expedition_danger_multiplier`-scaled lethality; a resident band the base tuning.
    pub tuning: CombatTuning,
    /// **Does this party's PEOPLE know `drives`** (#799)? The roaming skill raises the reach of every
    /// crew in the party (`herd_engage_rate`'s drive arm), so it is a fact about the party's faction
    /// and rides the party — the one value every take and forecast path already carries to the
    /// engagement stage, which is what makes the live take, the forecasts and the crew curves read
    /// one reach. `false` on a fixture and on any party with no faction to ask.
    pub drives_known: bool,
}

/// **One run of hunters holding the same gear** — the party's own
/// [`crate::equipment_config::Crew`], resolved into the two numbers a fight reads.
///
/// **`share` is a FRACTION of the party, never a head count**, which is what keeps
/// [`HuntingParty`] scale-free exactly as the single-profile struct was: every caller still passes
/// its own `hunters` count, and a sub-party that engages (`hunt_engage_workers` returning fewer than
/// were assigned) carries the same mix rather than an arbitrary prefix of it.
#[derive(Debug, Clone, PartialEq)]
pub struct HuntCrew {
    /// This run's share of the party, in `0..=1`. The crews sum to `1`.
    pub share: f32,
    /// **What this run is holding** — the party's kit narrowed to this crew
    /// ([`crate::equipment_config::Crew::kit`]), so the fight can charge the weapon that swung
    /// without a wear site having to pair the outcome back up with the coverage that produced it.
    ///
    /// **`None` for a party built through [`HuntingParty::uniform`]** — a fixture, a reference quote
    /// or a launch forecast, none of which owns a ledger to charge. It is an absent *charge*, not an
    /// empty kit: an empty kit would be a claim that the crew holds nothing.
    pub kit: Option<crate::equipment_config::KitChoice>,
    /// One hunter's combat profile in this run — intrinsic ⊕ what *this* run is holding. `attack 1`
    /// bare-handed, `20` speared.
    pub hunter: CombatStats,
    /// **How loud THIS run approaches** — the dispersion of the kit *this* run is holding
    /// ([`crate::equipment_config::EquipmentStat::Dispersion`]), multiplying the quarry's own
    /// `wariness` at the retreat. Neutral `1.0`, `0` for a trap.
    ///
    /// ⛔ **It is a CREW's, never the party's.** It used to be one party-wide figure, the MAX across
    /// the crews, so a bare hunter added to a one-trap party made the whole party loud and cut a Wild
    /// Fowl take from `10` to `6.95` a turn. Each hunter's gear now decides what that hunter keeps:
    /// the trapper still keeps every animal the trap line reaches, and the bare hand keeps its own
    /// share of what *it* reaches ([`HuntingParty::contacts`]) — so another hunter never lowers the
    /// take, the way a forage or extract crew already behaves.
    pub dispersion: f32,
    /// **The hunt's own hazard, per animal engaged**
    /// ([`crate::combat_config::CombatConfig::hunt_injury_damage_per_animal`]) — damage the *activity*
    /// does to the party whatever the quarry swings (§4.6).
    ///
    /// Hunters fall, break bones, are trampled in a drive, cut themselves butchering. Without it only
    /// mammoth, aurochs and wolf could hurt anyone on the shipped roster and a boar cost nothing,
    /// contradicting §4.2's own *"survives by ferocity alone — frail, still costs you people"*.
    ///
    /// It rides the **crew** rather than the quarry because the danger is in the activity, not in
    /// the rabbit; it scales with the *engagement* at the point of use, so more animals worked means
    /// more chances to get hurt. **Per crew, because `exposure` is a kit's** — the half of the party
    /// that got the stand-off device is the half that does not get hurt.
    pub injury_damage_per_animal: f32,
}

/// **Everything a live party is resolved from, minus the quarry** — bundled because the six travel
/// together through every take and forecast path, and because the quarry is the one axis that has to
/// stay a *late* argument: a mass-bounded weapon is only a weapon against animals it can hold, so the
/// attack tier cannot be resolved before the target is known.
///
/// That is the `party_for = |body_mass| …` factory idiom `advance_labor_allocation` and
/// `advance_expeditions` already used, given a name so the coverage behind it is resolved **once**
/// per party per turn rather than once per quarry.
pub struct PartyResolution<'a> {
    /// The item table every tier is resolved through.
    pub equipment: &'a crate::equipment_config::EquipmentConfig,
    /// **How this party's gear divides its people** — resolved once, off the party's own kit, head
    /// count and ledger ([`crate::equipment_config::EquipmentConfig::coverage`]).
    pub coverage: &'a crate::equipment_config::KitCoverage,
    /// The band's live ledger — what each crew's kit is masked against.
    pub wear: &'a crate::components::BandEquipment,
    /// The `person` roster row: what a hunter is before any gear.
    pub intrinsic: CombatStats,
    /// The resolver severity dials — see [`HuntingParty::tuning`].
    pub tuning: CombatTuning,
    /// [`crate::combat_config::CombatConfig::hunt_injury_damage_per_animal`], **before** a crew's own
    /// `exposure` scales it.
    pub hunt_injury_damage_per_animal: f32,
    /// **Whether the party's faction knows `drives`** (#799) — copied onto the [`HuntingParty`] it
    /// resolves, where the engagement stage reads it. A required field rather than a default so a
    /// new construction site has to answer the question.
    pub drives_known: bool,
}

impl PartyResolution<'_> {
    /// **The party as it fights THIS quarry** — one [`HuntCrew`] per covered run.
    ///
    /// The `quarry` argument is the two named resolvers' own distinction, kept visible here rather
    /// than folded away: a **take or forecast** passes [`crate::equipment_config::Quarry::Mass`], a
    /// **display** surface with no target passes `Quarry::Any`. Handing `Any` to a take would give a
    /// trapping party its small-game attack against a mammoth, which is the bug the bound exists to
    /// prevent.
    pub fn party_against(&self, quarry: crate::equipment_config::Quarry) -> HuntingParty {
        let crews: Vec<HuntCrew> = self
            .coverage
            .crews()
            .iter()
            .map(|crew| HuntCrew {
                share: crew.workers / self.total_workers(),
                kit: Some(crew.kit.clone()),
                hunter: match quarry {
                    crate::equipment_config::Quarry::Mass(body_mass) => self
                        .equipment
                        .hunter_profile_against(self.intrinsic, &crew.kit, self.wear, body_mass),
                    crate::equipment_config::Quarry::Any => self
                        .equipment
                        .hunter_profile_unbounded(self.intrinsic, &crew.kit, self.wear),
                },
                dispersion: self.equipment.dispersion(&crew.kit, self.wear),
                injury_damage_per_animal: self.hunt_injury_damage_per_animal
                    * self.equipment.exposure(&crew.kit, self.wear),
            })
            .collect();
        // **A party with nobody in it is still ONE crew**, holding the kit it was sent with — the
        // same answer this seam gave before coverage existed, and what keeps every consumer free of
        // an "empty party" branch.
        if crews.is_empty() {
            return HuntingParty::uniform(
                match quarry {
                    crate::equipment_config::Quarry::Mass(body_mass) => {
                        self.equipment.hunter_profile_against(
                            self.intrinsic,
                            self.coverage.kit(),
                            self.wear,
                            body_mass,
                        )
                    }
                    crate::equipment_config::Quarry::Any => self
                        .equipment
                        .hunter_profile_unbounded(self.intrinsic, self.coverage.kit(), self.wear),
                },
                self.tuning,
                self.hunt_injury_damage_per_animal
                    * self.equipment.exposure(self.coverage.kit(), self.wear),
                self.equipment.dispersion(self.coverage.kit(), self.wear),
            )
            .with_drives(self.drives_known);
        }
        HuntingParty {
            crews,
            tuning: self.tuning,
            drives_known: self.drives_known,
        }
    }

    /// The head count the shares are taken against — the coverage's own
    /// ([`crate::equipment_config::KitCoverage::workers`]), not a sum of the crews, so the shares
    /// divide by the very number the partition was cut from. Positive whenever there is a crew,
    /// because `coverage` never emits one for a party of nobody.
    fn total_workers(&self) -> f32 {
        self.coverage.workers()
    }
}

impl HuntingParty {
    /// **A party where everybody is holding the same thing** — one crew at `share 1.0`.
    ///
    /// The shape every party had before the partly-equipped one existed, and what a fixture, a
    /// reference quote or a fully-covered band still resolves to.
    pub fn uniform(
        hunter: CombatStats,
        tuning: CombatTuning,
        injury_damage_per_animal: f32,
        dispersion: f32,
    ) -> Self {
        Self {
            crews: vec![HuntCrew {
                share: 1.0,
                kit: None,
                hunter,
                dispersion,
                injury_damage_per_animal,
            }],
            tuning,
            drives_known: false,
        }
    }

    /// This party, with its people's `drives` knowledge set (#799) — see [`Self::drives_known`].
    pub fn with_drives(mut self, drives_known: bool) -> Self {
        self.drives_known = drives_known;
        self
    }

    /// **The best-equipped crew's hunter** — what a party *can* do at its best, for a readout with
    /// no room for a mix and for a test naming the tier it composed.
    ///
    /// **Not a take seam.** A take resolves every crew (`resolve_hunt_fight`), because the whole
    /// point of the mix is that the rest of the party is not this.
    pub fn best_equipped_hunter(&self) -> CombatStats {
        self.crews
            .first()
            .map(|crew| crew.hunter)
            .unwrap_or_default()
    }

    /// **WHO REACHES WHAT, AND AT WHOSE VOLUME** - the party's engagement split into the runs that
    /// retreat together, each at its own crew's dispersion.
    ///
    /// # Each hunter's gear decides what that hunter keeps
    ///
    /// A crew reaches `contact.reach * share` animals (its own head count's reach), and **those**
    /// animals break off at `clamp(wariness * crew.dispersion, 0, 1)`. A trapper keeps every animal
    /// the trap line reaches and a bare hand keeps its own share of what it reaches, so adding a
    /// hunter - armed or bare - can only add stayers. The retired party-wide MAX dispersion made one
    /// bare hand loud for the whole party and cut a one-trap Wild Fowl party from `10` to `6.95` a
    /// turn when a second, bare hunter joined.
    ///
    /// # The room is spent QUIETEST FIRST
    ///
    /// `contact.engaged` is the reach after the herd's escapement room clamped it
    /// ([`animals_affordable`] / [`animals_sparable`]). When the room binds, the crews fill it in
    /// ascending order of effective wariness, so a hunter who adds reach beyond the room adds nothing
    /// rather than displacing a quieter crew's animals: the take stays non-decreasing in the party.
    /// When it does not bind every crew gets its whole reach.
    ///
    /// # Runs of equal wariness MERGE
    ///
    /// Crews at the same effective wariness (a spear crew and a bare crew are both at the neutral
    /// `1.0`) are one binomial over their summed engagement, so a party whose crews do not differ in
    /// dispersion resolves **byte-identically** to the single-profile retreat it always was. The
    /// result is sorted quietest first and is never empty.
    pub fn contacts(&self, contact: Contact, wariness: f32) -> Vec<CrewContact> {
        let single = |crew_wariness: f32| {
            vec![CrewContact {
                engaged: contact.engaged,
                wariness: crew_wariness,
            }]
        };
        // A non-finite engagement (a pen with no engagement stage, a plant) has nothing to split and
        // nothing to retreat from; one crew answers it unchanged.
        if !contact.engaged.is_finite() || !contact.reach.is_finite() {
            return single(self.quietest_wariness(wariness));
        }
        let mut crews: Vec<(f32, f32)> = self
            .crews
            .iter()
            .map(|crew| {
                (
                    effective_wariness(wariness, crew.dispersion),
                    contact.reach * crew.share,
                )
            })
            .collect();
        crews.sort_by(|a, b| a.0.total_cmp(&b.0));
        let mut runs: Vec<CrewContact> = Vec::with_capacity(crews.len());
        let mut room = contact.engaged.max(0.0);
        for (crew_wariness, reach) in &crews {
            let engaged = reach.min(room);
            room -= engaged;
            match runs.last_mut() {
                Some(run) if run.wariness == *crew_wariness => run.engaged += engaged,
                _ => runs.push(CrewContact {
                    engaged,
                    wariness: *crew_wariness,
                }),
            }
        }
        match runs.len() {
            0 => single(self.quietest_wariness(wariness)),
            1 => {
                // One run is exactly the engagement the caller computed - not a re-summed copy.
                runs[0].engaged = contact.engaged;
                runs
            }
            _ => runs,
        }
    }

    /// The effective wariness of the quietest crew - the answer for an engagement with nothing to
    /// split.
    fn quietest_wariness(&self, wariness: f32) -> f32 {
        self.crews
            .iter()
            .map(|crew| effective_wariness(wariness, crew.dispersion))
            .fold(f32::INFINITY, f32::min)
            .min(1.0)
    }

    /// **How many of the animals it reached stay to be fought** - each run of crews drawn at its own
    /// dispersion ([`Self::contacts`]) and summed.
    ///
    /// A run that is the whole party is [`animals_that_stay`] itself; further runs draw from the same
    /// seed offset by their position, so a live take stays deterministic per event. The clamp into
    /// `0..=1` is [`effective_wariness`]'s: both factors are authored.
    pub fn stayers(&self, contact: Contact, wariness: f32, draw: HuntDraw) -> f32 {
        animals_that_stay_runs(&self.contacts(contact, wariness), draw, animals_that_stay)
    }

    /// **[`stayers`](Self::stayers) WITHOUT THE WHOLE-ANIMAL FLOOR** - the retreat applied to a
    /// fractional engagement, for [`EngagementQuantum::Rate`].
    pub fn stayers_at_rate(&self, contact: Contact, wariness: f32, draw: HuntDraw) -> f32 {
        animals_that_stay_runs(
            &self.contacts(contact, wariness),
            draw,
            animals_that_stay_at_rate,
        )
    }

    /// **[`stayers`](Self::stayers)' whole distribution** - the sum of each run's own binomial
    /// ([`retreat_outcomes_runs`]), so a projection averages over exactly the draw the live take
    /// samples.
    pub fn stayer_outcomes(&self, contact: Contact, wariness: f32) -> Vec<RetreatOutcome> {
        retreat_outcomes_runs(&self.contacts(contact, wariness))
    }

    /// **The closed form of [`stayers`](Self::stayers)** - the share of an engagement this party keeps
    /// against a quarry of `wariness`: each crew's own `1 - clamp(wariness * dispersion)` weighted by
    /// its share of the party, which is the share of the reach it brings.
    ///
    /// Exact wherever the room does not bind (reach is linear in the head count); where it does,
    /// [`Self::contacts`] fills the room quietest first and keeps at least this much, so a rate priced
    /// here is never above what the take pays. The seam every *rate* reads the retreat through:
    /// [`hunt_engage_workers`] sizes a crew with it, so a compose sheet cannot quote a take at one
    /// dispersion beside a crew at another. [`per_hunter_take_biomass`] prices ONE kit, with that
    /// kit's own dispersion.
    pub fn stay_fraction(&self, wariness: f32) -> f32 {
        self.crews
            .iter()
            .map(|crew| crew.share * stay_fraction(wariness, crew.dispersion))
            .sum()
    }

    /// **The shipped, fully-kitted party at the base tuning** — the `person` row's intrinsic profile
    /// with the hunting kit's `attack` tier composed in.
    ///
    /// **It reads the BUILTIN configs, so a `*_CONFIG_PATH` override or a staged tuning patch does
    /// not reach it.** That makes it a fixture helper — the party a test means when it says "an
    /// ordinary band" — and **not** something a production path may call: every one of those has a
    /// live handle and a band whose kit may be worn out, and must resolve
    /// [`crate::equipment_config::EquipmentConfig::hunter_profile_against`] against it.
    pub fn builtin_equipped() -> Self {
        let combat = crate::combat_config::CombatConfig::builtin();
        let equipment = crate::equipment_config::EquipmentConfig::builtin();
        // The **hunt job's default kit** against a band with no wear — "an ordinary band", resolved
        // through the same seams a live one uses rather than by asserting which items that kit holds.
        let kit = equipment.default_kit(crate::equipment_config::KitJob::Hunt);
        let fresh = crate::components::BandEquipment::start_stocked(&equipment);
        Self::uniform(
            equipment.hunter_profile_unbounded(
                crate::creatures_config::CreaturesConfig::builtin().person(),
                &kit,
                &fresh,
            ),
            combat.tuning(),
            combat.hunt_injury_damage_per_animal * equipment.exposure(&kit, &fresh),
            equipment.dispersion(&kit, &fresh),
        )
    }

    /// The same party **with its spears gone** — the unequipped tier, which is the `person` row's
    /// intrinsic `attack 1`. The other side of §4.8's cliff, and what a test asserting the gate wants.
    pub fn builtin_unequipped() -> Self {
        let combat = crate::combat_config::CombatConfig::builtin();
        // **The empty kit, not a hand-built profile.** Every unequipped tier and every neutral
        // multiplier then comes from the same resolution a live bare-handed party runs, so this
        // fixture cannot drift from the game if an item's unequipped side is retuned.
        let equipment = crate::equipment_config::EquipmentConfig::builtin();
        let kit = equipment.no_kit();
        let fresh = crate::components::BandEquipment::start_stocked(&equipment);
        Self::uniform(
            crate::creatures_config::CreaturesConfig::builtin().person(),
            combat.tuning(),
            combat.hunt_injury_damage_per_animal * equipment.exposure(&kit, &fresh),
            equipment.dispersion(&kit, &fresh),
        )
    }
}

/// **§4.6's per-hunter-turn take, in biomass** — what one hunter carrying `kit` brings down off this
/// species in one turn:
///
/// ```text
/// min(engage_rate, landing_chance × blow_damage / durability) × (1 − clamp(wariness × dispersion, 0, 1)) × body_mass
/// ```
///
/// The three bounds a hunt actually has, in order: what one hunter **reaches**, what one hunter can
/// **bring down**, and what **stays** to be brought down. Composed from the resolver's own
/// primitives ([`combat::expected_damage_per_blow`], [`combat::units_brought_down`]) and the
/// retreat's own helper ([`HuntingParty::stay_fraction`]) rather than re-spelled, so it cannot
/// become a second take model: the same `min(reach, damage/durability)` the fight pays, read as a
/// rate at the expectation of the roll.
///
/// **It sees no carry tier, no crew size, no escapement floor and no quantiser** — it is the
/// *ceiling*, which is exactly what makes it a fair comparison between two kits against one quarry:
/// every term it drops is a property of the band or the herd rather than of the kit.
///
/// A kit that cannot hurt the quarry scores a vanishing take rather than a hard `0`: there is no
/// gate in a fight, so the score is the roll's own expectation and the *viability* floor
/// ([`crew_worth_planning`]) belongs to the crew readouts, not to this ranking. The comparison runs at the combat tuning's default dials, since it
/// only ranks kits against each other.
///
/// **It takes the two terms a KIT moves** — the kit-composed hunter profile and the kit's
/// `dispersion` — rather than a whole [`HuntingParty`], because the party's other two fields
/// (resolver tuning, the injury hazard) describe what the hunt *costs*, not what it *takes*, and
/// requiring them would make every caller hold a [`crate::combat_config::CombatConfig`] to price a
/// comparison neither field enters.
pub fn per_hunter_take_biomass(hunter: CombatStats, dispersion: f32, species: &SpeciesDef) -> f32 {
    let quarry = species.combat;
    let tuning = CombatTuning::default();
    let damage =
        combat::expected_damage_per_blow(&hunter, combat::NEUTRAL_LANDING, &quarry, &tuning)
            * combat::close_combat_share(
                &hunter,
                &quarry,
                species.engage_rate * stay_fraction(quarry.wariness, dispersion),
                &tuning,
            );
    let brought_down = combat::units_brought_down(damage, &quarry, species.engage_rate);
    brought_down * stay_fraction(quarry.wariness, dispersion) * species.body_mass.max(0.0)
}

/// **Which kit THIS QUARRY wants** — the hunt roster scored against one species, at the **fresh**
/// tier, returning the kit a compose sheet should open on and the one `assign_labor … hunt` resolves
/// when the player names none.
///
/// # Derived, never authored
///
/// A config predicate (`mass < X && wariness > Y`) would be a **third** copy of facts that already
/// exist twice — the trap declares `max_body_mass 1.0` and `dispersion 0`, the species declares
/// `body_mass`, `wariness` and `defense` — and would drift from both on the first retune, exactly as
/// a `size_class` or a "jumpy" flag would. It would also be silently wrong on `defense`, which is
/// what actually zeroes a trap party on Marsh Grazers. So the answer is *measured* with
/// [`per_hunter_take_biomass`], through the same `hunter_profile_against` / `dispersion` seams a
/// live take resolves.
///
/// # Wear does NOT enter
///
/// Every kit is scored against [`crate::components::BandEquipment::start_stocked`] — one unworn
/// unit of everything — so a
/// herd's default is a property of **quarry × roster**, a per-world constant, and cannot reshuffle
/// under the player as their spears wear down. The same rule the picker's greying follows.
///
/// # A near-tie keeps the job default
///
/// The winner replaces [`crate::equipment_config::DefaultKitsConfig::hunt`] only when it scores more
/// than `(1 + quarry_default_kit_margin) ×` the default's own score. A default that flips on a
/// trivial retune moves under the player for reasons they cannot see. **A default that scores `0`
/// is beaten by anything positive** — "better than nothing" needs no margin, and a margin cannot be
/// expressed against zero anyway.
///
/// Ties resolve to the **earliest roster entry** (the fold keeps only a strictly greater score), so
/// two kits that price identically answer by file order rather than by iteration order.
pub fn quarry_default_hunt_kit(
    equipment: &crate::equipment_config::EquipmentConfig,
    person: CombatStats,
    species: &SpeciesDef,
) -> crate::equipment_config::KitChoice {
    let job = crate::equipment_config::KitJob::Hunt;
    let fresh = crate::components::BandEquipment::start_stocked(equipment);
    let score = |kit: &crate::equipment_config::KitChoice| {
        per_hunter_take_biomass(
            // **Against THIS animal**, so a mass-bounded weapon is scored on quarry it can actually
            // hold — the whole reason a bounded kit may win here and may not be the job default.
            equipment.hunter_profile_against(person, kit, &fresh, species.body_mass),
            equipment.dispersion(kit, &fresh),
            species,
        )
    };
    let default = equipment.default_kit(job);
    let threshold = score(&default) * (1.0 + equipment.quarry_default_kit_margin.max(0.0));
    let mut best: Option<(crate::equipment_config::KitChoice, f32)> = None;
    for kit in equipment.kits_for_job(job) {
        let value = score(&kit);
        // Strictly greater on BOTH tests: above the margin at all, and above whatever is already
        // holding the slot — which is what makes file order the tie-break.
        if value > threshold && best.as_ref().is_none_or(|(_, held)| value > *held) {
            best = Some((kit, value));
        }
    }
    best.map(|(kit, _)| kit).unwrap_or(default)
}

/// **Which kit THIS HERD wants** — the one seam every surface resolves a herd's no-kit-named default
/// through: the wire's `HerdTelemetryState::default_kit_id`, `assign_labor … hunt` and both raiding
/// verbs.
///
/// # A pen is a SOURCE AXIS, not a score
///
/// A corralled herd has **no fight stage**, so the only thing a kit can still do for it is carry the
/// meat home — and [`quarry_default_hunt_kit`] structurally cannot say that: it scores every kit
/// through [`per_hunter_take_biomass`] on a quarry the party never stalks and hands back the *range*
/// winner. That is how a corralled Rabbit Warren came to publish `trapping` — a kit whose
/// contribution at a pen is nil.
///
/// So the pen's default is a **lookup** for the kit that supplies
/// a carrier item ([`crate::carry::CarrierRow::needs_item`]), which is the one axis it can still be
/// scored on. **It is a SUGGESTION and not a rate** — the player may send any hunt kit at a pen, and
/// whichever they send is resolved through the ordinary band-wide carry like everywhere else (issue
/// #543); this only decides what the compose sheet opens on.
///
/// It is the same source-axis rule the client's picker greys on and `KitRoster.priced_source`
/// prices on, asked of the **roster** rather than answered with an id
/// ([`crate::equipment_config::EquipmentConfig::kit_supplying_lift`]).
///
/// **A roster with no carrying hunt kit falls through to the score**, which is the honest answer:
/// nothing on it helps a pen, so the herd keeps whatever the range comparison chose rather than
/// publishing an empty selection.
pub fn herd_default_hunt_kit(
    equipment: &crate::equipment_config::EquipmentConfig,
    person: CombatStats,
    species: &SpeciesDef,
    corralled: bool,
    carry: &crate::carry::CarryConfig,
) -> crate::equipment_config::KitChoice {
    let job = crate::equipment_config::KitJob::Hunt;
    if corralled {
        if let Some(kit) = equipment.kit_supplying_lift(job, carry) {
            return kit;
        }
    }
    quarry_default_hunt_kit(equipment, person, species)
}

/// **What the fight cost the party** — the band-side casualties of one hunt, in people.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct FightCasualties {
    /// Permanent losses, applied at the population `death_fraction` seam.
    pub killed: f32,
    /// Recoverable losses — surfaced, mechanically inert until the recovery slice.
    pub wounded: f32,
}

/// The `killed` above which a hunt's deaths are applied to the band — see the gate in
/// `systems::labor`'s Hunt arm for why it is a death rather than [`FightCasualties::any`].
pub const NO_DEATHS_TO_REPORT: f32 = 0.0;

/// The fewest whole lives a `HuntDanger` line reports. Casualties are fractional and are applied
/// whatever their size, but the line names whole people: a fraction that rounds to none is not
/// told as "cost 0 lives" (the turn's `hunt_report` still carries it in `hunters_killed=`).
pub const FEWEST_LIVES_TO_REPORT: u32 = 1;

/// The whole lives a hunt's fractional `killed` is told as, or `None` when it rounds below
/// [`FEWEST_LIVES_TO_REPORT`].
pub fn lives_to_report(killed: f32) -> Option<u32> {
    let lives = killed.round().max(0.0) as u32;
    (lives >= FEWEST_LIVES_TO_REPORT).then_some(lives)
}

/// "1 life" / "N lives" — the count a `HuntDanger` line names.
pub fn lives_phrase(lives: u32) -> String {
    if lives == 1 {
        "1 life".to_string()
    } else {
        format!("{lives} lives")
    }
}

impl FightCasualties {
    /// Did anyone go down at all — killed **or** wounded?
    ///
    /// **Not the `HuntDanger` gate any more.** The hunt's baseline injury risk (§4.6) makes this true
    /// on every engagement, so the feed line is gated on [`NO_DEATHS_TO_REPORT`] instead; this stays
    /// the honest "did the fight cost anything" question a test or a future readout wants.
    pub fn any(&self) -> bool {
        self.killed + self.wounded > 0.0
    }
}

/// **What one crew's gear did work for, this fight** — the crew's own narrowed kit and the strikes
/// it is charged for ([`crate::equipment_config::WearQuantum::Strike`]).
///
/// **The kit rides with the number**, so a wear site charges what actually swung without holding the
/// party beside the outcome and zipping two lists by index — the alignment that would silently
/// mis-bill a crew the day a party's crews and its charges were built in different orders.
#[derive(Debug, Clone, PartialEq)]
pub struct StrikeCharge {
    /// The crew's kit, narrowed to what it holds — so an item the crew does not carry is never
    /// charged, which is what makes a bare-handed run free.
    pub kit: crate::equipment_config::KitChoice,
    /// Strikes landed, scaled by the share of the party's damage the bodies could absorb.
    pub strikes: f32,
}

/// **One turn's fight** — how many animals the party brought down, and what it cost.
#[derive(Debug, Clone, PartialEq)]
pub struct HuntFight {
    /// **Whole animals brought down** — the bound [`quantise_animal_take`] takes as its fight arm.
    /// A source with **no fight stage at all** — the plant web alone since §4.9 item 12b — never
    /// reaches [`resolve_hunt_fight`]: it is continuous, so it hands the quantiser nothing and takes
    /// the un-quantised arm instead.
    pub brought_down: f32,
    /// **Animals a turn, UN-floored** — [`Self::brought_down`]'s rate
    /// ([`crate::combat::StruckBlow::expected_units_down`]), and what every *per-turn* readout must
    /// publish.
    ///
    /// `brought_down` is whole bodies completed **this** turn, so a party below one body per turn
    /// reads `0` on most turns and `1` on the rest — a Wild Aurochs crew of eight reads `0` forever
    /// while genuinely taking ~0.75 a turn. Because the ledger keeps every remainder, this is
    /// exactly the average `brought_down` converges to under a stationary fight, which is what makes
    /// it the honest answer to *"how many next turn"*.
    ///
    /// It carries the same clamps `brought_down` does — the retreat's `stayed` and, through it, the
    /// escapement room — because both are computed from the same absorbed blow; only the whole-animal
    /// quantiser is missing, and that is a timing effect (`project_realized_hunt`'s doc).
    pub expected_brought_down: f32,
    /// What the party lost.
    pub casualties: FightCasualties,
    /// **Was this a real fight** — `false` for the one-sided engagement of §4.5 (the animal side
    /// contributes no attack), which resolves without ceremony, cost or a battle report.
    ///
    /// **It is not the gate on casualties any more.** The hunt's own baseline injury risk fires on a
    /// harmless quarry too (§4.6), so a `false` here means *no battle report*, not *no cost*.
    pub fought: bool,
    /// **The quarry's wound ledger AFTER this turn's damage** — what a live take path stores back on
    /// [`Herd::wounds`], and what a forward projection threads into its next simulated turn.
    ///
    /// Returned by value rather than mutated through a `&mut` so [`resolve_hunt_fight`] stays a pure
    /// function of its inputs, exactly as [`crate::combat::resolve_fight`] is: a forecast can resolve
    /// the same fight the take will and simply drop the ledger.
    pub wounds: DamageLedger,
    /// **What the party's weapons are charged for** — one entry per crew that was holding something,
    /// in crew order. Empty for a pen (no fight), for a fixture party built through
    /// [`HuntingParty::uniform`] (no kit to charge), and for a forecast, which resolves the fight and
    /// drops the charge exactly as it drops the ledger.
    pub strike_charges: Vec<StrikeCharge>,
}

impl HuntFight {
    /// **Charge every crew's own kit for the blows it landed** — the one seam every take path's
    /// weapon wear goes through.
    ///
    /// A site says *"this party just fought"* and each crew pays for its own swing: the run that
    /// could not clear the quarry's defence landed nothing and is charged nothing, and a run holding
    /// no weapon has nothing in its kit to charge either. The **carry** kits are charged separately
    /// on their own quanta — this is only what was swung.
    pub fn charge_strike_wear(
        &self,
        wear: &mut crate::components::BandEquipment,
        config: &crate::equipment_config::EquipmentConfig,
    ) {
        for charge in &self.strike_charges {
            wear.wear_kit(
                config,
                &charge.kit,
                crate::equipment_config::WearQuantum::Strike,
                charge.strikes,
            );
        }
    }
}

/// **The fight stage** (`docs/plan_hunt_through_combat.md` §4) — the party engages `stayed` animals
/// and the combat subsystem decides who dies, on both sides.
///
/// This replaced a bespoke hunt formula. Before it, one event was resolved **twice**: what happened to
/// the hunters went through [`crate::combat::resolve_fight`] while what happened to the animals came
/// out of the party's *carrying capacity*, and nothing reconciled them (§0.1). Now the take's kill arm
/// **is** the resolver's enemy losses, so a party cannot succeed on one path while the other says the
/// mammoth routed them — and `plan_predators.md` §7's *"casualties resolve through a first-class
/// combat subsystem, never a bespoke hunt formula"* holds for both sides of the same fight.
///
/// # A herd is a `Force` (§4.1)
///
/// The take already quantised to whole animals, so the herd already knew its animal count. `stayed`
/// animals map to one [`Contingent`] carrying the species' [`CombatStats`], the party to one
/// `"person"` contingent at the kit-composed profile, and the enemy losses map back to whole animals
/// on the way out. [`AnimalTake`] needed no new field.
///
/// # Brought down, not killed — the split is about a force that persists
///
/// The animal side's losses are read as **`killed + wounded`**. The kill/wound split exists to model
/// *recoverable* losses for a force that fights again; a hunting party finishes what it brings down,
/// so an animal on the ground is meat either way. Reading only `killed` would apply a silent
/// few-percent haircut that varies with party size — and would break §4.6's ceiling arithmetic, which
/// is `min(engage_rate, expected_damage_per_blow / durability) × body_mass`.
///
/// # The one-sided fast path (§4.5)
///
/// **Snaring rabbits is not a war.** When the animal contributes no attack, the party's casualties are
/// *structurally* zero — there is no damage to take — so the payload, the party's `Force` and the
/// battle report are all skipped and `fought` reports `false`. It is a genuine short-circuit and **not
/// a second model**: it composes the very same [`crate::combat::blows_struck`] /
/// [`crate::combat::units_brought_down`] primitives [`crate::combat::resolve_fight`] does, so the kill
/// count is identical either way. A second *formula* for small game would recreate exactly the
/// parallel-model problem §0 exists to delete.
///
/// # The fight CARRIES OVER — a wounded animal stays wounded (§4.2)
///
/// Damage that does not finish a body this turn is banked on the quarry ([`QuarryFight::wounds`] in,
/// [`HuntFight::wounds`] out), so twenty hunters with weak spears wear a mammoth down over several
/// turns instead of bouncing off it forever. **Without it a fight that does not finish a body would
/// be forgotten**: a party whose blows are light against a heavy body would bounce off it every turn
/// and never kill anything, on any horizon, however long it kept at it.
///
/// **Every pairing has a chance to land** ([`crate::combat::landing_chance`]), so there is no
/// threshold to be absolute about. What keeps eight hundred bare-handed people off a mammoth is
/// close combat: at most `close_combat_max` of them reach the one body, each landing a feeble blow
/// against its `defense`. Why banking a *flow* is right where banking the escapement *stock* was not is recorded
/// on [`DamageLedger`], because that is the objection this design invites.
///
/// # The hunt itself injures people (§4.6)
///
/// On top of whatever the quarry does, the hunt carries a **baseline injury risk** —
/// [`HuntCrew::injury_damage_per_animal`] × the animals engaged, run through the resolver's own
/// severity arithmetic ([`crate::combat::units_brought_down`]) and **added to** the fight's
/// casualties rather than reported beside them. Hunters fall, are trampled in a drive, cut
/// themselves butchering; a harmless animal is not a risk-free day out. It scales with the
/// **engagement**, not with the quarry, so it is one lever rather than a per-species field.
///
/// A non-finite or non-positive `stayed`, or a party of nobody, is returned unchanged with no fight
/// and no injuries at all.
///
/// **A PEN NEVER REACHES THIS FUNCTION.** It is routed to [`slaughter`] by [`resolve_hunt_kill`], on
/// [`herd_fight_stage`]'s answer — which is what the sentence that used to stand here (*"a penned
/// animal is not stalked, not fought, not wary and not dangerous"*) described back when the pen
/// expressed its exemption as an infinite engagement bound. Two thirds of that sentence are now
/// false: a penned animal IS stalked (the keepers' handling rate bounds the take) and IS wary
/// (`pen_wariness`). Only *not fought* and *not dangerous* survive, and they survive one seam over.
pub fn resolve_hunt_fight(
    stayed: f32,
    // **The party's strength — the TAKE crew's head count, and nothing else** (the same term
    // [`animals_engaged`] is handed, `docs/plan_standing_upkeep.md` §2.2). The retired build dip
    // scaled it, on the reasoning that hands gentling a herd are hands not fighting it; that is a
    // statement about a *shared* crew, and the player states the two crews separately now, so the
    // hunters here are only ever hunters.
    hunters: f32,
    party: &HuntingParty,
    quarry: &QuarryFight,
    // **Live or forecast** — whether the attack rolls are drawn from a per-event seed or read off
    // their own binomial (`docs/plan_hunt_through_combat.md` §6.4). The forecast paths hand over a
    // [`HuntDraw::Quantile`], which is what lets the preview resolve *this* function rather than a
    // second copy of it.
    draw: HuntDraw,
) -> HuntFight {
    // The tuning this fight resolves at, with the caller's draw mode folded in — one substitution,
    // so the one-sided arm and `combat::resolve_fight` cannot disagree about whether to roll.
    let tuning = CombatTuning {
        draw: draw.strike(),
        ..party.tuning
    };
    if !stayed.is_finite() || stayed <= 0.0 || hunters <= 0.0 {
        return HuntFight {
            brought_down: stayed,
            // No fight ran, so the rate is the bound itself — `<= 0` for an empty engagement, and
            // a non-finite one for a caller that passed no bound. Quantising nothing and rating
            // nothing are the same answer here.
            expected_brought_down: stayed,
            casualties: FightCasualties::default(),
            fought: false,
            wounds: quarry.wounds,
            // **Nobody swung.** A pen, an empty engagement or a party of nobody wears no weapon —
            // this is `docs/plan_denial_raid.md` §1.2's "never for turns elapsed", as a `Vec` that
            // is simply empty.
            strike_charges: Vec::new(),
        };
    }
    // **A PART-BUILT PEN SLAUGHTERS ITS FENCED SHARE AND FIGHTS THE REST.** The animals that stayed
    // are split by the share of the fence that is up: that share goes down outright (no gate, no
    // grind, no wounds taken by the keepers), banked onto the same wound ledger as whole bodies so a
    // part body carries between turns exactly as a fought one does; the rest is the ordinary fight,
    // with every hunter still on it. At `fenced == 0` this is the fight untouched.
    if quarry.fenced > NOTHING_FENCED {
        let penned = stayed * quarry.fenced;
        let mut fought =
            resolve_hunt_fight(stayed - penned, hunters, party, &quarry.unfenced(), draw);
        let slaughtered = fought.wounds.bank_units(penned, &quarry.profile);
        fought.brought_down += slaughtered;
        fought.expected_brought_down += penned;
        return fought;
    }
    // **What the activity costs whoever shows up** (§4.6) — resolved before the quarry is even asked
    // whether it fights back, because it does not depend on the answer.
    let injuries = hunt_injuries(stayed, hunters, party);
    let mut wounds = quarry.wounds;
    if quarry.effective_attack() <= 0.0 {
        // **The one-sided engagement.** The animal cannot hurt anyone, so the fight itself costs
        // nothing and the kill is all the resolver would have computed.
        //
        // **Summed over the crews, exactly as the resolver sums its contingents**, through the same
        // [`combat::blows_struck`] — close combat, the roll and the lucky blow — so the
        // short-circuit stays a short-circuit and not a second model. Each crew draws from its own
        // stream (the seed offset by its index) so two crews do not replay one uniform.
        let blows_per_crew: Vec<combat::Blows> = party
            .crews
            .iter()
            .enumerate()
            .map(|(index, crew)| {
                combat::blows_struck_seeded(
                    hunters * crew.share,
                    &crew.hunter,
                    combat::NEUTRAL_LANDING,
                    &quarry.profile,
                    stayed,
                    &tuning,
                    draw.seed().wrapping_add(index as u64),
                )
            })
            .collect();
        let landed_per_crew: Vec<f32> = blows_per_crew.iter().map(|blows| blows.landed).collect();
        let damage: f32 = blows_per_crew.iter().map(|blows| blows.damage).sum();
        let laws = party_swing_laws(party, hunters, &quarry.profile, stayed, &tuning);
        let blow = strike_the_quarry(
            &mut wounds,
            damage * tuning.lethality,
            &laws,
            &quarry.profile,
            stayed,
            &tuning,
        );
        return HuntFight {
            brought_down: blow.units_down,
            expected_brought_down: blow.expected_units_down,
            casualties: injuries,
            fought: false,
            wounds,
            strike_charges: strike_charges(
                party,
                &landed_per_crew,
                absorbed_share(blow.absorbed, damage * tuning.lethality),
            ),
        };
    }
    let payload = FightPayload {
        sides: vec![
            Force {
                id: HUNTING_PARTY_FORCE,
                posture: Posture::Aggressor,
                // **ONE CONTINGENT PER CREW**, because the resolver rolls every attacker/target pair
                // on that attacker's own `attack` and crowd shape ([`combat::resolve_fight`]): a
                // bare-handed run inside a speared party lands on its own odds, where one averaged
                // profile would have let it borrow the spears' attack. Nothing about the resolver
                // changes — the party is simply described honestly.
                contingents: party
                    .crews
                    .iter()
                    .enumerate()
                    .map(|(index, crew)| {
                        Contingent::new(
                            hunter_contingent_id(index),
                            hunters * crew.share,
                            crew.hunter,
                        )
                    })
                    .collect(),
            },
            Force {
                id: QUARRY_FORCE,
                posture: Posture::Defender,
                contingents: vec![Contingent::new(
                    ContingentId::from(QUARRY_CONTINGENT),
                    stayed,
                    quarry.fighting_profile(),
                )],
            },
        ],
        // The engagement's hex is the herd's, and the placeholder resolver ignores it; a hunt has no
        // second tile to name.
        terrain: Vec::new(),
        seed: draw.seed(),
    };
    let outcome = combat::resolve_fight(&payload, &tuning);
    let mut quarry_damage = 0.0_f32;
    let mut casualties = injuries;
    // **What each crew landed**, in crew order — the party force's rows come back in the order its
    // contingents were built, which is the crew order.
    let mut landed_per_crew: Vec<f32> = Vec::with_capacity(party.crews.len());
    for result in &outcome.results {
        if result.force == QUARRY_FORCE {
            // **The DAMAGE, not the bodies.** The resolver's own `killed + wounded` has already been
            // divided by `durability` and clamped, so it cannot be banked; the raw flow can, and the
            // ledger below is what turns it into whole animals — this turn's and every earlier
            // turn's together.
            quarry_damage += result.damage_dealt;
        } else {
            // **Every non-quarry result**, which is now one per crew rather than one per party —
            // the loop already summed them and still does, so a party's losses are the whole
            // party's however its gear divided it.
            casualties.killed += result.killed;
            casualties.wounded += result.wounded;
            landed_per_crew.push(result.strikes_landed);
        }
    }
    let laws = party_swing_laws(party, hunters, &quarry.fighting_profile(), stayed, &tuning);
    let blow = strike_the_quarry(
        &mut wounds,
        quarry_damage,
        &laws,
        &quarry.profile,
        stayed,
        &tuning,
    );
    HuntFight {
        // **Whole animals** — the same rule `quantise_animal_take` exists for. A fractional kill left
        // un-floored would let `killed_biomass` and the reported `killed` count disagree, so the
        // ledger hands back only completed bodies and keeps the remainder.
        brought_down: blow.units_down,
        // …and the same blow before the floor, for the readouts that must answer *per turn* — see
        // the field.
        expected_brought_down: blow.expected_units_down,
        casualties,
        fought: true,
        wounds,
        strike_charges: strike_charges(
            party,
            &landed_per_crew,
            absorbed_share(blow.absorbed, quarry_damage),
        ),
    }
}

/// **The swing distribution of every crew of `party` at `stayed` bodies of `target`** — what
/// [`combat::resolve_fight`] rolls for the party's contingents, read as laws so a forecast can take
/// the clamp's expectation ([`combat::expected_absorbed_damage`]).
pub(crate) fn party_swing_laws(
    party: &HuntingParty,
    hunters: f32,
    target: &CombatStats,
    stayed: f32,
    tuning: &CombatTuning,
) -> Vec<combat::SwingLaw> {
    party
        .crews
        .iter()
        .map(|crew| {
            combat::swing_law(
                hunters * crew.share,
                &crew.hunter,
                combat::NEUTRAL_LANDING,
                target,
                stayed,
                tuning,
            )
        })
        .collect()
}

/// **Bank one turn's blow on the quarry's ledger — the live blow, or a forecast's TRUE
/// EXPECTATION of it.** The ledger clamps a blow at the bodies standing
/// ([`DamageLedger::strike_blow`]), and a clamp is concave: a forecast at the point estimate
/// ([`combat::StrikeDraw::is_expectation`]) therefore banks `E[min(D, cap)]` over the roll's
/// distribution ([`combat::expected_absorbed_damage`]) rather than `min(E[D], cap)`, which would
/// quote the take of a fight whose lucky blows and spread spill past what stands as if they never
/// did. A live blow, and every other quantile (where the clamp commutes with the quantile), is
/// banked as drawn. `dealt` is the un-clamped damage the wear charge is scaled against.
fn strike_the_quarry(
    wounds: &mut DamageLedger,
    dealt: f32,
    laws: &[combat::SwingLaw],
    quarry: &CombatStats,
    stayed: f32,
    tuning: &CombatTuning,
) -> combat::StruckBlow {
    if !tuning.draw.is_expectation() {
        return wounds.strike_blow(dealt, quarry, stayed);
    }
    let cap = combat::damage_absorbed(f32::INFINITY, quarry, stayed);
    let lethality = tuning.lethality.max(f32::EPSILON);
    let expected = combat::expected_absorbed_damage(laws, cap / lethality) * tuning.lethality;
    // Already under the cap, so the ledger's own clamp is the identity; `absorbed` over `dealt` is
    // then the share of the swing that did work, which the wear charge scales by.
    wounds.strike_blow(expected, quarry, stayed)
}

/// **How much of a party's blow the bodies could take, as a fraction** — the scale a strike charge
/// is billed at (`.claude/rules/core_sim/equipment.md` → "Wear follows the work actually done").
///
/// Ten hunters deal enough damage for five deer with two standing: two-fifths of the swing went into
/// a body, so two-fifths of the party's spears did work. **`1.0` when nothing was dealt** — there is
/// nothing to scale, and the strike count it multiplies is zero anyway; answering `0/0` as `0` would
/// read the same but hides which of the two is the reason.
fn absorbed_share(absorbed: f32, dealt: f32) -> f32 {
    if dealt > 0.0 {
        (absorbed / dealt).clamp(0.0, 1.0)
    } else {
        WHOLE_BLOW_LANDED
    }
}

/// The absorbed share of a blow that dealt nothing — see [`absorbed_share`].
const WHOLE_BLOW_LANDED: f32 = 1.0;

/// **One [`StrikeCharge`] per crew that is holding something** — its landed strikes, scaled by the
/// share of the party's damage the bodies could absorb.
///
/// A crew with **no kit** ([`HuntCrew::kit`] `None`) is skipped rather than charged zero: a fixture
/// or reference party has no ledger behind it, which is a different statement from *"this crew swung
/// and wore nothing out"*.
fn strike_charges(
    party: &HuntingParty,
    landed_per_crew: &[f32],
    absorbed_share: f32,
) -> Vec<StrikeCharge> {
    party
        .crews
        .iter()
        .zip(landed_per_crew)
        .filter_map(|(crew, landed)| {
            crew.kit.as_ref().map(|kit| StrikeCharge {
                kit: kit.clone(),
                strikes: landed * absorbed_share,
            })
        })
        .collect()
}

/// **The hunt's own hazard, resolved into people** (`docs/plan_hunt_through_combat.md` §4.6) —
/// [`HuntCrew::injury_damage_per_animal`] × the animals engaged, put through
/// [`crate::combat::units_brought_down`] — the very primitive that turns an enemy's damage into
/// bodies — and **added into** the fight's own [`FightCasualties`] rather than reported beside them.
/// The party's `lethality` scales it, so a detached raid's `expedition_danger_multiplier` reaches it
/// like every other blow.
///
/// **It is not gated**: a ravine does not have to beat your `defense` to hurt you, so
/// the roll ([`crate::combat::landing_chance`]) is deliberately absent here.
///
/// # Always WOUNDED, never killed — and that is the gate doing its job, not an exemption
///
/// What makes a blow lethal is an attacker landing it past your defense; a hunt's hazards have no
/// attacker, so they land as `wounded` — the resolver's own name for a loss a force takes and keeps.
/// It is also what keeps this *texture* instead of a second combat model:
/// [`crate::components::available_workers`] **floors** a cohort's working scalar, so **any** fatality,
/// however fractional, costs a whole worker of throughput on the spot. A four-hunter raid that lost a
/// quarter of its capacity the first time it engaged a rabbit would be a balance change wearing a
/// flavour note's clothes.
///
/// # PER CREW, because `exposure` is a kit's
///
/// Each crew works its own share of the engagement (`stayed × share`) and is hurt at its own
/// `injury_damage_per_animal`, so the half of a party carrying the stand-off device takes the
/// stand-off's hazard and the half that closed with the animal takes the full one. Both the hazard
/// and the crew it is capped against scale by the same `share`, so a **uniformly** exposed party is
/// arithmetically identical to the single-profile form this replaced.
fn hunt_injuries(stayed: f32, hunters: f32, party: &HuntingParty) -> FightCasualties {
    let wounded = party
        .crews
        .iter()
        .map(|crew| {
            let hazard = crew.injury_damage_per_animal.max(0.0)
                * stayed
                * crew.share
                * party.tuning.lethality;
            combat::units_brought_down(hazard, &crew.hunter, hunters * crew.share)
        })
        .sum();
    FightCasualties {
        killed: NO_FATAL_HUNTING_ACCIDENTS,
        wounded,
    }
}

/// The baseline hunting hazard's fatal share — see [`hunt_injuries`] for why it is `0` rather than
/// the resolver's severity split.
const NO_FATAL_HUNTING_ACCIDENTS: f32 = 0.0;

/// The hunting party's side of a hunt fight — the aggressor.
const HUNTING_PARTY_FORCE: ForceId = ForceId(0);
/// The herd's side of a hunt fight — the defender.
const QUARRY_FORCE: ForceId = ForceId(1);
/// **One crew's contingent key** — the `person` row of the creatures roster, suffixed with the
/// crew's index so a partly-equipped party's runs are distinct contingents rather than one id
/// repeated.
///
/// Nothing downstream branches on it (`resolve_hunt_fight` sums every non-quarry result), so the
/// suffix is for legibility in a `FightOutcome` rather than for a consumer — but two contingents
/// sharing a key is the kind of thing a future report groups by, and it would silently merge two
/// crews that are deliberately not the same.
fn hunter_contingent_id(index: usize) -> ContingentId {
    ContingentId(format!("{HUNTER_CONTINGENT}#{index}"))
}

/// The party's contingent key stem, matching the `person` row of the creatures roster.
const HUNTER_CONTINGENT: &str = "person";
/// The herd's one contingent key. The species name is *not* used: it would make the key vary by
/// quarry for no consumer, and nothing downstream reads it.
const QUARRY_CONTINGENT: &str = "quarry";

/// **The stream seed a forecast's fight hands to [`crate::combat::resolve_fight`], and never reads.**
///
/// A projection cannot know the tick it is projecting, so it cannot compose the per-event seed the
/// live take will use — and it no longer tries: a forecast resolves at [`HuntDraw::Quantile`], which
/// makes **no draw at all**, so the payload's `seed` is inert by construction rather than by luck.
/// It survives because `FightPayload` requires the field.
///
/// It used to be the constant a forecast *did* draw with, on the reasoning that the fight's
/// draw was unobservable at an all-landing roll. True, and the wrong shape: it would report an
/// arbitrary sample as the answer. See
/// [`HuntDraw`].
pub const FORECAST_FIGHT_SEED: u64 = 0;

/// **THE whole-animal quantiser** (intensification ladder slice 8) — the one place a take is rounded
/// to animals, shared by **every rung**: `systems::hunt_take` (the resident band + the scout's
/// replenish), `systems::expedition_take_biomass` (the hunting party + its forward-simulated
/// forecast), the **pen**'s corral-tend branch of `advance_labor_allocation`, and
/// [`forecast_expected_take`] (the pre-commit preview) — so no two hunters or keepers of a herd can
/// disagree about what a kill is.
///
/// **Whole animals everywhere — you cannot slaughter half a cow either.** The pen quantises for the
/// exact reason the hunt does; see [`SourceYieldForecast::managed_yield`] for why it nonetheless
/// *reads* steady.
///
/// **A herd is not a fluid.** You kill *whole animals*, and a big animal is a lot of food at once:
/// ```text
/// carryable = ceil(collection / body_mass), never below 1   // whole animals the party can haul
/// killed    = min(carryable, brought_down)                  // …of the ones it put on the ground
/// carried   = min(killed × body_mass, collection)   // what the pack seats
/// wasted    = killed × body_mass − carried          // a raid's / expedition's loss; a hunt keeps it
/// ```
///
/// # ⛔ THE ESCAPEMENT ROOM IS NOT A BOUND HERE — EVERY CALLER SPENDS IT BEFORE THE TAKE
///
/// `killed` used to carry a third arm — `affordable = floor(policy_ceiling / body_mass)` — and an
/// `affordable < 1 ⇒ take nothing` early return with it. Both are gone, and the *ceiling* parameter
/// went with them, because a bound applied to bodies already on the ground is a bound in the wrong
/// place. A hunt clamps its **engagement** by the room before the retreat and the fight
/// ([`resolve_hunt_engagement`], [`animals_affordable`]) — at **every** rung since §4.9 item 12b,
/// the pen included — so the arm was provably dead on every path, and the one caller that had **no**
/// bound of its own (the pen, back when it collected through a helper of its own) stayed invisible
/// for exactly as long as this one silently covered for it. Restraint is free precisely because of
/// that ordering (`docs/plan_hunt_through_combat.md` §1).
///
/// **The wait-for-regrowth turn is unchanged; it is stated at those call sites instead.** A source
/// that cannot spare a whole animal reaches this function with `brought_down == 0` — the same
/// nothing the early return used to hand back — so the hunt still pauses while the herd regrows.
/// Constant escapement, discretised: the rhythm falls straight out as `body_mass / MSY` turns per
/// animal at the operating point — small game every turn, boar/deer ~2, mammoth ~7, *then you eat
/// for a week*.
///
/// One clause still carries the design:
/// - **`max(1, carryable)` — you cannot half-kill a mammoth.** A party that cannot carry a whole
///   animal may still take one and **waste most of it**. That is not forbidden and not hidden: it is
///   what makes party size mean *"how much of the kill do you keep"* (one hunter keeps 80% of a boar,
///   33% of a steppe runner, **5%** of a mammoth; ~20 hunters bring a whole mammoth home).
///
/// `body_mass <= 0` is impossible (`FaunaConfig::validate` requires it finite & positive on every
/// species) and would mean a herd of infinitely many animals; it takes **nothing** and screams in a
/// debug build, rather than letting `floor(x / 0) = inf` strip the whole stock in one turn.
/// **QUANTISATION STAYS IN BIOMASS SPACE — never derive an animal count from a food number.**
///
/// This *used* to be a precision note, on the premise that flooring in provisions-space and in
/// biomass-space give the same animal count "because the conversion is a positive linear factor and a
/// positive linear factor cancels". Since the per-species yield vector
/// ([`crate::fauna_config::HuntYield`], `docs/plan_hunt_yield_model.md`) that premise is **false**:
/// an **inedible** species has `provisions_per_biomass == 0`, which is not a *positive* factor, so
/// `floor(food_ceiling / food_per_animal)` is `0/0` — `NaN`, not 3 wolves. Counting animals off food
/// is therefore not a rounding hazard but a **category error**, and every quantiser
/// ([`quantise_animal_take`], [`whole_animals`], [`hunt_haul_workers`]) takes biomass.
///
/// The epsilon survives because the *precision* problem it solved is still real wherever a biomass
/// ratio is compared against a separately-computed one: `0.02` is stored as `0.019999999552965164`,
/// so 60 hunters on a mammoth read `2400 / 800 = 3.0` exactly one way and `2.9999998` the other.
/// `floor` then says **3 animals** vs **2**, and the preview under-quotes the take by a whole mammoth
/// (caught by `exported_snapshot_fields_reproduce_band_hunt_take`).
///
/// `f32` carries ~1.2e-7 relative precision and each side takes a couple of roundings, so `1e-6`
/// clears the error by an order of magnitude while staying far below any *real* gap: a take genuinely
/// this close to a whole animal would need `body_mass` tuned to seven significant figures. And it is
/// self-correcting either way — `carried` is clamped to `collection` regardless, so at worst one more
/// animal is counted killed.
const ANIMAL_COUNT_EPSILON: f32 = 1e-6;

/// **How many whole animals the source can spare** — [`whole_animals`] of a policy ceiling, exposed
/// so a take path can bound its **engagement** by it before the fight
/// (`docs/plan_hunt_through_combat.md` §1: the escapement floor bounds `engaged`, not `killed`).
///
/// That ordering is what makes **restraint free**. Bounding the kill instead would have a party at
/// its floor engage normally, take casualties, wear its kit, and then decline to kill what it had
/// already fought — and killing without taking is denial, not restraint.
///
/// **EVERY path applies it, forecast paths included, and the retreat is why.** It used to be
/// live-only, on the argument that the quantiser re-clamps the kill by this same `affordable`
/// whatever the engagement was — true while [`animals_that_stay`] was the identity at `wariness 0`,
/// and **false the moment the roster authored a real wariness** (`docs/plan_hunt_through_combat.md`
/// §3.1). The retreat is a *fraction* of whatever it is handed, so a forecast that retreats the
/// party's full reach and clamps afterwards runs the retreat on a **different population** than the
/// take does, and over-quotes whenever the escapement room binds below that reach — the steady state
/// of an ordinary hunt. 20 hunters on a Rabbit Warren with room for 37: the take engages 37, keeps
/// ~9 and kills ~9; a forecast engaging 200 keeps 50 and quotes the whole 37. So the clamp belongs
/// **before** the retreat on the forecast paths too, which is exactly where the take applies it.
///
/// A non-finite `body_mass` (never reachable — `FaunaConfig::validate` pins it finite-positive) is
/// answered `0`, matching [`quantise_animal_take`]'s own guard.
pub fn animals_affordable(policy_ceiling: f32, body_mass: f32) -> f32 {
    if !body_mass.is_finite() || body_mass <= 0.0 {
        return 0.0;
    }
    whole_animals(policy_ceiling.max(0.0), body_mass)
}

// **RETIRED: `animals_handled(handling, policy_ceiling, body_mass)`** — the pen's own collection
// stage, `min(floor(handling), animals_affordable(ceiling))`, and the last piece of the separate
// take path a fenced herd used to run.
//
// It went with that path (`docs/plan_standing_upkeep.md` §4.9 item 12b). A pen is taken through
// `systems::hunt_take` now, so its two surviving terms are already there and stated once for every
// rung: the room clamp is `reach.min(animals_affordable(ceiling))` inside
// [`resolve_hunt_engagement`], and the whole-animal floor is [`resolve_hunt_fight`]'s. What this
// function could not express is the two stages the pen was exempt from — the retreat and the fight —
// which is exactly why it had to go rather than gain arguments.
//
// A gravestone rather than a shim: every former call site holds a `&Herd`, so keeping a
// fightless collection helper around is precisely how one rung would quietly stop fighting again.

/// **[`animals_affordable`] AS A RATE — the same room, unrounded.** `ceiling ÷ body_mass`, with no
/// whole-animal floor under it.
///
/// # Why the floored form is wrong for a curve, and only for a curve
///
/// A take puts **bodies** on the ground, so `animals_affordable` is right wherever a turn is being
/// resolved. A [`hunt_crew_take_curve`] row is a **rate**, and the whole-animal quantum on this web
/// is a *timing* effect the herd's own biomass integrates — `SpeciesDef::body_mass`'s config note
/// says it outright: *"when the herd cannot yet spare a whole animal the hunt PAUSES and the herd
/// regrows; that wait is constant escapement, discretised, and the herd's own biomass is the
/// accumulator (there is no credit meter)."* Flooring a rate against that quantum therefore reports
/// a **cadence as a never**.
///
/// It is the same correction [`HuntFight::expected_brought_down`] already makes one stage later, for
/// the same reason and in the same words — the fight arm was floored to whole animals too, and a
/// curve of zeroes was published for crews genuinely taking `0.75` a turn. The room arm simply did
/// not get the treatment at the time.
///
/// Reported from play on a **Wild Aurochs** (`body_mass 120`, wild `r 0.09`) standing on its 50%
/// floor at 1200 of 2400 biomass: next turn's room is `0.09 × 1200 × 0.5` = **54 biomass — 0.45 of
/// one body** — which floors to **zero animals**, so every crew size read `0`, the sheet said the
/// hunters bring down nothing, and the stepper offered no crew to assign. The herd pays one aurochs
/// about every two and a half turns.
///
/// **The floor is untouched on every take path**, which is what makes this safe: only
/// [`EngagementQuantum::Rate`] reaches this function.
pub fn animals_sparable(policy_ceiling: f32, body_mass: f32) -> f32 {
    if !body_mass.is_finite() || body_mass <= 0.0 {
        return 0.0;
    }
    policy_ceiling.max(0.0) / body_mass
}

/// **IS AN ENGAGEMENT COUNTED IN BODIES, OR AS A RATE?** — carried as a type rather than inferred
/// from [`HuntDraw`], because *whether to roll* and *what unit the answer is in* are independent and
/// the one caller that wants a rate is a forecast that could just as easily have wanted bodies.
///
/// The whole-animal quantum belongs to a **turn**, not to the model: the herd's own biomass carries
/// the remainder between turns, so a source sparing four fifths of a body a turn genuinely pays one
/// body every five turns. A reading that describes one turn must round; a reading that describes a
/// *rate* must not, or it reports that cadence as a never.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EngagementQuantum {
    /// **A turn** — the room and the retreat are floored to whole animals, because that is what
    /// hits the ground. Every take path and every per-turn forecast.
    WholeAnimals,
    /// **A rate** — neither is floored. [`hunt_crew_take_curve`] alone, whose rows are documented as
    /// a per-turn rate and are already un-floored at the fight stage
    /// ([`HuntFight::expected_brought_down`]).
    Rate,
}

/// Whole animals in `available` biomass, at `body_mass` each — `floor`, with
/// [`ANIMAL_COUNT_EPSILON`] of relative slop so the same take counts the same animals whether it is
/// quantised in biomass or in provisions.
fn whole_animals(available: f32, body_mass: f32) -> f32 {
    whole_units(available / body_mass)
}

/// [`whole_animals`] for a count that is **already** in animals — the same `floor` and the same
/// [`ANIMAL_COUNT_EPSILON`], factored out so a rate expressed in animals and one expressed in
/// biomass round on one rule rather than two copies of it.
fn whole_units(count: f32) -> f32 {
    (count * (1.0 + ANIMAL_COUNT_EPSILON)).floor()
}

/// **How many animals a pack of `collection` biomass stops a party killing** — `ceil`, never below
/// one body ([`ONE_WHOLE_ANIMAL`]).
///
/// # It rounds UP because the top animal of a load is killed whole
///
/// The carry arm used [`whole_animals`], and flooring it left the pack's last part-load **unused**:
/// a party able to carry `1.5` bodies killed `1`, carried `1`, and left half its capacity idle every
/// turn of the game. Rounding up kills the animal the pack cannot seat whole — the general form of the
/// `max(1)` arm that has always said *"a party that cannot carry one still takes one"*. A hunt keeps
/// the whole carcass; a raid or an expedition carries what fits and wastes the rest. `ceil` and
/// that floor are the same statement about the indivisibility of the animal, one of them stated for
/// every load rather than only for a load under one body.
///
/// **`max(1)` therefore only survives for a pack with no room at all** — a raid whose pack is
/// exactly full, where `ceil(0) == 0` would stall the trip instead of ending it on one forced
/// partial kill (`systems::expeditions::expedition_take_biomass`).
///
/// The slop is [`ANIMAL_COUNT_EPSILON`]'s, applied **downward** because the rounding is upward: a
/// collection of exactly three bodies must seat three, not four on a last-mantissa-bit overshoot.
fn animals_the_pack_seats(collection: f32, body_mass: f32) -> f32 {
    let ratio = collection / body_mass;
    (ratio * (1.0 - ANIMAL_COUNT_EPSILON))
        .ceil()
        .max(ONE_WHOLE_ANIMAL)
}

/// ⛔ **WHAT ONE PORTER WALKS HOME** — one hunter's carry, seated in **whole animals**, or a pack's
/// worth of a carcass too big for one pack.
///
/// A work party's caravan dispatches a hunter each time its load holds one of these
/// (`crate::work_party`). It is the carrying-home reading of the pack, which is **not** the
/// kill-stop reading [`animals_the_pack_seats`] answers:
///
/// - **That one rounds UP**, because it answers *how many animals does a pack stop a party killing*
///   — the animal the load cannot seat whole is still killed whole (and a hunt keeps all of it).
/// - **This one rounds DOWN** ([`whole_animals`]), because it answers *what does one porter
///   actually shoulder*. Nobody walks away from a party's load: what one porter cannot seat whole
///   stays in the load for the next one, so there is no remainder to round up into.
///
/// **A quarry heavier than one pack goes as a pack's worth** (`carry`), and the rest of it stays in
/// the load — the mammoth case. An unbounded carry (a pen that is a larder) seats the whole load,
/// which the caller reads as *one porter takes everything there is*.
pub fn one_pack_biomass(carry: f32, body_mass: f32) -> f32 {
    if !carry.is_finite() {
        return carry;
    }
    let carry = carry.max(0.0);
    if !body_mass.is_finite() || body_mass <= 0.0 || body_mass >= carry {
        return carry;
    }
    whole_animals(carry, body_mass) * body_mass
}

pub fn quantise_animal_take(
    collection: f32,
    body_mass: f32,
    brought_down: f32,
    stop: EngagementStop,
) -> AnimalTake {
    if !body_mass.is_finite() || body_mass <= 0.0 {
        debug_assert!(
            false,
            "body_mass must be finite and positive (FaunaConfig::validate enforces it); got {body_mass}"
        );
        return AnimalTake::default();
    }
    let collection = collection.max(0.0);
    // **What the pack seats, rounded UP** — see [`animals_the_pack_seats`]: the animal the load
    // cannot hold whole is still killed whole, carried as far as the pack goes and wasted after
    // that.
    let carryable = animals_the_pack_seats(collection, body_mass);
    // **`brought_down` is the OTHER bound, and on a hunt it is THE FIGHT**
    // (`docs/plan_hunt_through_combat.md` §4): the animals the party actually put on the ground,
    // which the engagement bound (§2) already caps from above because you cannot bring down an
    // animal you never reached. It arrives already **whole** — [`resolve_hunt_fight`] floors it at
    // every rung — so `killed` below stays integral and `killed_biomass` cannot disagree with the
    // reported count.
    //
    // **The carry arm is the ONE thing a denial raid drops** ([`EngagementStop`],
    // `docs/plan_denial_raid.md` §1): a hunting party stops engaging once its pack is full, a denial
    // party never stops. The `carried` line below is untouched by the choice, so a raid still banks
    // whatever it can haul and the rest becomes [`AnimalTake::wasted`].
    let killed = match stop {
        EngagementStop::WhenPackFull => carryable.min(brought_down.max(0.0)),
        EngagementStop::Never => brought_down.max(0.0),
    };
    let killed_biomass = killed * body_mass;
    let carried = killed_biomass.min(collection);
    AnimalTake {
        // `killed` is the animals a fight put on the ground — a finite whole count bounded by the
        // source's own room at every rung, so the cast is safe.
        killed: killed as u32,
        carried,
        wasted: (killed_biomass - carried).max(0.0),
    }
}

/// **WHICH of the take's five bounds actually stopped this hunt**
/// (`docs/plan_hunt_through_combat.md` §6.6) — a fact the resolution produces, carried on the hunt
/// report so a player can tell *"there was nothing left to take"* from *"we could not reach them"*.
///
/// It exists because §11's first open question has a specific failure mode: for most species the
/// escapement floor binds long before engagement does, so an `engage_rate` authored too low becomes a
/// **second, invisible floor**. Naming the bound is what makes that visible instead of mysterious.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HuntTakeBound {
    /// **Reach** — the party brought down everything that stayed, and could have used more hands
    /// (§2). This is the bound an under-authored `engage_rate` hides behind.
    Engagement,
    /// **The escapement floor** — the herd could not spare another whole animal above where the crew
    /// stops. Also the bound of a turn that takes nothing at all and waits for regrowth.
    Floor,
    /// **The party's own throughput** — the herd could spare another animal and the crew simply could
    /// not process one yet, because its kill-credit bank (`systems::expedition_take_biomass`) has not
    /// banked a whole body.
    ///
    /// **It is split out of [`Self::Floor`] because the two have opposite remedies**, and conflating
    /// them was a real defect: an 8-hunter raid on a full Thunder Mammoth herd banks toward one
    /// 800-unit body for several turns while fifteen mammoths stand there, and reporting *"the herd
    /// could not spare another whole animal"* there is simply false. `Floor` says *leave, there is
    /// nothing here*; `Throughput` says *bring more hands*.
    ///
    /// Only a **detached party** can report it — a resident band's ceiling is the escapement stock
    /// itself, with no bank between the herd and the crew (`systems::hunt_take`).
    Throughput,
    /// **Carry** — more went down than the party could haul, so the remainder is
    /// [`AnimalTake::wasted`].
    Carry,
    /// **The fight** — the party reached more animals than it could put on the ground (§4). At the
    /// gate this is the *"hunters die, nothing is killed"* outcome §6.5 warns about before launch.
    Fight,
}

impl HuntTakeBound {
    /// Stable wire/detail key, the `as_str` convention every wire enum in this crate uses.
    pub fn as_str(self) -> &'static str {
        match self {
            HuntTakeBound::Engagement => "engagement",
            HuntTakeBound::Floor => "floor",
            HuntTakeBound::Throughput => "throughput",
            HuntTakeBound::Carry => "carry",
            HuntTakeBound::Fight => "fight",
        }
    }
}

/// **Which bound [`quantise_animal_take`] actually hit**, read off the same terms and through the
/// same [`whole_animals`] helper — so the reported bound and the paid take cannot disagree about
/// what "affordable" or "carryable" mean.
///
/// **Precedence on a tie is `Floor/Throughput → Carry → Fight/Engagement`, and it is stated rather
/// than incidental.** Ties are common (a crew sized exactly to its ceiling), and the first arm is the
/// one that is true of the *source*: when the herd has nothing more to spare, that is the fact the
/// player needs whatever else was also tight.
///
/// The last two arms split one `min`: `brought_down` is capped by `stayed` from above, so bringing
/// down **everything that stayed** means reach was the limit, and bringing down less means the fight
/// was.
///
/// # The first arm splits too, on `escapement_room`
///
/// `take_ceiling` is what the quantiser was handed, and on a **detached party** that is not the herd's
/// escapement room: it is the party's kill-credit bank clamped to that room
/// (`systems::expedition_take_biomass`). Reading the ceiling alone therefore cannot tell *"the herd
/// has nothing left"* from *"the crew has not banked a body yet"* — it called both `Floor`, on a herd
/// with fifteen animals standing in it. `escapement_room` is the herd-side number the ceiling was
/// clamped against, and comparing the two **in whole animals** is what splits them: the bank only
/// costs the party a kill when it holds back a *whole* body, which is the same granularity the take
/// itself pays at.
pub fn hunt_take_bound(
    // What [`quantise_animal_take`] was handed — the same term, so the report cannot name a bound the
    // take did not hit.
    take_ceiling: f32,
    // **The herd's own room above the floor**, which `take_ceiling` may be smaller than. A resident
    // band passes its ceiling here unchanged: its ceiling *is* the escapement stock, so `Throughput`
    // is unreachable for it by construction rather than by a flag.
    escapement_room: f32,
    collection: f32,
    body_mass: f32,
    stayed: f32,
    brought_down: f32,
    stop: EngagementStop,
) -> HuntTakeBound {
    if !body_mass.is_finite() || body_mass <= 0.0 {
        return HuntTakeBound::Floor;
    }
    let affordable = whole_animals(take_ceiling.max(0.0), body_mass);
    // What the HERD could have spared. `<= affordable` (a band, or a raid whose bank has caught up
    // with the surplus) leaves the first arm reading `Floor` exactly as it did.
    let sparable = whole_animals(escapement_room.max(0.0), body_mass);
    // **The same [`animals_the_pack_seats`] the quantiser applies** — read through the one helper
    // rather than restated, so the reported bound and the paid take cannot disagree about how many
    // animals a load holds. A party that cannot carry a whole animal still takes one, so carry never
    // *binds* below one body — it produces waste instead.
    //
    // **A denial raid can never be carry-bound**, because the quantiser's carry arm is exactly what
    // [`EngagementStop::Never`] drops: the pack still decides what comes home, but it stops no kill,
    // so reporting `Carry` here would name a bound the take did not hit.
    let carryable = match stop {
        EngagementStop::WhenPackFull => animals_the_pack_seats(collection.max(0.0), body_mass),
        EngagementStop::Never => f32::INFINITY,
    };
    let brought_down = brought_down.max(0.0);
    if affordable <= carryable.min(brought_down) {
        // The ceiling bound the take — but WHOSE ceiling? The bank held back a whole animal the herd
        // could have spared, or it did not and the herd is genuinely the limit.
        if affordable < sparable {
            HuntTakeBound::Throughput
        } else {
            HuntTakeBound::Floor
        }
    } else if carryable <= brought_down {
        HuntTakeBound::Carry
    // **BOTH SIDES IN WHOLE ANIMALS.** `brought_down` is always whole (the kill arm floors it at
    // every rung); `stayed` is not — a party whose reach is a *fraction* of an animal stays a
    // fraction. Comparing the two raw made the strict inequality fire on the rounding remainder, so
    // a party that never brought a whole animal into contact was reported as having LOST A FIGHT it
    // never had: a lone hunter reaching 0.05 of a mammoth read `Fight` with attack 20 against
    // defense 12, and a pen — which has no fight stage at all ([`slaughter`]) — read `Fight` on
    // every turn its keepers handled a fractional animal. Flooring makes the arm say what it means:
    // brought down everything whole that stayed ⇒ **reach** was the limit.
    } else if brought_down < stayed.max(0.0).floor() {
        HuntTakeBound::Fight
    } else {
        HuntTakeBound::Engagement
    }
}

/// **The carry crew for a whole-animal (hunt) source** — the number of haulers a hunt needs to carry
/// home the *peak animal drop its ceiling allows* without waste, and the biomass-space mirror of the
/// client's compose-panel `_max_useful_workers`. This is `SourceYield.workers_needed`'s haul component
/// for every whole-animal source (wild hunt, pastoral herd, pen), and it is deliberately **not** the
/// lumpy [`AnimalTake::carried`] of any single turn.
///
/// # Why not the this-turn take
///
/// A slow breeder whose one-turn regrowth is lighter than one body (a Wild Aurochs, `r ≈ 0.09`,
/// body 80) drops **0** animals on a wait turn while the room above its floor rebuilds — so
/// inverting `carried` collapses `workers_needed` to `0` (and, for a managed herd, to the bare
/// herder count via the bare herder count the retired `intensification::source_crew_needed` blended
/// in). That contradicts the *same row's* `wasted_yield`, which correctly reports the waste an
/// understaffed crew leaves standing: the panel then says `workersNeeded: 1` beside a
/// 50%-`wastedYield` at 1 worker — *drop workers* and *add workers* on one row. Sizing the crew off
/// the **ceiling** instead makes the two agree, and makes the band panel's overstaff note equal the
/// compose panel's stepper cap.
///
/// # The peak drop
///
/// The most whole animals `ceiling` can drop is `floor(ceiling / body) + 1`: the whole animals the
/// room already covers, plus the one its partial body becomes on the turn regrowth tips it over (the
/// `+1` — the same `floor(ceiling/body)+1` the client counts). Carrying that peak needs
/// `ceil(peak_biomass / per_worker)` haulers:
///
/// ```text
/// peak_animals = floor(ceiling / body) + 1
/// peak_biomass = peak_animals × body
/// crew         = ceil(peak_biomass / per_worker)
/// ```
///
/// `ceiling` is the take's own bound — the stance's [`hunt_escapement_ceiling`], the number
/// [`quantise_animal_take`] divides — so the crew and the waste can never disagree about what the
/// source offered. **On a full herd that is the crew which would clear it to the floor in ONE turn,
/// which is a big number, and it is the honest one** (`docs/plan_harvest_floor.md` §7.6): it is what
/// makes *"this crew cannot draw the herd that low"* expressible instead of silently true. Do not
/// clamp it.
///
/// **`per_worker` is the crew's resolved carry tier and nothing else** — the pen's or the range's,
/// at the kit the crew was sent out with. The retired build dip used to multiply it, on the reasoning
/// that a crew gentling a herd hauls less than a hunting one; a build has its own hands now
/// (`docs/plan_standing_upkeep.md` §2.2), so the haulers are only ever haulers and the same rate
/// sizes the crew here and divides the client's `SourceForecast.max_useful_workers`.
///
/// Units are free — pass all three in biomass, or all three in provisions (the ratios
/// are scale-invariant, so the provisions-space call in [`forecast_source_yield`] and the biomass-space
/// calls in the labor arm agree). Naturally `>= 1` for any finite-positive `body`/`per_worker` (since
/// `peak_animals >= 1`); a degenerate `body`/`per_worker` (≤ 0 — unreachable, `FaunaConfig::validate`
/// pins `body_mass` positive and the per-worker levers are positive config) yields
/// [`NO_CREW_ON_THIS_ACTIVITY`].
///
/// # ⛔ [`NO_CARRY_BOUND`] IS A REAL ARGUMENT HERE, AND IT ANSWERS "NO HAULERS"
///
/// The non-finite guard is not only a degenerate-input shield: a caller that resolved `per_worker`
/// through [`herd_carry_rate`] hands an **infinity** at any rung where carry does not bind
/// (`husbandry.pen_is_a_larder` at `animal:pen`), and the honest crew for a haul that never happens
/// is none — which is exactly what dividing by an infinite carry rate says. That is what keeps the
/// haul term out of [`hunt_take_workers`]'s `max` at a larder pen, leaving the keepers' handling
/// crew to answer alone.
pub fn hunt_haul_workers(ceiling: f32, body: f32, per_worker: f32) -> u32 {
    if !body.is_finite() || body <= 0.0 || !per_worker.is_finite() || per_worker <= 0.0 {
        return NO_CREW_ON_THIS_ACTIVITY;
    }
    (ceiling.max(0.0) / per_worker)
        .ceil()
        .max(AT_LEAST_ONE_HUNTER) as u32
}

/// **A MEAT TARGET IN ANIMALS A TURN** - `target / body`, a RATE and not a whole-animal drop. Shared
/// by [`hunt_haul_workers`], [`hunt_engage_workers`] and [`hunt_fight_workers`] so the crew terms
/// are sized against one target.
///
/// # ⛔ A CREW IS SIZED ON THE RATE, NOT ON THE WHOLE ANIMAL THE ROOM TIPS OVER
///
/// This was `floor(target / body) + 1` - enough hands to put a WHOLE animal on the ground in one
/// turn. The take does not work that way: a sub-body reach carries between turns on the wound ledger
/// ([`crate::combat::DamageLedger`]), the retreat keeps the part body in closed form, and a source
/// that cannot spare a whole animal pauses and accumulates. So a target of a third of an animal a
/// turn takes a crew that averages a third of an animal a turn, and the whole-animal crew was three
/// times too big: eleven hunters on an aurochs herd whose regrowth is one animal every three turns
/// (`docs/plan_labor_at_scale.md`). [`project_realized_hunt`] and [`hunt_crew_take_curve`] already
/// read the take as a rate; this makes the crew terms read it the same way.
///
/// `body` is assumed finite-positive - every caller checks it first.
fn animals_a_turn(target: f32, body: f32) -> f32 {
    target.max(0.0) / body
}

/// **ONE HUNTER IS THE LEAST A LIVE SOURCE ASKS FOR** - a crew term never reads `0` for a source
/// that can be worked, however small its target (a source at its floor still wants a hand).
const AT_LEAST_ONE_HUNTER: f32 = 1.0;

/// **The ENGAGEMENT crew for a whole-animal (hunt) source** — how many hunters it takes to put the
/// ceiling's peak animal drop *on the ground* in one turn, the third unit in `workers_needed`'s
/// `max()` (`docs/plan_hunt_through_combat.md` §2).
///
/// ```text
/// crew = ceil(peak_animal_drop(ceiling, body) / (engage_rate × stay))
/// ```
///
/// # The retreat prices the CREW as well as the take
///
/// The divisor is what one hunter actually brings down in a turn — the animals they **reach**
/// (`engage_rate`) times the share of those that **stand** ([`stay_fraction`]) — and not the raw
/// reach. **A party that keeps one animal in four needs four times the hands to draw the same
/// stock down**, so the retreat belongs in every sizing of a hunting crew exactly as it already
/// belongs in the pricing of a hunting take ([`per_hunter_take_biomass`], which divides the same
/// three terms into a biomass rate).
///
/// It is the crew inverse of the closed-form per-hunter rate, *not* of [`animals_engaged`]: that
/// answers how many animals the party gets near, which is strictly more than it kills the moment a
/// species has any wariness at all. Sizing on the reach alone made the panel name a crew whose take
/// left the herd short — and, because the client's *clear it now* target divides the room by the
/// retreat-aware rate while the stepper cap divided by the raw one, name two different crews on the
/// same sheet.
///
/// **Pass the PARTY'S own stay, never the species' bare `1 − wariness`.** A kit moves the retreat
/// through [`crate::equipment_config::EquipmentStat::Dispersion`], so the crew and the take must be
/// resolved through the one [`stay_fraction`] seam or a sheet can size a crew at one dispersion
/// beside a take priced at another.
///
/// # Why it cannot be folded into the haul crew
///
/// The two terms scale on **different units** — hauling is per *biomass* (one hauler carries 40),
/// engaging is per *animal* (one hunter reaches 10 fowl or 0.05 mammoths) — so neither dominates
/// across the roster, exactly as the herder term does not. A Wild Fowl herd with ~470 head above its
/// floor is 61 biomass: **two** haulers clear it and dozens of hunters are needed to reach it, so
/// sizing the crew on carry alone told the player *"more hands would be idle"* about the very hands
/// the take was short of. The mammoth inverts it (one hunter reaches the peak drop; twenty are needed
/// to carry it home).
///
/// # There is no build term in the divisor, on this seam or its two siblings
///
/// The rung's `yield_fraction_while_building` used to sit between the reach and the stay here, in
/// [`animals_engaged`] and in [`hunt_haul_workers`] — one statement about a crew doing two jobs at
/// once. The player states the two crews separately now (`docs/plan_standing_upkeep.md` §2.2), so a
/// hunter is only ever a hunter and this function takes no rung.
///
/// # A source with no engagement stage reports no engagement crew
///
/// `0` for the **plant web**, whose `engage_rate` is [`f32::INFINITY`] — a plant is not stalked — so
/// the `max()` collapses to the haul term and that web does not regress. Same for a degenerate
/// `body`/rate.
///
/// **A PEN DOES REPORT ONE**, and it is the keepers rather than the hunters: its `engage_rate` is the
/// handling rate ([`herd_engage_rate`]) and its `stay` is [`NO_RETREAT_STAGE_STAY`], so this term
/// answers *"how many keepers to walk the room out"* — a real bound on the tend branch's take.
///
/// # `stay == 0` reports no crew, and that is the ANSWER rather than a fudge
///
/// At a stay of zero nothing the party reaches ever stands: the take is identically zero at *every*
/// party size, so the crew needed to achieve it is none. `0` is therefore the honest count, not a
/// sentinel — and emphatically not [`u32::MAX`], which would read as *"staff it harder"* about a
/// source no crew can take anything from.
///
/// Units on `ceiling`/`body` are free, exactly as they are for [`hunt_haul_workers`]: an animal count
/// is a ratio, so a provisions-space call and a biomass-space one give the same crew.
pub fn hunt_engage_workers(ceiling: f32, body: f32, engage_rate: f32, stay: f32) -> u32 {
    if !body.is_finite() || body <= 0.0 {
        return 0;
    }
    // What one hunter puts on the ground in a turn: reached × stayed. The `build_dip` factor that
    // used to sit between them retired with the shared crew — a build is staffed in its own right
    // now, so a hunter is only ever a hunter.
    let brought_down = engage_rate.max(0.0) * stay.clamp(0.0, 1.0);
    if !brought_down.is_finite() || brought_down <= 0.0 {
        // No engagement stage (a pen, a plant) or a quarry that never stands — neither of which is a
        // crew size. Either way this term has nothing to say and the `max()` keeps the others.
        return 0;
    }
    (animals_a_turn(ceiling, body) / brought_down)
        .ceil()
        .max(AT_LEAST_ONE_HUNTER) as u32
}

/// **HOW FAST ONE HUNTER'S WEAPON TAKES A QUARRY DOWN** - the fight stage as a crew term.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum FightRate {
    /// The quarry stages no fight (a pen slaughters), so the fight asks for no hands.
    NoFight,
    /// Bodies one hunter brings down a turn: the expected damage of one swing (it lands, and may be
    /// lucky) `x lethality / durability`, the damage that banks between turns on the wound ledger.
    /// Close combat's crowd cap is not in a per-hunter rate: it binds a crowd, and a crew term that
    /// grew a ceiling would stop being the linear rate its inversion needs.
    BodiesPerHunter(f32),
    /// The party's best hunter cannot wound the quarry: no headcount of it takes anything.
    CannotWound,
}

/// No engagement stage to crowd the fight — every swing fits ([`FightRate::of`]).
pub const UNCROWDED_BODIES: f32 = f32::INFINITY;

impl FightRate {
    /// The fight `party` stages against `quarry` (`None` = [`herd_fight_stage`]'s pen answer).
    ///
    /// `bodies_per_hunter` is the bodies one hunter puts on the ground to fight (`engage_rate ×
    /// stay`): close combat's crowd cap is a share of each hunter's swings
    /// ([`combat::close_combat_share`]) that holds at every crew size, so the rate stays linear and
    /// is still the rate the fight pays. [`UNCROWDED_BODIES`] where the caller has no engagement.
    pub fn of(
        party: &HuntingParty,
        quarry: Option<&QuarryFight>,
        bodies_per_hunter: f32,
    ) -> FightRate {
        let Some(quarry) = quarry else {
            return FightRate::NoFight;
        };
        let Some(crew) = party.crews.first() else {
            return FightRate::CannotWound;
        };
        let tuning = &party.tuning;
        // The fight is only on the animals still fought: a part-fenced herd presents `1 - fenced` of
        // what stays to the weapons, so a hunter's bodies per head reached are that much higher.
        if !crew_worth_planning(&crew.hunter, crew.dispersion, quarry, tuning) {
            return FightRate::CannotWound;
        }
        let unfenced = (WHOLE_HERD_FENCED - quarry.fenced).max(f32::EPSILON);
        let crowd = crate::combat::close_combat_share(
            &crew.hunter,
            &quarry.profile,
            bodies_per_hunter * unfenced,
            tuning,
        );
        let bodies_per_hunter = crate::combat::expected_damage_per_blow(
            &crew.hunter,
            crate::combat::NEUTRAL_LANDING,
            &quarry.profile,
            tuning,
        ) * crowd
            * tuning.lethality
            / quarry.profile.durability
            / unfenced;
        if bodies_per_hunter.is_finite() && bodies_per_hunter > NO_HANDS {
            FightRate::BodiesPerHunter(bodies_per_hunter)
        } else {
            FightRate::CannotWound
        }
    }
}

/// **THE HANDS THE FIGHT NEEDS TO BRING DOWN `target` OF MEAT A TURN** - `ceil(animals a turn /
/// bodies per hunter)`. `Some(0)` where the quarry stages no fight, `None` where the party cannot
/// wound it.
pub fn hunt_fight_workers(target: f32, body: f32, fight: FightRate) -> Option<u32> {
    match fight {
        FightRate::NoFight => Some(0),
        FightRate::CannotWound => None,
        FightRate::BodiesPerHunter(rate) => Some(
            (animals_a_turn(target, body) / rate)
                .ceil()
                .max(AT_LEAST_ONE_HUNTER) as u32,
        ),
    }
}

/// **A STAFFING PLAN, NOT THIS TURN'S NEED** — the carriers in this crew cover the turns the herd is
/// beyond `band_work_range`; a camp kill hauls nothing and has no carry cap, but a herd near camp
/// today may be far tomorrow, so [`hunt_haul_workers`], [`hunt_take_workers`],
/// [`hunt_useful_take_hands`] and `huntUsefulWorkers` deliberately keep the haul term.
///
/// **THE take-side crew for a whole-animal (hunt) source** — `max(`[`hunt_haul_workers`]`,
/// `[`hunt_engage_workers`]`)`, and the single seam every `workers_needed` on the animal web sizes
/// its take half with (the assign-time seed in [`forecast_source_yield`] and the resolved Hunt arm of
/// `advance_labor_allocation`), so the two cannot answer differently.
///
/// **Two jobs, one crew, two units** — bring the animals down, then carry them home. It is the
/// take-side half only. The herders who mind a managed herd whether or not it is killed from this
/// turn are their own activity with their own count ([`herd_upkeep_workers_needed`]) — the retired
/// `intensification::source_crew_needed` used to blend the two as `max(standing, take)`. Within
/// this crew it is still `max()`, never `+`: one crew covering its busiest job.
///
/// `stay` is the party's own retreat term ([`HuntingParty::stay_fraction`]) — see
/// [`hunt_engage_workers`] for why a crew is sized on what stands rather than on what is reached.
pub fn hunt_take_workers(
    ceiling: f32,
    body: f32,
    per_worker: f32,
    engage_rate: f32,
    stay: f32,
    fight: FightRate,
) -> u32 {
    hunt_haul_workers(ceiling, body, per_worker)
        .max(hunt_engage_workers(ceiling, body, engage_rate, stay))
        .max(hunt_fight_workers(ceiling, body, fight).unwrap_or(NO_CREW_ON_THIS_ACTIVITY))
}

/// **THE ROW'S OWN ROOM ON THE MEAT SIDE AT `floor`** — the pen's take room on a penned herd, the
/// range's escapement room on a wild one: exactly what each arm of the take sizes its crew on.
pub fn hunt_crew_room(herd: &Herd, fauna: &FaunaConfig, floor: f32) -> f32 {
    let room = if herd.is_corralled() {
        herd_take_room(herd, floor, fauna)
    } else {
        hunt_escapement_ceiling(floor, herd.biomass, herd_capacity(herd, fauna))
    };
    room * herd.meat_take_fraction()
}

/// ⛔ **THE TAKE HANDS THAT WOULD TAKE SOMETHING WITH THE KIT ON THIS HERD** — the crew that brings
/// the row's room down and carries it home at one fully equipped hunter's rates
/// (`docs/plan_site_crews.md` §2.3): [`hunt_take_workers`]' carry and reach, and the **fight** — a
/// hunter's spear brings down `landing_chance × blow_damage × lethality ÷ durability` bodies a
/// turn, and a crew that cannot fell the peak drop does not reach the room however much it can
/// carry. A party that cannot wound the quarry at all takes nothing, so claims nothing.
pub fn hunt_useful_take_hands(
    herd: &Herd,
    fauna: &FaunaConfig,
    floor: f32,
    equipped_haul: f32,
    equipped_party: &HuntingParty,
) -> f32 {
    let room = hunt_crew_room(herd, fauna, floor);
    let fight = FightRate::of(
        equipped_party,
        herd_fight_stage(herd, fauna).as_ref(),
        herd_engage_rate(herd, fauna, equipped_party.drives_known)
            * equipped_party.stay_fraction(herd_wariness(herd, fauna)),
    );
    let carry_and_reach = hunt_take_workers(
        room,
        herd.body_mass,
        herd_carry_rate(herd, fauna, equipped_haul),
        herd_engage_rate(herd, fauna, equipped_party.drives_known),
        equipped_party.stay_fraction(herd_wariness(herd, fauna)),
        FightRate::NoFight,
    );
    match hunt_fight_workers(room, herd.body_mass, fight) {
        Some(fight_hands) => carry_and_reach.max(fight_hands) as f32,
        None => crate::equipment_config::NO_CLAIMING_HANDS,
    }
}

// **RETIRED: `hunt_crew_for_take`, `hunt_crew_needed` and their private `hunt_crew_terms`** - the
// closed-form crew (haul, reach and fight inverted against a target rate). It named a crew the
// curve's plateau did not wherever the curve kept rising from reach alone, so the staffing, the
// row's `workersNeeded` and the wire's `huntUsefulWorkers` could each state a different crew for one
// row. The crew curve ([`CrewCurve`], over [`hunt_crew_take_curve_with`]) is the one authority now:
// every reader sizes the hands off its rows, and a bare hand that only beats game toward the armed
// ones' blows is a row of it like any other.

/// **RETIRED: `hunt_provisions(biomass, &FaunaConfig, mult)`** — the single global biomass→provisions
/// conversion, `take × hunt.provisions_per_biomass × output_multiplier`.
///
/// It routed *one* product off a *global* rate, so it could not express a species whose take is not
/// food (a wolf) nor pay a second product at all. Replaced by
/// [`FaunaConfig::hunt_yield_for`]`(&herd.species)`[`.apply(take, mult)`](HuntYield::apply), which
/// yields **both** components in one call — you cannot convert the meat and forget the pelt.
///
/// It stays a doc gravestone rather than a deprecated shim because the species is *always* in scope
/// at every former call site: keeping a global-rate escape hatch is exactly how a wolf would start
/// paying venison on the one path that missed the sweep.
///
/// The properties it carried are unchanged and now live on [`HuntYield::apply`]: shared by
/// `systems::hunt_take` (which quantises the result onto the larder's `Scalar` grid) and the
/// pre-commit forecast so the two can't drift, and FOOD income stays fully fractional — a few hunters
/// may yield `< 1` provision per turn.
///
/// The single **per-species** conversion for a hunt take. Sugar over
/// `fauna.hunt_yield_for(&herd.species).apply(..)` for the many sites that hold a `&Herd`.
pub fn herd_hunt_yield(herd: &Herd, fauna: &FaunaConfig) -> HuntYield {
    fauna.hunt_yield_for(&herd.species)
}

/// **The quarry a live herd presents to a fight** — the species' body from
/// [`FaunaConfig::quarry_fight_for`] carrying **this herd's** accumulated [`Herd::wounds`].
///
/// **HOW MUCH OF THIS HERD A CREW CAN REACH AND HANDLE IN A TURN** — the engagement bound, at the
/// rung the herd actually stands on.
///
/// # ⛔ EVERY RUNG HAS ONE, INCLUDING THE PEN
///
/// A penned herd used to pass `f32::INFINITY` here, on the reading that a fenced animal is not
/// stalked. **An infinite bound is not "no stalking", it is no bound** — and it is what let the pen's
/// take escape every check the wild path applies. A keeper genuinely handles far more animals per
/// turn than a hunter, because they are standing still rather than running away; that is a
/// **multiplier** (`husbandry.pen_engage_gain`), not the absence of a number.
///
/// **It GROWS with the build** ([`handling_at`]): a halter's gain is paid in proportion to the share
/// of the Tame banked, and a fence's in proportion to the share of the pen banked - the same way a
/// tended patch pays in proportion to the Cultivate. Untouched is the wild reach and finished is the
/// rung's, exactly. Only *handling* grows: the pen's `K`, hay, fixed movement and unbounded carry
/// still wait for the fence to close.
pub fn herd_engage_rate(herd: &Herd, fauna: &FaunaConfig, drives_known: bool) -> f32 {
    let wild = fauna.engage_rate_for(&herd.species);
    // **A DRIVE (#799, the `drives` roaming skill)** — the wild arm's reach grows with the herd
    // when the hunting faction has learned to drive: `1 + drive_engage_gain × min(head_count /
    // drive_full_head_count, 1)`. It is the wild arm alone because a pen and a halter already have
    // their own reach gains and nobody drives a fenced animal. The identity (`× 1`) when the skill
    // is not known, so every faction without it reads the species' own rate.
    let range = wild
        * crate::roaming_skills::drive_engage_multiplier(
            drives_known,
            herd_head_count(herd.biomass, herd.body_mass),
            fauna.hunt.drive_engage_gain,
            fauna.hunt.drive_full_head_count,
        );
    // **A HALTER BUYS REACH TOO** (`husbandry.pastoral_engage_gain`), through the per-species seam
    // ([`FaunaConfig::pastoral_engage_gain_for`]): reach binds the heavy-bodied half of the roster
    // and is inert on the small-bodied half, so a single global number could not describe both.
    let pastoral = wild * fauna.pastoral_engage_gain_for(&herd.species);
    // **A FENCE BUYS MORE** ([`FaunaConfig::pen_engage_gain_for`]) - this animal's own handling gain.
    // One keeper handles far more chickens in a day than cattle.
    let pen = wild * fauna.pen_engage_gain_for(&herd.species);
    handling_at(herd, range, pastoral, pen)
}

/// **A HERD'S HANDLING TERM AT THE POINT OF ITS BUILD** - the one seam the reach, the retreat and the
/// fight's softness all read, so a half-built rung pays in proportion to the work banked, as
/// cultivation does.
///
/// ```text
/// wild herd, Tame t built      wild    + t * (pastoral - wild)
/// tamed herd, pen f built      pastoral + f * (pen - pastoral)
/// penned herd                  pen
/// ```
///
/// `t` and `f` are [`RungStanding::built`] - the share of the raising rung's job banked, which for the
/// pen is read **past** its `on_completion` mode: the fence's payouts (`K`, hay, fixed movement, an
/// unbounded carry) wait for it to close, but the animals the keepers are already handling are
/// handled better as it goes up. Untouched is the wild value and finished is the rung's value,
/// both exactly.
fn handling_at(herd: &Herd, wild: f32, pastoral: f32, pen: f32) -> f32 {
    let built = herd.standing().built;
    if herd.is_corralled() {
        pen
    } else if herd.is_domesticated() {
        lerp_handling(pastoral, pen, built)
    } else {
        lerp_handling(wild, pastoral, built)
    }
}

/// `from + t * (to - from)`, with both ends exact: nothing built is `from` and all built is `to`.
/// The ends are branches rather than arithmetic because a term can be infinite (the plant web's
/// engagement sentinel), and `0 * (inf - inf)` is a NaN.
fn lerp_handling(from: f32, to: f32, built: f32) -> f32 {
    if built <= NO_RUNG_BUILT {
        from
    } else if built >= WHOLE_RUNG_JOB_BUILT {
        to
    } else {
        from + built * (to - from)
    }
}

/// The whole of a rung's job is built.
const WHOLE_RUNG_JOB_BUILT: f32 = 1.0;

/// **THE SHARE OF A HERD THAT IS FENCED FOR HANDLING** - what the pen build has banked, `0` before a
/// fence is begun and for every herd that is not tamed. The penned share of what stays is slaughtered
/// ([`resolve_hunt_fight`]); the rest is still fought. A closed pen is `1` here but never reaches the
/// fight ([`herd_fight_stage`] answers `None`).
pub fn herd_fenced_share(herd: &Herd) -> f32 {
    if herd.is_corralled() {
        WHOLE_HERD_FENCED
    } else if herd.is_domesticated() {
        herd.standing().built
    } else {
        NOTHING_FENCED
    }
}

/// The whole herd is behind the fence.
const WHOLE_HERD_FENCED: f32 = 1.0;

/// **HOW READILY THIS HERD BREAKS OFF AT CONTACT, at the rung it actually stands on** — the retreat
/// stage's term, and the wariness twin of [`herd_engage_rate`].
///
/// # ⛔ EVERY RUNG RUNS THE RETREAT; THE RUNG ONLY SAYS HOW MUCH OF IT
///
/// A pen used to run no retreat at all ([`NO_RETREAT_STAGE_STAY`] and a `fight: None` forecast), so
/// the ladder was a **mode switch** rather than a tuning: taming and penning bought nothing at the
/// kill, and a fenced animal was collected by a formula the range never used. Management buys a
/// *fraction* of the species' own `wariness` instead — `husbandry.pastoral_wariness` on a halter,
/// `husbandry.pen_wariness` behind a fence, both `(0, 1]` and monotone — so a jumpy gazelle and a
/// placid mammoth stay different animals at rung 3.
///
/// **The FIGHT is on this ladder now, and it is not on THIS dial.** Rung 2 scales the quarry's
/// `defense`/`durability` ([`herd_resistance`]) and rung 3 deletes the fight outright
/// ([`herd_fight_stage`]) — both separate from the retreat, which is what this function answers.
/// Keeping them apart is what lets a haltered animal be *calmer* and *softer* by different amounts.
///
/// **It GROWS with the build**, exactly as [`herd_engage_rate`] does ([`handling_at`]).
///
/// # It is the same shape as [`herd_engage_rate`], and that used to be an asymmetry
///
/// That seam had **no pastoral arm** — *"a halter calms an animal; it does not catch it"* — and the
/// measurement that followed showed the rung it left empty: taming raised the breeding rate on a web
/// where no source is bound by its stock, so rung 2 bought nothing that bound. `pastoral_engage_gain`
/// closes it, and the two seams now step at both rungs in step.
pub fn herd_wariness(herd: &Herd, fauna: &FaunaConfig) -> f32 {
    let wild = fauna.wariness_for(&herd.species);
    handling_at(
        herd,
        wild,
        wild * fauna.husbandry.pastoral_wariness,
        wild * fauna.husbandry.pen_wariness,
    )
}

/// **THE seam between the herd's damage ledger and the fight**, and the sugar every path holding a
/// `&Herd` must use: `quarry_fight_for` alone hands back an *un-hunted* animal, so a take path that
/// skipped this would silently restart the mammoth's wounds every turn — the stateless behaviour the
/// accumulator exists to replace, failing quietly rather than loudly.
///
/// **It is the quarry AT ITS RUNG in one other respect: `wariness`.** The species table's row is the
/// wild animal's, and the retreat is the one combat term husbandry tunes ([`herd_wariness`]) — so
/// the `CombatStats` handed on carries the rung-scaled value while `defense`, `durability` and
/// `attack` stay the species' own. Folding it here rather than at each reader is what keeps
/// [`forecast_production_and_take_at`], which holds a `SourceYieldForecast` and no herd, retreating
/// exactly the animals [`resolve_hunt_engagement`] retreats.
pub fn herd_quarry_fight(herd: &Herd, fauna: &FaunaConfig) -> QuarryFight {
    let species = fauna.quarry_fight_for(&herd.species);
    let resistance = herd_resistance(herd, fauna);
    QuarryFight {
        profile: CombatStats {
            wariness: herd_wariness(herd, fauna),
            // **The fight IS on the ladder now, at rung 2** — see [`herd_resistance`]. Both terms
            // move together because they are the two halves of one gate: `defense` decides whether a
            // strike lands at all and `durability` how many landed strikes a body absorbs, and
            // scaling one without the other would make "easier to bring down" mean two things.
            defense: species.profile.defense * resistance,
            durability: species.profile.durability * resistance,
            ..species.profile
        },
        // A closed pen is slaughtered by the kill arm (`herd_fight_stage` answers `None`); the
        // quarry a forecast holds for it keeps the fight's own terms, which is what its retreat
        // reads. Only a fence going up splits the herd.
        fenced: if herd.is_corralled() {
            NOTHING_FENCED
        } else {
            herd_fenced_share(herd)
        },
        ..species
    }
    .with_wounds(herd.wounds)
}

/// **WHAT THIS HERD'S `defense` AND `durability` ARE MULTIPLIED BY, at the rung it stands on** —
/// `husbandry.pastoral_resistance` on a halter, the identity everywhere else.
///
/// # ⛔ PASTORAL ONLY, AND THE PEN'S ABSENCE HERE IS STRUCTURAL
///
/// `animal:pen` has **no fight stage at all** ([`herd_fight_stage`]), so there is nothing at rung 3
/// for a resistance multiplier to scale: a penned animal is slaughtered, and a slaughter has no
/// attack-vs-defense in it. Giving the pen an arm here would be a dial that could never be read,
/// which is worse than an absent one because it would look tunable.
///
/// It is the third thing taming buys, beside `pastoral_gain` (the breeding rate) and
/// `pastoral_wariness` (the retreat) — and unlike those two it moves a term that actually **bounds**
/// the take on the shipped roster.
pub fn herd_resistance(herd: &Herd, fauna: &FaunaConfig) -> f32 {
    // **This animal's own, or the global** ([`FaunaConfig::pastoral_resistance_for`]) — the arm that
    // reaches the *fight-bound* half of the roster, where reach is inert. A half-tamed herd is that
    // far from the identity; a herd with a fence going up keeps the halter's softness for the
    // animals that are still fought, and a closed pen has no fight to soften.
    let pastoral = fauna.pastoral_resistance_for(&herd.species);
    if herd.is_corralled() {
        NO_RESISTANCE_CHANGE
    } else if herd.is_domesticated() {
        pastoral
    } else {
        lerp_handling(NO_RESISTANCE_CHANGE, pastoral, herd.standing().built)
    }
}

/// **WHAT THIS CREW CAN COLLECT FROM THIS SOURCE IN A TURN, IN BIOMASS** — `workers × per_worker`
/// on every drawn-down source, and [`NO_CARRY_BOUND`] at a pen once
/// `husbandry.pen_is_a_larder` is on.
///
/// # ⛔ THE PEN'S ARM IS AN INFINITY, AND THAT IS THE WHOLE MECHANISM
///
/// Every place carry can bind a take reads this one term — the quantiser's pack seat, the smooth
/// projection's `min`, and [`hunt_take_bound`]'s `carryable` — so making it infinite removes the
/// bound *and* the waste in one statement instead of three edits that could fall out of step.
/// `carried = killed_biomass.min(collection)` becomes an identity, which is exactly *"the meat does
/// not rot, it is still standing in the pen"*.
///
/// **A crew of nobody collects nothing**, larder or not: `0 × ∞` is `NaN`, and a source that nobody
/// is working must answer `0`. That guard is why this is a function rather than a multiplication at
/// each site.
///
/// The **wild** and **pastoral** rungs are untouched at any setting — see
/// [`crate::fauna_config::HusbandryConfig::pen_is_a_larder`].
pub fn herd_collection(
    herd: &Herd,
    fauna: &FaunaConfig,
    workers: f32,
    per_worker_biomass_capacity: f32,
) -> f32 {
    if workers <= NO_HANDS {
        return NOTHING_COLLECTED;
    }
    if herd.is_corralled() && fauna.husbandry.pen_is_a_larder {
        return NO_CARRY_BOUND;
    }
    workers * per_worker_biomass_capacity
}

/// **THE CARRY RATE A KILL IS BOUNDED BY — NONE FOR A CAMP KILL.** Within `band_work_range` the
/// beast is killed in camp and nothing is hauled, so the pack bounds nothing and "the kill is the
/// kill": only the fight and what the herd can spare decide it, and the sled tier moves neither
/// count nor yield. A posted kill is carried home, so it keeps the sled's `carry`
/// (`animals_the_pack_seats`). Decided per kill, every turn, from where the herd stands.
///
/// **It is the KILL's carry, not the staffing plan's:** `workers_needed`, `hunt_haul_workers` and
/// `huntUsefulWorkers` read the sled rate directly and keep their carriers, because a herd near
/// camp today may be beyond reach tomorrow.
pub fn kill_carry_rate(camp_kill: bool, per_worker_biomass_capacity: f32) -> f32 {
    if camp_kill {
        NO_CARRY_BOUND
    } else {
        per_worker_biomass_capacity
    }
}

/// **WHAT ONE WORKER CARRIES AT THE RUNG THIS HERD STANDS ON** — [`herd_collection`] asked at
/// [`ONE_WORKER`], so it is `per_worker_biomass_capacity` on every drawn-down source and
/// [`NO_CARRY_BOUND`] at a pen once `husbandry.pen_is_a_larder` is on.
///
/// # ⛔ IT IS THE CREW-SIZING SEAM, AND A BARE `is_corralled()` HERE IS THE BUG IT EXISTS TO CLOSE
///
/// A *rate* rather than a *collection* is what a crew inversion needs — [`hunt_take_workers`] and
/// [`hunt_haul_workers`] divide a peak drop by what one hauler moves — and resolving that rate by
/// hand was how the crew count and the take fell out of step twice: [`hunt_crew_take_curve`]
/// composed its own carry bound from `is_corralled()` and published a plateau on a ceiling the take
/// does not apply, and `workers_needed` went on inverting the sled at a pen where the sled bounds
/// nothing (51 haulers beside a 5-keeper plateau on the shipped penned aurochs).
///
/// **The test is whether carry actually binds, which only [`herd_collection`] answers** — the flag,
/// the rung and the `workers == 0` guard all live there, so this is that one term expressed as a
/// rate rather than a second reading of the same facts.
pub fn herd_carry_rate(herd: &Herd, fauna: &FaunaConfig, per_worker_biomass_capacity: f32) -> f32 {
    herd_collection(herd, fauna, ONE_WORKER, per_worker_biomass_capacity)
}

/// **CARRY DOES NOT BIND THIS SOURCE** — the same statement `engage_rate: f32::INFINITY` makes about
/// the plant web's engagement stage, one column over. Named rather than a bare infinity because *"no
/// bound"* and *"an enormous bound"* are different claims and only one of them is true here.
pub const NO_CARRY_BOUND: f32 = f32::INFINITY;

/// A source nobody is working collects nothing — the `workers == 0` answer, which must not be
/// `0 × ∞`.
const NOTHING_COLLECTED: f32 = 0.0;

/// **ONE WORKER, ASKED ONLY WHETHER THE BOUND EXISTS** — [`herd_collection`]'s `workers == 0` guard
/// means the question *"is this source carry-bound at all"* has to be put at a non-empty crew, and
/// the answer does not depend on which one.
const ONE_WORKER: f32 = 1.0;

/// **A RUNG THAT CHANGES NOTHING ABOUT HOW HARD AN ANIMAL IS TO BRING DOWN** — the identity, and
/// [`herd_resistance`]'s answer on the range and behind a fence. Named rather than a bare `1.0` so
/// *"this rung buys no resistance"* reads as a statement.
const NO_RESISTANCE_CHANGE: f32 = 1.0;

/// **THE KILL ARM'S QUARRY, AT THE RUNG THE HERD STANDS ON — `None` AT A PEN.**
///
/// > *"No fight in a pen, you slaughter it."*
///
/// [`SourceYieldForecast::fight`] has said `None` means *"a pen (a penned animal is slaughtered, not
/// stalked)"* since the field was written, and [`resolve_hunt_fight`]'s own doc says a pen is *"not
/// stalked, not fought, not wary and not dangerous"* — but the take path fought it anyway, because
/// the pen's exemption was expressed as an **infinite engagement bound** and §4.10 ② correctly
/// retired that. Retiring the infinity retired the exemption with it. This is the exemption put back
/// **at the stage it was always about**: the fight, and only the fight.
///
/// # ⛔ WHAT STAYS: THE ENGAGEMENT AND THE ROOM
///
/// A pen keeps its engagement bound ([`herd_engage_rate`], the keepers' handling rate — how many
/// animals a crew can walk out and butcher in a turn) and its escapement clamp ([`herd_take_room`]),
/// and its take is still quantised to whole animals. You still slaughter whole animals, you can
/// still only slaughter as many as the crew can handle, and you can still only slaughter what the
/// herd can spare. **Do not read this as the infinite bound coming back.**
///
/// # It is the OWNER's take, not a raider's
///
/// `systems::expedition_take_biomass` is untouched: a detached party raiding somebody else's pen is
/// not the pen's keeper, and the animals do not stand still for it. That path resolves its own
/// quarry from scalars and never asks this seam.
pub fn herd_fight_stage(herd: &Herd, fauna: &FaunaConfig) -> Option<QuarryFight> {
    (!herd.is_corralled()).then(|| herd_quarry_fight(herd, fauna))
}

/// **THE QUARRY THE KILL ARM BANKS ON, AT EVERY RUNG** - [`herd_quarry_fight`] with the fenced share
/// of the herd's own rung ([`herd_fenced_share`]): none on the range, `f` of a part-built fence, all
/// of a closed pen.
///
/// [`herd_fight_stage`] answers *"is anything fought"* - the hands, the casualties, the wear - and
/// is `None` at a closed pen. This answers *"what does the take bank on"*, and a pen banks too: the
/// slaughtered share goes onto the herd's wound ledger as whole bodies and a remainder
/// ([`resolve_hunt_fight`]), so a keeper crew handling `0.7` of an animal a turn slaughters one about
/// every other turn instead of none ever. **One seam for the live take, the crew curve, the seeded
/// row and every projection.**
pub fn herd_kill_stage(herd: &Herd, fauna: &FaunaConfig) -> QuarryFight {
    QuarryFight {
        fenced: herd_fenced_share(herd),
        ..herd_quarry_fight(herd, fauna)
    }
}

/// **THE KILL ARM — a FIGHT where there is one, a SLAUGHTER where there is not.** The one dispatch
/// every take path on the animal web runs, so the pen's exemption cannot be present on one path and
/// missing on another (which is exactly how it went missing the first time).
///
/// `quarry: None` is [`herd_fight_stage`]'s pen answer.
pub fn resolve_hunt_kill(
    stayed: f32,
    hunters: f32,
    party: &HuntingParty,
    quarry: Option<&QuarryFight>,
    // Carried so a slaughter hands the herd's own damage ledger straight back rather than clearing
    // it: an animal wounded on the range and *then* penned keeps its wounds, it is simply no longer
    // fought over them.
    wounds: DamageLedger,
    draw: HuntDraw,
) -> HuntFight {
    match quarry {
        Some(quarry) => resolve_hunt_fight(stayed, hunters, party, quarry, draw),
        None => slaughter(stayed, wounds),
    }
}

/// **EVERYTHING THAT STAYED GOES DOWN** — the pen's kill arm, and the whole of what "no fight" means.
///
/// No attack-vs-defense gate, no durability grind, no wound ledger movement, no casualties, and no
/// strike charges: nobody swings a weapon at a penned animal, so nothing wears out and nobody is
/// hurt. `fought` is `false` for the same reason the one-sided arm reports it.
///
/// **Still whole animals** — you slaughter a body, not a fraction of one — so `brought_down` is
/// floored exactly as the fight's own kill arm floors it, and `expected_brought_down` carries the
/// unfloored rate beside it for the crew curve, which wants a rate rather than next turn's bodies.
///
/// # ⛔ THE FLOOR IS [`whole_units`], NOT A BARE `.floor()`
///
/// A bare floor was this file's one whole-animal rounding without [`ANIMAL_COUNT_EPSILON`] on it.
/// Everywhere else — [`whole_animals`], [`animals_affordable`], and the fight arm through
/// `combat::strike_blow`'s own epsilon — a count a last mantissa bit under an integer still counts
/// as that integer, because `stayed` is a product of separately-rounded rates and `2.9999998` is
/// how three animals arrive. **At a pen this floor is the ENTIRE take**: no fight re-rounds it, so
/// the slop that the range arm absorbs would come out as a whole body the keepers never got.
fn slaughter(stayed: f32, wounds: DamageLedger) -> HuntFight {
    let offered = if stayed.is_finite() {
        stayed.max(0.0)
    } else {
        stayed
    };
    HuntFight {
        brought_down: if offered.is_finite() {
            whole_units(offered)
        } else {
            offered
        },
        expected_brought_down: offered,
        casualties: FightCasualties::default(),
        fought: false,
        wounds,
        strike_charges: Vec::new(),
    }
}

/// **The take's first three stages, resolved together** — engagement, retreat, fight — and the ONE
/// definition of them.
///
/// [`crate::systems::hunt_take`] is this plus the quantiser and the herd mutation; the crew-take
/// query's curve is this and nothing else. They call the same function because a curve that answers
/// a *different* three stages from the ones the turn runs is precisely the defect the curve exists
/// to close: the client used to compose `animals_that_stay(animals_engaged(..))` itself, which is
/// stages one and two with **the fight missing**, and quoted a Wild Aurochs party 2.3× what the sim
/// pays.
///
/// # The order is load-bearing, and so is where the room clamp sits
///
/// ```text
/// ceiling = herd_take_room(floor)                                   // the escapement room
/// engaged = animals_engaged(workers).min(animals_affordable(ceiling))
/// stayed  = party.stayers(engaged, wariness)                        // the retreat
/// fight   = resolve_hunt_fight(stayed, workers, party, quarry)      // damage over durability
/// ```
///
/// **The room clamps the engagement, not the outcome.** Restraint is free
/// (`docs/plan_hunt_through_combat.md` §1): the floor bounds what the party *goes after*, and since
/// the retreat keeps a fraction of whatever it is handed, clamping afterwards would retreat a bigger
/// party than the take does and over-quote every turn the room binds. That is why a curve answered
/// at one floor cannot be reused at another.
///
/// # It does not touch the herd
///
/// The wound ledger arrives on [`HuntFight::wounds`] and the caller decides whether to store it —
/// which is what lets a query resolve exactly the fight the turn will and simply drop it, the same
/// contract [`resolve_hunt_fight`] already keeps.
pub fn resolve_hunt_engagement(
    herd: &Herd,
    fauna: &FaunaConfig,
    party: &HuntingParty,
    workers: f32,
    floor: f32,
    // **Live or forecast** — a live take draws both stochastic stages from its per-event seed; a
    // curve reads their quantiles. See [`HuntDraw`].
    draw: HuntDraw,
    // **Bodies, or a rate?** — see [`EngagementQuantum`]. Orthogonal to `draw`: *whether to roll* and
    // *what unit the answer is in* are different questions, and the curve is the one caller that
    // wants a rate.
    quantum: EngagementQuantum,
) -> HuntEngagement {
    // **THE STANDING SPLIT, APPLIED WHERE THE TAKE IS BOUND** (`docs/plan_pen_standing_yield.md`
    // §1): a herd committed `f` to milk offers only `1 − f` of its room to the knife. It is scaled
    // **here**, on the ceiling the engagement is clamped by, rather than off the resulting take —
    // so at `f = 1` the party engages nothing, brings nothing down, wastes nothing and the herd is
    // not drawn at all, instead of a full slaughter being un-killed afterwards. `f = 0` is the
    // identity, which is what keeps every existing herd byte-identical.
    //
    // **⛔ It is NOT scaled inside [`herd_take_room`]**, which is also the *build* gate
    // (`systems::labor`'s `herd_is_workable`): a fully-committed dairy herd is still a legal thing
    // to gentle or to fence, and a scaled room there would make it unbuildable.
    let EngagementReach {
        ceiling,
        reach,
        engaged,
    } = engagement_reach(herd, fauna, workers, floor, quantum, party.drives_known);
    let contact = Contact { reach, engaged };
    // **BOTH TERMS ARE READ AT THE HERD'S OWN RUNG**, through the two seams that step at the fence
    // ([`herd_engage_rate`], [`herd_wariness`]) rather than off the species table. Both are
    // identities on a wild herd, so nothing on the range moved; what changed is that a *penned* herd
    // now comes through this function at all — the take runs its three stages at every rung, and the
    // rung tunes the reach and the retreat only.
    let wariness = herd_wariness(herd, fauna);
    let stayed = match quantum {
        EngagementQuantum::WholeAnimals => party.stayers(contact, wariness, draw),
        EngagementQuantum::Rate => party.stayers_at_rate(contact, wariness, draw),
    };
    // **The kill arm, at this herd's rung** — a fight on the range and on a halter, a SLAUGHTER
    // behind a fence ([`herd_fight_stage`]). The two stages above are unchanged at every rung: a pen
    // is still bounded by the keepers' handling rate and by the room above the floor.
    let fight = resolve_hunt_kill(
        stayed,
        workers,
        party,
        Some(&herd_kill_stage(herd, fauna)),
        herd.wounds,
        draw,
    );
    HuntEngagement {
        ceiling,
        engaged,
        stayed,
        fight,
    }
}

/// **The engagement stage alone** — the room above the floor and how much of it the party reaches,
/// before the retreat or the fight. [`resolve_hunt_engagement`]'s first stage, split out so the crew
/// curve can average the retreat and the fight over their outcomes on the very engagement the take
/// resolves, rather than a second spelling of it.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct EngagementReach {
    /// The escapement room at the caller's floor, in **biomass**, on the meat side of the standing
    /// split.
    pub ceiling: f32,
    /// What the party would reach with no room bound ([`animals_engaged`]) - the denominator the
    /// retreat splits `engaged` between the crews with ([`Contact`]).
    pub reach: f32,
    /// Animals brought into contact — the reach, clamped by what the herd can spare.
    pub engaged: f32,
}

/// [`EngagementReach`] for `workers` on `herd` at `floor`, in the unit `quantum` names.
///
/// **THE STANDING SPLIT, APPLIED WHERE THE TAKE IS BOUND** (`docs/plan_pen_standing_yield.md` §1): a
/// herd committed `f` to milk offers only `1 − f` of its room to the knife. It is scaled **here**, on
/// the ceiling the engagement is clamped by, rather than off the resulting take — so at `f = 1` the
/// party engages nothing, brings nothing down, wastes nothing and the herd is not drawn at all.
/// **⛔ It is NOT scaled inside [`herd_take_room`]**, which is also the *build* gate
/// (`systems::labor`'s `herd_is_workable`): a fully-committed dairy herd is still a legal thing to
/// gentle or to fence, and a scaled room there would make it unbuildable.
pub fn engagement_reach(
    herd: &Herd,
    fauna: &FaunaConfig,
    workers: f32,
    floor: f32,
    quantum: EngagementQuantum,
    drives_known: bool,
) -> EngagementReach {
    let ceiling = herd_take_room(herd, floor, fauna) * herd.meat_take_fraction();
    let reach = animals_engaged(workers, herd_engage_rate(herd, fauna, drives_known));
    let engaged = match quantum {
        EngagementQuantum::WholeAnimals => reach.min(animals_affordable(ceiling, herd.body_mass)),
        EngagementQuantum::Rate => reach.min(animals_sparable(ceiling, herd.body_mass)),
    };
    EngagementReach {
        ceiling,
        reach,
        engaged,
    }
}

/// What [`resolve_hunt_engagement`] worked out — every intermediate the take reports on, so a caller
/// reads them rather than recomputing any one of them.
#[derive(Debug, Clone, PartialEq)]
pub struct HuntEngagement {
    /// The escapement room at the caller's floor, in **biomass** ([`herd_take_room`]).
    pub ceiling: f32,
    /// Animals the party brought into contact — the reach, already clamped by what the herd can
    /// spare.
    pub engaged: f32,
    /// Of those, how many stayed to be fought.
    pub stayed: f32,
    /// The fight. [`HuntFight::brought_down`] is **whole animals on the ground this turn** and is
    /// the third arm [`quantise_animal_take`] `min`s — the term a pre-commit reading cannot derive
    /// and must be told. A readout answering *"per turn"* wants
    /// [`HuntFight::expected_brought_down`] instead, which is the same fight without the
    /// whole-animal quantiser.
    pub fight: HuntFight,
}

/// **One crew size's whole-crew take**, in animals a turn, with the fight already resolved — one row
/// of [`hunt_crew_take_curve`].
///
/// It is [`HuntFight::expected_brought_down`] and never [`HuntFight::brought_down`]: the rows are a
/// **rate**, not the bodies that hit the ground next turn. See [`hunt_crew_take_curve`].
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct HuntCrewTake {
    /// The crew this row prices — **the whole party**, not a marginal hunter. The take is not linear
    /// in the crew (the fight arm is, the engagement arm is a staircase), so a per-hunter reading of
    /// this number is wrong by up to the width of a tread.
    pub workers: u32,
    /// The pessimistic bound — [`retreat_band_edge`] at `−combat_config.forecast_range_sigmas`.
    pub low: f32,
    /// The take's mean over the retreat's outcomes ([`retreat_mean`]) — the only reading
    /// [`hunt_useful_crew`] reads.
    pub likely: f32,
    /// The optimistic bound — [`retreat_band_edge`] at `+forecast_range_sigmas`.
    pub high: f32,
}

/// Everything one crew-take curve is resolved from, gathered so the **query** and the **capture**
/// hand the producer identical inputs rather than each assembling a party its own way.
pub struct HuntCrewCurveInputs<'a> {
    /// The quarry, live — its stock, its wounds and the rung it stands on all enter the take.
    pub herd: &'a Herd,
    pub fauna: &'a FaunaConfig,
    /// The item table every crew's tier resolves through.
    pub equipment: &'a crate::equipment_config::EquipmentConfig,
    /// The kit this crew works under, already **resolved** to a roster entry — a curve priced at the
    /// job default for a band carrying traps answers a question nobody asked.
    pub kit: &'a crate::equipment_config::KitChoice,
    /// The band's live wear ledger. Coverage is re-resolved per crew size against it, which is a
    /// term of the curve rather than an accident: five spears stretch differently over four hunters
    /// than over twelve.
    pub wear: &'a crate::components::BandEquipment,
    /// **THE BAND'S OTHER WORK ROWS** — every assignment except any already standing on this quarry,
    /// as `(resolved kit, head count)`. The crew a curve prices is a **prospective** row, and it
    /// competes for the band's gear exactly as a committed one does, so each row is armed from its
    /// share of the ledger rather than from all of it
    /// ([`crate::equipment_config::BandItemBudget::with_prospective_row`], built by
    /// [`crate::components::LaborAllocation::rows_excluding_source`]).
    ///
    /// ⛔ **The rows travel here rather than a ready-made budget, because the budget is a function
    /// of the crew size.** At crew `w` this row's settlement depends on `w` beside the other rows'
    /// claims, and `w` moves on every row of the curve — a budget struck once at one crew would
    /// misprice every other.
    ///
    /// **Empty is the ordinary case**: a band with nothing else reaching for the kit's items falls
    /// through to the whole live stock, which is what a ledger-wide coverage always gave it.
    pub other_rows: &'a [crate::equipment_config::KittedRow],
    /// **THE MUSTER A NEED CREW IS PRICED OVER** (`hunt_by_need::MusterPricing`): when present the
    /// competing rows are re-struck at every crew size with the donors that crew would lend having
    /// given up their hands (and so their kit), and `other_rows` is unused. `None` is every ordinary
    /// row, whose crew is staffed where it stands.
    pub muster: Option<&'a crate::hunt_by_need::MusterPricing<'a>>,
    /// **The rank this row claims the band's take gear at** — its own `SourcePriority`
    /// ([`crate::components::LaborAllocation::priority_on`]): the band's items are settled High,
    /// then Normal, then Low (`docs/plan_site_crews.md` §2.3), so a High row's curve is armed ahead
    /// of the Normal rows beside it.
    pub priority: crate::components::SourcePriority,
    /// The `person` roster row — what a hunter is before any gear.
    pub intrinsic: CombatStats,
    /// The severity dials the fight resolves at. **A resident band hunting its own range passes the
    /// base [`crate::combat_config::CombatConfig::tuning`]**; only a detached raid passes
    /// `expedition_tuning`, and the two differ by half again in the fight term.
    pub tuning: CombatTuning,
    /// [`crate::combat_config::CombatConfig::hunt_injury_damage_per_animal`].
    pub hunt_injury_damage_per_animal: f32,
    /// `combat_config.forecast_range_sigmas` — the reported band's half-width, a readout lever.
    pub range_sigmas: f32,
    /// The floor this crew stops at. **A curve answered at one floor cannot be reused at another**:
    /// the room clamps the engagement *before* the retreat, so it moves every row.
    pub floor: f32,
    /// **The faction's carrier table** - the porter's lift is what a **bare-handed** worker carries,
    /// and a held sled lifts at its own row ([`crate::carry::worker_lift`], through
    /// [`crate::equipment_config::EquipmentConfig::hunt_per_worker_biomass_capacity`]).
    ///
    /// **The stalking rows do not read it** — they are a *kill* rate, and the haul is a separate
    /// bound the take applies afterwards. **The PEN rows do**, and since §4.9 item 12b that is the
    /// only thing left that distinguishes them: a pen runs the same engagement, retreat and fight
    /// the range does, and what stops a penned row rising past the kill rate is the keepers running
    /// out of hands to carry the meat home with.
    pub carry: &'a crate::carry::CarryConfig,
    /// **Whether the band's faction knows `drives`** (#799) — set on every party the curve resolves,
    /// so the curve's reach is the live take's.
    pub drives_known: bool,
    /// The largest crew the curve is asked about — the source's own crew pool (the hands on it plus
    /// the band's idle ones), which is every crew the stepper beside it can reach.
    pub max_workers: u32,
    /// **WHAT EACH ROW'S CREW KEEPS FIRST** ([`herd_crew_keeping`]) — a row at crew `w` takes with
    /// `w − keep_hands(w)` (`docs/plan_site_crews.md` §2.2), so a curve for a kept herd quotes what
    /// `w` hands collect after keeping, exactly as the deposit curve does. `None` for a herd that
    /// owes nothing.
    pub keeping: Option<CrewKeeping>,
    /// **THIS HUNT IS A CAMP KILL** - the herd stands within `band_work_range` of camp
    /// ([`crate::hunt_by_need::camp_kill_hunt`], the geometry the staffing stamps), so the
    /// prospective row claims only the kit items that bind a kill and the sled is left for the rows
    /// that haul. The pricing kit (`kit`) is unchanged: only the claim narrows.
    pub camp_kill: bool,
}

/// **THE QUARRY AS NEXT TURN'S TAKE WILL FIND IT** — a clone with one Logistics regrowth applied,
/// which is the state every forecast on this seam is really being asked about. Nothing here touches
/// the caller's herd.
///
/// **`pub` because a HARNESS has to advance the same turn the forecast projected**: a fixture that
/// quotes a pre-commit row and then resolves the take must run this in between, or it compares two
/// turns and reads the growth as a drift.
///
/// It is [`project_realized_hunt`]'s loop body stopped after its first step (`regrow` → read the
/// room), and it exists so that *"a forecast regrows first"* is **one expression** rather than a
/// rule each forecast path remembers. [`hunt_crew_take_curve`]'s doc carries the measurement that
/// forced it.
///
/// **It does not despawn, shed, starve or graze**, and that is deliberate rather than an omission:
/// those are `advance_herds` / `advance_husbandry`'s business and they need a world. The projection
/// makes exactly the same simplification, so the curve and the steady rate the work board publishes
/// stay two readings of one model.
///
/// **"Regrown" is not "larger".** Below the Allee threshold [`regrow_biomass`] takes the depensation
/// branch and the clone comes back **smaller** — which is the honest forecast for a collapsing herd,
/// since next turn's take really will draw on less stock. A guard asserting the clone never shrinks
/// looked obviously true and fired on the first thin-herd fixture it met.
pub fn next_turns_quarry(herd: &Herd, fauna: &FaunaConfig) -> Herd {
    // Read BEFORE regrowing: `regrow_biomass` resets the stamp on the clone.
    let predated_last_turn = herd.predator_eaten_this_turn.max(0.0);
    let mut quarry = herd.clone();
    regrow_biomass(&mut quarry, fauna);
    subtract_forecast_predation(&mut quarry, predated_last_turn, fauna);
    quarry
}

/// **Persistence forecast**: the packs that ate `predated_last_turn` are expected to eat the same
/// again (`advance_predation` runs after regrowth), so the stock a crew will find is the regrown one
/// less that bill, but never under the escapement floor predation itself stops at, and never raised
/// (a stock already under the floor loses nothing). The one expression [`next_turns_quarry`] and
/// [`HuntProjection::step`]'s first between-turns step share.
fn subtract_forecast_predation(quarry: &mut Herd, predated_last_turn: f32, fauna: &FaunaConfig) {
    if predated_last_turn > 0.0 {
        let floor = predation_escapement_floor(quarry, fauna);
        quarry.biomass = (quarry.biomass - predated_last_turn).max(floor.min(quarry.biomass));
    }
}

/// **The biomass a prey herd is never predated below**: `predators.predation_escapement_fraction ×
/// herd_capacity`. One expression for [`advance_predation`] and [`next_turns_quarry`]'s forecast of it.
fn predation_escapement_floor(herd: &Herd, fauna: &FaunaConfig) -> f32 {
    fauna.predators.predation_escapement_fraction * herd_capacity(herd, fauna)
}

/// **THE CREWS A BAND ACTUALLY FIELDS AT `workers` ON THIS ROW** — [`HuntCrewCurveInputs`]'s
/// coverage, resolved over the crew's **share** of the band's gear rather than over all of it.
///
/// One expression, because [`hunt_crew_take_curve`] and [`hunt_armed_crew`] must describe the same
/// party: the curve's plateau and the count that explains it are read at the same crew size off the
/// same ledger, and a second spelling here is exactly how *"max N workers useful"* comes to name a
/// number no row of the curve was built from.
///
/// The share is struck per crew size — see [`HuntCrewCurveInputs::other_rows`] for why that cannot
/// be hoisted out of the loop.
///
/// ⛔ **`workers` ARE TAKE HANDS, AND THEY CLAIM ONLY UP TO `useful`** — the take hands that would
/// bring something down with the kit ([`curve_useful_take_hands`], `docs/plan_site_crews.md` §2.3),
/// never the head count.
fn curve_coverage(
    inputs: &HuntCrewCurveInputs<'_>,
    crew: u32,
    workers: f32,
    useful: f32,
) -> crate::equipment_config::KitCoverage {
    let mustered;
    let other_rows: &[crate::equipment_config::KittedRow] = match inputs.muster {
        Some(muster) => {
            mustered = muster.other_rows_at(crew, inputs.kit, inputs.equipment, inputs.wear);
            &mustered
        }
        None => inputs.other_rows,
    };
    let claim_kit = if inputs.camp_kill {
        inputs.equipment.camp_kill_kit(inputs.kit)
    } else {
        inputs.kit.clone()
    };
    let budget = crate::equipment_config::BandItemBudget::with_prospective_row(
        other_rows.iter().cloned(),
        &claim_kit,
        workers.min(useful),
        inputs.priority,
    );
    inputs.equipment.coverage_from_units(
        inputs.kit,
        workers,
        inputs.wear,
        budget.share_for_prospective(inputs.wear, inputs.equipment),
    )
}

/// **THE CURVE'S PLANNED TAKE-KIT CLAIM** — [`hunt_useful_take_hands`] on the regrown `quarry`, at
/// one fully equipped hunter of the curve's kit: the same claim the turn and every other surface
/// settle this row on (`crate::take_claims`).
fn curve_useful_take_hands(inputs: &HuntCrewCurveInputs<'_>, quarry: &Herd) -> f32 {
    let hand = inputs.equipment.one_equipped_hand(inputs.kit, inputs.wear);
    hunt_useful_take_hands(
        quarry,
        inputs.fauna,
        inputs.floor,
        hand.weighted_rate(|crew| {
            inputs
                .equipment
                .hunt_per_worker_biomass_capacity(inputs.carry, crew, inputs.wear)
        }),
        &PartyResolution {
            equipment: inputs.equipment,
            coverage: &hand,
            wear: inputs.wear,
            intrinsic: inputs.intrinsic,
            tuning: inputs.tuning,
            hunt_injury_damage_per_animal: inputs.hunt_injury_damage_per_animal,
            drives_known: inputs.drives_known,
        }
        .party_against(crate::equipment_config::Quarry::Mass(quarry.body_mass)),
    )
}

/// **THE HUNT TAKE CURVE — the one producer.** One row per crew size, `1..=max_workers`, each row
/// the *whole* crew's expected animals a turn with the engagement, the retreat and **the fight** all
/// resolved.
///
/// # Why it is a seam and not a body inside the query
///
/// Because the answer travels on **two transports** and there may only be one arithmetic behind
/// them:
///
/// - `forecast_query::answer_hunt_crew_take` ships the rows themselves, for a compose sheet asking
///   about a crew it has not committed yet;
/// - the snapshot ships [`hunt_useful_crew`] of these rows on an **assigned** row's
///   [`sim_schema::state::LaborAssignmentState::hunt_useful_workers`], because the Work board
///   renders many rows a frame and cannot round-trip for each of them.
///
/// The board's `+` gate used to divide the room by a *fightless* per-worker reach — the engagement
/// and the retreat with no attack, no defense and no durability — and so quoted a different ceiling
/// from the compose sheet for the same herd. Both now read this.
///
/// # The rows are a RATE, and that is not a rounding preference
///
/// [`HuntFight::expected_brought_down`], never `brought_down`. A Wild Aurochs (`defense 6`,
/// `durability 150`, `engage_rate 0.17`) is engaged one animal at a time by every crew from 1 to 11,
/// so the blow is capped well under a `150`-durability body and `floor(damage / durability)` is `0`
/// for every one of them — a curve of zeroes for crews genuinely taking `0.75` a turn. The wound
/// ledger the sim carries between turns is what makes the un-floored rate the honest answer, and a
/// curve is one frozen turn by construction.
///
/// # It resolves the take's own three stages, and does not mutate
///
/// Each row is the engagement `systems::hunt_take` resolves ([`engagement_reach`]), then the retreat
/// and the kill arm at **every** outcome of the retreat ([`OutcomeKills`]): `likely` is their mean
/// ([`retreat_mean`]) and `low`/`high` are [`retreat_band_edge`] over the same outcomes. Wound
/// ledgers are read, never written back. Nothing here touches the caller's herd.
///
/// # It asks about NEXT TURN, so it regrows first — the take it predicts does
///
/// Every caller resolves this **after** the Population take: the query answers a client between
/// turns and the capture publishes [`hunt_useful_crew`] in the Snapshot stage. The take it is
/// predicting runs after the *next* Logistics regrowth. Reading the herd as it stands is therefore
/// reading it a whole turn early, and the error is not small — it is the entire take, because both
/// terms the room is made of are written by the take that just happened:
///
/// - [`escapement_ceiling`] reads `biomass`, which the take has just drawn back down toward the
///   floor. A crew holding a herd at its floor leaves a room of approximately nothing.
/// - the [`growth_share`] backstop reads [`Herd::growth_this_turn`], which is
///   `biomass − biomass_before_regrowth` — and the take is subtracted from `biomass` after
///   `regrow_biomass` stamps the pair. On a source harvested at or above its growth that field is
///   **zero**, so the backstop that exists to pay a source sitting at its floor is switched off by
///   precisely the harvesting that puts it there.
///
/// Reported from play on a Rabbit Warren (`K 10`, floor `0.5`, one trapper): the row's own
/// `actualYield` was `0.0216` — four rabbits — and its `arrivalSchedule` was positive in all twenty
/// slots, while this curve read **zero at every crew size**, the sheet said *"these hunters bring
/// down ≈0 Rabbit Warren/turn"*, and `huntUsefulWorkers` published `0` for a row that was feeding
/// the band. The stock the take saw was `5.914`; the stock this read was `5.039`.
///
/// So the quarry is a **private regrown clone**, which is [`project_realized_hunt`]'s loop
/// (`regrow` → read the room → take) stopped after its first turn — and that is why the work board,
/// which reads that projection, was right about this herd for the whole life of the discrepancy.
/// The clone is what keeps *"nothing here touches the herd"* true.
pub fn hunt_crew_take_curve(inputs: &HuntCrewCurveInputs<'_>) -> Vec<HuntCrewTake> {
    let quarry = next_turns_quarry(inputs.herd, inputs.fauna);
    hunt_crew_take_curve_with(
        inputs,
        &quarry,
        &|crew, workers, useful| curve_coverage(inputs, crew, workers, useful),
        CurveBand::Full,
        inputs.max_workers,
    )
}

/// **HOW MUCH OF THE DISTRIBUTION A CURVE READS.** The crew-sizing readers (the staffing, the
/// row's `workersNeeded`) ask only for the mean take, so they skip the two edge fights per row.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum CurveBand {
    /// `low`, `likely` and `high`.
    Full,
    /// `likely` alone; `low` and `high` read `likely`.
    LikelyOnly,
}

/// **THE CURVE ITSELF, OVER A QUARRY AND A COVERAGE THE CALLER NAMES** — [`hunt_crew_take_curve`]'s
/// body, the one arithmetic behind the compose sheet, the wire's plateau and the staffing's crews.
///
/// `quarry` is the herd **as the take will find it** (the caller regrows it, or reads the herd the
/// turn has already regrown). `coverage_of(crew, take_hands, useful)` is the kit coverage of a crew
/// of `crew` heads taking with `take_hands`: the public curve arms from the band's budget
/// ([`curve_coverage`]); the staffing arms from the units its deal still has on the shelf.
pub fn hunt_crew_take_curve_with(
    inputs: &HuntCrewCurveInputs<'_>,
    quarry: &Herd,
    coverage_of: &dyn Fn(u32, f32, f32) -> crate::equipment_config::KitCoverage,
    band: CurveBand,
    largest_crew: u32,
) -> Vec<HuntCrewTake> {
    let rows = CurveRows::new(inputs, quarry, coverage_of);
    (1..=largest_crew.min(inputs.max_workers))
        .map(|crew| rows.row(crew, band))
        .collect()
}

/// **THE QUARRY-SIDE FACTS OF ONE CURVE, resolved once, and the rows read off them** - a row is one
/// crew size, so a reader that wants only the first few (a hold crew) resolves only those.
struct CurveRows<'a> {
    inputs: &'a HuntCrewCurveInputs<'a>,
    quarry: Herd,
    coverage_of: &'a dyn Fn(u32, f32, f32) -> crate::equipment_config::KitCoverage,
    sigmas: f32,
    wariness: f32,
    quarry_fight: Option<QuarryFight>,
    useful: f32,
    keepers_haul_it_home: bool,
}

impl<'a> CurveRows<'a> {
    fn new(
        inputs: &'a HuntCrewCurveInputs<'a>,
        quarry: &Herd,
        coverage_of: &'a dyn Fn(u32, f32, f32) -> crate::equipment_config::KitCoverage,
    ) -> Self {
        let quarry = quarry.clone();
        let sigmas = inputs.range_sigmas.abs();
        // **WHETHER THIS CURVE CARRIES A HAUL BOUND AT ALL** — a fact about the rung. The curve is a
        // STAFFING plan, not this turn's need: it keeps its carriers because a herd near camp today may
        // be beyond reach tomorrow, and a posted party's pack is what bounds that kill
        // (`equipment_toe::a_pen_is_not_carry_bound_while_a_posted_hunt_still_is`).
        // It selects no rate: what a keeper carries is the band's own `hunt_carry`, the same number a
        // stalking party hauls at (issue #543). Resolved once, out here, because the *rate* is per crew
        // size (coverage stretches a band's sleds differently over four keepers than over twelve).
        //
        // # ⛔ IT ASKS [`herd_collection`], AND A BARE `is_corralled()` HERE WAS A DIVERGENCE
        //
        // `husbandry.pen_is_a_larder` retires the carry bound **at a pen**: what a keeper does not
        // butcher this turn is not wasted meat, it is next turn's stock, still breeding. That flag is one
        // infinity at [`herd_collection`], and its own note names the sites that must read it — the
        // quantiser's pack seat, the smooth projection's `min`, `hunt_take_bound`'s carryable. **This
        // curve is a fourth such site and it was composing its own carry instead**, so a penned row
        // published a `huntUsefulWorkers` plateaued on a ceiling the take does not apply: the Work
        // board's `+` gate offered keepers against the sled, at a rung where the sled binds nothing, and
        // the number moved with the band's kit on a take that does not read one.
        // The retreat and the kill arm at this herd's rung — quarry facts, the same on every row.
        let wariness = herd_wariness(&quarry, inputs.fauna);
        let quarry_fight = Some(herd_kill_stage(&quarry, inputs.fauna));
        let useful = curve_useful_take_hands(inputs, &quarry);
        let keepers_haul_it_home = quarry.is_corralled()
            && !herd_collection(
                &quarry,
                inputs.fauna,
                ONE_WORKER,
                crate::carry::per_worker_carry(inputs.carry),
            )
            .is_infinite();
        Self {
            inputs,
            quarry,
            coverage_of,
            sigmas,
            wariness,
            quarry_fight,
            useful,
            keepers_haul_it_home,
        }
    }

    /// The row for a crew of `crew` heads.
    fn row(&self, crew: u32, band: CurveBand) -> HuntCrewTake {
        let inputs = self.inputs;
        let quarry = &self.quarry;
        let coverage_of = self.coverage_of;
        let (sigmas, wariness, useful, keepers_haul_it_home) = (
            self.sigmas,
            self.wariness,
            self.useful,
            self.keepers_haul_it_home,
        );
        let quarry_fight = self.quarry_fight;
        // **The crew keeps first** — every term below reads the hands left to take with.
        let workers =
            crew as f32 - crew_keep_hands(inputs.keeping, inputs.equipment, inputs.wear, crew);
        let coverage = coverage_of(crew, workers, useful);
        let party = PartyResolution {
            equipment: inputs.equipment,
            coverage: &coverage,
            wear: inputs.wear,
            intrinsic: inputs.intrinsic,
            tuning: inputs.tuning,
            hunt_injury_damage_per_animal: inputs.hunt_injury_damage_per_animal,
            drives_known: inputs.drives_known,
        }
        .party_against(crate::equipment_config::Quarry::Mass(quarry.body_mass));
        // **The keepers' haul, in animals a turn** — `None` on the range, where the haul is a
        // bound the *take* applies afterwards rather than a term of the kill rate. Un-floored
        // like everything else on this curve, save its own [`ONE_WHOLE_ANIMAL`] minimum.
        //
        // ⛔ **THE SHIPPED ROSTER DOES NOT REACH IT**, and that is a measurement rather than an
        // assumption: this arm binds only where `body_mass × expected_damage_per_blow ÷ durability`
        // exceeds the crew's `hunt_carry` tier, and the largest per-worker kill on any of the
        // seven `husbandry_ceiling: "pen"` species is the aurochs' `120 × 14 ÷ 150 = 11.2`
        // biomass a turn — under the **bare** tier's `12`, let alone the equipped `40`. It is
        // kept because it is the honest model (a keeper still has to carry the meat home, and it
        // is the one term that makes a penned row differ from a stalking one at all) and because
        // a retune of `durability`, `attack` or a carry tier can walk into it; it is exercised
        // by an authored fixture, `hunt_useful_crew_on_the_wire::
        // a_pens_curve_is_bounded_by_what_its_keepers_can_carry_home`, exactly as
        // `husbandry.pen_engage_gain`'s handling arm is.
        let carry = keepers_haul_it_home.then(|| {
            let per_worker = coverage.weighted_rate(|kit| {
                inputs
                    .equipment
                    .hunt_per_worker_biomass_capacity(inputs.carry, kit, inputs.wear)
            });
            (workers * per_worker / quarry.body_mass)
                // **The carry arm still cannot bind below one body**, exactly as
                // `quantise_animal_take`'s `carryable.max(1.0)` does not: a keeper who cannot
                // haul a whole beast still walks one out and keeps the whole kill. That is a fact
                // about the animal, not a rounding, so it survives the rate.
                .max(ONE_WHOLE_ANIMAL)
        });
        // **THE ONE CALLER THAT WANTS A RATE** — these rows are documented as a per-turn rate,
        // and are un-floored at the room and the fight. See [`EngagementQuantum`].
        let reached = engagement_reach(
            quarry,
            inputs.fauna,
            workers,
            inputs.floor,
            EngagementQuantum::Rate,
            inputs.drives_known,
        );
        let contact = Contact {
            reach: reached.reach,
            engaged: reached.engaged,
        };
        // **ONE DISTRIBUTION FOR ALL THREE ROWS** — the retreat's discrete outcomes, enumerated
        // once. `likely` is the take's MEAN over them, not the take at the retreat's mean: the
        // fight clamps each turn's blow to the bodies standing, and that clamp is concave, so the
        // two differ wherever the fight and the retreat both bind ([`retreat_outcomes`]). It is
        // the same mean the work row's `realized` and arrival schedule average through, so the
        // sheet and the row quote one take. The edges are [`retreat_band_edge`] over the same
        // outcomes, each at the fight's own `±sigmas` draw.
        let outcomes = party.stayer_outcomes(contact, wariness);
        let take_at = |kills: &OutcomeKills, stayed: f32| {
            let brought_down = kills.projected(stayed, EngagementQuantum::Rate);
            // A `min` against a term that does not move with the outcome is monotone, so it
            // cannot reorder the outcomes an edge is read from.
            carry.map_or(brought_down, |carry| brought_down.min(carry))
        };
        let kills_at = |draw: HuntDraw| {
            OutcomeKills::resolve(
                &outcomes,
                workers,
                &party,
                quarry_fight.as_ref(),
                quarry.wounds,
                draw,
            )
        };
        let expected = kills_at(HuntDraw::EXPECTED);
        let edge = |edge_sigmas: f32| {
            let kills = kills_at(HuntDraw::Quantile {
                sigmas: edge_sigmas,
            });
            retreat_band_edge(
                outcomes
                    .iter()
                    .map(|outcome| (outcome.probability, take_at(&kills, outcome.stayed))),
                edge_sigmas,
                |take| *take,
            )
            // `retreat_outcomes` always lists at least one outcome.
            .unwrap_or(NO_STAYERS)
        };
        let likely = retreat_mean(&outcomes, |stayed| take_at(&expected, stayed));
        if band == CurveBand::LikelyOnly {
            return HuntCrewTake {
                workers: crew,
                low: likely,
                likely,
                high: likely,
            };
        }
        HuntCrewTake {
            workers: crew,
            // **The band always holds its mean.** The edges are quantiles of the landed count
            // and the lucky blow is carried at its expectation, so where both edges sit at the
            // standing-body clamp the true expectation `E[min(D, cap)]` can fall under them;
            // `low <= likely <= high` is asserted across the roster by `forecast_query`'s
            // `the_curve_band_brackets_its_mean_across_the_roster`.
            low: edge(-sigmas).min(likely),
            likely,
            high: edge(sigmas).max(likely),
        }
    }
}

// **RETIRED: `pen_crew_take_curve(quarry, inputs)`** — the pen's own crew curve, which priced the
// room, the keepers' handling and their carry with **no retreat and no fight**, and therefore
// published `low == likely == high`.
//
// It went the way every other pen exemption did (`docs/plan_standing_upkeep.md` §4.9 item 12b), and
// it had to: once the tend branch took through `systems::hunt_take`, this was the last reading still
// describing the pre-12b pen. A bare-handed band with a penned aurochs was quoted nothing and paid
// nothing while this curve — behind [`hunt_useful_crew`] and the Work board's `+` — went on
// answering *"another pair of hands buys you more"*. A forecast and a readout disagreeing about one
// row is the whole defect class the slice deletes, restated one level down.
//
// **The two terms it applied are inside [`resolve_hunt_engagement`] already** — the room clamp
// (`herd_take_room` → [`animals_sparable`] at [`EngagementQuantum::Rate`]) and the handling bound
// ([`herd_engage_rate`], the pen gain folded in) — so folding the pen back into the one curve
// applies neither of them twice. The **carry** bound is what genuinely differs, and it survives as a
// `.min()` above.

/// **IS THIS CREW WORTH PLANNING AROUND AT THIS QUARRY** - the *viability* reading the crew and kit
/// readouts ask, named so they cannot drift.
///
/// The fight has no gate: a bare hand lands on a mammoth with chance `1/13` and the resolver just
/// rolls it. But a staffing readout inverts a *rate*, and the rate of a hopeless pairing is a
/// vanishing positive number whose inversion is thousands of hunters, so the readouts need a rule
/// for where a pairing stops being worth planning around. It is this: the crew's **expected take per
/// hunter per turn, in food** ([`expected_food_per_hunter`] - the expectation the forecast reads) is
/// at least [`CombatTuning::min_viable_take`]. It has exactly those readers and no part in
/// resolving a blow; the player can still send a crew below it, the auto-hunt will not.
///
/// **Not `attack >= defense`** - that is [`attack_clears_defense`], the *predator's prey* rule.
pub(crate) fn crew_worth_planning(
    hunter: &CombatStats,
    dispersion: f32,
    quarry: &QuarryFight,
    tuning: &CombatTuning,
) -> bool {
    expected_food_per_hunter(hunter, dispersion, quarry, tuning) >= tuning.min_viable_take
}

/// **The food one hunter's expected take is worth in a turn** - the fight's expected bodies per
/// hunter ([`combat::expected_damage_per_blow`] over `durability`, `lethality` applied) of those
/// that stay ([`stay_fraction`]), at the quarry's food per body. **Reach is not in it**: the
/// engagement binds only where the fight is the faster stage, and there the take is a body or more
/// a turn, far above any floor, so omitting it moves no verdict.
pub(crate) fn expected_food_per_hunter(
    hunter: &CombatStats,
    dispersion: f32,
    quarry: &QuarryFight,
    tuning: &CombatTuning,
) -> f32 {
    let bodies =
        combat::expected_damage_per_blow(hunter, combat::NEUTRAL_LANDING, &quarry.profile, tuning)
            * combat::close_combat_share(hunter, &quarry.profile, WHOLE_BODY_PER_HUNTER, tuning)
            * tuning.lethality
            / quarry.profile.durability.max(f32::EPSILON);
    let worth = if quarry.food_per_body > 0.0 {
        quarry.food_per_body
    } else {
        UNPRICED_BODY_WORTH
    };
    bodies * stay_fraction(quarry.profile.wariness, dispersion) * worth
}

/// What a body is worth to the viability reading when the roster does not price it (an off-roster
/// fixture species has no `body_mass`, so no food per body): one unit a body, so the reading asks
/// whether a hunter can bring down bodies at all rather than judging a price nobody authored.
const UNPRICED_BODY_WORTH: f32 = 1.0;

/// One body a hunter - the crowd [`expected_food_per_hunter`] reads a lone hunter at.
const WHOLE_BODY_PER_HUNTER: f32 = 1.0;

/// **HOW MANY OF THE LARGEST ASKED CREW CARRY SOMETHING THAT CAN HURT THIS QUARRY** — the count
/// behind *"max N workers useful here — the rest have no spears"*, in whole hands.
///
/// # Why the sim owes the client this number
///
/// A plateau in [`hunt_crew_take_curve`] has two quite different causes and the rows cannot tell
/// them apart: the **herd** ran out of room to give, or the **band** ran out of weapons. On a band
/// short of spears the curve rises once per armed hunter and then stops flat, and a sheet reading
/// the rows alone blames the herd for a shortage of gear. The client may not resolve it either —
/// the published kit roster says what a kit *carries*, never what each item is *for*, so nothing on
/// that side can pick the weapon out of `{spears, sled}` — which is why this is answered here and
/// shipped on [`sim_runtime::commands::HuntCrewTakeReply`] beside the rows.
///
/// # It is the CURVE'S OWN last row, re-read
///
/// The coverage is resolved at `max_workers` through [`curve_coverage`] — the same share of the
/// same ledger, cut against the same competing rows — and the party against the same
/// [`next_turns_quarry`], so the crews counted here are literally the crews the curve's top row was
/// built from. The count and the plateau it explains cannot describe two different parties, and a
/// band short because the row beside it holds the traps is counted short here too.
///
/// # A PEN arms everybody, because a slaughter has no gate
///
/// [`herd_fight_stage`] answers `None` at `animal:pen` and [`slaughter`] takes everything that
/// stayed, so a bare-handed keeper brings down an aurochs (`husbandry.md` → *"bare hands now work
/// behind a fence"*). Every hand is therefore armed for the job, and a penned row's plateau — which
/// is its room and its keepers' handling rate — is never a story about spears.
///
/// **`0` when nothing the party holds can hurt the quarry**: a trapping party against a 120 kg
/// aurochs falls back to the bare hand's `attack 1`, because the trap's `attack` is mass-bounded to
/// animals it can hold. **`max_workers` when everybody is armed.**
///
/// Coverage counts hands in `f32` (a forecast counts hunters in fractions), and this is a **head
/// count**, so the sum is floored: a hunter with most of a spear has no spear.
pub fn hunt_armed_crew(inputs: &HuntCrewCurveInputs<'_>) -> u32 {
    let quarry = next_turns_quarry(inputs.herd, inputs.fauna);
    let Some(fight) = herd_fight_stage(&quarry, inputs.fauna) else {
        return inputs.max_workers;
    };
    let coverage = curve_coverage(
        inputs,
        inputs.max_workers,
        inputs.max_workers as f32,
        curve_useful_take_hands(inputs, &quarry),
    );
    let party = PartyResolution {
        equipment: inputs.equipment,
        coverage: &coverage,
        wear: inputs.wear,
        intrinsic: inputs.intrinsic,
        tuning: inputs.tuning,
        hunt_injury_damage_per_animal: inputs.hunt_injury_damage_per_animal,
        drives_known: inputs.drives_known,
    }
    .party_against(crate::equipment_config::Quarry::Mass(quarry.body_mass));
    // **The zip is exact, not an alignment assumption**: [`PartyResolution::party_against`] emits one
    // [`HuntCrew`] per coverage crew, in coverage order, so the head count and the profile it
    // resolved to are the same run. Reading the head back out of [`HuntCrew::share`] instead would
    // multiply a division by its own denominator, and a float that lands a hair under the whole hand
    // it stands for would floor a spear away.
    //
    // A coverage with **no** crews is a party of nobody (`max_workers == 0`), where the party falls
    // back to one uniform crew and the zip yields nothing — which is the same `0` either reading
    // gives.
    let armed: f32 = coverage
        .crews()
        .iter()
        .zip(&party.crews)
        .filter(|(_, crew)| {
            crew_worth_planning(&crew.hunter, crew.dispersion, &fight, &party.tuning)
        })
        .map(|(crew, _)| crew.workers)
        .sum();
    armed.floor() as u32
}

/// **THE SMALLEST TAKE A CREW THAT TAKES ANYTHING PUTS ON THE GROUND** — one animal, because an
/// animal is indivisible even when the hands that killed it cannot carry it home. It is
/// [`quantise_animal_take`]'s own `carryable.max(1.0)`, named where [`hunt_crew_take_curve`]
/// applies it as a rate on a **penned** row: the carry bound may not fall below one body, though
/// every other bound may.
const ONE_WHOLE_ANIMAL: f32 = 1.0;

/// **NO CREW IS USEFUL HERE** — what [`hunt_useful_crew`] answers when no crew in the curve brings
/// anything down at all: a crew none of whom is worth planning around (its expected take per hunter
/// is under `min_viable_take`, [`crew_worth_planning`]) however many people it sends, and *"one
/// worker is useful"* would be a false floor.
///
/// It is also what an **empty** curve reads, which is the same statement about a crew pool of
/// nobody. The wire's [`sim_schema::state::LaborAssignmentState::hunt_useful_workers`] carries it as
/// `0`.
pub const NO_USEFUL_CREW: u32 = 0;

/// **HOW CLOSE COUNTS AS THE SAME TAKE.** The curve's rows are `min(fight, stayed)` where `stayed`
/// is itself clamped by the room, so adjacent crews on a bound tread agree to within float noise
/// rather than bit-for-bit; without an epsilon a wobble in the last mantissa bits would read as a
/// crew that buys more take. **Relative, not absolute**, because the rows span a Wild Fowl's
/// hundreds of animals a turn and a mammoth's hundredths.
///
/// The client's `SourceForecast.CREW_TAKE_REACH_TOLERANCE` is the same number for the same reason —
/// it walks the *published rows* of this same curve — so the two readings of one curve cannot
/// disagree about where it stopped rising.
pub(crate) const CREW_TAKE_RISE_TOLERANCE: f32 = 0.001;

/// **WHERE THE CURVE STOPS RISING** — the crew beyond which more hands add nothing, *fight
/// included*. This is what *"max N workers useful here"* means, and it is the same answer the
/// crew-take curve plateaus at because it **is** that plateau: the snapshot publishes this, the
/// query publishes the rows, and both come out of [`hunt_crew_take_curve`].
///
/// # It is the LAST RISE, not the first flat
///
/// The engagement no longer contributes treads of its own — [`animals_engaged`] is a plain
/// `w × engage_rate`, and the staircase it used to cut (`floor(w × rate).max(1)`, flat across crews
/// one to six on the shipped Wild Boar) is exactly the defect that removal fixed. **The reading
/// stays the last rise**, because the terms that are *not* linear in the crew still make flats: the
/// escapement room does not grow with the crew at all, and gear coverage re-resolved per crew size
/// can leave two adjacent sizes taking the same. A scan stopping at the first repeat would report
/// the bottom of one of those as the top of the curve.
///
/// # A curve still rising at its last row plateaus AT that row
///
/// The curve is asked about a bounded pool, so *"still climbing when the rows ran out"* is the
/// honest answer *every hand this band has is still buying take* — not a licence to invent crews it
/// cannot field. A reader that needs to tell the two apart compares the answer with the curve's
/// length, which is what the client's `crew_take_curve_settled` does.
///
/// [`NO_USEFUL_CREW`] when nothing in the curve brings anything down.
pub fn hunt_useful_crew(curve: &[HuntCrewTake], floor_animals: f32) -> u32 {
    let mut plateau = NO_USEFUL_CREW;
    let mut best = 0.0f32;
    for row in curve {
        // A non-finite row is not a bigger take, it is an unpriceable one — the reading a source
        // with no engagement stage at all produces — so it never counts as a rise.
        if row.likely.is_finite() && row.likely > best * (1.0 + CREW_TAKE_RISE_TOLERANCE) {
            // The hands this row adds over the last crew that was worth having each have to be worth
            // having: the rise is shared out over them and read through the one viability rule.
            let added_hands = (row.workers - plateau).max(1) as f32;
            if hand_is_viable((row.likely - best) / added_hands, floor_animals) {
                best = row.likely;
                plateau = row.workers;
            }
        }
    }
    plateau
}

/// The viable-hand floor that admits every rise: for a reading of the curve's own shape, where no
/// herd or tuning is in hand to price a hand against.
#[cfg(test)]
pub const NO_MARGINAL_FLOOR: f32 = 0.0;

/// **THE VIABLE-HAND RULE** — the one definition of whether a hand is worth having at a quarry,
/// read by the useful-crew plateau ([`hunt_useful_crew`]) and by the crew-for-a-take reading the
/// staffing and `workersNeeded` share ([`CrewCurve`]): a hand is useful only when what it
/// MARGINALLY adds, in animals a turn, reaches `floor_animals` ([`viable_marginal_animals`]). It is
/// the per-hunter reading [`crew_worth_planning`] makes of a whole party, asked of the next hand.
pub(crate) fn hand_is_viable(marginal_animals: f32, floor_animals: f32) -> bool {
    marginal_animals >= floor_animals
}

/// **THE VIABLE-HAND FLOOR IN ANIMALS A TURN** — [`CombatTuning::min_viable_take`] (food a hunter
/// turn) over what one animal of this herd is worth, the same `food_per_body` [`QuarryFight`]
/// prices a body at ([`expected_food_per_hunter`], including its unpriced fallback), so the floor
/// is the lever [`crew_worth_planning`] reads and never a second one.
pub fn viable_marginal_animals(herd: &Herd, fauna: &FaunaConfig, tuning: &CombatTuning) -> f32 {
    let worth = herd_quarry_fight(herd, fauna).food_per_body;
    let worth = if worth > 0.0 {
        worth
    } else {
        UNPRICED_BODY_WORTH
    };
    tuning.min_viable_take / worth
}

/// **THE SMALLEST CREW THAT BRINGS DOWN `animals` A TURN** — the first row of `curve` (ascending
/// crews) whose expected take reaches it, never above `useful` ([`hunt_useful_crew`]). Where no row
/// reaches it (a mammoth: no crew lands one in a turn) the answer is `useful`. The comparison
/// carries [`CREW_TAKE_RISE_TOLERANCE`], so float noise in a row does not skip it.
pub fn hunt_crew_for_animals(curve: &[HuntCrewTake], animals: f32, useful: u32) -> u32 {
    curve
        .iter()
        .take_while(|row| row.workers <= useful)
        .find(|row| {
            row.likely.is_finite() && row.likely * (1.0 + CREW_TAKE_RISE_TOLERANCE) >= animals
        })
        .map_or(useful, |row| row.workers)
}

/// How many crew sizes in a row must add no viable rise before a [`CrewCurve`] stops resolving
/// rows: the curve has flattened.
const CURVE_FLAT_TAIL: u32 = 8;

/// **THE CREW CURVE A STAFFING OR A `workersNeeded` READS** — the mean-take rows of
/// [`hunt_crew_take_curve_with`] on the quarry as the take will find it, with the viable-hand
/// plateau ([`hunt_useful_crew`]) struck once. The curve is the one authority for *"how many hands
/// does this row want"*: the unarmed hands the roll lets beat game toward the armed ones' blows are
/// in its rows, so they are in every crew read off it.
pub struct CrewCurve {
    rows: Vec<HuntCrewTake>,
    useful: u32,
    body_mass: f32,
    /// The viable-rise floor the plateau was read at.
    floor: f32,
    /// The crew bound the curve was resolved to.
    bound: u32,
}

impl CrewCurve {
    /// Resolve the curve for `inputs` over `quarry`, arming each crew from `coverage_of`.
    pub fn resolve(
        inputs: &HuntCrewCurveInputs<'_>,
        quarry: &Herd,
        coverage_of: &dyn Fn(u32, f32, f32) -> crate::equipment_config::KitCoverage,
    ) -> Self {
        let floor = viable_marginal_animals(quarry, inputs.fauna, &inputs.tuning);
        // Each row is a fight resolved over the retreat's outcomes, so the rows are resolved one
        // crew at a time and the curve stops once CURVE_FLAT_TAIL rows in a row add no viable
        // rise: a band of a hundred hands pricing a herd that tops out at nine does not resolve a
        // hundred rows.
        let source = CurveRows::new(inputs, quarry, coverage_of);
        let mut rows = Vec::new();
        let mut useful = NO_USEFUL_CREW;
        for crew in 1..=inputs.max_workers {
            rows.push(source.row(crew, CurveBand::LikelyOnly));
            useful = hunt_useful_crew(&rows, floor);
            if crew - useful >= CURVE_FLAT_TAIL {
                break;
            }
        }
        Self {
            useful,
            rows,
            body_mass: quarry.body_mass,
            floor,
            bound: inputs.max_workers,
        }
    }

    /// This curve as it would resolve for a crew bound of `bound`, when the rows already resolved
    /// settle it: the rows are one-crew-at-a-time and independent of the bound, so a bound inside the
    /// resolved rows is their prefix, and a bound past a curve that stopped on its flat tail is the
    /// same curve. `None` where the bound reaches past rows that stopped only on their own bound.
    pub fn for_bound(self: &std::rc::Rc<Self>, bound: u32) -> Option<std::rc::Rc<Self>> {
        let resolved = self.rows.len();
        let stopped_on_tail = resolved < self.bound as usize;
        if bound as usize >= resolved {
            return (stopped_on_tail || bound == self.bound).then(|| self.clone());
        }
        let rows = self.rows[..bound as usize].to_vec();
        Some(std::rc::Rc::new(Self {
            useful: hunt_useful_crew(&rows, self.floor),
            rows,
            body_mass: self.body_mass,
            floor: self.floor,
            bound,
        }))
    }

    /// The crew bound this curve was resolved to.
    pub fn resolved_bound(&self) -> u32 {
        self.bound
    }

    /// The plateau: the most hands the row can use.
    pub fn plateau(&self) -> u32 {
        self.useful
    }

    /// The fewest hands whose expected take reaches `target` biomass a turn, never above the
    /// plateau. `None` where no headcount of this party takes anything (the plateau is zero).
    pub fn hands_for(&self, target: f32) -> Option<u32> {
        if self.useful == NO_USEFUL_CREW {
            return None;
        }
        if target.is_nan() || target <= 0.0 || !self.body_mass.is_finite() || self.body_mass <= 0.0
        {
            return Some(NO_CREW_ON_THIS_ACTIVITY);
        }
        Some(hunt_crew_for_animals(
            &self.rows,
            target / self.body_mass,
            self.useful,
        ))
    }
}

/// The output multiplier a per-animal food figure is struck at: the wellbeing multiplier is per band
/// and scales what a take pays, never what an animal is worth, so the neutral `1.0` is the figure the
/// wire's `foodPerAnimal` publishes.
const NEUTRAL_OUTPUT_MULTIPLIER: f32 = 1.0;

/// **THE FOOD IN ONE WHOLE ANIMAL OF THIS HERD** — `body_mass × provisions_per_biomass`, the very
/// figure the wire's `foodPerAnimal` carries (`SourceYieldForecast::body_mass_yield`, struck at the
/// neutral output multiplier).
pub fn herd_food_per_animal(herd: &Herd, fauna: &FaunaConfig) -> f32 {
    herd_hunt_yield(herd, fauna)
        .apply(herd.body_mass, NEUTRAL_OUTPUT_MULTIPLIER)
        .provisions
}

/// The output multiplier a pure TIMING projection is run at. [`project_arrivals_hunt`] asks `when`,
/// never `how much`, and the wellbeing multiplier only scales the amount, so the neutral `1.0`
/// answers the same slot.
const TIMING_ONLY_OUTPUT_MULTIPLIER: f32 = 1.0;

/// **HOW MANY TURNS UNTIL A CREW OF `crew` BRINGS AN ANIMAL DOWN** — the first non-zero slot of
/// [`project_arrivals_hunt`] run for the party the curve prices at that crew
/// ([`hunt_crew_take_curve`]'s row construction), as a camp kill (nothing hauled, the pack bounds
/// nothing). `1` = the kill lands next turn.
///
/// **It counts the herd's current wounds**: the projection starts its kill arm from
/// [`Herd::wounds`] ([`KillCarry::new`]), so an animal already partly down finishes sooner.
///
/// `None` when no crew can be raised (`crew == 0`), nothing lands within `horizon` turns, or the
/// quarry yields no food (a wolf is paid in pelts). This is the *hunting by need* clock
/// (`docs/plan_roaming_bands.md` §Hunting by need).
pub fn hunt_crew_turns_to_kill(
    inputs: &HuntCrewCurveInputs<'_>,
    crew: u32,
    horizon: u32,
) -> Option<u32> {
    if crew == 0 || horizon == 0 {
        return None;
    }
    let quarry = next_turns_quarry(inputs.herd, inputs.fauna);
    let useful = curve_useful_take_hands(inputs, &quarry);
    let hands = crew as f32 - crew_keep_hands(inputs.keeping, inputs.equipment, inputs.wear, crew);
    let coverage = curve_coverage(inputs, crew, hands, useful);
    let party = PartyResolution {
        equipment: inputs.equipment,
        coverage: &coverage,
        wear: inputs.wear,
        intrinsic: inputs.intrinsic,
        tuning: inputs.tuning,
        hunt_injury_damage_per_animal: inputs.hunt_injury_damage_per_animal,
        drives_known: inputs.drives_known,
    }
    .party_against(crate::equipment_config::Quarry::Mass(quarry.body_mass));
    let arrivals = project_arrivals_hunt(
        inputs.herd,
        inputs.fauna,
        kill_carry_rate(true, crate::carry::per_worker_carry(inputs.carry)),
        &party,
        TIMING_ONLY_OUTPUT_MULTIPLIER,
        hands,
        inputs.floor,
        horizon,
    );
    arrivals
        .iter()
        .position(|delivered| *delivered > 0.0)
        .map(|slot| slot as u32 + 1)
}

/// **HOW FAR DOWN THE HERD'S NEXT ANIMAL ALREADY IS** — the fight's banked damage over the body's
/// durability, in `[0, 1)`. `0` for a herd nobody has hurt and for a pen (slaughtered, not
/// fought). It is the wire's `killProgress` and the *"finish the animal already partly down"* test
/// of hunting by need.
pub fn hunt_kill_progress(herd: &Herd, fauna: &FaunaConfig) -> f32 {
    let Some(fight) = herd_fight_stage(herd, fauna) else {
        return 0.0;
    };
    if fight.profile.durability <= 0.0 {
        return 0.0;
    }
    (herd.wounds.pending() / fight.profile.durability).clamp(0.0, 1.0)
}

// **RETIRED: `corral_yield`** — the gross managed yield a penned herd handed its keeper each turn.
// It was `pen_yield_biomass` through the species vector, with no floor term, no drawdown and no
// engagement bound. A pen takes the ordinary escapement draw now: **a rung may change production, no
// rung changes the draw.**

/// **May this species ONLY be worked at floor `0`?** — the ONE seam the order validator
/// (`assign_labor` / the `tame`/`corral` command paths) and the snapshot's raid-estimate table both
/// read, so what the client is offered and what the sim accepts cannot drift into two rules.
///
/// **The yield flags gate the PRODUCTS, not the dial.** A wolf (`edible == false`,
/// `tradeable == true`) may be worked at any floor and is paid in pelts, because every floor is a
/// meaningful depth at which to collect pelts — that is the whole product/intensity split
/// (`docs/plan_hunt_yield_model.md`). So this is `false` for a wolf, and it is not a general
/// per-species filter.
///
/// **The only rule:** a [`HuntYield::yields_nothing`] species — a pure pest, worth neither meat nor
/// pelt — can only be worked at floor `0`. Every other floor would be a depth at which to collect
/// nothing; the one coherent instruction left is *make it stop*. No shipped species hits this branch
/// today (the wolf trades), so it is pinned by a synthetic-config unit test rather than a roster one.
///
/// It replaced `hunt_policies_for`, which returned the *list of stances* this predicate was really
/// expressing — a list that could not survive the stances, and that a continuous floor cannot be
/// checked against anyway (`0.42` is in no list).
pub fn species_requires_denial(hunt_yield: HuntYield) -> bool {
    hunt_yield.yields_nothing()
}

/// Pre-commit yield forecast for hunting `herd` with `per_worker_biomass_capacity` biomass/hunter
/// (the worker's carrier lift, `carry::worker_lift`). Mirrors `systems::hunt_take` exactly:
/// same resolved ecology/capacity ([`herd_ecology`] / [`herd_capacity`]), same per-policy ceilings,
/// same biomass clamp, same biomass→provisions conversion. A **corralled** herd forecasts the take
/// its tend branch resolves, which since §4.9 item 12b is the same three stages the range runs — the
/// keepers' boosted reach, the fence's calmed retreat, and the species' own undiscounted fight. The
/// band Hunt labor has no carry limit
/// (it passes `carry_room_biomass = f32::INFINITY` to `hunt_take`), so the forecast models no carry
/// clamp either — a hunting *expedition*'s carry cap is out of scope.
pub(crate) fn hunt_forecast(
    herd: &Herd,
    fauna: &FaunaConfig,
    per_worker_biomass_capacity: f32,
    // The party that would work this herd — its per-hunter profile (kit composed in) and the resolver
    // tuning it fights at, so the preview resolves the SAME fight the take will
    // (`docs/plan_hunt_through_combat.md` §4).
    party: &HuntingParty,
    output_multiplier: f32,
) -> SourceYieldForecast {
    // The pen's yield is **gross**, and now it is also net: a pen's feed is grass and hay, so there
    // is no provisions debit standing against this number at all.
    //
    // A pen collapses the *policy* axis (the herd is yours) but **not** the worker cap: the keeper
    // still has to carry the meat home, so `managed` gets the same real per-hunter throughput a wild
    // hunt is capped by, and the pen's take is `min(pen MSY, hunters × throughput)` (slice 7 — the
    // Field's twin, and the same fix: the old `::tended` claimed one keeper collected the whole pen).
    //
    // **The species' yield vector, resolved ONCE for the whole forecast** — the product half of
    // `yield = product × intensity` (`docs/plan_hunt_yield_model.md`). Every ceiling below is a
    // biomass rate put through it, so a wolf's food ceilings are honestly `0` on every rung *and* its
    // trade ceilings carry the real number — which is exactly why the forecast is a `YieldAccounts` and
    // not a food scalar with a sibling.
    // **RETIRED: the pen's MANAGED early return.** A penned herd used to short-circuit into a flat
    // production with no drawdown, no escapement floor, no engagement bound and
    // `sustainable == actual`. **Production and draw are separate concerns; a rung may change
    // production, no rung changes the draw** — so a pen takes the ordinary path below, and what
    // penning buys is its `r` gain, its density gain on `K`, its slower escape and its handling gain.
    let hunt_yield = herd_hunt_yield(herd, fauna);
    // **THE HERD AS NEXT TURN'S TAKE WILL FIND IT** — one Logistics regrowth applied to a private
    // clone, for the reason spelled out on the two stock terms below.
    let quarry = next_turns_quarry(herd, fauna);
    // **The two investment rungs' harvests, in BIOMASS, resolved once.** Both quotes below are a
    // rate applied to one of these, and the material account needs the biomass itself — see
    // `SourceYieldForecast::managed_yield_biomass`. Same `biomass_before_regrowth` basis and
    // `carrying_capacity` the wild ceiling uses, so the ONLY difference from Sustain is the rung's
    // boosted `r`.
    let pen_msy_biomass = herd_msy_biomass_at(herd, fauna, HerdPayoff::Pen);
    let pastoral_msy_biomass = herd_msy_biomass_at(herd, fauna, HerdPayoff::Pastoral);
    SourceYieldForecast {
        per_worker_yield: hunt_yield.apply(per_worker_biomass_capacity.max(0.0), output_multiplier),
        // The quantum that makes this preview pulse exactly as the take does (slice 8).
        body_mass_yield: hunt_yield.apply(herd.body_mass, output_multiplier),
        // The engagement throughput the take is bounded by, so preview and take agree on how many
        // animals the party can even reach — the keepers' handling rate on a pen, which
        // [`herd_engage_rate`] folds the pen gain into.
        engage_rate: herd_engage_rate(herd, fauna, party.drives_known),
        // ...and the fight that decides how many of those actually go down (§4).
        // ...carrying **this herd's** accumulated wounds, so a single-turn preview says "this is the
        // turn it finally goes down" on the turn it does (`herd_quarry_fight`, §4.2), and its
        // **rung-scaled `wariness`**, so the retreat this quote runs is the one the take runs.
        //
        // # ⛔ EVERY RUNG FIGHTS, AND THE PEN IS NOT AN EXCEPTION
        //
        // A corralled herd used to forecast [`NO_FIGHT_STAGE`] because its tend branch collected the
        // animals with a formula of its own instead of calling `systems::hunt_take`. Both are gone
        // (`docs/plan_standing_upkeep.md` §4.9 item 12b): the tend branch takes through `hunt_take`
        // like the range does, so the quote runs the same engagement, the same retreat and the same
        // fight the payout resolves. **What the rung buys is the first two stages** — the reach
        // through `husbandry.pen_engage_gain`, the retreat through `husbandry.pen_wariness` — and
        // never the third: a bare-handed band with a penned aurochs is quoted nothing and paid
        // nothing, which is the forecast-vs-actual agreement
        // `.claude/rules/core_sim/yield-forecast.md` asks for, now reached by making the take honest
        // rather than by exempting the quote.
        // **STILL `Some` AT A PEN, AND THE RETREAT IS WHY.** This field carries the quarry the
        // *retreat* reads (`pen_wariness`) as well as the one the fight reads, and §4.10 ② gave the
        // pen a real retreat on purpose. What the pen loses is the fight alone — `slaughters` below.
        fight: Some((party.clone(), herd_quarry_fight(herd, fauna))),
        // **A PEN SLAUGHTERS** ([`herd_fight_stage`]) — the forecast and the take run one kill arm.
        slaughters: herd_fight_stage(herd, fauna).is_none(),
        // **AND A PEN MAY BE A LARDER** ([`herd_collection`]) — resolved off the same herd, so the
        // preview's quantiser is handed the same collection the turn's is.
        larder: herd_collection(herd, fauna, ONE_WORKER, per_worker_biomass_capacity).is_infinite(),
        // **A camp kill is the CALLER's fact** (where the herd stands against the band), so the
        // forecast starts as a posted one and [`hunt_source_yield_preview`] sets it.
        camp_kill: false,
        // **The TERMS of the take, not a set of answers.** `ceiling_at(floor, improvement)` composes
        // them into exactly what `hunt_take` computes — the herd's own `K` (`herd_capacity`, never
        // the raw field) and the stock the take will find, so the forecast and the take read one
        // herd.
        //
        // # ⛔ BOTH STOCK TERMS ARE NEXT TURN'S, BECAUSE THE TAKE THEY PRICE RUNS AFTER LOGISTICS
        //
        // Every caller resolves this **after** the Population take — the capture publishes a row in
        // the Snapshot stage, the assign-time seed answers a client between turns — so the raw herd
        // is a whole turn stale in *both* terms `take_room` is made of: `biomass` has just been
        // drawn back toward the floor, and `growth_this_turn` is `biomass − biomass_before_regrowth`
        // with the take subtracted after `regrow_biomass` stamped the pair, which on a worked source
        // reads **zero** and switches off the very backstop that pays a herd sitting on its floor.
        // So the pair comes off [`next_turns_quarry`] — the same private regrown clone
        // [`hunt_crew_take_curve`] resolves against, and the first step of the loop
        // [`project_realized_hunt`] runs — and the row's `actual`, its `realized` headline and the
        // crew curve beside it are three readings of one turn rather than two frames.
        biomass: quarry.biomass,
        carrying_capacity: herd_capacity(herd, fauna),
        growth: quarry.growth_this_turn(),
        // What one unit of this herd's biomass is worth, in both currencies — the species' vector,
        // resolved once for the whole forecast.
        per_biomass_yield: hunt_yield.apply(ONE_UNIT_OF_BIOMASS, output_multiplier),
        // **EVERY rung is drawn down** — there is a standing stock to stop short of at all three,
        // which is the whole of what a floor decides. The pen's exemption is retired.
        managed_production: None,
        // The Corral rung's PAYOFF (`corralYield`) projected for a still-un-penned herd: the pen's
        // **sustained MSY** on the improved (pen) ecology — the long-run rate that shows the
        // Sustain < Tame < Corral ladder. Same `biomass_before_regrowth` basis and
        // `carrying_capacity` the wild `ceiling` closure uses, so the ONLY difference from Sustain is
        // the pen ecology's boosted `r`. **The actual pen take is now the ordinary escapement draw**,
        // which at the settled operating point is exactly this — quote and payout are one number
        // again rather than two shapes that happened to coincide.
        managed_yield: hunt_yield.apply(pen_msy_biomass, output_multiplier),
        // The Tame rung's PAYOFF (the pastoral analog of `managed_yield` above): the pastoral
        // **sustained MSY** — what a Sustain hunt pays once this herd is tamed — projected for a
        // still-wild herd on the same basis as Sustain, so the only difference is the pastoral `r`.
        // `ceiling_tame` is the during-building dip; this is the `→ +Y` the client renders. A wild
        // herd whose species never tames (`wild` ceiling) reads its wild MSY here, which is fine — the
        // client only surfaces it on the Tame affordance, hidden on a non-tameable herd.
        // **A herd past the pastoral rung advertises NO Tame payoff.** This is an *affordance*
        // readout, not a payout — which rung the client may still offer — so it survives the managed
        // harvest's retirement unchanged: a penned herd cannot be tamed, and quoting what taming
        // would have paid on ground you have already fenced is an offer that is not on the table.
        pastoral_yield: if herd.is_corralled() {
            NO_PASTORAL_YIELD
        } else {
            hunt_yield.apply(pastoral_msy_biomass, output_multiplier)
        },
        // **The biomass both quotes above are the conversion of** — stated once and handed over, so
        // the material account (which has no currency to scale off on an inedible species) reads the
        // *same* harvest the food quote does rather than a second `sustainable_yield` call.
        managed_yield_biomass: pen_msy_biomass,
        pastoral_yield_biomass: pastoral_msy_biomass,
        // **The standing half, off the SAME next-turn herd every stock term above comes from** —
        // so the quote and the payout read one head count, exactly as they read one biomass. It is
        // a *flat* per-turn figure and every take-sizing expression is blind to it; see the field.
        standing_commitment: herd.standing_output_fraction,
        standing_provisions: herd_standing_provisions(&quarry, fauna) * output_multiplier,
    }
}

/// **THE SUSTAINED MSY, IN BIOMASS, A HERD PAYS AT A RUNG'S BLOCK** - the one expression behind the
/// forecast's `managed_yield` / `pastoral_yield` and the wire's `rungQuotes[].foodYield`, struck on
/// the same `biomass_before_regrowth` basis and `carrying_capacity` as the wild ceiling, so the only
/// difference between two blocks is the rung's own ecology. `Wild` is the herd's current ecology.
/// The chief's build proposals read it for what a finished Tame or Corral adds to the larder.
pub fn herd_msy_biomass_at(herd: &Herd, fauna: &FaunaConfig, payoff: HerdPayoff) -> f32 {
    let ecology = match payoff {
        HerdPayoff::Pen => pen_ecology_for(herd, fauna),
        HerdPayoff::Pastoral => pastoral_ecology_for(herd, fauna),
        HerdPayoff::Wild => herd_ecology(herd, fauna),
    };
    sustainable_yield(
        herd.biomass_before_regrowth,
        herd.carrying_capacity,
        &ecology,
    )
}

/// One turn's positive logistic regrowth increment (>= 0) for a group of `biomass`
/// toward `cap`. The healthy branch of `net_biomass_delta`. Also the forage patch's
/// regrowth curve (`forage::regrow_patch`) — plants have no Allee crash, so a depleted
/// patch always recovers via this branch (see `forage.rs`).
pub(crate) fn logistic_regrowth(biomass: f32, cap: f32, regrowth_rate: f32) -> f32 {
    if cap <= 0.0 || biomass <= 0.0 {
        return 0.0;
    }
    (regrowth_rate * biomass * (1.0 - biomass / cap)).max(0.0)
}

/// One turn of **reseeding pure-logistic regrowth**: the new biomass a plant stock at `biomass`
/// reaches, growing toward `cap` at `regrowth_rate`, after first being lifted to a **reseed floor**
/// (`reseed_floor_fraction × cap`).
///
/// The single source of the plant regrowth curve, shared by `forage::regrow_patch` (the human-edible
/// stock) and `graze::regrow_graze_patch` (the animal-edible one). Plants have **no Allee crash**
/// (that is `net_biomass_delta`, the animal curve), so a depleted patch always recovers. The floor is
/// what makes "always recovers" true rather than merely intended: `logistic_regrowth` returns `0` at
/// `biomass == 0`, so a stock driven to exactly `0` would otherwise stick there forever. The lift is a
/// `max()`, so a healthy stock is untouched; and the floor is kept below `collapse_fraction`, so a
/// stripped patch still reads Collapsing — it just cannot be held at `0`.
pub(crate) fn reseeding_logistic_regrowth(
    biomass: f32,
    cap: f32,
    regrowth_rate: f32,
    reseed_floor_fraction: f32,
) -> f32 {
    let reseeded = biomass.max(reseed_floor_fraction * cap);
    let delta = logistic_regrowth(reseeded, cap, regrowth_rate);
    (reseeded + delta).clamp(0.0, cap)
}

/// Net per-turn biomass change with **critical depensation**. Above the Allee
/// threshold (`collapse_fraction * cap`) the group regrows logistically; below it the
/// group is non-viable and declines by `collapse_rate` of its biomass each turn — an
/// irreversible crash to local extinction even without further hunting (the overhunting
/// point of no return). Also sizes a Sustain/Surplus follow's take (via `.max(0.0)`):
/// a collapsing group yields no surplus.
pub(crate) fn net_biomass_delta(biomass: f32, cap: f32, ecology: &EcologyConfig) -> f32 {
    if cap <= 0.0 || biomass <= 0.0 {
        return 0.0;
    }
    let allee = ecology.collapse_fraction * cap;
    if biomass < allee {
        -(ecology.collapse_rate * biomass)
    } else {
        logistic_regrowth(biomass, cap, ecology.regrowth_rate)
    }
}

/// The most-productive biomass for logistic regrowth is K/2 (the Maximum Sustainable
/// Yield point), where `r·B·(1−B/K)` peaks.
///
/// **Public since slice 8, because it is now the sim's OPERATING POINT and not merely an interior
/// detail of the regrowth curve.** The food-peak floor's escapement point **is**
/// `K · MSY_BIOMASS_FRACTION` — the `floor · carrying_capacity` term [`escapement_ceiling`]
/// *subtracts*, not the take ceiling it returns — so a harvested herd *lives* here (a crew holding
/// that floor settles it at `K/2`), and any test that wants to measure a rung at the point a running
/// herd actually stands has to seat against this number. Exporting it is what stops those
/// fixtures from spelling `0.5` by hand and silently drifting if the curve's peak ever moves.
pub const MSY_BIOMASS_FRACTION: f32 = 0.5;

/// **CONSTANT ESCAPEMENT** — the biomass standing above a floor, and therefore the whole take
/// ceiling on **both** food webs (`docs/plan_harvest_floor.md` §1): a take is
/// `min(crew throughput, escapement_ceiling(floor, B, K))`, and the floor is the only thing a stance
/// (later, a labor assignment) contributes to it.
///
/// **`r`-INDEPENDENT, which is the property that makes it the right shape** — and is why this
/// function takes no [`EcologyConfig`]. Unlike MSY (`r·K/4`, [`sustainable_yield`]) the answer does
/// not depend on how fast the stock breeds, so a take can no longer be a *rate* that outruns the
/// standing stock, and *"where do I stop"* stops being a question about the growth curve. The sim
/// already harvests a penned herd exactly this way — the retired `pen_yield_biomass` was this very
/// ceiling with the floor nailed to [`MSY_BIOMASS_FRACTION`]; this is that rule generalised to a
/// floor the caller names.
///
/// The answer is `≤ biomass` for any `floor_fraction ≥ 0`, so a caller's standing-stock clamp can
/// never bind — keep such clamps as belt-and-braces, not as load-bearing terms.
pub fn escapement_ceiling(floor_fraction: f32, biomass: f32, carrying_capacity: f32) -> f32 {
    (biomass - floor_fraction * carrying_capacity).max(0.0)
}

/// **WHAT A CREW MAY ACTUALLY TAKE THIS TURN** — [`escapement_ceiling`], or the share of this turn's
/// growth the player's own floor says they were willing to take, **whichever is larger**.
///
/// # ⛔ WHY THE ESCAPEMENT ROOM ALONE WAS NOT ENOUGH
///
/// The floor is a fraction of `K`, and **a rung raises `K`** — a tamed herd's `pastoral_density`, a
/// sown field's `field_capacity_gain`. So `floor · K` climbs while the stock does not, and a source
/// standing *exactly* on its floor when a build starts is pushed **below** it by its own
/// improvement. Measured on an aurochs tame begun on the floor (`stance_probe`'s
/// `probe_the_tame_floor_squeeze`): the room reached zero on turn 6 at one herder, turn 3 at four and
/// turn 2 at eight — **more hands made it worse** — and because the build's own gate reads this same
/// room, the tame then stalled and **never completed at any crew size**.
///
/// # THE BACKSTOP IS THE FLOOR ITSELF, NOT A NEW DIAL
///
/// `growth × (1 − floor)`: **you keep the share of the growth you were willing to take.** The dial
/// the player already set governs it, so there is nothing new to tune and nothing new to validate
/// beyond [`crate::components::floor_is_valid`]'s existing bound.
///
/// It is what makes the two degenerate ends survive **without a special case**:
/// - `floor = 1.0` → `× 0` → the backstop pays **nothing**, so *"leave the whole source standing"*
///   keeps meaning exactly that — at the take **and** at the build gate, continuously rather than by
///   a branch. This is the property `a_full_floor_takes_nothing_and_refuses_the_build` pins.
/// - `floor = 0` → the room is the whole stock and the `max` never selects the backstop.
///
/// **It is NOT a second definition of the take.** The build's eligibility reads this same number
/// (`systems::labor`'s `source_is_workable`), which is what makes *"a legal build target that yields
/// nothing"* unrepresentable rather than merely avoided — and keeps it that way if either term is
/// retuned.
///
/// `growth` is the source's **realized** growth this turn, not a projection: Logistics regrows
/// before Population takes, so by take time it has already happened
/// ([`Herd::growth_this_turn`]). A negative or absent growth contributes nothing.
pub fn take_room(floor_fraction: f32, biomass: f32, carrying_capacity: f32, growth: f32) -> f32 {
    escapement_ceiling(floor_fraction, biomass, carrying_capacity)
        .max(growth_share(floor_fraction, growth))
}

/// **THE SHARE OF THIS TURN'S GROWTH THE FLOOR LEAVES TAKEABLE** — `growth × (1 − floor)`, floored at
/// zero on both terms. Split out from [`take_room`] so the one sentence the model is
/// (*"you keep the share of the growth you were willing to take"*) has a name, and so the
/// `floor = 1.0 → 0` identity is testable on its own.
pub fn growth_share(floor_fraction: f32, growth: f32) -> f32 {
    growth.max(0.0) * (WHOLE_STOCK - floor_fraction.clamp(0.0, WHOLE_STOCK))
}

/// **A floor that leaves the WHOLE stock standing** — the top of the floor's range, and the value at
/// which [`growth_share`] pays nothing. Named rather than a bare `1.0` because it is the *meaning* of
/// the bound `floor_is_valid` enforces, not an arbitrary clamp.
const WHOLE_STOCK: f32 = 1.0;

/// Max Sustainable Yield ceiling: regrowth evaluated at the most-productive biomass (K/2),
/// so a resource AT carrying capacity still has a positive sustainable harvest (Sustain draws it
/// down to K/2 and holds it there). Below the Allee threshold this is 0 (don't harvest a
/// collapsing resource — inherited from net_biomass_delta's negative branch, clamped). Distinct
/// from net_biomass_delta, which stays the ACTUAL per-turn biomass change used by regrow_biomass.
///
/// **`pub` because a rung-3 source's published `sustainable` is NOT this line.**
/// [`forecast_source_yield`] overwrites it with the turn's own `actual` on a managed source (a pen, a
/// Field), so the one question *"is the number we are reading a steady rate or a drawdown?"* cannot
/// be answered off the wire at the top of either ladder. `core_sim/tests/food_economy_table.rs`
/// answers it by resolving this — the very expression both previews compute before discarding it —
/// against the take, at every rung.
pub fn sustainable_yield(biomass: f32, cap: f32, ecology: &EcologyConfig) -> f32 {
    net_biomass_delta(biomass.min(cap * MSY_BIOMASS_FRACTION), cap, ecology).max(0.0)
}

// **RETIRED: `peak_regrowth`** — the shared MSY-at-unit-capacity helper, whose last caller was the
// plant ladder's config check (`labor_config::peak_regrowth_per_capacity`). That comparison no longer
// needs it: see the gravestone there.

/// **The biggest one-turn regrowth anywhere in a band of standing stock** — the rate a crew has to
/// out-take to descend *through* that band, and the ability half of
/// [`crate::components::take_overdraws`].
///
/// **It is exact, not sampled.** Both webs' curves are logistic above their low-stock branch, so the
/// only interior maximum either can have is the food peak at `MSY_BIOMASS_FRACTION × cap`; every
/// other piece is monotone (a herd's depensation decline falls with biomass, a patch's reseed lift
/// falls with biomass, the logistic rises below the peak), so its maximum sits on an endpoint.
/// Evaluating the three candidates therefore finds the true peak, without the interpolation error the
/// wire's [`crate::snapshot::REGROWTH_CURVE_SAMPLES`] curve carries — that one is a *display*
/// resolution and must not be what a verdict turns on.
///
/// `regrowth_at` is the source's own one-turn biomass delta at a given standing stock, which is why
/// this takes a closure rather than an [`EcologyConfig`]: the plant curve and the animal curve are
/// two different functions, exactly as `snapshot::patch_regrowth_samples` / `herd_regrowth_samples`
/// are.
pub(crate) fn peak_regrowth_between(
    cap: f32,
    low: f32,
    high: f32,
    regrowth_at: impl Fn(f32) -> f32,
) -> f32 {
    if !cap.is_finite() || cap <= 0.0 {
        return 0.0;
    }
    let lo = low.min(high).clamp(0.0, cap);
    let hi = low.max(high).clamp(0.0, cap);
    let peak_stock = MSY_BIOMASS_FRACTION * cap;
    let mut peak = regrowth_at(lo).max(regrowth_at(hi));
    if (lo..=hi).contains(&peak_stock) {
        peak = peak.max(regrowth_at(peak_stock));
    }
    peak
}

/// **The band a take has to cross to reach its floor** — `floor·K` up to the stock standing today,
/// as `(low, high)` for [`peak_regrowth_between`].
///
/// **Anchored at the floor, never below it.** A source already sitting under its floor is handing
/// over nothing; what decides whether the crew will *hold* it there once it grows back is the
/// regrowth at the floor itself, so the band collapses onto `floor·K` rather than reaching down to a
/// stock the crew is not taking from.
pub(crate) fn floor_reach_band(floor: f32, biomass: f32, cap: f32) -> (f32, f32) {
    let floor_stock = floor * cap;
    (floor_stock, biomass.max(floor_stock))
}

/// **THE CURVE THIS HERD IS ON, AT ANY STOCK** — the one place the choice between the two growth
/// models is made, so a reader and the pass that applies it cannot sample different curves.
///
/// **A managed group is immune to the overhunting collapse**: it regrows logistically toward
/// capacity at every stock and never crosses into the depensation crash, where a wild one below its
/// `collapse_fraction` is *losing* biomass. Anything sampling the wild curve for a tamed or penned
/// herd reads a negative where the real answer is positive — which is how the overdraw ⚠ came to fire
/// on a crew that cannot draw its herd down.
///
/// **The per-turn modifiers are NOT here** — [`regrow_biomass`] applies the pen's feed fraction and
/// the abandoned-pastoral gate on top, because those describe *this turn's* keeping rather than the
/// shape of the curve. A forecast sampling the curve at a stock the herd is not standing on has no
/// business assuming either.
pub fn regrowth_delta_at(herd: &Herd, stock: f32, cap: f32, ecology: &EcologyConfig) -> f32 {
    if herd.is_domesticated() {
        logistic_regrowth(stock, cap, ecology.regrowth_rate)
    } else {
        net_biomass_delta(stock, cap, ecology)
    }
}

/// **Can a crew of `workers` hunters draw THIS herd to `floor`, and is that floor below the food
/// peak?** — the animal web's producer of [`SourceYield::overdraws`], and the only thing the Hunt
/// arms (resolved and seeded) publish that flag through.
///
/// `biomass` is the herd's **pre-take** standing stock — what this turn's crew is facing, the same
/// term `sustainable` on the row is computed at.
///
/// **The crew's throughput is `min(carry, reach)`**, the two bounds `hunt_take` itself pays: what the
/// party can haul home ([`hunt_take_workers`]'s haul half) and what it can bring into contact in a
/// turn ([`animals_engaged`] × the retreat's [`HuntingParty::stay_fraction`] × a body). Sizing on
/// carry alone would call a two-hunter party capable of drawing down a herd of fowl it can barely
/// touch — the same error [`hunt_engage_workers`] exists to keep out of the crew counts.
///
/// **The FIGHT is deliberately not a fourth bound.** Its damage accumulates across turns
/// (`project_realized_hunt` resolves it *inside* the loop for exactly that reason), so it has no
/// per-turn rate to compare a regrowth against. Leaving it out can only make the crew look *more*
/// capable, which leaves the ⚠ lit in the cases a fight would have blocked — the same subtractive
/// direction the rest of this predicate runs in.
pub fn hunt_take_overdraws(
    herd: &Herd,
    fauna: &FaunaConfig,
    biomass: f32,
    per_worker_biomass_capacity: f32,
    party: &HuntingParty,
    workers: f32,
    floor: f32,
) -> bool {
    let cap = herd_capacity(herd, fauna);
    let ecology = herd_ecology(herd, fauna);
    // [`NO_HANDS`] short of the product: `0 × NO_CARRY_BOUND` is NaN, and a camp kill's carry is that.
    let carry = if workers <= NO_HANDS {
        NOTHING_COLLECTED
    } else {
        workers * per_worker_biomass_capacity.max(0.0)
    };
    // What the party puts on the ground in a turn: reached, less what breaks off, in biomass —
    // both terms at the herd's **own rung** ([`herd_engage_rate`], [`herd_wariness`]), so the ⚠ is
    // answered against the take that will really be paid. Identities on a wild herd.
    let reach = animals_engaged(workers, herd_engage_rate(herd, fauna, party.drives_known))
        * party.stay_fraction(herd_wariness(herd, fauna))
        * herd.body_mass.max(0.0);
    let (low, high) = floor_reach_band(floor, biomass, cap);
    take_overdraws(
        floor,
        carry.min(reach),
        // **THE HERD'S OWN CURVE** ([`regrowth_delta_at`]), never the wild one by default: a tamed
        // or penned herd below its `collapse_fraction` regrows where a wild one crashes, so the wild
        // sample under-reports the peak and lights the ⚠ on a crew that cannot draw it down.
        peak_regrowth_between(cap, low, high, |stock| {
            regrowth_delta_at(herd, stock, cap, &ecology)
        }),
    )
}

/// Apply one turn of critical-depensation dynamics toward the herd's carrying capacity
/// and refresh its `ecology_phase`. A sub-threshold group declines instead of regrowing;
/// the caller despawns it once it falls below the viability floor.
///
/// **`pub` because every consumer that runs a herd forward on a CLONE has to apply the same
/// regrowth the live `advance_herds` does** — the denial projection (`systems::denial_forecast`),
/// the two projections, and the measurement harness `core_sim/tests/food_economy_table.rs`, which
/// drives the real `systems::hunt_take` turn by turn to read back which bound it hit. Re-deriving the
/// curve at any of those sites would let the estimate drift from the sim, which is the whole reason
/// this is one function.
pub fn regrow_biomass(herd: &mut Herd, fauna: &FaunaConfig) {
    // Capture the pre-regrowth biomass so the Population-stage Sustain take can size its rate against
    // what the herd *was*, not what it grew to this turn (slice 8b — `Herd::biomass_before_regrowth`).
    herd.biomass_before_regrowth = herd.biomass;
    // The predation stamp describes the same turn the pair above does, so it resets with it.
    herd.predator_eaten_this_turn = 0.0;
    herd.predator_eaten_by = None;
    // The herd's OWN ecology + capacity (`herd_ecology` / `herd_capacity`): wild `r` is now
    // **per-species** (fast small game ~0.35, slow megafauna ~0.04), pastoral 0.25, penned 0.90 — the
    // whole husbandry ladder is just this curve run at a different rate.
    let ecology = herd_ecology(herd, fauna);
    let cap = herd_capacity(herd, fauna);
    // A domesticated (managed) group is immune to the overhunting collapse: it always
    // regrows logistically toward capacity and never crosses into the depensation crash.
    // **Through [`regrowth_delta_at`]**, which every reader of the curve shares — the overdraw
    // predicate kept its own copy of this choice and lost the domesticated arm out of it.
    let delta = regrowth_delta_at(herd, herd.biomass, cap, &ecology);
    // **The pen's growth is what the FEED buys.** A penned herd cannot graze, so an unfed one does not
    // grow at all (`docs/plan_corral_managed_population.md` §3.1: *fed → regrow; underfed → shrink*) —
    // its growth scales with the fraction of last turn's feed its keeper actually paid, and
    // `advance_husbandry` then applies the wasting on top. Without this the pen's own `r` = 0.60
    // out-runs the 10%/turn starvation four times over: an "unfed" herd would keep growing, park at
    // `K/2`, and quietly pay its keeper a yield for feed they never bought.
    // `pen_fed_fraction` is 1.0 for every herd that is not penned, so this is inert elsewhere.
    let delta = delta * herd.pen_fed_fraction.clamp(0.0, PEN_FULLY_FED);
    // **RETIRED: the totally-abandoned-pastoral growth freeze.** An owned, unfenced herd whose
    // keeping went wholly unmet last turn used to have its growth zeroed outright, so the shed could
    // drive it to the extinction floor.
    //
    // **A HERD'S GROWTH IS A FACT ABOUT THE LAND IT STANDS ON, NOT ABOUT WHO IS WATCHING IT.**
    // Animals eat and breed whether or not anyone is paid to mind them; the price of not keeping a
    // herd is that it **leaves** (`shed_uncontained_animals`), and that is the whole of it. A second
    // penalty on the same trigger made neglect cost twice and made the two impossible to tune apart.
    // (A feed term may scale this later — a fed pen already does, one line above — but that is a
    // model about fodder, not about labour.)
    //
    // **Going feral survives the deletion, and it is the shed that does it.** A wholly unkept herd is
    // short by its whole demand, so the shed takes `pastoral_escape_fraction` of the herd every turn
    // past the grace — which outruns the pastoral growth curve at every biomass, so the herd runs
    // down to nothing and `advance_husbandry` clears its ownership on shed-to-zero. There is no leaky
    // equilibrium for the freeze to have been protecting against; the numbers are in
    // `tests/fauna_husbandry.rs`'s `probe_the_abandoned_herds_fate`.
    herd.biomass = (herd.biomass + delta).clamp(0.0, cap);
    herd.refresh_ecology_phase(fauna);
}

fn to_entry(herd: &Herd, ladder: &LadderConfig) -> HerdTelemetryEntry {
    HerdTelemetryEntry {
        id: herd.id.clone(),
        label: herd.label.clone(),
        species: herd.species.clone(),
        size_class: herd.size_class.as_str().to_string(),
        // All fauna are huntable in Phase B; Phase C/D may differentiate.
        huntable: true,
        ecology_phase: herd.ecology_phase.as_str().to_string(),
        // **The wire keeps the 0..1 fraction; the source keeps ONE position.** Read off the
        // standing (`Herd::rung_fraction`), so a tamed herd reads exactly `1.0` beside an
        // `is_domesticated()` that is already true — and the pen reads `0` until its fence closes,
        // because `animal:pen` is `on_completion` and its credit is zero while it builds.
        domestication: herd
            .rung_fraction(ladder.first_rung_with(SourceKind::Herd, RungTrait::Domesticated)),
        corralled: herd.is_corralled(),
        corral_progress: herd
            .rung_fraction(ladder.first_rung_with(SourceKind::Herd, RungTrait::Enclosed)),
        position: herd.position(),
        biomass: herd.biomass,
        route_length: herd.route_length() as u32,
        next_position: herd.next_position(),
    }
}

/// Radius (hexes) of the neighbourhood `build_route` searches to pull a migratory anchor onto the
/// most fertile nearby ground (Grazing 2b-i §4.1). Small — a local nudge that shifts the anchor onto
/// grass without redrawing the spiral's shape.
const ANCHOR_FERTILITY_SCAN_RADIUS: u32 = 1;

/// Hex radius around a seed suitable-tile within which a migratory herd's loiter anchors are drawn —
/// its regional **home range** (`build_migratory_route`). Big enough to give the herd a real
/// migration circuit across a biome patch, small enough to keep it *in* one region rather than
/// scattered map-wide.
const MIGRATORY_HOME_RANGE_RADIUS: u32 = 12;

/// Minimum hex spacing between chosen migratory anchors, so they are distinct loiter patches rather
/// than adjacent tiles (`build_migratory_route`).
const MIGRATORY_ANCHOR_MIN_SPACING: u32 = 3;

/// The fewest distinct anchors a migratory route may have (mirrors `build_route`'s own `< 3` floor):
/// below this the herd falls back to the seed-centred spiral, which guarantees ≥3 or `None`.
const MIGRATORY_MIN_ANCHORS: usize = 3;

/// Long migratory route: a jittered spiral of `steps` waypoints around `origin`, keeping only land
/// tiles and **biasing each anchor onto fertile ground** so the route connects pasture (2b-i §4.1).
/// Returns `None` if fewer than 3 distinct points land.
///
/// Fertility is read **directly from `graze_config.capacity_by_biome`** for each tile's terrain, NOT
/// from the live `GrazeRegistry`: `build_route` runs inside `spawn_initial_herds`, which is ordered
/// **before** `spawn_initial_graze` in the Startup chain, so no graze patches exist yet. The bias is
/// deterministic (a pure argmax over the neighbourhood — no extra RNG draw).
#[allow(clippy::too_many_arguments)]
fn build_route(
    origin: UVec2,
    width: u32,
    height: u32,
    registry: &TileRegistry,
    tiles: &Query<&Tile>,
    graze_config: &GrazeConfig,
    rng: &mut SmallRng,
    steps: u32,
) -> Option<Vec<UVec2>> {
    let mut points = Vec::new();
    let radius = rng.gen_range(4..=12) as f32;
    let mut angle = rng.gen_range(0.0..TAU);
    for _ in 0..steps {
        let dx = angle.cos() * radius;
        let dy = angle.sin() * radius;
        angle = (angle + rng.gen_range(0.4..=1.2)) % TAU;
        let candidate = clamp_to_grid(
            origin.x as i32 + dx.round() as i32,
            origin.y as i32 + dy.round() as i32,
            width,
            height,
        );
        if let Some(pos) = candidate {
            // Shift the spiral point onto the richest pasture in its immediate neighbourhood, so a
            // migratory herd loiters where the grass is.
            if let Some(anchor) =
                most_fertile_land_near(pos, registry, tiles, graze_config, width, height)
            {
                if points.last().copied() != Some(anchor) {
                    points.push(anchor);
                }
            }
        }
    }
    if points.len() < 3 {
        None
    } else {
        Some(points)
    }
}

/// The host-biome-suitable tiles for `def`: the union of the pre-bucketed [`FoodModule`] lists for
/// each of its `host_biomes` keys, restored to global (y, x) scan order (each bucket is already in
/// scan order, but concatenating disjoint buckets is not). Empty when the map hosts none of the
/// species' biomes — the graceful-fallback case `build_migratory_route` handles.
pub(crate) fn suitable_tiles_for(
    def: &SpeciesDef,
    suitable_by_module: &BTreeMap<FoodModule, Vec<UVec2>>,
) -> Vec<UVec2> {
    let mut out: Vec<UVec2> = Vec::new();
    for module in FoodModule::VARIANTS {
        if def.hosts_biome(module.as_str()) {
            if let Some(bucket) = suitable_by_module.get(&module) {
                out.extend_from_slice(bucket);
            }
        }
    }
    out.sort_by_key(|p| (p.y, p.x));
    out
}

/// Build a migratory herd's route so its loiter **anchors** sit on tiles suitable for its species
/// (`module_at ∈ host_biomes`), drawn from a regional home range, with the migration legs crossing
/// whatever less-suitable ground lies between. The sim's Loiter↔Migrate machine steps through the
/// anchors in order, so placing them on suitable patches is the whole mechanic — no movement-code
/// change. Guaranteed to return a route of ≥3 anchors, or `None` only where `build_route` would.
///
/// `suitable` is the precomputed host-biome tile slice for THIS species (see [`suitable_tiles_for`]).
/// Determinism: only the passed seeded `rng`, no `HashMap`/`HashSet` iteration, every tie broken by
/// an explicit `(y, x)` key — mirroring `build_route` / `spawn_short_range_game`.
#[allow(clippy::too_many_arguments)]
pub(crate) fn build_migratory_route(
    base: UVec2,
    width: u32,
    height: u32,
    registry: &TileRegistry,
    tiles: &Query<&Tile>,
    graze_config: &GrazeConfig,
    suitable: &[UVec2],
    seed_tile: SeedTile,
    rng: &mut SmallRng,
    steps: u32,
    wrap: bool,
) -> Option<Vec<UVec2>> {
    // 1. No host-biome tiles on this map: fall back to the start-anchored spiral so the species
    //    still spawns somewhere rather than vanishing.
    if suitable.is_empty() {
        return build_route(
            base,
            width,
            height,
            registry,
            tiles,
            graze_config,
            rng,
            steps,
        );
    }
    // 2. Seed the home range on a random suitable tile.
    let seed = match seed_tile {
        SeedTile::Drawn => suitable[rng.gen_range(0..suitable.len())],
        SeedTile::At(tile) => tile,
    };
    // 3. The regional home range: suitable tiles within `MIGRATORY_HOME_RANGE_RADIUS` of the seed
    //    (which is always in the pool, its own distance being 0).
    let pool: Vec<UVec2> = suitable
        .iter()
        .copied()
        .filter(|&tile| {
            hex_distance_wrapped(seed, tile, width, wrap) <= MIGRATORY_HOME_RANGE_RADIUS
        })
        .collect();
    // 4. Too few suitable patches nearby to form a circuit: a biome-blind spiral, but centred on the
    //    in-biome seed so the herd is at least in/near its range.
    if pool.len() < MIGRATORY_MIN_ANCHORS {
        return build_route(
            seed,
            width,
            height,
            registry,
            tiles,
            graze_config,
            rng,
            steps,
        );
    }
    // 5. Greedily pick spaced-out anchors from the shuffled pool, `seed` first (so it is anchor #0).
    let mut shuffled = pool;
    shuffled.shuffle(rng);
    let mut accepted = vec![seed];
    for tile in shuffled {
        if accepted.len() as u32 >= steps {
            break;
        }
        if accepted
            .iter()
            .all(|&a| hex_distance_wrapped(a, tile, width, wrap) >= MIGRATORY_ANCHOR_MIN_SPACING)
        {
            accepted.push(tile);
        }
    }
    if accepted.len() < MIGRATORY_MIN_ANCHORS {
        return build_route(
            seed,
            width,
            height,
            registry,
            tiles,
            graze_config,
            rng,
            steps,
        );
    }
    // 6. Order the anchors into a walkable circuit by nearest-neighbour chaining from `seed`, so
    //    consecutive migration legs stay short rather than teleporting across the home range.
    Some(order_anchors_nearest_neighbor(accepted, seed, width, wrap))
}

/// Order `anchors` into a walkable circuit by nearest-neighbour chaining starting from `start`:
/// repeatedly append the nearest not-yet-chained anchor (wrap-aware hex distance; ties by `(y, x)`
/// ascending for determinism). `start` is guaranteed to be present (it is anchor #0).
fn order_anchors_nearest_neighbor(
    anchors: Vec<UVec2>,
    start: UVec2,
    width: u32,
    wrap: bool,
) -> Vec<UVec2> {
    let mut remaining = anchors;
    let start_idx = remaining.iter().position(|&a| a == start).unwrap_or(0);
    let mut ordered = Vec::with_capacity(remaining.len());
    ordered.push(remaining.remove(start_idx));
    while !remaining.is_empty() {
        let current = *ordered.last().expect("ordered is seeded with start");
        let mut best_idx = 0usize;
        let mut best_key = (u32::MAX, u32::MAX, u32::MAX);
        for (i, &cand) in remaining.iter().enumerate() {
            let key = (
                hex_distance_wrapped(current, cand, width, wrap),
                cand.y,
                cand.x,
            );
            if key < best_key {
                best_key = key;
                best_idx = i;
            }
        }
        ordered.push(remaining.remove(best_idx));
    }
    ordered
}

/// The land tile of the highest **graze capacity** (from the config table) within
/// [`ANCHOR_FERTILITY_SCAN_RADIUS`] of `center` — the fertile-anchor argmax `build_route` uses. Ties
/// resolve by `hex_range_tiles` scan order (deterministic). `None` only when no tile in the
/// neighbourhood is land. Uses `wrap = false` to match `build_route`'s clamp-based spiral geometry.
fn most_fertile_land_near(
    center: UVec2,
    registry: &TileRegistry,
    tiles: &Query<&Tile>,
    graze_config: &GrazeConfig,
    width: u32,
    height: u32,
) -> Option<UVec2> {
    let mut best: Option<(UVec2, f32)> = None;
    for tile in hex_range_tiles(center, ANCHOR_FERTILITY_SCAN_RADIUS, width, height, false) {
        if !is_land_tile(tile, registry, tiles) {
            continue;
        }
        let capacity = tile_terrain(tile, registry, tiles)
            .map(|terrain| graze_config.capacity_for(terrain))
            .unwrap_or(NO_GRAZE_CAPACITY);
        if best
            .map(|(_, best_cap)| capacity > best_cap)
            .unwrap_or(true)
        {
            best = Some((tile, capacity));
        }
    }
    best.map(|(pos, _)| pos)
}

/// The tile's `TerrainType` at `pos`, or `None` off-map. Used to read a tile's graze capacity from
/// the config table at spawn (before the `GrazeRegistry` exists).
fn tile_terrain(
    pos: UVec2,
    registry: &TileRegistry,
    tiles: &Query<&Tile>,
) -> Option<sim_runtime::TerrainType> {
    registry
        .index(pos.x, pos.y)
        .and_then(|entity| tiles.get(entity).ok())
        .map(|tile| tile.terrain)
}

/// Short roaming route for wild game: `steps` waypoints within a small radius of
/// `origin` (radius grows with route length). `steps == 1` yields a single-tile,
/// stationary group (which the client draws with no trail). Returns `None` only if
/// `origin` itself is not land.
pub(crate) fn build_short_route(
    origin: UVec2,
    steps: u32,
    width: u32,
    height: u32,
    registry: &TileRegistry,
    tiles: &Query<&Tile>,
    rng: &mut SmallRng,
) -> Option<Vec<UVec2>> {
    if !is_land_tile(origin, registry, tiles) {
        return None;
    }
    let mut points = vec![origin];
    let target = steps.max(1) as usize;
    if target <= 1 {
        return Some(points);
    }
    // Wander radius scales with route length (big game ~2-3 tiles, small ~1).
    let radius = target.saturating_sub(1).max(1) as i32;
    let max_attempts = target * 4;
    let mut attempts = 0;
    while points.len() < target && attempts < max_attempts {
        attempts += 1;
        let dx = rng.gen_range(-radius..=radius);
        let dy = rng.gen_range(-radius..=radius);
        let Some(pos) = clamp_to_grid(origin.x as i32 + dx, origin.y as i32 + dy, width, height)
        else {
            continue;
        };
        if is_land_tile(pos, registry, tiles) && !points.contains(&pos) {
            points.push(pos);
        }
    }
    Some(points)
}

/// Food module for a tile position, or `None` for water / unclassified tiles.
fn module_at(position: UVec2, registry: &TileRegistry, tiles: &Query<&Tile>) -> Option<FoodModule> {
    let entity = registry.index(position.x, position.y)?;
    let tile = tiles.get(entity).ok()?;
    classify_food_module(tile)
}

fn chebyshev_distance(a: UVec2, b: UVec2) -> u32 {
    let dx = a.x.abs_diff(b.x);
    let dy = a.y.abs_diff(b.y);
    dx.max(dy)
}

fn clamp_to_grid(x: i32, y: i32, width: u32, height: u32) -> Option<UVec2> {
    let max_x = width as i32 - 1;
    let max_y = height as i32 - 1;
    if max_x < 0 || max_y < 0 {
        return None;
    }
    let clamped_x = x.clamp(0, max_x) as u32;
    let clamped_y = y.clamp(0, max_y) as u32;
    Some(UVec2::new(clamped_x, clamped_y))
}

/// Is this tile **salt** water, and is it **fresh** water? The shore predicate's vocabulary, stated
/// once.
///
/// Salt = `WATER` **without** `FRESHWATER`; fresh = `WATER` **with** it. The salt half is exactly
/// the rule `TileWorld::is_ocean` states in `hydrology.rs` (the drainage code's "only the ocean is a
/// sink"), in the same tag vocabulary — a landlocked lake, an inland sea and a navigable river are
/// all `WATER | FRESHWATER` and are therefore *not* ocean.
fn water_kind(tags: TerrainTags) -> (bool, bool) {
    if !tags.contains(TerrainTags::WATER) {
        return (false, false);
    }
    let fresh = tags.contains(TerrainTags::FRESHWATER);
    (!fresh, fresh)
}

/// What kinds of open water `position` borders across its six hex sides, as `(has_salt, has_fresh)`
/// — the **shore predicate** a site rule is tested against
/// ([`crate::fauna_config::SpeciesDef::adjacent_water`]).
///
/// It **reads** the real coastline geometry (the terrain tags worldgen stamped) and never edits
/// terrain, so the sole authority on where the water is stays worldgen's.
fn adjacent_water_kinds(
    position: UVec2,
    width: u32,
    height: u32,
    wrap: bool,
    registry: &TileRegistry,
    tiles: &Query<&Tile>,
) -> (bool, bool) {
    (0..HEX_DIRECTION_COUNT).fold((false, false), |(salt, fresh), dir| {
        let tags = hex_neighbor(position.x, position.y, dir, width, height, wrap)
            .and_then(|(nx, ny)| registry.index(nx, ny))
            .and_then(|entity| tiles.get(entity).ok())
            .map(|tile| tile.terrain_tags)
            .unwrap_or_else(TerrainTags::empty);
        let (neighbor_salt, neighbor_fresh) = water_kind(tags);
        (salt || neighbor_salt, fresh || neighbor_fresh)
    })
}

fn is_land_tile(position: UVec2, registry: &TileRegistry, tiles: &Query<&Tile>) -> bool {
    registry
        .index(position.x, position.y)
        .and_then(|entity| tiles.get(entity).ok())
        .map(|tile| !tile.terrain_tags.contains(TerrainTags::WATER))
        .unwrap_or(false)
}

#[cfg(test)]
mod tests {
    /// **The crowd scales with the target's size** - `close_combat_max x (mass / person)^(1/3)`,
    /// never under one attacker: a wolf about three, a boar four, an aurochs nine, a mammoth
    /// seventeen, a fowl one.
    #[test]
    fn the_crowd_cap_grows_with_the_cube_root_of_the_targets_mass() {
        let fauna = FaunaConfig::builtin();
        let tuning = CombatTuning::default();
        let cap_for = |display: &str| {
            let quarry = fauna.quarry_fight_for(display);
            (tuning.close_combat_max * combat::size_factor(&quarry.profile, &tuning))
                .max(combat::ONE_ATTACKER)
        };
        for (display, expected) in [
            ("Grey Wolf Pack", 3.0),
            ("Wild Boar", 4.0),
            ("Wild Aurochs", 9.0),
            ("Thunder Mammoths", 17.0),
            ("Wild Fowl", 1.0),
        ] {
            let cap = cap_for(display);
            assert!(
                (cap - expected).abs() < 0.5,
                "{display}: cap {cap}, expected about {expected}"
            );
        }
        assert_eq!(
            combat::size_factor(
                &crate::creatures_config::CreaturesConfig::builtin().person(),
                &tuning
            ),
            combat::NEUTRAL_SIZE,
            "a person is the reference size"
        );
    }

    /// The crew terms' target in animals a turn (the rate the crew is sized on).
    fn peak_animal_drop(ceiling: f32, body: f32) -> f32 {
        animals_a_turn(ceiling, body)
    }

    use super::*;
    use crate::fauna_config::ShoreRequirement;
    use crate::ladder_ids::shipped;

    /// **THE ROOM, SPENT BEFORE THE TAKE** — `resolve_hunt_engagement`'s
    /// `reach.min(animals_affordable(ceiling))` written out, in whole bodies.
    ///
    /// The quantiser fixtures below are about [`quantise_animal_take`] alone, so they need the
    /// room-clamped whole count the take feeds it without standing a herd, a party and a fight up
    /// around it. It was `animals_handled` until the pen's separate collection path retired with the
    /// exemption it served (§4.9 item 12b); it is a **test** helper now precisely so no production
    /// path can reach a room clamp that skips the retreat and the fight.
    fn room_clamped(reach: f32, ceiling: f32, body_mass: f32) -> f32 {
        animals_affordable(ceiling, body_mass).min(whole_units(reach.max(0.0)))
    }

    /// **A BAND EDGE IS AN OUTCOME THE RETREAT CAN PRODUCE** — the Thunder Mammoth crew of twenty:
    /// one animal engaged, `0` stays with probability `0.1` and `1` with `0.9`. The `−2σ` edge
    /// (`Φ(−2) ≈ 0.023`, under the `0.1` the lowest outcome carries) is that lowest outcome, and the
    /// `+2σ` edge the highest — never a head count between them.
    #[test]
    fn a_band_edge_is_an_outcome_the_retreat_can_produce() {
        const ONE_MAMMOTH: f32 = 1.0;
        const MAMMOTH_WARINESS: f32 = 0.10;
        const EDGE_SIGMAS: f32 = 2.0;
        /// Tolerance on Φ against its tabulated values — A&S 7.1.26 is good to `1.5e-7`.
        const CDF_TOLERANCE: f32 = 1e-6;
        const PHI_OF_MINUS_TWO: f32 = 0.022_750_132;

        assert!((normal_cdf(0.0) - 0.5).abs() < CDF_TOLERANCE);
        assert!((normal_cdf(-EDGE_SIGMAS) - PHI_OF_MINUS_TWO).abs() < CDF_TOLERANCE);
        assert!((normal_cdf(EDGE_SIGMAS) - (1.0 - PHI_OF_MINUS_TWO)).abs() < CDF_TOLERANCE);

        let outcomes = retreat_outcomes(ONE_MAMMOTH, MAMMOTH_WARINESS);
        let weighted = || {
            outcomes
                .iter()
                .map(|outcome| (outcome.probability, outcome.stayed))
        };
        let rank = |stayed: &f32| *stayed;
        assert_eq!(retreat_band_edge(weighted(), -EDGE_SIGMAS, rank), Some(0.0));
        assert_eq!(
            retreat_band_edge(weighted(), EDGE_SIGMAS, rank),
            Some(ONE_MAMMOTH)
        );
        let mean = retreat_mean(&outcomes, |stayed| stayed);
        assert!((mean - (1.0 - MAMMOTH_WARINESS)).abs() < CDF_TOLERANCE);
    }

    /// **A HUNT'S KILL ARM DEALS ONE DAMAGE DISTRIBUTION, WHATEVER STANDS TO TAKE IT** - the
    /// property [`expected_kill_over_retreat`] resolves the fight once per call on.
    ///
    /// The roll makes the damage a random sum, so the expected kill at `s` standing is
    /// `E[min(D / durability, s)]`, which is **concave in `s`** and never above the clamp of the
    /// mean. Swept over `stayed` at a fixed party the reading must therefore be: (1) never above
    /// `min(D̄, s)`; (2) non-decreasing in `s`, rising by no more than the standing count does (the
    /// clamp has slope at most one); (3) near the mean damage at the sweep's top; (4) for a
    /// slaughter, exactly `min(D̄, s)` (a pen's bodies all go down, no roll). Three arms: a quarry
    /// that fights back, one that does not, and a slaughter.
    ///
    /// ⛔ **This holds only while a hunt fields a SINGLE quarry group.** `combat::resolve_fight`
    /// splits the attackers across a side's contingents by head count; with one quarry contingent the
    /// whole party's damage lands on it at any count.
    #[test]
    fn a_hunts_fight_reads_one_damage_at_every_standing_count() {
        /// The hunters swinging.
        const HUNTERS: f32 = 3.0;
        /// The sweep's top, in animals standing, how far past the mean damage it reaches, and how many
        /// points it is walked in.
        const MOST_STANDING: f32 = 8.0;
        const OVERSHOOT: f32 = 2.0;
        const SWEEP_POINTS: u16 = 64;
        /// A standing count no party here can finish, so the clamp cannot bind.
        const UNCLAMPED: f32 = 10_000.0;
        const EPSILON: f32 = 1e-4;
        /// How near the mean the reading must be where the sweep's top is twice the mean damage:
        /// a concave clamp loses only the mass of the damage's upper tail.
        const NEAR_THE_MEAN: f32 = 0.25;

        let fauna = FaunaConfig::builtin();
        let party = HuntingParty::builtin_equipped();
        let fights_back = fauna.quarry_fight_for("Wild Boar");
        let flees = fauna.quarry_fight_for("Rabbit Warren");
        assert!(
            fights_back.effective_attack() > 0.0 && flees.effective_attack() <= 0.0,
            "fixture: one quarry must fight back ({}) and one must not ({}), or one arm is untested",
            fights_back.effective_attack(),
            flees.effective_attack()
        );
        let reading = |quarry: Option<&QuarryFight>, stayed: f32| {
            resolve_hunt_kill(
                stayed,
                HUNTERS,
                &party,
                quarry,
                DamageLedger::default(),
                HuntDraw::EXPECTED,
            )
            .expected_brought_down
        };
        for (arm, quarry) in [
            ("fights back", Some(&fights_back)),
            ("flees", Some(&flees)),
            ("slaughter", None),
        ] {
            let mean_damage = reading(quarry, UNCLAMPED);
            assert!(mean_damage > 0.0, "{arm}: the party must hurt the quarry");
            let top = MOST_STANDING.max(OVERSHOOT * mean_damage.min(UNCLAMPED / OVERSHOOT));
            let step = top / f32::from(SWEEP_POINTS);
            let mut previous = 0.0;
            for point in 1..=SWEEP_POINTS {
                let stayed = step * f32::from(point);
                let got = reading(quarry, stayed);
                let ceiling = mean_damage.min(stayed);
                assert!(
                    got <= ceiling + EPSILON * ceiling.max(1.0),
                    "{arm}: at {stayed} standing the kill read {got}, above the clamped mean {ceiling}"
                );
                assert!(
                    got + EPSILON >= previous && got - previous <= step + EPSILON,
                    "{arm}: the reading must be non-decreasing and rise no faster than the standing \
                     count ({previous} -> {got} over {step})"
                );
                if quarry.is_none() {
                    assert!(
                        (got - ceiling).abs() <= EPSILON * ceiling.max(1.0),
                        "{arm}: a slaughter takes everything that stands, up to the mean damage"
                    );
                }
                previous = got;
            }
            let target = mean_damage.min(top);
            assert!(
                (previous - target).abs() <= target * NEAR_THE_MEAN,
                "{arm}: at the sweep's top ({top}) the reading {previous} is near the mean {target}"
            );
        }
    }
    use crate::scalar::{scalar_from_f32, scalar_one, scalar_zero};
    use crate::terrain::terrain_definition;
    use sim_runtime::TerrainType;

    // ---- The shore predicate: salt vs fresh --------------------------------------------------

    /// A 3x1 strip `[water, land, land]` whose only water neighbour carries `tags`, plus the
    /// `Query<&Tile>` machinery `adjacent_water_kinds` wants. Returns `(has_salt, has_fresh)` for
    /// the land tile at `(1, 0)`.
    fn adjacent_water_kinds_beside(water: TerrainType) -> (bool, bool) {
        use bevy::ecs::system::SystemState;

        const WIDTH: u32 = 3;
        const HEIGHT: u32 = 1;

        let mut world = World::new();
        let mut tiles = Vec::new();
        for x in 0..WIDTH {
            let terrain = if x == 0 { water } else { TerrainType::Tundra };
            let entity = world
                .spawn(Tile {
                    position: UVec2::new(x, 0),
                    terrain,
                    terrain_tags: terrain_definition(terrain).tags,
                    ..Default::default()
                })
                .id();
            tiles.push(entity);
        }
        let registry = TileRegistry {
            tiles,
            width: WIDTH,
            height: HEIGHT,
        };

        let mut state: SystemState<Query<&Tile>> = SystemState::new(&mut world);
        let query = state.get(&world);
        adjacent_water_kinds(UVec2::new(1, 0), WIDTH, HEIGHT, false, &registry, &query)
    }

    /// **A lake is not a coast.** `InlandSea` is `WATER | FRESHWATER`, so a land tile beside one
    /// reads fresh-but-not-salt and cannot satisfy a `Salt` site rule — the bug that let a Grey Seal
    /// colony haul out on a one-hex freshwater lake. `ContinentalShelf` is `WATER` without
    /// `FRESHWATER` (the ocean) and does satisfy it.
    #[test]
    fn a_salt_shore_rule_rejects_a_lake_and_accepts_the_ocean() {
        let (lake_salt, lake_fresh) = adjacent_water_kinds_beside(TerrainType::InlandSea);
        assert!(!lake_salt, "an inland sea is fresh water, never salt");
        assert!(lake_fresh, "an inland sea is fresh water");
        assert!(
            !ShoreRequirement::Salt.satisfied_by(lake_salt, lake_fresh),
            "a marine forager must not seat itself beside a landlocked freshwater lake"
        );

        let (shelf_salt, shelf_fresh) = adjacent_water_kinds_beside(TerrainType::ContinentalShelf);
        assert!(
            shelf_salt,
            "the continental shelf is the ocean — salt water"
        );
        assert!(!shelf_fresh, "the ocean is not fresh water");
        assert!(
            ShoreRequirement::Salt.satisfied_by(shelf_salt, shelf_fresh),
            "an ocean shore is exactly what a seal colony hauls out on"
        );
    }

    /// Drive the **real** short-range spawn path (`spawn_game_group_at`) `DRAWS` times on a
    /// `boreal_arctic` land tile whose single water neighbour carries `water`, and report which
    /// species it seated.
    ///
    /// A sweep over generated maps cannot prove this: measured over the six standard seeds, a
    /// seal-hosting land tile bordering **only** fresh water is 0–10 tiles against 59–100 salt-shore
    /// ones, and the map-wide game cap seats just 2–3 colonies per map — so the buggy case is a few
    /// percent per seed and the sweep passes on the old predicate by luck. The fixture removes the
    /// luck: here fresh-only shore is the **only** ground on offer.
    fn species_spawned_beside(water: TerrainType) -> std::collections::BTreeSet<String> {
        use bevy::ecs::system::SystemState;

        /// Wide enough that `build_short_route` always finds land for a multi-anchor species, so a
        /// missing species means the site rule dropped it and never that routing failed.
        const SIZE: u32 = 7;
        /// Enough draws that a candidate surviving the filter is seen with overwhelming probability
        /// (the pick is uniform over a handful of candidates).
        const DRAWS: u64 = 200;
        /// The one water hex, orthogonally adjacent to the target below.
        const WATER_TILE: UVec2 = UVec2::new(3, 2);
        /// The land hex under test — its only water neighbour is [`WATER_TILE`].
        const TARGET: UVec2 = UVec2::new(3, 3);

        let mut world = World::new();
        let mut tiles = Vec::new();
        for y in 0..SIZE {
            for x in 0..SIZE {
                let pos = UVec2::new(x, y);
                // Tundra is an explicit `boreal_arctic` arm of `classify_food_module`.
                let terrain = if pos == WATER_TILE {
                    water
                } else {
                    TerrainType::Tundra
                };
                let entity = world
                    .spawn(Tile {
                        position: pos,
                        terrain,
                        terrain_tags: terrain_definition(terrain).tags,
                        ..Default::default()
                    })
                    .id();
                tiles.push(entity);
            }
        }
        let registry = TileRegistry {
            tiles,
            width: SIZE,
            height: SIZE,
        };
        let fauna = FaunaConfig::builtin();

        let mut state: SystemState<Query<&Tile>> = SystemState::new(&mut world);
        let query = state.get(&world);
        (0..DRAWS)
            .filter_map(|draw| {
                let mut rng = SmallRng::seed_from_u64(draw);
                spawn_game_group_at(
                    TARGET,
                    FoodModule::BorealArctic.as_str(),
                    0,
                    &fauna,
                    SIZE,
                    SIZE,
                    false,
                    &registry,
                    &query,
                    &mut rng,
                    shipped::root_standing(shipped::animal()),
                )
                .map(|herd| herd.species)
            })
            .collect()
    }

    /// **The regression: no seal colony on a lakeshore.** Driven through the real spawn path, on a
    /// `boreal_arctic` tile whose only water is an `InlandSea`. Under the pre-fix any-`WATER`
    /// predicate the seal survives the filter and this fails; the `ContinentalShelf` arm is what
    /// keeps it from passing vacuously (the same fixture, salt water, **must** seat seals).
    #[test]
    fn the_spawn_path_seats_seals_on_an_ocean_shore_and_never_on_a_lakeshore() {
        const SEAL: &str = "Grey Seals";

        let beside_ocean = species_spawned_beside(TerrainType::ContinentalShelf);
        assert!(
            beside_ocean.iter().any(|species| species == SEAL),
            "the fixture must be able to seat a seal at all, or the lakeshore assertion proves \
             nothing — got {beside_ocean:?}"
        );

        let beside_lake = species_spawned_beside(TerrainType::InlandSea);
        assert!(
            !beside_lake.iter().any(|species| species == SEAL),
            "a seal colony hauled out beside a landlocked freshwater lake — the shore rule must \
             read SALT water, not any water; got {beside_lake:?}"
        );
        assert!(
            !beside_lake.is_empty(),
            "the lakeshore tile must still host the biome's other game, or the filter is dropping \
             everything rather than just the marine forager"
        );
    }

    /// The freshwater species are **unaffected** by the lake case — the Silt Catfish rides `Any` and
    /// must keep its pre-split behaviour exactly, and a hypothetical `Fresh` species wants the lake.
    #[test]
    fn fresh_and_any_shore_rules_are_satisfied_by_a_lake() {
        let (salt, fresh) = adjacent_water_kinds_beside(TerrainType::InlandSea);
        assert!(ShoreRequirement::Any.satisfied_by(salt, fresh));
        assert!(ShoreRequirement::Fresh.satisfied_by(salt, fresh));
        assert!(ShoreRequirement::None.satisfied_by(salt, fresh));
    }

    /// A tile with no water at all satisfies nothing but `None` — including `Any`, which is the
    /// state the pre-split `requires_adjacent_water: true` expressed.
    #[test]
    fn a_dry_site_satisfies_only_the_absent_rule() {
        let (salt, fresh) = adjacent_water_kinds_beside(TerrainType::Tundra);
        assert!(!salt);
        assert!(!fresh);
        assert!(ShoreRequirement::None.satisfied_by(salt, fresh));
        for requirement in [
            ShoreRequirement::Any,
            ShoreRequirement::Salt,
            ShoreRequirement::Fresh,
        ] {
            assert!(
                !requirement.satisfied_by(salt, fresh),
                "{} must not be satisfied by dry ground",
                requirement.as_str()
            );
        }
    }

    #[test]
    fn ecology_phase_string_roundtrips() {
        for phase in [
            EcologyPhase::Thriving,
            EcologyPhase::Stressed,
            EcologyPhase::Collapsing,
        ] {
            assert_eq!(EcologyPhase::from_key(phase.as_str()), phase);
        }
    }

    #[test]
    fn ecology_phase_from_unknown_key_defaults_thriving() {
        assert_eq!(EcologyPhase::from_key(""), EcologyPhase::Thriving);
        assert_eq!(EcologyPhase::from_key("bogus"), EcologyPhase::Thriving);
    }

    #[test]
    fn roam_state_string_roundtrips() {
        for roam in [
            RoamState::GrazeWander,
            RoamState::Loiter { turns_left: 7 },
            RoamState::Migrate,
        ] {
            let restored = RoamState::from_mode(roam.mode_key(), roam.loiter_turns_left());
            assert_eq!(restored, roam);
        }
    }

    #[test]
    fn size_class_string_roundtrips() {
        for size in [SizeClass::Small, SizeClass::Big, SizeClass::Migratory] {
            assert_eq!(SizeClass::from_key(size.as_str()), size);
        }
    }

    // ---- Herder-requirement hysteresis -----------------------------------------------------

    /// A managed herd fixture with `body_mass == 1` (so `biomass == head count`) and an owner, so
    /// `stabilize_herders_needed` treats it as managed.
    fn managed_herd_with_heads(heads: f32) -> Herd {
        let mut herd = Herd::new(
            "aurochs_test".to_string(),
            "Wild Aurochs".to_string(),
            SizeClass::Big,
            vec![UVec2::new(1, 1)],
            heads,
            10_000.0,
            0.05,
            0.09,
            // body_mass: one animal per unit biomass
            1.0,
            shipped::root_standing(shipped::animal()),
        );
        herd.owner = Some(FactionId(1));
        herd
    }

    /// **The raw keeper count the ladder would answer** for this herd at `animals_per_herder` — the
    /// one definition (`raw_herders_needed`), reached without an ECS world so the hysteresis tests
    /// can exercise the real number rather than a second `ceil` of their own.
    fn raw_for(herd: &Herd, animals_per_herder: f32) -> u32 {
        LadderConfig::builtin()
            .rung(shipped::animal_pen())
            .upkeep_crew_needed(herd_keeper_loads(
                herd.biomass,
                herd.body_mass,
                animals_per_herder,
            ))
    }

    /// The core anti-flicker property: a managed herd whose head count breathes ±1 across an
    /// `animals_per_herder` boundary reports a STABLE `herders_needed` once bumped up — it does not
    /// drop back on a one-animal dip. A herd at `animals_per_herder = 12` (the aurochs' retired value) near 12 head.
    #[test]
    fn herder_requirement_is_stable_across_a_one_animal_oscillation() {
        const APH: f32 = 12.0;
        const BAND: f32 = APH * 0.25; // the shipped default deadband, in animals
        let mut herd = managed_herd_with_heads(13.0);
        // First stabilized turn seeds the raw ceil: ceil(13 / 12) = 2.
        assert_eq!(
            herd.stabilize_herders_needed(raw_for(&herd, APH), APH, BAND),
            2
        );
        // Now oscillate 13 → 11 → 12 → 13 (the lumpy Sustain kill): it must HOLD at 2 the whole way,
        // never flickering back to 1.
        for heads in [11.0_f32, 12.0, 13.0, 11.0, 13.0] {
            herd.biomass = heads;
            assert_eq!(
                herd.stabilize_herders_needed(raw_for(&herd, APH), APH, BAND),
                2,
                "held at 2 through the ±1 oscillation at {heads} head",
            );
        }
    }

    /// A herd that genuinely GROWS past the boundary bumps the requirement up **immediately** —
    /// under-herding is harmful, so it responds at once.
    #[test]
    fn herder_requirement_rises_immediately_on_real_growth() {
        const APH: f32 = 12.0;
        const BAND: f32 = APH * 0.25;
        let mut herd = managed_herd_with_heads(12.0);
        assert_eq!(
            herd.stabilize_herders_needed(raw_for(&herd, APH), APH, BAND),
            1
        ); // ceil(12/12) = 1
        herd.biomass = 25.0; // clearly a third herder's worth (ceil(25/12) = 3)
        assert_eq!(
            herd.stabilize_herders_needed(raw_for(&herd, APH), APH, BAND),
            3
        );
    }

    /// The requirement drops only after a CLEAR fall — past the lower rung's ceiling by more than the
    /// deadband — not on a one-animal dip.
    #[test]
    fn herder_requirement_drops_only_after_a_clear_fall() {
        const APH: f32 = 12.0;
        const BAND: f32 = APH * 0.25; // 3 animals
        let mut herd = managed_herd_with_heads(20.0);
        assert_eq!(
            herd.stabilize_herders_needed(raw_for(&herd, APH), APH, BAND),
            2
        ); // ceil(20/12) = 2
           // Just below the 1-herder ceiling (12) but within the deadband: 10 > 12 − 3 = 9 → HOLD at 2.
        herd.biomass = 10.0;
        assert_eq!(
            herd.stabilize_herders_needed(raw_for(&herd, APH), APH, BAND),
            2
        );
        // Below the deadband floor (≤ 9): a genuine drop → step down to ceil(8/12) = 1.
        herd.biomass = 8.0;
        assert_eq!(
            herd.stabilize_herders_needed(raw_for(&herd, APH), APH, BAND),
            1
        );
    }

    /// A wild herd isn't yours to maintain — it stays `0`, and `herd_herders_needed` reads `0`.
    #[test]
    fn a_wild_herd_needs_no_herders() {
        const APH: f32 = 12.0;
        let mut herd = managed_herd_with_heads(50.0);
        herd.owner = None; // wild again
        assert_eq!(
            herd.stabilize_herders_needed(raw_for(&herd, APH), APH, APH * 0.25),
            0
        );
        assert_eq!(herd.herders_needed, 0);
    }

    /// **`wariness 0` is an EXACT identity that consumes no randomness** — the property the whole
    /// slice rests on, asserted rather than assumed. Observationally: the answer cannot depend on the
    /// seed, because no draw is made. If someone "simplifies" the early return into a
    /// `gen_bool(0.0)`, the values still match but the stream advances, and every downstream draw in
    /// the turn shifts — a corruption no yield assertion would catch.
    #[test]
    fn zero_wariness_never_draws_and_never_changes_the_take() {
        for engaged in [1.0, 2.0, 17.0, 300.0] {
            for seed in [0, 1, u64::MAX, 0x5EED_1234_5678_9ABC] {
                assert_eq!(
                    animals_that_stay(engaged, 0.0, HuntDraw::Seeded(seed)),
                    engaged,
                    "wariness 0 must return the engaged count untouched, for any seed"
                );
            }
        }
    }

    /// **A pen and a plant have no engagement stage, so they have no retreat either.** An infinite
    /// engagement passes through at any wariness — and must, since iterating it would not terminate.
    #[test]
    fn an_unbounded_engagement_has_nothing_to_retreat_from() {
        for wariness in [0.0, 0.5, 1.0] {
            assert_eq!(
                animals_that_stay(f32::INFINITY, wariness, HuntDraw::Seeded(7)),
                f32::INFINITY,
                "a source with no engagement stage cannot retreat"
            );
        }
    }

    /// **The draw is deterministic in its seed and bounded by the engagement** — the two halves of
    /// "unpredictable to the player, reproducible for the sim". Paired with a liveness assertion,
    /// because a retreat stage that always returned `engaged` would also satisfy the bound.
    #[test]
    fn the_retreat_draw_is_seeded_bounded_and_actually_bites() {
        const ENGAGED: f32 = 200.0;
        for seed in [1_u64, 99, 4242] {
            let once = animals_that_stay(ENGAGED, 0.5, HuntDraw::Seeded(seed));
            assert_eq!(
                once,
                animals_that_stay(ENGAGED, 0.5, HuntDraw::Seeded(seed)),
                "the same seed must reproduce the same retreat"
            );
            assert!(
                (0.0..=ENGAGED).contains(&once),
                "the retreat cannot invent or destroy engaged animals: {once}"
            );
        }
        // Liveness: at wariness 1 every engaged animal breaks off, so the stage is genuinely wired.
        assert_eq!(animals_that_stay(ENGAGED, 1.0, HuntDraw::Seeded(3)), 0.0);
        // ...and it is not merely all-or-nothing at the midpoint.
        let half = animals_that_stay(ENGAGED, 0.5, HuntDraw::Seeded(11));
        assert!(
            half > 0.0 && half < ENGAGED,
            "a mid wariness must leave some and take some: {half}"
        );
    }

    /// **`wariness 0` has no spread to quantile either** — the retreat's half of the degenerate
    /// identity (`docs/plan_hunt_through_combat.md` §6.4). At every quantile the forecast reads the
    /// engaged count *untouched*, which is what makes the shipped range a point and
    /// `forecast == actual` an exact identity rather than an approximation.
    ///
    /// **This is the sensitive guard.** The end-to-end wire test reads the take after the
    /// whole-animal quantiser, which absorbs a small perturbation; nothing rounds here.
    #[test]
    fn zero_wariness_has_no_spread_for_the_forecast_to_report() {
        for engaged in [1.0, 2.0, 17.0, 300.0] {
            for sigmas in [-3.0_f32, -2.0, 0.0, 2.0, 3.0] {
                assert_eq!(
                    animals_that_stay(engaged, 0.0, HuntDraw::Quantile { sigmas }),
                    engaged,
                    "wariness 0 must return the engaged count untouched at every quantile"
                );
            }
        }
    }

    /// **The retreat's quantile IS the binomial the live draw samples** — its mean matches the
    /// draw's mean over many seeds, and the band widens with `sigmas` and never leaves the support.
    /// Paired with the liveness half, because a quantile stuck at `engaged` would satisfy the
    /// ordering alone.
    #[test]
    fn the_retreat_quantile_tracks_the_draw_it_replaces() {
        const ENGAGED: f32 = 400.0;
        const WARINESS: f32 = 0.25;
        const SEEDS: u32 = 200;

        let expected = animals_that_stay(
            ENGAGED,
            WARINESS,
            HuntDraw::Quantile {
                sigmas: combat::EXPECTED_STRIKES,
            },
        );
        assert!(
            expected > 0.0 && expected < ENGAGED,
            "liveness: a mid wariness must leave some and take some: {expected}"
        );
        let drawn: f32 = (0..SEEDS)
            .map(|seed| animals_that_stay(ENGAGED, WARINESS, HuntDraw::Seeded(u64::from(seed))))
            .sum::<f32>()
            / SEEDS as f32;
        // Within a tenth of a standard deviation of the mean at this sample size — a band on the
        // *distribution*, not a hand-picked tolerance.
        let deviation = (ENGAGED * WARINESS * (1.0 - WARINESS)).sqrt();
        assert!(
            (drawn - expected).abs() < deviation,
            "the quantile's mean {expected} must track the draw's mean {drawn} (σ {deviation})"
        );

        let narrow = animals_that_stay(ENGAGED, WARINESS, HuntDraw::Quantile { sigmas: 1.0 })
            - animals_that_stay(ENGAGED, WARINESS, HuntDraw::Quantile { sigmas: -1.0 });
        let wide = animals_that_stay(ENGAGED, WARINESS, HuntDraw::Quantile { sigmas: 3.0 })
            - animals_that_stay(ENGAGED, WARINESS, HuntDraw::Quantile { sigmas: -3.0 });
        assert!(
            wide > narrow && narrow > 0.0,
            "the band must widen with sigmas: 1σ {narrow} vs 3σ {wide}"
        );
        assert_eq!(
            animals_that_stay(ENGAGED, WARINESS, HuntDraw::Quantile { sigmas: -99.0 }),
            0.0,
            "the band cannot leave the support below"
        );
        assert_eq!(
            animals_that_stay(ENGAGED, WARINESS, HuntDraw::Quantile { sigmas: 99.0 }),
            ENGAGED,
            "the band cannot leave the support above"
        );
    }

    /// **The named bound is the one that actually bound** — asserted as a *relation*, not against a
    /// literal: relaxing the named term alone must raise the take, and relaxing any other must not
    /// (`docs/plan_hunt_through_combat.md` §6.6).
    ///
    /// The engagement arm is the one this exists for. §11's first open question is that an
    /// `engage_rate` authored too low silently becomes a **second floor**; `bound=engagement` is what
    /// makes that legible, and a bound that quietly reported `floor` there would hide it.
    #[test]
    fn the_take_bound_names_the_term_that_actually_bound() {
        /// A rabbit-ish body, so every bound below is expressible in a small number of animals.
        const BODY: f32 = 2.0;
        /// Any of the three quantiser terms, made large enough not to bind.
        const SLACK: f32 = 1_000.0;

        // Each case: (ceiling, escapement room, collection, stayed, brought_down) with exactly one
        // term tight. **The first two differ only in the room**, which is the whole point of the
        // split: the same four-animal ceiling is the herd's limit when the herd has no more to spare
        // and the party's when it has.
        let cases = [
            (
                4.0 * BODY,
                4.0 * BODY,
                SLACK,
                SLACK,
                SLACK,
                HuntTakeBound::Floor,
            ),
            (
                4.0 * BODY,
                SLACK,
                SLACK,
                SLACK,
                SLACK,
                HuntTakeBound::Throughput,
            ),
            (SLACK, SLACK, 4.0 * BODY, SLACK, SLACK, HuntTakeBound::Carry),
            // Reached ten, put four on the ground — the fight is the shortfall.
            (SLACK, SLACK, SLACK, 10.0, 4.0, HuntTakeBound::Fight),
            // Reached four and killed all four — reach is the shortfall.
            (SLACK, SLACK, SLACK, 4.0, 4.0, HuntTakeBound::Engagement),
        ];
        for (ceiling, room, collection, stayed, brought_down, expected) in cases {
            assert_eq!(
                hunt_take_bound(
                    ceiling,
                    room,
                    collection,
                    BODY,
                    stayed,
                    brought_down,
                    EngagementStop::WhenPackFull
                ),
                expected,
                "({ceiling}, {room}, {collection}, {stayed}, {brought_down}) must name {expected:?}"
            );
            // **The take as a CALLER runs it** — the room spent on what the party goes after
            // ([`room_clamped`], `resolve_hunt_engagement`'s clamp), then the quantiser. The
            // quantiser no longer re-applies the ceiling, so a fixture that handed it one would be
            // pricing a pipeline the sim does not run.
            let take_at = |ceiling: f32, collection: f32, brought_down: f32| {
                quantise_animal_take(
                    collection,
                    BODY,
                    room_clamped(brought_down, ceiling, BODY),
                    EngagementStop::WhenPackFull,
                )
            };
            let tight = take_at(ceiling, collection, brought_down);
            // **Liveness / the relation**: relaxing the named term raises the take. Without this the
            // table above would only be asserting against itself.
            let relaxed = match expected {
                // Both ceiling-side bounds relax the same way — they differ in *whose* ceiling it is,
                // not in which term the quantiser read.
                HuntTakeBound::Floor | HuntTakeBound::Throughput => {
                    take_at(ceiling * 2.0, collection, brought_down)
                }
                HuntTakeBound::Carry => take_at(ceiling, collection * 2.0, brought_down),
                HuntTakeBound::Fight | HuntTakeBound::Engagement => {
                    take_at(ceiling, collection, brought_down * 2.0)
                }
            };
            assert!(
                relaxed.killed > tight.killed,
                "relaxing {expected:?} must raise the take: {} -> {}",
                tight.killed,
                relaxed.killed
            );
        }
    }

    /// **A turn that takes nothing reports the FLOOR** — the herd could not spare a whole body, which
    /// is the wait turn the whole-animal quantum exists to produce. It is the bound a player needs
    /// to see, because the alternative reading ("we could not reach them") is a different problem
    /// with a different remedy.
    ///
    /// **The wait now happens where the room is spent** ([`room_clamped`]), not inside the
    /// quantiser: an unbounded reach against half a body engages nothing, so nothing is brought
    /// down and nothing is quantised.
    #[test]
    fn a_wait_turn_reports_the_floor_that_caused_it() {
        const BODY: f32 = 800.0;
        let collected = room_clamped(f32::INFINITY, BODY / 2.0, BODY);
        assert_eq!(
            collected, 0.0,
            "the room spent before the take is where a wait turn is decided"
        );
        let take =
            quantise_animal_take(f32::INFINITY, BODY, collected, EngagementStop::WhenPackFull);
        assert_eq!(take.killed, 0, "half a body cannot be taken");
        assert_eq!(
            hunt_take_bound(
                BODY / 2.0,
                // The herd's room IS the ceiling here — a resident band's wait turn, where half a
                // body standing above the floor is genuinely all there is.
                BODY / 2.0,
                f32::INFINITY,
                BODY,
                f32::INFINITY,
                f32::INFINITY,
                EngagementStop::WhenPackFull,
            ),
            HuntTakeBound::Floor
        );
    }

    /// **The seed is composed per event, so it cannot depend on hunt ORDER.** Same
    /// `(map_seed, tick, herd, party)` ⇒ same seed, and a different herd or party ⇒ a different one.
    /// This is what makes rollback reproduce regardless of the order hunts resolve in; a shared RNG
    /// stream could not promise it.
    #[test]
    fn the_retreat_seed_is_per_event_not_per_stream() {
        let a = retreat_seed(7, 3, "game_deer_1", 5);
        assert_eq!(
            a,
            retreat_seed(7, 3, "game_deer_1", 5),
            "pure in its inputs"
        );
        assert_ne!(a, retreat_seed(7, 3, "game_deer_2", 5), "herd must matter");
        assert_ne!(a, retreat_seed(7, 4, "game_deer_1", 5), "tick must matter");
        assert_ne!(a, retreat_seed(7, 3, "game_deer_1", 6), "party must matter");
    }

    /// **The retreat draw and the fight's strike draws must be INDEPENDENT** — §4.7's variance is
    /// binomial in force size, which is a claim about two stages that do not know about each other.
    ///
    /// # Why this is measured rather than asserted
    ///
    /// Every draw site reseeds a *fresh* `SmallRng` from a `u64`; nothing passes one advancing stream
    /// along. So a fight handed the retreat's own seed replays the **same uniforms in the same
    /// order**, and `gen_bool(wariness)` / the blow's `gen_bool(landing chance)` become two thresholds on one
    /// uniform — nested events, not independent ones. "They use different code paths" is exactly the
    /// reasoning that would miss it, so this test computes the Pearson correlation of the two stages'
    /// counts across many events and requires it to be near zero.
    ///
    /// **The unsalted arm is the liveness half, and it is not decoration**: it re-runs the identical
    /// experiment with the retreat's raw seed handed to the fight — what the code did before
    /// [`FIGHT_SEED_SALT`] — and requires a *large* correlation. Without it a bug that made either
    /// stage constant would sail through the first assertion with `r ≈ 0`.
    ///
    /// **Measured**: the shared-stream arm reads `r = −1.000` — with `wariness == hit_chance` the
    /// two indicators are *exact complements* of one uniform, so `landed == engaged − stayed` every
    /// event — and the salted arm reads `r = +0.002`. The coupling is total, not marginal.
    ///
    /// It runs at `hit_chance 0.5`, deliberately **not** the shipped `1.0`: at `1.0`
    /// [`crate::combat::attacks_landed`] returns before it draws, so the whole defect is inert and
    /// unmeasurable — which is precisely why it survived to be found by review.
    #[test]
    fn the_retreat_and_the_fight_draw_from_independent_streams() {
        /// Enough events for the sample correlation's own noise (`≈ 1/√n`) to sit an order of
        /// magnitude under [`INDEPENDENT_CORRELATION`].
        const EVENTS: u64 = 4_000;
        /// The one map every event is drawn on; the tick is what moves.
        const MAP_SEED: u64 = 0x51A5_11ED_1234_5678;
        /// Both stages take the same *count* so their draws line up one-for-one — the alignment that
        /// makes a shared stream maximally correlated, i.e. the worst case rather than a lucky one.
        const ENGAGED: f32 = 24.0;
        /// Mid-range on both dials: a Bernoulli's variance peaks at `0.5`, so any coupling shows.
        const WARINESS: f32 = 0.5;
        /// The chance one swing lands — mid-range for the same reason.
        const HIT_CHANCE: f32 = 0.5;
        /// What "decorrelated" is allowed to mean for a sample of [`EVENTS`] draws.
        const INDEPENDENT_CORRELATION: f64 = 0.1;
        /// What the shared-stream arm must exceed for this test to have teeth.
        const COUPLED_CORRELATION: f64 = 0.5;

        let tuning = combat::CombatTuning {
            draw: combat::StrikeDraw::Seeded,
            ..Default::default()
        };
        // Pearson's r over the (stayed, landed) pairs the two stages produce for one seed each.
        let correlation = |fight_seed: fn(HuntDraw) -> u64| {
            let samples: Vec<(f64, f64)> = (0..EVENTS)
                .map(|event| {
                    // One map, one party, one turn per event — `retreat_seed` XORs its map seed and
                    // its tick, so varying *both* together would cancel and hold the seed constant.
                    let draw = HuntDraw::Seeded(retreat_seed(MAP_SEED, event, "game_deer_1", 12));
                    let stayed = animals_that_stay(ENGAGED, WARINESS, draw);
                    let mut rng = <rand::rngs::SmallRng as rand::SeedableRng>::seed_from_u64(
                        fight_seed(draw),
                    );
                    let landed = combat::landed_strikes(ENGAGED, HIT_CHANCE, &tuning, &mut rng);
                    (f64::from(stayed), f64::from(landed))
                })
                .collect();
            let n = samples.len() as f64;
            let mean = |pick: fn(&(f64, f64)) -> f64| samples.iter().map(pick).sum::<f64>() / n;
            let (mean_x, mean_y) = (mean(|s| s.0), mean(|s| s.1));
            let mut covariance = 0.0;
            let (mut var_x, mut var_y) = (0.0, 0.0);
            for (x, y) in &samples {
                covariance += (x - mean_x) * (y - mean_y);
                var_x += (x - mean_x).powi(2);
                var_y += (y - mean_y).powi(2);
            }
            assert!(
                var_x > 0.0 && var_y > 0.0,
                "both stages must actually vary, or a correlation of 0 would prove nothing \
                 (var_stayed={var_x}, var_landed={var_y})"
            );
            covariance / (var_x * var_y).sqrt()
        };

        // The bug: the retreat's own seed handed straight to the fight, as `HuntDraw::seed` did.
        let coupled = correlation(|draw| match draw {
            HuntDraw::Seeded(seed) => seed,
            HuntDraw::Quantile { .. } => FORECAST_FIGHT_SEED,
        });
        // The fix: the same event, salted apart.
        let salted = correlation(HuntDraw::seed);

        assert!(
            coupled.abs() > COUPLED_CORRELATION,
            "the shared-stream arm must stay strongly correlated or this test proves nothing; \
             measured r={coupled}"
        );
        assert!(
            salted.abs() < INDEPENDENT_CORRELATION,
            "the retreat and the fight must decorrelate once salted apart; measured r={salted} \
             (shared-stream arm r={coupled})"
        );
    }

    // ---- The engagement bound ------------------------------------------------------------------

    /// A quarry a whole hunter can only partly corner in a turn — `workers × rate < 1` for any small
    /// party, which is the case the retired `max(1.0)` floor used to answer `1` for.
    const HARD_TO_CORNER_ENGAGE_RATE: f32 = 0.25;
    /// A quarry a hunter reaches two of per turn — the linear-scaling fixture.
    const EASY_ENGAGE_RATE: f32 = 2.0;
    /// **Half a party** — the fixture that used to be a build dip and then a production share. It
    /// is now simply *a smaller crew*, which is the whole of what the model has to say about a band
    /// splitting its hands between hunting and building.
    fn half_of(crew: u32) -> u32 {
        crew / 2
    }

    /// **A FRACTIONAL ENGAGEMENT STAYS FRACTIONAL — and every extra hunter buys more of it.**
    ///
    /// The reach was `floor(w × rate).max(1)`, which answered **exactly one animal** for every crew
    /// from 1 to 3 here (and 1 to 6 on the shipped Wild Boar), so extra hunters bought a party
    /// nothing at all. What carries the part body between turns is the fight's own accumulator
    /// ([`crate::combat::DamageLedger`]), not a floor at this stage.
    ///
    /// **Nothing collapses to zero**, which is what the retired floor was defending: a party that
    /// exists reaches a positive fraction, and the gate on whether it comes home with anything stays
    /// the fight's (`docs/plan_hunt_through_combat.md` §10).
    #[test]
    fn a_fractional_engagement_is_a_rate_and_rises_with_every_hunter() {
        let mut previous = 0.0;
        for workers in 1..=3u32 {
            let engaged = animals_engaged(workers as f32, HARD_TO_CORNER_ENGAGE_RATE);
            assert!(
                (workers as f32 * HARD_TO_CORNER_ENGAGE_RATE) < 1.0,
                "fixture must actually be fractional for {workers} hunters"
            );
            assert_eq!(
                engaged,
                workers as f32 * HARD_TO_CORNER_ENGAGE_RATE,
                "{workers} hunters reach their own rate, unrounded"
            );
            assert!(
                engaged > previous,
                "{workers} hunters must reach strictly more than {} did",
                workers - 1
            );
            previous = engaged;
        }
        // …and a crew whose reach clears whole animals is not rounded down to them either.
        assert_eq!(animals_engaged(9.0, HARD_TO_CORNER_ENGAGE_RATE), 2.25);
    }

    /// **No workers engage NOTHING** — a different statement from the fractional reach above, and
    /// pinned separately: it is the one arm of the helper that is not a plain multiply.
    #[test]
    fn a_party_of_no_workers_engages_nothing() {
        for rate in [HARD_TO_CORNER_ENGAGE_RATE, EASY_ENGAGE_RATE, f32::INFINITY] {
            assert_eq!(
                animals_engaged(0.0, rate),
                0.0,
                "an unstaffed row reaches no animals (rate {rate})"
            );
        }
    }

    /// **ENGAGEMENT SCALES WITH THE CREW, linearly** — half the hunters reach half the animals.
    /// That is what makes *"put hands on the build instead"* a real cost with nothing else in the
    /// arithmetic: the retired `build_dip` factor said the same thing about a *shared* crew, and the
    /// defect it guarded (a build riding a hunting party for free) cannot recur when the two crews
    /// are separate numbers.
    #[test]
    fn engagement_scales_with_the_hunting_crew() {
        const CREW: u32 = 8;
        let whole_party = animals_engaged(CREW as f32, EASY_ENGAGE_RATE);
        let half_party = animals_engaged((half_of(CREW)) as f32, EASY_ENGAGE_RATE);
        // Liveness: both crews genuinely reach several animals, so neither reading is the floor.
        assert_eq!(whole_party, CREW as f32 * EASY_ENGAGE_RATE);
        assert_eq!(half_party, half_of(CREW) as f32 * EASY_ENGAGE_RATE);
        assert!(
            half_party >= 2.0 && half_party < whole_party,
            "half the hunters must reach strictly fewer: {half_party} vs {whole_party}"
        );
    }

    /// **Engagement is linear in party size** — twice the hunters reach twice the animals, which is
    /// what makes party size the lever the take responds to.
    #[test]
    fn engagement_scales_linearly_with_the_party() {
        for workers in 1..=6u32 {
            assert_eq!(
                animals_engaged(workers as f32, EASY_ENGAGE_RATE),
                workers as f32 * EASY_ENGAGE_RATE,
                "engagement must scale with the party at {workers} hunters"
            );
        }
    }

    /// **The bound actually reaches a take.** The other four tests pin the helper; this one pins that
    /// [`quantise_animal_take`] is genuinely bounded by it — an engagement-bound party kills strictly
    /// fewer than the same party's carry would allow, so deleting the third bound fails here rather
    /// than passing quietly. Paired with the unbounded reading as the liveness half: a take that
    /// collapsed to zero would also satisfy "fewer".
    #[test]
    fn the_engagement_bound_reaches_the_take() {
        // A Red Deer-shaped fixture: a light body, a herd with plenty standing above the floor, and a
        // party whose packs could haul far more animals than it can get near.
        const BODY_MASS: f32 = 15.0;
        const HUNTERS: u32 = 5;
        const PER_WORKER_CARRY: f32 = 40.0;
        const ONE_ANIMAL_PER_HUNTER: f32 = 1.0;
        // Room for far more animals than either bound allows, so the herd is never what binds.
        const AMPLE_CEILING: f32 = BODY_MASS * 100.0;
        let collection = HUNTERS as f32 * PER_WORKER_CARRY;

        let engaged = animals_engaged(HUNTERS as f32, ONE_ANIMAL_PER_HUNTER);
        let bounded = quantise_animal_take(
            collection,
            BODY_MASS,
            room_clamped(engaged, AMPLE_CEILING, BODY_MASS),
            EngagementStop::WhenPackFull,
        );
        // An unbounded reach — what the pen used to hand in, before either its own collection stage
        // or this one existed — so this is the take with nothing but the pack in its way.
        let carry_bound = quantise_animal_take(
            collection,
            BODY_MASS,
            room_clamped(f32::INFINITY, AMPLE_CEILING, BODY_MASS),
            EngagementStop::WhenPackFull,
        );

        assert_eq!(bounded.killed, HUNTERS, "the party kills what it can reach");
        assert_eq!(
            carry_bound.killed,
            (collection / BODY_MASS).ceil() as u32,
            "unbounded, the party kills what it can carry — INCLUDING the part-load animal at the \
             top of the pack, whose remainder it wastes (`animals_the_pack_seats`)"
        );
        assert!(
            bounded.killed < carry_bound.killed,
            "the engagement bound must bite: {} vs {}",
            bounded.killed,
            carry_bound.killed
        );
        // Liveness: the bound reduces the take, it does not switch it off.
        assert!(bounded.killed > 0 && bounded.carried > 0.0);
    }

    // ---- The engagement CREW (the third term of `workers_needed`) -------------------------------

    /// A ceiling with room for many whole bodies, so the peak drop is a real number rather than the
    /// `+1` a nearly-empty room degenerates to.
    const ROOMY_CEILING: f32 = 1_000.0;
    /// A light body against [`ROOMY_CEILING`] — many animals, little biomass, which is the regime
    /// where reach binds and carry does not.
    const LIGHT_BODY: f32 = 1.0;
    /// The shipped sled carrier row's lift.
    const HUNTER_CARRY: f32 = 40.0;
    /// A quarry that never breaks off — the retreat's identity, so a case exercising only reach and
    /// dip reads exactly as it did before the retreat entered the crew.
    const NOTHING_BREAKS_OFF: f32 = 1.0;
    /// A quarry that keeps three animals in four — the shipped Wild Boar's `wariness 0.25` at the
    /// neutral spear dispersion.
    const BOAR_STAY: f32 = 0.75;

    /// **The engagement crew is the exact inverse of the per-hunter BRING-DOWN rate** — the smallest
    /// party whose `engage_rate × dip × stay` covers the whole peak drop, and one hunter short of it
    /// does not. That exactness is the property: a crew count that merely correlated with the rate
    /// would let the panel name a number the stepper's own take does not clear.
    ///
    /// The retreat is one of the three factors, so the inverse is of the **closed-form** rate rather
    /// than of [`animals_engaged`] — which answers how many the party gets *near*, strictly more than
    /// it kills wherever a species has any wariness. The engagement itself is still asserted to cover
    /// the drop, because you cannot bring down what you never reached.
    #[test]
    fn the_engagement_crew_is_the_smallest_party_that_brings_down_the_peak_drop() {
        for rate in [HARD_TO_CORNER_ENGAGE_RATE, EASY_ENGAGE_RATE, 10.0] {
            {
                for stay in [NOTHING_BREAKS_OFF, BOAR_STAY] {
                    let peak = peak_animal_drop(ROOMY_CEILING, LIGHT_BODY);
                    let crew = hunt_engage_workers(ROOMY_CEILING, LIGHT_BODY, rate, stay);
                    let brought_down = |hands: u32| hands as f32 * rate * stay;
                    assert!(
                        crew > 1,
                        "rate {rate} stay {stay}: fixture must need a real crew"
                    );
                    assert!(
                        brought_down(crew) >= peak,
                        "rate {rate} stay {stay}: {crew} hunters must put the whole \
                         {peak}-animal drop down, they put down {}",
                        brought_down(crew)
                    );
                    assert!(
                        brought_down(crew - 1) < peak,
                        "rate {rate} stay {stay}: …and {} must not — the count has to be \
                         the SMALLEST such crew, not merely a sufficient one",
                        crew - 1
                    );
                    assert!(
                        animals_engaged(crew as f32, rate) >= peak,
                        "rate {rate} stay {stay}: …and it must REACH the drop too — you \
                         cannot bring down what you never got near"
                    );
                }
            }
        }
    }

    // **RETIRED: `a_building_crew_needs_more_hands_to_reach_the_same_drop`** — the engagement crew's
    // half of the build dip, which said a gentling party needed proportionally more hands to corner
    // the same drop because its throughput was scaled down.
    //
    // The dip is gone and so is the shared crew: a build is staffed in its own right
    // (`docs/plan_standing_upkeep.md` §2.2), so the hunters this count sizes are only ever hunters
    // and there is no second reading of "the crew" for it to disagree with. What survives of the
    // claim is `engagement_scales_with_the_hunting_crew` above — the linearity the count inverts.

    /// **A source with NO ENGAGEMENT STAGE reports no engagement crew** — the plant web forecasts
    /// `f32::INFINITY` (`forage::forage_forecast`), as does an animal source whose species the
    /// roster cannot resolve ([`FaunaConfig::engage_rate_for`]), so the `max()` collapses to the
    /// haul term and neither regresses. This is the no-regress half of the pair below.
    ///
    /// **A pen is not one of them** — it carries the keepers' handling rate ([`herd_engage_rate`]),
    /// so it is bounded like every other animal rung; see [`SourceYieldForecast::engage_rate`].
    ///
    /// **Byte-identical whatever the retreat says**, which is what makes
    /// [`NO_RETREAT_STAGE_STAY`]'s neutral safe on the `fight: None` branch: an infinite reach times
    /// any stay is still not a finite rate, so the term cannot start speaking on a source that has
    /// no engagement stage to speak about.
    #[test]
    fn a_source_with_no_engagement_stage_keeps_exactly_its_haul_crew() {
        let haul = hunt_haul_workers(ROOMY_CEILING, LIGHT_BODY, HUNTER_CARRY);
        assert!(haul > 0, "liveness: the haul crew is a real count");
        {
            for stay in [NO_RETREAT_STAGE_STAY, BOAR_STAY, NOTHING_STANDS] {
                assert_eq!(
                    hunt_engage_workers(ROOMY_CEILING, LIGHT_BODY, f32::INFINITY, stay),
                    0,
                    "an unstalked source owes no engagement crew (stay {stay})"
                );
                assert_eq!(
                    hunt_take_workers(
                        ROOMY_CEILING,
                        LIGHT_BODY,
                        HUNTER_CARRY,
                        f32::INFINITY,
                        stay,
                        FightRate::NoFight
                    ),
                    haul,
                    "…so the take crew is the haul crew, unchanged (stay {stay})"
                );
            }
        }
    }

    /// **The take crew takes whichever of REACH and CARRY binds — and both directions are live.**
    /// The two scale on different units (animals reachable vs biomass carried), so a `max()` that
    /// had quietly collapsed to one of them would still look plausible; this pins that each side
    /// wins somewhere.
    #[test]
    fn the_take_crew_is_bound_by_reach_on_light_game_and_by_carry_on_heavy() {
        // Light body, slow reach: many animals to get near, almost nothing to carry.
        const SLOW_REACH: f32 = 0.5;
        let reach_bound = hunt_take_workers(
            ROOMY_CEILING,
            LIGHT_BODY,
            HUNTER_CARRY,
            SLOW_REACH,
            NOTHING_BREAKS_OFF,
            FightRate::NoFight,
        );
        let reach_haul = hunt_haul_workers(ROOMY_CEILING, LIGHT_BODY, HUNTER_CARRY);
        assert!(
            reach_bound > reach_haul && reach_haul > 0,
            "light game is reach-bound: take crew {reach_bound} must exceed the live haul crew \
             {reach_haul}"
        );

        // Heavy body, fast reach: one hunter gets near the whole drop and twenty carry it home.
        const HEAVY_BODY: f32 = 800.0;
        const FAST_REACH: f32 = 100.0;
        let carry_bound = hunt_take_workers(
            ROOMY_CEILING,
            HEAVY_BODY,
            HUNTER_CARRY,
            FAST_REACH,
            NOTHING_BREAKS_OFF,
            FightRate::NoFight,
        );
        let carry_haul = hunt_haul_workers(ROOMY_CEILING, HEAVY_BODY, HUNTER_CARRY);
        let carry_reach =
            hunt_engage_workers(ROOMY_CEILING, HEAVY_BODY, FAST_REACH, NOTHING_BREAKS_OFF);
        assert!(
            carry_reach > 0,
            "liveness: the engagement term is computed here too, it is simply the smaller"
        );
        assert!(
            carry_bound == carry_haul && carry_haul > carry_reach,
            "heavy game is carry-bound: take crew {carry_bound} is the haul crew {carry_haul}, \
             above the reach crew {carry_reach}"
        );
    }

    // ---- The retreat prices the crew (`docs/plan_hunt_through_combat.md` §3) ---------------------

    /// A Wild Boar's shipped body mass, in the whole numbers the case is stated in.
    const BOAR_BODY: f32 = 12.0;
    /// A Wild Boar's shipped `engage_rate` — one hunter gets near one boar per turn, its size peers'
    /// rate (Red Deer, Wild Reindeer).
    const BOAR_ENGAGE_RATE: f32 = 1.0;
    /// A room of 27 whole boar (`27 × 12`), so the peak drop is the 28 that room's last partial body
    /// covers — `floor(324 / 12) + 1`.
    const BOAR_ROOM: f32 = 27.0 * BOAR_BODY;
    /// A quarry nothing stands against — [`stay_fraction`] at `wariness 1`, or a kit so loud it
    /// scatters everything.
    const NOTHING_STANDS: f32 = 0.0;

    /// **THE WILD BOAR CASE — the crew is sized on what the party puts DOWN, not on what it gets
    /// near.** One hunter reaches `1.0` boar a turn and keeps three in four of them, so they land
    /// `1.0 × 0.75 = 0.75` boar. Clearing a 28-animal peak drop therefore takes
    /// `ceil(28 / 0.75) = 38` hunters, and the retreat-blind reading (`ceil(28 / 1.0) = 28`) is
    /// short by a quarter.
    ///
    /// This is the contradiction the change exists to remove: the compose sheet's *clear it now*
    /// target already divided the room by the retreat-aware rate while the stepper cap beside it
    /// divided by the raw reach, so the sheet named a crew the panel refused to let the player
    /// assign. The sharp half is asserted rather than the arithmetic alone — the raw-reach crew
    /// demonstrably leaves the herd short.
    #[test]
    fn a_wary_boar_herd_needs_the_hands_the_retreat_costs() {
        const PEAK_DROP: f32 = 27.0;
        const RETREAT_AWARE_CREW: u32 = 36;
        const RAW_REACH_CREW: u32 = 27;

        assert_eq!(
            peak_animal_drop(BOAR_ROOM, BOAR_BODY),
            PEAK_DROP,
            "the fixture's room must be the 27-animal rate the numbers below are derived from"
        );
        let crew = hunt_engage_workers(BOAR_ROOM, BOAR_BODY, BOAR_ENGAGE_RATE, BOAR_STAY);
        assert_eq!(
            crew, RETREAT_AWARE_CREW,
            "27 boar at 0.75 down per hunter is {RETREAT_AWARE_CREW} hands, not {crew}"
        );
        assert_eq!(
            hunt_engage_workers(BOAR_ROOM, BOAR_BODY, BOAR_ENGAGE_RATE, NOTHING_BREAKS_OFF,),
            RAW_REACH_CREW,
            "…and the raw reach is what the crew used to be sized on"
        );
        // The sharp form: the retreat-blind crew cannot draw the room down, and the sized one can.
        let brought_down = |hands: u32| hands as f32 * BOAR_ENGAGE_RATE * BOAR_STAY;
        assert!(
            brought_down(RAW_REACH_CREW) < PEAK_DROP,
            "{RAW_REACH_CREW} hunters put {} boar down against a {PEAK_DROP}-animal drop — the herd \
             is left short, which is why the old count was not merely a different convention",
            brought_down(RAW_REACH_CREW)
        );
        assert!(
            brought_down(RETREAT_AWARE_CREW) >= PEAK_DROP,
            "…and {RETREAT_AWARE_CREW} clears it"
        );
    }

    /// **THE BOAR REACH TRIAL MOVED THE HUNT AND LEFT THE PEN WHERE IT WAS.** The trial raised the
    /// boar's `engage_rate` from `0.33` to `1.0` — its danger lives in `ferocity` / `attack` / the
    /// injury hazard, and counting it a second time in the reach term had left it in the small-game
    /// band — and lowered its `pen_engage_gain` from `20.0` to `6.6` in the same edit, because a
    /// pen's handling rate is `engage_rate × pen_engage_gain` and pens are engagement-bound. The pair
    /// is only a hunting change if that product did not move; this pins that it did not, read through
    /// [`herd_engage_rate`] on a real penned boar rather than re-multiplied here.
    ///
    /// Paired with the wild half, because a pen reading `6.6` also passes on a roster where the trial
    /// never landed: the wild boar must reach at the trial's rate.
    #[test]
    fn the_boar_reach_trial_leaves_the_pens_handling_rate_unchanged() {
        const BOAR: &str = "Wild Boar";
        /// The boar's wild reach before the trial.
        const PRE_TRIAL_ENGAGE_RATE: f32 = 0.33;
        /// The boar's pen handling gain before the trial.
        const PRE_TRIAL_PEN_ENGAGE_GAIN: f32 = 20.0;
        /// What one keeper handled in a boar pen before the trial, in animals per turn.
        const PRE_TRIAL_PEN_HANDLING: f32 = PRE_TRIAL_ENGAGE_RATE * PRE_TRIAL_PEN_ENGAGE_GAIN;
        /// The boar's wild reach the trial set — its size peers' rate.
        const TRIAL_ENGAGE_RATE: f32 = 1.0;
        /// Float slack for a product of two config reals; far below any step a retune would make.
        const SAME_RATE: f32 = 1e-4;

        let fauna = FaunaConfig::builtin();
        let ladder = LadderConfig::builtin();
        let def = fauna
            .species_by_display(BOAR)
            .expect("the fixture names a shipped species");
        let anchor = UVec2::new(1, 1);
        let capacity = def.biomass[1];
        let herd_at_capacity = || {
            let mut herd = Herd::new(
                "boar_trial".to_string(),
                BOAR.to_string(),
                def.size_class,
                vec![anchor],
                capacity,
                capacity,
                def.fodder_per_biomass,
                def.regrowth_rate.unwrap_or(fauna.ecology.regrowth_rate),
                def.body_mass,
                shipped::root_standing(shipped::animal()),
            );
            herd.husbandry_ceiling = def.husbandry_ceiling;
            herd
        };

        let wild = herd_at_capacity();
        assert!(
            (herd_engage_rate(&wild, &fauna, false) - TRIAL_ENGAGE_RATE).abs() < SAME_RATE,
            "liveness: the wild boar must reach at the trial's rate {TRIAL_ENGAGE_RATE}, got {}",
            herd_engage_rate(&wild, &fauna, false)
        );

        let mut penned = herd_at_capacity();
        assert!(
            penned.tame_outright(FactionId(1), &ladder),
            "the boar must be tameable for its pen to exist"
        );
        assert!(
            penned.corral_at(anchor, &ladder),
            "the boar must be pennable — its husbandry_ceiling is the pen"
        );
        assert!(
            (herd_engage_rate(&penned, &fauna, false) - PRE_TRIAL_PEN_HANDLING).abs() < SAME_RATE,
            "a boar pen handles {PRE_TRIAL_PEN_HANDLING} animals per keeper, as it did before the \
             trial; got {}",
            herd_engage_rate(&penned, &fauna, false)
        );
    }

    /// **A DRIVE RAISES THE WILD REACH WITH THE HERD, AND CAPS AT A FULL DRIVE** (#799). The skill is
    /// an identity until the faction knows it; known, the gain grows linearly with head count up to
    /// `drive_full_head_count` and is flat above it; and the single seam carries it to the live
    /// engagement (`resolve_hunt_engagement`) the same way.
    #[test]
    fn a_drive_scales_the_wild_reach_with_head_count_and_caps() {
        const REINDEER: &str = "Wild Reindeer";
        const HALF: f32 = 0.5;
        const SAME_RATE: f32 = 1e-4;
        let fauna = FaunaConfig::builtin();
        let def = fauna
            .species_by_display(REINDEER)
            .expect("the fixture names a shipped species");
        let full = fauna.hunt.drive_full_head_count;
        let gain = fauna.hunt.drive_engage_gain;
        let herd_of_heads = |heads: f32| {
            let biomass = heads * def.body_mass;
            Herd::new(
                "drive_probe".to_string(),
                REINDEER.to_string(),
                def.size_class,
                vec![UVec2::new(1, 1)],
                biomass,
                biomass,
                def.fodder_per_biomass,
                def.regrowth_rate.unwrap_or(fauna.ecology.regrowth_rate),
                def.body_mass,
                shipped::root_standing(shipped::animal()),
            )
        };
        let bare = fauna.engage_rate_for(REINDEER);

        let half_herd = herd_of_heads(full * HALF);
        assert!(
            (herd_engage_rate(&half_herd, &fauna, false) - bare).abs() < SAME_RATE,
            "without the lesson a drive changes nothing"
        );
        assert!(
            (herd_engage_rate(&half_herd, &fauna, true) - bare * (1.0 + gain * HALF)).abs()
                < SAME_RATE,
            "half a full drive buys half the gain"
        );
        let full_herd = herd_of_heads(full);
        let huge_herd = herd_of_heads(full * 10.0);
        assert!(
            (herd_engage_rate(&full_herd, &fauna, true) - bare * (1.0 + gain)).abs() < SAME_RATE,
            "a full drive buys the whole gain"
        );
        assert!(
            (herd_engage_rate(&huge_herd, &fauna, true)
                - herd_engage_rate(&full_herd, &fauna, true))
            .abs()
                < SAME_RATE,
            "a herd past the full-drive head count gains no more"
        );

        // The live engagement reads the same value: a party that knows drives reaches further.
        let party = HuntingParty::builtin_equipped();
        let reach = |party: &HuntingParty| {
            resolve_hunt_engagement(
                &full_herd,
                &fauna,
                party,
                ONE_WORKER,
                MSY_BIOMASS_FRACTION,
                HuntDraw::EXPECTED,
                EngagementQuantum::Rate,
            )
            .engaged
        };
        assert!(
            reach(&party.clone().with_drives(true)) > reach(&party),
            "the engagement stage reads the drive through the party"
        );
    }

    /// **THE STAPLES' REACH RETUNE MOVED THE HUNT AND LEFT THE SHEEP AND GOAT PENS WHERE THEY
    /// WERE.** Wild sheep and crag goats were given the reach of the regional staples they were
    /// (`engage_rate` `1.5 → 2.5` and `1.5 → 2.25`), and each `pen_engage_gain` was lowered in the
    /// same edit (`8.5 → 5.1`, `7.9 → 5.266667`) so the pen's handling rate — `engage_rate ×
    /// pen_engage_gain` — did not move. The boar pin's twin: read through [`herd_engage_rate`] on a
    /// real penned herd, paired with the wild reach so a roster where the retune never landed fails.
    #[test]
    fn the_staples_reach_retune_leaves_the_sheep_and_goat_pens_unchanged() {
        /// `(display, engage_rate before, pen_engage_gain before, engage_rate after)`.
        const RETUNED: [(&str, f32, f32, f32); 2] = [
            ("Wild Sheep", 1.5, 8.5, 2.5),
            ("Crag Goats", 1.5, 7.9, 2.25),
        ];
        /// Float slack for a product of two config reals; far below any step a retune would make.
        const SAME_RATE: f32 = 1e-4;

        let fauna = FaunaConfig::builtin();
        let ladder = LadderConfig::builtin();
        let anchor = UVec2::new(1, 1);
        for (species, engage_before, pen_gain_before, engage_after) in RETUNED {
            let def = fauna
                .species_by_display(species)
                .expect("the fixture names a shipped species");
            let capacity = def.biomass[1];
            let herd_at_capacity = || {
                let mut herd = Herd::new(
                    "staples_trial".to_string(),
                    species.to_string(),
                    def.size_class,
                    vec![anchor],
                    capacity,
                    capacity,
                    def.fodder_per_biomass,
                    def.regrowth_rate.unwrap_or(fauna.ecology.regrowth_rate),
                    def.body_mass,
                    shipped::root_standing(shipped::animal()),
                );
                herd.husbandry_ceiling = def.husbandry_ceiling;
                herd
            };

            let wild = herd_at_capacity();
            assert!(
                (herd_engage_rate(&wild, &fauna, false) - engage_after).abs() < SAME_RATE,
                "liveness: wild {species} must reach at the retuned rate {engage_after}, got {}",
                herd_engage_rate(&wild, &fauna, false)
            );

            let mut penned = herd_at_capacity();
            assert!(
                penned.tame_outright(FactionId(1), &ladder),
                "{species} must be tameable for its pen to exist"
            );
            assert!(
                penned.corral_at(anchor, &ladder),
                "{species} must be pennable — its husbandry_ceiling is the pen"
            );
            let handling_before = engage_before * pen_gain_before;
            assert!(
                (herd_engage_rate(&penned, &fauna, false) - handling_before).abs() < SAME_RATE,
                "a {species} pen handles {handling_before} animals per keeper, as it did before the \
                 retune; got {}",
                herd_engage_rate(&penned, &fauna, false)
            );
        }
    }

    /// **A quarry that never stands owes NO crew, and `0` is the answer rather than a fudge.** At a
    /// stay of zero the take is identically zero at every party size — no number of hands changes it
    /// — so the crew *needed to achieve the take* is none. Asserted as that reasoning: the take at
    /// the largest crew the function could have named is still nothing.
    #[test]
    fn a_quarry_that_never_stands_needs_no_crew_because_no_crew_can_take_it() {
        for rate in [HARD_TO_CORNER_ENGAGE_RATE, EASY_ENGAGE_RATE] {
            assert_eq!(
                hunt_engage_workers(ROOMY_CEILING, LIGHT_BODY, rate, NOTHING_STANDS),
                0,
                "rate {rate}: nothing stands, so no crew achieves the take"
            );
        }
        // The reasoning, not merely the return: a huge party still brings down nothing, so there is
        // no crew size the count could honestly have named.
        const AN_ABSURDLY_LARGE_PARTY: f32 = 1_000_000.0;
        assert_eq!(
            AN_ABSURDLY_LARGE_PARTY * EASY_ENGAGE_RATE * NOTHING_STANDS,
            0.0,
            "the premise: at stay 0 the take is zero however many hands are sent"
        );
        // …and the haul term still speaks, so the `max()` has not been switched off.
        assert_eq!(
            hunt_take_workers(
                ROOMY_CEILING,
                LIGHT_BODY,
                HUNTER_CARRY,
                EASY_ENGAGE_RATE,
                NOTHING_STANDS,
                FightRate::NoFight,
            ),
            hunt_haul_workers(ROOMY_CEILING, LIGHT_BODY, HUNTER_CARRY),
            "the take crew collapses to the haul term, it does not collapse to zero"
        );
    }

    /// **Monotone in the retreat: a wary quarry never needs FEWER hands than a calm one** at the same
    /// reach. Without this the crew could be *any* function of the stay and still pass the boar case;
    /// the direction is what makes it a model rather than a fitted number.
    #[test]
    fn a_warier_quarry_never_needs_fewer_hands() {
        // Descending stay = ascending wariness. `NOTHING_STANDS` is excluded deliberately: it is the
        // one rung where the crew drops to `0`, and it does so because the take drops to `0` with it.
        const DESCENDING_STAY: [f32; 5] = [1.0, 0.9, 0.75, 0.4, 0.15];
        for rate in [HARD_TO_CORNER_ENGAGE_RATE, EASY_ENGAGE_RATE] {
            let mut previous = 0;
            for stay in DESCENDING_STAY {
                let crew = hunt_engage_workers(ROOMY_CEILING, LIGHT_BODY, rate, stay);
                assert!(
                    crew >= previous,
                    "rate {rate}: a quarry keeping {stay} needs {crew} hands, fewer than the calmer \
                     quarry's {previous}"
                );
                previous = crew;
            }
            // Liveness: the sweep must actually climb, or a constant would pass it.
            assert!(
                previous > hunt_engage_workers(ROOMY_CEILING, LIGHT_BODY, rate, NOTHING_BREAKS_OFF),
                "rate {rate}: the wariest rung must cost strictly more than the calmest"
            );
        }
    }

    /// A zero deadband restores the raw stateless behaviour (the flicker) — the lever genuinely
    /// controls the hysteresis.
    #[test]
    fn a_zero_deadband_restores_the_raw_flicker() {
        const APH: f32 = 12.0;
        let mut herd = managed_herd_with_heads(13.0);
        assert_eq!(
            herd.stabilize_herders_needed(raw_for(&herd, APH), APH, 0.0),
            2
        );
        herd.biomass = 12.0; // 12 ≤ (2−1)·12 − 0 = 12 → drops immediately with no band
        assert_eq!(
            herd.stabilize_herders_needed(raw_for(&herd, APH), APH, 0.0),
            1
        );
    }

    // `the_build_dip_is_applied_inside_the_standing_stock_clamp` was deleted with its subject: the
    // dip is no longer a term of `ceiling_at` at all (`docs/plan_harvest_floor.md` §3.1 moved it onto
    // crew throughput), so there is no ordering left between it and the standing-stock clamp.

    /// The food peak, which these forecast-shape tests use wherever the floor is not what varies.
    const PEAK_FLOOR: f32 = MSY_BIOMASS_FRACTION;

    // **RETIRED: `A_KEEPER`** — the single keeper the retired managed-source test staffed. It
    // existed only to show that a verb handed to a finished source cost its take crew nothing, and
    // that test went with the managed source itself.

    /// **A crew whose own THROUGHPUT is the binding term** — carry or engagement, not the herd's
    /// standing stock. Since `docs/plan_harvest_floor.md` §3.1 the build dip multiplies crew
    /// throughput rather than the ceiling, so it is invisible at a staffing the source's stock binds:
    /// a build only ever costs yield while hands are the scarce thing.
    ///
    /// **It must clear the ENGAGEMENT bound too, which is why it is no longer 5**
    /// (`docs/plan_hunt_through_combat.md` §2). Engagement is the third bound and it rounds up to one
    /// animal, so at five hunters on the aurochs fixture a dipped and an undipped crew both engage
    /// exactly **1** — the dip is real but unobservable, because a whole-animal floor swallows it.
    /// Twelve puts engagement at 2 against 1, where the dip has room to show. A crew that cannot see
    /// the dip proves nothing about whether the dip is applied.
    const DIP_VISIBLE_CREW: u32 = 12;

    /// **Every legal floor's ceiling is the take path's own arithmetic**, on both webs — the
    /// property that replaced four stored rows with one function
    /// (`docs/plan_harvest_floor.md` §5). A row-per-stance surface could only answer the floors
    /// someone thought to store; this asserts the accessor against `escapement_ceiling` itself
    /// across the whole legal range, including the ends.
    #[test]
    fn ceiling_at_is_the_escapement_room_at_every_legal_floor() {
        const STOCK: f32 = 800.0;
        const CAPACITY: f32 = 1000.0;
        const RATE: f32 = 0.02;
        let forecast = SourceYieldForecast {
            biomass: STOCK,
            carrying_capacity: CAPACITY,
            per_biomass_yield: plant_food_only(RATE),
            managed_production: None,
            ..Default::default()
        };
        let mut saw_room = false;
        for step in 0..=100 {
            let floor = step as f32 / 100.0;
            assert!(crate::components::floor_is_valid(floor));
            let expected = escapement_ceiling(floor, STOCK, CAPACITY) * RATE;
            let actual = forecast.ceiling_at(floor).provisions;
            assert!(
                (actual - expected).abs() < 1e-4,
                "floor {floor}: {actual} vs {expected}"
            );
            saw_room |= actual > 0.0;
        }
        assert!(
            saw_room,
            "the sweep must find real room somewhere, or it is ordering zeros"
        );
    }

    /// **EVERY RUNG IS DRAWN DOWN, INCLUDING RUNG 3 — the "managed source" is retired.**
    ///
    /// This asserted the opposite: a rung-3 source ignored the floor entirely and paid one managed
    /// production at every stance. **Production and draw are separate concerns; a rung may change
    /// production, no rung changes the draw** — so a pen and a Field are hunted and gathered through
    /// the same escapement path as the rungs beneath them, and `managed_production` is now always
    /// `None`.
    ///
    /// What replaced it is the pair below: the floor is **live** at rung 3, and it is live in the
    /// direction that matters — a higher escapement floor holds more back, so the ceiling falls.
    #[test]
    fn a_rung_three_source_is_drawn_down_like_every_other_rung() {
        const STOCK: f32 = 800.0;
        const CAPACITY: f32 = 1000.0;
        const RATE: f32 = 0.02;
        let forecast = SourceYieldForecast {
            managed_production: None,
            biomass: STOCK,
            carrying_capacity: CAPACITY,
            per_biomass_yield: plant_food_only(RATE),
            ..Default::default()
        };
        let mut previous: Option<f32> = None;
        for step in 0..=10 {
            let floor = step as f32 / 10.0;
            let ceiling = forecast.ceiling_at(floor).provisions;
            if let Some(previous) = previous {
                assert!(
                    ceiling <= previous,
                    "a rung-3 source's ceiling must fall as the floor rises: floor {floor} offered \
                     {ceiling} against the floor below it, which offered {previous}"
                );
            }
            previous = Some(ceiling);
        }
        // The liveness half: a ceiling that ignored the floor would satisfy the ordering above by
        // being constant, which is exactly the retired model.
        assert!(
            previous.is_some_and(|last| last < forecast.ceiling_at(0.0).provisions),
            "…and it must actually move across the sweep, or the floor is being ignored after all"
        );
    }

    /// `plant_food_only`'s local twin — a food-only account, so these forecast-shape tests read as
    /// arithmetic rather than as a species' yield vector.
    fn plant_food_only(provisions: f32) -> YieldAccounts {
        YieldAccounts {
            provisions,
            ..YieldAccounts::ZERO
        }
    }

    // ---- Grazing Phase 2b-i ----------------------------------------------------------------

    use crate::graze::{GrazePatch, GrazeRegistry};

    /// Wild per-species regrowth rate for the 2b-i grazing harnesses (inert on `K`, so any live rate
    /// works); the global wild default the retired single ecology used.
    const WILD_TEST_REGROWTH_RATE: f32 = 0.05;

    /// One test beast (slice 8). Small relative to these fixtures' capacities, so a take quantises
    /// without the *fixture* becoming a study of the pulse — the rhythm has its own dedicated tests.
    const TEST_BODY_MASS: f32 = 1.0;

    // ---------------------------------------------------------------------------------------------
    // THE ANIMAL WEB'S ONE-POSITION LADDER (`docs/plan_standing_upkeep.md` §2.8/§4.10)
    // ---------------------------------------------------------------------------------------------

    /// **A herd part-way up a rung, seated exactly.** The fixture every interpolation test below
    /// stands on: it seats a real position through the one mutator, so the standing, the payouts and
    /// the bill all describe the same place — which is the whole point of collapsing the two meters.
    fn herd_at(
        fraction_of_pastoral: f32,
    ) -> (
        Herd,
        std::sync::Arc<FaunaConfig>,
        std::sync::Arc<LadderConfig>,
    ) {
        let fauna = FaunaConfig::builtin();
        let ladder = LadderConfig::builtin();
        let mut herd = herd_of_size(SizeClass::Big, 600.0, 1200.0, 0.05);
        herd.species = AUROCHS.to_string();
        herd.husbandry_ceiling = Some(shipped::animal_pen());
        herd.taming_cost_multiplier = fauna.taming_cost_multiplier_for(&herd.species);
        let cost = herd.rung_cost(shipped::animal_pastoral(), &ladder);
        herd.set_ladder_position(cost * fraction_of_pastoral, &ladder);
        herd.owner = Some(FactionId(0));
        (herd, fauna, ladder)
    }

    /// The species the playtest is quoted on — `pastoral_density 2.0`, wild `r` 0.09.
    const AUROCHS: &str = "Wild Aurochs";
    /// A tenth of the way up the pastoral rung — the position the cost claim is stated at.
    const A_TENTH_TAMED: f32 = 0.1;
    /// Half-way up it, where wild and pastoral are both a real distance away.
    const HALF_TAMED: f32 = 0.5;
    /// Nothing banked at all.
    const WILD: f32 = 0.0;
    /// The whole rung.
    const WHOLLY_TAMED: f32 = 1.0;

    /// **⛔ THE COST NO LONGER ARRIVES WHOLE ON DAY ONE.** `accrue_domestication` records an owner on
    /// its **first** call, and the retired `herd_keeping_meter` read *"owned ⇒ pastoral"* — so a herd
    /// one work unit into a 100-unit Tame owed the **entire** pastoral rate, and went on owing exactly
    /// that until the meter filled. 100% of the cost for 0% of the benefit, which is
    /// `docs/plan_standing_upkeep.md` §2.8's asymmetry inverted, and it was in the shipped game.
    #[test]
    fn a_tenth_tamed_herd_owes_about_a_tenth_of_the_pastoral_rate() {
        let (herd, fauna, ladder) = herd_at(A_TENTH_TAMED);

        // **THE PRECONDITION** — the position really is a tenth of the way up, so a pass cannot come
        // from the fixture having seated nothing (or everything).
        let standing = herd.standing();
        assert_eq!(standing.held, shipped::animal_wild());
        assert_eq!(standing.raising, Some(shipped::animal_pastoral()));
        assert!(
            (standing.credit - A_TENTH_TAMED).abs() < 1e-4,
            "fixture: the herd must stand a tenth up the pastoral rung, not {}",
            standing.credit
        );

        let whole_rung = ladder
            .rung(shipped::animal_pastoral())
            .upkeep_demand(herd_keeper_load(&herd, &fauna));
        assert!(
            whole_rung > NO_UPKEEP_DEMAND,
            "fixture: the pastoral rung must cost something to hold, or the ratio is 0/0"
        );

        let owed = herd_upkeep_demand(&herd, &fauna, &ladder);
        assert!(
            (owed - whole_rung * A_TENTH_TAMED).abs() < 1e-4,
            "a herd a tenth into a Tame owes a tenth of the rate: {owed} against {}",
            whole_rung * A_TENTH_TAMED
        );
        assert!(
            (owed - whole_rung).abs() > 1e-3,
            "…and emphatically NOT the whole rate, which is what it owed before ({owed} against \
             {whole_rung})"
        );
    }

    /// **THE PAYOUTS SLIDE WITH THE POSITION** — the ceiling a herd's land holds and the rate it
    /// breeds at, both part-way between wild and pastoral at half-tamed. They stepped on
    /// `is_domesticated()` before, so a herd one unit short of tame bred and held exactly what a wild
    /// one did.
    #[test]
    fn a_half_tamed_herds_ceiling_and_breeding_sit_between_wild_and_pastoral() {
        let (wild, fauna, ladder) = herd_at(WILD);
        let (half, _, _) = herd_at(HALF_TAMED);
        let (tame, _, _) = herd_at(WHOLLY_TAMED);
        let _ = &ladder;

        // **THE PRECONDITION** — wild and pastoral must differ on both axes, or "between" is a
        // statement about one number and the test passes when the ladder collapses.
        let (wild_density, tame_density) = (
            herd_density_gain(&wild.standing(), &wild, &fauna),
            herd_density_gain(&tame.standing(), &tame, &fauna),
        );
        let (wild_r, tame_r) = (
            herd_ecology(&wild, &fauna).regrowth_rate,
            herd_ecology(&tame, &fauna).regrowth_rate,
        );
        assert!(
            tame_density > wild_density,
            "fixture: taming must raise the ceiling, or the density claim is vacuous ({tame_density} \
             against {wild_density})"
        );
        assert!(
            tame_r > wild_r,
            "fixture: taming must raise the breeding rate, or the ecology claim is vacuous ({tame_r} \
             against {wild_r})"
        );

        let half_density = herd_density_gain(&half.standing(), &half, &fauna);
        assert!(
            half_density > wild_density && half_density < tame_density,
            "a half-tamed herd's ceiling sits between the two: {half_density} in \
             ({wild_density}, {tame_density})"
        );
        let half_r = herd_ecology(&half, &fauna).regrowth_rate;
        assert!(
            half_r > wild_r && half_r < tame_r,
            "…and so does its breeding rate: {half_r} in ({wild_r}, {tame_r})"
        );
    }

    /// What a full meter reads, and the only full there is — the animal twin of the plant web's own
    /// [`WHOLE_RUNG`].
    const A_FULL_METER: f32 = 1.0;

    /// **HOW MANY TAMING PRICES THE SWEEP BELOW WALKS**, between the shipped roster's own cheapest
    /// and dearest species. Enough to straddle every `f32` rounding boundary in that span many times
    /// over (measured: ~29% of multipliers in it round); the test asserts it actually caught some, so
    /// it cannot pass vacuously.
    const TAMING_PRICE_SAMPLES: u32 = 512;

    /// **A CREW THAT CLOSES THE FENCE IN ONE CALL** — more work than the dearest legal climb, so the
    /// accrual lands on its cap, which is the state this test is about.
    const WORK_ENOUGH_FOR_ANY_PEN: f32 = 10_000.0;

    /// ⛔ **A RUNG THE HERD *HOLDS* PUBLISHES A FULL METER — THE ANIMAL TWIN, AND IT IS LATENT
    /// RATHER THAN LIVE.**
    ///
    /// `animal:pen` has exactly the plant Field's shape: its `base` is the herd's *taming* price, so
    /// the meter was `position − base` against a completion test of `position >= base + width`, and
    /// `fl(base + width) − base` is not `width` whenever that addition rounds. The plant web shipped
    /// the defect (a finished Field reading 99%); the animal web did **not**, because every taming
    /// multiplier in the shipped roster (`1.0`, `1.25`, `2.0`, `5.0`) makes `base` exactly
    /// representable. `taming_cost_multiplier` is a per-species playtest dial validated only as
    /// *positive and finite*, so that is luck rather than a property — retune one species to `1.06`
    /// and a closed pen reads 99%.
    ///
    /// So this sweeps the **shipped roster's own span** rather than the four values in it: the claim
    /// is about what the dial may be moved to, and pinning only today's four would pass with the
    /// meter wired to anything.
    #[test]
    fn a_pen_the_herd_holds_publishes_a_full_meter_at_every_taming_price() {
        let fauna = FaunaConfig::builtin();
        let ladder = LadderConfig::builtin();
        // The dial's own shipped span — read off the roster rather than copied, so a retune that
        // widens it widens the sweep.
        let cheapest = fauna
            .species
            .values()
            .map(|def| def.taming_cost_multiplier)
            .fold(f32::INFINITY, f32::min);
        let dearest = fauna
            .species
            .values()
            .map(|def| def.taming_cost_multiplier)
            .fold(f32::NEG_INFINITY, f32::max);
        assert!(
            dearest > cheapest,
            "PRECONDITION: the roster must price taming at more than one figure, or there is no \
             span to sweep"
        );

        let mut prices_that_round = 0_u32;
        for sample in 0..TAMING_PRICE_SAMPLES {
            let multiplier =
                cheapest + (dearest - cheapest) * sample as f32 / (TAMING_PRICE_SAMPLES - 1) as f32;
            let (mut herd, _, _) = herd_at(WILD);
            herd.taming_cost_multiplier = multiplier;
            // The price is a field the standing derives from, so the position is re-seated through
            // the one mutator after it moves.
            herd.set_ladder_position(RUNG_UNSTARTED, &ladder);
            let (base, width) = herd.rung_span(shipped::animal_pen(), &ladder);
            if base + width - base != width {
                prices_that_round += 1;
            }
            herd.accrue_corral(
                FactionId(0),
                WORK_ENOUGH_FOR_ANY_PEN,
                &ladder,
                herd.position(),
            );

            assert!(
                herd.corral_meter_full(),
                "PRECONDITION at taming price {multiplier}: {WORK_ENOUGH_FOR_ANY_PEN} work must \
                 close a fence costing {width}"
            );
            let done = herd.rung_work_done(shipped::animal_pen(), &ladder);
            assert_eq!(
                crate::intensification::build_fraction(done, width),
                A_FULL_METER,
                "a pen the herd HOLDS must publish a full meter: taming price {multiplier} puts \
                 the rung's base at {base}, the position stands at {} and the meter read {done}",
                herd.ladder_position()
            );
        }

        assert!(
            prices_that_round > 0,
            "PRECONDITION: the sweep must contain prices where `fl(base + width) − base` is not \
             `width`, or it cannot tell the defect from the fix"
        );
    }

    /// **THE SAME BOUNDARY SNAP APPLIES TO A HERD**: a position that round-off leaves a hair under
    /// the pastoral rung's top keeps the tamed rung, exactly as the plant twin keeps its tended one.
    #[test]
    fn a_herd_a_hair_under_the_pastoral_top_keeps_the_tamed_rung() {
        let ladder = LadderConfig::builtin();
        let (mut herd, _, _) = herd_at(WHOLLY_TAMED);
        let (base, width) = herd.rung_span(shipped::animal_pastoral(), &ladder);
        let top = base + width;
        let hair = top * f32::EPSILON * crate::intensification::BOUNDARY_ROUND_OFF_ULPS / 2.0;
        herd.set_ladder_position(top - hair, &ladder);
        assert_eq!(herd.ladder_position, top, "snapped onto the boundary");
        assert!(herd.is_domesticated(), "and so still tamed");
    }

    /// **THE PEN STILL SNAPS, and `partial_credit: on_completion` is what does it** — half a fence is
    /// not half a pen, so the animals are still roaming and nothing about them has changed.
    ///
    /// Asserted at **99% and at 100%** of the pen's own span, because a rung that had silently become
    /// continuous would differ from the step only in the last percent.
    #[test]
    fn the_pen_still_snaps_at_the_fence() {
        let fauna = FaunaConfig::builtin();
        let ladder = LadderConfig::builtin();
        let seat = |fraction_of_pen: f32| -> Herd {
            let (mut herd, _, _) = herd_at(WHOLLY_TAMED);
            let (base, width) = herd.rung_span(shipped::animal_pen(), &ladder);
            herd.set_ladder_position(base + width * fraction_of_pen, &ladder);
            herd
        };

        const ALL_BUT_CLOSED: f32 = 0.99;
        let nearly = seat(ALL_BUT_CLOSED);
        let closed = seat(WHOLLY_TAMED);

        // **THE PRECONDITION** — the two fixtures really are on either side of the fence.
        assert!(
            !nearly.corral_meter_full() && closed.corral_meter_full(),
            "fixture: the pair must straddle the fence"
        );
        assert!(
            (nearly.ladder_position() - closed.ladder_position()).abs() > 0.0,
            "fixture: and they must be different positions"
        );

        let wholly_tamed = herd_at(WHOLLY_TAMED).0;
        let pastoral_density = herd_density_gain(&wholly_tamed.standing(), &wholly_tamed, &fauna);
        assert!(
            (herd_density_gain(&nearly.standing(), &nearly, &fauna) - pastoral_density).abs()
                < 1e-4,
            "a fence 99% up buys NOTHING — the herd holds what a pastoral herd holds"
        );
        assert!(
            herd_density_gain(&closed.standing(), &closed, &fauna) > pastoral_density,
            "…and the last percent buys all of it"
        );

        // The escape RATE and the GRACE step with it, through the keeping rung.
        let grace_of = |herd: &Herd| {
            herd_keeping_rung(herd, &ladder)
                .map(|rung| rung.upkeep_grace_turns())
                .expect("a managed herd stands on a keeping rung")
        };
        assert_eq!(
            grace_of(&nearly),
            ladder.rung(shipped::animal_pastoral()).upkeep_grace_turns(),
            "a herd part-way through a fence is forgiven on the PASTORAL grace"
        );
        assert_eq!(
            grace_of(&closed),
            ladder.rung(shipped::animal_pen()).upkeep_grace_turns(),
            "…and on the pen's own the moment the fence closes"
        );
    }

    /// **⛔ THE §2.8 INVARIANT: THE COST AND THE BENEFIT MOVE TOGETHER.** At *any* position, the
    /// fraction of the way up the rung the bill has climbed is the fraction the payout has climbed.
    /// Swept rather than spot-checked, because the defect this arc fixed was visible only as a
    /// *shape*: the cost was a step at position `0+` and the benefit a step at the rung's top.
    #[test]
    fn the_cost_and_the_benefit_move_together() {
        let (wild, fauna, ladder) = herd_at(WILD);
        let (tame, _, _) = herd_at(WHOLLY_TAMED);

        let cost_span = (
            herd_upkeep_demand(&wild, &fauna, &ladder),
            herd_upkeep_demand(&tame, &fauna, &ladder),
        );
        let benefit_span = (
            herd_density_gain(&wild.standing(), &wild, &fauna),
            herd_density_gain(&tame.standing(), &tame, &fauna),
        );
        assert!(
            cost_span.1 > cost_span.0 && benefit_span.1 > benefit_span.0,
            "fixture: both must climb across the rung, or the equality is 0/0"
        );

        for step in 0..=10 {
            let fraction = step as f32 / 10.0;
            let (herd, _, _) = herd_at(fraction);
            let cost_share = (herd_upkeep_demand(&herd, &fauna, &ladder) - cost_span.0)
                / (cost_span.1 - cost_span.0);
            let benefit_share = (herd_density_gain(&herd.standing(), &herd, &fauna)
                - benefit_span.0)
                / (benefit_span.1 - benefit_span.0);
            assert!(
                (cost_share - benefit_share).abs() < 1e-4,
                "at {fraction} up the rung the herd has {cost_share} of the cost and \
                 {benefit_share} of the benefit — §2.8 says those are one number"
            );
        }
    }

    // ---------------------------------------------------------------------------------------------
    // THE FLOOR SQUEEZE (`docs/plan_standing_upkeep.md` §4.14) — the growth-share backstop
    // ---------------------------------------------------------------------------------------------

    /// **⛔ THE DEGENERACY THE BACKSTOP MUST NOT BREAK.** `floor = 1.0` means *"leave the whole herd
    /// standing"*, and it is the escapement room reading `0` **by construction** that makes it mean
    /// that. A flat growth share would have made it cull every turn — the take would have become
    /// `share × growth` on a floor that exists to take nothing.
    ///
    /// `growth × (1 − floor)` is what makes it survive **without a special case**: at `floor = 1.0`
    /// the factor is `× 0`, so the take is nothing and the build's gate refuses, continuously rather
    /// than by a branch.
    ///
    /// Run on a herd **below `K` and growing**, because that is the only fixture that can tell the
    /// two apart: at `K` the growth is zero and a broken backstop would look correct.
    #[test]
    fn a_full_floor_takes_nothing_and_refuses_the_build() {
        const LEAVE_IT_ALL_STANDING: f32 = 1.0;
        const WELL_BELOW_CAPACITY: f32 = 0.4;
        let (mut herd, fauna, _) = herd_at(WILD);
        herd.carrying_capacity = 1200.0;
        herd.biomass = herd.carrying_capacity * WELL_BELOW_CAPACITY;
        herd.biomass_before_regrowth = herd.biomass;
        // **KEPT, or it does not grow at all.** `regrow_biomass`'s `abandoned_pastoral` gate zeroes
        // the growth of an owned herd whose keeping went wholly unmet — and `herd_at` records an
        // owner. A fixture that skipped this would assert against a frozen herd and pass on a
        // backstop that shared nothing.
        herd.upkeep_supplied = ONE_KEEPER_LOAD;
        regrow_biomass(&mut herd, &fauna);

        // **THE PRECONDITION** — the herd really is growing, or `× 0` is indistinguishable from
        // `× anything` and this test passes on a broken backstop.
        assert!(
            herd.growth_this_turn() > 0.0,
            "fixture: the herd must be growing, or the whole point of the backstop is untested"
        );
        assert!(
            herd.biomass < herd.carrying_capacity,
            "fixture: …which means it must be below its own capacity"
        );

        assert_eq!(
            growth_share(LEAVE_IT_ALL_STANDING, herd.growth_this_turn()),
            0.0,
            "a floor that leaves everything standing shares none of the growth"
        );
        assert_eq!(
            herd_take_room(&herd, LEAVE_IT_ALL_STANDING, &fauna),
            0.0,
            "…so there is nothing to take — which is what `floor = 1.0` MEANS"
        );
        // And the build gate reads that same zero, so watching still builds nothing.
        assert_eq!(
            hunt_take_room(
                LEAVE_IT_ALL_STANDING,
                herd.biomass,
                herd_capacity(&herd, &fauna),
                herd.growth_this_turn(),
            ),
            0.0,
            "…and the build's gate refuses it, exactly as the escapement room alone used to"
        );
    }

    /// **⛔ THE TWO GATES ARE DIFFERENT QUESTIONS, AND EXACTLY ONE OF THEM WIDENED.**
    ///
    /// They were one bool, and that is what stalled a tame forever. Splitting them is the fix; this
    /// pins the split at the seam, because a test that drives the take room directly would pass with
    /// the two re-merged in either direction.
    ///
    /// On a herd **below its floor but growing** — the exact state a tame's own `K` creates — the two
    /// must disagree:
    /// - the **build**'s seam ([`herd_take_room`]) is positive: there is a herd here to gentle;
    /// - the **lesson**'s seam ([`hunt_escapement_ceiling`]) is zero: nothing stands above the floor,
    ///   so watching teaches nothing.
    ///
    /// Merging them **either way** breaks a real thing. Widening the lesson opens
    /// `intensification::learn_multiplier`'s self-limit — a near-`1.0` floor would farm knowledge at
    /// ×2 for free, which its own doc forbids clamping. Narrowing the build restores the stall.
    #[test]
    fn the_build_gate_widened_and_the_lessons_gate_did_not() {
        const HALF_THE_STOCK: f32 = 0.5;
        let (mut herd, fauna, _) = herd_at(WILD);
        herd.carrying_capacity = 1200.0;
        // Below its floor — where a tame's own density gain puts a herd that started on it.
        herd.biomass = herd.carrying_capacity * 0.4;
        herd.biomass_before_regrowth = herd.biomass;
        herd.upkeep_supplied = ONE_KEEPER_LOAD;
        regrow_biomass(&mut herd, &fauna);

        // **THE PRECONDITION** — the state really is the interesting one: below the floor, growing.
        assert!(
            herd.growth_this_turn() > 0.0,
            "fixture: the herd must be growing, or the two seams agree for a boring reason"
        );

        let lesson_seam =
            hunt_escapement_ceiling(HALF_THE_STOCK, herd.biomass, herd_capacity(&herd, &fauna));
        let build_seam = herd_take_room(&herd, HALF_THE_STOCK, &fauna);

        assert_eq!(
            lesson_seam, 0.0,
            "the LESSON's gate stays the pure escapement room, and it is empty here — watching \
             teaches nothing, which is what stops a near-1.0 floor farming knowledge for free"
        );
        assert!(
            build_seam > 0.0,
            "…while the BUILD's gate reads what the take will pay, and there is a herd here to \
             gentle ({build_seam})"
        );
    }

    /// **THE BACKSTOP PAYS WHERE THE ROOM CANNOT** — a herd pushed below its own floor by the `K` its
    /// taming raised still hands over the share of the turn's growth its floor left takeable.
    ///
    /// The pair is the test: **the escapement room really is zero** (or the `max` is selecting the
    /// room and the backstop is untested), and the take room is nevertheless positive.
    #[test]
    fn a_herd_below_its_climbing_floor_still_hands_over_the_growth_share() {
        const HALF_THE_STOCK: f32 = 0.5;
        let (mut herd, fauna, _) = herd_at(WILD);
        herd.carrying_capacity = 1200.0;
        // Below the floor: the taming raised `K` out from under it.
        herd.biomass = herd.carrying_capacity * 0.4;
        herd.biomass_before_regrowth = herd.biomass;
        // **KEPT, or it does not grow at all.** `regrow_biomass`'s `abandoned_pastoral` gate zeroes
        // the growth of an owned herd whose keeping went wholly unmet — and `herd_at` records an
        // owner. A fixture that skipped this would assert against a frozen herd and pass on a
        // backstop that shared nothing.
        herd.upkeep_supplied = ONE_KEEPER_LOAD;
        regrow_biomass(&mut herd, &fauna);

        let room =
            hunt_escapement_ceiling(HALF_THE_STOCK, herd.biomass, herd_capacity(&herd, &fauna));
        assert_eq!(
            room, 0.0,
            "fixture: the herd must be BELOW its floor, or the escapement room is what pays and \
             the backstop is untested ({room})"
        );
        let growth = herd.growth_this_turn();
        assert!(growth > 0.0, "fixture: and it must be growing");

        let take = herd_take_room(&herd, HALF_THE_STOCK, &fauna);
        assert!(
            (take - growth * HALF_THE_STOCK).abs() < 1e-3,
            "it hands over the share of the growth the floor left takeable: {take} against {}",
            growth * HALF_THE_STOCK
        );
        assert!(
            take > 0.0,
            "…so the build's gate no longer refuses a herd its own improvement pushed under"
        );
    }

    /// **⛔ AND THE PUBLISHED ROW PAYS IT TOO** — the animal twin of
    /// `forage::tests::a_patch_below_its_climbing_floor_publishes_the_take_it_will_hand_over`, and
    /// the same defect: [`SourceYieldForecast::ceiling_at`] read the bare escapement room while
    /// [`herd_take_room`] carried the backstop, so on a herd its own Tame pushed under its floor the
    /// sim handed the hunters `growth × (1 − floor)` while the row beside it published `actual 0`,
    /// `range 0` and no useful crew.
    ///
    /// **Asserted against the take itself**, run through the shipped `hunt_take` on the herd the row
    /// is about — one Logistics regrowth on ([`next_turns_quarry`]) — because a comparison against a
    /// re-derived formula passes with both sides wrong in the same way.
    ///
    /// **The fixture is a BOAR rather than the aurochs the rest of this section uses**, and that is
    /// load-bearing: the animal take lands in whole bodies, and an aurochs' growth share at this
    /// squeeze is a fraction of its 120-unit body, so both sides would agree on a quantised zero and
    /// the test would pass against the defect. The precondition below states it.
    /// ⛔ **A JUST-FINISHED RUNG STARTS WITH ITS FULL GRACE, on the animal web too.** A herd whose
    /// keepers ran short through its Tame carries a neglect counter well past the grace; the turn
    /// the Tame completes, that counter resets, so the tamed herd is not shed on its first short turn.
    /// A position that FALLS resets nothing.
    #[test]
    fn a_completed_tame_resets_the_neglect_counter() {
        const BOAR: &str = "Wild Boar";
        const WILD_CEILING: f32 = 2_000.0;
        /// A shortfall run longer than any rung's grace.
        const NEGLECTED_THROUGH_THE_BUILD: u16 = 9;
        let fauna = FaunaConfig::builtin();
        let ladder = LadderConfig::builtin();
        let def = fauna
            .species_by_display(BOAR)
            .expect("the fixture names a shipped species");
        let mut herd = Herd::new(
            "game_grace".to_string(),
            BOAR.to_string(),
            SizeClass::Big,
            vec![UVec2::new(1, 1)],
            WILD_CEILING,
            WILD_CEILING,
            def.fodder_per_biomass,
            def.regrowth_rate.expect("a tameable species breeds"),
            def.body_mass,
            shipped::root_standing(shipped::animal()),
        );
        herd.taming_cost_multiplier = fauna.taming_cost_multiplier_for(BOAR);
        herd.neglect_turns = NEGLECTED_THROUGH_THE_BUILD;
        assert!(
            herd.tame_outright(FactionId(0), &ladder),
            "fixture: the species must be tameable"
        );
        assert_eq!(
            herd.neglect_turns, NEGLECT_NONE,
            "the turn the Tame completes, the herd's neglect counter resets"
        );
        herd.neglect_turns = NEGLECTED_THROUGH_THE_BUILD;
        let position = herd.ladder_position();
        herd.set_ladder_position(position, &ladder);
        assert_eq!(
            herd.neglect_turns, NEGLECTED_THROUGH_THE_BUILD,
            "a position that does not rise a rung resets nothing"
        );
    }

    #[test]
    fn a_herd_below_its_climbing_floor_publishes_the_take_it_will_hand_over() {
        /// The shipped species whose body is light enough that a squeezed herd's growth share is
        /// still several whole animals — see this test's doc.
        const BOAR: &str = "Wild Boar";
        const HALF_THE_STOCK: f32 = 0.5;
        /// Enough hunters that the *herd*, not the party's reach, bounds the take.
        const HUNTERS: u32 = 20;
        /// The wild ceiling the fixture starts from, and the stock it stands at — half of it, so the
        /// herd is exactly on its floor **before** the Tame raises `K` out from under it. Sized so the
        /// growth share survives the retreat as at least one whole body: at `pastoral_gain` 1.25 a
        /// `1_000` ceiling's share is under two boar, and three in four of one-and-a-bit floors to none.
        const WILD_CEILING: f32 = 2_000.0;
        const ON_THE_WILD_FLOOR: f32 = WILD_CEILING * HALF_THE_STOCK;
        /// Horizons for the row's two projections; the assertion is on `actual`, so these only have
        /// to be live.
        const SHORT_HORIZON: u32 = 4;
        /// The reported band's width. It only moves `range`, which this test does not assert on —
        /// `actual` is the row's expectation whatever the band around it is.
        const RANGE_SIGMAS: f32 = 1.0;
        /// What one hunter hauls, in biomass — the reference rate the other forecast fixtures in
        /// this module pass.
        const PER_HUNTER_HAUL: f32 = 40.0;
        /// A band at neutral productivity — the row ships at this multiplier by contract.
        const NEUTRAL_OUTPUT: f32 = 1.0;
        /// Live draws of the take the row's expectation is held to.
        const SAMPLED_DRAWS: u64 = 2_000;
        /// How far the published expectation may sit from the sample mean, in standard errors.
        const SAMPLED_STANDARD_ERRORS: f32 = 3.0;

        let fauna = FaunaConfig::builtin();
        let ladder = LadderConfig::builtin();
        let def = fauna
            .species_by_display(BOAR)
            .expect("the fixture names a shipped species");
        let mut herd = Herd::new(
            "game_squeeze".to_string(),
            BOAR.to_string(),
            SizeClass::Big,
            vec![UVec2::new(1, 1)],
            ON_THE_WILD_FLOOR,
            WILD_CEILING,
            def.fodder_per_biomass,
            def.regrowth_rate.expect("a tameable species breeds"),
            def.body_mass,
            shipped::root_standing(shipped::animal()),
        );
        herd.taming_cost_multiplier = fauna.taming_cost_multiplier_for(BOAR);
        assert!(
            herd.tame_outright(FactionId(0), &ladder),
            "fixture: the species must be tameable, or `K` never climbs and there is no squeeze"
        );
        // **AND THE `K` THE TAME BOUGHT, THROUGH THE SHIPPED SEAM.** Domestication makes the land
        // hold more animals ([`herd_density_gain`]); in play the graze pass restamps
        // `carrying_capacity` with it each turn, and a synthetic herd has no pasture under it — so
        // the fixture applies the herd's own gain rather than naming a number. This is the squeeze:
        // `floor · K` climbs out from under a herd that was standing exactly on it.
        herd.carrying_capacity *= herd_density_gain(&herd.standing(), &herd, &fauna);

        // **THE PRECONDITIONS**, both on the herd the row is about — one Logistics regrowth on.
        let quarry = next_turns_quarry(&herd, &fauna);
        let capacity = herd_capacity(&quarry, &fauna);
        let room = hunt_escapement_ceiling(HALF_THE_STOCK, quarry.biomass, capacity);
        assert_eq!(
            room, 0.0,
            "fixture: the Tame must have raised `K` out from under the herd, or the escapement room \
             is what pays and the backstop is untested ({room})"
        );
        let backstop = herd_take_room(&quarry, HALF_THE_STOCK, &fauna);
        assert!(
            backstop > quarry.body_mass,
            "fixture: the growth share ({backstop}) must afford a whole body ({}), or both sides \
             agree on a quantised zero and the defect is invisible",
            quarry.body_mass
        );

        let party = HuntingParty::builtin_equipped();
        let published = hunt_source_yield_preview(
            &herd,
            &fauna,
            PER_HUNTER_HAUL,
            &party,
            NEUTRAL_OUTPUT,
            HUNTERS,
            NO_HANDS,
            HALF_THE_STOCK,
            SHORT_HORIZON,
            SHORT_HORIZON,
            RANGE_SIGMAS,
            // The sampled live take below runs at the sled's carry — a posted kill.
            false,
        );

        // **THE LIVE TAKE'S MEAN, SAMPLED.** A boar carries `wariness 0.25`, so the retreat is a real
        // distribution and `actual` is its expectation — the mean of the take over the draws, which
        // is not the take at the mean head count. So the shipped `hunt_take` is drawn at its own
        // seeds, each from the same next-turn herd, and the row is held to the sample mean.
        let handed_over: Vec<f32> = (0..SAMPLED_DRAWS)
            .map(|seed| {
                let mut taking = quarry.clone();
                let outcome = crate::systems::hunt_take(
                    &mut taking,
                    HUNTERS as f32,
                    HALF_THE_STOCK,
                    PER_HUNTER_HAUL,
                    &party,
                    &fauna,
                    // A resident band banks the whole take — the Hunt labor arm's own carry room.
                    f32::INFINITY,
                    HuntDraw::Seeded(seed),
                );
                herd_hunt_yield(&quarry, &fauna)
                    .apply(outcome.take.carried, NEUTRAL_OUTPUT)
                    .provisions
            })
            .collect();
        let draws = handed_over.len() as f32;
        let mean = handed_over.iter().sum::<f32>() / draws;
        let variance = handed_over
            .iter()
            .map(|take| (take - mean).powi(2))
            .sum::<f32>()
            / (draws - 1.0);
        let standard_error = (variance / draws).sqrt();

        assert!(
            mean > 0.0,
            "fixture: the take must hand over the growth share, or there is no disagreement to catch"
        );
        assert!(
            (published.actual - mean).abs() <= SAMPLED_STANDARD_ERRORS * standard_error,
            "the row publishes what the hunters are handed: {} against a live mean of {mean} \
             (standard error {standard_error})",
            published.actual
        );
    }

    fn herd_of_size(size: SizeClass, biomass: f32, cap: f32, fodder: f32) -> Herd {
        Herd::new(
            "game_test".to_string(),
            "Test Beast".to_string(),
            size,
            vec![UVec2::new(1, 1)],
            biomass,
            cap,
            fodder,
            WILD_TEST_REGROWTH_RATE,
            TEST_BODY_MASS,
            shipped::root_standing(shipped::animal()),
        )
    }

    /// **ONE DEFINITION OF A RUNG'S SUSTAINED MSY**: the chief's build proposals and the forecast
    /// read the same biomass, and the ladder is ordered on it (wild < pastoral < pen).
    #[test]
    fn a_rungs_msy_biomass_is_the_forecasts_and_orders_the_ladder() {
        let fauna = FaunaConfig::builtin();
        let mut herd = herd_of_size(SizeClass::Big, 1000.0, 1000.0, 0.06);
        herd.species = "Wild Boar".to_string();
        herd.regrowth_rate = 0.10;
        herd.husbandry_ceiling = Some(shipped::animal_pen());
        herd.body_mass = 50.0;
        let forecast = hunt_forecast(&herd, &fauna, 40.0, &HuntingParty::builtin_equipped(), 1.0);
        let wild = herd_msy_biomass_at(&herd, &fauna, HerdPayoff::Wild);
        let pastoral = herd_msy_biomass_at(&herd, &fauna, HerdPayoff::Pastoral);
        let pen = herd_msy_biomass_at(&herd, &fauna, HerdPayoff::Pen);
        assert!(wild > 0.0 && wild < pastoral && pastoral < pen);
        assert_eq!(pastoral, forecast.pastoral_yield_biomass);
        assert_eq!(pen, forecast.managed_yield_biomass);
    }

    /// The **Tame rung's payoff** (`pastoral_yield`) is what a Sustain hunt pays *once the herd is
    /// tamed* — the pastoral analog of `managed_yield`/`corralYield`. It exists so the client can
    /// quote Tame's `→ +Y` rather than only the wild hunt beside it, which hides that taming
    /// out-yields wild hunting. (It was named for the retired investment *dip*, which is what the
    /// during-building row used to read; the dip is gone — a build has its own crew — and the payoff
    /// this field carries never depended on it.)
    ///
    /// **Both payoffs are the SUSTAINED MSY on each rung's own ecology** — the long-run rate, which is
    /// `r`-dependent and so orders the ladder strictly: `pastoral_yield` **<** `managed_yield`, a
    /// strict step because only the ecology's `r` differs (pastoral `r×2` < pen `r×4`, MSY-capped).
    ///
    /// **The ladder is NOT visible against a stance ceiling, and cannot be** (`docs/plan_harvest_floor.md`
    /// §1, and the same note husbandry.md already carries for the pen). A stance ceiling is
    /// **constant escapement** — `B − floor·K`, a *stock* — so `r` cancels out of it entirely and a
    /// full herd's one-turn Sustain ceiling is `K/2` on **every** rung. Comparing it against a
    /// long-run rate compares a stock to a flow; that the stock is the larger number at `B = K` says
    /// nothing about the ladder. What the rungs buy is that the next animal comes sooner.
    #[test]
    fn the_tame_rung_advertises_its_payoff_above_wild_sustain() {
        let fauna = FaunaConfig::builtin();
        // A healthy Wild Boar herd at capacity — a pennable species (`husbandry_ceiling == pen`).
        let mut herd = herd_of_size(SizeClass::Big, 1000.0, 1000.0, 0.06);
        herd.species = "Wild Boar".to_string();
        herd.regrowth_rate = 0.10;
        herd.husbandry_ceiling = Some(shipped::animal_pen());
        herd.body_mass = 50.0;
        let forecast = hunt_forecast(&herd, &fauna, 40.0, &HuntingParty::builtin_equipped(), 1.0);

        // **The take is the hunters' own, whatever is being built beside them**
        // (`docs/plan_standing_upkeep.md` §2.2). The during-building *dip* this test was built
        // around is gone: a Tame is staffed in its own right, so what a Tame costs the hunt is the
        // hands that are on the Tame instead. What survives is that a wild hunt pays a real number
        // for the payoffs below to be compared against.
        let wild_sustain =
            forecast_expected_take(&forecast, DIP_VISIBLE_CREW as f32, PEAK_FLOOR).provisions;
        assert!(
            wild_sustain > 0.0,
            "liveness: the wild hunt must pay something for the rung payoffs to beat"
        );
        // The ladder, on the axis that can express it: the two rung PAYOFFS, each a sustained MSY on
        // its own ecology (r-dependent). Measured ≈ 0.75 < 1.5.
        assert!(
            forecast.pastoral_yield.provisions < forecast.managed_yield.provisions,
            "the pen's payoff out-yields taming's (Tame < Corral): tame {} vs corral {}",
            forecast.pastoral_yield.provisions,
            forecast.managed_yield.provisions,
        );
        // And the stance ceiling is the `r`-free escapement stock — the reason it is NOT on that
        // ladder. Pinned so nobody "fixes" the ordering above by putting a growth rate back into a
        // take ceiling.
        assert!(
            (forecast.ceiling_at(PEAK_FLOOR).provisions
                - herd.biomass * MSY_BIOMASS_FRACTION * fauna.hunt.provisions_per_biomass)
                .abs()
                < 1e-4,
            "a full herd's Sustain ceiling is exactly `B - K/2`, whatever its `r`: {}",
            forecast.ceiling_at(PEAK_FLOOR).provisions,
        );
    }

    /// **The forecast ceilings are the escapement stock the take actually pays, and they stay
    /// ORDERED** — pinned on a slow-breeder herd (Wild-Aurochs-shaped, `r ≈ 0.09`, one turn's regrowth
    /// lighter than one body) carrying a stale `hunt_credit`, which the resident path must now ignore
    /// completely (`Herd::hunt_credit` — the bank left with the rates it metered).
    ///
    /// What must hold at a single turn: `Sustain < Surplus < Deplete` (deeper floor ⇒ more standing
    /// stock takeable), and each build **dip** below the undipped stance it rides — the "Preparing +X"
    /// half of the client's row.
    ///
    /// **What is deliberately NOT asserted is dip-versus-payoff.** A dipped stance ceiling is a stock
    /// and a rung payoff is a long-run rate; ordering them was only meaningful while the stance was
    /// itself a rate. See `the_tame_rung_advertises_its_payoff_above_wild_sustain`.
    #[test]
    fn the_forecast_ceilings_are_the_escapement_stock_and_stay_ordered() {
        let fauna = FaunaConfig::builtin();
        // A healthy slow breeder at capacity (Wild-Aurochs-shaped): MSY < body_mass, so it banks credit.
        let mut herd = herd_of_size(SizeClass::Big, 1000.0, 1000.0, 0.06);
        herd.species = "Wild Aurochs".to_string();
        herd.regrowth_rate = 0.09;
        herd.husbandry_ceiling = Some(shipped::animal_pen());
        herd.body_mass = 50.0;
        herd.biomass_before_regrowth = herd.biomass;
        // Fill the kill-credit bank to a whole animal — the state that inflated the OLD ceiling. The
        // steady forecast must ignore it.
        herd.hunt_credit = herd.body_mass;

        let forecast = hunt_forecast(&herd, &fauna, 40.0, &HuntingParty::builtin_equipped(), 1.0);

        // Extractive ladder — deeper floor, more stock standing above it, unperturbed by the stale bank.
        assert!(
            forecast.ceiling_at(PEAK_FLOOR).provisions < forecast.ceiling_at(0.3).provisions
                && forecast.ceiling_at(0.3).provisions < forecast.ceiling_at(0.15).provisions,
            "extractive ceilings must ascend with the floor, and must not read the stale bank: \
             sustain {} surplus {} deplete {}",
            forecast.ceiling_at(PEAK_FLOOR).provisions,
            forecast.ceiling_at(0.3).provisions,
            forecast.ceiling_at(0.15).provisions,
        );
        // **A CEILING NO LONGER CARRIES A DIP AT ALL** (`docs/plan_harvest_floor.md` §3.1): the
        // build fraction moved onto crew throughput, which is what makes `ceiling_at` linear in the
        // terms already on the wire and therefore composable by the client. Pinned positively —
        // every rung reads the identical ceiling at a given floor — because "the dip is gone from
        // here" is the property that would silently regress if someone put it back.
        let expected = |crew, floor| forecast_expected_take(&forecast, crew, floor).provisions;
        for floor in [PEAK_FLOOR, 0.3, 0.15] {
            assert!(
                (forecast.ceiling_at(floor).provisions
                    - escapement_ceiling(floor, herd.biomass, herd.carrying_capacity)
                        * fauna.hunt.provisions_per_biomass)
                    .abs()
                    < 1e-4,
                "the ceiling at {floor} is `max(0, B − floor·K) × rate` and nothing else — the \
                 expression the client composes: {}",
                forecast.ceiling_at(floor).provisions
            );
        }
        // **A verb in flight moves NOTHING about the take** (`docs/plan_standing_upkeep.md` §2.2)
        // — the ceiling never carried a dip, and now neither does the crew: a build is staffed in
        // its own right, so the hunters carry what hunters carry. Asked at a staffing the carry
        // binds, which is where a dip would have been visible if one were left.
        let take = expected(DIP_VISIBLE_CREW as f32, PEAK_FLOOR);
        assert!(
            take > 0.0,
            "liveness: this staffing must actually take something"
        );
        // **A deeper floor still takes more now** — the pressure axis is the player's own and the
        // build does not touch it, which is the separation the three allocations complete.
        assert!(
            expected(DIP_VISIBLE_CREW as f32, 0.15) >= take,
            "a deeper floor never takes less"
        );
        // The rung PAYOFFS still climb — the axis on which the ladder is expressible at a single turn.
        assert!(
            forecast.pastoral_yield.provisions < forecast.managed_yield.provisions,
            "the payoff ladder must climb Tame < Corral: tame {} corral {}",
            forecast.pastoral_yield.provisions,
            forecast.managed_yield.provisions,
        );
        // The stale bank changed nothing: the ceiling is exactly the escapement stock.
        assert!(
            (forecast.ceiling_at(PEAK_FLOOR).provisions
                - herd.biomass * MSY_BIOMASS_FRACTION * fauna.hunt.provisions_per_biomass)
                .abs()
                < 1e-4,
            "the Sustain ceiling is `B - K/2`, not `B - K/2 + credit`: {}",
            forecast.ceiling_at(PEAK_FLOOR).provisions,
        );
    }

    /// A **forage patch** and a **penned herd** never offer the `Tame` verb, so their forecast
    /// advertises no pastoral payoff (`pastoral_yield == 0`) — the mirror of `ceiling_tame == 0` on the
    /// plant side and of `managed()` collapsing the axis on a rung-3 source.
    #[test]
    fn a_penned_herd_advertises_no_tame_payoff() {
        let fauna = FaunaConfig::builtin();
        let mut herd = herd_of_size(SizeClass::Big, 1000.0, 1000.0, 0.06);
        herd.species = "Wild Boar".to_string();
        herd.husbandry_ceiling = Some(shipped::animal_pen());
        herd.corralled_at = Some(UVec2::new(1, 1));
        let forecast = hunt_forecast(&herd, &fauna, 40.0, &HuntingParty::builtin_equipped(), 1.0);
        assert_eq!(
            forecast.pastoral_yield, NO_PASTORAL_YIELD,
            "a penned herd is past taming — no Tame payoff to advertise",
        );
    }

    /// Grazing 2d-δ: a `Wild`-ceiling herd never accrues domestication (and never picks up an owner),
    /// a `Pastoral` one tames but cannot be penned, and a `Pen` one climbs the whole ladder.
    #[test]
    fn husbandry_ceiling_gates_taming_and_penning() {
        let faction = FactionId(7);

        let mut wild = herd_of_size(SizeClass::Big, 600.0, 1200.0, 0.05);
        wild.husbandry_ceiling = Some(shipped::animal_wild());
        assert!(!wild.can_domesticate(shipped::ladder()) && !wild.can_pen(shipped::ladder()));
        wild.tame_outright(faction, &LadderConfig::builtin());
        assert_eq!(wild.ladder_position(), 0.0, "a wild herd never tames");
        assert_eq!(wild.owner, None, "and never picks up an owner");

        let mut pastoral = herd_of_size(SizeClass::Migratory, 4000.0, 9000.0, 0.05);
        pastoral.husbandry_ceiling = Some(shipped::animal_pastoral());
        assert!(
            pastoral.can_domesticate(shipped::ladder()) && !pastoral.can_pen(shipped::ladder())
        );
        pastoral.tame_outright(faction, &LadderConfig::builtin());
        assert!(
            pastoral.is_domesticated() && pastoral.owner == Some(faction),
            "a pastoral herd tames fine"
        );

        let mut pen = herd_of_size(SizeClass::Small, 100.0, 200.0, 0.10);
        pen.husbandry_ceiling = Some(shipped::animal_pen());
        assert!(
            pen.can_domesticate(shipped::ladder()) && pen.can_pen(shipped::ladder()),
            "a pen herd climbs the full ladder"
        );
    }

    #[test]
    fn graze_range_radius_maps_from_size_class() {
        let fauna = FaunaConfig::builtin();
        // Small game sits on its one tile; big game roams a 1-hex footprint.
        assert_eq!(
            herd_of_size(SizeClass::Small, 100.0, 200.0, 0.1).graze_range_radius(None),
            0
        );
        assert_eq!(
            herd_of_size(SizeClass::Big, 800.0, 1200.0, 0.05).graze_range_radius(None),
            1
        );
        // Migratory grazes its whole loiter cluster = the species' loiter_radius.
        let mammoth = fauna.species_by_display("Thunder Mammoths");
        assert_eq!(
            herd_of_size(SizeClass::Migratory, 9000.0, 12000.0, 0.011).graze_range_radius(mammoth),
            mammoth.map(|d| d.loiter_radius).unwrap()
        );
        // With no resolvable species row, a migratory herd falls back to the loiter default.
        assert_eq!(
            herd_of_size(SizeClass::Migratory, 9000.0, 12000.0, 0.011).graze_range_radius(None),
            default_loiter_radius()
        );
    }

    fn full_patch(x: u32, cap: f32) -> GrazePatch {
        GrazePatch::new(UVec2::new(x, 0), cap)
    }

    /// **A demand the range covers is returned EXACTLY**, never `(demand / available) × available`,
    /// which is an ulp under the demand for some pairs. `footprint_intake` over the herd's demand
    /// is the pen's fed fraction, so an ulp short read as a famine (`fed < 1`) and the "pen is
    /// starving" line fired on a pen whose grass fed it in full.
    #[test]
    fn a_demand_the_range_covers_is_returned_exactly() {
        const CAP: f32 = 240.0;
        const FLOOR_FRACTION: f32 = 0.02;
        const DEMANDS_TRIED: u32 = 3000;
        const DEMAND_STEP: f32 = 0.0137;
        for step in 1..=DEMANDS_TRIED {
            let demand = step as f32 * DEMAND_STEP;
            let mut graze = GrazeRegistry::default();
            graze.patches.insert(UVec2::new(0, 0), full_patch(0, CAP));
            graze
                .patches
                .insert(UVec2::new(1, 0), full_patch(1, CAP * 0.7));
            let range = [UVec2::new(0, 0), UVec2::new(1, 0)];
            let taken = graze_take(&mut graze, &range, demand, FLOOR_FRACTION);
            assert_eq!(taken, demand, "demand {demand} came back as {taken}");
        }
    }

    #[test]
    fn graze_take_draws_down_proportionally_and_respects_the_reseed_floor() {
        const CAP: f32 = 240.0;
        const FLOOR_FRACTION: f32 = 0.02;
        let mut graze = GrazeRegistry::default();
        // Two full tiles in range + one absent (barren) tile that must contribute nothing.
        graze.patches.insert(UVec2::new(0, 0), full_patch(0, CAP));
        graze.patches.insert(UVec2::new(1, 0), full_patch(1, CAP));
        let range = [UVec2::new(0, 0), UVec2::new(1, 0), UVec2::new(2, 0)];

        // A modest demand is split proportionally (both patches equal → equal draw), never below floor.
        graze_take(&mut graze, &range, 48.0, FLOOR_FRACTION);
        let a = graze.patch(UVec2::new(0, 0)).unwrap().biomass;
        let b = graze.patch(UVec2::new(1, 0)).unwrap().biomass;
        assert!(
            (a - b).abs() < 1e-4,
            "equal patches drawn equally: {a} vs {b}"
        );
        assert!(
            (a - (CAP - 24.0)).abs() < 1e-3,
            "each of two tiles paid half of 48: {a}"
        );
        assert!(
            graze.patch(UVec2::new(2, 0)).is_none(),
            "barren tile stays absent"
        );

        // An enormous demand cannot drive a patch below its reseed floor.
        graze_take(&mut graze, &range, 1e9, FLOOR_FRACTION);
        let floor = FLOOR_FRACTION * CAP;
        for x in [0u32, 1] {
            let biomass = graze.patch(UVec2::new(x, 0)).unwrap().biomass;
            assert!(
                (biomass - floor).abs() < 1e-3,
                "an overgrazed tile floors at the reseed floor, not 0: {biomass} vs {floor}"
            );
        }
    }

    /// Grazing draws a patch down, and once the herd stops eating it the patch **recovers** toward
    /// capacity via the shared reseeding regrowth curve — overgrazing is never permanent (the reseed
    /// floor + logistic climb). This pins the draw-down + recovery loop at the helper level.
    #[test]
    fn a_grazed_patch_recovers_after_the_herd_moves_on() {
        const CAP: f32 = 240.0;
        const FLOOR_FRACTION: f32 = 0.02;
        let regrowth_rate = FaunaConfig::builtin().graze.ecology.regrowth_rate;
        let mut graze = GrazeRegistry::default();
        graze.patches.insert(UVec2::new(0, 0), full_patch(0, CAP));
        let range = [UVec2::new(0, 0)];

        // Herd present: eat hard for several turns → the tile is drawn well down.
        for _ in 0..8 {
            graze_take(&mut graze, &range, 60.0, FLOOR_FRACTION);
        }
        let grazed = graze.patch(UVec2::new(0, 0)).unwrap().biomass;
        assert!(
            grazed < 0.6 * CAP,
            "sustained grazing draws the range down: {grazed}"
        );

        // Herd moves on: no more grazing, only regrowth (the very next system each turn). It climbs back.
        let patch = graze.patch_mut(UVec2::new(0, 0)).unwrap();
        for _ in 0..40 {
            patch.biomass = reseeding_logistic_regrowth(
                patch.biomass,
                patch.carrying_capacity,
                regrowth_rate,
                FLOOR_FRACTION,
            );
        }
        assert!(
            patch.biomass > 0.9 * CAP,
            "an ungrazed patch recovers toward capacity: {}",
            patch.biomass
        );
    }

    // A tiny hand-built world to exercise the graze-aware roam directly through `advance_herds`.
    fn roam_world(barren_gap: bool) -> bevy::prelude::World {
        use sim_runtime::TerrainType;

        let mut world = bevy::prelude::World::default();
        let mut config = SimulationConfig::builtin();
        config.grid_size = UVec2::new(5, 1);
        config.map_topology.wrap_horizontal = false;
        config.map_seed = 42;
        world.insert_resource(config);
        world.insert_resource(FaunaConfigHandle::default());
        world.insert_resource(LadderConfigHandle::default());
        world.insert_resource(crate::combat_config::CombatConfigHandle::default());
        world.insert_resource(SimulationTick::default());
        world.insert_resource(HerdTelemetry::default());
        world.insert_resource(HerdDensityMap::default());

        // A 5×1 strip of land; graze patches on every tile EXCEPT x=2 when `barren_gap` (that tile is
        // then "barren" — land with no pasture, the case a grazer must refuse to cross).
        let tiles: Vec<_> = (0..5)
            .map(|x| {
                world
                    .spawn(Tile {
                        position: UVec2::new(x, 0),
                        terrain: TerrainType::PrairieSteppe,
                        ..Default::default()
                    })
                    .id()
            })
            .collect();
        world.insert_resource(TileRegistry {
            tiles,
            width: 5,
            height: 1,
        });
        let mut graze = GrazeRegistry::default();
        for x in 0..5 {
            if barren_gap && x == 2 {
                continue;
            }
            graze.patches.insert(UVec2::new(x, 0), full_patch(x, 240.0));
        }
        world.insert_resource(graze);

        // A big-game herd at x=1 whose next anchor is x=4 — its path east runs straight through x=2.
        let mut herd = herd_of_size(SizeClass::Big, 240.0, 240.0, 0.0);
        herd.route = vec![UVec2::new(1, 0), UVec2::new(4, 0)];
        herd.current_pos = UVec2::new(1, 0);
        herd.step_index = 0;
        herd.dwell_remaining = 0;
        herd.roam = RoamState::GrazeWander;
        let mut registry = HerdRegistry::default();
        registry.herds.push(herd);
        world.insert_resource(registry);
        world
    }

    #[test]
    fn roam_never_steps_onto_a_barren_tile_it_could_avoid() {
        use bevy::ecs::system::RunSystemOnce;
        // Positive control: with pasture all the way, the herd steps east onto x=2.
        let mut open = roam_world(false);
        open.run_system_once(advance_herds);
        let pos = open.resource::<HerdRegistry>().herds[0].current_pos;
        assert_eq!(
            pos,
            UVec2::new(2, 0),
            "with grass everywhere the herd advances east"
        );

        // With x=2 barren, the only distance-reducing step is dead ground → the herd stays put rather
        // than crossing it. It never ends the turn on the zero-graze tile.
        let mut gapped = roam_world(true);
        gapped.run_system_once(advance_herds);
        let pos = gapped.resource::<HerdRegistry>().herds[0].current_pos;
        assert_eq!(
            pos,
            UVec2::new(1, 0),
            "the herd refuses to cross barren ground"
        );
        assert_ne!(pos, UVec2::new(2, 0));
    }

    // --- `drift_to_owner` (Intensification ladder slice 3b, §3 dial 4) ------------------------------

    /// Tame the strip world's herd for `faction` — the real accrual (never a fabricated flag), so the
    /// husbandry ceiling still has its say.
    fn tame_the_herd(world: &mut bevy::prelude::World, faction: FactionId) {
        let mut registry = world.resource_mut::<HerdRegistry>();
        registry.herds[0].tame_outright(faction, &LadderConfig::builtin());
        assert!(registry.herds[0].is_domesticated());
    }

    /// Plant a resident band of `faction` on the strip's tile `x` — the camp a tamed herd drifts to.
    fn camp_at(
        world: &mut bevy::prelude::World,
        x: u32,
        faction: FactionId,
    ) -> bevy::prelude::Entity {
        let tile = world.resource::<TileRegistry>().index(x, 0).expect("tile");
        world
            .spawn((
                ResidentBand,
                PopulationCohort {
                    home: tile,
                    current_tile: tile,
                    size: 30,
                    children: scalar_zero(),
                    working: scalar_from_f32(30.0),
                    elders: scalar_zero(),
                    stores: crate::components::LocalStore::new(),
                    morale: scalar_one(),
                    last_food_consumption: 0.0,
                    last_food_need: 0.0,
                    fed_party_workers: Default::default(),
                    last_food_spoiled: 0.0,
                    last_food_into_store: 0.0,
                    last_food_miscounted: 0.0,
                    last_food_from_store: 0.0,
                    last_food_kept: 0.0,
                    last_turn_food_transfers: Default::default(),
                    last_turn_fodder_transfers: Default::default(),
                    last_turn_transfer_crossings: Vec::new(),
                    last_morale_delta: scalar_zero(),
                    last_morale_cause: crate::components::MoraleCause::None,
                    last_morale_contributions: Default::default(),
                    last_fertility_factors: Default::default(),
                    last_breeding: Default::default(),
                    discontent_fraction: scalar_zero(),
                    grievance: scalar_zero(),
                    last_emigrated: 0,
                    last_immigrated: 0,
                    age_turns: 0,
                    generation: 0,
                    faction,
                    knowledge: Vec::new(),
                    founding_lines: crate::lineage::FoundingLines::founded(
                        crate::components::BandId(0),
                        crate::lineage::MIN_BAND_LINES,
                    ),
                    belief_anchor: None,
                    last_belief_relay_hops: 0,
                    predators_kept_off: 0,
                    last_cohesion: Default::default(),
                    pending_war_shock: Default::default(),
                    last_camp_battle: None,
                    wounds: Default::default(),
                    last_leadership: Default::default(),
                },
            ))
            .id()
    }

    /// A camp whose band holds a Hunt row of `workers` hands on the strip's herd - the band that
    /// KEEPS it.
    fn keeping_camp_at(
        world: &mut bevy::prelude::World,
        x: u32,
        faction: FactionId,
        band: u64,
        workers: u32,
    ) {
        let herd_id = world.resource::<HerdRegistry>().herds[0].id.clone();
        let mut allocation = LaborAllocation::default();
        allocation.set_assignment(
            LaborTarget::Hunt {
                fauna_id: herd_id,
                floor: crate::components::DEFAULT_ESCAPEMENT_FLOOR,
                move_with_herd: false,
            },
            workers,
            workers,
            None,
        );
        let camp = camp_at(world, x, faction);
        world.entity_mut(camp).insert((BandId(band), allocation));
    }

    /// The strip world's herd stands mid-strip at x=2 with grass on every tile, tamed for `owner`.
    fn tamed_mid_strip(owner: FactionId) -> bevy::prelude::World {
        let mut world = roam_world(false);
        world.resource_mut::<HerdRegistry>().herds[0].current_pos = UVec2::new(2, 0);
        tame_the_herd(&mut world, owner);
        world
    }

    fn herd_x(world: &bevy::prelude::World) -> u32 {
        world.resource::<HerdRegistry>().herds[0].current_pos.x
    }

    fn run_roam_turns(world: &mut bevy::prelude::World, turns: u32) {
        use bevy::ecs::system::RunSystemOnce;
        for _ in 0..turns {
            world.run_system_once(advance_herds);
        }
    }

    /// **A tamed herd drifts toward its owner's camp** — the `drift_to_owner` primitive, wired from
    /// the `animal:pastoral` rung's `behavior.movement` (§3's proximity spine: wild roams its range,
    /// tamed stays near its people, penned is fixed). The strip's herd starts at x=4 with its wild
    /// route anchor *also* east; taming it makes the camp at x=0 the attractor instead, and it walks
    /// there one hex at a time (never teleporting).
    #[test]
    fn a_tamed_herd_drifts_toward_its_owners_camp() {
        let faction = FactionId(0);
        let mut world = roam_world(false);
        world.resource_mut::<HerdRegistry>().herds[0].current_pos = UVec2::new(4, 0);
        tame_the_herd(&mut world, faction);
        camp_at(&mut world, 0, faction);

        // One hex per step, and the species' own dwell cadence between steps — taming makes an animal
        // near, not fast. Four hexes at ≤1/turn cannot be crossed in fewer than four turns.
        let mut track = Vec::new();
        for _ in 0..12 {
            run_roam_turns(&mut world, 1);
            track.push(herd_x(&world));
        }
        assert!(
            track.windows(2).all(|w| w[0].abs_diff(w[1]) <= 1),
            "the drift moves at most one hex per turn: {track:?}"
        );
        assert!(
            track.contains(&0),
            "a tamed herd reaches its owner's camp: {track:?}"
        );
        assert_eq!(
            herd_x(&world),
            0,
            "and stays with its people once there (the strip's only pasture is its camp's tile)"
        );
    }

    /// **No owner band → the plain roam, unchanged.** The drift is a preference over the *same*
    /// candidates, so with nobody to drift to a tamed herd must move exactly as it did before it was
    /// tamed — asserted against a wild control run of the same seeded world, not against a hand-copied
    /// expectation.
    #[test]
    fn a_tamed_herd_with_no_owner_band_roams_exactly_like_a_wild_one() {
        let mut wild = roam_world(false);
        let mut tamed = roam_world(false);
        tame_the_herd(&mut tamed, FactionId(0));
        // Deliberately no `camp_at`: the owning faction has no bands at all.

        for _ in 0..10 {
            run_roam_turns(&mut wild, 1);
            run_roam_turns(&mut tamed, 1);
            assert_eq!(
                herd_x(&tamed),
                herd_x(&wild),
                "with no owner band the tamed herd falls back to the wild roam"
            );
        }
    }

    /// **The drift is a preference among ACCEPTABLE steps — it never crosses barren ground.** The
    /// camp sits at x=0 with dead ground at x=2 between it and the herd: the pull is real, but the
    /// 2b-i barren-avoidance still binds, so the herd stops at the edge of the gap rather than
    /// starving its way across it. (Composition, not replacement.)
    #[test]
    fn drift_never_steps_onto_barren_ground() {
        let faction = FactionId(0);
        let mut world = roam_world(true);
        world.resource_mut::<HerdRegistry>().herds[0].current_pos = UVec2::new(4, 0);
        tame_the_herd(&mut world, faction);
        camp_at(&mut world, 0, faction);

        for _ in 0..12 {
            run_roam_turns(&mut world, 1);
            assert_ne!(
                herd_x(&world),
                2,
                "the drift must never put the herd on the barren tile"
            );
        }
        assert_eq!(
            herd_x(&world),
            3,
            "it drifts as near the camp as the pasture allows, and stops at the gap"
        );
    }

    /// **The herd drifts to the band that KEEPS it, not the nearest band of its people.** The
    /// non-keeping band stands one hex off the herd, the keeper two hexes away on the other side.
    #[test]
    fn a_tamed_herd_drifts_toward_its_keeper_not_the_nearest_band() {
        let faction = FactionId(0);
        let mut world = tamed_mid_strip(faction);
        camp_at(&mut world, 1, faction);
        keeping_camp_at(&mut world, 4, faction, 2, 5);
        run_roam_turns(&mut world, 1);
        assert_eq!(herd_x(&world), 3, "one step toward the keeper at x=4");
    }

    /// With no keeper the nearest band still wins - the rule as it was.
    #[test]
    fn a_tamed_herd_with_no_keeper_drifts_to_the_nearest_band() {
        let faction = FactionId(0);
        let mut world = tamed_mid_strip(faction);
        camp_at(&mut world, 1, faction);
        camp_at(&mut world, 4, faction);
        run_roam_turns(&mut world, 1);
        assert_eq!(herd_x(&world), 1, "one step toward the nearest camp at x=1");
    }

    /// Two keepers: the herd follows the one with more workers on it.
    #[test]
    fn a_herd_with_two_keepers_follows_the_one_with_more_workers() {
        let faction = FactionId(0);
        let mut world = tamed_mid_strip(faction);
        keeping_camp_at(&mut world, 0, faction, 1, 2);
        keeping_camp_at(&mut world, 4, faction, 2, 5);
        run_roam_turns(&mut world, 1);
        assert_eq!(herd_x(&world), 3, "toward the five-hand keeper at x=4");
    }

    /// A band of ANOTHER people working the herd is never the target.
    #[test]
    fn a_foreign_band_hunting_the_herd_is_not_followed() {
        let faction = FactionId(0);
        let mut world = tamed_mid_strip(faction);
        camp_at(&mut world, 1, faction);
        keeping_camp_at(&mut world, 4, FactionId(1), 2, 5);
        run_roam_turns(&mut world, 1);
        assert_eq!(
            herd_x(&world),
            1,
            "toward its own people's camp, not the foreigner's"
        );
    }

    /// The range the pastoral `K` is struck over names the same camp the drift steers to: both
    /// read `herd_camp_targets`.
    #[test]
    fn the_range_reader_agrees_with_the_drift_target() {
        let faction = FactionId(0);
        let mut world = tamed_mid_strip(faction);
        camp_at(&mut world, 1, faction);
        keeping_camp_at(&mut world, 4, faction, 2, 5);

        let mut bands =
            world.query::<(&PopulationCohort, Option<&BandId>, Option<&LaborAllocation>)>();
        let mut tiles = world.query::<&Tile>();
        let mut owner_camps: BTreeMap<FactionId, Vec<UVec2>> = BTreeMap::new();
        let mut keepers_in = Vec::new();
        for (cohort, id, allocation) in bands.iter(&world) {
            let position = tiles.get(&world, cohort.current_tile).unwrap().position;
            owner_camps
                .entry(cohort.faction)
                .or_default()
                .push(position);
            if let (Some(id), Some(allocation)) = (id, allocation) {
                keepers_in.push((*id, cohort.faction, position, allocation.clone()));
            }
        }
        let keepers = keeper_camp_tiles(keepers_in.iter().map(|(b, f, p, a)| (*b, *f, *p, a)));

        let herd = world.resource::<HerdRegistry>().herds[0].clone();
        let targets = herd_camp_targets(&herd, herd.owner, &owner_camps, &keepers);
        assert_eq!(targets, &[UVec2::new(4, 0)], "the keeper's camp alone");

        let points = herd_wander_points(
            &herd,
            None,
            &CapacityStanding::live(&herd),
            targets,
            5,
            false,
        );
        assert_eq!(
            points[0].0,
            UVec2::new(4, 0),
            "K is struck over the same camp"
        );
    }

    /// **The inert invariant.** `advance_herd_grazing` moves only the graze layer — it must not touch
    /// any herd's biomass or carrying capacity, and `K` stays the species constant (not graze-derived)
    /// this slice, so a hunt forecast is byte-identical before and after a grazing turn.
    #[test]
    fn grazing_is_inert_on_carrying_capacity_and_hunt_yield() {
        use bevy::ecs::system::RunSystemOnce;
        let mut world = roam_world(false);
        // Give the herd a real appetite so grazing actually draws the layer down.
        {
            let mut registry = world.resource_mut::<HerdRegistry>();
            registry.herds[0].fodder_per_biomass = 0.10;
            registry.herds[0].biomass = 200.0;
        }
        let fauna = world.resource::<FaunaConfigHandle>().get();
        let before = world.resource::<HerdRegistry>().herds[0].clone();
        let forecast_before = hunt_forecast(
            &before,
            &fauna,
            40.0,
            &HuntingParty::builtin_equipped(),
            1.0,
        );

        world.run_system_once(advance_herd_grazing);

        let after = &world.resource::<HerdRegistry>().herds[0];
        assert_eq!(
            after.biomass, before.biomass,
            "grazing does not touch herd biomass"
        );
        assert_eq!(
            after.carrying_capacity, before.carrying_capacity,
            "K is untouched by grazing"
        );
        // K is still the species constant, not a graze-derived value.
        assert_eq!(herd_capacity(after, &fauna), after.carrying_capacity);
        let forecast_after =
            hunt_forecast(after, &fauna, 40.0, &HuntingParty::builtin_equipped(), 1.0);
        assert_eq!(
            forecast_before.ceiling_at(PEAK_FLOOR),
            forecast_after.ceiling_at(PEAK_FLOOR),
            "the Sustain hunt ceiling is unchanged by grazing (inert on the hunting economy)"
        );

        // And the grazing genuinely happened — the herd's tile was drawn down.
        let grazed = world
            .resource::<GrazeRegistry>()
            .patch(UVec2::new(1, 0))
            .unwrap()
            .biomass;
        assert!(grazed < 240.0, "the herd's tile was grazed: {grazed}");
    }

    // ---- The DENIAL requirement (`docs/plan_denial_raid.md` §3.1) --------------------------------

    // ---- The retreat is each CREW's own (`HuntingParty::contacts`) --------------------------------

    /// A party of `trappers` quiet hunters and `bare` loud ones over one wary quarry.
    fn mixed_party(trappers: f32, bare: f32) -> HuntingParty {
        const QUIET: f32 = 0.0;
        const LOUD: f32 = 1.0;
        let person = crate::creatures_config::CreaturesConfig::builtin().person();
        let crew = |share: f32, dispersion: f32| HuntCrew {
            share,
            kit: None,
            hunter: person,
            dispersion,
            injury_damage_per_animal: 0.0,
        };
        let total = trappers + bare;
        let mut crews = Vec::new();
        if trappers > 0.0 {
            crews.push(crew(trappers / total, QUIET));
        }
        if bare > 0.0 {
            crews.push(crew(bare / total, LOUD));
        }
        HuntingParty {
            crews,
            tuning: crate::combat_config::CombatConfig::builtin().tuning(),
            drives_known: false,
        }
    }

    const CREW_WARINESS: f32 = 0.65;
    const REACH_PER_HUNTER: f32 = 10.0;

    fn expected_stayers_of(party: &HuntingParty, reach: f32, engaged: f32) -> f32 {
        party.stayers(
            Contact { reach, engaged },
            CREW_WARINESS,
            HuntDraw::EXPECTED,
        )
    }

    #[test]
    fn each_crew_keeps_what_its_own_gear_lets_it_keep() {
        // One trapper keeps all it reaches; the bare hand beside it keeps 35% of ITS reach - never
        // dragging the trapper down to the loud rate.
        let party = mixed_party(1.0, 1.0);
        let reach = 2.0 * REACH_PER_HUNTER;
        let kept = expected_stayers_of(&party, reach, reach);
        let expected = REACH_PER_HUNTER + REACH_PER_HUNTER * (1.0 - CREW_WARINESS);
        assert!((kept - expected).abs() < 1e-3, "{kept} vs {expected}");
    }

    #[test]
    fn another_hunter_never_lowers_the_stayers_even_when_the_room_binds() {
        // Sweep bare hands onto one trapper at a room that binds from the second hunter on.
        const ROOM: f32 = 12.0;
        let mut last = 0.0f32;
        for bare in 0..=6 {
            let party = mixed_party(1.0, bare as f32);
            let reach = (1.0 + bare as f32) * REACH_PER_HUNTER;
            let kept = expected_stayers_of(&party, reach, reach.min(ROOM));
            assert!(
                kept + 1e-4 >= last,
                "{bare} bare hands: {kept} stayers fell below {last}"
            );
            last = kept;
        }
    }

    #[test]
    fn crews_at_one_wariness_resolve_as_the_single_binomial() {
        // Two crews with the same dispersion are one run, byte-for-byte the uniform retreat.
        let person = crate::creatures_config::CreaturesConfig::builtin().person();
        let crew = |share: f32| HuntCrew {
            share,
            kit: None,
            hunter: person,
            dispersion: 1.0,
            injury_damage_per_animal: 0.0,
        };
        let split = HuntingParty {
            crews: vec![crew(0.25), crew(0.75)],
            tuning: crate::combat_config::CombatConfig::builtin().tuning(),
            drives_known: false,
        };
        let engaged = 7.4;
        let runs = split.contacts(Contact::unclamped(engaged), CREW_WARINESS);
        assert_eq!(runs.len(), 1);
        assert_eq!(runs[0].engaged, engaged);
        assert_eq!(
            split.stayer_outcomes(Contact::unclamped(engaged), CREW_WARINESS),
            retreat_outcomes(engaged, CREW_WARINESS)
        );
    }

    #[test]
    fn the_summed_distribution_has_the_summed_mean_and_unit_mass() {
        let party = mixed_party(1.0, 2.0);
        let reach = 3.0 * 4.0;
        let contact = Contact::unclamped(reach);
        let outcomes = party.stayer_outcomes(contact, CREW_WARINESS);
        let mass: f32 = outcomes.iter().map(|outcome| outcome.probability).sum();
        assert!((mass - 1.0).abs() < 1e-4, "mass {mass}");
        let mean = expected_stayers(&outcomes);
        let closed = expected_stayers_of(&party, reach, reach);
        assert!((mean - closed).abs() < 1e-3, "{mean} vs {closed}");
    }

    // ---- RANCH: A SIZE TIER OF THE PEN, AND THE LESSON IT TEACHES --------------------------------

    /// Biomass the ranch fixtures keep - large enough that the keeper load is well above zero.
    const RANCH_FIXTURE_BIOMASS: f32 = 400.0;
    /// The shipped species the ranch fixtures keep.
    const RANCH_FIXTURE_SPECIES: &str = "Wild Boar";

    /// A tamed herd of the shipped species, pennable when `penned`, with its fence at `rings`.
    fn ranch_fixture(penned: bool, rings: u32) -> Herd {
        let fauna = FaunaConfig::builtin();
        let ladder = LadderConfig::builtin();
        let def = fauna
            .species_by_display(RANCH_FIXTURE_SPECIES)
            .expect("the fixture names a shipped species");
        let mut herd = Herd::new(
            "ranch_fixture".to_string(),
            RANCH_FIXTURE_SPECIES.to_string(),
            SizeClass::Big,
            vec![UVec2::new(1, 1)],
            RANCH_FIXTURE_BIOMASS,
            RANCH_FIXTURE_BIOMASS * 4.0,
            def.fodder_per_biomass,
            def.regrowth_rate.expect("a tameable species breeds"),
            def.body_mass,
            shipped::root_standing(shipped::animal()),
        );
        herd.taming_cost_multiplier = fauna.taming_cost_multiplier_for(RANCH_FIXTURE_SPECIES);
        assert!(herd.tame_outright(FactionId(0), &ladder));
        if penned {
            assert!(
                herd.corral_at(UVec2::new(1, 1), &ladder),
                "the species pens"
            );
            herd.pen_radius = rings;
        }
        herd
    }

    /// The ranch tier the shipped pen declares.
    fn shipped_ranch_tier() -> SizeTier {
        LadderConfig::builtin()
            .rung(shipped::animal_pen())
            .size_tiers
            .first()
            .expect("the shipped pen declares the ranch tier")
            .clone()
    }

    /// **A PEN IS A RANCH ONLY ONCE THE FENCE HAS BEEN EXTENDED TO THE TIER'S RINGS**, and a merely
    /// tamed herd is in no tier.
    #[test]
    fn a_pen_extended_to_the_tiers_rings_is_a_ranch() {
        let ladder = LadderConfig::builtin();
        let ranch_rings = shipped_ranch_tier().min_rings;
        for rings in 0..ranch_rings {
            assert!(
                herd_size_tier(&ranch_fixture(true, rings), &ladder).is_none(),
                "a pen at {rings} rings is below the ranch"
            );
        }
        assert_eq!(
            herd_size_tier(&ranch_fixture(true, ranch_rings), &ladder).map(|tier| tier.id.as_str()),
            Some("ranch")
        );
        assert!(herd_size_tier(&ranch_fixture(false, 0), &ladder).is_none());
    }

    /// **A RANCH MINDS MORE HEAD PER KEEPER, BUT ITS FENCE MENDS BY THE SAME HERD**: the work load is
    /// the raw load over the tier gain; the raw (material) load is unchanged by the tier.
    #[test]
    fn a_ranch_divides_the_work_load_and_not_the_material_load() {
        let fauna = FaunaConfig::builtin();
        let ladder = LadderConfig::builtin();
        let tier = shipped_ranch_tier();
        let small = ranch_fixture(true, 0);
        let ranch = ranch_fixture(true, tier.min_rings);
        let raw = herd_keeper_load(&ranch, &fauna);
        assert!(raw > 0.0);
        assert_eq!(raw, herd_keeper_load(&small, &fauna));
        assert_eq!(herd_work_keeper_load(&small, &fauna, &ladder), raw);
        let work = herd_work_keeper_load(&ranch, &fauna, &ladder);
        assert!((work - raw / tier.keeper_ratio_gain).abs() < 1e-4);
        assert!(work < raw);
    }

    /// **SELECTIVE BREEDING LIFTS EVERY PENNED HERD**, a small pen as well as a ranch; a people that
    /// does not know it lifts nothing, and a wild rate is nobody's to lift.
    #[test]
    fn selective_breeding_lifts_a_penned_herds_regrowth_whatever_its_size() {
        let fauna = FaunaConfig::builtin();
        let ladder = LadderConfig::builtin();
        let gain = ladder
            .rung(shipped::animal_pen())
            .knowledge_gains
            .first()
            .expect("the shipped pen declares the selective breeding gain")
            .regrowth_gain;
        let knows = |known: bool| move |name: &str| known && name == "selective_breeding";
        let mut small = ranch_fixture(true, 0);
        assert_eq!(
            herd_breeding_gain(&small, &ladder, &knows(false)),
            NO_BREEDING_GAIN
        );
        assert_eq!(herd_breeding_gain(&small, &ladder, &knows(true)), gain);
        let base = rung_regrowth_rate(HerdPayoff::Pen, &small, &fauna);
        small.breeding_gain = gain;
        let lifted = rung_regrowth_rate(HerdPayoff::Pen, &small, &fauna);
        assert!(lifted > base, "{lifted} should exceed {base}");
        assert_eq!(
            rung_regrowth_rate(HerdPayoff::Wild, &small, &fauna),
            small.regrowth_rate
        );
        // A merely tamed herd holds no rung that names the gain, so the lesson lifts nothing there.
        assert_eq!(
            herd_breeding_gain(&ranch_fixture(false, 0), &ladder, &knows(true)),
            NO_BREEDING_GAIN
        );
    }

    // ---------------------------------------------------------------------------------------------
    // K IS THE MEAN OVER THE HERD'S WANDER POINTS (`herd_wander_points`)
    // ---------------------------------------------------------------------------------------------

    const K_WIDTH: u32 = 80;
    const K_HEIGHT: u32 = 52;
    const K_RICH_ANCHOR: UVec2 = UVec2::new(10, 10);
    const K_POOR_ANCHOR: UVec2 = UVec2::new(40, 10);
    /// A fully grown patch on the rich ground, and a thin one on the poor ground. Both stay below the
    /// MSY point's flat top only when drawn down, so the two anchors genuinely differ.
    const K_RICH_CAP: f32 = 240.0;
    const K_POOR_CAP: f32 = 60.0;
    const K_FODDER: f32 = 0.05;

    /// A graze-wander herd on a map whose two anchors stand on rich and poor ground, with the space
    /// budget off so `K` is the feed term alone.
    fn k_fixture() -> (Herd, FaunaConfig, GrazeRegistry) {
        let mut fauna = (*FaunaConfig::builtin()).clone();
        fauna.husbandry.hex_space_budget = None;
        let mut herd = herd_of_size(SizeClass::Big, 100.0, 1000.0, K_FODDER);
        herd.current_pos = K_RICH_ANCHOR;
        herd.route = vec![K_RICH_ANCHOR, K_POOR_ANCHOR];
        let mut graze = GrazeRegistry::default();
        for (anchor, cap) in [(K_RICH_ANCHOR, K_RICH_CAP), (K_POOR_ANCHOR, K_POOR_CAP)] {
            for tile in hex_range_tiles(anchor, 3, K_WIDTH, K_HEIGHT, false) {
                graze.patches.insert(tile, GrazePatch::new(tile, cap));
            }
        }
        (herd, fauna, graze)
    }

    fn live_k(herd: &Herd, fauna: &FaunaConfig, graze: &GrazeRegistry) -> f32 {
        ecological_carrying_capacity(
            herd,
            None,
            graze,
            &[],
            fauna,
            K_WIDTH,
            K_HEIGHT,
            false,
            CapacityStanding::live(herd),
            &[],
        )
        .expect("a grazing herd on a graze layer has a K")
    }

    /// [`live_k`] for a herd whose owner's camps stand at `camps`.
    fn live_k_with_camps(
        herd: &Herd,
        fauna: &FaunaConfig,
        graze: &GrazeRegistry,
        camps: &[UVec2],
    ) -> f32 {
        ecological_carrying_capacity(
            herd,
            None,
            graze,
            &[],
            fauna,
            K_WIDTH,
            K_HEIGHT,
            false,
            CapacityStanding::live(herd),
            camps,
        )
        .expect("a grazing herd on a graze layer has a K")
    }

    /// **K is the mean of the per-anchor Ks, and one step between anchors does not move it.** The
    /// single-anchor Ks are read off the same seam (a one-anchor route), so the claim is the mean and
    /// not a re-derivation of the flow; the precondition is that the two anchors really differ.
    #[test]
    fn a_wandering_herds_k_is_the_mean_over_its_anchors_and_a_step_does_not_move_it() {
        let (mut herd, fauna, graze) = k_fixture();
        let single = |anchor: UVec2| {
            let mut one = herd.clone();
            one.route = vec![anchor];
            live_k(&one, &fauna, &graze)
        };
        let rich = single(K_RICH_ANCHOR);
        let poor = single(K_POOR_ANCHOR);
        assert!(
            rich > poor * 2.0,
            "the precondition: rich {rich} vs poor {poor}"
        );
        let mean = (rich + poor) / 2.0;
        let at_rich = live_k(&herd, &fauna, &graze);
        assert!(
            (at_rich - mean).abs() < 1e-3,
            "K {at_rich} is the mean {mean}"
        );
        herd.current_pos = K_POOR_ANCHOR;
        let at_poor = live_k(&herd, &fauna, &graze);
        assert!(
            (at_poor - at_rich).abs() < 1e-6,
            "moving between anchors leaves K alone: {at_rich} vs {at_poor}"
        );
    }

    /// **A herd with no route reads its own tile**, the mean over one point.
    #[test]
    fn a_herd_with_no_route_reads_its_current_tile() {
        let (mut herd, fauna, graze) = k_fixture();
        herd.route.clear();
        herd.current_pos = K_POOR_ANCHOR;
        let poor = live_k(&herd, &fauna, &graze);
        herd.current_pos = K_RICH_ANCHOR;
        assert!(live_k(&herd, &fauna, &graze) > poor * 2.0);
    }

    /// **A pen is its one footprint, and a longer fence raises K** — the mean over one point is that
    /// point, so the radius is what grows it. The expected value is the flow summed by hand over the
    /// fenced disk.
    #[test]
    fn a_pens_k_is_its_one_footprint_and_extending_the_fence_raises_it() {
        let (mut herd, fauna, graze) = k_fixture();
        herd.corralled_at = Some(K_RICH_ANCHOR);
        herd.current_pos = K_RICH_ANCHOR;
        let gain = herd_density_gain(&herd.standing(), &herd, &fauna);
        let by_hand = |radius: u32| -> f32 {
            let flow: f32 = hex_range_tiles(K_RICH_ANCHOR, radius, K_WIDTH, K_HEIGHT, false)
                .into_iter()
                .filter_map(|tile| graze.patch(tile))
                .map(|patch| {
                    graze_sustainable_flow(
                        patch.biomass,
                        patch.carrying_capacity,
                        &fauna.graze.ecology,
                    )
                })
                .sum();
            flow / K_FODDER * gain
        };
        herd.pen_radius = 0;
        let single = live_k(&herd, &fauna, &graze);
        assert!(
            (single - by_hand(0)).abs() < 1e-3,
            "{single} vs {}",
            by_hand(0)
        );
        herd.pen_radius = 1;
        let extended = live_k(&herd, &fauna, &graze);
        assert!((extended - by_hand(1)).abs() < 1e-3);
        assert!(
            extended > single,
            "a longer fence holds more: {extended} vs {single}"
        );
    }

    /// A herd tamed outright to the pastoral rung (owner set, `drift_to_owner` movement).
    fn tame(herd: &mut Herd) {
        herd.husbandry_ceiling = Some(shipped::animal_pen());
        herd.taming_cost_multiplier = 1.0;
        assert!(herd.tame_outright(FactionId(0), &LadderConfig::builtin()));
        assert!(herd.is_domesticated() && !herd.is_corralled());
    }

    /// **A pastoral herd's one point is the camp it drifts to**: its stale route anchors and its own
    /// tile are both beside the point. The camp stands on the rich ground, the herd on the poor.
    #[test]
    fn a_pastoral_herd_reads_k_at_its_owners_camp() {
        let (mut herd, fauna, graze) = k_fixture();
        tame(&mut herd);
        herd.current_pos = K_POOR_ANCHOR;
        let at_camp = live_k_with_camps(&herd, &fauna, &graze, &[K_RICH_ANCHOR]);
        let mut at_camp_tile = herd.clone();
        at_camp_tile.route = vec![K_RICH_ANCHOR];
        at_camp_tile.current_pos = K_RICH_ANCHOR;
        let rich = live_k_with_camps(&at_camp_tile, &fauna, &graze, &[K_RICH_ANCHOR]);
        assert!(
            (at_camp - rich).abs() < 1e-6,
            "K is the camp's footprint: {at_camp} vs {rich}"
        );
        let on_its_own_tile = live_k(&herd, &fauna, &graze);
        assert!(
            at_camp > on_its_own_tile * 2.0,
            "not the herd's own (poor) tile: {at_camp} vs {on_its_own_tile}"
        );
        let route_mean = {
            let mut wild = herd.clone();
            wild.owner = None;
            wild.ladder_position = 0.0;
            live_k(&wild, &fauna, &graze)
        };
        assert!(
            (at_camp - route_mean).abs() > 1.0,
            "not the mean over the stale route: {at_camp} vs {route_mean}"
        );
        // The nearest camp wins, whatever order the list is in.
        let both = live_k_with_camps(&herd, &fauna, &graze, &[K_RICH_ANCHOR, K_POOR_ANCHOR]);
        let swapped = live_k_with_camps(&herd, &fauna, &graze, &[K_POOR_ANCHOR, K_RICH_ANCHOR]);
        assert!((both - swapped).abs() < 1e-6);
        assert!(
            (both - on_its_own_tile).abs() < 1e-6,
            "the poor camp is nearest"
        );
    }

    /// **An owner with no bands is the plain-roam fallback: the point is `current_pos`.**
    #[test]
    fn a_pastoral_herd_whose_owner_has_no_camps_reads_its_own_tile() {
        let (mut herd, fauna, graze) = k_fixture();
        tame(&mut herd);
        herd.current_pos = K_POOR_ANCHOR;
        let poor = live_k_with_camps(&herd, &fauna, &graze, &[]);
        herd.current_pos = K_RICH_ANCHOR;
        let rich = live_k_with_camps(&herd, &fauna, &graze, &[]);
        assert!(rich > poor * 2.0, "{rich} vs {poor}");
    }

    /// **The destination quote of a Tame is the K delivered on completion**, struck over the camp of
    /// the faction building it - not over the route the wild herd walks today.
    #[test]
    fn a_tames_destination_quote_is_the_k_delivered_on_completion() {
        let (mut herd, fauna, graze) = k_fixture();
        herd.husbandry_ceiling = Some(shipped::animal_pen());
        herd.taming_cost_multiplier = 1.0;
        herd.current_pos = K_POOR_ANCHOR;
        herd.build_destination = Some(shipped::animal_pastoral());
        let camps = [K_RICH_ANCHOR];
        let quote = herd_destination_capacity(
            &herd,
            None,
            &graze,
            &[],
            &fauna,
            &LadderConfig::builtin(),
            K_WIDTH,
            K_HEIGHT,
            false,
            &camps,
        )
        .expect("a build is queued");
        let over_the_route = herd_destination_capacity(
            &herd,
            None,
            &graze,
            &[],
            &fauna,
            &LadderConfig::builtin(),
            K_WIDTH,
            K_HEIGHT,
            false,
            &[],
        )
        .unwrap();
        assert!(
            (quote - over_the_route).abs() > 1.0,
            "the camp, not the route/own tile, is what is quoted: {quote} vs {over_the_route}"
        );
        // …and the herd that lands is handed exactly that.
        herd.build_destination = None;
        tame(&mut herd);
        let delivered = live_k_with_camps(&herd, &fauna, &graze, &camps);
        assert!(
            (quote - delivered).abs() < 1e-3,
            "quoted {quote}, delivered {delivered}"
        );
    }

    /// **The destination quote is the same seam at the arrival standing**: a penned herd's quote at
    /// the pen rung equals the live K, and a roaming herd's quote at a rung is the mean over its
    /// anchors, not a reading at wherever it stands.
    #[test]
    fn the_destination_quote_agrees_with_the_live_k_at_the_same_standing() {
        let (mut herd, fauna, graze) = k_fixture();
        herd.corralled_at = Some(K_RICH_ANCHOR);
        herd.pen_radius = 1;
        herd.build_destination = Some(shipped::animal_pen());
        let at =
            CapacityStanding::arrived_at(&LadderConfig::builtin(), shipped::animal_pen(), &herd);
        let quote = herd_destination_capacity(
            &herd,
            None,
            &graze,
            &[],
            &fauna,
            &LadderConfig::builtin(),
            K_WIDTH,
            K_HEIGHT,
            false,
            &[],
        )
        .expect("a build is queued");
        let live_at_that_standing = ecological_carrying_capacity(
            &herd,
            None,
            &graze,
            &[],
            &fauna,
            K_WIDTH,
            K_HEIGHT,
            false,
            at,
            &[],
        )
        .unwrap();
        assert!((quote - live_at_that_standing).abs() < 1e-6);

        // A roaming herd quoted toward the pen rung is fenced where it stands: one point.
        let (mut roaming, _, _) = k_fixture();
        roaming.build_destination = Some(shipped::animal_pen());
        roaming.pen_radius = 1;
        roaming.current_pos = K_POOR_ANCHOR;
        let quote = herd_destination_capacity(
            &roaming,
            None,
            &graze,
            &[],
            &fauna,
            &LadderConfig::builtin(),
            K_WIDTH,
            K_HEIGHT,
            false,
            &[],
        )
        .unwrap();
        roaming.corralled_at = Some(K_POOR_ANCHOR);
        let penned_there = ecological_carrying_capacity(
            &roaming,
            None,
            &graze,
            &[],
            &fauna,
            K_WIDTH,
            K_HEIGHT,
            false,
            CapacityStanding::arrived_at(&LadderConfig::builtin(), shipped::animal_pen(), &roaming),
            &[],
        )
        .unwrap();
        assert!(
            (quote - penned_there).abs() < 1e-6,
            "{quote} vs {penned_there}"
        );
    }

    /// **THE FORECAST CARRIES LAST TURN'S PREDATION** (`next_turns_quarry`). A herd whose regrowth a
    /// pack eats is forecast at regrown less what was eaten, never under the escapement floor,
    /// and a herd nobody predated is forecast exactly as the bare regrowth.
    #[test]
    fn a_forecast_subtracts_the_predation_last_turn_suffered_down_to_the_floor() {
        const RABBITS: &str = "Rabbit Warren";
        const CAPACITY: f32 = 100.0;
        /// Half the capacity: well above the escapement floor, so regrowth has room to show.
        const STOCK: f32 = 50.0;
        /// Far more than the regrowth: only the floor can stop it.
        const EVERYTHING: f32 = 1_000.0;
        /// A bite smaller than the regrowth, so the result stays above the floor.
        const SMALL_BITE: f32 = 1.0;
        let fauna = FaunaConfig::builtin();
        let def = fauna.species_by_display(RABBITS).expect("shipped species");
        let mut herd = Herd::new(
            "game_prey".to_string(),
            RABBITS.to_string(),
            SizeClass::Small,
            vec![UVec2::new(1, 1)],
            STOCK,
            CAPACITY,
            def.fodder_per_biomass,
            def.regrowth_rate.expect("a breeding species"),
            def.body_mass,
            shipped::root_standing(shipped::animal()),
        );
        let bare = next_turns_quarry(&herd, &fauna).biomass;
        let floor = predation_escapement_floor(&herd, &fauna);
        assert!(bare > STOCK && STOCK > floor, "fixture: regrowth has room");

        herd.predator_eaten_this_turn = SMALL_BITE;
        let bitten = next_turns_quarry(&herd, &fauna);
        assert!((bitten.biomass - (bare - SMALL_BITE)).abs() < 1e-4);
        assert_eq!(
            bitten.predator_eaten_this_turn, 0.0,
            "the clone's stamp resets"
        );

        herd.predator_eaten_this_turn = EVERYTHING;
        let eaten = next_turns_quarry(&herd, &fauna).biomass;
        assert!((eaten - floor).abs() < 1e-4, "{eaten} is the floor {floor}");

        // Already under the floor after regrowth: nothing is subtracted, and nothing is raised.
        herd.biomass = floor * 0.1;
        herd.predator_eaten_this_turn = 0.0;
        let regrown = next_turns_quarry(&herd, &fauna).biomass;
        herd.predator_eaten_this_turn = EVERYTHING;
        assert_eq!(next_turns_quarry(&herd, &fauna).biomass, regrown);
    }

    /// **THE ROW'S BETWEEN-TURNS PROJECTION TAKES LAST TURN'S PREDATION TOO.** A `BeforeRegrowth`
    /// first step reads the stock the crew curve reads (`next_turns_quarry`: regrown, less the
    /// predation), so `project_realized_hunt` over one turn equals the same projection started
    /// `AfterRegrowth` on that clone, and sits below the unpredated herd's.
    #[test]
    fn a_between_turns_projection_takes_the_predation_the_curve_takes() {
        const RABBITS: &str = "Rabbit Warren";
        const CAPACITY: f32 = 100.0;
        /// On the hunt floor, where only the regrowth is on offer.
        const STOCK: f32 = 50.0;
        /// A bite of most of the regrowth (~8.75), leaving a room that binds the reach.
        const BITE: f32 = 8.0;
        const ONE_TURN: u32 = 1;
        const HUNTERS: f32 = 12.0;
        const CARRY: f32 = 12.0;
        const FLOOR: f32 = 0.5;
        const OUTPUT: f32 = 1.0;
        let fauna = FaunaConfig::builtin();
        let def = fauna.species_by_display(RABBITS).expect("shipped species");
        let mut herd = Herd::new(
            "game_prey".to_string(),
            RABBITS.to_string(),
            SizeClass::Small,
            vec![UVec2::new(1, 1)],
            STOCK,
            CAPACITY,
            def.fodder_per_biomass,
            def.regrowth_rate.expect("a breeding species"),
            def.body_mass,
            shipped::root_standing(shipped::animal()),
        );
        let party = mixed_party(HUNTERS, 0.0);
        let project = |herd: &Herd, start: ProjectionStart| {
            project_realized_hunt(
                herd, &fauna, CARRY, &party, OUTPUT, HUNTERS, FLOOR, ONE_TURN, start,
            )
            .provisions
        };
        let unpredated = project(&herd, ProjectionStart::BeforeRegrowth);
        herd.predator_eaten_this_turn = BITE;
        let predated = project(&herd, ProjectionStart::BeforeRegrowth);
        let curve_stock = next_turns_quarry(&herd, &fauna);
        let from_curve = project(&curve_stock, ProjectionStart::AfterRegrowth);
        assert!(predated > 0.0, "fixture: the predated herd still pays");
        assert!(predated < unpredated, "{predated} is below {unpredated}");
        assert!(
            (predated - from_curve).abs() < 1e-5,
            "{predated} vs the curve's stock {from_curve}"
        );
    }
}
