use std::convert::TryFrom;

use prost::Message;
use thiserror::Error;

mod proto {
    include!(concat!(env!("OUT_DIR"), "/shadow_scale.commands.rs"));
}

use proto as pb;

/// High-level representation of a command envelope.
#[derive(Debug, Clone, PartialEq)]
pub struct CommandEnvelope {
    pub payload: CommandPayload,
    pub correlation_id: Option<u64>,
}

/// The one row of a food or fodder order a `release` / `claim` names (the grammar `stop_labor` names a
/// row in): a forage patch by tile, a hunt row by herd id.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum BandOrderRow {
    Tile { x: u32, y: u32 },
    Herd { id: String },
}

/// What a [`CommandPayload::BandOrder`] does to one kind's order (#860).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum BandOrderAction {
    /// Set the target and priority (`high` | `normal` | `low`); a target of `0` is refused.
    Set { target: u32, priority: String },
    /// Crew it yourself: the player takes the kind.
    Release,
    /// Hand it to the chief: the chief takes the kind back.
    Claim,
}

/// The wire tokens of a [`CommandPayload::UnitOrder`]'s action.
pub const UNIT_ACTION_NEW: &str = "new";
pub const UNIT_ACTION_WAR_PARTY: &str = "war_party";
pub const UNIT_ACTION_RESIZE: &str = "resize";
pub const UNIT_ACTION_DISBAND: &str = "disband";
pub const UNIT_ACTION_RENAME: &str = "rename";
pub const UNIT_ACTION_ORDERS: &str = "orders";
pub const UNIT_ACTION_REQUEST: &str = "request";
pub const UNIT_ACTION_MOVE: &str = "move";
pub const UNIT_ACTION_STATION: &str = "station";
pub const UNIT_ACTION_HEADQUARTERS: &str = "headquarters";
pub const UNIT_ACTION_MARCH: &str = "march";
pub const UNIT_ACTION_ATTACK: &str = "attack";
pub const UNIT_ACTION_RECALL: &str = "recall";
pub const UNIT_ACTION_VICTORY: &str = "victory";
pub const UNIT_ACTION_SOURCE: &str = "source";
pub const UNIT_ACTION_MUSTER_ADD: &str = "muster_add";
pub const UNIT_ACTION_MUSTER_RENAME: &str = "muster_rename";
pub const UNIT_ACTION_MUSTER_REMOVE: &str = "muster_remove";
pub const UNIT_ACTION_MUSTER_DEFAULT: &str = "muster_default";

/// **One verb on the order of battle** (`army/`): the command surface for drafting, shaping and
/// ordering units. Words (`front`, the item id) travel as the player's text; the sim refuses an
/// unknown one by name.
#[derive(Debug, Clone, PartialEq)]
pub enum UnitOrderAction {
    /// Make an empty unit one size below `parent`, inside its guard.
    New { parent: u64 },
    /// **Raise a war party** of `count` people from a band's militia, sent at `target_band` or at
    /// the sighted army `target_unit` (exactly one is non-zero; `food_turns` overrides the march's
    /// supply). Temporary: it is removed when it folds home.
    WarParty {
        band_id: u64,
        count: u32,
        target_band: u64,
        target_unit: u64,
        food_turns: Option<u32>,
        /// **Send it at a source** instead (`docs/plan_warn_off.md` §3): `target_band` then names a
        /// band of the people whose crew is to be scattered, and `target_unit` is 0.
        source: Option<DealingSource>,
    },
    /// Set a Squad's want: the soldiers the levy is asked for.
    Resize { unit: u64, warriors: u32 },
    /// Disband a unit of a guard that is not its parent's only child; its Squads' want goes with it.
    Disband { unit: u64 },
    /// Name a unit (`""` clears the name back to the derived one).
    Rename { unit: u64, name: String },
    /// Give a unit its own orders (any of the three), or take them back (`follow`).
    Orders {
        unit: u64,
        follow: bool,
        defence_share: Option<f32>,
        front: Option<String>,
        pursue: Option<bool>,
    },
    /// Request `count` of `item` for a unit; `None` clears the override back to the default.
    Request {
        unit: u64,
        item: String,
        count: Option<u32>,
    },
    /// Move a unit under a parent one size up in the same guard.
    Move { unit: u64, parent: u64 },
    /// **Station a unit at a member band of its guard's tribe** (`unit_station`): every soldier-holding
    /// unit at or under `unit` walks to `band`'s camp and defends it.
    Station { unit: u64, band: u64 },
    /// **Send a unit's headquarters somewhere** (`unit_headquarters`).
    Headquarters {
        unit: u64,
        target: HeadquartersTarget,
    },
    /// **Send a drafted unit at a rival band's camp** (`target_band` is the band's id, which the
    /// sender's people must have met); `food_turns` overrides the march's supply.
    March {
        unit: u64,
        target_band: u64,
        food_turns: Option<u32>,
        /// **Gather first** (`muster=<x>,<y>`): the hex the unit marches to and waits at until every
        /// unit given the same hex and target stands on it.
        muster: Option<(u32, u32)>,
        /// **Send it at a source** (`docs/plan_warn_off.md` §3): `target_band` then names a band of
        /// the people whose crew is to be scattered.
        source: Option<DealingSource>,
    },
    /// **Send a unit at another people's army its people has sighted** (`unit_attack`): a drafted
    /// unit (at home it marches out, away it is retargeted) or a home guard (its warriors march
    /// out as a new unit). `enemy_unit` is the sighted unit's id.
    Attack {
        unit: u64,
        enemy_unit: u64,
        /// **Gather first** (`muster=<x>,<y>`), as on [`UnitOrderAction::March`].
        muster: Option<(u32, u32)>,
    },
    /// **Add a muster point** (`muster_add`): a hex the player names, kept for the people.
    MusterAdd { x: u32, y: u32, name: String },
    /// **Rename a muster point** (`muster_rename`). Orders already given are unchanged.
    MusterRename { id: u32, name: String },
    /// **Remove a muster point** (`muster_remove`); removing the default clears the default.
    MusterRemove { id: u32 },
    /// **Set or clear the default muster point** (`muster_default`; `None` = `none`).
    MusterDefault { id: Option<u32> },
    /// Turn a marching unit home.
    Recall { unit: u64 },
    /// The order a winning unit takes at the fallen camp: `raid`, `raze`, `conquer` or `withdraw`.
    Victory { unit: u64, order: String },
    /// **An order to a unit holding a source** (`unit_source`, `docs/plan_warn_off.md` §3): `order` is
    /// `raze` or `take`; `band` names the band that takes it (`None` = the nearest band of the unit's
    /// people).
    Source {
        unit: u64,
        order: String,
        band: Option<u64>,
    },
}

/// The wire tokens of a [`CommandPayload::TribeOrder`]'s action.
pub const TRIBE_ACTION_WORK: &str = "work";
pub const TRIBE_ACTION_STOP_WORK: &str = "stop_work";
pub const TRIBE_ACTION_LEVY: &str = "levy";
pub const TRIBE_ACTION_SCOUT: &str = "scout";
pub const TRIBE_ACTION_APPROVE_PROPOSAL: &str = "approve_proposal";
pub const TRIBE_ACTION_DEFER_PROPOSAL: &str = "defer_proposal";
pub const TRIBE_ACTION_RENAME: &str = "rename";

/// **What a tribe is ordered to do** (#862). Levels, priorities and rungs travel as the player's
/// words: which exist is the sim's to say, and it refuses an unknown one by name.
#[derive(Debug, Clone, PartialEq)]
pub enum TribeOrderAction {
    /// Add or update a work: a tile-kind branch at `(x, y)`, optionally declaring a build to
    /// `target_rung` (`branch:id`) and ranked `priority` (`high|normal|low`).
    Work {
        branch: String,
        x: u32,
        y: u32,
        target_rung: Option<String>,
        priority: Option<String>,
    },
    /// Remove a work.
    StopWork { branch: String, x: u32, y: u32 },
    /// Set the levy ceiling (`none|low|normal|high`).
    Levy { level: String },
    /// Set the tribe's scouting range (tiles past the local range).
    Scout { range: u32 },
    /// Approve the tribe leader's proposal named by `key` (#863).
    ApproveProposal { key: String },
    /// Put the tribe leader's proposal named by `key` off ("Not now", #863).
    DeferProposal { key: String },
    /// Rename the tribe and its city (`tribe_rename`). The player's words; the sim judges them.
    Rename { name: String },
}

/// The wire tokens of a [`CommandPayload::CityOrder`]'s action.
pub const CITY_ACTION_FOCUS: &str = "focus";
pub const CITY_ACTION_JOIN: &str = "join";

/// **What a city is ordered to do** (#865). A focus travels as the player's word; which exist is the
/// sim's to say, and it refuses an unknown one by name.
#[derive(Debug, Clone, PartialEq)]
pub enum CityOrderAction {
    /// Set the focus of the addressed ward (`none|food|crafts|learning|belief`).
    Focus { focus: String },
    /// Join the addressed band to the city it is offered.
    Join,
}

/// Where `unit_headquarters` sends a headquarters.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HeadquartersTarget {
    /// A hex (`at=<x>,<y>`).
    At { x: u32, y: u32 },
    /// A member band's camp (`band=<id>`).
    Band(u64),
    /// A soldier unit under it (`with=<unit>`).
    With(u64),
}

/// **The post an [`CommandPayload::AssignLeader`] names.**
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LeaderPostTarget {
    Band(u64),
    Tribe(u64),
    Unit(u64),
    /// No post: the leader leaves the unit they lead and waits in the pool.
    Pool,
}

/// **WHAT A `bench_move` MOVES**: the single order at a queue index, or a whole kit order by its id.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BenchMoveTarget {
    /// The single order at this queue index (a kit part is refused: move the kit).
    Order(u32),
    /// The whole kit order with this `BenchKitOrder.id`.
    KitOrder(u32),
}

/// Supported command payloads.
#[allow(clippy::large_enum_variant)]
#[derive(Debug, Clone, PartialEq)]
pub enum CommandPayload {
    Turn {
        steps: u32,
    },
    ResetMap {
        width: u32,
        height: u32,
    },
    Orders {
        faction_id: u32,
        directive: OrdersDirective,
    },
    Rollback {
        tick: u64,
    },
    UpdateEspionageGenerators {
        updates: Vec<EspionageGeneratorUpdate>,
    },
    QueueEspionageMission {
        mission_id: String,
        owner_faction: u32,
        target_owner_faction: u32,
        discovery_id: u32,
        agent_handle: u32,
        target_tier: Option<u8>,
        scheduled_tick: Option<u64>,
    },
    UpdateEspionageQueueDefaults {
        scheduled_tick_offset: Option<u32>,
        target_tier: Option<u8>,
    },
    UpdateCounterIntelPolicy {
        faction: u32,
        policy: SecurityPolicyKind,
    },
    /// **Hospitality** (`docs/plan_band_fission.md` §Defection) — whether another people's leavers
    /// may join `faction`'s bands. Open is every faction's default.
    SetHospitality {
        faction: u32,
        open: bool,
        /// **With a people named, the setting is toward that one people only** — an override of the
        /// default (`docs/plan_early_diplomacy.md` §3). `None` is the people's general setting.
        other_faction: Option<u32>,
    },
    /// **The standing answer to a gift from one's own people**
    /// (`docs/plan_early_diplomacy.md` §1). On for every people by default; off, a gift between
    /// bands of one people waits to be answered like any other dealing. Proto field 89.
    SetAcceptOwnGifts {
        faction: u32,
        accept: bool,
    },
    /// **Answer a pending dealing** — accept (paying `returned` from the receiving band, empty
    /// allowed), refuse, or counter. Only the receiving people may answer. Proto field 90.
    AnswerDealing {
        faction: u32,
        dealing_id: u64,
        reply: DealingReply,
    },
    /// **Propose a trade over a standing link** (`docs/plan_early_diplomacy.md` §1, stage 4): name
    /// what this band sends and what it asks back, before any party walks. Proto field 91.
    ProposeTrade {
        faction_id: u32,
        band_id: Option<u64>,
        party_workers: u32,
        /// The destination's `BandId` — a durable id, never an entity.
        destination_band_id: u64,
        give: Vec<TradeCargoItem>,
        ask: Vec<TradeCargoItem>,
    },
    /// **Propose a treaty over a standing link** (`docs/plan_early_diplomacy.md` §3): road rights,
    /// hospitality and/or agreed-trade bundles, posted the turn it is made. Proto field 92.
    ProposeTreaty {
        faction_id: u32,
        band_id: Option<u64>,
        /// The destination's `BandId` — a durable id, never an entity.
        destination_band_id: u64,
        terms: TreatyTermsRequest,
    },
    /// **Send an envoy**: a party with no cargo that walks to the destination band and posts the
    /// same proposal on arrival. Proto field 93.
    SendEnvoy {
        faction_id: u32,
        band_id: Option<u64>,
        party_workers: u32,
        destination_band_id: u64,
        terms: TreatyTermsRequest,
    },
    /// **End a treaty** — at once, and a breach. Proto field 94.
    EndTreaty {
        faction: u32,
        other_faction: u32,
    },
    /// **Tell another people to leave a source** (`docs/plan_warn_off.md` §2): over a standing link
    /// the turn it is made, or by an envoy of `envoy_workers` hands. Proto field 115.
    DemandLeave {
        faction_id: u32,
        band_id: Option<u64>,
        /// The addressed band's `BandId` — a durable id, never an entity.
        destination_band_id: u64,
        source: DealingSource,
        envoy_workers: Option<u32>,
    },
    /// **Offer to pay to stay on a source**: the sender is the payer, `pay` goods for `turns` turns.
    /// Over a standing link or by an envoy. Proto field 116.
    OfferStay {
        faction_id: u32,
        band_id: Option<u64>,
        destination_band_id: u64,
        source: DealingSource,
        turns: u32,
        pay: Vec<TradeCargoItem>,
        envoy_workers: Option<u32>,
    },
    /// **Offer peace** to a people hostile to the sender's: over a standing link, or by an envoy
    /// that may carry `give` goods. Proto field 117.
    ProposePeace {
        faction_id: u32,
        band_id: Option<u64>,
        destination_band_id: u64,
        envoy_workers: Option<u32>,
        give: Vec<TradeCargoItem>,
    },
    AdjustCounterIntelBudget {
        faction: u32,
        reserve: Option<f32>,
        delta: Option<f32>,
    },
    ReloadConfig {
        kind: ReloadConfigKind,
        path: Option<String>,
    },
    SetCrisisAutoSeed {
        enabled: bool,
    },
    SetFogEnabled {
        enabled: bool,
    },
    /// Republish the world as a FULL snapshot. Client-initiated recovery for delta streaming —
    /// see `ResyncCommand` in `command.proto`.
    Resync,
    SpawnCrisis {
        faction_id: u32,
        archetype_id: String,
    },
    SetStartProfile {
        profile_id: String,
    },
    ScoutArea {
        faction_id: u32,
        target_x: u32,
        target_y: u32,
        band_id: Option<u64>,
    },
    FollowHerd {
        faction_id: u32,
        herd_id: String,
        policy: Option<String>,
        band_id: Option<u64>,
    },
    ForageTile {
        faction_id: u32,
        target_x: u32,
        target_y: u32,
        module: String,
        band_id: Option<u64>,
    },
    /// **DECLARE A BUILD — the one verb for every rung** (`docs/plan_standing_upkeep.md` §2.5,
    /// issue #175). `verb` is the ladder's own word for the rung (`tame`, `cultivate`, `grade`,
    /// `fell`, …); the server resolves it against `intensification_ladder.json` and reads the
    /// source kind off the rung's branch. This crate stays config-free: it carries the verb as
    /// text and checks only shape.
    ///
    /// It declares a build on every band working the source and **names no
    /// crew** — the hands are the band-level `builders` role (`assign_labor <faction> <band>
    /// builders <n>`).
    ///
    /// **Which source fields are filled follows the verb's source kind**: a tile pair for a patch
    /// or a road, a tile pair and `material` for a working, `herd_id` for a herd. `band_id` is the
    /// keeper a kind with no work row (a road) has to name, and is refused for a kind with one.
    /// `branch` disambiguates a verb two branches could claim. The text spelling is
    /// `build <verb> <faction> [band] <source…>`.
    BuildRung {
        faction_id: u32,
        band_id: Option<u64>,
        verb: String,
        target_x: Option<u32>,
        target_y: Option<u32>,
        herd_id: Option<String>,
        material: Option<String>,
        branch: Option<String>,
    },
    /// **PUT DOWN A WORKING** — [`Self::Abandon`]'s deposit twin, and a **separate verb** rather
    /// than a material token on it (issue #650).
    ///
    /// It drops the band's *holding* of the working — the `extract` row **and** its build-queue
    /// entry — on every band of the faction working it, and leaves the working's own meter alone to
    /// slide back down at the rung's rate. That is [`Self::Abandon`]'s contract byte for byte.
    ///
    /// ⛔ **IT COULD NOT BE A FIELD ON [`Self::Abandon`].** A deposit verb names a **tile and a
    /// material**, because one hex holds two workings; `abandon` names a *place* and already drops
    /// **every** holding on it, a forage row included. Widening a destructive verb with an optional
    /// token would make it quietly more destructive on exactly the hexes where the player meant one
    /// of two things. So it takes the deposit verbs' grammar (a tile, then a closed trailing material).
    ///
    /// **It exists because the row outlives its crew.** A working raised above its free floor is a
    /// holding, so `assign_labor … extract … 0` is *"stop cutting"* and keeps the row and its queue
    /// entry, unkept, for the whole ~104 turns the meter takes to slide back to the free floor.
    AbandonWorking {
        faction_id: u32,
        target_x: u32,
        target_y: u32,
        /// The deposit's material key (`extraction.json` → `deposits`), e.g. `"wood"`. **Required**:
        /// one hex can hold two workings, so a tile alone names neither.
        material: String,
    },
    // **RETIRED: `AbandonImprovement`** — "clear the build verb off every band working this source".
    //
    // The build verb is **derived from the meter** now (`forage::patch_build_verb` /
    // `fauna::herd_build_verb`, `docs/plan_standing_upkeep.md` §2.4): a source with progress on a
    // meter is building that rung, and the stored verb is only a declaration for a meter at **zero**.
    // A command that cleared a derived value would either do nothing or fight the derivation, and
    // both are worse than not having it. **The undo is its own verb now**: [`CommandPayload::Unqueue`]
    // withdraws the declaration and [`CommandPayload::Abandon`] puts the whole holding down
    // (`docs/plan_standing_upkeep.md` §2.5). Proto field 46 is reserved and was never reused.
    /// **PUT A SOURCE DOWN** — drop the band's *holding* of it: the assignment row **and** its
    /// declared build, on every band of the faction working it
    /// (`docs/plan_standing_upkeep.md` §2.5).
    ///
    /// **The meters are untouched.** The ground keeps what is on it and, with nobody holding it,
    /// rots back down at the rung's own rate exactly as an unkept improvement already does — so
    /// nothing is destroyed on the spot and it needs no confirmation.
    ///
    /// **One bit per source, never a number.** It is disposal rather than a smaller share; the
    /// per-source *funding* lever stays deleted.
    ///
    /// **The bare tile names a PLACE** — every holding on it, its road included. The working form
    /// (`material`) is [`Self::AbandonWorking`] exactly, and the branch form (`branch`) puts down the
    /// tile's source on that branch (a road) alone (`docs/plan_site_crews.md` §2.4).
    Abandon {
        faction_id: u32,
        /// The source: `Some` tile coordinates for a patch, or [`Self::Abandon::herd_id`] for a
        /// herd. Exactly one form is filled.
        target_x: Option<u32>,
        target_y: Option<u32>,
        herd_id: Option<String>,
        /// **A working**: with the tile pair, the deposit's material key — one hex can hold two
        /// workings, so the tile alone names neither. `None` = the tile's forage patch.
        material: Option<String>,
        /// **A branch's per-tile source** (the road branch's road): with the tile pair, the tile's
        /// source on that branch rather than its patch.
        branch: Option<String>,
    },
    /// **WITHDRAW A DECLARATION** — drop the source's declared build only, leaving the row, its
    /// take crew, its kit and the meter exactly as they are.
    ///
    /// It is the undo a declaration never had: `cultivate <f> <x> <y> 0` *set* the improvement with
    /// zero builders rather than clearing it, so an unwanted declaration was stuck. A declaration
    /// carries no crew at all now, so this is the only undo — and [`Self::Abandon`] is how a source
    /// with work already banked on it is put down.
    Unqueue {
        faction_id: u32,
        target_x: Option<u32>,
        target_y: Option<u32>,
        herd_id: Option<String>,
        /// **A working**: with the tile pair, the deposit's material key — one hex can hold two
        /// workings, so the tile alone names neither. `None` = the tile's forage patch.
        material: Option<String>,
        /// **A branch's per-tile source** (the road branch's road): with the tile pair, the tile's
        /// source on that branch rather than its patch.
        branch: Option<String>,
    },
    // **RETIRED: `BuildKit` and `UpkeepKit`** (proto fields 60 and 63, reserved). The per-entry
    // builders' kit and the per-site keeping kit were overrides of a per-kit lookup that
    // `docs/plan_pool_toe.md` §4 replaced: a pool's tools follow from the rung each of its sites
    // stands on and are settled band-wide by the player's marks, so nothing read either stored kit.
    /// **MARK ONE WORKED ROW WITH THE PLAYER'S OWN RANK** — `high` | `normal` | `low`, on the named
    /// band's assignment for that source (`docs/plan_standing_upkeep.md` §4.9 item 9b).
    ///
    /// **It is a stated value on the row, never a list position.** The band's scarcity handlers read
    /// it as the *outermost* level of their ordering — the shedding walk takes its hand off the
    /// lowest-ranked candidate **within** the step it had already chosen, and a short pen-feed store
    /// serves the high-ranked pens first — so a rank orders candidates and never creates or removes
    /// one. With every row at `normal` the behaviour is exactly what it was.
    ///
    /// The level token is lower-cased before it travels, as `upkeep_mode`'s mode is, and anything the
    /// sim does not know is refused by name rather than guessed at.
    WorkPriority {
        faction_id: u32,
        band_id: u64,
        target_x: Option<u32>,
        target_y: Option<u32>,
        herd_id: Option<String>,
        /// The level token: `"high"`, `"normal"` or `"low"`.
        level: String,
        /// **A working**: with the tile pair, the deposit's material key — one hex can hold two
        /// workings, so the tile alone names neither. `None` = the tile's forage patch.
        material: Option<String>,
        /// **A branch's declared build**: with the tile pair, the declared build on that branch (the road
        /// branch's road) rather than the tile's patch.
        branch: Option<String>,
    },
    /// **Stop a staffed row** (#871) - remove the band's row for one source (a patch, a herd, a
    /// working, a tile improvement), or its Roadwork pool when `roadwork` is set. The verb that
    /// ends a row now that `assign_labor`'s count is the player's Max and `0` means no Max.
    /// Addressed exactly as [`CommandPayload::WorkPriority`] is.
    StopLabor {
        faction_id: u32,
        band_id: u64,
        target_x: Option<u32>,
        target_y: Option<u32>,
        herd_id: Option<String>,
        material: Option<String>,
        branch: Option<String>,
        roadwork: bool,
    },
    /// **A band order** (#860): set, release or claim the order for `kind` (`"food"`, `"fodder"` or a
    /// material id).
    BandOrder {
        faction_id: u32,
        band_id: u64,
        kind: String,
        action: BandOrderAction,
        /// The one row a `release` / `claim` is about, `None` for the whole kind.
        row: Option<BandOrderRow>,
    },
    /// **A tribe's order** (#862), addressed by one of its member bands: the band names its tribe.
    TribeOrder {
        faction_id: u32,
        band_id: u64,
        action: TribeOrderAction,
    },
    /// **A city's order** (#865), addressed by one of its wards (a join, by the offered band).
    CityOrder {
        faction_id: u32,
        band_id: u64,
        action: CityOrderAction,
    },
    /// **Put a leader in a band's or a tribe's post** (#956;
    /// `assign_leader <faction> <leader_id> band=<id>|tribe=<id>|unit=<id>|pool [fill=<leader_id>]`).
    AssignLeader {
        faction_id: u32,
        leader_id: u64,
        target: LeaderPostTarget,
        fill: Option<u64>,
    },
    /// **Approve the chief's build proposal** for one band (`approve_proposal <faction> <band>`).
    ApproveProposal {
        faction_id: u32,
        band_id: u64,
    },
    /// **Queue a goods move between two bands of one faction in reach** (#1075,
    /// `supply_move <faction> <from> <to> <good> <amount>`).
    SupplyMove {
        faction_id: u32,
        from_band: u64,
        to_band: u64,
        good: String,
        amount: u32,
    },
    /// **Queue moves covering a band's short goods** (`supply_fill <faction> <to> [<good>]`).
    SupplyFill {
        faction_id: u32,
        to_band: u64,
        good: Option<String>,
    },
    /// **Snooze a chief's open ask** (`supply_not_now <faction> <asker> <good>`).
    SupplyNotNow {
        faction_id: u32,
        band_id: u64,
        good: String,
    },
    /// **A leader band's goal for one good** (`band_goal <faction> <band> <good> <value>`).
    BandGoal {
        faction_id: u32,
        band_id: u64,
        good: String,
        value: u32,
    },
    /// **"Not now" on a proposed build** (`defer_proposal <faction> <band> <build-key>`).
    DeferProposal {
        faction_id: u32,
        band_id: u64,
        build_key: String,
    },
    /// **Say how a band splits a maintenance pool it cannot stretch**
    /// (`docs/plan_standing_upkeep.md` §2.5) — `"spread"` (everything degrades a little) or
    /// `"priority"` (fund sources completely, most-invested first).
    ///
    /// It governs the one keeping **pool** left, `roadwork` (`docs/plan_site_crews.md` §1): a patch,
    /// herd or working is kept by its own crew, which keeps it first. What is left to decide for the
    /// roads is not *where the hands go* but *what happens when there are not enough of them* — one
    /// decision per band, not one per road.
    UpkeepMode {
        faction_id: u32,
        band_id: u64,
        /// The mode token; anything the sim does not know is refused by name rather than guessed at.
        mode: String,
    },
    ExtendPen {
        faction_id: u32,
        target_x: u32,
        target_y: u32,
    },
    /// **Commit a fraction of a kept herd to STANDING output** — milk, eggs and wool instead of meat
    /// (`docs/plan_pen_standing_yield.md`). The meat take becomes the existing take `× (1 −
    /// fraction)`; the herd pays its species' per-head rates for the share it keeps.
    ///
    /// **It names the HERD, not a tile**, unlike [`Self::ExtendPen`]: the two pastoral-only species
    /// the pastoral share exists for roam and have no pen anchor to point at.
    ///
    /// Queued like a ring — it banks work against the herd's own rung, and the new fraction takes
    /// effect when the meter completes.
    SetHerdOutput {
        faction_id: u32,
        herd_id: String,
        /// `0..1`. Refused outside that range, and refused when it is the fraction the herd already
        /// holds — that would charge the player a rung's work for no change.
        fraction: f32,
    },
    /// **Add an order — `recipe × count` — to the back of a band's bench queue.** The sim staffs it.
    ///
    /// *The bench is the assignment* (`docs/plan_crafting_and_materials.md` §7): there is no Crafter
    /// role and no labor target. **Every workable order is worked at once**, each with its own
    /// priority and a crew the sim deals in the same passes as the work rows (#873).
    BenchEnqueue {
        faction_id: u32,
        band_id: u64,
        recipe_id: String,
        /// Items to make. Every order has a count; a `0` is refused by the sim with a reason.
        count: u32,
    },
    /// **Set one queued order's count.** `order` indexes the bench's queue (`0` = the head).
    BenchOrderCount {
        faction_id: u32,
        band_id: u64,
        order: u32,
        count: u32,
    },
    /// **Take one order off the queue.** Removing the head spends the pile it had drawn, exactly as
    /// clearing the bench always did; the crew stays at the bench.
    BenchRemoveOrder {
        faction_id: u32,
        band_id: u64,
        order: u32,
    },
    /// **Move one order up one place.** Raising order `1` makes it the head; the displaced head keeps
    /// its progress and its pile.
    BenchRaiseOrder {
        faction_id: u32,
        band_id: u64,
        order: u32,
    },
    /// **Order a whole kit** (issue #780): `kits` kits queued together as ONE grouped bench order.
    /// One kit is one unit of each item the kit uses; the order is a count the player chose and is
    /// never netted against who already has a kit. `recipes` names one recipe per item of the kit.
    /// The crew is untouched.
    BenchEnqueueKit {
        faction_id: u32,
        band_id: u64,
        kit_id: String,
        /// How many kits to build.
        kits: u32,
        /// One recipe id per item of the kit.
        recipes: Vec<String>,
    },
    /// **Take a whole kit order off the queue** — every part. `kit_order` is `BenchKitOrder.id`.
    BenchRemoveKit {
        faction_id: u32,
        band_id: u64,
        kit_order: u32,
    },
    /// **Move one bench unit to a priority group and a place in it** - see [`BenchMoveTarget`].
    BenchMove {
        faction_id: u32,
        band_id: u64,
        target: BenchMoveTarget,
        /// The level token: `"high"`, `"normal"` or `"low"`.
        level: String,
        /// The 0-based place among the group's units, with the moved unit taken out first.
        place: u32,
    },
    /// **Change a whole kit order's count** - `kits` and every part's target become `count`.
    BenchKitCount {
        faction_id: u32,
        band_id: u64,
        kit_order: u32,
        count: u32,
    },
    /// **Move a whole kit order up** over the unit directly ahead of it.
    BenchRaiseKit {
        faction_id: u32,
        band_id: u64,
        kit_order: u32,
    },
    /// **MARK ONE BAND'S CRAFTING BENCH WITH THE PLAYER'S OWN RANK** — `high` | `normal` | `low`,
    /// the same [`CommandPayload::WorkPriority`] sets on a worked row.
    ///
    /// **The bench's own verb, not a `work_priority` token.** Every other bench command is addressed
    /// `<faction> <band>` with no source, and `work_priority`'s grammar reads a bare single token as
    /// a **herd id** — so `work_priority <f> <b> bench low` would be ambiguous with a herd named
    /// `bench`. A sibling verb has no ambiguity to resolve and matches the family it joins.
    BenchPriority {
        faction_id: u32,
        band_id: u64,
        /// The queue index of the order ranked (a kit part ranks its whole kit).
        order: u32,
        /// The level token: `"high"`, `"normal"` or `"low"`.
        level: String,
    },
    /// **TURN A BAND'S BENCH AUTO-CRAFT ON OR OFF** — while on, an empty queue is refilled from the
    /// ranked craft suggestions. Off clears the skipped set and leaves existing orders alone.
    BenchAuto {
        faction_id: u32,
        band_id: u64,
        enabled: bool,
    },
    /// **SKIP THE AUTO ORDER THE BENCH IS WAITING ON** — parks its item and queues the next
    /// suggestion. Refused unless nothing is workable and the head order is an auto order.
    BenchAutoSkip {
        faction_id: u32,
        band_id: u64,
    },
    /// **THE WARRIOR CARD'S SETTINGS FOR ONE BAND** - proto field 107. A field left `None` is left as
    /// it stands; at least one is set. `militia` is a count of the band's workers.
    WarriorSettings {
        faction_id: u32,
        band_id: u64,
        defence_share: Option<f32>,
        militia: Option<u32>,
        pursue: Option<bool>,
        /// `"strike_hard"` or `"wear_down"`.
        front: Option<String>,
    },
    /// **A VERB ON THE ORDER OF BATTLE** - proto field 109. See [`UnitOrderAction`].
    UnitOrder {
        faction_id: u32,
        action: UnitOrderAction,
    },
    /// **AN ORDER TO ONE GROUP OF THE BATTLE AT A BAND'S CAMP** - proto field 108. `group` is
    /// `"army"` or `"militia"`, `order` is `"hold"`, `"regroup"` or `"retreat"`.
    BattleOrder {
        faction_id: u32,
        band_id: u64,
        group: String,
        order: String,
        pursue: Option<bool>,
        /// `"strike_hard"` or `"wear_down"`.
        front: Option<String>,
        /// With `group == "unit"`: the attacking unit's id (an order from the ATTACKER's faction).
        unit: Option<u64>,
    },
    /// The Telling: answer a pending narrative fork with one of its authored choices.
    AnswerFork {
        faction_id: u32,
        beat_id: String,
        choice_id: String,
    },
    CancelOrder {
        faction_id: u32,
        band_id: Option<u64>,
        scope: CancelScope,
    },
    AssignLabor {
        faction_id: u32,
        band_id: Option<u64>,
        role: String,
        workers: u32,
        target_x: Option<u32>,
        target_y: Option<u32>,
        fauna_id: Option<String>,
        /// **RETIRED by the harvest floor arc** — a labor assignment carries a [`Self::AssignLabor`]
        /// `floor`, not a stance. Kept on the payload only because the proto field number is
        /// immutable once shipped; the server ignores it.
        policy: Option<String>,
        /// Which named plant a **forage** `Cultivate`/`Sow` should commit the patch to — a
        /// `flora_config.json` species key. `None` = *"pick the tile's dominant legal plant"*
        /// (`docs/plan_flora_roster.md` §4.3). Ignored for every other role.
        species: Option<String>,
        /// **WHERE THE CREW STOPS, as a fraction of the source's carrying capacity.** `None` = the
        /// sim's default (`components::DEFAULT_ESCAPEMENT_FLOOR`). Validated `0.0..=1.0` at the
        /// server boundary and **rejected**, never clamped. Ignored by the band-wide roles.
        floor: Option<f32>,
        /// **The kit this crew works under** — an `equipment.json` roster id. `None` = the job's
        /// default. An unknown id, or one whose `jobs` does not cover this role, is a **command
        /// failure with a reason**, never a silent fall back: naming a kit is how the player
        /// compares tiers, so a quiet substitution answers a different question than the one asked.
        /// Ignored by the band-wide roles, which consume no kit component.
        kit_id: Option<String>,
        /// **WHICH PLANTS A FORAGE CREW CARRIES HOME** (the selective gather) — `flora_config.json`
        /// species keys. **Empty means take the whole basket**, the default and byte-identical to
        /// every command sent before this field existed; naming one or more leaves the rest of the
        /// stand standing.
        ///
        /// Not [`Self::AssignLabor::species`], which is the *commit* crop a `Cultivate`/`Sow` names
        /// and which is inert until that improvement completes. A key the roster does not know, or
        /// one that does not grow on **this** tile, is a **command failure with a reason** — never
        /// silently dropped, because a dropped selection is indistinguishable from *"take
        /// everything"*. Order and duplicates are irrelevant: the sim sorts and deduplicates on
        /// construction. Ignored by every other role.
        take_species: Vec<String>,
        /// **MIGRATION MODE** (`docs/plan_roaming_bands.md`) — on a **hunt** row, the band's camp
        /// moves with the herd it hunts. Only a migratory herd can be followed; anything else is a
        /// command failure with a reason. Ignored by every other role.
        move_with_herd: bool,
    },
    MoveBand {
        faction_id: u32,
        band_id: Option<u64>,
        target_x: u32,
        target_y: u32,
    },
    SendExpedition {
        faction_id: u32,
        band_id: Option<u64>,
        party_workers: u32,
        target_x: u32,
        target_y: u32,
        /// **The kit the ranging party is SENT OUT WITH** — an `equipment.json` roster id, resolved
        /// **once** at launch and carried for the party's whole life. `None` = the **expedition**
        /// job's default (`ranging`), which arms both of the ways a provisioned party feeds itself;
        /// an unknown id, or one whose `jobs` does not include `expedition`, fails the command with
        /// a reason. Same rule as [`Self::SendDenialRaid::kit_id`].
        kit_id: Option<String>,
        /// **The scout's pack** (`docs/plan_early_diplomacy.md` §1, stage 1): goods drawn from the
        /// band at launch, bounded by the party's carry. Empty carries nothing.
        pack: Vec<TradeCargoItem>,
        /// What the party does with the pack when it sights a stranger. `Keep` is the default.
        strangers: StrangersKind,
        /// **Shadow an enemy army**: the sighted enemy unit's id (`follow <unit>` on the text
        /// grammar). The target tile is then only where the army was sighted; the party re-aims at
        /// it each turn. `None` = an ordinary scout.
        follow_unit: Option<u64>,
    },
    RecallExpedition {
        faction_id: u32,
        expedition_band_id: u64,
    },
    /// **Form a new band** — a resident band splits in two on the tile it is standing on
    /// (`docs/plan_band_fission.md`). `workers` is the player's ONE input; children, elders and
    /// every store divide on the share it implies, so the new band is a smaller copy of the one it
    /// came from rather than a party with a composition of its own.
    SplitBand {
        faction_id: u32,
        band_id: Option<u64>,
        workers: u32,
    },
    /// **Outfit and launch a DENIAL RAID** (`docs/plan_denial_raid.md`). Proto field 49.
    ///
    /// **It carries no floor, and cannot be given one.** Its escapement ceiling is the herd's whole
    /// standing stock, so there is no floor to name — the order is *"this herd, this
    /// many people"*: there is nothing here to validate and nothing to tune.
    ///
    /// **No target faction** — denial is aimed at a herd, not at a player.
    SendDenialRaid {
        faction_id: u32,
        band_id: Option<u64>,
        party_workers: u32,
        fauna_id: String,
        /// **The kit the raid is SENT OUT WITH** — the one thing there *is* to say about a mission
        /// that carries no floor, because a kit is a property of the **party** rather than of the
        /// mission. An `equipment.json` roster id, resolved **once** at launch and carried for the
        /// party's whole life. `None` = the hunt job's default; an unknown id, or one whose `jobs`
        /// does not include `hunt`, fails the command with a reason.
        kit_id: Option<String>,
    },
    /// **Outfit and launch a TRADE EXPEDITION** — the first rider on the connection primitive
    /// (`docs/plan_contact_and_logistics.md` §Q5, arc #527). Proto field 55.
    ///
    /// **A shipment is a party that walks it.** There is no persistent link component underneath in
    /// this slice: what maintains a link is a *route*, and the route ladder is what will hold that
    /// state.
    ///
    /// **Gated on a CONNECTION, never on a faction.** The sending band must hold a live tie to the
    /// destination band; there is deliberately no same-faction check anywhere, because faction is a
    /// property of the endpoint.
    SendTradeExpedition {
        faction_id: u32,
        band_id: Option<u64>,
        party_workers: u32,
        /// The destination's `BandId` — a durable id, never an entity.
        destination_band_id: u64,
        /// What the party is loaded with. **Empty is a command failure**, not an empty shipment.
        cargo: Vec<TradeCargoItem>,
        /// **The kit the party is sent out with**, resolved once at launch — same rule as
        /// [`Self::SendDenialRaid::kit_id`].
        kit_id: Option<String>,
        /// **An offer rather than a gift** (`docs/plan_early_diplomacy.md` §1): it always waits for
        /// the receiving people's answer. `false` is a gift, which lands on arrival when the
        /// receiver's standing answer covers it.
        offer: bool,
    },
    /// **Post part of a band at another band it holds a live tie with** — a stationed party
    /// (`docs/plan_contact_and_logistics.md` "Settled by #774"). Proto field 84.
    ///
    /// Gated on a connection to the host; a host of another people also needs that people's
    /// hospitality, a host of the sender's own never asks it. The home band feeds the party, so the
    /// launch draws no provisions.
    StationExpedition {
        faction_id: u32,
        band_id: Option<u64>,
        party_workers: u32,
        /// The host's `BandId` — a durable id, never an entity.
        host_band_id: u64,
        /// **The kit the party is sent out with**, resolved once at launch — same rule as
        /// [`Self::SendDenialRaid::kit_id`].
        kit_id: Option<String>,
    },
    ExportMap {
        path: Option<String>,
    },
    /// Boot-idle new game: generate a world on demand (the server boots with none). `seed == 0`
    /// randomizes the map seed, mirroring `ResetMap`; an unknown `profile_id` is rejected server-side.
    /// Proto field 43.
    NewGame {
        preset_id: String,
        width: u32,
        height: u32,
        seed: u64,
        profile_id: String,
        /// **How many peoples of each start archetype the player asked for, NOT counting their
        /// own.** The human seat is faction 0 and always takes the profile's first archetype.
        ///
        /// An archetype **not listed** means *"nobody picked"* - the text grammar's optional
        /// arguments, a direct scene launch, any caller that does not care - and resolves
        /// server-side to the **unattended** count: the archetype's own `default_count` pin, else
        /// none. An explicit `0` is a player who chose none. That is deliberately **not** the
        /// [`ArchetypeCapacity::default_count`] a New Game screen pre-selects: that number scales
        /// with the map, and a process nobody is watching should not gain peoples from it. An id
        /// the profile does not carry rejects the command. A count above what the grid seats is
        /// clamped server-side with a warning, never a refusal.
        archetype_counts: Vec<ArchetypeCount>,
    },
    /// Stage a config-tuning override, applied at the **next** `new_game`. Proto field 47.
    ///
    /// `patch_json` is carried as an opaque string on purpose: it is a *sparse* patch whose shape is
    /// that of the target config, which `sim_runtime` deliberately knows nothing about. The server
    /// merges, validates and installs it.
    SetConfigOverride {
        kind: ConfigOverrideKind,
        patch_json: String,
    },
    /// Drop every staged config override; the next `new_game` boots on the shipped configs.
    /// Proto field 48.
    ClearConfigOverrides,
    /// **Ask the sim a question and get an answer back on the same socket.** Proto field 50, and the
    /// only payload in this enum that is *answered* rather than *applied*.
    ///
    /// It mutates nothing, so it is deliberately outside the replay log: a logged query would make a
    /// replay re-answer questions nobody asked. `request_id` is the client's own correlation number,
    /// echoed on the [`QueryReplyEnvelope`] that comes back.
    Query {
        request_id: u64,
        query: QueryPayload,
    },
    /// **Write the world to a named slot.** Proto field 66.
    ///
    /// Answered on the query channel with a [`QueryReply::SaveOp`], because a client that cannot
    /// tell whether its save landed has not saved. `slot` is free-form but validated server-side —
    /// it becomes a filename — and [`AUTOSAVE_SLOT`] is refused here: only the autosave hook writes
    /// that one, or an explicit save would silently destroy the rolling backup.
    SaveGame {
        request_id: u64,
        slot: String,
    },
    /// **Replace the running world with a saved one.** Proto field 67.
    ///
    /// Not replayable, and it **re-bases the command log**: everything before a load is unreachable,
    /// exactly as for `NewGame` and `ResetMap`. The reply carries the config drift, which is the one
    /// thing about a load no snapshot can tell the client.
    LoadGame {
        request_id: u64,
        slot: String,
    },
    /// **Remove a slot from disk.** Proto field 68.
    DeleteSave {
        request_id: u64,
        slot: String,
    },
    /// **DEV: build a world from a scenario file** (`docs/plan_scenarios.md`). Proto field 101.
    ///
    /// Not replayable and it re-bases the command log, like `NewGame` and `LoadGame`; answered with a
    /// [`QueryReply::ScenarioOp`]. The `path` is read by the server, so a sender in another working
    /// directory names an absolute one.
    LoadScenario {
        request_id: u64,
        path: String,
    },
    /// **DEV: write the live world out as a scenario file** (`docs/plan_scenarios.md` section 2.10).
    /// Proto field 102. Changes no world, so it is not replayable; answered with a
    /// [`QueryReply::ScenarioOp`]. A relative `path` resolves under the server's `SIM_SCENARIO_DIR`.
    ExportScenario {
        request_id: u64,
        path: String,
    },
    /// **DEV: list the scenario files and the scenario file's JSON Schema.** Proto field 103.
    /// Answered with a [`QueryReply::ScenarioOp`] (`files`, `schema`); not replayable.
    ListScenarios {
        request_id: u64,
    },
    /// **DEV: read one scenario file** from the fixture or the export directory. Proto field 104. Answered with a
    /// [`QueryReply::ScenarioOp`] (`path`, `text`); not replayable.
    ReadScenario {
        request_id: u64,
        path: String,
    },
    /// **DEV: write one scenario file, only if it would load** (fixture directory only). Proto field 105. The server parses
    /// `text` and builds a trial world from it, dropped; zero refusals writes it byte for byte, and
    /// otherwise nothing is written and the refusals are the answer. The live world is never touched.
    /// Answered with a [`QueryReply::ScenarioOp`]; not replayable.
    WriteScenario {
        request_id: u64,
        path: String,
        text: String,
    },
    /// **One band's outfitting loadout.** Proto field 69, and the **one** source of a faction's
    /// starting gear and material — a spawning band owns nothing.
    ///
    /// **Addressed per band**, because every band has a window of its own: the spawned band's opens
    /// at world build, and a band that splits hands its splinter one. `band_id` is the durable
    /// [`crate`] band id, never an entity handle.
    ///
    /// World-mutating, so it rides the replay log like the other outfitting verbs. It fails
    /// **closed and whole**: the server refuses the entire command on a closed window, an unknown or
    /// empty kit, an unpickable material, a duplicate line, a budget overspent, a pick the parent
    /// cannot cover, or a revision that would strand a take a further split already moved.
    SetStartingLoadout {
        faction_id: u32,
        band_id: u64,
        kits: Vec<StartingKitAllocation>,
        materials: Vec<StartingMaterialAllocation>,
    },
    /// **A connection says which faction seat it drives.** Proto field 71, and the one payload here
    /// that is about the *connection* rather than about the world.
    ///
    /// After it, the server takes the faction of every command from the **seat** and refuses one
    /// whose wire `faction_id` disagrees — an error, never a hint. A connection that has claimed no
    /// seat may send only the payloads that name no faction at all.
    ///
    /// Answered with a [`QueryReply::SeatClaim`], because a client that cannot tell whether it holds
    /// the seat cannot know whether its orders will be obeyed. Not replayable and never logged: a
    /// claim mutates no world.
    ClaimSeat {
        request_id: u64,
        faction_id: u32,
        /// `true` on the AI driver's claim; the server times out only AI seats.
        ai: bool,
    },
}

/// One line of the kit half of an opening loadout: `count` of an `equipment.json` roster kit. Every
/// item that kit `uses` lands `count` times, so two kits sharing an item **add**.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StartingKitAllocation {
    pub kit_id: String,
    pub count: u32,
}

/// One line of the material half: `units` of a `materials.json` material. One budget point buys one
/// unit.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StartingMaterialAllocation {
    pub material_id: String,
    pub units: u32,
}

/// **The slot the autosave hook owns.** An explicit [`CommandPayload::SaveGame`] naming it is
/// refused with [`save_error::RESERVED_SLOT`]: the point of a rolling autosave is that the player
/// cannot overwrite it by accident, and a name collision is exactly that accident.
pub const AUTOSAVE_SLOT: &str = "autosave";

/// Which question a [`CommandPayload::Query`] asks. Mirrors the proto `QueryCommand.query` oneof.
#[derive(Debug, Clone, PartialEq)]
pub enum QueryPayload {
    DenialRaidForecast(DenialRaidForecastQuery),
    HuntCrewTake(HuntCrewTakeQuery),
    /// *"What is on disk?"* Answered from each save's **header alone** — the format keeps the header
    /// in its own uncompressed document so a listing never inflates or decodes a world.
    ListSaves,
    /// *"On a grid this size, how many AI factions may I ask for?"* Asked from the New Game screen,
    /// where there is no world yet, and answered from the live config before the world gate — the
    /// same shape [`Self::ListSaves`] takes and for the same reason.
    FactionCapacity(FactionCapacityQuery),
    /// *"What does this crew bring home per turn off this source, and how far do they walk?"* — the
    /// work row's compose sheet, on both webs. See [`WorkPartyForecastQuery`].
    WorkPartyForecast(WorkPartyForecastQuery),
    /// *"What does each crew size cut off this working with this kit?"* — the deposit compose
    /// sheet, before the commit. See [`DepositCrewTakeQuery`].
    DepositCrewTake(DepositCrewTakeQuery),
    /// **The patch's take at every crew size, after keeping** — the forage twin of
    /// [`Self::DepositCrewTake`]. See [`ForageCrewTakeQuery`].
    ForageCrewTake(ForageCrewTakeQuery),
    /// **The compose sheet's dry run of the real staffing** — what crew a row would be given if it
    /// were added or re-stated, and which rows lose hands. See [`StaffingPreviewQuery`].
    StaffingPreview(StaffingPreviewQuery),
    /// *"Is a world running, and which one?"* Answered before the world gate, like
    /// [`Self::ListSaves`], because it is asked while the server may be idle.
    WorldStatus,
    /// What a headquarters would reach from a hex. See [`CommandRangeQuery`].
    CommandRange(CommandRangeQuery),
}

/// **What a unit's headquarters would reach** from the hex (`x`, `y`) under `leader_id` (`0` = its
/// own, which may be nobody). For a soldier unit the hex is not read and the answer is
/// [`CommandRangeReply::help_percent`] alone.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CommandRangeQuery {
    pub faction_id: u32,
    pub unit_id: u64,
    pub leader_id: u64,
    pub x: u32,
    pub y: u32,
}

/// The answer to [`CommandRangeQuery`].
#[derive(Debug, Clone, PartialEq, Default)]
pub struct CommandRangeReply {
    pub range: u32,
    /// Hexes help arrives whole at, and hexes where it is fading.
    pub full: Vec<(u32, u32)>,
    pub fading: Vec<(u32, u32)>,
    /// The soldier units under the headquarters, by where each stands.
    pub units_in: Vec<u64>,
    pub units_fading: Vec<u64>,
    pub units_out: Vec<u64>,
    /// The distance of the nearest enemy in sight, when it is near enough to expose a headquarters.
    pub enemy_distance: Option<u32>,
    /// A soldier unit's: the percent leaders would add to it in battle.
    pub help_percent: f32,
    /// The turns its headquarters would walk to the hex.
    pub turns_away: u32,
    /// The units the headquarters handles under the asked leader; `0` for a soldier unit.
    pub units_limit: u32,
}

/// **THE DRY RUN OF THE REAL STAFFING** — *"if this band added (or re-stated) this row at this
/// Priority / Max / floor / kit, what crew would the staffing give it, and which rows lose hands?"*
/// Answered by running the staffing `assign_labor` runs on a copy of the band's allocation.
#[derive(Debug, Clone, PartialEq)]
pub struct StaffingPreviewQuery {
    pub faction_id: u32,
    /// The asking band's durable `BandId`.
    pub band_id: u64,
    /// The row: a herd, a patch (with its crop selection) or a deposit.
    pub source: WorkPartySource,
    /// An `equipment.json` roster id; **empty** = the default `assign_labor` would resolve.
    pub kit_id: String,
    /// The composed escapement floor, `0.0..=1.0`.
    pub floor: f32,
    /// `high` | `normal` | `low` (the `work_priority` vocabulary); empty = `normal`.
    pub priority: String,
    /// The row's Max; `0` = no Max.
    pub max_workers: u32,
}

/// One row whose crew falls under the previewed row — see [`StaffingPreviewReply::losses`].
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct StaffingPreviewLoss {
    /// The labor kind token (`forage`, `hunt`, `extract`, `tile`, `band`, `roadwork`),
    /// `build:<kind>` for a declared build's builders, or [`STAFFING_LOSS_KIND_BENCH`] for a bench
    /// order's crafters.
    pub kind: String,
    pub x: u32,
    pub y: u32,
    pub herd_id: String,
    pub material: String,
    pub branch: String,
    /// The crew staffed without the previewed row, and with it.
    pub before: u32,
    pub after: u32,
    /// A bench row's order, named as the Crafting panel names it; empty for every other kind.
    pub order_name: String,
}

/// **The loss kind of a bench order's crafters** — the bench is staffed in the same passes as the
/// take rows and builds, so a previewed row can take hands from it.
pub const STAFFING_LOSS_KIND_BENCH: &str = "bench";

/// The answer to [`StaffingPreviewQuery`].
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct StaffingPreviewReply {
    /// The previewed row's crew after the restaff; `keepers + kitted + bare == workers`.
    pub workers: u32,
    pub keepers: u32,
    pub kitted: u32,
    pub bare: u32,
    /// The hands pass 3 left unused without / with the previewed row (`idleWorkers`).
    pub idle_before: u32,
    pub idle_after: u32,
    /// Rows whose crew falls: Priority order (High first), then row order; builds last.
    pub losses: Vec<StaffingPreviewLoss>,
}

/// **THE DEPOSIT COMPOSE SHEET'S QUESTION** (#663) — what a crew of each size, off this band,
/// carrying this kit, cuts off this working this turn, how many of them hold the whole kit, and what
/// they would cut once the working is raised one rung. Priced as a **prospective row**
/// through the turn's own functions, so committing crew `n` with this kit makes the turn pay row
/// `n`'s [`DepositCrewTakeRow::take`].
#[derive(Debug, Clone, PartialEq)]
pub struct DepositCrewTakeQuery {
    pub faction_id: u32,
    /// The asking band's durable `BandId`.
    pub band_id: u64,
    /// The working's tile — with [`Self::material`], its key, because one tile can hold two.
    pub x: u32,
    pub y: u32,
    pub material: String,
    /// An `equipment.json` roster id, **required** (`none` is a real answer); unknown or not listing
    /// `extract` is refused.
    pub kit_id: String,
    /// The composed escapement floor, a fraction of the deposit's capacity — a term in the reach.
    pub floor: f32,
    /// The stepper's cap: one row per crew size `1..=max_workers`.
    pub max_workers: u32,
}

/// **THE PATCH'S TAKE AT EVERY CREW SIZE, AFTER KEEPING** (`docs/plan_site_crews.md`) — so the
/// compose sheet reads the take at `n` workers rather than pricing every worker as a gatherer: a
/// kept patch's crew keeps it first and gathers with the rest.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct ForageCrewTakeQuery {
    pub faction_id: u32,
    /// The asking band's durable `BandId`.
    pub band_id: u64,
    pub x: u32,
    pub y: u32,
    /// The crop selection the crew gathers; empty = the whole basket.
    pub take_species: Vec<String>,
    /// An `equipment.json` roster id, **required**; unknown or not listing `forage` is refused.
    pub kit_id: String,
    /// The composed escapement floor, a fraction of the patch's capacity.
    pub floor: f32,
    /// The stepper's cap: one row per crew size `1..=max_workers`.
    pub max_workers: u32,
    /// **The crop the ground WOULD be committed to**, for the rows' `next_rung_*` — the sheet's
    /// picked crop on an uncommitted patch. `""` = the plant the sim would settle on for the rung;
    /// a plant that does not grow here is treated the same. Ignored on a committed patch.
    pub crop: String,
}

/// **ONE CREW SIZE ON THE PATCH COMPOSE SHEET** — see [`ForageCrewTakeQuery`].
#[derive(Debug, Clone, PartialEq, Default)]
pub struct ForageCrewTakeRow {
    /// Echoed so the row is self-describing. Rows ascend from `1`.
    pub workers: u32,
    /// **Next turn's take, in provisions**, by the hands left after keeping.
    pub take: f32,
    /// **The hands this crew spends keeping the patch**, fractional.
    pub keep_hands: f32,
    /// **Next turn's take, in provisions, once the rung in flight is finished** — or the next rung
    /// up where nothing is in flight: the same crew on the finished rung, **its keeping netted** at
    /// that rung's bill. `0` at the top of the branch. The compose sheet's *once sown / once tended*.
    pub next_rung_take: f32,
    /// **The hands this crew would spend keeping the finished rung**, fractional.
    pub next_rung_keep_hands: f32,
    /// **The same take's fodder once the rung is finished**, credited — `0` where the sim would
    /// refuse the credit (nothing is gated: every harvest that yields fodder banks it).
    pub next_rung_fodder: f32,
    /// **The same take's materials once the rung is finished**, one row per material, keeping
    /// netted. Never summed across materials.
    pub next_rung_materials: Vec<MaterialPayoff>,
}

/// The answer to [`ForageCrewTakeQuery`].
#[derive(Debug, Clone, PartialEq, Default)]
pub struct ForageCrewTakeReply {
    /// One row per crew size, ascending, `1..=max_workers`.
    pub per_crew: Vec<ForageCrewTakeRow>,
}

/// **ONE CREW SIZE ON THE DEPOSIT COMPOSE SHEET** — see [`DepositCrewTakeQuery`].
#[derive(Debug, Clone, PartialEq, Default)]
pub struct DepositCrewTakeRow {
    /// Echoed so the row is self-describing. Rows ascend from `1`.
    pub workers: u32,
    /// **This turn's cut at the rung the working holds** — bare rate × crew plus what the kit's
    /// tools add on that rung, capped by the crew's carry over the material's weight and by the
    /// reach at the floor, off the stock renewed first. The sheet's NEXT TURN.
    pub take: f32,
    /// **Workers holding the WHOLE kit** — the scarcest of the kit's items, out of this crew's share
    /// of the band's stock: the *N* of *"N of `workers` kits available"*, and exactly the
    /// `kitWorkersHolding` the row publishes once this crew is committed. The crew's head count for a
    /// kit carrying nothing (`none`).
    pub armed_workers: f32,
    /// **The crew's cut once the working is raised one rung**, before the reach caps it — the
    /// sheet's *"once felled"* figure. `0` at the top of a branch.
    pub next_rung_take: f32,
    /// **The hands this crew spends keeping the working**, fractional — `workers - keep_hands` cut.
    pub keep_hands: f32,
}

/// The answer to [`DepositCrewTakeQuery`].
#[derive(Debug, Clone, PartialEq, Default)]
pub struct DepositCrewTakeReply {
    /// One row per crew size, ascending, `1..=max_workers`.
    pub per_crew: Vec<DepositCrewTakeRow>,
    /// The rung the working holds, `"<branch>:<id>"` — an unopened working reads its free floor.
    pub held_rung: String,
    /// The rung above it, `""` at the top of the branch.
    pub next_rung: String,
    /// `true` inside the band's work range, `false` past it — a plain fact that zeroes nothing. A
    /// far working posts a work party and is cut at the source like any other, so every take above
    /// is the cut at the deposit; what reaches home is the work-party query's answer.
    pub in_range: bool,
}

/// **WHICH SOURCE A WORK-PARTY QUESTION IS ABOUT** — a herd, a patch or a deposit, the three webs a
/// party works.
#[derive(Debug, Clone, PartialEq)]
pub enum WorkPartySource {
    Hunt {
        herd_id: String,
    },
    Forage {
        x: u32,
        y: u32,
        /// `flora_config.json` species keys the crew carries home. **Empty takes the whole
        /// basket**, exactly as an assignment's own take selection does.
        take_species: Vec<String>,
    },
    /// A deposit — the `extract` row's source. `material` is an `extraction.json` deposit id
    /// (`wood`, `stone`); ground holding none of it is refused as
    /// [`query_error::UNKNOWN_DEPOSIT`]. The reply's `rate_home` is in that material's own units.
    Extract {
        x: u32,
        y: u32,
        material: String,
    },
}

/// *"What does THIS crew, off THIS band, carrying THIS kit, bring home per turn off THIS source at
/// THIS floor — and how far do they walk?"*
///
/// Answered by stepping the **same** caravan function the turn publishes a row's `netRateHome`
/// through (`core_sim::work_party::forecast_caravan`), at the same pricing, so the sheet and the
/// assigned row it becomes quote one number.
#[derive(Debug, Clone, PartialEq)]
pub struct WorkPartyForecastQuery {
    pub faction_id: u32,
    /// The asking band's durable `BandId` — its position, its live gear and any party it already
    /// has on this source price the answer.
    pub band_id: u64,
    pub source: WorkPartySource,
    /// An `equipment.json` roster id, **required** — the rule every forecast query follows.
    pub kit_id: String,
    pub workers: u32,
    pub floor: f32,
}

/// **The answer to [`WorkPartyForecastQuery`].**
#[derive(Debug, Clone, PartialEq, Default)]
pub struct WorkPartyForecastReply {
    /// `false` inside the band's work range: no party, no walk, and `rate_home` is the ordinary
    /// local row's steady rate. Every walk field reads `0` with it.
    pub posts_a_party: bool,
    /// **Cargo per turn arriving at the home band** — food off a herd or a patch, the material's own
    /// units off a deposit — what the assigned row will publish as `netRateHome`.
    pub rate_home: f32,
    /// The one-way walk in tiles, from the apron and shortened by any road.
    pub walk_tiles: u32,
    /// The same walk in turns.
    pub walk_turns: u32,
    /// The expected hunters on the road at any one time, averaged over the horizon.
    pub hunters_on_the_road: f32,
    /// The 1-based turn the first load lands, or `0` for none within the horizon.
    pub first_load_turn: u32,
    /// **Next turn's take AT THE SOURCE by the asked crew, after keeping** — food off a herd or a
    /// patch, the material's units off a deposit, by the hands the site's keeping leaves
    /// (`docs/plan_site_crews.md` §2.1). Before any walk: a far crew's take lands home later.
    pub take_next_turn: f32,
    /// **The hands the asked crew spends keeping the site**, fractional — `workers − keep_hands`
    /// gather, hunt or cut.
    pub keep_hands: f32,
    /// **Cargo per turn lost on the walk home to transit rot** (#706), over the same horizon as
    /// `rate_home` (which is net of it). `0` inside the apron and on any walk everything survives.
    pub spoiled_rate_home: f32,
    /// **The share of [`Self::rate_home`] the home band can EAT before it spoils** (`1` = all of it);
    /// `rate_home` is the walk's rot alone. Meaningful only when `posts_a_party`.
    pub eaten_fraction: f32,
    /// **The shortest shelf life among the cargo's classes that rot on this walk**, in turns; `0`
    /// when nothing rots.
    pub transit_keeps_turns: f32,
    /// **A far forage row's fodder per turn ARRIVING home** (#706) — it rides the packs, so a
    /// delivered rate over `rate_home`'s horizon; the credited figure. `0` inside the apron and on a
    /// hunt, which yields none.
    pub fodder_rate_home: f32,
    /// **A far row's materials per turn arriving home** — a basket's, or a hunt's hide, bone and
    /// sinew — one row per material. Empty inside the apron and on a deposit.
    pub materials_rate_home: Vec<MaterialPayoff>,
}

/// One archetype's requested count in a [`CommandPayload::NewGame`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ArchetypeCount {
    /// An archetype id from the start profile's catalog.
    pub id: String,
    pub count: u32,
}

/// The grid the player is **configuring**, not the one the server is running: the ceiling is a
/// property of the map about to be built.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FactionCapacityQuery {
    pub width: u32,
    pub height: u32,
    /// The start profile whose archetypes are asked about. Empty or unknown reads as the server's
    /// active profile.
    pub profile_id: String,
}

/// **What the New Game screen draws its people controls from**: one row per start archetype of the
/// profile, in catalog order. The rows come from one function in the sim
/// (`core_sim::archetype_capacities`) so a client never restates the pre-selection; the ceiling it
/// stops each control at is [`ArchetypeCapacity`]'s formula.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct FactionCapacityReply {
    pub archetypes: Vec<ArchetypeCapacity>,
}

/// **One archetype's capacity row.**
///
/// # The ceiling contract
///
/// A client computes how many of archetype `k` it may ask for as
/// `max(0, site_count_k - 1 - sum_{j<k} count_j)`: the `1` is the human seat and `count_j` is the
/// CURRENT count chosen for each EARLIER archetype. The server applies the same formula in order
/// against the earlier GRANTED counts and clamps with a warning.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ArchetypeCapacity {
    /// Stable key; what a new game's [`ArchetypeCount::id`] names.
    pub id: String,
    /// What the New Game screen calls this kind of people.
    pub display_label: String,
    /// How many starts the grid seats at this archetype's separation, the human seat included.
    pub site_count: u32,
    /// **The count the control PRE-SELECTS**, already clamped against the earlier archetypes'
    /// defaults.
    ///
    /// ⛔ **Not what an unlisted archetype resolves to.** That is the unattended count (the pin,
    /// else none); this is an offer to a player looking at a screen. A client that pre-selects
    /// this value must therefore **send it explicitly**.
    pub default_count: u32,
}

/// *"What does this raid, off this band, carrying this kit, do to this herd?"* No floor, because the
/// mission carries none.
#[derive(Debug, Clone, PartialEq)]
pub struct DenialRaidForecastQuery {
    pub faction_id: u32,
    pub band_id: u64,
    pub herd_id: String,
    pub kit_id: String,
    pub party_workers: u32,
    /// **The largest party this band could field** — its idle workers. Bounds the `party_needed`
    /// search, which walks `1..=max` and stops at the first party that drives the herd past
    /// recovery; `0` answers the sentinel.
    pub max_party_workers: u32,
}

/// *"How many animals does a **resident** band of each crew size bring down off this herd per turn,
/// at this floor, carrying this kit?"* — the Assign Herders panel's question.
///
/// **It is not the raid sheet's question.** [`DenialRaidForecastQuery`] answers one detached party
/// and prices it at `combat_config.expedition_danger_multiplier` (1.5× lethality as shipped); a
/// resident band hunting its own range fights at the **base** tuning. The two answers differ by half
/// again in the fight term, so neither reply may borrow the other's rows.
#[derive(Debug, Clone, PartialEq)]
pub struct HuntCrewTakeQuery {
    pub faction_id: u32,
    /// The asking band's durable `BandId` — its **live** equipment wear prices the fight.
    pub band_id: u64,
    pub herd_id: String,
    /// An `equipment.json` roster id, **required** — the same rule the raid query follows.
    pub kit_id: String,
    /// The composed floor, as a fraction of the herd's `K`. **A term in the answer, not a filter**:
    /// the escapement room bounds what the party goes after *before* the retreat and the fight
    /// (`fauna::animals_affordable`), so a curve answered at one floor cannot be reused at another.
    pub floor: f32,
    /// **The largest crew this band could put on the herd** — the stepper's own cap, and exactly the
    /// length of the reply's `per_crew`. `0` asks for nothing and is answered with an empty curve.
    pub max_workers: u32,
    /// **Price the crew a NEED row would muster** (a hunt with `move_with_herd`): the curve is struck
    /// over the free gear plus the kit the lent donors hold, in the order the muster takes them
    /// (`hunt_by_need::MusterPricing`), and `max_workers` is the sheet's musterable pool. `false` is
    /// an ordinary hunt row, priced over the units no row claims.
    pub follow: bool,
    /// **Price the kit as if the band held it** - `max_workers` fresh units of every item the kit
    /// carries, no other row competing for them - instead of what the band holds now. The
    /// outfitting window's question: a band that has not yet been outfitted holds nothing, so the
    /// ordinary curve reads nothing for every herd.
    pub assume_kit_held: bool,
}

/// **The server → client answer frame**, written back on the command socket as its own
/// length-prefixed frame. A top-level envelope rather than a `CommandEnvelope` variant: the two
/// directions carry different vocabularies, and nothing but a query is ever answered.
#[derive(Debug, Clone, PartialEq)]
pub struct QueryReplyEnvelope {
    /// Echoes the [`CommandPayload::Query::request_id`] this answers.
    pub request_id: u64,
    pub reply: QueryReply,
}

/// What came back. [`QueryReply::Error`] carries a machine-readable snake_case token
/// ([`query_error`]); the client owns the prose.
#[derive(Debug, Clone, PartialEq)]
pub enum QueryReply {
    DenialRaidForecast(DenialRaidForecastReply),
    HuntCrewTake(HuntCrewTakeReply),
    Error(String),
    /// The slot list, newest first.
    ListSaves(Vec<SaveSlotInfo>),
    /// The rival control's bounds for a requested grid.
    FactionCapacity(FactionCapacityReply),
    /// The answer to a save, load or delete. Those are commands rather than queries; they ride this
    /// envelope because it is the socket's one way back, not because they are questions.
    SaveOp(SaveOpReply),
    /// The answer to a seat claim — a command too, riding here for the same reason.
    SeatClaim(SeatClaimReply),
    /// The work row's caravan forecast.
    WorkPartyForecast(WorkPartyForecastReply),
    /// The deposit compose sheet's crew curve.
    DepositCrewTake(DepositCrewTakeReply),
    ForageCrewTake(ForageCrewTakeReply),
    /// The staffing dry run's crew and the rows it would cost.
    StaffingPreview(StaffingPreviewReply),
    /// The answer to a `load_scenario` - a command, riding here like [`Self::SaveOp`].
    ScenarioOp(Box<ScenarioOpReply>),
    /// Whether a world is running and its epoch.
    WorldStatus(WorldStatusReply),
    /// The reach of a headquarters.
    CommandRange(Box<CommandRangeReply>),
}

/// **Whether this connection now drives that faction.**
///
/// A refusal carries a [`seat_error`] token and changes nothing: the connection keeps whatever seat
/// it already held (which for `ALREADY_SEATED` is the point of the refusal).
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct SeatClaimReply {
    pub ok: bool,
    /// Echoed, so a client can assert the answer is about the seat it asked for.
    pub faction_id: u32,
    /// A machine-readable snake_case token when `ok` is false ([`seat_error`]); the client owns the
    /// prose.
    pub error: String,
    /// **The secret this grant minted, and the token its STREAM socket must present** to be sent
    /// this seat's frames. [`NO_SEAT_TOKEN`] on a refusal.
    ///
    /// The stream socket writes it as its first eight bytes, little-endian, and frames for that seat
    /// go to the connections holding it — see `.claude/rules/core_sim/snapshot-socket.md`. A client
    /// therefore claims first and connects its stream second.
    ///
    /// ⛔ **It is a random `u64` and not the connection's id** (`core_sim::SeatToken`): a stream that
    /// presents it receives that seat's private world, so it must resist guessing, while a connection
    /// id is a sequential counter that appears in log lines. A client should treat it as a secret —
    /// hold it, present it, and keep it out of anything it prints.
    pub seat_token: u64,
}

/// **What a refused claim carries instead of a token.** The proto default, and therefore the one
/// value a client can safely read as *"you were given nothing"*.
pub const NO_SEAT_TOKEN: u64 = 0;

impl SeatClaimReply {
    /// The seat is this connection's.
    pub fn granted(faction_id: u32, seat_token: u64) -> Self {
        Self {
            ok: true,
            faction_id,
            error: String::new(),
            seat_token,
        }
    }

    /// It is not, and `error` is one of [`seat_error`]'s tokens.
    pub fn refused(faction_id: u32, error: &str) -> Self {
        Self {
            ok: false,
            faction_id,
            error: error.to_string(),
            seat_token: NO_SEAT_TOKEN,
        }
    }
}

/// One row of the save-slot list. Every field comes out of the save's header.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct SaveSlotInfo {
    pub slot: String,
    pub turn: u64,
    pub campaign_title: String,
    pub map_preset_id: String,
    pub width: u32,
    pub height: u32,
    pub world_seed: u64,
    pub start_profile_id: String,
    pub size_bytes: u64,
    /// Seconds since the Unix epoch; `0` when the filesystem would not say.
    pub modified_unix_seconds: u64,
}

/// Where a config's tuning came from.
///
/// `Builtin` and `File` are a **real difference**, not two spellings of one: *"no file was there, so
/// the compiled-in copy loaded"* and *"a file was there and hashed to N"* are different facts about a
/// world's tuning, and a drift row that collapsed them would report no change when the shipped file
/// appeared or vanished.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum ConfigDigestKind {
    /// The config was not recorded on that side at all.
    #[default]
    Absent,
    Builtin,
    File,
}

/// One config file whose tuning differs between the save and the loading process.
///
/// Per file rather than one "config changed" flag: a player can act on *"fauna_config.json moved"*
/// and cannot act on *"something moved"*.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ConfigDriftEntry {
    pub file_name: String,
    pub saved: ConfigDigestKind,
    pub live: ConfigDigestKind,
}

/// The answer to a `load_scenario`, `list_scenarios`, `read_scenario` or `write_scenario`.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct ScenarioOpReply {
    pub ok: bool,
    /// Echoes the path asked for.
    pub path: String,
    /// Empty when `ok`; otherwise one `<path in the file>: <reason>` line per refusal. On an export
    /// that was written: what the file's own pass 1 refused (the file is written regardless).
    pub refusals: Vec<String>,
    /// An export only: what the live world holds that the file cannot say, one line each.
    pub notes: Vec<String>,
    /// `list_scenarios` only: the scenario directory's `*.json` files, sorted, as paths the other
    /// verbs accept. Empty otherwise.
    pub files: Vec<String>,
    /// `read_scenario` only: the file's contents, verbatim. Empty otherwise.
    pub text: String,
    /// `list_scenarios` only: the scenario file's JSON Schema, as a JSON string. Empty otherwise.
    pub schema: String,
    /// `list_scenarios` only: one entry per scenario the menu offers, public (built-in) entries
    /// first in table order, then the dev entries in exactly the order of `files`. Empty otherwise.
    pub listings: Vec<ScenarioListing>,
}

/// One scenario as the Load Game menu lists it.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct ScenarioListing {
    /// The path `load_scenario` accepts: `public:<file>.json` for a built-in scenario, a file path
    /// for a dev one.
    pub path: String,
    /// The file's top-level `name`, or its file stem when it has none or does not parse.
    pub name: String,
    /// The file's top-level `note`; empty when it has none.
    pub note: String,
    /// True for a built-in scenario that ships in every build; false for a dev fixture or export.
    pub public: bool,
}

/// The answer to a world-status query.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct WorldStatusReply {
    pub world_active: bool,
    pub world_epoch: u32,
}

/// The answer to a save, load or delete.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct SaveOpReply {
    pub ok: bool,
    pub slot: String,
    /// A machine-readable snake_case token when `ok` is false ([`save_error`]); the client owns the
    /// prose.
    pub error: String,
    /// **Only ever populated on a successful load, and empty is the good case.** The world is
    /// restored exactly as saved; these are the config files whose tuning the turns from here will
    /// run under instead.
    pub config_drift: Vec<ConfigDriftEntry>,
}

/// **The refusal tokens a [`SaveOpReply::error`] can carry.** Named constants rather than literals
/// at the raising sites, so the client's match arms and the server's answers cannot drift apart —
/// the same arrangement [`query_error`] uses.
pub mod save_error {
    /// No world has been generated yet, so there is nothing to save.
    pub const NO_ACTIVE_WORLD: &str = "no_active_world";
    /// The slot name is empty, too long, or carries a character that must never reach a filename.
    pub const INVALID_SLOT: &str = "invalid_slot";
    /// An explicit save named the autosave slot, which only the autosave hook may write.
    pub const RESERVED_SLOT: &str = "reserved_slot";
    /// No save exists under that slot name.
    pub const NO_SUCH_SLOT: &str = "no_such_slot";
    /// The file could not be read or written.
    pub const IO_FAILED: &str = "io_failed";
    /// The bytes on disk are not a save this build can read — wrong magic, wrong format version, or
    /// a payload that would not decode.
    pub const UNREADABLE: &str = "unreadable";
}

/// **The refusal tokens a [`SeatClaimReply::error`] can carry.** Named constants for the same
/// reason [`save_error`] and [`query_error`] are: the client's match arms and the server's answers
/// cannot drift apart.
pub mod seat_error {
    /// The requested faction id is in no seat of this world's roster — including on an idle server,
    /// whose roster is whatever `FactionRegistry` was seeded with before a world exists.
    pub const UNKNOWN_SEAT: &str = "unknown_seat";
    /// Another live connection already holds that seat. First claim wins; this is not a takeover
    /// mechanism, and there is no credential that would make one safe.
    pub const SEAT_OCCUPIED: &str = "seat_occupied";
    /// This connection already holds a seat. One seat per connection, so a second claim — even for
    /// the seat it already holds — is refused rather than silently moving it.
    pub const ALREADY_SEATED: &str = "already_seated";
}

/// **The refusal tokens a [`QueryReply::Error`] can carry.** Named constants rather than literals at
/// the raising sites, so the client's match arms and the server's answers cannot drift apart.
pub mod query_error {
    /// The server is idle — no world has been generated yet, so there is nothing to forecast.
    pub const NO_ACTIVE_WORLD: &str = "no_active_world";
    /// No live herd carries the queried id.
    pub const UNKNOWN_HERD: &str = "unknown_herd";
    /// A work-party question named a tile carrying no forage patch.
    pub const UNKNOWN_PATCH: &str = "unknown_patch";
    /// A deposit question — the deposit crew-take curve or a work-party forecast on an `Extract`
    /// source — naming ground that holds none of the material (or a tile off the map).
    pub const UNKNOWN_DEPOSIT: &str = "unknown_deposit";
    /// No band of the queried faction carries the queried `BandId`.
    pub const UNKNOWN_BAND: &str = "unknown_band";
    /// A command-range question naming no unit of the faction's own.
    pub const UNKNOWN_UNIT: &str = "unknown_unit";
    /// The named unit has no headquarters.
    pub const NO_HEADQUARTERS: &str = "no_headquarters";
    /// The named leader is not one of the faction's.
    pub const UNKNOWN_LEADER: &str = "unknown_leader";
    /// The queried `kit_id` names no `equipment.json` roster entry.
    pub const UNKNOWN_KIT: &str = "unknown_kit";
    /// The kit exists but its `jobs` list does not cover hunting.
    pub const KIT_WRONG_JOB: &str = "kit_wrong_job";
    /// A composed or preset floor outside `0..=1`. Rejected, never clamped — the same rule the
    /// launch commands follow.
    pub const INVALID_FLOOR: &str = "invalid_floor";
    /// A party of zero. There is no raid to project, so there is no answer to give.
    pub const INVALID_PARTY: &str = "invalid_party";
    /// A crew-take query asking about more workers than any band could field. The reply is one row
    /// per crew, so the ask is linear in that number and an unbounded one is a wedged command thread
    /// rather than a large answer. Refused, never clamped — the same rule an out-of-range floor
    /// follows, for the same reason: a clamp answers a question nobody asked.
    pub const INVALID_CREW: &str = "invalid_crew";
    /// **A routing bug, not a user error.** The ask reached a module that does not answer it —
    /// today only `QueryPayload::ListSaves`, which is answered from disk by the server rather than
    /// from a world. It exists so a mis-routed query says so instead of returning a plausible empty
    /// answer.
    pub const WRONG_ANSWERER: &str = "wrong_answerer";
    /// **The question named a faction this connection does not sit at.** Three of the questions are
    /// answered out of one faction's private state — a named band's live equipment wear, its idle
    /// workers, its take curve — so the seat gate that decides a *command*'s faction decides a
    /// question's too, and a mismatch is refused rather than answered.
    ///
    /// Also what an **unseated** connection is told when it asks one of the three: holding no seat
    /// is holding nobody's private state.
    pub const NOT_YOUR_SEAT: &str = "not_your_seat";
    /// A staffing preview's `priority` is not `high`, `normal` or `low` (rejected, never read as the
    /// default - the `work_priority` command's rule).
    pub const INVALID_PRIORITY: &str = "invalid_priority";
    /// A staffing preview of a dig on ground that never renews, with no Max: the sim sizes such a
    /// crew from the player's count, so `assign_labor` refuses the same row.
    pub const NEVER_RENEWING_DIG_WITHOUT_A_COUNT: &str = "never_renewing_dig_without_a_count";
    /// A staffing preview of a crew on a material the band's leader keeps on hand: the dig is the
    /// order's, so `assign_labor` refuses the same row.
    pub const MATERIAL_IS_KEPT_ON_HAND: &str = "material_is_kept_on_hand";
    /// A new row on a take source another band of the asking band's people already works.
    pub const WORKED_BY_ANOTHER_BAND: &str = "worked_by_another_band";
}

/// **How a receiver answers a pending dealing** (`answer_dealing`): accept, refuse, or counter.
#[derive(Debug, Clone, PartialEq)]
pub enum DealingReply {
    /// Take the cargo and pay `returned` back from the receiving band (empty allowed). On a proposal
    /// or a counter the terms are already written and `returned` must be empty.
    Accept {
        returned: Vec<TradeCargoItem>,
    },
    Refuse,
    /// Answer a proposal or a counter with different legs, stated from the ORIGINAL SENDER's point of
    /// view: `give` is what it would send, `ask` what it gets back.
    Counter {
        give: Vec<TradeCargoItem>,
        ask: Vec<TradeCargoItem>,
    },
    /// **Answer a treaty proposal with different terms** — the full terms asked for, replacing the
    /// proposal's. Posts a treaty proposal back.
    CounterTerms {
        terms: TreatyTermsRequest,
    },
    /// **Answer a demand or a stay offer with a pay-to-stay offer**: stay `turns` turns for `pay`.
    CounterStay {
        turns: u32,
        pay: Vec<TradeCargoItem>,
    },
}

/// **A source a demand or a stay offer names** (`docs/plan_warn_off.md` §1): a tile or a herd.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum DealingSource {
    Tile { x: u32, y: u32 },
    Herd { id: String },
}

impl DealingSource {
    fn to_proto(&self) -> pb::DealingSourceMsg {
        match self {
            DealingSource::Tile { x, y } => pb::DealingSourceMsg {
                herd_id: None,
                x: *x,
                y: *y,
            },
            DealingSource::Herd { id } => pb::DealingSourceMsg {
                herd_id: Some(id.clone()),
                x: 0,
                y: 0,
            },
        }
    }

    fn from_proto(source: Option<pb::DealingSourceMsg>) -> Self {
        let source = source.unwrap_or_default();
        match source.herd_id {
            Some(id) => DealingSource::Herd { id },
            None => DealingSource::Tile {
                x: source.x,
                y: source.y,
            },
        }
    }
}

/// **One standing exchange as a command names it**: a shipment carrying `give` is paid `ask`.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct BundleRequest {
    pub give: Vec<TradeCargoItem>,
    pub ask: Vec<TradeCargoItem>,
}

/// **The terms a treaty proposal names** (`propose_treaty`, `send_envoy`, a treaty counter): the
/// full set asked for — a proposal replaces whatever stood.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct TreatyTermsRequest {
    pub road_rights: bool,
    pub hospitality: bool,
    pub bundles: Vec<BundleRequest>,
}

fn terms_to_proto(terms: &TreatyTermsRequest) -> pb::TreatyTermsMsg {
    pb::TreatyTermsMsg {
        road_rights: terms.road_rights,
        hospitality: terms.hospitality,
        bundles: terms
            .bundles
            .iter()
            .map(|bundle| pb::TreatyBundleMsg {
                give: cargo_to_proto(&bundle.give),
                ask: cargo_to_proto(&bundle.ask),
            })
            .collect(),
    }
}

fn terms_from_proto(terms: Option<pb::TreatyTermsMsg>) -> TreatyTermsRequest {
    let Some(terms) = terms else {
        return TreatyTermsRequest::default();
    };
    TreatyTermsRequest {
        road_rights: terms.road_rights,
        hospitality: terms.hospitality,
        bundles: terms
            .bundles
            .into_iter()
            .map(|bundle| BundleRequest {
                give: cargo_from_proto(bundle.give),
                ask: cargo_from_proto(bundle.ask),
            })
            .collect(),
    }
}

/// **What a scouting party does with its pack when it sights a stranger** (`send_expedition`'s
/// `strangers`). `Keep` — the default — carries it home.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub enum StrangersKind {
    #[default]
    Keep,
    Give,
    Offer,
}

fn cargo_to_proto(items: &[TradeCargoItem]) -> Vec<pb::TradeCargoItem> {
    items
        .iter()
        .map(|item| pb::TradeCargoItem {
            id: item.id.clone(),
            is_material: item.is_material,
            amount: item.amount,
        })
        .collect()
}

fn cargo_from_proto(items: Vec<pb::TradeCargoItem>) -> Vec<TradeCargoItem> {
    items
        .into_iter()
        .map(|item| TradeCargoItem {
            id: item.id,
            is_material: item.is_material,
            amount: item.amount,
        })
        .collect()
}

/// **The FOOD commodity key a shipment's food line names** — the same string `core_sim`'s
/// `components::FOOD` is, restated here because `sim_runtime` deliberately does not depend on the
/// sim.
///
/// **The duplication is safe because the server does not trust it.** A non-material cargo line whose
/// `id` is not the larder's key is a command **failure** with a reason, so if the two ever drift the
/// shipment is refused rather than quietly loaded with the wrong good.
pub const FOOD_CARGO_KEY: &str = "provisions";

/// **The FODDER commodity key a shipment's hay line names** — a restatement of `core_sim`'s
/// `components::FODDER`, here for exactly the reason [`FOOD_CARGO_KEY`] is: `sim_runtime`
/// deliberately does not depend on the sim.
///
/// **Hay is a THIRD ACCOUNT, not a flavour of food.** The two stores never convert — a herd must
/// never be able to eat its keepers' bread — so a shipment carries them as separate lines, drawn
/// from separate keys of the same band store and credited to separate keys of the destination's.
///
/// **The duplication is safe for the same reason.** The server matches the cargo line's `id`
/// against its own keys rather than assuming this one, so a drift refuses the shipment instead of
/// quietly loading the wrong good.
pub const FODDER_CARGO_KEY: &str = "fodder";

/// **One line of a shipment** — a quantity of one thing, out of the sending band's own store
/// (`docs/plan_contact_and_logistics.md` §Q5).
///
/// **`is_material` disambiguates two namespaces that share a string key space.** `id` is either a
/// FOOD commodity key (the larder's `provisions`) or a `materials.json` material id, and the two
/// tables are authored independently — nothing stops a material one day being called `provisions`.
/// A flag rather than two repeated fields keeps the order the player named the lines in, and makes a
/// third account (fodder) a value rather than a schema change.
#[derive(Debug, Clone, PartialEq)]
pub struct TradeCargoItem {
    pub id: String,
    pub is_material: bool,
    pub amount: f32,
}

/// **One material a projection lands, and how much of it** — the runtime twin of the snapshot's
/// `MaterialPayoff`, and the shape every material readout in this arc uses.
///
/// It carries **no quality reading**: a rating is a characteristic vector on the batch the take
/// really creates, and a launch-sheet row asks the flat question *"how much of what"*. **Never
/// summed** into one figure — that is the retired trade-goods axis under a new name.
#[derive(Debug, Clone, PartialEq)]
pub struct MaterialPayoff {
    /// The `materials.json` id — `hide`, `bone`, `fibre`. Resolved client-side for display.
    pub material_id: String,
    /// Units of that material the trip lands.
    pub amount: f32,
}

/// One answered denial-raid forecast. The row echoes the `party_workers` it was answered for.
#[derive(Debug, Clone, PartialEq)]
pub struct DenialRow {
    pub party_workers: u32,
    pub turns_to_collapse: u32,
    pub turns_to_collapse_low: u32,
    pub turns_to_collapse_high: u32,
    pub outcome: String,
    pub animals_killed: u32,
    pub delivered_food: f32,
    pub wasted_food: f32,
    /// **What the raid lands, per material** — the same haul `delivered_food` converts, and on an
    /// inedible quarry the whole of it. **Empty is "no row", never zero**, and it is never summed.
    pub delivered_material: Vec<MaterialPayoff>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct DenialRaidForecastReply {
    pub at_composed: DenialRow,
    /// **The party the sheet opens on** — the smallest party that actually drives this herd past
    /// recovery, found by walking `1..=max_party_workers` and stopping at the first success. Seed
    /// the stepper here: below the requirement a denial raid accomplishes literally nothing however
    /// long it runs, so without it the control is a guessing game.
    ///
    /// **`0` means "NO PARTY YOU CAN FIELD drives this herd down", never "send nobody".** That
    /// meaning changed with the query, and it changed for the better: the retired
    /// `HerdTelemetryState.denialPartyNeeded` searched a *sampled* axis with no notion of who was
    /// asking, so it could name a party the band had no hope of raising and present that as the
    /// answer. This searches to the band's own last worker, so `0` is a fact the player can act on —
    /// *raise more people, or pick another quarry*. Render the answered row's `outcome` beside it,
    /// never a blank, and never a stepper seeded at `0`.
    pub party_needed: u32,
}

/// **One crew size's answer on the hunt take curve.**
///
/// `animals_*` is **animals a turn, as an EXPECTED RATE and deliberately not a whole number** —
/// `fauna::HuntFight::expected_brought_down` for this crew, at the queried floor, against this
/// herd's current wound ledger. `0.75` is a real and common answer, and it means *three animals
/// every four turns*.
///
/// # It is a rate because the quantised count is a lie on most of the stepper
///
/// The sim's take is floored to whole animals and the unfinished damage is **banked** on the quarry
/// (`combat::DamageLedger`), so a crew below one body a turn genuinely takes `0` on most turns and
/// `1` on the rest. Publishing that floored count made a Wild Aurochs read `0` for every crew from
/// **1 to 11** — a plateau no equipment level moves, because the quarry's `durability 150` is capped
/// against the `0.8` animals its `engage_rate` lets a crew corner. The panel printed *"≈0
/// animals/turn"* beside a work row quoting `0.84` food from the very same take.
///
/// # It is NOT `SourceYield::realized`, and the two are not interchangeable
///
/// This is the **instantaneous** rate at the herd's current stock. `realized` is a *forward average*
/// over `hunt.forecast_horizon_turns` turns of regrow → take, so it prices a herd that moves under
/// the crew and it sums the quantised kills — which leaves up to one unfinished body uncounted at
/// the horizon. `realized` therefore sits at or slightly below this curve, and the gap widens with
/// drawdown. Show one or the other; never present them as one figure.
///
/// # It is NOT a per-hunter rate, and must never be multiplied by a crew size
///
/// That is the mistake this row exists to make impossible, and the arithmetic does not survive it.
/// The take is `min(w × fight_rate, staircase(w))`, where the engagement staircase is
/// `max(floor(w × engage_rate), 1) × stay_fraction` — flat across whole runs of crew sizes and
/// stepping at integer boundaries. On the shipped Wild Boar (`engage_rate 0.33`) crews of 1 through
/// 6 all bring down `0.75` animals/turn, so a per-hunter reading spans **6×** across the stepper's
/// first six positions; on Wild Aurochs the *binding term itself* flips from the fight to the
/// engagement between crews 8 and 11 and back at 12. Look the row up; do not scale one.
///
/// # What is already folded in, so no consumer re-applies it
///
/// - the **engagement** bound (`fauna::animals_engaged`) — including its `max(…, 1)` floor, which
///   is why a crew of one is never zero for want of reach;
/// - the **escapement room** at the queried floor, clamped where the sim clamps it (before the
///   retreat, `fauna::animals_affordable`) rather than as an outer `min`;
/// - the **retreat** (`HuntingParty::stayers`), with this kit's `dispersion`;
/// - the **fight** — damage over durability through `combat::resolve_fight`, at the band's live
///   attack tier against the quarry's `defense`/`durability`, including the multi-turn wound ledger
///   the herd is standing there with.
///
/// # What is not, because it is the caller's own and stays a linear `min`
///
/// The crew's **carry** throughput (`workers × per-worker yield`) and the whole-animal room
/// `floor(ceiling / body_mass)`. The sim's own take is `min(affordable, carryable, brought_down)` —
/// the room spent **before** the take (`fauna::animals_affordable`, on the engagement or, for a pen,
/// on the collection) and the pack seated inside `fauna::quantise_animal_take` — so a client that
/// `min`s this row against those two lands on the **sustained** number the turn pays — still as a
/// rate. Rounding it for display is a presentation
/// choice; rounding it to `0` and calling that the answer is the defect above.
#[derive(Debug, Clone, PartialEq)]
pub struct HuntCrewTakeRow {
    /// Echoed so the row is self-describing — a client asserts the answer is for the crew it asked
    /// about rather than trusting its position in the list. Rows ascend from `1`.
    pub workers: u32,
    /// **The band, and it is per row** rather than once on the curve, because the spread is
    /// `O(√w)` and *shrinks per hunter* as the crew grows: both stochastic stages are binomials
    /// (`combat::attacks_landed_at`, `fauna::animals_that_stay`) whose standard deviation is
    /// `√(n·p·q)`. A single per-hunter band multiplied by a crew would overstate the spread by
    /// exactly `√w`, so it cannot be reconstructed from one figure.
    ///
    /// `likely` is the **expectation** over the seed, never a re-draw. Where no stage is stochastic
    /// — a species at `wariness 0`, with no spread on the fight — all three are
    /// **bit-identical**, because both binomials answer their degenerate identity whatever quantile
    /// is asked for.
    pub animals_low: f32,
    pub animals_likely: f32,
    pub animals_high: f32,
    /// **The hands this crew spends keeping the herd**, fractional — the split every quantile on
    /// this row is struck on. `0` on a herd that owes no keeping.
    pub keep_hands: f32,
    /// **The same crew's likely take once the rung in flight is finished** — or the next rung up
    /// where nothing is in flight — in animals a turn, **its keeping netted** at that rung's bill.
    /// `0` where the herd has no rung left to climb or its species cannot climb it. The compose
    /// sheet's *once tamed / once corralled* figure; the forage twin is
    /// [`ForageCrewTakeRow::next_rung_take`].
    pub next_rung_animals_likely: f32,
    /// **The hands this crew would spend keeping the finished rung**, fractional.
    pub next_rung_keep_hands: f32,
    /// **What this crew's take LANDS at home, in animals a turn** - the work-party caravan's rate
    /// (`work_party::forecast_hunt_caravan`, the function the turn, the seed and
    /// [`WorkPartyForecastReply::rate_home`] answer through) over the herd's food per animal. Past
    /// `band_work_range` the party walks out, porters ferry packs and the walk rots flesh, so this
    /// is a fraction of [`Self::animals_likely`], which is the take AT THE SOURCE. Inside the apron
    /// (no party) it is `animals_likely` exactly, and so it is on a `follow` ask, which prices a camp kill and is never asked past the apron.
    pub home_animals_likely: f32,
    /// **The 1-based turn this crew's first pack lands**, from the same forecast; `0` inside the
    /// apron (nothing walks) or when no pack lands within the forecast horizon.
    pub home_first_load_turn: u32,
    /// **[`Self::home_animals_likely`] x the share the home band can eat before it spoils** - what a
    /// seat that values the herd reads; `home_animals_likely` is the display figure (the walk's rot
    /// alone).
    pub home_eaten_animals_likely: f32,
}

/// **The hunt take curve** — what each crew size actually brings down, so a pre-commit panel can
/// move its stepper without re-deriving the take.
///
/// It exists because the take is **not linear in crew size** and no scalar can be published that
/// makes it so; see [`HuntCrewTakeRow`] for the shape and the two shipped species that show it.
#[derive(Debug, Clone, PartialEq)]
pub struct HuntCrewTakeReply {
    /// **One row per crew size**, ascending, `1..=HuntCrewTakeQuery::max_workers`. Empty when
    /// `max_workers` is `0`. Index `i` is the crew of `i + 1`, and each row echoes its own
    /// `workers` so a client never has to trust that.
    pub per_crew: Vec<HuntCrewTakeRow>,
    /// **WHY THE CURVE STOPPED RISING** — how many of `max_workers` carry something that can hurt
    /// **this** quarry, in whole hands.
    ///
    /// A plateau has two quite different causes and [`Self::per_crew`] cannot tell them apart: the
    /// **herd** ran out of room, or the **band** ran out of weapons. On a band short of spears the
    /// curve rises once per armed hunter and then goes flat, so `armed_crew` equalling the rows'
    /// own plateau is what turns *"more would be idle"* into *"the rest have no spears"*.
    ///
    /// `0` when nothing the party holds can hurt the quarry — a trapping party against a 120 kg
    /// aurochs falls back to the bare hand's `attack 1`. `max_workers` when everybody is armed, and
    /// at a **pen**, which has no attack-vs-defense gate for a weapon to clear.
    pub armed_crew: u32,
    /// **WHICH ITEM IS THE WEAPON** — the id of the item in the resolved kit supplying the attack
    /// (`"spears"` for `big_game`, `"traps"` for `trapping`), **empty** when no item in it supplies
    /// one.
    ///
    /// Published because a client may not derive it: the kit roster says what a kit *carries*,
    /// never what each item is *for*. It names the weapon the kit holds rather than one that works
    /// here — against an aurochs the trapping kit reads `"traps"` beside an `armed_crew` of `0`.
    pub weapon_item_id: String,
}

#[derive(Debug, Clone, PartialEq)]
pub struct EspionageGeneratorUpdate {
    pub template_id: String,
    pub enabled: Option<bool>,
    pub per_faction: Option<u8>,
}

/// What a `cancel_order` clears on the band. The Band panel splits the old single "cancel"
/// button into per-section clears, so the verb has to name its target rather than always wiping
/// everything.
///
/// [`CancelScope::All`] is the default (an absent wire/text token decodes to it) and keeps the
/// historical behaviour. `Work` and `Roles` deliberately leave travel alone: moving is not
/// working, so unassigning a band's sources must not also strand it mid-journey.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum CancelScope {
    /// Worked sources + standing roles, and stop any in-progress travel.
    #[default]
    All,
    /// Worked food sources only (Forage/Hunt). Roles and travel untouched.
    Work,
    /// Standing roles only (Scout/Warrior). Sources and travel untouched.
    Roles,
    /// The pending move only (`BandTravel`). Worked sources and roles untouched.
    Travel,
}

impl CancelScope {
    /// Wire/text token for this scope.
    pub fn as_str(self) -> &'static str {
        match self {
            CancelScope::All => "all",
            CancelScope::Work => "work",
            CancelScope::Roles => "roles",
            CancelScope::Travel => "travel",
        }
    }

    /// Parse a scope token (case-insensitive). `None` for anything unrecognised, so callers choose
    /// whether to fail closed (the text parser) or fall back to [`CancelScope::All`] (the wire).
    pub fn parse(token: &str) -> Option<Self> {
        match token.trim().to_ascii_lowercase().as_str() {
            "all" => Some(CancelScope::All),
            "work" => Some(CancelScope::Work),
            "roles" => Some(CancelScope::Roles),
            "travel" => Some(CancelScope::Travel),
            _ => None,
        }
    }
}

/// Directive for faction orders.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OrdersDirective {
    Ready,
}

/// Configuration kinds supported by reload commands.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ReloadConfigKind {
    Simulation,
    TurnPipeline,
    SnapshotOverlays,
    CrisisArchetypes,
    CrisisModifiers,
    CrisisTelemetry,
}

/// Which boot config a staged tuning override applies to.
///
/// Deliberately **not** [`ReloadConfigKind`]: that names the configs the running world can
/// hot-reload, this names the ones the client's tuning manifest can stage for the next `new_game`.
/// The two sets barely overlap and answer different questions, so folding them together would make
/// half of each list nonsense.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ConfigOverrideKind {
    Simulation,
    Labor,
    Demographics,
    Expedition,
    Combat,
    /// The materials table (`materials.json`). Retuning `characteristic_bands` re-partitions every
    /// batch on the map, which is why it is worth staging rather than editing under a running world.
    Materials,
    /// The recipe book (`recipes.json`) — the costs, the `work` values and the grade seams.
    Recipes,
    /// The wellbeing spine (`wellbeing_config.json`) — staged for the independence threshold, the
    /// one lever a playtest moves on a cut-off band's break-away (#284).
    Wellbeing,
    /// The fauna table (`fauna_config.json`) — staged for the `drives` roaming-skill levers
    /// (`hunt.drive_engage_gain`, `hunt.drive_full_head_count`, #799).
    Fauna,
    /// The mobility score (`mobility_config.json`, #800) - staged for its EMA `smoothing`, the two
    /// input `weights` and the `hexes_per_turn` reference.
    Mobility,
    /// The leadership levers (`leadership_config.json`, #859) - staged for the practice threshold
    /// and the four practice quanta (a finished directed-work build, a split, a herd-following hex, a
    /// settlement stage reached).
    Leadership,
    /// The turn pipeline (`turn_pipeline_config.json`) - staged for the population block's
    /// `attrition_morale_tolerance` and `fresh_water_morale_bonus`.
    TurnPipeline,
    /// The supply network (`supply_network_config.json`) - staged for the free link reach of a
    /// people that knows messengers.
    SupplyNetwork,
    /// The connection primitive (`connections_config.json`) - staged for the messengers relay depth
    /// and tie decay.
    Connections,
    /// The intensification ladder (`intensification_ladder.json`) - staged for the messengers
    /// lesson's pace and price.
    IntensificationLadder,
    /// The settlement stage ladder (`settlement_stage_config.json`) - the camp, village, town and
    /// city thresholds; a scenario's `config` section lowers them for a playtest.
    SettlementStage,
    /// Control (`control_config.json`) - the five term weights and the presence, heritage,
    /// influence and force levers of how firmly a people holds each hex.
    Control,
    /// Early diplomacy (`diplomacy_config.json`) - staged for a people's word levers (#1062).
    Diplomacy,
    /// The logistics pass (`logistics_config.json`) - look-ahead, safety buffers and goal defaults.
    Logistics,
    /// Army leaders, headquarters and command range (`command_config.json`, #956).
    Command,
}

impl ConfigOverrideKind {
    /// Every kind, in manifest order. Iterating this is what lets a reader (the manifest drift
    /// test, the help text) stay exhaustive without a second hand-maintained list.
    pub const ALL: &'static [ConfigOverrideKind] = &[
        ConfigOverrideKind::Simulation,
        ConfigOverrideKind::Labor,
        ConfigOverrideKind::Demographics,
        ConfigOverrideKind::Expedition,
        ConfigOverrideKind::Combat,
        ConfigOverrideKind::Materials,
        ConfigOverrideKind::Recipes,
        ConfigOverrideKind::Wellbeing,
        ConfigOverrideKind::Fauna,
        ConfigOverrideKind::Mobility,
        ConfigOverrideKind::Leadership,
        ConfigOverrideKind::TurnPipeline,
        ConfigOverrideKind::SupplyNetwork,
        ConfigOverrideKind::Connections,
        ConfigOverrideKind::IntensificationLadder,
        ConfigOverrideKind::SettlementStage,
        ConfigOverrideKind::Control,
        ConfigOverrideKind::Diplomacy,
        ConfigOverrideKind::Logistics,
        ConfigOverrideKind::Command,
    ];

    /// The wire spelling, shared with the client's `tuning_manifest.json` `kind` field.
    pub fn as_str(self) -> &'static str {
        match self {
            ConfigOverrideKind::Simulation => "simulation",
            ConfigOverrideKind::Labor => "labor",
            ConfigOverrideKind::Demographics => "demographics",
            ConfigOverrideKind::Expedition => "expedition",
            ConfigOverrideKind::Combat => "combat",
            ConfigOverrideKind::Materials => "materials",
            ConfigOverrideKind::Recipes => "recipes",
            ConfigOverrideKind::Wellbeing => "wellbeing",
            ConfigOverrideKind::Fauna => "fauna",
            ConfigOverrideKind::Mobility => "mobility",
            ConfigOverrideKind::Leadership => "leadership",
            ConfigOverrideKind::TurnPipeline => "turn_pipeline",
            ConfigOverrideKind::SupplyNetwork => "supply_network",
            ConfigOverrideKind::Connections => "connections",
            ConfigOverrideKind::IntensificationLadder => "intensification_ladder",
            ConfigOverrideKind::SettlementStage => "settlement_stage",
            ConfigOverrideKind::Control => "control",
            ConfigOverrideKind::Diplomacy => "diplomacy",
            ConfigOverrideKind::Logistics => "logistics",
            ConfigOverrideKind::Command => "command",
        }
    }

    /// Parse a wire spelling. `None` for anything else — an unknown kind is rejected, never
    /// defaulted, because guessing which config a designer meant to retune is the wrong answer.
    pub fn from_wire_str(value: &str) -> Option<Self> {
        Self::ALL
            .iter()
            .copied()
            .find(|kind| kind.as_str() == value)
    }
}

/// Counter-intelligence security posture controls.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SecurityPolicyKind {
    Lenient,
    Standard,
    Hardened,
    Crisis,
}

/// **The largest length-prefixed frame the command socket will carry, in EITHER direction.**
///
/// Both ends read a 4-byte little-endian length and then that many bytes: the server's
/// `handle_proto_client` reading a [`CommandEnvelope`], and the client reading a
/// [`QueryReplyEnvelope`] back. A frame past this bound is refused, and on the read path that costs
/// the whole connection — a reader cannot resynchronise mid-stream, because it has no way to tell a
/// length prefix from payload once it is lost.
///
/// # It lives here because it is a property of the PROTOCOL, not of either end
///
/// It used to be a private `const` in the server binary, so the client's bridge restated it. Two
/// independent copies of a bound that both ends must agree on is a defect with a long fuse: nothing
/// fails while frames stay small, and the day one grows past the smaller copy the sender writes a
/// frame the receiver refuses — and drops the connection over it. One definition, beside the
/// envelopes it bounds, is what makes disagreement unrepresentable.
///
/// **It became bidirectional when the socket did.** It was written for a one-way command channel;
/// the query channel added a reply direction on the same stream, and the writer checks an encoded
/// reply against this same bound before framing it — because a reply the far end would refuse as
/// oversized must not go on the wire at all. There it costs one unanswered query instead of the
/// connection.
pub const MAX_PROTO_FRAME: usize = 64 * 1024;

/// Error returned when encoding a command envelope fails.
#[derive(Debug, Error)]
pub enum CommandEncodeError {
    #[error("encode failed: {0}")]
    Encode(#[from] prost::EncodeError),
}

/// Error returned when decoding a command envelope fails.
///
/// The protobuf schema reserves `*_UNSPECIFIED` enum values (encoded as `0`).
/// Decoding such a value yields [`CommandDecodeError::InvalidEnum`] so callers
/// can reject malformed or legacy payloads early.
#[derive(Debug, Error)]
pub enum CommandDecodeError {
    #[error("decode failed: {0}")]
    Decode(#[from] prost::DecodeError),
    #[error("command envelope missing payload")]
    MissingPayload,
    #[error("invalid enum value {value} for {field}")]
    InvalidEnum { field: &'static str, value: i32 },
}

impl CommandEnvelope {
    /// Encode the envelope into a protobuf binary frame.
    pub fn encode_to_vec(&self) -> Result<Vec<u8>, CommandEncodeError> {
        let proto = self.to_proto();
        let mut buffer = Vec::with_capacity(proto.encoded_len());
        proto.encode(&mut buffer)?;
        Ok(buffer)
    }

    /// Decode an envelope from a protobuf binary frame.
    pub fn decode(bytes: &[u8]) -> Result<Self, CommandDecodeError> {
        let proto = pb::CommandEnvelope::decode(bytes)?;
        Self::try_from_proto(proto)
    }

    /// Convert the high-level envelope into its protobuf representation.
    pub fn to_proto(&self) -> pb::CommandEnvelope {
        let command = Some(match &self.payload {
            CommandPayload::Turn { steps } => {
                pb::command_envelope::Command::Turn(pb::TurnCommand { steps: *steps })
            }
            CommandPayload::ResetMap { width, height } => {
                pb::command_envelope::Command::ResetMap(pb::ResetMapCommand {
                    width: *width,
                    height: *height,
                })
            }
            CommandPayload::Orders {
                faction_id,
                directive,
            } => pb::command_envelope::Command::Orders(pb::OrdersCommand {
                faction_id: *faction_id,
                directive: orders_directive_to_proto(*directive) as i32,
            }),
            CommandPayload::Rollback { tick } => {
                pb::command_envelope::Command::Rollback(pb::RollbackCommand { tick: *tick })
            }
            CommandPayload::UpdateEspionageGenerators { updates } => {
                pb::command_envelope::Command::UpdateEspionageGenerators(
                    pb::UpdateEspionageGeneratorsCommand {
                        updates: updates
                            .iter()
                            .map(|update| pb::EspionageGeneratorUpdate {
                                template_id: update.template_id.clone(),
                                enabled: update.enabled,
                                per_faction: update.per_faction.map(|value| value as u32),
                            })
                            .collect(),
                    },
                )
            }
            CommandPayload::QueueEspionageMission {
                mission_id,
                owner_faction,
                target_owner_faction,
                discovery_id,
                agent_handle,
                target_tier,
                scheduled_tick,
            } => pb::command_envelope::Command::QueueEspionageMission(
                pb::QueueEspionageMissionCommand {
                    mission_id: mission_id.clone(),
                    owner_faction: *owner_faction,
                    target_owner_faction: *target_owner_faction,
                    discovery_id: *discovery_id,
                    agent_handle: *agent_handle,
                    target_tier: target_tier.map(|value| value as u32),
                    scheduled_tick: *scheduled_tick,
                },
            ),
            CommandPayload::UpdateEspionageQueueDefaults {
                scheduled_tick_offset,
                target_tier,
            } => pb::command_envelope::Command::UpdateEspionageQueueDefaults(
                pb::UpdateEspionageQueueDefaultsCommand {
                    scheduled_tick_offset: *scheduled_tick_offset,
                    target_tier: target_tier.map(|value| value as u32),
                },
            ),
            CommandPayload::UpdateCounterIntelPolicy { faction, policy } => {
                pb::command_envelope::Command::UpdateCounterIntelPolicy(
                    pb::UpdateCounterIntelPolicyCommand {
                        faction: *faction,
                        policy: security_policy_kind_to_proto(*policy) as i32,
                    },
                )
            }
            CommandPayload::SetHospitality {
                faction,
                open,
                other_faction,
            } => pb::command_envelope::Command::SetHospitality(pb::SetHospitalityCommand {
                faction: *faction,
                open: *open,
                other_faction: *other_faction,
            }),
            CommandPayload::SetAcceptOwnGifts { faction, accept } => {
                pb::command_envelope::Command::SetAcceptOwnGifts(pb::SetAcceptOwnGiftsCommand {
                    faction: *faction,
                    accept: *accept,
                })
            }
            CommandPayload::AnswerDealing {
                faction,
                dealing_id,
                reply,
            } => {
                let (answer, returned, give, ask, counter_terms, stay) = match reply {
                    DealingReply::Accept { returned } => (
                        pb::DealingAnswerKind::Accept,
                        cargo_to_proto(returned),
                        Vec::new(),
                        Vec::new(),
                        None,
                        None,
                    ),
                    DealingReply::Refuse => (
                        pb::DealingAnswerKind::Refuse,
                        Vec::new(),
                        Vec::new(),
                        Vec::new(),
                        None,
                        None,
                    ),
                    DealingReply::Counter { give, ask } => (
                        pb::DealingAnswerKind::Counter,
                        Vec::new(),
                        cargo_to_proto(give),
                        cargo_to_proto(ask),
                        None,
                        None,
                    ),
                    DealingReply::CounterTerms { terms } => (
                        pb::DealingAnswerKind::Counter,
                        Vec::new(),
                        Vec::new(),
                        Vec::new(),
                        Some(terms_to_proto(terms)),
                        None,
                    ),
                    DealingReply::CounterStay { turns, pay } => (
                        pb::DealingAnswerKind::Counter,
                        Vec::new(),
                        Vec::new(),
                        Vec::new(),
                        None,
                        Some((*turns, cargo_to_proto(pay))),
                    ),
                };
                let (counter_turns, pay) = match stay {
                    Some((turns, pay)) => (Some(turns), pay),
                    None => (None, Vec::new()),
                };
                pb::command_envelope::Command::AnswerDealing(pb::AnswerDealingCommand {
                    faction: *faction,
                    dealing_id: *dealing_id,
                    answer: answer as i32,
                    returned,
                    give,
                    ask,
                    counter_terms,
                    counter_turns,
                    pay,
                })
            }
            CommandPayload::ProposeTrade {
                faction_id,
                band_id,
                party_workers,
                destination_band_id,
                give,
                ask,
            } => pb::command_envelope::Command::ProposeTrade(pb::ProposeTradeCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                party_workers: *party_workers,
                destination_band_id: *destination_band_id,
                give: cargo_to_proto(give),
                ask: cargo_to_proto(ask),
            }),
            CommandPayload::ProposeTreaty {
                faction_id,
                band_id,
                destination_band_id,
                terms,
            } => pb::command_envelope::Command::ProposeTreaty(pb::ProposeTreatyCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                destination_band_id: *destination_band_id,
                terms: Some(terms_to_proto(terms)),
            }),
            CommandPayload::SendEnvoy {
                faction_id,
                band_id,
                party_workers,
                destination_band_id,
                terms,
            } => pb::command_envelope::Command::SendEnvoy(pb::SendEnvoyCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                party_workers: *party_workers,
                destination_band_id: *destination_band_id,
                terms: Some(terms_to_proto(terms)),
            }),
            CommandPayload::EndTreaty {
                faction,
                other_faction,
            } => pb::command_envelope::Command::EndTreaty(pb::EndTreatyCommand {
                faction: *faction,
                other_faction: *other_faction,
            }),
            CommandPayload::DemandLeave {
                faction_id,
                band_id,
                destination_band_id,
                source,
                envoy_workers,
            } => pb::command_envelope::Command::DemandLeave(pb::DemandLeaveCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                destination_band_id: *destination_band_id,
                source: Some(source.to_proto()),
                envoy_workers: *envoy_workers,
            }),
            CommandPayload::OfferStay {
                faction_id,
                band_id,
                destination_band_id,
                source,
                turns,
                pay,
                envoy_workers,
            } => pb::command_envelope::Command::OfferStay(pb::OfferStayCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                destination_band_id: *destination_band_id,
                source: Some(source.to_proto()),
                turns: *turns,
                pay: cargo_to_proto(pay),
                envoy_workers: *envoy_workers,
            }),
            CommandPayload::ProposePeace {
                faction_id,
                band_id,
                destination_band_id,
                envoy_workers,
                give,
            } => pb::command_envelope::Command::ProposePeace(pb::ProposePeaceCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                destination_band_id: *destination_band_id,
                envoy_workers: *envoy_workers,
                give: cargo_to_proto(give),
            }),
            CommandPayload::AdjustCounterIntelBudget {
                faction,
                reserve,
                delta,
            } => pb::command_envelope::Command::AdjustCounterIntelBudget(
                pb::AdjustCounterIntelBudgetCommand {
                    faction: *faction,
                    reserve: *reserve,
                    delta: *delta,
                },
            ),
            CommandPayload::ReloadConfig { kind, path } => {
                pb::command_envelope::Command::ReloadConfig(pb::ReloadConfigCommand {
                    kind: reload_config_kind_to_proto(*kind) as i32,
                    path: path.clone(),
                })
            }
            CommandPayload::SetCrisisAutoSeed { enabled } => {
                pb::command_envelope::Command::SetCrisisAutoSeed(pb::SetCrisisAutoSeedCommand {
                    enabled: *enabled,
                })
            }
            CommandPayload::SetFogEnabled { enabled } => {
                pb::command_envelope::Command::SetFog(pb::SetFogEnabledCommand {
                    enabled: *enabled,
                })
            }
            CommandPayload::Resync => pb::command_envelope::Command::Resync(pb::ResyncCommand {}),
            CommandPayload::SpawnCrisis {
                faction_id,
                archetype_id,
            } => pb::command_envelope::Command::SpawnCrisis(pb::SpawnCrisisCommand {
                faction: *faction_id,
                archetype_id: archetype_id.clone(),
            }),
            CommandPayload::SetStartProfile { profile_id } => {
                pb::command_envelope::Command::SetStartProfile(pb::SetStartProfileCommand {
                    profile_id: profile_id.clone(),
                })
            }
            CommandPayload::ScoutArea {
                faction_id,
                target_x,
                target_y,
                band_id,
            } => pb::command_envelope::Command::ScoutArea(pb::ScoutAreaCommand {
                faction_id: *faction_id,
                target_x: *target_x,
                target_y: *target_y,
                band_id: *band_id,
            }),
            CommandPayload::FollowHerd {
                faction_id,
                herd_id,
                policy,
                band_id,
            } => pb::command_envelope::Command::FollowHerd(pb::FollowHerdCommand {
                faction_id: *faction_id,
                herd_id: herd_id.clone(),
                policy: policy.clone(),
                band_id: *band_id,
            }),
            CommandPayload::ForageTile {
                faction_id,
                target_x,
                target_y,
                module,
                band_id,
            } => pb::command_envelope::Command::ForageTile(pb::ForageTileCommand {
                faction_id: *faction_id,
                target_x: *target_x,
                target_y: *target_y,
                module: module.clone(),
                band_id: *band_id,
            }),
            CommandPayload::BuildRung {
                faction_id,
                band_id,
                verb,
                target_x,
                target_y,
                herd_id,
                material,
                branch,
            } => pb::command_envelope::Command::BuildRung(pb::BuildRungCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                verb: verb.clone(),
                target_x: *target_x,
                target_y: *target_y,
                herd_id: herd_id.clone(),
                material: material.clone(),
                branch: branch.clone(),
            }),
            CommandPayload::Abandon {
                faction_id,
                target_x,
                target_y,
                herd_id,
                material,
                branch,
            } => pb::command_envelope::Command::Abandon(pb::AbandonCommand {
                faction_id: *faction_id,
                target_x: *target_x,
                target_y: *target_y,
                herd_id: herd_id.clone(),
                material: material.clone(),
                branch: branch.clone(),
            }),
            CommandPayload::Unqueue {
                faction_id,
                target_x,
                target_y,
                herd_id,
                material,
                branch,
            } => pb::command_envelope::Command::Unqueue(pb::UnqueueCommand {
                faction_id: *faction_id,
                target_x: *target_x,
                target_y: *target_y,
                herd_id: herd_id.clone(),
                material: material.clone(),
                branch: branch.clone(),
            }),
            CommandPayload::WorkPriority {
                faction_id,
                band_id,
                target_x,
                target_y,
                herd_id,
                level,
                material,
                branch,
            } => pb::command_envelope::Command::WorkPriority(pb::WorkPriorityCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                target_x: *target_x,
                target_y: *target_y,
                herd_id: herd_id.clone(),
                level: level.clone(),
                material: material.clone(),
                branch: branch.clone(),
            }),
            CommandPayload::StopLabor {
                faction_id,
                band_id,
                target_x,
                target_y,
                herd_id,
                material,
                branch,
                roadwork,
            } => pb::command_envelope::Command::StopLabor(pb::StopLaborCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                target_x: *target_x,
                target_y: *target_y,
                herd_id: herd_id.clone(),
                material: material.clone(),
                branch: branch.clone(),
                roadwork: *roadwork,
            }),
            CommandPayload::ApproveProposal {
                faction_id,
                band_id,
            } => pb::command_envelope::Command::ApproveProposal(pb::ApproveProposalCommand {
                faction_id: *faction_id,
                band_id: *band_id,
            }),
            CommandPayload::SupplyMove {
                faction_id,
                from_band,
                to_band,
                good,
                amount,
            } => pb::command_envelope::Command::SupplyMove(pb::SupplyMoveCommand {
                faction_id: *faction_id,
                from_band: *from_band,
                to_band: *to_band,
                good: good.clone(),
                amount: *amount,
            }),
            CommandPayload::SupplyFill {
                faction_id,
                to_band,
                good,
            } => pb::command_envelope::Command::SupplyFill(pb::SupplyFillCommand {
                faction_id: *faction_id,
                to_band: *to_band,
                good: good.clone(),
            }),
            CommandPayload::SupplyNotNow {
                faction_id,
                band_id,
                good,
            } => pb::command_envelope::Command::SupplyNotNow(pb::SupplyNotNowCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                good: good.clone(),
            }),
            CommandPayload::BandGoal {
                faction_id,
                band_id,
                good,
                value,
            } => pb::command_envelope::Command::BandGoal(pb::BandGoalCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                good: good.clone(),
                value: *value,
            }),
            CommandPayload::DeferProposal {
                faction_id,
                band_id,
                build_key,
            } => pb::command_envelope::Command::DeferProposal(pb::DeferProposalCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                build_key: build_key.clone(),
            }),
            CommandPayload::TribeOrder {
                faction_id,
                band_id,
                action,
            } => {
                let mut cmd = pb::TribeOrderCommand {
                    faction_id: *faction_id,
                    band_id: *band_id,
                    ..Default::default()
                };
                match action {
                    TribeOrderAction::Work {
                        branch,
                        x,
                        y,
                        target_rung,
                        priority,
                    } => {
                        cmd.action = TRIBE_ACTION_WORK.to_string();
                        cmd.branch = branch.clone();
                        cmd.x = *x;
                        cmd.y = *y;
                        cmd.target_rung = target_rung.clone();
                        cmd.priority = priority.clone();
                    }
                    TribeOrderAction::StopWork { branch, x, y } => {
                        cmd.action = TRIBE_ACTION_STOP_WORK.to_string();
                        cmd.branch = branch.clone();
                        cmd.x = *x;
                        cmd.y = *y;
                    }
                    TribeOrderAction::Levy { level } => {
                        cmd.action = TRIBE_ACTION_LEVY.to_string();
                        cmd.level = level.clone();
                    }
                    TribeOrderAction::Scout { range } => {
                        cmd.action = TRIBE_ACTION_SCOUT.to_string();
                        cmd.range = *range;
                    }
                    TribeOrderAction::ApproveProposal { key } => {
                        cmd.action = TRIBE_ACTION_APPROVE_PROPOSAL.to_string();
                        cmd.key = key.clone();
                    }
                    TribeOrderAction::DeferProposal { key } => {
                        cmd.action = TRIBE_ACTION_DEFER_PROPOSAL.to_string();
                        cmd.key = key.clone();
                    }
                    TribeOrderAction::Rename { name } => {
                        cmd.action = TRIBE_ACTION_RENAME.to_string();
                        cmd.name = name.clone();
                    }
                }
                pb::command_envelope::Command::TribeOrder(cmd)
            }
            CommandPayload::AssignLeader {
                faction_id,
                leader_id,
                target,
                fill,
            } => {
                let (band_id, tribe_id, unit_id) = match *target {
                    LeaderPostTarget::Band(band) => (Some(band), None, None),
                    LeaderPostTarget::Tribe(tribe) => (None, Some(tribe), None),
                    LeaderPostTarget::Unit(unit) => (None, None, Some(unit)),
                    LeaderPostTarget::Pool => (None, None, None),
                };
                pb::command_envelope::Command::AssignLeader(pb::AssignLeaderCommand {
                    faction_id: *faction_id,
                    leader_id: *leader_id,
                    band_id,
                    tribe_id,
                    unit_id,
                    to_pool: *target == LeaderPostTarget::Pool,
                    fill_leader_id: *fill,
                })
            }
            CommandPayload::CityOrder {
                faction_id,
                band_id,
                action,
            } => {
                let mut cmd = pb::CityOrderCommand {
                    faction_id: *faction_id,
                    band_id: *band_id,
                    ..Default::default()
                };
                match action {
                    CityOrderAction::Focus { focus } => {
                        cmd.action = CITY_ACTION_FOCUS.to_string();
                        cmd.focus = focus.clone();
                    }
                    CityOrderAction::Join => {
                        cmd.action = CITY_ACTION_JOIN.to_string();
                    }
                }
                pb::command_envelope::Command::CityOrder(cmd)
            }
            CommandPayload::BandOrder {
                faction_id,
                band_id,
                kind,
                action,
                row,
            } => {
                let (action, target, priority) = match action {
                    BandOrderAction::Set { target, priority } => {
                        (pb::BandOrderAction::Set, *target, priority.clone())
                    }
                    BandOrderAction::Release => (pb::BandOrderAction::Release, 0, String::new()),
                    BandOrderAction::Claim => (pb::BandOrderAction::Claim, 0, String::new()),
                };
                pb::command_envelope::Command::BandOrder(pb::BandOrderCommand {
                    faction_id: *faction_id,
                    band_id: *band_id,
                    kind: kind.clone(),
                    action: action as i32,
                    target,
                    priority,
                    target_x: match row {
                        Some(BandOrderRow::Tile { x, .. }) => Some(*x),
                        _ => None,
                    },
                    target_y: match row {
                        Some(BandOrderRow::Tile { y, .. }) => Some(*y),
                        _ => None,
                    },
                    herd_id: match row {
                        Some(BandOrderRow::Herd { id }) => Some(id.clone()),
                        _ => None,
                    },
                })
            }
            CommandPayload::UpkeepMode {
                faction_id,
                band_id,
                mode,
            } => pb::command_envelope::Command::UpkeepMode(pb::UpkeepModeCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                mode: mode.clone(),
            }),
            CommandPayload::BenchEnqueue {
                faction_id,
                band_id,
                recipe_id,
                count,
            } => pb::command_envelope::Command::BenchEnqueue(pb::BenchEnqueueCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                recipe_id: recipe_id.clone(),
                count: *count,
            }),
            CommandPayload::BenchOrderCount {
                faction_id,
                band_id,
                order,
                count,
            } => pb::command_envelope::Command::BenchOrderCount(pb::BenchOrderCountCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                order: *order,
                count: *count,
            }),
            CommandPayload::BenchRemoveOrder {
                faction_id,
                band_id,
                order,
            } => pb::command_envelope::Command::BenchRemove(pb::BenchRemoveOrderCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                order: *order,
            }),
            CommandPayload::BenchRaiseOrder {
                faction_id,
                band_id,
                order,
            } => pb::command_envelope::Command::BenchRaise(pb::BenchRaiseOrderCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                order: *order,
            }),
            CommandPayload::BenchEnqueueKit {
                faction_id,
                band_id,
                kit_id,
                kits,
                recipes,
            } => pb::command_envelope::Command::BenchEnqueueKit(pb::BenchEnqueueKitCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                kit_id: kit_id.clone(),
                kits: *kits,
                recipe_ids: recipes.clone(),
            }),
            CommandPayload::BenchRemoveKit {
                faction_id,
                band_id,
                kit_order,
            } => pb::command_envelope::Command::BenchRemoveKit(pb::BenchRemoveKitCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                kit_order: *kit_order,
            }),
            CommandPayload::BenchMove {
                faction_id,
                band_id,
                target,
                level,
                place,
            } => pb::command_envelope::Command::BenchMove(pb::BenchMoveCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                order: match target {
                    BenchMoveTarget::Order(index) => *index,
                    BenchMoveTarget::KitOrder(_) => 0,
                },
                kit_order: match target {
                    BenchMoveTarget::Order(_) => 0,
                    BenchMoveTarget::KitOrder(id) => *id,
                },
                level: level.clone(),
                place: *place,
            }),
            CommandPayload::BenchKitCount {
                faction_id,
                band_id,
                kit_order,
                count,
            } => pb::command_envelope::Command::BenchKitCount(pb::BenchKitCountCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                kit_order: *kit_order,
                count: *count,
            }),
            CommandPayload::BenchRaiseKit {
                faction_id,
                band_id,
                kit_order,
            } => pb::command_envelope::Command::BenchRaiseKit(pb::BenchRaiseKitCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                kit_order: *kit_order,
            }),
            CommandPayload::BenchPriority {
                faction_id,
                band_id,
                order,
                level,
            } => pb::command_envelope::Command::BenchPriority(pb::BenchPriorityCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                order: *order,
                level: level.clone(),
            }),
            CommandPayload::BenchAuto {
                faction_id,
                band_id,
                enabled,
            } => pb::command_envelope::Command::BenchAuto(pb::BenchAutoCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                enabled: *enabled,
            }),
            CommandPayload::WarriorSettings {
                faction_id,
                band_id,
                defence_share,
                militia,
                pursue,
                front,
            } => pb::command_envelope::Command::WarriorSettings(pb::WarriorSettingsCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                defence_share: *defence_share,
                militia: *militia,
                pursue: *pursue,
                front: front.clone(),
            }),
            CommandPayload::UnitOrder { faction_id, action } => {
                let mut cmd = pb::UnitOrderCommand {
                    faction_id: *faction_id,
                    ..Default::default()
                };
                match action {
                    UnitOrderAction::New { parent } => {
                        cmd.action = UNIT_ACTION_NEW.to_string();
                        cmd.unit = *parent;
                    }
                    UnitOrderAction::WarParty {
                        band_id,
                        count,
                        target_band,
                        target_unit,
                        food_turns,
                        source,
                    } => {
                        cmd.action = UNIT_ACTION_WAR_PARTY.to_string();
                        cmd.band_id = *band_id;
                        cmd.warriors = *count;
                        cmd.target_band = *target_band;
                        cmd.target_unit = *target_unit;
                        cmd.count = *food_turns;
                        cmd.source = source.as_ref().map(DealingSource::to_proto);
                    }
                    UnitOrderAction::Resize { unit, warriors } => {
                        cmd.action = UNIT_ACTION_RESIZE.to_string();
                        cmd.unit = *unit;
                        cmd.warriors = *warriors;
                    }
                    UnitOrderAction::Disband { unit } => {
                        cmd.action = UNIT_ACTION_DISBAND.to_string();
                        cmd.unit = *unit;
                    }
                    UnitOrderAction::Rename { unit, name } => {
                        cmd.action = UNIT_ACTION_RENAME.to_string();
                        cmd.unit = *unit;
                        cmd.name = Some(name.clone());
                    }
                    UnitOrderAction::Orders {
                        unit,
                        follow,
                        defence_share,
                        front,
                        pursue,
                    } => {
                        cmd.action = UNIT_ACTION_ORDERS.to_string();
                        cmd.unit = *unit;
                        cmd.follow = *follow;
                        cmd.defence_share = *defence_share;
                        cmd.front = front.clone();
                        cmd.pursue = *pursue;
                    }
                    UnitOrderAction::Request { unit, item, count } => {
                        cmd.action = UNIT_ACTION_REQUEST.to_string();
                        cmd.unit = *unit;
                        cmd.item = item.clone();
                        cmd.count = *count;
                    }
                    UnitOrderAction::Move { unit, parent } => {
                        cmd.action = UNIT_ACTION_MOVE.to_string();
                        cmd.unit = *unit;
                        cmd.parent = *parent;
                    }
                    UnitOrderAction::Station { unit, band } => {
                        cmd.action = UNIT_ACTION_STATION.to_string();
                        cmd.unit = *unit;
                        cmd.band_id = *band;
                    }
                    UnitOrderAction::Headquarters { unit, target } => {
                        cmd.action = UNIT_ACTION_HEADQUARTERS.to_string();
                        cmd.unit = *unit;
                        match *target {
                            HeadquartersTarget::At { x, y } => {
                                cmd.has_muster = true;
                                cmd.muster_x = x;
                                cmd.muster_y = y;
                            }
                            HeadquartersTarget::Band(band) => cmd.band_id = band,
                            HeadquartersTarget::With(other) => cmd.target_unit = other,
                        }
                    }
                    UnitOrderAction::March {
                        unit,
                        target_band,
                        food_turns,
                        muster,
                        source,
                    } => {
                        cmd.action = UNIT_ACTION_MARCH.to_string();
                        cmd.unit = *unit;
                        cmd.band_id = *target_band;
                        cmd.count = *food_turns;
                        set_muster_hex(&mut cmd, *muster);
                        cmd.source = source.as_ref().map(DealingSource::to_proto);
                    }
                    UnitOrderAction::Attack {
                        unit,
                        enemy_unit,
                        muster,
                    } => {
                        cmd.action = UNIT_ACTION_ATTACK.to_string();
                        cmd.unit = *unit;
                        cmd.target_unit = *enemy_unit;
                        set_muster_hex(&mut cmd, *muster);
                    }
                    UnitOrderAction::MusterAdd { x, y, name } => {
                        cmd.action = UNIT_ACTION_MUSTER_ADD.to_string();
                        set_muster_hex(&mut cmd, Some((*x, *y)));
                        cmd.name = Some(name.clone());
                    }
                    UnitOrderAction::MusterRename { id, name } => {
                        cmd.action = UNIT_ACTION_MUSTER_RENAME.to_string();
                        cmd.muster_id = *id;
                        cmd.name = Some(name.clone());
                    }
                    UnitOrderAction::MusterRemove { id } => {
                        cmd.action = UNIT_ACTION_MUSTER_REMOVE.to_string();
                        cmd.muster_id = *id;
                    }
                    UnitOrderAction::MusterDefault { id } => {
                        cmd.action = UNIT_ACTION_MUSTER_DEFAULT.to_string();
                        cmd.muster_id = id.unwrap_or(0);
                    }
                    UnitOrderAction::Recall { unit } => {
                        cmd.action = UNIT_ACTION_RECALL.to_string();
                        cmd.unit = *unit;
                    }
                    UnitOrderAction::Victory { unit, order } => {
                        cmd.action = UNIT_ACTION_VICTORY.to_string();
                        cmd.unit = *unit;
                        cmd.item = order.clone();
                    }
                    UnitOrderAction::Source { unit, order, band } => {
                        cmd.action = UNIT_ACTION_SOURCE.to_string();
                        cmd.unit = *unit;
                        cmd.item = order.clone();
                        cmd.band_id = band.unwrap_or(0);
                    }
                }
                pb::command_envelope::Command::UnitOrder(cmd)
            }
            CommandPayload::BattleOrder {
                faction_id,
                band_id,
                group,
                order,
                pursue,
                front,
                unit,
            } => pb::command_envelope::Command::BattleOrder(pb::BattleOrderCommand {
                unit: *unit,
                faction_id: *faction_id,
                band_id: *band_id,
                group: group.clone(),
                order: order.clone(),
                pursue: *pursue,
                front: front.clone(),
            }),
            CommandPayload::BenchAutoSkip {
                faction_id,
                band_id,
            } => pb::command_envelope::Command::BenchAutoSkip(pb::BenchAutoSkipCommand {
                faction_id: *faction_id,
                band_id: *band_id,
            }),
            CommandPayload::AbandonWorking {
                faction_id,
                target_x,
                target_y,
                material,
            } => pb::command_envelope::Command::AbandonWorking(pb::AbandonWorkingCommand {
                faction_id: *faction_id,
                target_x: *target_x,
                target_y: *target_y,
                material: material.clone(),
            }),
            CommandPayload::ExtendPen {
                faction_id,
                target_x,
                target_y,
            } => pb::command_envelope::Command::ExtendPen(pb::ExtendPenCommand {
                faction_id: *faction_id,
                target_x: *target_x,
                target_y: *target_y,
            }),
            CommandPayload::SetHerdOutput {
                faction_id,
                herd_id,
                fraction,
            } => pb::command_envelope::Command::SetHerdOutput(pb::SetHerdOutputCommand {
                faction_id: *faction_id,
                herd_id: herd_id.clone(),
                fraction: *fraction,
            }),
            CommandPayload::AnswerFork {
                faction_id,
                beat_id,
                choice_id,
            } => pb::command_envelope::Command::AnswerFork(pb::AnswerForkCommand {
                faction_id: *faction_id,
                beat_id: beat_id.clone(),
                choice_id: choice_id.clone(),
            }),
            CommandPayload::CancelOrder {
                faction_id,
                band_id,
                scope,
            } => pb::command_envelope::Command::CancelOrder(pb::CancelOrderCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                scope: Some(scope.as_str().to_string()),
            }),
            CommandPayload::AssignLabor {
                faction_id,
                band_id,
                role,
                workers,
                target_x,
                target_y,
                fauna_id,
                policy,
                species,
                floor,
                kit_id,
                take_species,
                move_with_herd,
            } => pb::command_envelope::Command::AssignLabor(pb::AssignLaborCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                role: role.clone(),
                workers: *workers,
                target_x: *target_x,
                target_y: *target_y,
                fauna_id: fauna_id.clone(),
                policy: policy.clone(),
                species: species.clone(),
                floor: *floor,
                kit_id: kit_id.clone(),
                take_species: take_species.clone(),
                move_with_herd: *move_with_herd,
            }),
            CommandPayload::MoveBand {
                faction_id,
                band_id,
                target_x,
                target_y,
            } => pb::command_envelope::Command::MoveBand(pb::MoveBandCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                target_x: *target_x,
                target_y: *target_y,
            }),
            CommandPayload::SendExpedition {
                faction_id,
                band_id,
                party_workers,
                target_x,
                target_y,
                kit_id,
                pack,
                strangers,
                follow_unit,
            } => pb::command_envelope::Command::SendExpedition(pb::SendExpeditionCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                party_workers: *party_workers,
                target_x: *target_x,
                target_y: *target_y,
                kit_id: kit_id.clone(),
                pack: cargo_to_proto(pack),
                strangers: match strangers {
                    StrangersKind::Keep => pb::StrangersOrderKind::Keep,
                    StrangersKind::Give => pb::StrangersOrderKind::Give,
                    StrangersKind::Offer => pb::StrangersOrderKind::Offer,
                } as i32,
                follow_unit: *follow_unit,
            }),
            CommandPayload::RecallExpedition {
                faction_id,
                expedition_band_id,
            } => pb::command_envelope::Command::RecallExpedition(pb::RecallExpeditionCommand {
                faction_id: *faction_id,
                expedition_band_id: *expedition_band_id,
            }),
            CommandPayload::SplitBand {
                faction_id,
                band_id,
                workers,
            } => pb::command_envelope::Command::SplitBand(pb::SplitBandCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                workers: *workers,
            }),
            CommandPayload::SendDenialRaid {
                faction_id,
                band_id,
                party_workers,
                fauna_id,
                kit_id,
            } => pb::command_envelope::Command::SendDenialRaid(pb::SendDenialRaidCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                party_workers: *party_workers,
                fauna_id: fauna_id.clone(),
                kit_id: kit_id.clone(),
            }),
            CommandPayload::StationExpedition {
                faction_id,
                band_id,
                party_workers,
                host_band_id,
                kit_id,
            } => pb::command_envelope::Command::StationExpedition(pb::StationExpeditionCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                party_workers: *party_workers,
                host_band_id: *host_band_id,
                kit_id: kit_id.clone(),
            }),
            CommandPayload::SendTradeExpedition {
                faction_id,
                band_id,
                party_workers,
                destination_band_id,
                cargo,
                kit_id,
                offer,
            } => {
                pb::command_envelope::Command::SendTradeExpedition(pb::SendTradeExpeditionCommand {
                    offer: *offer,
                    faction_id: *faction_id,
                    band_id: *band_id,
                    party_workers: *party_workers,
                    destination_band_id: *destination_band_id,
                    cargo: cargo
                        .iter()
                        .map(|item| pb::TradeCargoItem {
                            id: item.id.clone(),
                            is_material: item.is_material,
                            amount: item.amount,
                        })
                        .collect(),
                    kit_id: kit_id.clone(),
                })
            }
            CommandPayload::ExportMap { path } => {
                pb::command_envelope::Command::ExportMap(pb::ExportMapCommand {
                    path: path.clone(),
                })
            }
            CommandPayload::NewGame {
                preset_id,
                width,
                height,
                seed,
                profile_id,
                archetype_counts,
            } => pb::command_envelope::Command::NewGame(pb::NewGameCommand {
                preset_id: preset_id.clone(),
                width: *width,
                height: *height,
                seed: *seed,
                profile_id: profile_id.clone(),
                archetype_counts: archetype_counts
                    .iter()
                    .map(|entry| pb::ArchetypeCount {
                        id: entry.id.clone(),
                        count: entry.count,
                    })
                    .collect(),
            }),
            CommandPayload::SetConfigOverride { kind, patch_json } => {
                pb::command_envelope::Command::SetConfigOverride(pb::SetConfigOverrideCommand {
                    kind: config_override_kind_to_proto(*kind) as i32,
                    patch_json: patch_json.clone(),
                })
            }
            CommandPayload::ClearConfigOverrides => {
                pb::command_envelope::Command::ClearConfigOverrides(
                    pb::ClearConfigOverridesCommand {},
                )
            }
            CommandPayload::SaveGame { request_id, slot } => {
                pb::command_envelope::Command::SaveGame(pb::SaveGameCommand {
                    request_id: *request_id,
                    slot: slot.clone(),
                })
            }
            CommandPayload::LoadGame { request_id, slot } => {
                pb::command_envelope::Command::LoadGame(pb::LoadGameCommand {
                    request_id: *request_id,
                    slot: slot.clone(),
                })
            }
            CommandPayload::LoadScenario { request_id, path } => {
                pb::command_envelope::Command::LoadScenario(pb::LoadScenarioCommand {
                    request_id: *request_id,
                    path: path.clone(),
                })
            }
            CommandPayload::ListScenarios { request_id } => {
                pb::command_envelope::Command::ListScenarios(pb::ListScenariosCommand {
                    request_id: *request_id,
                })
            }
            CommandPayload::ReadScenario { request_id, path } => {
                pb::command_envelope::Command::ReadScenario(pb::ReadScenarioCommand {
                    request_id: *request_id,
                    path: path.clone(),
                })
            }
            CommandPayload::ExportScenario { request_id, path } => {
                pb::command_envelope::Command::ExportScenario(pb::ExportScenarioCommand {
                    request_id: *request_id,
                    path: path.clone(),
                })
            }
            CommandPayload::WriteScenario {
                request_id,
                path,
                text,
            } => pb::command_envelope::Command::WriteScenario(pb::WriteScenarioCommand {
                request_id: *request_id,
                path: path.clone(),
                text: text.clone(),
            }),
            CommandPayload::DeleteSave { request_id, slot } => {
                pb::command_envelope::Command::DeleteSave(pb::DeleteSaveCommand {
                    request_id: *request_id,
                    slot: slot.clone(),
                })
            }
            CommandPayload::SetStartingLoadout {
                faction_id,
                band_id,
                kits,
                materials,
            } => pb::command_envelope::Command::SetStartingLoadout(pb::SetStartingLoadoutCommand {
                faction_id: *faction_id,
                band_id: *band_id,
                kits: kits
                    .iter()
                    .map(|allocation| pb::StartingKitAllocation {
                        kit_id: allocation.kit_id.clone(),
                        count: allocation.count,
                    })
                    .collect(),
                materials: materials
                    .iter()
                    .map(|allocation| pb::StartingMaterialAllocation {
                        material_id: allocation.material_id.clone(),
                        units: allocation.units,
                    })
                    .collect(),
            }),
            CommandPayload::Query { request_id, query } => {
                pb::command_envelope::Command::Query(pb::QueryCommand {
                    request_id: *request_id,
                    query: Some(match query {
                        QueryPayload::DenialRaidForecast(ask) => {
                            pb::query_command::Query::DenialRaidForecast(
                                pb::DenialRaidForecastQuery {
                                    faction_id: ask.faction_id,
                                    band_id: ask.band_id,
                                    herd_id: ask.herd_id.clone(),
                                    kit_id: ask.kit_id.clone(),
                                    party_workers: ask.party_workers,
                                    max_party_workers: ask.max_party_workers,
                                },
                            )
                        }
                        QueryPayload::HuntCrewTake(ask) => {
                            pb::query_command::Query::HuntCrewTake(pb::HuntCrewTakeQuery {
                                faction_id: ask.faction_id,
                                band_id: ask.band_id,
                                herd_id: ask.herd_id.clone(),
                                kit_id: ask.kit_id.clone(),
                                floor: ask.floor,
                                max_workers: ask.max_workers,
                                follow: ask.follow,
                                assume_kit_held: ask.assume_kit_held,
                            })
                        }
                        QueryPayload::ListSaves => {
                            pb::query_command::Query::ListSaves(pb::ListSavesQuery {})
                        }
                        QueryPayload::CommandRange(ask) => {
                            pb::query_command::Query::CommandRange(pb::CommandRangeQuery {
                                faction_id: ask.faction_id,
                                unit_id: ask.unit_id,
                                leader_id: ask.leader_id,
                                x: ask.x,
                                y: ask.y,
                            })
                        }
                        QueryPayload::WorldStatus => {
                            pb::query_command::Query::WorldStatus(pb::WorldStatusQuery {})
                        }
                        QueryPayload::WorkPartyForecast(ask) => {
                            pb::query_command::Query::WorkPartyForecast(work_party_query_to_proto(
                                ask,
                            ))
                        }
                        QueryPayload::FactionCapacity(ask) => {
                            pb::query_command::Query::FactionCapacity(pb::FactionCapacityQuery {
                                width: ask.width,
                                height: ask.height,
                                profile_id: ask.profile_id.clone(),
                            })
                        }
                        QueryPayload::ForageCrewTake(ask) => {
                            pb::query_command::Query::ForageCrewTake(pb::ForageCrewTakeQuery {
                                faction_id: ask.faction_id,
                                band_id: ask.band_id,
                                x: ask.x,
                                y: ask.y,
                                take_species: ask.take_species.clone(),
                                kit_id: ask.kit_id.clone(),
                                floor: ask.floor,
                                max_workers: ask.max_workers,
                                crop: ask.crop.clone(),
                            })
                        }
                        QueryPayload::StaffingPreview(ask) => {
                            pb::query_command::Query::StaffingPreview(pb::StaffingPreviewQuery {
                                faction_id: ask.faction_id,
                                band_id: ask.band_id,
                                kit_id: ask.kit_id.clone(),
                                floor: ask.floor,
                                priority: ask.priority.clone(),
                                max_workers: ask.max_workers,
                                source: Some(match &ask.source {
                                    WorkPartySource::Hunt { herd_id } => {
                                        pb::staffing_preview_query::Source::Hunt(
                                            pb::WorkPartyHuntSource {
                                                herd_id: herd_id.clone(),
                                            },
                                        )
                                    }
                                    WorkPartySource::Forage { x, y, take_species } => {
                                        pb::staffing_preview_query::Source::Forage(
                                            pb::WorkPartyForageSource {
                                                x: *x,
                                                y: *y,
                                                take_species: take_species.clone(),
                                            },
                                        )
                                    }
                                    WorkPartySource::Extract { x, y, material } => {
                                        pb::staffing_preview_query::Source::Extract(
                                            pb::WorkPartyExtractSource {
                                                x: *x,
                                                y: *y,
                                                material: material.clone(),
                                            },
                                        )
                                    }
                                }),
                            })
                        }
                        QueryPayload::DepositCrewTake(ask) => {
                            pb::query_command::Query::DepositCrewTake(pb::DepositCrewTakeQuery {
                                faction_id: ask.faction_id,
                                band_id: ask.band_id,
                                x: ask.x,
                                y: ask.y,
                                material: ask.material.clone(),
                                kit_id: ask.kit_id.clone(),
                                floor: ask.floor,
                                max_workers: ask.max_workers,
                            })
                        }
                    }),
                })
            }
            CommandPayload::ClaimSeat {
                request_id,
                faction_id,
                ai,
            } => pb::command_envelope::Command::ClaimSeat(pb::ClaimSeatCommand {
                request_id: *request_id,
                faction_id: *faction_id,
                ai: *ai,
            }),
        });

        pb::CommandEnvelope {
            command,
            correlation_id: self.correlation_id,
        }
    }

    /// Attempt to build a high-level envelope from the protobuf representation.
    pub fn try_from_proto(proto: pb::CommandEnvelope) -> Result<Self, CommandDecodeError> {
        let payload = match proto.command.ok_or(CommandDecodeError::MissingPayload)? {
            pb::command_envelope::Command::Turn(cmd) => CommandPayload::Turn { steps: cmd.steps },
            pb::command_envelope::Command::ResetMap(cmd) => CommandPayload::ResetMap {
                width: cmd.width,
                height: cmd.height,
            },
            pb::command_envelope::Command::Orders(cmd) => CommandPayload::Orders {
                faction_id: cmd.faction_id,
                directive: OrdersDirective::try_from(cmd.directive)?,
            },
            pb::command_envelope::Command::Rollback(cmd) => {
                CommandPayload::Rollback { tick: cmd.tick }
            }
            pb::command_envelope::Command::UpdateEspionageGenerators(cmd) => {
                let mut updates = Vec::with_capacity(cmd.updates.len());
                for update in cmd.updates {
                    let per_faction = match update.per_faction {
                        Some(value) if value <= u8::MAX as u32 => Some(value as u8),
                        Some(value) => {
                            return Err(CommandDecodeError::InvalidEnum {
                                field: "EspionageGeneratorUpdate.per_faction",
                                value: value as i32,
                            })
                        }
                        None => None,
                    };
                    updates.push(EspionageGeneratorUpdate {
                        template_id: update.template_id,
                        enabled: update.enabled,
                        per_faction,
                    });
                }
                CommandPayload::UpdateEspionageGenerators { updates }
            }
            pb::command_envelope::Command::QueueEspionageMission(cmd) => {
                let target_tier = match cmd.target_tier {
                    Some(value) if value <= u8::MAX as u32 => Some(value as u8),
                    Some(value) => {
                        return Err(CommandDecodeError::InvalidEnum {
                            field: "QueueEspionageMissionCommand.target_tier",
                            value: value as i32,
                        })
                    }
                    None => None,
                };
                CommandPayload::QueueEspionageMission {
                    mission_id: cmd.mission_id,
                    owner_faction: cmd.owner_faction,
                    target_owner_faction: cmd.target_owner_faction,
                    discovery_id: cmd.discovery_id,
                    agent_handle: cmd.agent_handle,
                    target_tier,
                    scheduled_tick: cmd.scheduled_tick,
                }
            }
            pb::command_envelope::Command::UpdateEspionageQueueDefaults(cmd) => {
                let target_tier = match cmd.target_tier {
                    Some(value) if value <= u8::MAX as u32 => Some(value as u8),
                    Some(value) => {
                        return Err(CommandDecodeError::InvalidEnum {
                            field: "UpdateEspionageQueueDefaultsCommand.target_tier",
                            value: value as i32,
                        })
                    }
                    None => None,
                };
                CommandPayload::UpdateEspionageQueueDefaults {
                    scheduled_tick_offset: cmd.scheduled_tick_offset,
                    target_tier,
                }
            }
            pb::command_envelope::Command::UpdateCounterIntelPolicy(cmd) => {
                let policy = security_policy_kind_from_proto(cmd.policy)?;
                CommandPayload::UpdateCounterIntelPolicy {
                    faction: cmd.faction,
                    policy,
                }
            }
            pb::command_envelope::Command::SetHospitality(cmd) => CommandPayload::SetHospitality {
                faction: cmd.faction,
                open: cmd.open,
                other_faction: cmd.other_faction,
            },
            pb::command_envelope::Command::SetAcceptOwnGifts(cmd) => {
                CommandPayload::SetAcceptOwnGifts {
                    faction: cmd.faction,
                    accept: cmd.accept,
                }
            }
            pb::command_envelope::Command::AnswerDealing(cmd) => {
                let reply = match pb::DealingAnswerKind::try_from(cmd.answer) {
                    Ok(pb::DealingAnswerKind::Accept) => DealingReply::Accept {
                        returned: cargo_from_proto(cmd.returned),
                    },
                    Ok(pb::DealingAnswerKind::Refuse) => DealingReply::Refuse,
                    Ok(pb::DealingAnswerKind::Counter) => {
                        match (cmd.counter_terms, cmd.counter_turns) {
                            (_, Some(turns)) => DealingReply::CounterStay {
                                turns,
                                pay: cargo_from_proto(cmd.pay),
                            },
                            (Some(terms), None) => DealingReply::CounterTerms {
                                terms: terms_from_proto(Some(terms)),
                            },
                            (None, None) => DealingReply::Counter {
                                give: cargo_from_proto(cmd.give),
                                ask: cargo_from_proto(cmd.ask),
                            },
                        }
                    }
                    _ => {
                        return Err(CommandDecodeError::InvalidEnum {
                            field: "AnswerDealingCommand.answer",
                            value: cmd.answer,
                        })
                    }
                };
                CommandPayload::AnswerDealing {
                    faction: cmd.faction,
                    dealing_id: cmd.dealing_id,
                    reply,
                }
            }
            pb::command_envelope::Command::ProposeTrade(cmd) => CommandPayload::ProposeTrade {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                party_workers: cmd.party_workers,
                destination_band_id: cmd.destination_band_id,
                give: cargo_from_proto(cmd.give),
                ask: cargo_from_proto(cmd.ask),
            },
            pb::command_envelope::Command::ProposeTreaty(cmd) => CommandPayload::ProposeTreaty {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                destination_band_id: cmd.destination_band_id,
                terms: terms_from_proto(cmd.terms),
            },
            pb::command_envelope::Command::SendEnvoy(cmd) => CommandPayload::SendEnvoy {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                party_workers: cmd.party_workers,
                destination_band_id: cmd.destination_band_id,
                terms: terms_from_proto(cmd.terms),
            },
            pb::command_envelope::Command::EndTreaty(cmd) => CommandPayload::EndTreaty {
                faction: cmd.faction,
                other_faction: cmd.other_faction,
            },
            pb::command_envelope::Command::DemandLeave(cmd) => CommandPayload::DemandLeave {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                destination_band_id: cmd.destination_band_id,
                source: DealingSource::from_proto(cmd.source),
                envoy_workers: cmd.envoy_workers,
            },
            pb::command_envelope::Command::OfferStay(cmd) => CommandPayload::OfferStay {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                destination_band_id: cmd.destination_band_id,
                source: DealingSource::from_proto(cmd.source),
                turns: cmd.turns,
                pay: cargo_from_proto(cmd.pay),
                envoy_workers: cmd.envoy_workers,
            },
            pb::command_envelope::Command::ProposePeace(cmd) => CommandPayload::ProposePeace {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                destination_band_id: cmd.destination_band_id,
                envoy_workers: cmd.envoy_workers,
                give: cargo_from_proto(cmd.give),
            },
            pb::command_envelope::Command::AdjustCounterIntelBudget(cmd) => {
                CommandPayload::AdjustCounterIntelBudget {
                    faction: cmd.faction,
                    reserve: cmd.reserve,
                    delta: cmd.delta,
                }
            }
            pb::command_envelope::Command::ReloadConfig(cmd) => {
                let kind = reload_config_kind_from_proto(cmd.kind)?;
                CommandPayload::ReloadConfig {
                    kind,
                    path: cmd.path,
                }
            }
            pb::command_envelope::Command::SaveGame(cmd) => CommandPayload::SaveGame {
                request_id: cmd.request_id,
                slot: cmd.slot,
            },
            pb::command_envelope::Command::LoadGame(cmd) => CommandPayload::LoadGame {
                request_id: cmd.request_id,
                slot: cmd.slot,
            },
            pb::command_envelope::Command::LoadScenario(cmd) => CommandPayload::LoadScenario {
                request_id: cmd.request_id,
                path: cmd.path,
            },
            pb::command_envelope::Command::ListScenarios(cmd) => CommandPayload::ListScenarios {
                request_id: cmd.request_id,
            },
            pb::command_envelope::Command::ReadScenario(cmd) => CommandPayload::ReadScenario {
                request_id: cmd.request_id,
                path: cmd.path,
            },
            pb::command_envelope::Command::WriteScenario(cmd) => CommandPayload::WriteScenario {
                request_id: cmd.request_id,
                path: cmd.path,
                text: cmd.text,
            },
            pb::command_envelope::Command::ExportScenario(cmd) => CommandPayload::ExportScenario {
                request_id: cmd.request_id,
                path: cmd.path,
            },
            pb::command_envelope::Command::SetStartingLoadout(cmd) => {
                CommandPayload::SetStartingLoadout {
                    faction_id: cmd.faction_id,
                    band_id: cmd.band_id,
                    kits: cmd
                        .kits
                        .into_iter()
                        .map(|allocation| StartingKitAllocation {
                            kit_id: allocation.kit_id,
                            count: allocation.count,
                        })
                        .collect(),
                    materials: cmd
                        .materials
                        .into_iter()
                        .map(|allocation| StartingMaterialAllocation {
                            material_id: allocation.material_id,
                            units: allocation.units,
                        })
                        .collect(),
                }
            }
            pb::command_envelope::Command::DeleteSave(cmd) => CommandPayload::DeleteSave {
                request_id: cmd.request_id,
                slot: cmd.slot,
            },
            pb::command_envelope::Command::SetCrisisAutoSeed(cmd) => {
                CommandPayload::SetCrisisAutoSeed {
                    enabled: cmd.enabled,
                }
            }
            pb::command_envelope::Command::SetFog(cmd) => CommandPayload::SetFogEnabled {
                enabled: cmd.enabled,
            },
            pb::command_envelope::Command::Resync(_) => CommandPayload::Resync,
            pb::command_envelope::Command::SpawnCrisis(cmd) => CommandPayload::SpawnCrisis {
                faction_id: cmd.faction,
                archetype_id: cmd.archetype_id,
            },
            pb::command_envelope::Command::SetStartProfile(cmd) => {
                CommandPayload::SetStartProfile {
                    profile_id: cmd.profile_id,
                }
            }
            pb::command_envelope::Command::ScoutArea(cmd) => CommandPayload::ScoutArea {
                faction_id: cmd.faction_id,
                target_x: cmd.target_x,
                target_y: cmd.target_y,
                band_id: cmd.band_id,
            },
            pb::command_envelope::Command::FollowHerd(cmd) => CommandPayload::FollowHerd {
                faction_id: cmd.faction_id,
                herd_id: cmd.herd_id,
                policy: cmd.policy,
                band_id: cmd.band_id,
            },
            pb::command_envelope::Command::ForageTile(cmd) => CommandPayload::ForageTile {
                faction_id: cmd.faction_id,
                target_x: cmd.target_x,
                target_y: cmd.target_y,
                module: cmd.module,
                band_id: cmd.band_id,
            },
            pb::command_envelope::Command::BuildRung(cmd) => CommandPayload::BuildRung {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                verb: cmd.verb,
                target_x: cmd.target_x,
                target_y: cmd.target_y,
                herd_id: cmd.herd_id,
                material: cmd.material,
                branch: cmd.branch,
            },
            pb::command_envelope::Command::AbandonWorking(cmd) => CommandPayload::AbandonWorking {
                faction_id: cmd.faction_id,
                target_x: cmd.target_x,
                target_y: cmd.target_y,
                material: cmd.material,
            },
            pb::command_envelope::Command::Abandon(cmd) => CommandPayload::Abandon {
                faction_id: cmd.faction_id,
                target_x: cmd.target_x,
                target_y: cmd.target_y,
                herd_id: cmd.herd_id,
                material: cmd.material,
                branch: cmd.branch,
            },
            pb::command_envelope::Command::Unqueue(cmd) => CommandPayload::Unqueue {
                faction_id: cmd.faction_id,
                target_x: cmd.target_x,
                target_y: cmd.target_y,
                herd_id: cmd.herd_id,
                material: cmd.material,
                branch: cmd.branch,
            },
            pb::command_envelope::Command::WorkPriority(cmd) => CommandPayload::WorkPriority {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                target_x: cmd.target_x,
                target_y: cmd.target_y,
                herd_id: cmd.herd_id,
                level: cmd.level,
                material: cmd.material,
                branch: cmd.branch,
            },
            pb::command_envelope::Command::StopLabor(cmd) => CommandPayload::StopLabor {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                target_x: cmd.target_x,
                target_y: cmd.target_y,
                herd_id: cmd.herd_id,
                material: cmd.material,
                branch: cmd.branch,
                roadwork: cmd.roadwork,
            },
            pb::command_envelope::Command::ApproveProposal(cmd) => {
                CommandPayload::ApproveProposal {
                    faction_id: cmd.faction_id,
                    band_id: cmd.band_id,
                }
            }
            pb::command_envelope::Command::SupplyMove(cmd) => CommandPayload::SupplyMove {
                faction_id: cmd.faction_id,
                from_band: cmd.from_band,
                to_band: cmd.to_band,
                good: cmd.good,
                amount: cmd.amount,
            },
            pb::command_envelope::Command::SupplyFill(cmd) => CommandPayload::SupplyFill {
                faction_id: cmd.faction_id,
                to_band: cmd.to_band,
                good: cmd.good,
            },
            pb::command_envelope::Command::SupplyNotNow(cmd) => CommandPayload::SupplyNotNow {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                good: cmd.good,
            },
            pb::command_envelope::Command::BandGoal(cmd) => CommandPayload::BandGoal {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                good: cmd.good,
                value: cmd.value,
            },
            pb::command_envelope::Command::DeferProposal(cmd) => CommandPayload::DeferProposal {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                build_key: cmd.build_key,
            },
            pb::command_envelope::Command::TribeOrder(cmd) => CommandPayload::TribeOrder {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                action: match cmd.action.as_str() {
                    TRIBE_ACTION_WORK => TribeOrderAction::Work {
                        branch: cmd.branch,
                        x: cmd.x,
                        y: cmd.y,
                        target_rung: cmd.target_rung,
                        priority: cmd.priority,
                    },
                    TRIBE_ACTION_STOP_WORK => TribeOrderAction::StopWork {
                        branch: cmd.branch,
                        x: cmd.x,
                        y: cmd.y,
                    },
                    TRIBE_ACTION_LEVY => TribeOrderAction::Levy { level: cmd.level },
                    TRIBE_ACTION_SCOUT => TribeOrderAction::Scout { range: cmd.range },
                    TRIBE_ACTION_APPROVE_PROPOSAL => {
                        TribeOrderAction::ApproveProposal { key: cmd.key }
                    }
                    TRIBE_ACTION_DEFER_PROPOSAL => TribeOrderAction::DeferProposal { key: cmd.key },
                    TRIBE_ACTION_RENAME => TribeOrderAction::Rename { name: cmd.name },
                    _ => {
                        return Err(CommandDecodeError::InvalidEnum {
                            field: "TribeOrderCommand.action",
                            value: -1,
                        })
                    }
                },
            },
            pb::command_envelope::Command::AssignLeader(cmd) => CommandPayload::AssignLeader {
                faction_id: cmd.faction_id,
                leader_id: cmd.leader_id,
                target: match (cmd.band_id, cmd.tribe_id, cmd.unit_id, cmd.to_pool) {
                    (Some(band), None, None, false) => LeaderPostTarget::Band(band),
                    (None, Some(tribe), None, false) => LeaderPostTarget::Tribe(tribe),
                    (None, None, Some(unit), false) => LeaderPostTarget::Unit(unit),
                    (None, None, None, true) => LeaderPostTarget::Pool,
                    _ => {
                        return Err(CommandDecodeError::InvalidEnum {
                            field: "AssignLeaderCommand.post",
                            value: 0,
                        })
                    }
                },
                fill: cmd.fill_leader_id,
            },
            pb::command_envelope::Command::CityOrder(cmd) => CommandPayload::CityOrder {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                action: match cmd.action.as_str() {
                    CITY_ACTION_FOCUS => CityOrderAction::Focus { focus: cmd.focus },
                    CITY_ACTION_JOIN => CityOrderAction::Join,
                    _ => {
                        return Err(CommandDecodeError::InvalidEnum {
                            field: "CityOrderCommand.action",
                            value: -1,
                        })
                    }
                },
            },
            pb::command_envelope::Command::BandOrder(cmd) => CommandPayload::BandOrder {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                kind: cmd.kind,
                row: match (cmd.target_x, cmd.target_y, cmd.herd_id.clone()) {
                    (Some(x), Some(y), _) => Some(BandOrderRow::Tile { x, y }),
                    (_, _, Some(id)) => Some(BandOrderRow::Herd { id }),
                    _ => None,
                },
                action: match pb::BandOrderAction::try_from(cmd.action) {
                    Ok(pb::BandOrderAction::Set) => BandOrderAction::Set {
                        target: cmd.target,
                        priority: cmd.priority,
                    },
                    Ok(pb::BandOrderAction::Release) => BandOrderAction::Release,
                    Ok(pb::BandOrderAction::Claim) => BandOrderAction::Claim,
                    _ => {
                        return Err(CommandDecodeError::InvalidEnum {
                            field: "BandOrderCommand.action",
                            value: cmd.action,
                        })
                    }
                },
            },
            pb::command_envelope::Command::UpkeepMode(cmd) => CommandPayload::UpkeepMode {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                mode: cmd.mode,
            },
            pb::command_envelope::Command::BenchEnqueue(cmd) => CommandPayload::BenchEnqueue {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                recipe_id: cmd.recipe_id,
                count: cmd.count,
            },
            pb::command_envelope::Command::BenchOrderCount(cmd) => {
                CommandPayload::BenchOrderCount {
                    faction_id: cmd.faction_id,
                    band_id: cmd.band_id,
                    order: cmd.order,
                    count: cmd.count,
                }
            }
            pb::command_envelope::Command::BenchRemove(cmd) => CommandPayload::BenchRemoveOrder {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                order: cmd.order,
            },
            pb::command_envelope::Command::BenchRaise(cmd) => CommandPayload::BenchRaiseOrder {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                order: cmd.order,
            },
            pb::command_envelope::Command::BenchEnqueueKit(cmd) => {
                CommandPayload::BenchEnqueueKit {
                    faction_id: cmd.faction_id,
                    band_id: cmd.band_id,
                    kit_id: cmd.kit_id,
                    kits: cmd.kits,
                    recipes: cmd.recipe_ids,
                }
            }
            pb::command_envelope::Command::BenchRemoveKit(cmd) => CommandPayload::BenchRemoveKit {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                kit_order: cmd.kit_order,
            },
            pb::command_envelope::Command::BenchMove(cmd) => CommandPayload::BenchMove {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                target: if cmd.kit_order == 0 {
                    BenchMoveTarget::Order(cmd.order)
                } else {
                    BenchMoveTarget::KitOrder(cmd.kit_order)
                },
                level: cmd.level,
                place: cmd.place,
            },
            pb::command_envelope::Command::BenchKitCount(cmd) => CommandPayload::BenchKitCount {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                kit_order: cmd.kit_order,
                count: cmd.count,
            },
            pb::command_envelope::Command::BenchRaiseKit(cmd) => CommandPayload::BenchRaiseKit {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                kit_order: cmd.kit_order,
            },
            pb::command_envelope::Command::BenchPriority(cmd) => CommandPayload::BenchPriority {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                order: cmd.order,
                level: cmd.level,
            },
            pb::command_envelope::Command::BenchAuto(cmd) => CommandPayload::BenchAuto {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                enabled: cmd.enabled,
            },
            pb::command_envelope::Command::WarriorSettings(cmd) => {
                CommandPayload::WarriorSettings {
                    faction_id: cmd.faction_id,
                    band_id: cmd.band_id,
                    defence_share: cmd.defence_share,
                    militia: cmd.militia,
                    pursue: cmd.pursue,
                    front: cmd.front,
                }
            }
            pb::command_envelope::Command::UnitOrder(cmd) => CommandPayload::UnitOrder {
                faction_id: cmd.faction_id,
                action: match cmd.action.as_str() {
                    UNIT_ACTION_NEW => UnitOrderAction::New { parent: cmd.unit },
                    UNIT_ACTION_WAR_PARTY => UnitOrderAction::WarParty {
                        band_id: cmd.band_id,
                        count: cmd.warriors,
                        target_band: cmd.target_band,
                        target_unit: cmd.target_unit,
                        food_turns: cmd.count,
                        source: cmd
                            .source
                            .map(|source| DealingSource::from_proto(Some(source))),
                    },
                    UNIT_ACTION_RESIZE => UnitOrderAction::Resize {
                        unit: cmd.unit,
                        warriors: cmd.warriors,
                    },
                    UNIT_ACTION_DISBAND => UnitOrderAction::Disband { unit: cmd.unit },
                    UNIT_ACTION_RENAME => UnitOrderAction::Rename {
                        unit: cmd.unit,
                        name: cmd.name.unwrap_or_default(),
                    },
                    UNIT_ACTION_ORDERS => UnitOrderAction::Orders {
                        unit: cmd.unit,
                        follow: cmd.follow,
                        defence_share: cmd.defence_share,
                        front: cmd.front,
                        pursue: cmd.pursue,
                    },
                    UNIT_ACTION_REQUEST => UnitOrderAction::Request {
                        unit: cmd.unit,
                        item: cmd.item,
                        count: cmd.count,
                    },
                    UNIT_ACTION_MOVE => UnitOrderAction::Move {
                        unit: cmd.unit,
                        parent: cmd.parent,
                    },
                    UNIT_ACTION_STATION => UnitOrderAction::Station {
                        unit: cmd.unit,
                        band: cmd.band_id,
                    },
                    UNIT_ACTION_HEADQUARTERS => UnitOrderAction::Headquarters {
                        unit: cmd.unit,
                        target: match muster_hex(&cmd) {
                            Some((x, y)) => HeadquartersTarget::At { x, y },
                            None if cmd.target_unit != 0 => {
                                HeadquartersTarget::With(cmd.target_unit)
                            }
                            None => HeadquartersTarget::Band(cmd.band_id),
                        },
                    },
                    UNIT_ACTION_MARCH => UnitOrderAction::March {
                        unit: cmd.unit,
                        target_band: cmd.band_id,
                        food_turns: cmd.count,
                        muster: muster_hex(&cmd),
                        source: cmd
                            .source
                            .map(|source| DealingSource::from_proto(Some(source))),
                    },
                    UNIT_ACTION_ATTACK => UnitOrderAction::Attack {
                        unit: cmd.unit,
                        enemy_unit: cmd.target_unit,
                        muster: muster_hex(&cmd),
                    },
                    UNIT_ACTION_MUSTER_ADD => UnitOrderAction::MusterAdd {
                        x: cmd.muster_x,
                        y: cmd.muster_y,
                        name: cmd.name.unwrap_or_default(),
                    },
                    UNIT_ACTION_MUSTER_RENAME => UnitOrderAction::MusterRename {
                        id: cmd.muster_id,
                        name: cmd.name.unwrap_or_default(),
                    },
                    UNIT_ACTION_MUSTER_REMOVE => {
                        UnitOrderAction::MusterRemove { id: cmd.muster_id }
                    }
                    UNIT_ACTION_MUSTER_DEFAULT => UnitOrderAction::MusterDefault {
                        id: (cmd.muster_id != 0).then_some(cmd.muster_id),
                    },
                    UNIT_ACTION_RECALL => UnitOrderAction::Recall { unit: cmd.unit },
                    UNIT_ACTION_VICTORY => UnitOrderAction::Victory {
                        unit: cmd.unit,
                        order: cmd.item,
                    },
                    UNIT_ACTION_SOURCE => UnitOrderAction::Source {
                        unit: cmd.unit,
                        order: cmd.item,
                        band: (cmd.band_id != 0).then_some(cmd.band_id),
                    },
                    _ => {
                        return Err(CommandDecodeError::InvalidEnum {
                            field: "UnitOrderCommand.action",
                            value: 0,
                        })
                    }
                },
            },
            pb::command_envelope::Command::BattleOrder(cmd) => CommandPayload::BattleOrder {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                group: cmd.group,
                order: cmd.order,
                pursue: cmd.pursue,
                front: cmd.front,
                unit: cmd.unit,
            },
            pb::command_envelope::Command::BenchAutoSkip(cmd) => CommandPayload::BenchAutoSkip {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
            },
            pb::command_envelope::Command::ExtendPen(cmd) => CommandPayload::ExtendPen {
                faction_id: cmd.faction_id,
                target_x: cmd.target_x,
                target_y: cmd.target_y,
            },
            pb::command_envelope::Command::SetHerdOutput(cmd) => CommandPayload::SetHerdOutput {
                faction_id: cmd.faction_id,
                herd_id: cmd.herd_id,
                fraction: cmd.fraction,
            },
            pb::command_envelope::Command::ClaimSeat(cmd) => CommandPayload::ClaimSeat {
                request_id: cmd.request_id,
                faction_id: cmd.faction_id,
                ai: cmd.ai,
            },
            pb::command_envelope::Command::AnswerFork(cmd) => CommandPayload::AnswerFork {
                faction_id: cmd.faction_id,
                beat_id: cmd.beat_id,
                choice_id: cmd.choice_id,
            },
            pb::command_envelope::Command::CancelOrder(cmd) => CommandPayload::CancelOrder {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                // Absent legitimately means "all", and the wire is not a boundary worth hard-failing
                // on: an unrecognised token degrades to the historical clear-everything behaviour.
                scope: cmd
                    .scope
                    .as_deref()
                    .and_then(CancelScope::parse)
                    .unwrap_or_default(),
            },
            pb::command_envelope::Command::AssignLabor(cmd) => CommandPayload::AssignLabor {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                role: cmd.role,
                workers: cmd.workers,
                target_x: cmd.target_x,
                target_y: cmd.target_y,
                fauna_id: cmd.fauna_id,
                policy: cmd.policy,
                species: cmd.species,
                floor: cmd.floor,
                kit_id: cmd.kit_id,
                take_species: cmd.take_species,
                move_with_herd: cmd.move_with_herd,
            },
            pb::command_envelope::Command::MoveBand(cmd) => CommandPayload::MoveBand {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                target_x: cmd.target_x,
                target_y: cmd.target_y,
            },
            pb::command_envelope::Command::SendExpedition(cmd) => CommandPayload::SendExpedition {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                party_workers: cmd.party_workers,
                target_x: cmd.target_x,
                target_y: cmd.target_y,
                kit_id: cmd.kit_id,
                pack: cargo_from_proto(cmd.pack),
                // Unspecified (the field absent on the wire) reads as the default, keep.
                strangers: match pb::StrangersOrderKind::try_from(cmd.strangers) {
                    Ok(pb::StrangersOrderKind::Give) => StrangersKind::Give,
                    Ok(pb::StrangersOrderKind::Offer) => StrangersKind::Offer,
                    _ => StrangersKind::Keep,
                },
                follow_unit: cmd.follow_unit,
            },
            pb::command_envelope::Command::RecallExpedition(cmd) => {
                CommandPayload::RecallExpedition {
                    faction_id: cmd.faction_id,
                    expedition_band_id: cmd.expedition_band_id,
                }
            }
            pb::command_envelope::Command::SplitBand(cmd) => CommandPayload::SplitBand {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                workers: cmd.workers,
            },
            pb::command_envelope::Command::SendDenialRaid(cmd) => CommandPayload::SendDenialRaid {
                faction_id: cmd.faction_id,
                band_id: cmd.band_id,
                party_workers: cmd.party_workers,
                fauna_id: cmd.fauna_id,
                kit_id: cmd.kit_id,
            },
            pb::command_envelope::Command::StationExpedition(cmd) => {
                CommandPayload::StationExpedition {
                    faction_id: cmd.faction_id,
                    band_id: cmd.band_id,
                    party_workers: cmd.party_workers,
                    host_band_id: cmd.host_band_id,
                    kit_id: cmd.kit_id,
                }
            }
            pb::command_envelope::Command::SendTradeExpedition(cmd) => {
                CommandPayload::SendTradeExpedition {
                    offer: cmd.offer,
                    faction_id: cmd.faction_id,
                    band_id: cmd.band_id,
                    party_workers: cmd.party_workers,
                    destination_band_id: cmd.destination_band_id,
                    cargo: cmd
                        .cargo
                        .into_iter()
                        .map(|item| TradeCargoItem {
                            id: item.id,
                            is_material: item.is_material,
                            amount: item.amount,
                        })
                        .collect(),
                    kit_id: cmd.kit_id,
                }
            }
            pb::command_envelope::Command::ExportMap(cmd) => {
                CommandPayload::ExportMap { path: cmd.path }
            }
            pb::command_envelope::Command::NewGame(cmd) => CommandPayload::NewGame {
                preset_id: cmd.preset_id,
                width: cmd.width,
                height: cmd.height,
                seed: cmd.seed,
                profile_id: cmd.profile_id,
                archetype_counts: cmd
                    .archetype_counts
                    .into_iter()
                    .map(|entry| ArchetypeCount {
                        id: entry.id,
                        count: entry.count,
                    })
                    .collect(),
            },
            pb::command_envelope::Command::SetConfigOverride(cmd) => {
                CommandPayload::SetConfigOverride {
                    kind: config_override_kind_from_proto(cmd.kind)?,
                    patch_json: cmd.patch_json,
                }
            }
            pb::command_envelope::Command::ClearConfigOverrides(_) => {
                CommandPayload::ClearConfigOverrides
            }
            pb::command_envelope::Command::Query(cmd) => {
                // A query with no question is as empty as an envelope with no command, and fails the
                // same way: there is nothing to answer and nothing to guess.
                let query = match cmd.query.ok_or(CommandDecodeError::MissingPayload)? {
                    pb::query_command::Query::DenialRaidForecast(ask) => {
                        QueryPayload::DenialRaidForecast(DenialRaidForecastQuery {
                            faction_id: ask.faction_id,
                            band_id: ask.band_id,
                            herd_id: ask.herd_id,
                            kit_id: ask.kit_id,
                            party_workers: ask.party_workers,
                            max_party_workers: ask.max_party_workers,
                        })
                    }
                    pb::query_command::Query::ListSaves(_) => QueryPayload::ListSaves,
                    pb::query_command::Query::WorldStatus(_) => QueryPayload::WorldStatus,
                    pb::query_command::Query::CommandRange(ask) => {
                        QueryPayload::CommandRange(CommandRangeQuery {
                            faction_id: ask.faction_id,
                            unit_id: ask.unit_id,
                            leader_id: ask.leader_id,
                            x: ask.x,
                            y: ask.y,
                        })
                    }
                    pb::query_command::Query::FactionCapacity(ask) => {
                        QueryPayload::FactionCapacity(FactionCapacityQuery {
                            width: ask.width,
                            height: ask.height,
                            profile_id: ask.profile_id,
                        })
                    }
                    pb::query_command::Query::HuntCrewTake(ask) => {
                        QueryPayload::HuntCrewTake(HuntCrewTakeQuery {
                            faction_id: ask.faction_id,
                            band_id: ask.band_id,
                            herd_id: ask.herd_id,
                            kit_id: ask.kit_id,
                            floor: ask.floor,
                            max_workers: ask.max_workers,
                            follow: ask.follow,
                            assume_kit_held: ask.assume_kit_held,
                        })
                    }
                    pb::query_command::Query::WorkPartyForecast(ask) => {
                        QueryPayload::WorkPartyForecast(work_party_query_from_proto(ask)?)
                    }
                    pb::query_command::Query::ForageCrewTake(ask) => {
                        QueryPayload::ForageCrewTake(ForageCrewTakeQuery {
                            faction_id: ask.faction_id,
                            band_id: ask.band_id,
                            x: ask.x,
                            y: ask.y,
                            take_species: ask.take_species,
                            kit_id: ask.kit_id,
                            floor: ask.floor,
                            max_workers: ask.max_workers,
                            crop: ask.crop,
                        })
                    }
                    pb::query_command::Query::StaffingPreview(ask) => {
                        let source = match ask.source.ok_or(CommandDecodeError::MissingPayload)? {
                            pb::staffing_preview_query::Source::Hunt(hunt) => {
                                WorkPartySource::Hunt {
                                    herd_id: hunt.herd_id,
                                }
                            }
                            pb::staffing_preview_query::Source::Forage(forage) => {
                                WorkPartySource::Forage {
                                    x: forage.x,
                                    y: forage.y,
                                    take_species: forage.take_species,
                                }
                            }
                            pb::staffing_preview_query::Source::Extract(extract) => {
                                WorkPartySource::Extract {
                                    x: extract.x,
                                    y: extract.y,
                                    material: extract.material,
                                }
                            }
                        };
                        QueryPayload::StaffingPreview(StaffingPreviewQuery {
                            faction_id: ask.faction_id,
                            band_id: ask.band_id,
                            source,
                            kit_id: ask.kit_id,
                            floor: ask.floor,
                            priority: ask.priority,
                            max_workers: ask.max_workers,
                        })
                    }
                    pb::query_command::Query::DepositCrewTake(ask) => {
                        QueryPayload::DepositCrewTake(DepositCrewTakeQuery {
                            faction_id: ask.faction_id,
                            band_id: ask.band_id,
                            x: ask.x,
                            y: ask.y,
                            material: ask.material,
                            kit_id: ask.kit_id,
                            floor: ask.floor,
                            max_workers: ask.max_workers,
                        })
                    }
                };
                CommandPayload::Query {
                    request_id: cmd.request_id,
                    query,
                }
            }
        };

        Ok(CommandEnvelope {
            payload,
            correlation_id: proto.correlation_id,
        })
    }
}

/// Save-slot and config-drift conversions, shared by the command and reply directions.
fn config_digest_kind_to_proto(kind: ConfigDigestKind) -> pb::ConfigDigestKind {
    match kind {
        ConfigDigestKind::Absent => pb::ConfigDigestKind::Absent,
        ConfigDigestKind::Builtin => pb::ConfigDigestKind::Builtin,
        ConfigDigestKind::File => pb::ConfigDigestKind::File,
    }
}

fn config_digest_kind_from_proto(raw: i32) -> ConfigDigestKind {
    match pb::ConfigDigestKind::try_from(raw) {
        Ok(pb::ConfigDigestKind::Builtin) => ConfigDigestKind::Builtin,
        Ok(pb::ConfigDigestKind::File) => ConfigDigestKind::File,
        // An unknown discriminant reads as "not recorded", which is the conservative direction: a
        // row that cannot say what one side held still says the two sides differ.
        Ok(pb::ConfigDigestKind::Absent) | Err(_) => ConfigDigestKind::Absent,
    }
}

fn save_slot_info_to_proto(info: &SaveSlotInfo) -> pb::SaveSlotInfo {
    pb::SaveSlotInfo {
        slot: info.slot.clone(),
        turn: info.turn,
        campaign_title: info.campaign_title.clone(),
        map_preset_id: info.map_preset_id.clone(),
        width: info.width,
        height: info.height,
        world_seed: info.world_seed,
        start_profile_id: info.start_profile_id.clone(),
        size_bytes: info.size_bytes,
        modified_unix_seconds: info.modified_unix_seconds,
    }
}

fn save_slot_info_from_proto(proto: pb::SaveSlotInfo) -> SaveSlotInfo {
    SaveSlotInfo {
        slot: proto.slot,
        turn: proto.turn,
        campaign_title: proto.campaign_title,
        map_preset_id: proto.map_preset_id,
        width: proto.width,
        height: proto.height,
        world_seed: proto.world_seed,
        start_profile_id: proto.start_profile_id,
        size_bytes: proto.size_bytes,
        modified_unix_seconds: proto.modified_unix_seconds,
    }
}

fn save_op_reply_to_proto(reply: &SaveOpReply) -> pb::SaveOpReply {
    pb::SaveOpReply {
        ok: reply.ok,
        slot: reply.slot.clone(),
        error: reply.error.clone(),
        config_drift: reply
            .config_drift
            .iter()
            .map(|entry| pb::ConfigDriftEntry {
                file_name: entry.file_name.clone(),
                saved: config_digest_kind_to_proto(entry.saved) as i32,
                live: config_digest_kind_to_proto(entry.live) as i32,
            })
            .collect(),
    }
}

fn save_op_reply_from_proto(proto: pb::SaveOpReply) -> SaveOpReply {
    SaveOpReply {
        ok: proto.ok,
        slot: proto.slot,
        error: proto.error,
        config_drift: proto
            .config_drift
            .into_iter()
            .map(|entry| ConfigDriftEntry {
                file_name: entry.file_name,
                saved: config_digest_kind_from_proto(entry.saved),
                live: config_digest_kind_from_proto(entry.live),
            })
            .collect(),
    }
}

impl QueryReplyEnvelope {
    /// Encode the reply into a protobuf binary frame — what the server's per-connection writer
    /// thread length-prefixes onto the command socket.
    pub fn encode_to_vec(&self) -> Result<Vec<u8>, CommandEncodeError> {
        let proto = self.to_proto();
        let mut buffer = Vec::with_capacity(proto.encoded_len());
        proto.encode(&mut buffer)?;
        Ok(buffer)
    }

    /// Decode a reply frame. The client's half of the round trip, and what the transport test reads
    /// back off the socket.
    pub fn decode(bytes: &[u8]) -> Result<Self, CommandDecodeError> {
        let proto = pb::QueryReplyEnvelope::decode(bytes)?;
        Self::try_from_proto(proto)
    }

    fn to_proto(&self) -> pb::QueryReplyEnvelope {
        let reply = Some(match &self.reply {
            QueryReply::DenialRaidForecast(answer) => {
                pb::query_reply_envelope::Reply::DenialRaidForecast(pb::DenialRaidForecastReply {
                    at_composed: Some(denial_row_to_proto(&answer.at_composed)),
                    party_needed: answer.party_needed,
                })
            }
            QueryReply::HuntCrewTake(answer) => {
                pb::query_reply_envelope::Reply::HuntCrewTake(pb::HuntCrewTakeReply {
                    per_crew: answer
                        .per_crew
                        .iter()
                        .map(|row| pb::HuntCrewTakeRow {
                            workers: row.workers,
                            animals_low: row.animals_low,
                            animals_likely: row.animals_likely,
                            animals_high: row.animals_high,
                            keep_hands: row.keep_hands,
                            next_rung_animals_likely: row.next_rung_animals_likely,
                            next_rung_keep_hands: row.next_rung_keep_hands,
                            home_animals_likely: row.home_animals_likely,
                            home_first_load_turn: row.home_first_load_turn,
                            home_eaten_animals_likely: row.home_eaten_animals_likely,
                        })
                        .collect(),
                    armed_crew: answer.armed_crew,
                    weapon_item_id: answer.weapon_item_id.clone(),
                })
            }
            QueryReply::ListSaves(slots) => {
                pb::query_reply_envelope::Reply::ListSaves(pb::ListSavesReply {
                    slots: slots.iter().map(save_slot_info_to_proto).collect(),
                })
            }
            QueryReply::ForageCrewTake(answer) => {
                pb::query_reply_envelope::Reply::ForageCrewTake(pb::ForageCrewTakeReply {
                    per_crew: answer
                        .per_crew
                        .iter()
                        .map(|row| pb::ForageCrewTakeRow {
                            workers: row.workers,
                            take: row.take,
                            keep_hands: row.keep_hands,
                            next_rung_take: row.next_rung_take,
                            next_rung_keep_hands: row.next_rung_keep_hands,
                            next_rung_fodder: row.next_rung_fodder,
                            next_rung_materials: row
                                .next_rung_materials
                                .iter()
                                .map(|payoff| pb::MaterialPayoff {
                                    material_id: payoff.material_id.clone(),
                                    amount: payoff.amount,
                                })
                                .collect(),
                        })
                        .collect(),
                })
            }
            QueryReply::StaffingPreview(answer) => {
                pb::query_reply_envelope::Reply::StaffingPreview(pb::StaffingPreviewReply {
                    workers: answer.workers,
                    keepers: answer.keepers,
                    kitted: answer.kitted,
                    bare: answer.bare,
                    idle_before: answer.idle_before,
                    idle_after: answer.idle_after,
                    losses: answer
                        .losses
                        .iter()
                        .map(|loss| pb::StaffingPreviewLoss {
                            kind: loss.kind.clone(),
                            x: loss.x,
                            y: loss.y,
                            herd_id: loss.herd_id.clone(),
                            material: loss.material.clone(),
                            branch: loss.branch.clone(),
                            before: loss.before,
                            after: loss.after,
                            order_name: loss.order_name.clone(),
                        })
                        .collect(),
                })
            }
            QueryReply::DepositCrewTake(answer) => {
                pb::query_reply_envelope::Reply::DepositCrewTake(pb::DepositCrewTakeReply {
                    per_crew: answer
                        .per_crew
                        .iter()
                        .map(|row| pb::DepositCrewTakeRow {
                            workers: row.workers,
                            take: row.take,
                            armed_workers: row.armed_workers,
                            next_rung_take: row.next_rung_take,
                            keep_hands: row.keep_hands,
                        })
                        .collect(),
                    held_rung: answer.held_rung.clone(),
                    next_rung: answer.next_rung.clone(),
                    in_range: answer.in_range,
                })
            }
            QueryReply::WorkPartyForecast(answer) => {
                pb::query_reply_envelope::Reply::WorkPartyForecast(pb::WorkPartyForecastReply {
                    posts_a_party: answer.posts_a_party,
                    rate_home: answer.rate_home,
                    walk_tiles: answer.walk_tiles,
                    walk_turns: answer.walk_turns,
                    hunters_on_the_road: answer.hunters_on_the_road,
                    first_load_turn: answer.first_load_turn,
                    take_next_turn: answer.take_next_turn,
                    keep_hands: answer.keep_hands,
                    spoiled_rate_home: answer.spoiled_rate_home,
                    eaten_fraction: answer.eaten_fraction,
                    transit_keeps_turns: answer.transit_keeps_turns,
                    fodder_rate_home: answer.fodder_rate_home,
                    materials_rate_home: answer
                        .materials_rate_home
                        .iter()
                        .map(|payoff| pb::MaterialPayoff {
                            material_id: payoff.material_id.clone(),
                            amount: payoff.amount,
                        })
                        .collect(),
                })
            }
            QueryReply::SaveOp(reply) => {
                pb::query_reply_envelope::Reply::SaveOp(save_op_reply_to_proto(reply))
            }
            QueryReply::ScenarioOp(reply) => {
                pb::query_reply_envelope::Reply::ScenarioOp(pb::ScenarioOpReply {
                    ok: reply.ok,
                    path: reply.path.clone(),
                    refusals: reply.refusals.clone(),
                    notes: reply.notes.clone(),
                    files: reply.files.clone(),
                    text: reply.text.clone(),
                    schema: reply.schema.clone(),
                    listings: reply
                        .listings
                        .iter()
                        .map(|listing| pb::ScenarioListing {
                            path: listing.path.clone(),
                            name: listing.name.clone(),
                            note: listing.note.clone(),
                            public: listing.public,
                        })
                        .collect(),
                })
            }
            QueryReply::CommandRange(reply) => {
                let hexes = |list: &[(u32, u32)]| {
                    list.iter()
                        .map(|(x, y)| pb::CommandRangeHex { x: *x, y: *y })
                        .collect()
                };
                pb::query_reply_envelope::Reply::CommandRange(pb::CommandRangeReply {
                    range: reply.range,
                    full: hexes(&reply.full),
                    fading: hexes(&reply.fading),
                    units_in: reply.units_in.clone(),
                    units_fading: reply.units_fading.clone(),
                    units_out: reply.units_out.clone(),
                    has_enemy: reply.enemy_distance.is_some(),
                    enemy_distance: reply.enemy_distance.unwrap_or_default(),
                    help_percent: reply.help_percent,
                    turns_away: reply.turns_away,
                    units_limit: reply.units_limit,
                })
            }
            QueryReply::WorldStatus(reply) => {
                pb::query_reply_envelope::Reply::WorldStatus(pb::WorldStatusReply {
                    world_active: reply.world_active,
                    world_epoch: reply.world_epoch,
                })
            }
            QueryReply::SeatClaim(reply) => {
                pb::query_reply_envelope::Reply::SeatClaim(pb::ClaimSeatReply {
                    ok: reply.ok,
                    faction_id: reply.faction_id,
                    error: reply.error.clone(),
                    seat_token: reply.seat_token,
                })
            }
            QueryReply::FactionCapacity(reply) => {
                pb::query_reply_envelope::Reply::FactionCapacity(pb::FactionCapacityReply {
                    archetypes: reply
                        .archetypes
                        .iter()
                        .map(|row| pb::ArchetypeCapacity {
                            id: row.id.clone(),
                            display_label: row.display_label.clone(),
                            site_count: row.site_count,
                            default_count: row.default_count,
                        })
                        .collect(),
                })
            }
            QueryReply::Error(reason) => pb::query_reply_envelope::Reply::Error(pb::QueryError {
                reason: reason.clone(),
            }),
        });
        pb::QueryReplyEnvelope {
            request_id: self.request_id,
            reply,
        }
    }

    fn try_from_proto(proto: pb::QueryReplyEnvelope) -> Result<Self, CommandDecodeError> {
        let reply = match proto.reply.ok_or(CommandDecodeError::MissingPayload)? {
            pb::query_reply_envelope::Reply::DenialRaidForecast(answer) => {
                QueryReply::DenialRaidForecast(DenialRaidForecastReply {
                    at_composed: denial_row_from_proto(
                        answer
                            .at_composed
                            .ok_or(CommandDecodeError::MissingPayload)?,
                    ),
                    party_needed: answer.party_needed,
                })
            }
            pb::query_reply_envelope::Reply::HuntCrewTake(answer) => {
                QueryReply::HuntCrewTake(HuntCrewTakeReply {
                    per_crew: answer
                        .per_crew
                        .into_iter()
                        .map(|row| HuntCrewTakeRow {
                            workers: row.workers,
                            animals_low: row.animals_low,
                            animals_likely: row.animals_likely,
                            animals_high: row.animals_high,
                            keep_hands: row.keep_hands,
                            next_rung_animals_likely: row.next_rung_animals_likely,
                            next_rung_keep_hands: row.next_rung_keep_hands,
                            home_animals_likely: row.home_animals_likely,
                            home_first_load_turn: row.home_first_load_turn,
                            home_eaten_animals_likely: row.home_eaten_animals_likely,
                        })
                        .collect(),
                    armed_crew: answer.armed_crew,
                    weapon_item_id: answer.weapon_item_id,
                })
            }
            pb::query_reply_envelope::Reply::ForageCrewTake(answer) => {
                QueryReply::ForageCrewTake(ForageCrewTakeReply {
                    per_crew: answer
                        .per_crew
                        .into_iter()
                        .map(|row| ForageCrewTakeRow {
                            workers: row.workers,
                            take: row.take,
                            keep_hands: row.keep_hands,
                            next_rung_take: row.next_rung_take,
                            next_rung_keep_hands: row.next_rung_keep_hands,
                            next_rung_fodder: row.next_rung_fodder,
                            next_rung_materials: row
                                .next_rung_materials
                                .into_iter()
                                .map(|payoff| MaterialPayoff {
                                    material_id: payoff.material_id,
                                    amount: payoff.amount,
                                })
                                .collect(),
                        })
                        .collect(),
                })
            }
            pb::query_reply_envelope::Reply::StaffingPreview(answer) => {
                QueryReply::StaffingPreview(StaffingPreviewReply {
                    workers: answer.workers,
                    keepers: answer.keepers,
                    kitted: answer.kitted,
                    bare: answer.bare,
                    idle_before: answer.idle_before,
                    idle_after: answer.idle_after,
                    losses: answer
                        .losses
                        .into_iter()
                        .map(|loss| StaffingPreviewLoss {
                            kind: loss.kind,
                            x: loss.x,
                            y: loss.y,
                            herd_id: loss.herd_id,
                            material: loss.material,
                            branch: loss.branch,
                            before: loss.before,
                            after: loss.after,
                            order_name: loss.order_name,
                        })
                        .collect(),
                })
            }
            pb::query_reply_envelope::Reply::DepositCrewTake(answer) => {
                QueryReply::DepositCrewTake(DepositCrewTakeReply {
                    per_crew: answer
                        .per_crew
                        .into_iter()
                        .map(|row| DepositCrewTakeRow {
                            workers: row.workers,
                            take: row.take,
                            armed_workers: row.armed_workers,
                            next_rung_take: row.next_rung_take,
                            keep_hands: row.keep_hands,
                        })
                        .collect(),
                    held_rung: answer.held_rung,
                    next_rung: answer.next_rung,
                    in_range: answer.in_range,
                })
            }
            pb::query_reply_envelope::Reply::WorkPartyForecast(answer) => {
                QueryReply::WorkPartyForecast(WorkPartyForecastReply {
                    posts_a_party: answer.posts_a_party,
                    rate_home: answer.rate_home,
                    walk_tiles: answer.walk_tiles,
                    walk_turns: answer.walk_turns,
                    hunters_on_the_road: answer.hunters_on_the_road,
                    first_load_turn: answer.first_load_turn,
                    take_next_turn: answer.take_next_turn,
                    keep_hands: answer.keep_hands,
                    spoiled_rate_home: answer.spoiled_rate_home,
                    eaten_fraction: answer.eaten_fraction,
                    transit_keeps_turns: answer.transit_keeps_turns,
                    fodder_rate_home: answer.fodder_rate_home,
                    materials_rate_home: answer
                        .materials_rate_home
                        .into_iter()
                        .map(|payoff| MaterialPayoff {
                            material_id: payoff.material_id,
                            amount: payoff.amount,
                        })
                        .collect(),
                })
            }
            pb::query_reply_envelope::Reply::ListSaves(reply) => QueryReply::ListSaves(
                reply
                    .slots
                    .into_iter()
                    .map(save_slot_info_from_proto)
                    .collect(),
            ),
            pb::query_reply_envelope::Reply::SaveOp(reply) => {
                QueryReply::SaveOp(save_op_reply_from_proto(reply))
            }
            pb::query_reply_envelope::Reply::ScenarioOp(reply) => {
                QueryReply::ScenarioOp(Box::new(ScenarioOpReply {
                    ok: reply.ok,
                    path: reply.path,
                    refusals: reply.refusals,
                    notes: reply.notes,
                    files: reply.files,
                    text: reply.text,
                    schema: reply.schema,
                    listings: reply
                        .listings
                        .into_iter()
                        .map(|listing| ScenarioListing {
                            path: listing.path,
                            name: listing.name,
                            note: listing.note,
                            public: listing.public,
                        })
                        .collect(),
                }))
            }
            pb::query_reply_envelope::Reply::CommandRange(reply) => {
                let hexes = |list: Vec<pb::CommandRangeHex>| {
                    list.into_iter().map(|hex| (hex.x, hex.y)).collect()
                };
                QueryReply::CommandRange(Box::new(CommandRangeReply {
                    range: reply.range,
                    full: hexes(reply.full),
                    fading: hexes(reply.fading),
                    units_in: reply.units_in,
                    units_fading: reply.units_fading,
                    units_out: reply.units_out,
                    enemy_distance: reply.has_enemy.then_some(reply.enemy_distance),
                    help_percent: reply.help_percent,
                    turns_away: reply.turns_away,
                    units_limit: reply.units_limit,
                }))
            }
            pb::query_reply_envelope::Reply::WorldStatus(reply) => {
                QueryReply::WorldStatus(WorldStatusReply {
                    world_active: reply.world_active,
                    world_epoch: reply.world_epoch,
                })
            }
            pb::query_reply_envelope::Reply::SeatClaim(reply) => {
                QueryReply::SeatClaim(SeatClaimReply {
                    ok: reply.ok,
                    faction_id: reply.faction_id,
                    error: reply.error,
                    seat_token: reply.seat_token,
                })
            }
            pb::query_reply_envelope::Reply::FactionCapacity(reply) => {
                QueryReply::FactionCapacity(FactionCapacityReply {
                    archetypes: reply
                        .archetypes
                        .into_iter()
                        .map(|row| ArchetypeCapacity {
                            id: row.id,
                            display_label: row.display_label,
                            site_count: row.site_count,
                            default_count: row.default_count,
                        })
                        .collect(),
                })
            }
            pb::query_reply_envelope::Reply::Error(error) => QueryReply::Error(error.reason),
        };
        Ok(QueryReplyEnvelope {
            request_id: proto.request_id,
            reply,
        })
    }
}

fn denial_row_to_proto(row: &DenialRow) -> pb::DenialRow {
    pb::DenialRow {
        party_workers: row.party_workers,
        turns_to_collapse: row.turns_to_collapse,
        turns_to_collapse_low: row.turns_to_collapse_low,
        turns_to_collapse_high: row.turns_to_collapse_high,
        outcome: row.outcome.clone(),
        animals_killed: row.animals_killed,
        delivered_food: row.delivered_food,
        wasted_food: row.wasted_food,
        delivered_material: row
            .delivered_material
            .iter()
            .map(|payoff| pb::MaterialPayoff {
                material_id: payoff.material_id.clone(),
                amount: payoff.amount,
            })
            .collect(),
    }
}

fn denial_row_from_proto(row: pb::DenialRow) -> DenialRow {
    DenialRow {
        party_workers: row.party_workers,
        turns_to_collapse: row.turns_to_collapse,
        turns_to_collapse_low: row.turns_to_collapse_low,
        turns_to_collapse_high: row.turns_to_collapse_high,
        outcome: row.outcome,
        animals_killed: row.animals_killed,
        delivered_food: row.delivered_food,
        wasted_food: row.wasted_food,
        delivered_material: row
            .delivered_material
            .into_iter()
            .map(|payoff| MaterialPayoff {
                material_id: payoff.material_id,
                amount: payoff.amount,
            })
            .collect(),
    }
}

impl TryFrom<i32> for OrdersDirective {
    type Error = CommandDecodeError;

    fn try_from(value: i32) -> Result<Self, Self::Error> {
        match pb::OrdersDirective::try_from(value) {
            Ok(pb::OrdersDirective::Ready) => Ok(OrdersDirective::Ready),
            _ => Err(CommandDecodeError::InvalidEnum {
                field: "OrdersDirective",
                value,
            }),
        }
    }
}

impl From<OrdersDirective> for pb::OrdersDirective {
    fn from(value: OrdersDirective) -> Self {
        match value {
            OrdersDirective::Ready => pb::OrdersDirective::Ready,
        }
    }
}

fn orders_directive_to_proto(value: OrdersDirective) -> pb::OrdersDirective {
    value.into()
}

fn security_policy_kind_to_proto(value: SecurityPolicyKind) -> pb::SecurityPolicyKind {
    match value {
        SecurityPolicyKind::Lenient => pb::SecurityPolicyKind::Lenient,
        SecurityPolicyKind::Standard => pb::SecurityPolicyKind::Standard,
        SecurityPolicyKind::Hardened => pb::SecurityPolicyKind::Hardened,
        SecurityPolicyKind::Crisis => pb::SecurityPolicyKind::Crisis,
    }
}

fn reload_config_kind_to_proto(kind: ReloadConfigKind) -> pb::ReloadConfigKind {
    match kind {
        ReloadConfigKind::Simulation => pb::ReloadConfigKind::Simulation,
        ReloadConfigKind::TurnPipeline => pb::ReloadConfigKind::TurnPipeline,
        ReloadConfigKind::SnapshotOverlays => pb::ReloadConfigKind::SnapshotOverlays,
        ReloadConfigKind::CrisisArchetypes => pb::ReloadConfigKind::CrisisArchetypes,
        ReloadConfigKind::CrisisModifiers => pb::ReloadConfigKind::CrisisModifiers,
        ReloadConfigKind::CrisisTelemetry => pb::ReloadConfigKind::CrisisTelemetry,
    }
}

fn config_override_kind_to_proto(kind: ConfigOverrideKind) -> pb::ConfigOverrideKind {
    match kind {
        ConfigOverrideKind::Simulation => pb::ConfigOverrideKind::Simulation,
        ConfigOverrideKind::Labor => pb::ConfigOverrideKind::Labor,
        ConfigOverrideKind::Demographics => pb::ConfigOverrideKind::Demographics,
        ConfigOverrideKind::Expedition => pb::ConfigOverrideKind::Expedition,
        ConfigOverrideKind::Combat => pb::ConfigOverrideKind::Combat,
        ConfigOverrideKind::Materials => pb::ConfigOverrideKind::Materials,
        ConfigOverrideKind::Recipes => pb::ConfigOverrideKind::Recipes,
        ConfigOverrideKind::Wellbeing => pb::ConfigOverrideKind::Wellbeing,
        ConfigOverrideKind::Fauna => pb::ConfigOverrideKind::Fauna,
        ConfigOverrideKind::Mobility => pb::ConfigOverrideKind::Mobility,
        ConfigOverrideKind::Leadership => pb::ConfigOverrideKind::Leadership,
        ConfigOverrideKind::TurnPipeline => pb::ConfigOverrideKind::TurnPipeline,
        ConfigOverrideKind::SupplyNetwork => pb::ConfigOverrideKind::SupplyNetwork,
        ConfigOverrideKind::Connections => pb::ConfigOverrideKind::Connections,
        ConfigOverrideKind::IntensificationLadder => pb::ConfigOverrideKind::IntensificationLadder,
        ConfigOverrideKind::SettlementStage => pb::ConfigOverrideKind::SettlementStage,
        ConfigOverrideKind::Control => pb::ConfigOverrideKind::Control,
        ConfigOverrideKind::Diplomacy => pb::ConfigOverrideKind::Diplomacy,
        ConfigOverrideKind::Logistics => pb::ConfigOverrideKind::Logistics,
        ConfigOverrideKind::Command => pb::ConfigOverrideKind::Command,
    }
}

fn config_override_kind_from_proto(value: i32) -> Result<ConfigOverrideKind, CommandDecodeError> {
    match pb::ConfigOverrideKind::try_from(value) {
        Ok(pb::ConfigOverrideKind::Simulation) => Ok(ConfigOverrideKind::Simulation),
        Ok(pb::ConfigOverrideKind::Labor) => Ok(ConfigOverrideKind::Labor),
        Ok(pb::ConfigOverrideKind::Demographics) => Ok(ConfigOverrideKind::Demographics),
        Ok(pb::ConfigOverrideKind::Expedition) => Ok(ConfigOverrideKind::Expedition),
        Ok(pb::ConfigOverrideKind::Combat) => Ok(ConfigOverrideKind::Combat),
        Ok(pb::ConfigOverrideKind::Materials) => Ok(ConfigOverrideKind::Materials),
        Ok(pb::ConfigOverrideKind::Recipes) => Ok(ConfigOverrideKind::Recipes),
        Ok(pb::ConfigOverrideKind::Wellbeing) => Ok(ConfigOverrideKind::Wellbeing),
        Ok(pb::ConfigOverrideKind::Fauna) => Ok(ConfigOverrideKind::Fauna),
        Ok(pb::ConfigOverrideKind::Mobility) => Ok(ConfigOverrideKind::Mobility),
        Ok(pb::ConfigOverrideKind::Leadership) => Ok(ConfigOverrideKind::Leadership),
        Ok(pb::ConfigOverrideKind::TurnPipeline) => Ok(ConfigOverrideKind::TurnPipeline),
        Ok(pb::ConfigOverrideKind::SupplyNetwork) => Ok(ConfigOverrideKind::SupplyNetwork),
        Ok(pb::ConfigOverrideKind::Connections) => Ok(ConfigOverrideKind::Connections),
        Ok(pb::ConfigOverrideKind::IntensificationLadder) => {
            Ok(ConfigOverrideKind::IntensificationLadder)
        }
        Ok(pb::ConfigOverrideKind::SettlementStage) => Ok(ConfigOverrideKind::SettlementStage),
        Ok(pb::ConfigOverrideKind::Control) => Ok(ConfigOverrideKind::Control),
        Ok(pb::ConfigOverrideKind::Diplomacy) => Ok(ConfigOverrideKind::Diplomacy),
        Ok(pb::ConfigOverrideKind::Logistics) => Ok(ConfigOverrideKind::Logistics),
        Ok(pb::ConfigOverrideKind::Command) => Ok(ConfigOverrideKind::Command),
        Ok(pb::ConfigOverrideKind::Unspecified) | Err(_) => Err(CommandDecodeError::InvalidEnum {
            field: "ConfigOverrideKind",
            value,
        }),
    }
}

fn security_policy_kind_from_proto(value: i32) -> Result<SecurityPolicyKind, CommandDecodeError> {
    match pb::SecurityPolicyKind::try_from(value) {
        Ok(pb::SecurityPolicyKind::Lenient) => Ok(SecurityPolicyKind::Lenient),
        Ok(pb::SecurityPolicyKind::Standard) => Ok(SecurityPolicyKind::Standard),
        Ok(pb::SecurityPolicyKind::Hardened) => Ok(SecurityPolicyKind::Hardened),
        Ok(pb::SecurityPolicyKind::Crisis) => Ok(SecurityPolicyKind::Crisis),
        _ => Err(CommandDecodeError::InvalidEnum {
            field: "SecurityPolicyKind",
            value,
        }),
    }
}

fn reload_config_kind_from_proto(value: i32) -> Result<ReloadConfigKind, CommandDecodeError> {
    match pb::ReloadConfigKind::try_from(value) {
        Ok(pb::ReloadConfigKind::Simulation) => Ok(ReloadConfigKind::Simulation),
        Ok(pb::ReloadConfigKind::TurnPipeline) => Ok(ReloadConfigKind::TurnPipeline),
        Ok(pb::ReloadConfigKind::SnapshotOverlays) => Ok(ReloadConfigKind::SnapshotOverlays),
        Ok(pb::ReloadConfigKind::CrisisArchetypes) => Ok(ReloadConfigKind::CrisisArchetypes),
        Ok(pb::ReloadConfigKind::CrisisModifiers) => Ok(ReloadConfigKind::CrisisModifiers),
        Ok(pb::ReloadConfigKind::CrisisTelemetry) => Ok(ReloadConfigKind::CrisisTelemetry),
        Ok(pb::ReloadConfigKind::Unspecified) | Err(_) => Err(CommandDecodeError::InvalidEnum {
            field: "ReloadConfigKind",
            value,
        }),
    }
}

/// [`WorkPartyForecastQuery`] onto the wire.
fn work_party_query_to_proto(ask: &WorkPartyForecastQuery) -> pb::WorkPartyForecastQuery {
    pb::WorkPartyForecastQuery {
        faction_id: ask.faction_id,
        band_id: ask.band_id,
        kit_id: ask.kit_id.clone(),
        workers: ask.workers,
        floor: ask.floor,
        source: Some(match &ask.source {
            WorkPartySource::Hunt { herd_id } => {
                pb::work_party_forecast_query::Source::Hunt(pb::WorkPartyHuntSource {
                    herd_id: herd_id.clone(),
                })
            }
            WorkPartySource::Forage { x, y, take_species } => {
                pb::work_party_forecast_query::Source::Forage(pb::WorkPartyForageSource {
                    x: *x,
                    y: *y,
                    take_species: take_species.clone(),
                })
            }
            WorkPartySource::Extract { x, y, material } => {
                pb::work_party_forecast_query::Source::Extract(pb::WorkPartyExtractSource {
                    x: *x,
                    y: *y,
                    material: material.clone(),
                })
            }
        }),
    }
}

/// [`WorkPartyForecastQuery`] off the wire. A question naming no source is refused as a missing
/// payload rather than read as some default source.
fn work_party_query_from_proto(
    ask: pb::WorkPartyForecastQuery,
) -> Result<WorkPartyForecastQuery, CommandDecodeError> {
    let source = match ask.source.ok_or(CommandDecodeError::MissingPayload)? {
        pb::work_party_forecast_query::Source::Hunt(hunt) => WorkPartySource::Hunt {
            herd_id: hunt.herd_id,
        },
        pb::work_party_forecast_query::Source::Forage(forage) => WorkPartySource::Forage {
            x: forage.x,
            y: forage.y,
            take_species: forage.take_species,
        },
        pb::work_party_forecast_query::Source::Extract(extract) => WorkPartySource::Extract {
            x: extract.x,
            y: extract.y,
            material: extract.material,
        },
    };
    Ok(WorkPartyForecastQuery {
        faction_id: ask.faction_id,
        band_id: ask.band_id,
        source,
        kit_id: ask.kit_id,
        workers: ask.workers,
        floor: ask.floor,
    })
}

/// Write a `muster=<x>,<y>` hex onto the wire message (`has_muster` says it is set, because hex
/// `0,0` is a real tile).
fn set_muster_hex(cmd: &mut pb::UnitOrderCommand, muster: Option<(u32, u32)>) {
    cmd.has_muster = muster.is_some();
    let (x, y) = muster.unwrap_or_default();
    cmd.muster_x = x;
    cmd.muster_y = y;
}

/// Read the `muster=<x>,<y>` hex off the wire message.
fn muster_hex(cmd: &pb::UnitOrderCommand) -> Option<(u32, u32)> {
    cmd.has_muster.then_some((cmd.muster_x, cmd.muster_y))
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The patch rides the wire as an opaque string, so the only thing that can break it is the
    /// envelope plumbing — which this covers for the whole staged-override pair.
    #[test]
    fn config_override_commands_round_trip_through_the_envelope() {
        for payload in [
            CommandPayload::SetConfigOverride {
                kind: ConfigOverrideKind::Combat,
                patch_json: r#"{"lethality": 1.5}"#.to_string(),
            },
            CommandPayload::ClearConfigOverrides,
        ] {
            let envelope = CommandEnvelope {
                payload: payload.clone(),
                correlation_id: None,
            };
            let bytes = envelope.encode_to_vec().expect("encode");
            let decoded = CommandEnvelope::decode(&bytes).expect("decode");
            assert_eq!(decoded.payload, payload);
        }
    }

    /// **A working and a road survive the envelope on every verb that takes the site grammar**
    /// (`docs/plan_site_crews.md` §2.4) — the appended `material` and `road` fields, beside the tile
    /// pair they qualify.
    #[test]
    fn band_scoped_sources_round_trip_through_the_envelope() {
        for payload in [
            CommandPayload::WorkPriority {
                faction_id: 1,
                band_id: 7,
                target_x: Some(4),
                target_y: Some(9),
                herd_id: None,
                level: "low".to_string(),
                material: Some("wood".to_string()),
                branch: None,
            },
            CommandPayload::Abandon {
                faction_id: 4,
                target_x: Some(7),
                target_y: Some(15),
                herd_id: None,
                material: None,
                branch: Some("route".to_string()),
            },
            CommandPayload::Unqueue {
                faction_id: 5,
                target_x: Some(8),
                target_y: Some(17),
                herd_id: None,
                material: Some("wood".to_string()),
                branch: None,
            },
        ] {
            let envelope = CommandEnvelope {
                payload: payload.clone(),
                correlation_id: None,
            };
            let bytes = envelope.encode_to_vec().expect("encode");
            let decoded = CommandEnvelope::decode(&bytes).expect("decode");
            assert_eq!(decoded.payload, payload);
        }
    }

    /// **`stop_labor` survives the envelope in every source shape it addresses** (#871) - a tile, a
    /// herd, a working, a tile improvement and the Roadwork pool, each field a distinct value so a
    /// transposition cannot pass.
    #[test]
    fn stop_labor_round_trips_through_the_envelope() {
        for payload in [
            CommandPayload::StopLabor {
                faction_id: 1,
                band_id: 7,
                target_x: Some(4),
                target_y: Some(9),
                herd_id: None,
                material: None,
                branch: None,
                roadwork: false,
            },
            CommandPayload::StopLabor {
                faction_id: 2,
                band_id: 8,
                target_x: None,
                target_y: None,
                herd_id: Some("game_deer_3".to_string()),
                material: None,
                branch: None,
                roadwork: false,
            },
            CommandPayload::StopLabor {
                faction_id: 3,
                band_id: 9,
                target_x: Some(5),
                target_y: Some(11),
                herd_id: None,
                material: Some("wood".to_string()),
                branch: None,
                roadwork: false,
            },
            CommandPayload::StopLabor {
                faction_id: 4,
                band_id: 10,
                target_x: Some(6),
                target_y: Some(13),
                herd_id: None,
                material: None,
                branch: Some("plant".to_string()),
                roadwork: false,
            },
            CommandPayload::StopLabor {
                faction_id: 5,
                band_id: 11,
                target_x: None,
                target_y: None,
                herd_id: None,
                material: None,
                branch: None,
                roadwork: true,
            },
        ] {
            let envelope = CommandEnvelope {
                payload: payload.clone(),
                correlation_id: None,
            };
            let bytes = envelope.encode_to_vec().expect("encode");
            let decoded = CommandEnvelope::decode(&bytes).expect("decode");
            assert_eq!(decoded.payload, payload);
        }
    }

    /// **`band_order` survives the envelope** in all three forms, every field a distinct value.
    #[test]
    fn band_order_round_trips_through_the_envelope() {
        for row in [
            Some(BandOrderRow::Tile { x: 4, y: 9 }),
            Some(BandOrderRow::Herd {
                id: "boar_east".to_string(),
            }),
        ] {
            let payload = CommandPayload::BandOrder {
                faction_id: 2,
                band_id: 9,
                kind: "food".to_string(),
                action: BandOrderAction::Release,
                row,
            };
            let envelope = CommandEnvelope {
                payload: payload.clone(),
                correlation_id: None,
            };
            let bytes = envelope.encode_to_vec().expect("encode");
            let decoded = CommandEnvelope::decode(&bytes).expect("decode");
            assert_eq!(decoded.payload, payload);
        }
        for action in [
            BandOrderAction::Set {
                target: 60,
                priority: "high".to_string(),
            },
            BandOrderAction::Release,
            BandOrderAction::Claim,
        ] {
            let payload = CommandPayload::BandOrder {
                faction_id: 2,
                band_id: 9,
                kind: "stone".to_string(),
                action,
                row: None,
            };
            let envelope = CommandEnvelope {
                payload: payload.clone(),
                correlation_id: None,
            };
            let bytes = envelope.encode_to_vec().expect("encode");
            let decoded = CommandEnvelope::decode(&bytes).expect("decode");
            assert_eq!(decoded.payload, payload);
        }
    }

    /// **The staffing dry run survives the envelope on all three sources**, every field a distinct
    /// value so a transposition cannot pass.
    #[test]
    fn the_staffing_preview_round_trips() {
        for source in [
            WorkPartySource::Hunt {
                herd_id: "boar_east".to_string(),
            },
            WorkPartySource::Forage {
                x: 4,
                y: 7,
                take_species: vec!["wild_emmer".to_string()],
            },
            WorkPartySource::Extract {
                x: 5,
                y: 8,
                material: "wood".to_string(),
            },
        ] {
            let ask = QueryPayload::StaffingPreview(StaffingPreviewQuery {
                faction_id: 2,
                band_id: 9,
                source,
                kit_id: "stalking".to_string(),
                floor: 0.35,
                priority: "low".to_string(),
                max_workers: 6,
            });
            let envelope = CommandEnvelope {
                payload: CommandPayload::Query {
                    request_id: 12,
                    query: ask.clone(),
                },
                correlation_id: None,
            };
            let decoded = CommandEnvelope::decode(&envelope.encode_to_vec().expect("encode"))
                .expect("decode");
            assert_eq!(
                decoded.payload,
                CommandPayload::Query {
                    request_id: 12,
                    query: ask
                }
            );
        }
        let reply = QueryReplyEnvelope {
            request_id: 12,
            reply: QueryReply::StaffingPreview(StaffingPreviewReply {
                workers: 5,
                keepers: 1,
                kitted: 3,
                bare: 1,
                idle_before: 7,
                idle_after: 2,
                losses: vec![
                    StaffingPreviewLoss {
                        kind: "extract".to_string(),
                        x: 11,
                        y: 12,
                        herd_id: String::new(),
                        material: "stone".to_string(),
                        branch: String::new(),
                        before: 4,
                        after: 1,
                        order_name: String::new(),
                    },
                    StaffingPreviewLoss {
                        kind: STAFFING_LOSS_KIND_BENCH.to_string(),
                        before: 3,
                        after: 2,
                        order_name: "Baskets".to_string(),
                        ..StaffingPreviewLoss::default()
                    },
                ],
            }),
        };
        let bytes = reply.encode_to_vec().expect("encode");
        assert_eq!(QueryReplyEnvelope::decode(&bytes).expect("decode"), reply);
    }

    /// **A scenario listing survives the wire**: both tiers, in order, every field a distinct value so
    /// a transposition cannot pass. The Load pane reads nothing else to draw its two groups.
    #[test]
    fn the_scenario_listings_round_trip_through_the_wire() {
        let reply = QueryReplyEnvelope {
            request_id: 31,
            reply: QueryReply::ScenarioOp(Box::new(ScenarioOpReply {
                ok: true,
                files: vec!["core_sim/scenarios/dev_one.json".to_string()],
                listings: vec![
                    ScenarioListing {
                        path: "public:valley.json".to_string(),
                        name: "Valley".to_string(),
                        note: "A first run.".to_string(),
                        public: true,
                    },
                    ScenarioListing {
                        path: "core_sim/scenarios/dev_one.json".to_string(),
                        name: "dev_one".to_string(),
                        note: String::new(),
                        public: false,
                    },
                ],
                ..ScenarioOpReply::default()
            })),
        };
        let bytes = reply.encode_to_vec().expect("encode");
        assert_eq!(QueryReplyEnvelope::decode(&bytes).expect("decode"), reply);
    }

    /// **The patch's crew curve survives the envelope, question and answer both** — every field a
    /// distinct value so a transposition cannot pass.
    #[test]
    fn the_forage_crew_curve_round_trips() {
        let ask = QueryPayload::ForageCrewTake(ForageCrewTakeQuery {
            faction_id: 2,
            band_id: 9,
            x: 4,
            y: 7,
            take_species: vec!["wild_emmer".to_string()],
            kit_id: "gathering".to_string(),
            floor: 0.35,
            max_workers: 6,
            crop: "flax".to_string(),
        });
        let envelope = CommandEnvelope {
            payload: CommandPayload::Query {
                request_id: 11,
                query: ask.clone(),
            },
            correlation_id: None,
        };
        let decoded =
            CommandEnvelope::decode(&envelope.encode_to_vec().expect("encode")).expect("decode");
        assert_eq!(
            decoded.payload,
            CommandPayload::Query {
                request_id: 11,
                query: ask
            }
        );
        let reply = QueryReplyEnvelope {
            request_id: 11,
            reply: QueryReply::ForageCrewTake(ForageCrewTakeReply {
                per_crew: vec![ForageCrewTakeRow {
                    workers: 3,
                    take: 1.75,
                    keep_hands: 0.5,
                    next_rung_take: 0.6,
                    next_rung_keep_hands: 2.25,
                    next_rung_fodder: 0.4,
                    next_rung_materials: vec![MaterialPayoff {
                        material_id: "fibre".to_string(),
                        amount: 0.3,
                    }],
                }],
            }),
        };
        let bytes = reply.encode_to_vec().expect("encode");
        assert_eq!(QueryReplyEnvelope::decode(&bytes).expect("decode"), reply);
    }

    /// **The crew-take curve survives the wire, question and answer both.**
    ///
    /// Every field is given a DISTINCT value — `low < likely < high`, ascending crews, a floor that
    /// **The work party's question and answer survive the envelope on both webs** — every field a
    /// distinct, non-round value so a transposition between two of them cannot pass.
    #[test]
    fn the_work_party_forecast_round_trips_through_the_wire() {
        for source in [
            WorkPartySource::Hunt {
                herd_id: "aurochs_north".to_string(),
            },
            WorkPartySource::Forage {
                x: 17,
                y: 23,
                take_species: vec!["wild_emmer".to_string(), "hazel".to_string()],
            },
            WorkPartySource::Extract {
                x: 29,
                y: 31,
                material: "stone".to_string(),
            },
        ] {
            let payload = CommandPayload::Query {
                request_id: 77,
                query: QueryPayload::WorkPartyForecast(WorkPartyForecastQuery {
                    faction_id: 3,
                    band_id: 9_001,
                    source,
                    kit_id: "big_game".to_string(),
                    workers: 6,
                    floor: 0.375,
                }),
            };
            let envelope = CommandEnvelope {
                payload: payload.clone(),
                correlation_id: None,
            };
            let bytes = envelope.encode_to_vec().expect("encode");
            assert_eq!(
                CommandEnvelope::decode(&bytes).expect("decode").payload,
                payload
            );
        }
        let reply = QueryReplyEnvelope {
            request_id: 77,
            reply: QueryReply::WorkPartyForecast(WorkPartyForecastReply {
                posts_a_party: true,
                rate_home: 3.25,
                walk_tiles: 6,
                walk_turns: 7,
                hunters_on_the_road: 1.5,
                first_load_turn: 11,
                take_next_turn: 12.5,
                keep_hands: 1.25,
                spoiled_rate_home: 0.75,
                eaten_fraction: 0.5,
                transit_keeps_turns: 4.0,
                fodder_rate_home: 0.5,
                materials_rate_home: vec![MaterialPayoff {
                    material_id: "tobacco".to_string(),
                    amount: 0.25,
                }],
            }),
        };
        let bytes = reply.encode_to_vec().expect("encode");
        assert_eq!(QueryReplyEnvelope::decode(&bytes).expect("decode"), reply);
    }

    /// is not a round number — because the failure this guards is a transposition, and two fields
    /// that happen to carry the same number cannot detect being swapped. The proto and the Rust
    /// mirror are hand-written on both sides of a generated struct; nothing but this notices when
    /// one of them is edited and the other is not.
    #[test]
    fn the_crew_take_curve_round_trips_through_the_wire() {
        let payload = CommandPayload::Query {
            request_id: 42,
            query: QueryPayload::HuntCrewTake(HuntCrewTakeQuery {
                faction_id: 3,
                band_id: 9_001,
                herd_id: "aurochs_north".to_string(),
                kit_id: "big_game".to_string(),
                floor: 0.375,
                max_workers: 12,
                follow: true,
                assume_kit_held: true,
            }),
        };
        let envelope = CommandEnvelope {
            payload: payload.clone(),
            correlation_id: None,
        };
        let bytes = envelope.encode_to_vec().expect("encode");
        assert_eq!(
            CommandEnvelope::decode(&bytes).expect("decode").payload,
            payload
        );

        let reply = QueryReplyEnvelope {
            request_id: 42,
            reply: QueryReply::HuntCrewTake(HuntCrewTakeReply {
                per_crew: (1..=3)
                    .map(|workers| HuntCrewTakeRow {
                        workers,
                        animals_low: workers as f32 * 0.25,
                        animals_likely: workers as f32 * 0.5,
                        animals_high: workers as f32 * 0.75,
                        next_rung_animals_likely: workers as f32 * 0.4,
                        next_rung_keep_hands: 1.5,
                        keep_hands: 0.75,
                        home_animals_likely: workers as f32 * 0.3,
                        home_first_load_turn: 4,
                        home_eaten_animals_likely: workers as f32 * 0.2,
                    })
                    .collect(),
                // **Short of the crew asked about, and named** — the shape the sheet's
                // *"the rest have no spears"* rests on, so the pair has to survive the envelope
                // together with the rows.
                armed_crew: 2,
                weapon_item_id: "spears".to_string(),
            }),
        };
        let bytes = reply.encode_to_vec().expect("encode");
        assert_eq!(QueryReplyEnvelope::decode(&bytes).expect("decode"), reply);
    }

    /// **THE DEPOSIT CREW CURVE ROUND-TRIPS** (#663) — every field distinct and non-round, so a
    /// transposition between the hand-written proto and the Rust mirror is caught.
    #[test]
    fn the_deposit_crew_curve_round_trips_through_the_wire() {
        let payload = CommandPayload::Query {
            request_id: 77,
            query: QueryPayload::DepositCrewTake(DepositCrewTakeQuery {
                faction_id: 2,
                band_id: 4_321,
                x: 17,
                y: 23,
                material: "wood".to_string(),
                kit_id: "woodcutting".to_string(),
                floor: 0.625,
                max_workers: 9,
            }),
        };
        let envelope = CommandEnvelope {
            payload: payload.clone(),
            correlation_id: None,
        };
        let bytes = envelope.encode_to_vec().expect("encode");
        assert_eq!(
            CommandEnvelope::decode(&bytes).expect("decode").payload,
            payload
        );
        let reply = QueryReplyEnvelope {
            request_id: 77,
            reply: QueryReply::DepositCrewTake(DepositCrewTakeReply {
                per_crew: (1..=3)
                    .map(|workers| DepositCrewTakeRow {
                        workers,
                        take: workers as f32 * 0.6,
                        armed_workers: workers as f32 * 0.5,
                        next_rung_take: workers as f32 * 2.25,
                        keep_hands: workers as f32 * 0.2,
                    })
                    .collect(),
                held_rung: "forestry:deadfall".to_string(),
                next_rung: "forestry:felling".to_string(),
                in_range: true,
            }),
        };
        let bytes = reply.encode_to_vec().expect("encode");
        assert_eq!(QueryReplyEnvelope::decode(&bytes).expect("decode"), reply);
    }

    /// **The split rides the wire as a `BandId`**, and it has to survive the envelope intact: the
    /// command is replayed out of the log after a rollback, where an entity handle would resolve to
    /// nothing but an id still names the same band.
    #[test]
    fn split_band_round_trips_through_the_envelope() {
        let payload = CommandPayload::SplitBand {
            faction_id: 0,
            band_id: Some(9_001),
            workers: 6,
        };
        let envelope = CommandEnvelope {
            payload: payload.clone(),
            correlation_id: None,
        };
        let bytes = envelope.encode_to_vec().expect("encode");
        let decoded = CommandEnvelope::decode(&bytes).expect("decode");
        assert_eq!(decoded.payload, payload);
    }

    /// The offer slice's three wire changes survive the envelope: the `offer` flag on a shipment,
    /// the standing answer, and the answer verb with its return list.
    #[test]
    fn the_dealing_verbs_round_trip_through_the_envelope() {
        for payload in [
            CommandPayload::SendTradeExpedition {
                faction_id: 0,
                band_id: Some(7),
                party_workers: 2,
                destination_band_id: 12,
                cargo: vec![TradeCargoItem {
                    id: FOOD_CARGO_KEY.to_string(),
                    is_material: false,
                    amount: 4.0,
                }],
                kit_id: None,
                offer: true,
            },
            CommandPayload::SetAcceptOwnGifts {
                faction: 1,
                accept: false,
            },
            CommandPayload::AnswerDealing {
                faction: 1,
                dealing_id: 9,
                reply: DealingReply::Accept {
                    returned: vec![TradeCargoItem {
                        id: "hide".to_string(),
                        is_material: true,
                        amount: 1.5,
                    }],
                },
            },
            CommandPayload::AnswerDealing {
                faction: 1,
                dealing_id: 9,
                reply: DealingReply::Refuse,
            },
            CommandPayload::AnswerDealing {
                faction: 1,
                dealing_id: 9,
                reply: DealingReply::Counter {
                    give: vec![TradeCargoItem {
                        id: FOOD_CARGO_KEY.to_string(),
                        is_material: false,
                        amount: 3.0,
                    }],
                    ask: vec![TradeCargoItem {
                        id: "hide".to_string(),
                        is_material: true,
                        amount: 2.0,
                    }],
                },
            },
            CommandPayload::ProposeTrade {
                faction_id: 0,
                band_id: Some(7),
                party_workers: 3,
                destination_band_id: 12,
                give: vec![TradeCargoItem {
                    id: FOOD_CARGO_KEY.to_string(),
                    is_material: false,
                    amount: 4.0,
                }],
                ask: Vec::new(),
            },
            CommandPayload::SendExpedition {
                faction_id: 0,
                band_id: Some(7),
                party_workers: 2,
                target_x: 5,
                target_y: 6,
                kit_id: None,
                pack: vec![TradeCargoItem {
                    id: FOOD_CARGO_KEY.to_string(),
                    is_material: false,
                    amount: 2.0,
                }],
                strangers: StrangersKind::Offer,
                follow_unit: Some(9),
            },
        ] {
            let envelope = CommandEnvelope {
                payload: payload.clone(),
                correlation_id: None,
            };
            let bytes = envelope.encode_to_vec().expect("encode");
            let decoded = CommandEnvelope::decode(&bytes).expect("decode");
            assert_eq!(decoded.payload, payload);
        }
    }

    /// **The treaty verbs survive the envelope**: the terms (flags and bundles, each bundle's two
    /// legs), the per-people hospitality override, and a treaty counter's terms.
    #[test]
    fn the_treaty_verbs_round_trip_through_the_envelope() {
        let terms = TreatyTermsRequest {
            road_rights: true,
            hospitality: false,
            bundles: vec![BundleRequest {
                give: vec![TradeCargoItem {
                    id: FOOD_CARGO_KEY.to_string(),
                    is_material: false,
                    amount: 4.0,
                }],
                ask: vec![TradeCargoItem {
                    id: "hide".to_string(),
                    is_material: true,
                    amount: 1.0,
                }],
            }],
        };
        for payload in [
            CommandPayload::ProposeTreaty {
                faction_id: 0,
                band_id: Some(7),
                destination_band_id: 12,
                terms: terms.clone(),
            },
            CommandPayload::SendEnvoy {
                faction_id: 0,
                band_id: Some(7),
                party_workers: 3,
                destination_band_id: 12,
                terms: terms.clone(),
            },
            CommandPayload::EndTreaty {
                faction: 0,
                other_faction: 2,
            },
            CommandPayload::SetHospitality {
                faction: 0,
                open: false,
                other_faction: Some(2),
            },
            CommandPayload::SetHospitality {
                faction: 0,
                open: true,
                other_faction: None,
            },
            CommandPayload::AnswerDealing {
                faction: 1,
                dealing_id: 9,
                reply: DealingReply::CounterTerms { terms },
            },
        ] {
            let envelope = CommandEnvelope {
                payload: payload.clone(),
                correlation_id: None,
            };
            let bytes = envelope.encode_to_vec().expect("encode");
            assert_eq!(
                CommandEnvelope::decode(&bytes).expect("decode").payload,
                payload
            );
        }
    }

    /// **The warn-off verbs survive the envelope**: both kinds of source, an envoy's party size, a
    /// stay offer's turns and goods, peace with goods, and the pay-to-stay counter.
    #[test]
    fn the_warn_off_verbs_round_trip_through_the_envelope() {
        let goods = vec![TradeCargoItem {
            id: FOOD_CARGO_KEY.to_string(),
            is_material: false,
            amount: 4.0,
        }];
        for payload in [
            CommandPayload::DemandLeave {
                faction_id: 0,
                band_id: Some(7),
                destination_band_id: 12,
                source: DealingSource::Tile { x: 3, y: 4 },
                envoy_workers: None,
            },
            CommandPayload::DemandLeave {
                faction_id: 0,
                band_id: None,
                destination_band_id: 12,
                source: DealingSource::Herd {
                    id: "herd-1".to_string(),
                },
                envoy_workers: Some(2),
            },
            CommandPayload::OfferStay {
                faction_id: 1,
                band_id: Some(8),
                destination_band_id: 3,
                source: DealingSource::Tile { x: 0, y: 0 },
                turns: 20,
                pay: goods.clone(),
                envoy_workers: Some(2),
            },
            CommandPayload::ProposePeace {
                faction_id: 1,
                band_id: Some(8),
                destination_band_id: 3,
                envoy_workers: Some(2),
                give: goods.clone(),
            },
            CommandPayload::AnswerDealing {
                faction: 1,
                dealing_id: 9,
                reply: DealingReply::CounterStay {
                    turns: 12,
                    pay: goods,
                },
            },
        ] {
            let envelope = CommandEnvelope {
                payload: payload.clone(),
                correlation_id: None,
            };
            let bytes = envelope.encode_to_vec().expect("encode");
            assert_eq!(
                CommandEnvelope::decode(&bytes).expect("decode").payload,
                payload
            );
        }
    }

    /// The three save verbs survive the envelope, `request_id` and all — a reply that could not be
    /// correlated is a reply the client cannot show.
    #[test]
    fn the_save_verbs_round_trip_through_the_envelope() {
        for payload in [
            CommandPayload::SaveGame {
                request_id: 11,
                slot: "Second Age 12".to_string(),
            },
            CommandPayload::LoadGame {
                request_id: 12,
                slot: "autosave".to_string(),
            },
            CommandPayload::DeleteSave {
                request_id: 13,
                slot: "old-one".to_string(),
            },
            CommandPayload::LoadScenario {
                request_id: 14,
                path: "/abs/scenario.json".to_string(),
            },
            CommandPayload::ListScenarios { request_id: 15 },
            CommandPayload::ReadScenario {
                request_id: 16,
                path: "core_sim/scenarios/a.json".to_string(),
            },
            CommandPayload::WriteScenario {
                request_id: 17,
                path: "core_sim/scenarios/a.json".to_string(),
                text: "{\n  \"name\": \"a\"\n}\n".to_string(),
            },
            CommandPayload::ExportScenario {
                request_id: 18,
                path: "out.json".to_string(),
            },
            CommandPayload::WarriorSettings {
                faction_id: 1,
                band_id: 7,
                defence_share: Some(0.6),
                militia: Some(12),
                pursue: Some(true),
                front: Some("wear_down".to_string()),
            },
            CommandPayload::WarriorSettings {
                faction_id: 1,
                band_id: 7,
                defence_share: None,
                militia: None,
                pursue: Some(false),
                front: None,
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::New { parent: 3 },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::WarParty {
                    band_id: 7,
                    count: 5,
                    target_band: 9,
                    target_unit: 0,
                    food_turns: Some(4),
                    source: Some(DealingSource::Herd {
                        id: "herd-3".to_string(),
                    }),
                },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::WarParty {
                    band_id: 7,
                    count: 5,
                    target_band: 0,
                    target_unit: 17,
                    food_turns: None,
                    source: None,
                },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::Resize {
                    unit: 4,
                    warriors: 9,
                },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::Disband { unit: 4 },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::Rename {
                    unit: 4,
                    name: String::new(),
                },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::Orders {
                    unit: 4,
                    follow: false,
                    defence_share: Some(0.25),
                    front: Some("wear_down".to_string()),
                    pursue: Some(false),
                },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::Orders {
                    unit: 4,
                    follow: true,
                    defence_share: None,
                    front: None,
                    pursue: None,
                },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::Request {
                    unit: 4,
                    item: "spear".to_string(),
                    count: Some(5),
                },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::Request {
                    unit: 4,
                    item: "spear".to_string(),
                    count: None,
                },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::Move { unit: 4, parent: 2 },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::Station { unit: 4, band: 3 },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::Headquarters {
                    unit: 4,
                    target: HeadquartersTarget::At { x: 0, y: 7 },
                },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::Headquarters {
                    unit: 4,
                    target: HeadquartersTarget::Band(0),
                },
            },
            CommandPayload::AssignLeader {
                faction_id: 1,
                leader_id: 2,
                target: LeaderPostTarget::Unit(4),
                fill: Some(3),
            },
            CommandPayload::BattleOrder {
                faction_id: 1,
                band_id: 7,
                group: "army".to_string(),
                order: "regroup".to_string(),
                pursue: None,
                front: Some("strike_hard".to_string()),
                unit: None,
            },
            CommandPayload::BattleOrder {
                faction_id: 1,
                band_id: 7,
                group: "unit".to_string(),
                order: "retreat".to_string(),
                pursue: None,
                front: None,
                unit: Some(9),
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::March {
                    unit: 4,
                    target_band: 12,
                    food_turns: Some(6),
                    muster: Some((3, 0)),
                    source: Some(DealingSource::Tile { x: 5, y: 6 }),
                },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::Source {
                    unit: 4,
                    order: "take".to_string(),
                    band: Some(9),
                },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::Attack {
                    unit: 4,
                    enemy_unit: 17,
                    muster: None,
                },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::Attack {
                    unit: 4,
                    enemy_unit: 17,
                    muster: Some((5, 6)),
                },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::MusterAdd {
                    x: 0,
                    y: 7,
                    name: "Ford camp".to_string(),
                },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::MusterRename {
                    id: 2,
                    name: "North ford".to_string(),
                },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::MusterRemove { id: 2 },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::MusterDefault { id: Some(2) },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::MusterDefault { id: None },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::Recall { unit: 4 },
            },
            CommandPayload::UnitOrder {
                faction_id: 1,
                action: UnitOrderAction::Victory {
                    unit: 4,
                    order: "raze".to_string(),
                },
            },
        ] {
            let envelope = CommandEnvelope {
                payload: payload.clone(),
                correlation_id: None,
            };
            let bytes = envelope.encode_to_vec().expect("encode");
            assert_eq!(
                CommandEnvelope::decode(&bytes).expect("decode").payload,
                payload
            );
        }
    }

    /// **A seat claim and its answer both survive the wire.**
    ///
    /// Asserted on the encoded frame in both directions because the claim is the ONE handshake that
    /// decides which faction a connection may command: a `faction_id` that did not survive would
    /// seat the connection somewhere else, and a refusal token that did not survive would read as a
    /// claim that succeeded.
    #[test]
    fn a_seat_claim_and_its_answer_round_trip_through_the_wire() {
        let payload = CommandPayload::ClaimSeat {
            request_id: 71,
            faction_id: 1,
            ai: true,
        };
        let envelope = CommandEnvelope {
            payload: payload.clone(),
            correlation_id: None,
        };
        let bytes = envelope.encode_to_vec().expect("encode");
        assert_eq!(
            CommandEnvelope::decode(&bytes).expect("decode").payload,
            payload
        );

        for reply in [
            QueryReply::SeatClaim(SeatClaimReply {
                ok: true,
                faction_id: 1,
                error: String::new(),
                seat_token: 4,
            }),
            QueryReply::SeatClaim(SeatClaimReply {
                ok: false,
                faction_id: 1,
                error: seat_error::SEAT_OCCUPIED.to_string(),
                seat_token: 0,
            }),
        ] {
            let answer = QueryReplyEnvelope {
                request_id: 71,
                reply,
            };
            let bytes = answer.encode_to_vec().expect("the reply encodes");
            assert_eq!(
                QueryReplyEnvelope::decode(&bytes).expect("the reply decodes"),
                answer
            );
        }
    }

    /// ⛔ **THE OPENING LOADOUT SURVIVES THE ENVELOPE, BOTH REPEATED HALVES INTACT.**
    ///
    /// It is world-mutating, so it is replayed out of the command log after a rollback — and a
    /// loadout that came back with one line dropped would re-outfit the band differently from the
    /// world being reproduced, silently.
    #[test]
    fn the_opening_loadout_round_trips_through_the_envelope() {
        let payload = CommandPayload::SetStartingLoadout {
            faction_id: 0,
            band_id: 7,
            kits: vec![
                StartingKitAllocation {
                    kit_id: "big_game".to_string(),
                    count: 6,
                },
                StartingKitAllocation {
                    kit_id: "trapping".to_string(),
                    count: 3,
                },
            ],
            materials: vec![
                StartingMaterialAllocation {
                    material_id: "bone".to_string(),
                    units: 3,
                },
                StartingMaterialAllocation {
                    material_id: "fibre".to_string(),
                    units: 17,
                },
            ],
        };
        let envelope = CommandEnvelope {
            payload: payload.clone(),
            correlation_id: None,
        };
        let bytes = envelope.encode_to_vec().expect("encode");
        assert_eq!(
            CommandEnvelope::decode(&bytes).expect("decode").payload,
            payload
        );
    }

    /// **Archetype counts and the capacity rows survive the wire**, in catalog order, with the
    /// listed-vs-unlisted distinction intact (an empty list is not a list of zeros).
    #[test]
    fn archetype_counts_and_capacity_rows_round_trip() {
        for counts in [
            Vec::new(),
            vec![
                ArchetypeCount {
                    id: "major".to_string(),
                    count: 2,
                },
                ArchetypeCount {
                    id: "minor".to_string(),
                    count: 0,
                },
            ],
        ] {
            let payload = CommandPayload::NewGame {
                preset_id: "earthlike".to_string(),
                width: 80,
                height: 52,
                seed: 9,
                profile_id: "late_forager_tribe".to_string(),
                archetype_counts: counts,
            };
            let envelope = CommandEnvelope {
                payload: payload.clone(),
                correlation_id: None,
            };
            let bytes = envelope.encode_to_vec().expect("encode");
            assert_eq!(
                CommandEnvelope::decode(&bytes).expect("decode").payload,
                payload
            );
        }

        let query = CommandPayload::Query {
            request_id: 5,
            query: QueryPayload::FactionCapacity(FactionCapacityQuery {
                width: 80,
                height: 52,
                profile_id: "late_forager_tribe".to_string(),
            }),
        };
        let bytes = CommandEnvelope {
            payload: query.clone(),
            correlation_id: None,
        }
        .encode_to_vec()
        .expect("encode");
        assert_eq!(
            CommandEnvelope::decode(&bytes).expect("decode").payload,
            query
        );

        let answer = QueryReplyEnvelope {
            request_id: 5,
            reply: QueryReply::FactionCapacity(FactionCapacityReply {
                archetypes: vec![
                    ArchetypeCapacity {
                        id: "major".to_string(),
                        display_label: "Rivals".to_string(),
                        site_count: 7,
                        default_count: 4,
                    },
                    ArchetypeCapacity {
                        id: "minor".to_string(),
                        display_label: "Minor peoples".to_string(),
                        site_count: 46,
                        default_count: 21,
                    },
                ],
            }),
        };
        let bytes = answer.encode_to_vec().expect("the reply encodes");
        assert_eq!(
            QueryReplyEnvelope::decode(&bytes).expect("the reply decodes"),
            answer
        );
    }

    /// The slot listing is a QUERY — it mutates nothing, and it is the one save operation that is
    /// therefore not a command.
    #[test]
    fn the_slot_listing_round_trips_as_a_query() {
        let payload = CommandPayload::Query {
            request_id: 21,
            query: QueryPayload::ListSaves,
        };
        let envelope = CommandEnvelope {
            payload: payload.clone(),
            correlation_id: None,
        };
        let bytes = envelope.encode_to_vec().expect("encode");
        assert_eq!(
            CommandEnvelope::decode(&bytes).expect("decode").payload,
            payload
        );
    }

    #[test]
    fn a_slot_list_reply_round_trips_through_the_wire() {
        let reply = QueryReplyEnvelope {
            request_id: 31,
            reply: QueryReply::ListSaves(vec![SaveSlotInfo {
                slot: "Second Age 12".to_string(),
                turn: 140,
                campaign_title: "The Long Winter".to_string(),
                map_preset_id: "earthlike".to_string(),
                width: 160,
                height: 104,
                world_seed: 0xDEAD_BEEF,
                start_profile_id: "late_forager_tribe".to_string(),
                size_bytes: 1_257_874,
                modified_unix_seconds: 1_700_000_000,
            }]),
        };
        let bytes = reply.encode_to_vec().expect("encode");
        assert_eq!(QueryReplyEnvelope::decode(&bytes).expect("decode"), reply);
    }

    /// **The drift warning survives the wire naming files, and `Builtin` does not collapse into
    /// `File`.** Those are different facts about where a world's tuning came from, and a client that
    /// received them as one could not tell a shipped config appearing from one being edited.
    #[test]
    fn a_config_drift_warning_round_trips_with_its_kinds_intact() {
        let reply = QueryReplyEnvelope {
            request_id: 41,
            reply: QueryReply::SaveOp(SaveOpReply {
                ok: true,
                slot: "before_tuning".to_string(),
                error: String::new(),
                config_drift: vec![
                    ConfigDriftEntry {
                        file_name: "fauna_config.json".to_string(),
                        saved: ConfigDigestKind::File,
                        live: ConfigDigestKind::File,
                    },
                    ConfigDriftEntry {
                        file_name: "recipes.json".to_string(),
                        saved: ConfigDigestKind::Builtin,
                        live: ConfigDigestKind::File,
                    },
                    ConfigDriftEntry {
                        file_name: "only_in_save.json".to_string(),
                        saved: ConfigDigestKind::File,
                        live: ConfigDigestKind::Absent,
                    },
                ],
            }),
        };
        let bytes = reply.encode_to_vec().expect("encode");
        assert_eq!(QueryReplyEnvelope::decode(&bytes).expect("decode"), reply);
    }

    /// A refusal carries its token, and no drift — drift is a load-only, success-only field.
    #[test]
    fn a_refused_save_round_trips_with_its_token() {
        let reply = QueryReplyEnvelope {
            request_id: 51,
            reply: QueryReply::SaveOp(SaveOpReply {
                ok: false,
                slot: AUTOSAVE_SLOT.to_string(),
                error: save_error::RESERVED_SLOT.to_string(),
                config_drift: Vec::new(),
            }),
        };
        let bytes = reply.encode_to_vec().expect("encode");
        assert_eq!(QueryReplyEnvelope::decode(&bytes).expect("decode"), reply);
    }

    /// `0` is the protobuf default, so an unset `kind` field decodes as UNSPECIFIED. Accepting it
    /// would silently retune whichever config happened to be first in the table.
    #[test]
    fn an_unspecified_config_override_kind_is_rejected() {
        let envelope = pb::CommandEnvelope {
            correlation_id: None,
            command: Some(pb::command_envelope::Command::SetConfigOverride(
                pb::SetConfigOverrideCommand {
                    kind: pb::ConfigOverrideKind::Unspecified as i32,
                    patch_json: "{}".to_string(),
                },
            )),
        };
        let mut bytes = Vec::new();
        prost::Message::encode(&envelope, &mut bytes).expect("encode");
        assert!(matches!(
            CommandEnvelope::decode(&bytes),
            Err(CommandDecodeError::InvalidEnum {
                field: "ConfigOverrideKind",
                ..
            })
        ));
    }
}
