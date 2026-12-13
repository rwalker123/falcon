//! The combat subsystem — a first-class, DRY/SOLID fight resolver behind one stable seam.
//!
//! **A predator encounter, a dangerous hunt, and (one day) a TOE-vs-TOE battle are all just a
//! *fight*.** So the casualty math does not live in the hunt path as a bespoke formula — it lives
//! here, and the hunt/predator code is a thin adapter that builds a [`FightPayload`], calls
//! [`resolve_fight`], and applies the [`FightOutcome`]. Design: `docs/plan_predators.md`.
//!
//! **Dependency inversion is one-way: fauna/labor/population → combat, never back.** This module
//! imports NOTHING from those domains. Combat owns the *algorithm* and its neutral types
//! ([`CombatStats`]); domains adapt *into* it (fauna embeds `CombatStats` on its species table, the
//! creatures roster holds the base human's), so a new combatant kind (barbarians, armies, mechs) is
//! a new *adapter*, never an edit to combat.
//!
//! [`resolve_fight`] is a **pure function of its payload** (deterministic and rollback-safe: any
//! randomness is drawn from [`FightPayload::seed`], never from a shared stream). Its internals stay a
//! deliberate *placeholder* in the parts this arc did not need — ranged pre-phase, terrain cover,
//! morale/break — so those land as a body change with every caller in place.
//!
//! **One roll for every fight** (`docs/plan_battles.md` → "the roll, close combat, the front"): a
//! blow lands with chance `attack / (attack + defense)` times the attacker's `landing` multiplier,
//! lands for [`blow_damage`], and a landed blow may be a *lucky* one that downs its target outright.
//! How many blows can reach a target at once is **close combat** ([`blows_reaching`]) — a crowd cap
//! that a big attacking party cannot get past. There is no gate: a weak attacker is not refused, it
//! simply lands rarely and almost never gets lucky, which is the whole of why eight hundred
//! bare-handed people cannot kill a mammoth (the lucky chance is `(damage / durability)^steepness`).

use rand::{rngs::SmallRng, Rng, SeedableRng};
use serde::{Deserialize, Serialize};

/// **Which range band a unit fights in** — combat's neutral range type, persisted-enum convention
/// (`as_str` / `from_key`, default [`RangeBand::Melee`]). Artillery is `Ranged` (lethal at distance,
/// near-useless up close); a wolf or a spearman is `Melee`. **Accepted but ignored by the placeholder
/// resolver** — reserved for the ranged pre-phase the real resolver will add.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum RangeBand {
    /// Fights up close. The default.
    #[default]
    Melee,
    /// Strikes at distance.
    Ranged,
}

impl RangeBand {
    /// Stable string key (the JSON spelling and any future snapshot field).
    pub fn as_str(&self) -> &'static str {
        match self {
            RangeBand::Melee => "melee",
            RangeBand::Ranged => "ranged",
        }
    }

    /// Parse the stable key back (inverse of [`RangeBand::as_str`]); unknown/empty → [`RangeBand::Melee`].
    pub fn from_key(key: &str) -> Self {
        match key {
            "ranged" => RangeBand::Ranged,
            _ => RangeBand::Melee,
        }
    }
}

/// **Combat's OWN neutral per-unit stat type.** The *same* struct describes a wolf's body and a
/// human's — that is the DRY core (`docs/plan_predators.md` "a wolf and a human are the same
/// combatant"). Domains adapt into it: [`crate::fauna_config::SpeciesDef`] embeds it, the creatures
/// roster ([`crate::creatures_config`]) holds the base human's. This is per-unit-type **data**, never
/// an aggregate outcome-power — combat is never handed "this side has power N".
///
/// `#[serde(default)]` on the struct fills any omitted field from [`CombatStats::default`], so a
/// partial JSON block (`{ "attack": 4.0, "defense": 6.0 }`) reads its `range` as `Melee`, and an
/// entirely-omitted `combat` field on a species reads the harmless default.
#[derive(Debug, Clone, Copy, PartialEq, Deserialize)]
#[serde(default)]
pub struct CombatStats {
    /// Offensive / retaliation power when a fight happens. Default `0.0` — most prey just runs, so a
    /// hunt is harmless.
    pub attack: f32,
    /// **How hard this body is to hit** — the denominator share of the roll
    /// `attack / (attack + defense)` (`docs/plan_battles.md`): a high `defense` lowers every
    /// attacker's chance to land but never to zero. Also a
    /// denominator in the kill/wound split (higher defense → more wounded, fewer killed — the
    /// equip-to-shift-severity lever). Default `1.0`; `0` is legal and means *no protection at all*
    /// (a rabbit).
    ///
    /// **`defense` and [`CombatStats::durability`] blur easily and must not**: defense is whether a
    /// hit counts, durability is how many counting hits it takes.
    pub defense: f32,
    /// **How much damage the unit soaks before it goes down** — the §4.2 attrition denominator, so
    /// `units_down = damage / durability`. Default `1.0`.
    ///
    /// **Authored, never derived from body mass.** Durability is a defensive *strategy* and plenty of
    /// creatures do not use it: a gazelle is not one-third of a deer's toughness, it is not tough at
    /// all — it survives by not being there (`wariness`). Boar and seal are the same body mass and the
    /// boar is nearly twice as durable; a wolf is lighter than a wild sheep and tougher than one.
    /// Deriving it would have destroyed exactly that.
    ///
    /// **Excess damage spills to the next unit in the contingent**, because the division is
    /// continuous: 20 damage into 2-durability rabbits brings down ten of them, and the number rises
    /// on its own when the party's weapon improves. No creature carries a "how many of these per turn"
    /// figure.
    pub durability: f32,
    /// Which range band the unit fights in. Default [`RangeBand::Melee`].
    pub range: RangeBand,
    /// **The probability this combatant breaks off when contact is made** — engaged, then gone before
    /// the fight resolves (`docs/plan_hunt_through_combat.md` §3). `0.0..1.0`.
    ///
    /// **It is not a hunting concept**, which is why it lives here and not on
    /// [`crate::fauna_config::SpeciesDef`]. Shocked troops break on contact by the same mechanism;
    /// the only difference between an animal and a soldier is how the value is *maintained* —
    /// authored and **static** per species, **dynamic** from morale for troops — never what it means.
    /// Modelled as *"how many you can get near"* it would have been a hunt-only invention needing its
    /// own justification; as *"who stays when it starts"* it is one field serving both.
    ///
    /// **Default `0.0` is an exact identity, not a roll with probability zero**: no draw is made and
    /// no randomness is consumed, which is what lets this ship inert and keeps every existing yield
    /// test pinning the numbers it pins today. See [`crate::fauna::animals_that_stay`].
    pub wariness: f32,
    /// **How many of this unit can fight ONE target at full strength** in close combat — the first
    /// bend of the crowd curve ([`blows_reaching`]). A wolf pack closes four to a target; a spear
    /// line fits two. Past it each further attacker is worth `(1 - crowd_falloff)` more steeply
    /// than the one before, up to [`CombatTuning::close_combat_max`]. Default `1.0`.
    pub full_strength: f32,
    /// **How fast a crowd round one target loses its worth** once `full_strength` is passed:
    /// attacker `full_strength + j` swings with weight `(1 - crowd_falloff)^j`. `0.0..=1.0` —
    /// `0` is no loss at all (every attacker up to the cap is full strength), `1` is nobody past
    /// `full_strength` fights (clubs are steep: a club swung in a crowd hits a friend). Default `0.0`.
    pub crowd_falloff: f32,
    /// **How big the body is**, in biomass units (~15 lb each) - what [`size_factor`] scales the
    /// close-combat crowd by when this body is the TARGET. `0` (the default) states no size and is
    /// read as person-sized, so a hand-built fixture is neutral. A species' value is stamped from
    /// its `body_mass`; the person's is authored in `creatures.json`.
    pub body_mass: f32,
}

impl Default for CombatStats {
    fn default() -> Self {
        Self {
            attack: 0.0,
            defense: 1.0,
            durability: 1.0,
            range: RangeBand::Melee,
            wariness: 0.0,
            full_strength: DEFAULT_FULL_STRENGTH,
            crowd_falloff: DEFAULT_CROWD_FALLOFF,
            body_mass: UNSTATED_BODY_MASS,
        }
    }
}

/// A body that states no `body_mass` - read as person-sized by [`size_factor`].
pub(crate) const UNSTATED_BODY_MASS: f32 = 0.0;

/// **The close-combat size factor of `target`** - `(target.body_mass / person_body_mass)^(1/3)`:
/// the ring round a body grows with its length, the cube root of its mass. A person (and any body
/// that states no mass) is `1`, so battles between people keep the authored crowd numbers; a mammoth
/// is about `4.3`, a rabbit well under `1`. **The one place the size scaling is computed** - the
/// fight, the per-hunter rate and every forecast read it through [`blows_reaching`].
pub fn size_factor(target: &CombatStats, tuning: &CombatTuning) -> f32 {
    if target.body_mass <= UNSTATED_BODY_MASS || tuning.person_body_mass <= 0.0 {
        return NEUTRAL_SIZE;
    }
    (target.body_mass / tuning.person_body_mass).cbrt()
}

/// A person-sized target - [`size_factor`]'s identity.
pub const NEUTRAL_SIZE: f32 = 1.0;

/// A unit with no authored crowd shape fights one target at a time at full strength.
pub(crate) const DEFAULT_FULL_STRENGTH: f32 = 1.0;
/// A unit with no authored crowd shape loses nothing to a crowd up to the cap.
pub(crate) const DEFAULT_CROWD_FALLOFF: f32 = 0.0;

/// **Whether a force started the fight, was jumped, or is holding.** Accepted but ignored by the
/// placeholder resolver — reserved for ambush/surprise modifiers the real resolver will add.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Posture {
    /// Started the fight (the hunting party; a raiding predator).
    Aggressor,
    /// Fighting back on its own ground (the hunted animal; a raided band).
    Defender,
    /// Caught by surprise.
    Ambushed,
}

/// Maps a side back to its band / herd / faction. Combat is agnostic to what it is; the caller owns
/// the mapping (a `u64` it can turn back into an entity or a herd id).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct ForceId(pub u64);

/// Maps a block of casualties back to *what* took them — a species display name, or `"person"`. Kept
/// an owned `String` so an adapter can key results straight back to a herd or a cohort bracket.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct ContingentId(pub String);

impl ContingentId {
    /// Borrow the underlying key.
    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl From<&str> for ContingentId {
    fn from(value: &str) -> Self {
        ContingentId(value.to_string())
    }
}

/// **A block of like units fighting the same way** — the COMPOSITION, never a scalar. Humans: a squad
/// with one loadout. Animals: the herd's fighting stock. Combat reads these and does all the
/// aggregation itself.
#[derive(Debug, Clone)]
pub struct Contingent {
    /// Maps this block's casualties back (species, or role+equipment).
    pub kind: ContingentId,
    /// Operators present — the attrition quantum. Fractional, because the sim's population brackets
    /// are fractional `Scalar`s.
    pub count: f32,
    /// Per-UNIT stats, composed by the domain adapter (`intrinsic ⊕ equipment`).
    pub profile: CombatStats,
    /// **The multiplier on this contingent's chance to land a blow** — the one seam where order
    /// share, skill, tiredness and surprise enter a fight. `1.0` is neutral; the roll is
    /// `attack / (attack + defense) × landing`, clamped to a probability. A modifier that is not a
    /// property of the weapon or the body (a tired line, a surprised one, a front order) is a
    /// `landing` value and never a second hit formula.
    pub landing: f32,
    /// **How many of this contingent's bodies can be reached** by an enemy this round — the targets
    /// close combat crowds attackers round. `count` when everyone is in the fight (every hunt); the
    /// battle layer supplies a smaller number when only part of a group is on the front. Never more
    /// than `count`.
    pub engaged: f32,
}

impl Contingent {
    /// A contingent with every body engaged and a neutral landing multiplier — what every hunt
    /// fields, and the base the battle layer adjusts.
    pub fn new(kind: ContingentId, count: f32, profile: CombatStats) -> Self {
        Self {
            kind,
            count,
            profile,
            landing: NEUTRAL_LANDING,
            engaged: count,
        }
    }
}

/// [`Contingent::landing`]'s neutral value.
pub const NEUTRAL_LANDING: f32 = 1.0;

/// One side of a fight, described as a composition of [`Contingent`]s. Combat owns the aggregation,
/// range-phasing and attrition — the caller never pre-computes an aggregate power.
#[derive(Debug, Clone)]
pub struct Force {
    /// Maps the side back to its band / herd / faction.
    pub id: ForceId,
    /// Started it / holding / jumped. Accepted, ignored by the placeholder resolver.
    pub posture: Posture,
    /// The composition — one or more blocks of like units.
    pub contingents: Vec<Contingent>,
}

/// A hex in play. **Accepted, ignored by the placeholder resolver** — reserved for terrain cover the
/// real resolver will read. Structured now so adding it later is not a contract change.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TerrainContext {
    /// The hex coordinate this context describes.
    pub hex: (u32, u32),
}

/// Everything combat needs to resolve one fight. `sides` is `>= 2` (today exactly 2); combat is
/// agnostic to what they are.
#[derive(Debug, Clone)]
pub struct FightPayload {
    /// The forces present, each a composition of contingents.
    pub sides: Vec<Force>,
    /// The hexes in play — accepted, ignored by the placeholder resolver.
    pub terrain: Vec<TerrainContext>,
    /// Caller-supplied, hasher-independent → rollback-stable. **Reserved for future variance; the
    /// placeholder resolver does not read it** (it is pure arithmetic, no RNG). Passed as a real value
    /// so the seam is ready the day variance lands.
    pub seed: u64,
}

/// Per-contingent casualties, keyed `(ForceId, ContingentId)` so the caller maps them back.
#[derive(Debug, Clone, PartialEq)]
pub struct ContingentResult {
    /// The side these casualties belong to.
    pub force: ForceId,
    /// The contingent (species / role) these casualties belong to.
    pub kind: ContingentId,
    /// **Permanent** losses — removed at the population `death_fraction` seam.
    pub killed: f32,
    /// **Recoverable** losses — survive at reduced capacity while they heal. Modelled from day one so
    /// the real recovery slice is purely additive.
    pub wounded: f32,
    /// **How much damage landed on this contingent this turn** — after [`CombatTuning::lethality`]
    /// and before the division by `durability`, so it is the raw *flow* rather than a body count.
    ///
    /// It exists because a fight that spans turns has to bank what did not finish a body
    /// ([`DamageLedger`]), and only the resolver knows how much that was: `killed + wounded` has
    /// already been through the division **and** the clamp to `count`, so it cannot be inverted.
    pub damage_dealt: f32,
    /// **How many strikes this contingent LANDED on the enemy** — the count
    /// [`landed_strikes`] already drew, handed back instead of discarded.
    ///
    /// > **It faces the other way from every field above it, and that is deliberate.** `killed`,
    /// > `wounded` and `damage_dealt` are what happened *to* this contingent; this is what it
    /// > *did*. Equipment wears on the swing, so the count a wear charge needs has to be attributed
    /// > to the **striker**, and the striker is the only one who can be charged for it — a row that
    /// > reported strikes *received* would make a bare-handed run pay for the spears beside it.
    ///
    /// Zero for a contingent whose `attack` never cleared its target's `defense`: the gate skips the
    /// pairing before a strike is drawn, so a run that could not hurt the quarry did not swing at it.
    pub strikes_landed: f32,
}

/// The result of one fight: per-contingent casualties, who won, and whether the loser withdrew.
#[derive(Debug, Clone, PartialEq)]
pub struct FightOutcome {
    /// Per-contingent casualties, keyed `(force, kind)`.
    pub results: Vec<ContingentResult>,
    /// The side with strictly-higher power; `None` on a tie.
    pub victor: Option<ForceId>,
    /// The loser withdrew (yield forfeited) rather than being annihilated — true iff the loser's
    /// losses exceed [`CombatTuning::disengage_fraction`] of its headcount.
    pub disengaged: bool,
}

/// **Resolver tuning** — the severity constants the placeholder resolver reads, kept out of the
/// creature-identity data (`docs/plan_predators.md`: `combat_config.json` is resolver tuning, not
/// creature identity). Held here as combat's own type so [`resolve_fight`] stays a pure function
/// testable without a Bevy world; [`crate::combat_config`] loads it from JSON.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CombatTuning {
    /// Scales every side's total losses. `1.0` is the shipped anchor.
    pub lethality: f32,
    /// A loser whose losses exceed this fraction of its headcount is driven off (`disengaged`) rather
    /// than annihilated. `0.5` is the shipped anchor.
    pub disengage_fraction: f32,
    /// **The most attackers that can fight ONE target at once** in close combat — the hard cap on
    /// the crowd curve ([`blows_reaching`]). Each weapon and species adds its own
    /// `full_strength` / `crowd_falloff` shape *under* this cap; the cap is the world's, the shape is
    /// the weapon's. Ships **4**: round one body there is room for four, however many want in.
    pub close_combat_max: f32,
    /// **The person's `body_mass`** - the reference [`size_factor`] measures a target against, so
    /// `close_combat_max` and every `full_strength` are the numbers for a person-sized target and
    /// grow with the cube root of a bigger body's mass. Mirrors `creatures.json`'s person
    /// (`DEFAULT_PERSON_BODY_MASS`, pinned equal by a test there).
    pub person_body_mass: f32,
    /// **The least a crew's expected take per hunter per turn must be - in FOOD - for the staffing
    /// readouts to plan around it** (`fauna::crew_worth_planning`). The roll gives every pairing a
    /// chance, so a bare hand on a boar is not forbidden, only worthless: this is where "worthless"
    /// starts. Below it the auto-hunt does not send the crew and the kit picker does not count the
    /// hand as armed; the player can still send it. Opens at **0.02** - bare hands on a boar take
    /// about `0.012` and fall under it.
    pub min_viable_take: f32,
    /// **How steeply the lucky blow climbs with the blow's weight against the target's
    /// `durability`** — a landed blow downs its target outright with chance
    /// `min(1, (blow_damage / durability)^lucky_steepness)`. `1` is linear; higher keeps a light
    /// blow from ever being lucky against a heavy body. Opens at **2** and applies to every fight,
    /// hunts and battles alike.
    pub lucky_steepness: f32,
    /// **How much of its own `durability` a wounded body knits back per turn OUT OF CONTACT** — the
    /// decay half of [`DamageLedger`], as a share of `durability` rather than of the banked damage.
    ///
    /// Linear in `durability`, deliberately: a geometric decay of the *bank* never reaches zero, so a
    /// mammoth would carry a sliver of a hunt forever and "something eventually clears it" could not
    /// be pinned. This shape empties the ledger in exactly `ceil(1 / rate)` idle turns whatever it
    /// held. Ships **0.2** — five quiet turns and the animal is whole again.
    ///
    /// **It only applies out of contact** (see [`DamageLedger::recover`]). Healing every turn
    /// regardless would make `hunters × effective_attack > rate × durability` a *second* absolute
    /// threshold, which is exactly the shape the accumulator exists to remove.
    pub wound_recovery_rate: f32,
    /// **Whether this side's attack rolls are DRAWN or read off the distribution** — see
    /// [`StrikeDraw`]. A live fight is [`StrikeDraw::Seeded`]; a forecast is
    /// [`StrikeDraw::Quantile`], because a projection has no event seed to draw with.
    pub draw: StrikeDraw,
}

/// **How a fight resolves the per-unit attack roll of `docs/plan_hunt_through_combat.md` §4.7** —
/// the one place the model's variance is either *drawn* or *read off its own distribution*.
///
/// # Why a forecast cannot simply pass a seed
///
/// [`crate::fauna::retreat_seed`] is composed from `(map_seed, tick, herd, party)` and a projection
/// is projecting into ticks that have not happened, so it cannot name the tick the live fight will
/// draw with — a forecast that guessed one would report a *different* roll from the take with
/// exactly the same confidence (§6.4). So a forecast makes **no draw at all** and reads the binomial
/// analytically instead, which is what lets `forecast == actual` be restated as a claim about the
/// distribution rather than abandoned.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum StrikeDraw {
    /// **A live fight**: draw each unit's attack from the fight's own per-event stream
    /// ([`FightPayload::seed`]), so resolving the same fights in a different order gives identical
    /// outcomes (§6.2).
    Seeded,
    /// **A forecast**: make no draw, and take the binomial `sigmas` standard deviations from its
    /// mean. [`EXPECTED_STRIKES`] is the point estimate; `±k` are the bounds the range readout
    /// reports.
    ///
    /// Where the chance is certain (`>= 1` or `<= 0`) every unit lands or none does whatever this
    /// says, so the two variants are the *same function* there.
    Quantile { sigmas: f32 },
}

impl StrikeDraw {
    /// Is this the forecast's **point estimate** - a [`StrikeDraw::Quantile`] at
    /// [`EXPECTED_STRIKES`]? The expectation of a clamped fight is `E[min(D, cap)]`
    /// ([`expected_absorbed_damage`]); every other quantile of it is `min(quantile(D), cap)`, which
    /// the clamp alone gives exactly because a clamp is monotone.
    pub fn is_expectation(&self) -> bool {
        matches!(self, StrikeDraw::Quantile { sigmas } if *sigmas == EXPECTED_STRIKES)
    }
}

/// [`StrikeDraw::Quantile`]'s **point estimate** — zero standard deviations from the mean, i.e. the
/// expectation. Named because `0.0` at a call site reads like "no variance" when it means "the
/// middle of it".
pub const EXPECTED_STRIKES: f32 = 0.0;

impl Default for CombatTuning {
    fn default() -> Self {
        Self {
            lethality: DEFAULT_LETHALITY,
            disengage_fraction: DEFAULT_DISENGAGE_FRACTION,
            close_combat_max: DEFAULT_CLOSE_COMBAT_MAX,
            person_body_mass: DEFAULT_PERSON_BODY_MASS,
            min_viable_take: DEFAULT_MIN_VIABLE_TAKE,
            lucky_steepness: DEFAULT_LUCKY_STEEPNESS,
            wound_recovery_rate: DEFAULT_WOUND_RECOVERY_RATE,
            // A tuning describes a **live** fight unless a forecast says otherwise: the default must
            // be the one that draws, so a path that forgets to state its mode still reproduces.
            draw: StrikeDraw::Seeded,
        }
    }
}

/// Shipped `lethality` — every side's losses scale linearly with this. See [`CombatTuning`].
pub(crate) const DEFAULT_LETHALITY: f32 = 1.0;
/// Shipped `disengage_fraction` — a loser past this loss share is driven off, not annihilated.
pub(crate) const DEFAULT_DISENGAGE_FRACTION: f32 = 0.5;
/// Shipped `close_combat_max` — four attackers round one target. See [`CombatTuning::close_combat_max`].
pub(crate) const DEFAULT_CLOSE_COMBAT_MAX: f32 = 4.0;
/// The person's `body_mass` in `creatures.json` - ten units, about 150 lb. See
/// [`CombatTuning::person_body_mass`].
pub const DEFAULT_PERSON_BODY_MASS: f32 = 10.0;
/// Shipped `min_viable_take` - two hundredths of a food per hunter per turn. See
/// [`CombatTuning::min_viable_take`].
pub(crate) const DEFAULT_MIN_VIABLE_TAKE: f32 = 0.02;
/// Shipped `lucky_steepness` — a squared climb. See [`CombatTuning::lucky_steepness`].
pub(crate) const DEFAULT_LUCKY_STEEPNESS: f32 = 2.0;
/// Shipped `wound_recovery_rate` — a fifth of a body per idle turn, so five quiet turns clear any
/// wound. See [`CombatTuning::wound_recovery_rate`].
pub(crate) const DEFAULT_WOUND_RECOVERY_RATE: f32 = 0.2;

/// The smallest `durability` [`resolve_fight`] will divide damage by. Named rather than bare so a
/// reader sees it guards a denominator: every config path validates `durability > 0`, and this stops
/// a hand-built [`CombatStats`] from turning one point of damage into infinitely many casualties.
const DURABILITY_EPS: f32 = 1e-6;

/// **The most individual attack rolls one contingent will make.** Above this the binomial is
/// indistinguishable from its mean at `f32` precision, and rolling it would cost more than the fight
/// is worth — so a contingent larger than this takes its expectation (`count × chance`) instead.
/// It exists so a hundred-thousand-strong force cannot turn into a hang.
const MAX_INDIVIDUAL_ATTACK_ROLLS: f32 = 100_000.0;

/// A force's aggregate power — `Σ count × attack` over its contingents. **Combat's job, never the
/// caller's**: a scalar handed in from outside cannot survive TOE (see `docs/plan_predators.md`).
fn force_power(force: &Force) -> f32 {
    force
        .contingents
        .iter()
        .map(|c| c.count * c.profile.attack)
        .sum()
}

/// A force's headcount — `Σ count` over its contingents.
fn force_count(force: &Force) -> f32 {
    force.contingents.iter().map(|c| c.count).sum()
}

/// The strictly-highest-power side, or `None` on a tie for the top.
fn strict_victor(sides: &[Force], powers: &[f32]) -> Option<ForceId> {
    let mut best: Option<usize> = None;
    let mut tied = false;
    for (i, &p) in powers.iter().enumerate() {
        match best {
            None => best = Some(i),
            Some(b) => {
                if p > powers[b] {
                    best = Some(i);
                    tied = false;
                } else if p == powers[b] {
                    tied = true;
                }
            }
        }
    }
    match best {
        Some(b) if !tied => Some(sides[b].id),
        _ => None,
    }
}

/// **How many of `attackers` land a blow this round** — the binomial of
/// `docs/plan_hunt_through_combat.md` §4.7, drawn per *unit* so variance shrinks as the force grows.
///
/// `chance >= 1` is an **exact identity**: every unit lands, no draw is made and **no randomness is
/// consumed**. `chance <= 0` is the mirror identity — nobody lands, and again no draw.
///
/// The fractional remainder of a `count` (the sim's cohorts are fractional) contributes its
/// expectation rather than a half-roll; and a force past [`MAX_INDIVIDUAL_ATTACK_ROLLS`] takes its
/// expectation whole, because at that size the binomial is its mean.
pub fn attacks_landed(attackers: f32, chance: f32, rng: &mut SmallRng) -> f32 {
    if attackers <= 0.0 {
        return 0.0;
    }
    if chance >= 1.0 {
        return attackers;
    }
    if chance <= 0.0 {
        return 0.0;
    }
    if attackers > MAX_INDIVIDUAL_ATTACK_ROLLS {
        return attackers * chance;
    }
    let whole = attackers.floor();
    let odds = f64::from(chance);
    let landed = (0..whole as u32).filter(|_| rng.gen_bool(odds)).count() as f32;
    landed + (attackers - whole) * chance
}

/// **[`attacks_landed`] read off its own distribution instead of drawn** — the binomial's mean plus
/// `sigmas` of its standard deviation, clamped to the support `0..=attackers`.
///
/// This is what a **forecast** calls, because a projection has no event seed (see [`StrikeDraw`]).
/// `sigmas = `[`EXPECTED_STRIKES`] is the point estimate; `±k` are the range's bounds. Its
/// identities are [`attacks_landed`]'s: a certain chance answers `attackers`, an impossible one `0`.
pub fn attacks_landed_at(attackers: f32, chance: f32, sigmas: f32) -> f32 {
    if attackers <= 0.0 {
        return 0.0;
    }
    if chance >= 1.0 {
        return attackers;
    }
    if chance <= 0.0 {
        return 0.0;
    }
    let mean = attackers * chance;
    let deviation = (attackers * chance * (1.0 - chance)).sqrt();
    (mean + sigmas * deviation).clamp(0.0, attackers)
}

/// **How many of `attackers` land at `chance`, resolved the way `tuning` says** — the ONE seam a
/// fight's variance passes through, live or forecast, so a projection cannot grow a second copy of
/// the roll.
pub fn landed_strikes(
    attackers: f32,
    chance: f32,
    tuning: &CombatTuning,
    rng: &mut SmallRng,
) -> f32 {
    match tuning.draw {
        StrikeDraw::Seeded => attacks_landed(attackers, chance, rng),
        StrikeDraw::Quantile { sigmas } => attacks_landed_at(attackers, chance, sigmas),
    }
}

/// **The chance one blow lands** — `attack / (attack + defense) × landing`, clamped to a
/// probability. Both zero is `0` (nobody swinging at nothing), and a target with no defense is hit
/// by any attacker with any attack. `landing` is [`Contingent::landing`]: the one multiplier order
/// share, skill, tiredness and surprise are all expressed through.
pub fn landing_chance(attack: f32, defense: f32, landing: f32) -> f32 {
    let attack = attack.max(0.0);
    let defense = defense.max(0.0);
    let total = attack + defense;
    if total <= 0.0 {
        return 0.0;
    }
    (attack / total * landing.max(0.0)).clamp(0.0, 1.0)
}

/// **What one landed blow does** — the attacker's `attack`. The one place a blow's weight is
/// stated, so **armour goes here**: the day a body carries any, this is where it is subtracted, and
/// the target is already an argument for it.
pub fn blow_damage(attacker: &CombatStats, _target: &CombatStats) -> f32 {
    attacker.attack.max(0.0)
}

/// **The chance a landed blow of this weight is a lucky one** that downs its target outright —
/// `min(1, (blow_damage / durability)^lucky_steepness)`. A blow as heavy as the body is certain;
/// a light blow against a heavy body is a lottery ticket that steepness makes almost worthless.
pub fn lucky_chance(blow: f32, target: &CombatStats, tuning: &CombatTuning) -> f32 {
    let ratio = blow.max(0.0) / target.durability.max(DURABILITY_EPS);
    ratio.powf(tuning.lucky_steepness).min(1.0)
}

/// **The kind of attack a blow is** — which crowding rule decides how many blows reach a target.
/// Only [`AttackKind::Melee`] is authored today; the other two arms are reserved for the ranged and
/// area work (#501) and are unreachable from config ([`AttackKind::of`] never answers `Area`, and
/// answers `Ranged` only for a profile whose `range` says so, which none ships).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AttackKind {
    /// Close combat: attackers crowd round a target, so a cap and a falloff apply.
    Melee,
    /// Strikes from a distance: nobody is in anybody's way, so every attacker swings. Reserved.
    Ranged,
    /// One blow reaches several targets (a thrown net, fire): no crowd limit on the blows, and the
    /// area's reach is the caller's to apply. Reserved.
    Area,
}

impl AttackKind {
    /// The kind a profile's range band fights as. Never `Area` — that is constructed in code by
    /// whatever later authors one.
    pub fn of(profile: &CombatStats) -> Self {
        match profile.range {
            RangeBand::Melee => AttackKind::Melee,
            RangeBand::Ranged => AttackKind::Ranged,
        }
    }
}

/// **How many blows `attackers` can bring to bear on `targets` bodies** — close combat.
///
/// Melee: at most `cap` ([`CombatTuning::close_combat_max`]) attackers fit round one person-sized
/// target - `cap x size`, never under one, for a body of another size ([`size_factor`]); the
/// first `full_strength x size` of them swing at full weight and each one past that is worth
/// `(1 - crowd_falloff)` more steeply (attacker `full_strength + j` weighs
/// `(1 - crowd_falloff)^j`). There is **no second rank and no friendly hit**: an attacker who does
/// not fit simply does not swing. Per target the crowd is `q = attackers / targets` bodies, capped,
/// reduced by that curve, and the blows are `targets × curve(q)` — never more than `attackers`.
/// `targets` is counted in WHOLE bodies: a fraction of a body (a hunt's reach) is still one body the
/// attackers stand round, so the crowd is `attackers` on `max(1, targets)`.
///
/// This binds a big party against a few bodies and almost never a small one against a big herd: with
/// many targets `q` stays under `full_strength` and every attacker swings.
pub fn blows_reaching(
    kind: AttackKind,
    attackers: f32,
    targets: f32,
    full_strength: f32,
    crowd_falloff: f32,
    cap: f32,
    size: f32,
) -> f32 {
    if attackers <= 0.0 || targets <= 0.0 {
        return 0.0;
    }
    match kind {
        AttackKind::Ranged | AttackKind::Area => attackers,
        AttackKind::Melee => {
            // **The crowd is counted against WHOLE bodies, never a fraction of one.** A hunt's
            // engaged count is a reach (a crew of three on a mammoth reaches `0.15` of a body); the
            // attackers still stand round one body, so the crowd is `attackers` on `max(1, targets)`.
            // Reach stays what limits how many bodies can fall (the absorb clamp on the damage), and
            // counting it here too would count the reach limit twice.
            let targets = targets.max(WHOLE_BODY);
            // **Size scales the ring**: the cap and the full-strength count are for a person-sized
            // target and grow with `size` ([`size_factor`]); the cap never falls under one attacker.
            let cap = close_combat_cap(cap, size);
            let per_target = (attackers / targets).min(cap);
            let full = (full_strength * size).clamp(0.0, cap);
            let weighted = if per_target <= full {
                per_target
            } else {
                // Weights past `full` are r, r^2, ... — the geometric sum, continuous in the
                // fraction of an attacker so a fractional crowd is the same curve.
                let ratio = (1.0 - crowd_falloff).clamp(0.0, 1.0);
                let extra = per_target - full;
                let tail = if ratio >= 1.0 {
                    extra
                } else {
                    ratio * (1.0 - ratio.powf(extra)) / (1.0 - ratio)
                };
                full + tail
            };
            (targets * weighted).min(attackers)
        }
    }
}

/// **The most attackers that fit round ONE target of size `size`** - `close_combat_max x size`,
/// never under one attacker ([`size_factor`] gives the size). The one statement of the ring, read by
/// [`blows_reaching`] and by the battle layer's places at the front (`battle::front`).
pub fn close_combat_cap(cap: f32, size: f32) -> f32 {
    (cap.max(0.0) * size).max(ONE_ATTACKER)
}

/// **The share of ONE attacker's swings that fit round its target** — close combat per hunter.
///
/// One attacker is counted against `max(1, bodies_per_attacker)` bodies ([`blows_reaching`]), so a
/// lone hunter is crowded by nothing unless the weapon's own `full_strength` is under one; the cap
/// binds a CROWD (many attackers on few bodies), which a per-hunter rate cannot state and the fight
/// itself does. A rate that inverts a per-hunter damage multiplies it by this, through the same
/// function the fight resolves with. A non-finite `bodies_per_attacker` (no fight stage to speak of)
/// is uncrowded: every swing fits.
pub fn close_combat_share(
    attacker: &CombatStats,
    target: &CombatStats,
    bodies_per_attacker: f32,
    tuning: &CombatTuning,
) -> f32 {
    if !bodies_per_attacker.is_finite() {
        return UNCROWDED;
    }
    blows_reaching(
        AttackKind::of(attacker),
        ONE_ATTACKER,
        bodies_per_attacker,
        attacker.full_strength,
        attacker.crowd_falloff,
        tuning.close_combat_max,
        size_factor(target, tuning),
    )
}

/// One whole body — the fewest targets a melee crowd is counted against ([`blows_reaching`]).
const WHOLE_BODY: f32 = 1.0;

/// Every swing fits — the share when nothing crowds the target.
pub const UNCROWDED: f32 = 1.0;

/// One attacker, the unit [`close_combat_share`] is struck per.
pub const ONE_ATTACKER: f32 = 1.0;

/// **One attacking block's blows on one target block** — the shared core of [`resolve_fight`] and
/// of a hunt's one-sided fast path, so both are the same roll.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Blows {
    /// Blows that landed (wear is charged on these).
    pub landed: f32,
    /// Damage the target block soaks, in damage units — landed blows at [`blow_damage`], plus the
    /// extra a lucky blow adds to reach a whole body. **Before** `lethality`.
    pub damage: f32,
}

/// **Resolve `attackers` of `attacker`'s profile swinging at `targets` bodies of `target`'s.**
///
/// ```text
/// reaching = blows_reaching(kind, attackers, targets, shape, close_combat_max)   // close combat
/// landed   = reaching × attack/(attack+defense) × landing                         // does a blow land
/// lucky    = landed × min(1, (blow_damage/durability)^lucky_steepness)            // downs outright
/// damage   = landed × blow_damage + lucky × max(0, durability − blow_damage)
/// ```
///
/// Seeded mode draws `landed` and then `lucky` as binomials; quantile mode reads the stated
/// quantile of the first and the **expectation** of the second. A lucky blow whose weight already
/// exceeds the body adds nothing — the excess still spills as before.
pub fn blows_struck(
    attackers: f32,
    attacker: &CombatStats,
    landing: f32,
    target: &CombatStats,
    targets: f32,
    tuning: &CombatTuning,
    rng: &mut SmallRng,
) -> Blows {
    let law = swing_law(attackers, attacker, landing, target, targets, tuning);
    let landed = landed_strikes(law.swings, law.land, tuning, rng);
    let lucky = match tuning.draw {
        StrikeDraw::Seeded => attacks_landed(landed, law.lucky, rng),
        StrikeDraw::Quantile { .. } => landed * law.lucky,
    };
    Blows {
        landed,
        damage: landed * law.blow + lucky * law.lucky_extra(),
    }
}

/// **The distribution one attacking block's swings are drawn from** — the parameters
/// [`blows_struck`] rolls, stated once so a forecast can read the distribution instead of a
/// sample. Each of `swings` swings independently lands with chance `land`; a landed blow does
/// `blow` damage, or `max(blow, durability)` (it downs the body outright) with chance `lucky`.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SwingLaw {
    /// Swings that fit round the target ([`blows_reaching`]). Fractional, like every count.
    pub swings: f32,
    /// Chance one swing lands ([`landing_chance`]).
    pub land: f32,
    /// Damage of a landed blow ([`blow_damage`]).
    pub blow: f32,
    /// Chance a landed blow is lucky ([`lucky_chance`]).
    pub lucky: f32,
    /// The target's `durability`, so a lucky blow's damage is `max(blow, durability)`.
    pub durability: f32,
}

impl SwingLaw {
    /// What a lucky blow adds beyond the plain blow — enough to reach a whole body.
    fn lucky_extra(&self) -> f32 {
        (self.durability.max(DURABILITY_EPS) - self.blow).max(0.0)
    }

    /// Expected damage of one swing.
    fn mean_per_swing(&self) -> f32 {
        self.land * (self.blow + self.lucky * self.lucky_extra())
    }

    /// Expected damage of all the swings, un-clamped — the mean [`blows_struck`] reads in
    /// [`StrikeDraw::Quantile`] at [`EXPECTED_STRIKES`].
    pub fn mean_damage(&self) -> f32 {
        self.swings * self.mean_per_swing()
    }

    /// Variance of one swing's damage: three outcomes — nothing, `blow`, `max(blow, durability)`.
    fn variance_per_swing(&self) -> f32 {
        let whole = self.blow + self.lucky_extra();
        let plain_odds = self.land * (1.0 - self.lucky);
        let lucky_odds = self.land * self.lucky;
        let second_moment = plain_odds * self.blow * self.blow + lucky_odds * whole * whole;
        (second_moment - self.mean_per_swing().powi(2)).max(0.0)
    }
}

/// **The swing distribution of `attackers` of `attacker`'s profile at `targets` bodies of
/// `target`'s** — the parameters of [`blows_struck`]'s two rolls.
pub fn swing_law(
    attackers: f32,
    attacker: &CombatStats,
    landing: f32,
    target: &CombatStats,
    targets: f32,
    tuning: &CombatTuning,
) -> SwingLaw {
    let blow = blow_damage(attacker, target);
    SwingLaw {
        swings: blows_reaching(
            AttackKind::of(attacker),
            attackers,
            targets,
            attacker.full_strength,
            attacker.crowd_falloff,
            tuning.close_combat_max,
            size_factor(target, tuning),
        ),
        land: landing_chance(attacker.attack, target.defense, landing),
        blow,
        lucky: lucky_chance(blow, target, tuning),
        durability: target.durability,
    }
}

/// **The most whole swings a forecast sums exactly** — the trinomial over `n` swings has
/// `(n + 1)(n + 2) / 2` terms, so past this the clamp's expectation is a normal approximation.
/// A named bound rather than a bare number: it trades exactness for the cost of a forecast that is
/// asked once per crew size per retreat outcome per turn.
pub const EXACT_CLAMP_MAX_SWINGS: u32 = 64;

/// **`E[min(D, cap)]` — the expected damage the bodies standing can actually take**, where `D` is
/// the total damage of every block's swings ([`SwingLaw`]) and `cap` is `standing x durability`.
///
/// This is what a forecast of a clamped fight must read: the live fight clamps each turn's blow at
/// what is standing, and a clamp is concave, so `min(E[D], cap)` over-quotes by exactly the
/// probability mass that spills past the cap. Lucky blows are inside `D`, so they count toward the
/// same clamp.
///
/// **Exact** (the trinomial of plain, lucky and missed swings) for a single block of at most
/// [`EXACT_CLAMP_MAX_SWINGS`] whole swings; otherwise a **normal approximation** of `D` with the
/// same mean and variance, `E[min(D, c)] = c - sigma (phi(z) + z Phi(z))`, `z = (c - mu) / sigma`
/// (it ignores `D >= 0`, which only matters where the cap is within a few sigma of zero). The
/// fractional part of a swing count contributes its expectation, exactly as the live draw gives it.
pub fn expected_absorbed_damage(laws: &[SwingLaw], cap: f32) -> f32 {
    // A pure function of its arguments that a crew curve asks again and again for the same fight
    // (every staffing probe of one herd resolves the same rows), and the exact arm is quadratic in
    // the swings: so it is memoised on the bits of its inputs.
    let key: Vec<u32> = laws
        .iter()
        .flat_map(|law| {
            [
                law.swings.to_bits(),
                law.land.to_bits(),
                law.blow.to_bits(),
                law.lucky.to_bits(),
                law.durability.to_bits(),
            ]
        })
        .chain(std::iter::once(cap.to_bits()))
        .collect();
    ABSORBED_MEMO.with(|memo| {
        let mut memo = memo.borrow_mut();
        if let Some(hit) = memo.get(&key) {
            return *hit;
        }
        let value = expected_absorbed_damage_uncached(laws, cap);
        if memo.len() >= ABSORBED_MEMO_MAX_ENTRIES {
            memo.clear();
        }
        memo.insert(key, value);
        value
    })
}

/// How many distinct fights [`expected_absorbed_damage`] remembers before it starts over, so the
/// memo stays bounded on a long run.
const ABSORBED_MEMO_MAX_ENTRIES: usize = 65_536;

thread_local! {
    static ABSORBED_MEMO: std::cell::RefCell<std::collections::HashMap<Vec<u32>, f32>> =
        std::cell::RefCell::new(std::collections::HashMap::new());
}

fn expected_absorbed_damage_uncached(laws: &[SwingLaw], cap: f32) -> f32 {
    let cap = f64::from(cap.max(0.0));
    let mut fixed = 0.0_f64;
    let mut variance = 0.0_f64;
    let mut blocks: Vec<(u32, &SwingLaw)> = Vec::new();
    for law in laws {
        if law.swings <= 0.0 {
            continue;
        }
        // A block past the individual-roll bound takes its expectation whole, as the live draw does.
        let whole = if law.swings > MAX_INDIVIDUAL_ATTACK_ROLLS {
            0.0
        } else {
            law.swings.floor()
        };
        fixed += f64::from((law.swings - whole) * law.mean_per_swing());
        variance += f64::from(whole * law.variance_per_swing());
        if whole > 0.0 {
            blocks.push((whole as u32, law));
        }
    }
    let mean_random: f64 = blocks
        .iter()
        .map(|(n, law)| f64::from(*n) * f64::from(law.mean_per_swing()))
        .sum();
    let room = cap - fixed;
    if room <= 0.0 {
        return cap as f32;
    }
    if variance <= 0.0 {
        return (fixed + mean_random.min(room)) as f32;
    }
    let clamped = match blocks.as_slice() {
        [(n, law)] if *n <= EXACT_CLAMP_MAX_SWINGS => exact_clamped_mean(*n, law, room),
        _ => normal_clamped_mean(mean_random, variance.sqrt(), room),
    };
    (fixed + clamped) as f32
}

/// `E[min(D, room)]` for `D` the damage of `n` independent swings of `law`, summed exactly over the
/// trinomial (plain landed, lucky, missed).
fn exact_clamped_mean(n: u32, law: &SwingLaw, room: f64) -> f64 {
    let plain_odds = f64::from(law.land) * (1.0 - f64::from(law.lucky));
    let lucky_odds = f64::from(law.land) * f64::from(law.lucky);
    let miss_odds = (1.0 - plain_odds - lucky_odds).max(0.0);
    let blow = f64::from(law.blow);
    let whole = f64::from(law.blow + law.lucky_extra());
    let mut total = 0.0_f64;
    for plain in 0..=n {
        for lucky in 0..=(n - plain) {
            let miss = n - plain - lucky;
            let odds = choose(n, plain)
                * choose(n - plain, lucky)
                * plain_odds.powi(plain as i32)
                * lucky_odds.powi(lucky as i32)
                * miss_odds.powi(miss as i32);
            let damage = f64::from(plain) * blow + f64::from(lucky) * whole;
            total += odds * damage.min(room);
        }
    }
    total
}

/// Binomial coefficient in `f64` — exact far past [`EXACT_CLAMP_MAX_SWINGS`].
fn choose(n: u32, k: u32) -> f64 {
    let k = k.min(n - k);
    (0..k).fold(1.0_f64, |acc, i| acc * f64::from(n - i) / f64::from(i + 1))
}

/// `E[min(X, room)]` for `X ~ Normal(mean, sigma)`: `room - sigma (phi(z) + z Phi(z))`.
fn normal_clamped_mean(mean: f64, sigma: f64, room: f64) -> f64 {
    let z = (room - mean) / sigma;
    let pdf = (-0.5 * z * z).exp() / (2.0 * std::f64::consts::PI).sqrt();
    let cdf = 0.5 * (1.0 + erf(z / std::f64::consts::SQRT_2));
    room - sigma * (pdf + z * cdf)
}

/// Error function (Abramowitz and Stegun 7.1.26, absolute error under `1.5e-7`) — enough for a
/// forecast's expectation, and the std library has none.
fn erf(x: f64) -> f64 {
    const P: f64 = 0.327_591_1;
    const A: [f64; 5] = [
        0.254_829_592,
        -0.284_496_736,
        1.421_413_741,
        -1.453_152_027,
        1.061_405_429,
    ];
    let t = 1.0 / (1.0 + P * x.abs());
    let poly = A.iter().rev().fold(0.0, |acc, a| acc * t + a) * t;
    let value = 1.0 - poly * (-x * x).exp();
    if x >= 0.0 {
        value
    } else {
        -value
    }
}

/// [`blows_struck`] for a caller that owns no stream — a **provably one-sided** engagement resolving
/// without a [`FightPayload`]. Seeded per event exactly as a fight is, so it is order-independent
/// for the same reason; the `seed` is unread in [`StrikeDraw::Quantile`] mode.
pub fn blows_struck_seeded(
    attackers: f32,
    attacker: &CombatStats,
    landing: f32,
    target: &CombatStats,
    targets: f32,
    tuning: &CombatTuning,
    seed: u64,
) -> Blows {
    let mut rng = SmallRng::seed_from_u64(seed);
    blows_struck(
        attackers, attacker, landing, target, targets, tuning, &mut rng,
    )
}

/// **The expected damage ONE attacker's swing does to this target, at the expectation of both
/// rolls** — `landing_chance × (blow + lucky_chance × to_whole_body)`, close combat not applied.
/// What a rate (a crew size, a per-hunter yield) is inverted from, so a rate and the fight it
/// describes state one model.
pub fn expected_damage_per_blow(
    attacker: &CombatStats,
    landing: f32,
    target: &CombatStats,
    tuning: &CombatTuning,
) -> f32 {
    let chance = landing_chance(attacker.attack, target.defense, landing);
    let blow = blow_damage(attacker, target);
    let to_whole_body = (target.durability.max(DURABILITY_EPS) - blow).max(0.0);
    chance * (blow + lucky_chance(blow, target, tuning) * to_whole_body)
}

/// **How many units `damage` brings down** — `damage / durability`, capped at the units present.
///
/// The division is continuous, so **excess damage spills to the next unit** for free: that is what
/// makes "many small animals per turn" a consequence of the weapon rather than an authored
/// per-species count. Damage accumulates in fractions of a body and spills; there is no escape rule
/// and no healing inside a fight.
pub fn units_brought_down(damage: f32, profile: &CombatStats, count: f32) -> f32 {
    (damage / profile.durability.max(DURABILITY_EPS)).clamp(0.0, count.max(0.0))
}

/// **THE kill↔wound severity split** — `incoming_per_defender / (incoming_per_defender + defense)`,
/// stated once (`docs/plan_predators.md`: *"warriors and equipment shift the kill↔wound split, not
/// just the total"*).
///
/// More defenders thin the blow each of them takes, so a bigger force loses the same number of bodies
/// but buries fewer of them; higher own `defense` does the same, which is the equip-to-shift-severity
/// lever. **It takes an ATTACKER's damage**, which is why the hunt's own hazards
/// (`docs/plan_hunt_through_combat.md` §4.6) do not pass through it at all — see
/// `fauna::hunt_injuries`.
fn killed_share(incoming_per_defender: f32, defense: f32) -> f32 {
    let denom = incoming_per_defender + defense;
    if denom > 0.0 {
        (incoming_per_defender / denom).clamp(0.0, 1.0)
    } else {
        0.0
    }
}

/// **How much of `damage` the bodies standing there can actually take** — `min(damage, standing ×
/// durability)`, the one home of the clamp [`DamageLedger::strike`] applies and the raid adapter
/// needs without a ledger.
///
/// A blow struck at bodies that are not there falls on the ground. Stated once because **wear is
/// scaled by it**: the fraction of a party's damage a quarry could absorb is the fraction of the
/// party's swing that did work, and two call sites computing that clamp differently would charge two
/// different numbers of spears for the same fight.
pub fn damage_absorbed(damage: f32, profile: &CombatStats, standing: f32) -> f32 {
    damage
        .max(0.0)
        .min(standing.max(0.0) * profile.durability.max(DURABILITY_EPS))
}

/// **One blow banked** — [`DamageLedger::strike_blow`]'s three answers.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct StruckBlow {
    /// Whole units this blow finished, the remainder kept on the ledger.
    pub units_down: f32,
    /// How much of the blow the standing bodies could take ([`damage_absorbed`]) — what a wear
    /// charge is scaled by.
    pub absorbed: f32,
    /// **This blow in whole-unit terms, UN-floored and ledger-free** — `absorbed / durability`.
    ///
    /// It is [`Self::units_down`]'s **rate**, and the two answer different questions. `units_down`
    /// is *bodies on the ground this turn*, which is the quantity a take spends and is `0` for every
    /// turn a sub-threshold party spends wearing a big animal down. This is the number that turn
    /// *contributed*, so a party repeating the same blow finishes bodies at exactly this rate — the
    /// long-run average of `units_down` under a stationary fight, since the ledger keeps every
    /// remainder rather than discarding it.
    ///
    /// **`pending` is deliberately not in it.** Banked damage is a stock the fight has already been
    /// credited for; folding it in would double-count it on the turn it lands and make the rate a
    /// function of how long the party has been at it rather than of how hard it hits.
    ///
    /// A forecast that must answer *"how many a turn"* reads this; a take that must move whole
    /// animals reads `units_down`.
    pub expected_units_down: f32,
}

/// The relative slop [`DamageLedger::strike`] allows when asking whether banked damage has completed
/// a whole body. Named because it guards a `floor()` on a quotient built by repeated addition: the
/// blow that exactly finishes a unit must count as finishing it, not land one ulp short and leave a
/// body standing on a rounding error.
const WHOLE_UNIT_EPSILON: f32 = 1e-4;

/// **Damage a body has soaked in an ONGOING engagement, carried between turns** — combat's own state
/// type, so a hunt, a predator raid and a future TOE-vs-TOE battle bank a multi-turn fight the same
/// way instead of each growing a private meter.
///
/// # Without it a heavy body is untouchable rather than slow to wear down
///
/// A stateless resolver throws away every blow that does not finish a body: against a mammoth
/// (`durability 500`) a spear's blow of 20 is forgotten the moment the turn ends, so no party that
/// cannot finish it inside one turn ever does. *"Twenty weak spears and then follow it around for
/// days"* is the intended low-tech experience, and it requires the days to count for something.
/// Damage accumulates in fractions of a body and spills; banking zero is still zero.
///
/// # Banking damage is legitimate where banking a ceiling was not
///
/// `Herd::hunt_credit`'s resident-band arm was deleted because the escapement ceiling is a **stock**
/// — the biomass standing above the floor — and accumulating a stock compounds it: the herd would
/// hand over its whole surplus every turn *plus* everything it had already given (§7). **Damage is a
/// flow**, a rate of harm per turn, and an accumulator is the correct integral of a rate. A stock
/// must not bank; a rate must. The two are easy to confuse and are opposites, which is why this
/// paragraph sits with the state rather than in a design document.
///
/// # The invariant that keeps it honest
///
/// [`DamageLedger::pending`] is always **below one body's `durability`** — whole units are handed
/// back the moment their damage is complete — and no turn may add more to it than the units actually
/// standing there could soak, so a blow struck at bodies that are not there falls on the ground
/// rather than being banked and spent on the next thing that walks past.
///
/// **The cap is on each turn's blow, not on the running bank**, and the difference is the whole
/// mechanism: capping the bank at `standing × durability` would make a `standing` under one body a
/// permanent zero rather than a slow kill (see [`DamageLedger::strike`]), which is the one shape this
/// type exists to rule out.
#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize, Deserialize)]
pub struct DamageLedger {
    /// Damage banked toward the next body, always `< durability`.
    pending: f32,
    /// Was this block struck this turn — the gate on [`DamageLedger::recover`].
    in_contact: bool,
}

impl DamageLedger {
    /// Damage banked toward the next body. `0` for a block nobody is fighting.
    pub fn pending(&self) -> f32 {
        self.pending
    }

    /// Nothing banked and nothing in flight — a block that carries no memory of a fight.
    pub fn is_clean(&self) -> bool {
        self.pending <= 0.0 && !self.in_contact
    }

    /// **Bank this turn's `damage` and hand back the WHOLE units it brings down**, keeping the
    /// unfinished remainder for next turn.
    ///
    /// Whole units, because the caller that needs an accumulator at all is the one that cannot spend
    /// a fraction — you cannot take half a mammoth home, and a fractional kill silently discarded
    /// every turn is exactly the leak this type closes.
    ///
    /// # THIS TURN'S BLOW is clamped to what is standing there; the BANK is not
    ///
    /// A blow struck at bodies that are not there falls on the ground, so the incoming `damage` is
    /// capped at `standing × durability` — the same clamp [`units_brought_down`] applies, so the two
    /// still agree about a herd of one. What is **not** capped is `pending`, because clamping the
    /// *running total* makes the remainder this method promises to keep unkeepable the moment
    /// `standing` falls below one body: `standing × durability < durability` forces
    /// `floor(total / durability) == 0` on **every** turn, whatever the damage and however long the
    /// party keeps at it. The bank is then re-earned and re-discarded for ever, and the accumulator —
    /// whose whole purpose is that a sub-threshold fight completes *eventually* — silently guarantees
    /// that it never does.
    ///
    /// **A `standing` below one body is a FORECAST, not an impossible herd.** A live retreat draws
    /// whole animals ([`crate::fauna::animals_that_stay`] under [`crate::fauna::HuntDraw::Seeded`]),
    /// but a projection reads the same binomial's **mean** — so a party working three wary goats
    /// presents `standing = 1.2` one turn and `0.8` the next. Banking across those turns is what
    /// makes the projected kill rate equal the expectation the live take pays; clamping the total
    /// made every such projection report a raid that kills nothing, for ever — a
    /// `DenialOutcome::Repelled` on a herd a real party erases in two turns.
    pub fn strike(&mut self, damage: f32, profile: &CombatStats, standing: f32) -> f32 {
        self.strike_blow(damage, profile, standing).units_down
    }

    /// [`Self::strike`] **and how much of the blow the bodies could take** — the same call, reporting
    /// the clamp instead of swallowing it.
    ///
    /// The absorbed half is what a **wear** charge is scaled by
    /// (`.claude/rules/core_sim/equipment.md` → "Wear follows the work actually done"): ten hunters
    /// who deal enough damage for five deer while two are standing did two deer's worth of work, and
    /// only that much of their gear was used. It is reported rather than re-derived because the
    /// clamp lives here and a caller recomputing it would be a second authority over `standing`.
    pub fn strike_blow(&mut self, damage: f32, profile: &CombatStats, standing: f32) -> StruckBlow {
        let damage = damage.max(0.0);
        if damage > 0.0 {
            self.in_contact = true;
        }
        let durability = profile.durability.max(DURABILITY_EPS);
        let absorbed = damage_absorbed(damage, profile, standing);
        let total = self.pending + absorbed;
        let down = (total / durability * (1.0 + WHOLE_UNIT_EPSILON)).floor();
        self.pending = (total - down * durability).max(0.0);
        StruckBlow {
            units_down: down,
            absorbed,
            // The same quotient `down` floors, reported before the floor — see the field's doc for
            // why `pending` is not in it.
            expected_units_down: absorbed / durability,
        }
    }

    /// **Bank a blow already priced in WHOLE-UNIT terms** — `units` of this profile's durability,
    /// struck with no standing clamp, handing back the whole units it completes.
    ///
    /// It is for a caller that has **already applied** the per-turn clamp itself: a forecast that
    /// averages [`Self::strike_blow`]'s `expected_units_down` over the retreat's outcomes
    /// (`fauna::expected_kill_over_retreat`) holds a clamped expectation, and clamping it a second
    /// time against a *mean* standing count is the very error that expectation exists to avoid.
    /// The remainder is banked exactly as a live blow's is.
    pub fn bank_units(&mut self, units: f32, profile: &CombatStats) -> f32 {
        let durability = profile.durability.max(DURABILITY_EPS);
        self.strike_blow(units.max(0.0) * durability, profile, f32::INFINITY)
            .units_down
    }

    /// **One turn's healing** — a body left alone knits back `recovery_rate × durability`
    /// ([`CombatTuning::wound_recovery_rate`]).
    ///
    /// **A block struck this turn does not heal**, it simply clears the contact flag: a wound is
    /// forgotten only once the party breaks off. Because the strike lands in the Population stage and
    /// this runs in the *next* turn's Logistics, a party that keeps hunting never lets a turn's
    /// healing through, and one that walks away gets a single turn of grace before the decay starts.
    pub fn recover(&mut self, recovery_rate: f32, profile: &CombatStats) {
        if self.in_contact {
            self.in_contact = false;
            return;
        }
        if self.pending <= 0.0 {
            return;
        }
        let per_turn = recovery_rate.max(0.0) * profile.durability.max(DURABILITY_EPS);
        self.pending = (self.pending - per_turn).max(0.0);
    }
}

/// **Resolve one fight — a pure function of `(payload, tuning)`**, deterministic and rollback-safe:
/// any variance is drawn from [`FightPayload::seed`], never a shared stream.
///
/// # The attrition model — damage against durability (`docs/plan_battles.md`)
///
/// ```text
/// blows landed into a contingent = blows_struck(..)         // close combat, the roll, the lucky blow
/// damage = landed × blow_damage + lucky × (durability − blow_damage)
/// units down = min(count, damage × lethality / durability)  // excess spills to the next unit
/// ```
///
/// One rule for every fight — there is no gate. A weak attacker lands rarely
/// (`attack / (attack + defense)`) and is almost never lucky (`(blow / durability)^steepness`), so
/// headcount cannot substitute for a weapon *by arithmetic*, not by refusal; and the crowd cap
/// ([`blows_reaching`]) stops a large party swinging more blows than can reach the target.
/// Excess damage spills to the next unit because the division is continuous, so twenty damage into
/// 2-durability quarry still brings down ten of them.
///
/// # What is unchanged from the placeholder
///
/// - `power(side) = Σ contingent.count × attack`; `victor` = strictly-higher power (`None` on a tie).
/// - The kill/wound split is `killed_frac = incoming_per_defender / (incoming_per_defender +
///   own.defense)`, where `incoming_per_defender = power_enemy / count_self` — the enemy's total
///   attack **diluted across the defenders it lands on**. So **more defenders → more wounded, fewer
///   killed** (warriors shift severity by thinning the incoming blow) and **higher own defense → more
///   wounded, fewer killed** (the equip-to-shift-severity lever): *"Warriors and equipment shift the
///   kill↔wound split, not just the total."* (`docs/plan_predators.md`).
/// - `disengaged` iff the loser's losses exceed `disengage_fraction` of its headcount.
///
/// **A side's own losses no longer shrink with its own headcount, and that is the model change.** The
/// placeholder scaled losses by `power_enemy / power_self`; damage is a quantity the enemy *deals*, so
/// a bigger party takes the same absolute damage and simply spreads it thinner — which is what the
/// split above then reports as a shift toward wounded. Mitigation by numbers survives as severity, not
/// as an exemption from being hit.
///
/// # Allocation across contingents
///
/// Enemy attackers are split across a side's contingents ∝ `count`, and each pair is gated by **that
/// target's** own defense. Damage is **not** redistributed when a contingent is annihilated — one more
/// piece of the placeholder that the real resolver will own; every shipped caller fields a single
/// target contingent per side except the predator raid, whose two contingents share one `defense`.
///
/// `range`, `terrain` and `posture` are accepted and **ignored** — reserved for the real resolver.
/// Casualties stay `f32` (whole-unit quantization belongs to the caller: a hunt floors the animals it
/// brings down, a cohort's brackets are genuinely fractional).
///
/// # A fight that spans turns
///
/// This function resolves **one turn**. A fight that runs longer banks its unfinished damage in a
/// [`DamageLedger`], fed from each result's [`ContingentResult::damage_dealt`] — see that type for
/// why banking a *flow* is right where banking a *stock* was not.
pub fn resolve_fight(payload: &FightPayload, tuning: &CombatTuning) -> FightOutcome {
    let powers: Vec<f32> = payload.sides.iter().map(force_power).collect();
    let counts: Vec<f32> = payload.sides.iter().map(force_count).collect();
    let total_power: f32 = powers.iter().sum();

    let victor = strict_victor(&payload.sides, &powers);

    // One stream per fight, seeded per event by the caller (`docs/plan_hunt_through_combat.md` §6.2)
    // — so resolving the same fights in a different order gives identical outcomes. The blow roll
    // draws from it.
    let mut rng = SmallRng::seed_from_u64(payload.seed);

    let mut results = Vec::new();
    // **Where each result row came from**, parallel to `results` — the (side, contingent) index of
    // the row pushed at that position. A contingent's own `strikes_landed` is only known once every
    // *other* side has been walked (it swings during their passes), so the rows are filled in with a
    // placeholder and completed below. One row per contingent, exactly once, is what makes the
    // second pass a lookup rather than a search.
    let mut row_origin: Vec<(usize, usize)> = Vec::new();
    // Strikes each contingent LANDED, by (side, contingent) — see [`ContingentResult::strikes_landed`].
    let mut strikes_thrown: Vec<Vec<f32>> = payload
        .sides
        .iter()
        .map(|side| vec![0.0_f32; side.contingents.len()])
        .collect();
    let mut loss_totals = vec![0.0_f32; payload.sides.len()];
    for (i, side) in payload.sides.iter().enumerate() {
        let power_self = powers[i];
        let count_self = counts[i];
        // "Enemy" = every OTHER side (generalizes cleanly to the >2-side future; today it is the one
        // opposing force).
        let power_enemy = total_power - power_self;
        // The enemy's total attack **diluted across the defenders it lands on** drives the kill/wound
        // severity split — so more defenders (warriors) thin each blow toward wounding, not killing.
        // Zero own count, or a zero-attack enemy (→ zero power), means zero incoming lethality: nobody
        // dies.
        let incoming_per_defender = if count_self > 0.0 {
            power_enemy / count_self
        } else {
            0.0
        };
        let mut losses_total = 0.0_f32;
        for (c, contingent) in side.contingents.iter().enumerate() {
            // The enemy's units are split across this side's contingents ∝ their counts, and each
            // pairing is gated by THIS contingent's defense.
            let share = if count_self > 0.0 {
                contingent.count / count_self
            } else {
                0.0
            };
            let mut damage = 0.0_f32;
            for (j, enemy) in payload.sides.iter().enumerate() {
                if j == i {
                    continue;
                }
                for (k, attacker) in enemy.contingents.iter().enumerate() {
                    // **One roll for every pairing**: close combat, does a blow land, the lucky
                    // blow ([`blows_struck`]). A pairing with no attack draws nothing.
                    if attacker.profile.attack <= 0.0 || attacker.count <= 0.0 {
                        continue;
                    }
                    let blows = blows_struck(
                        attacker.count * share,
                        &attacker.profile,
                        attacker.landing,
                        &contingent.profile,
                        contingent.engaged.min(contingent.count),
                        tuning,
                        &mut rng,
                    );
                    damage += blows.damage;
                    strikes_thrown[j][k] += blows.landed;
                }
            }
            let damage_dealt = damage * tuning.lethality;
            let down = units_brought_down(damage_dealt, &contingent.profile, contingent.count);
            losses_total += down;
            let killed = down * killed_share(incoming_per_defender, contingent.profile.defense);
            let wounded = down - killed;
            row_origin.push((i, c));
            results.push(ContingentResult {
                force: side.id,
                kind: contingent.kind.clone(),
                killed,
                wounded,
                damage_dealt,
                // Filled below, once every side has swung — see `row_origin`.
                strikes_landed: 0.0,
            });
        }
        loss_totals[i] = losses_total;
    }

    // **Second pass: attribute the strikes to whoever threw them.** Every contingent has exactly one
    // row, so this is a lookup.
    for (row, (side, contingent)) in results.iter_mut().zip(&row_origin) {
        row.strikes_landed = strikes_thrown[*side][*contingent];
    }

    // The loser withdrew rather than being annihilated iff its losses cleared the disengage share.
    let disengaged = victor.is_some()
        && payload.sides.iter().enumerate().any(|(i, side)| {
            Some(side.id) != victor
                && counts[i] > 0.0
                && loss_totals[i] > tuning.disengage_fraction * counts[i]
        });

    FightOutcome {
        results,
        victor,
        disengaged,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A `chance` of one — what a target with no defence gives any attacker with any attack.
    const CERTAIN: f32 = 1.0;

    /// A crowd cap no fixture can reach, so an arithmetic assertion measures the roll and not the
    /// crowd (the crowd has its own tests below).
    const NO_CROWD_LIMIT: f32 = 1.0e6;

    /// The tuning an expectation is read at: the quantile at zero sigmas, no crowd limit. A fight
    /// resolved here is deterministic, so its arithmetic can be asserted exactly.
    fn expected_tuning() -> CombatTuning {
        CombatTuning {
            draw: StrikeDraw::Quantile {
                sigmas: EXPECTED_STRIKES,
            },
            close_combat_max: NO_CROWD_LIMIT,
            ..CombatTuning::default()
        }
    }

    /// The live tuning with no crowd limit — dice, not a crowd, are what the test is about.
    fn rolled_tuning() -> CombatTuning {
        CombatTuning {
            close_combat_max: NO_CROWD_LIMIT,
            ..CombatTuning::default()
        }
    }

    /// **A certain chance has no spread to quantile, and that is what keeps an undefended quarry's
    /// forecast EXACT** (`docs/plan_hunt_through_combat.md` §6.4).
    ///
    /// A target with no defence is hit by every swing, so the reported low, likely and high must be
    /// *the same bits* — otherwise the pre-commit readout reports a range on a quarry with no
    /// randomness in it. Asserted at the extremes too (`chance <= 0`), which is the mirror identity.
    #[test]
    fn a_certain_chance_has_no_spread_to_quantile() {
        for attackers in [1.0_f32, 2.5, 40.0, 4000.0] {
            for sigmas in [-3.0_f32, -2.0, 0.0, 2.0, 3.0] {
                assert_eq!(
                    attacks_landed_at(attackers, CERTAIN, sigmas),
                    attackers,
                    "a chance of 1 must land every attacker at every quantile"
                );
                assert_eq!(
                    attacks_landed_at(attackers, 0.0, sigmas),
                    0.0,
                    "a chance of 0 must land nobody at every quantile"
                );
            }
        }
    }

    /// **The quantile IS the binomial the live draw samples** — same mean, and a band that widens
    /// with `sigmas`. Paired with the liveness half (`0` sigmas is the mean, and the mean is *not*
    /// the whole count), because a quantile function stuck at `attackers` would satisfy an ordering
    /// check alone.
    #[test]
    fn the_quantile_brackets_the_mean_of_the_draw_it_replaces() {
        const ATTACKERS: f32 = 100.0;
        const CHANCE: f32 = 0.25;
        let mean = attacks_landed_at(ATTACKERS, CHANCE, EXPECTED_STRIKES);
        assert!(
            (mean - ATTACKERS * CHANCE).abs() < 1e-4,
            "zero sigmas must be the binomial's mean: {mean}"
        );
        assert!(
            mean > 0.0 && mean < ATTACKERS,
            "liveness: a sub-1 chance must land some and not all: {mean}"
        );
        let narrow =
            attacks_landed_at(ATTACKERS, CHANCE, 1.0) - attacks_landed_at(ATTACKERS, CHANCE, -1.0);
        let wide =
            attacks_landed_at(ATTACKERS, CHANCE, 3.0) - attacks_landed_at(ATTACKERS, CHANCE, -3.0);
        assert!(
            wide > narrow && narrow > 0.0,
            "the band must widen with sigmas: 1σ {narrow} vs 3σ {wide}"
        );
        // ...and it can never leave the support, however many sigmas are asked for.
        assert_eq!(attacks_landed_at(ATTACKERS, CHANCE, -99.0), 0.0);
        assert_eq!(attacks_landed_at(ATTACKERS, CHANCE, 99.0), ATTACKERS);
    }

    /// The durability every fixture below leaves at the neutral `1.0` unless it is the thing under
    /// test — one damage brings one unit down, so a fixture's arithmetic reads straight off the
    /// blows that land.
    const UNIT_DURABILITY: f32 = 1.0;

    /// The shipped `person` row's `combat.durability` (`creatures.json`) and the mammoth's
    /// (`fauna_config.json`) — used where the fixture needs bodies that do **not** clamp to headcount
    /// on the first blow, so an assertion measures the model rather than the clamp.
    const PERSON_DURABILITY: f32 = 20.0;
    const MEGAFAUNA_DURABILITY: f32 = 500.0;

    /// A fixture body's crowd shape: one attacker per target at full weight, no falloff. The crowd
    /// tests set their own.
    const FIXTURE_FULL_STRENGTH: f32 = 1.0;
    const FIXTURE_CROWD_FALLOFF: f32 = 0.0;

    fn stats(attack: f32, defense: f32, durability: f32) -> CombatStats {
        CombatStats {
            attack,
            defense,
            durability,
            range: RangeBand::Melee,
            wariness: 0.0,
            full_strength: FIXTURE_FULL_STRENGTH,
            crowd_falloff: FIXTURE_CROWD_FALLOFF,
            body_mass: UNSTATED_BODY_MASS,
        }
    }

    fn person(count: f32, attack: f32, defense: f32) -> Contingent {
        soldier("person", count, attack, defense, UNIT_DURABILITY)
    }

    fn beast(count: f32, attack: f32, defense: f32) -> Contingent {
        soldier("beast", count, attack, defense, UNIT_DURABILITY)
    }

    fn soldier(kind: &str, count: f32, attack: f32, defense: f32, durability: f32) -> Contingent {
        Contingent::new(
            ContingentId::from(kind),
            count,
            stats(attack, defense, durability),
        )
    }

    fn payload(a: Vec<Contingent>, b: Vec<Contingent>) -> FightPayload {
        FightPayload {
            sides: vec![
                Force {
                    id: ForceId(1),
                    posture: Posture::Aggressor,
                    contingents: a,
                },
                Force {
                    id: ForceId(2),
                    posture: Posture::Defender,
                    contingents: b,
                },
            ],
            terrain: vec![],
            seed: 0,
        }
    }

    fn side_result(out: &FightOutcome, force: ForceId) -> &ContingentResult {
        out.results.iter().find(|r| r.force == force).unwrap()
    }

    /// **The chance a blow lands is `attack / (attack + defense)`**, scaled by the contingent's
    /// landing multiplier — a hard parity is a coin toss, not a wall.
    #[test]
    fn a_blow_lands_in_proportion_to_attack_over_attack_plus_defence() {
        assert_eq!(landing_chance(1.0, 1.0, NEUTRAL_LANDING), 0.5);
        assert_eq!(landing_chance(3.0, 1.0, NEUTRAL_LANDING), 0.75);
        assert!((landing_chance(1.0, 12.0, NEUTRAL_LANDING) - 1.0 / 13.0).abs() < 1e-6);
        assert_eq!(
            landing_chance(2.0, 0.0, NEUTRAL_LANDING),
            CERTAIN,
            "no defence, no miss"
        );
        // Both zero is nobody swinging at nothing, not a division by zero.
        assert_eq!(landing_chance(0.0, 0.0, NEUTRAL_LANDING), 0.0);
        // The landing multiplier is the one seam order share, skill, tiredness and surprise use.
        assert_eq!(landing_chance(1.0, 1.0, 0.5), 0.25);
        assert_eq!(
            landing_chance(3.0, 1.0, 4.0),
            CERTAIN,
            "clamped to a chance"
        );
    }

    /// **A landed blow weighs the attacker's `attack`** — the one place armour will be subtracted.
    #[test]
    fn a_landed_blow_weighs_the_attackers_attack() {
        let attacker = stats(6.0, 1.0, UNIT_DURABILITY);
        let target = stats(1.0, 12.0, MEGAFAUNA_DURABILITY);
        assert_eq!(blow_damage(&attacker, &target), 6.0);
    }

    /// **A blow as heavy as the body is a certain lucky blow, a light one a long shot** — and the
    /// steepness is what makes the long shot almost worthless.
    #[test]
    fn the_lucky_blow_is_certain_at_a_bodys_weight_and_steeply_rare_below_it() {
        let tuning = CombatTuning::default();
        let body = stats(0.0, 0.0, MEGAFAUNA_DURABILITY);
        assert_eq!(lucky_chance(MEGAFAUNA_DURABILITY, &body, &tuning), 1.0);
        assert_eq!(
            lucky_chance(MEGAFAUNA_DURABILITY * 3.0, &body, &tuning),
            1.0
        );
        let half = lucky_chance(MEGAFAUNA_DURABILITY / 2.0, &body, &tuning);
        assert!((half - 0.5_f32.powf(tuning.lucky_steepness)).abs() < 1e-6);
        let bare_hand = lucky_chance(1.0, &body, &tuning);
        assert!(
            bare_hand > 0.0 && bare_hand < 1e-4,
            "a bare hand on a mammoth is a lottery ticket: {bare_hand}"
        );
        assert!(
            lucky_chance(
                5.0,
                &body,
                &CombatTuning {
                    lucky_steepness: tuning.lucky_steepness + 1.0,
                    ..tuning
                }
            ) < lucky_chance(5.0, &body, &tuning),
            "a steeper curve makes a light blow rarer"
        );
    }

    /// **Close combat: a cap on the crowd, a falloff past full strength, no second rank.**
    #[test]
    fn a_crowd_is_capped_and_thinned_past_full_strength() {
        let melee = |attackers, targets, full, falloff, cap| {
            blows_reaching(
                AttackKind::Melee,
                attackers,
                targets,
                full,
                falloff,
                cap,
                NEUTRAL_SIZE,
            )
        };
        // Few attackers on many targets: every attacker swings.
        assert_eq!(melee(5.0, 50.0, 2.0, 0.5, 4.0), 5.0);
        // A crowd round one target: two at full strength, then a half-weight third and a quarter
        // fourth, and nobody past the cap.
        let one_target = melee(100.0, 1.0, 2.0, 0.5, 4.0);
        assert!(
            (one_target - (2.0 + 0.5 + 0.25)).abs() < 1e-5,
            "{one_target}"
        );
        // No falloff: the cap alone limits the crowd.
        assert_eq!(melee(100.0, 1.0, 2.0, 0.0, 4.0), 4.0);
        // A steeper falloff is worth strictly less than a gentler one.
        assert!(melee(100.0, 1.0, 2.0, 0.8, 4.0) < melee(100.0, 1.0, 2.0, 0.3, 4.0));
        // Never more blows than attackers.
        assert!(melee(1.0, 1.0, 4.0, 0.0, 4.0) <= 1.0);
        // Nobody in the fight, no blows.
        assert_eq!(melee(0.0, 5.0, 2.0, 0.5, 4.0), 0.0);
        assert_eq!(melee(5.0, 0.0, 2.0, 0.5, 4.0), 0.0);
        // A ranged or area attack has no crowd to be in.
        for kind in [AttackKind::Ranged, AttackKind::Area] {
            assert_eq!(
                blows_reaching(kind, 100.0, 1.0, 2.0, 0.5, 4.0, NEUTRAL_SIZE),
                100.0
            );
        }
    }

    /// **A crowd limit binds a big party on a small herd and costs a lone hunter nothing** — read
    /// through the whole fight, so the resolver and the primitive agree.
    #[test]
    fn the_resolver_applies_the_crowd_limit() {
        let tuning = CombatTuning {
            draw: StrikeDraw::Quantile {
                sigmas: EXPECTED_STRIKES,
            },
            close_combat_max: 4.0,
            ..CombatTuning::default()
        };
        let quarry = || soldier("quarry", 1.0, 0.0, 0.0, MEGAFAUNA_DURABILITY);
        let crowd = resolve_fight(
            &payload(vec![person(40.0, 1.0, 1.0)], vec![quarry()]),
            &tuning,
        );
        let capped = resolve_fight(
            &payload(vec![person(4.0, 1.0, 1.0)], vec![quarry()]),
            &tuning,
        );
        // Forty hands round one body land what the cap lets reach it — four.
        assert_eq!(
            side_result(&crowd, ForceId(2)).damage_dealt,
            side_result(&capped, ForceId(2)).damage_dealt
        );
        assert!(side_result(&capped, ForceId(2)).damage_dealt > 0.0);
    }

    /// **A live fight still DRAWS, and a forecast still does not** — the two `StrikeDraw` modes are
    /// observably different, which is the property the whole seam exists for.
    #[test]
    fn the_seeded_mode_draws_and_the_quantile_mode_does_not() {
        const ATTACKERS: f32 = 60.0;
        let attacker = stats(1.0, 1.0, UNIT_DURABILITY);
        let target = stats(1.0, 1.0, UNIT_DURABILITY);
        let live = rolled_tuning();
        let forecast = expected_tuning();
        let seeded: Vec<f32> = (0..8)
            .map(|seed| {
                blows_struck_seeded(
                    ATTACKERS,
                    &attacker,
                    NEUTRAL_LANDING,
                    &target,
                    1000.0,
                    &live,
                    seed,
                )
                .landed
            })
            .collect();
        assert!(
            seeded.iter().any(|landed| *landed != seeded[0]),
            "a live fight must actually draw: {seeded:?}"
        );
        let quantiled: Vec<f32> = (0..8)
            .map(|seed| {
                blows_struck_seeded(
                    ATTACKERS,
                    &attacker,
                    NEUTRAL_LANDING,
                    &target,
                    1000.0,
                    &forecast,
                    seed,
                )
                .landed
            })
            .collect();
        assert!(
            quantiled.iter().all(|landed| *landed == quantiled[0]),
            "a forecast must make no draw at all: {quantiled:?}"
        );
    }

    /// **A forecast's damage is the expectation of the roll** — what the per-hunter rate a crew is
    /// sized from is also inverted from, so rate and fight state one model.
    #[test]
    fn the_forecast_damage_is_the_expectation_of_both_rolls() {
        let attacker = stats(20.0, 1.0, UNIT_DURABILITY);
        let target = stats(0.0, 12.0, MEGAFAUNA_DURABILITY);
        let blows = blows_struck_seeded(
            10.0,
            &attacker,
            NEUTRAL_LANDING,
            &target,
            1.0,
            &expected_tuning(),
            0,
        );
        // One target, ten attackers: the crowd is NO_CROWD_LIMIT-wide so all ten swing.
        let per_blow =
            expected_damage_per_blow(&attacker, NEUTRAL_LANDING, &target, &expected_tuning());
        assert!(
            (blows.damage - 10.0 * per_blow).abs() < 1e-3,
            "{} vs {}",
            blows.damage,
            10.0 * per_blow
        );
        assert!(blows.damage > 0.0 && blows.landed < 10.0);
    }

    #[test]
    fn an_even_fight_ties_with_no_victor() {
        // Attack 2 against defense 1 — each blow lands two times in three and weighs 2, so the
        // expected damage (6.7) covers the whole five-strong, 1-durability side on both sides.
        let out = resolve_fight(
            &payload(vec![person(5.0, 2.0, 1.0)], vec![person(5.0, 2.0, 1.0)]),
            &expected_tuning(),
        );
        assert_eq!(out.victor, None);
        let a = side_result(&out, ForceId(1));
        let b = side_result(&out, ForceId(2));
        assert!((a.killed - b.killed).abs() < 1e-4);
        assert!((a.wounded - b.wounded).abs() < 1e-4);
        assert!((a.killed + a.wounded - 5.0).abs() < 1e-4);
    }

    /// **An evenly matched pair DOES draw blood now** — there is no gate, only a roll. Parity is a
    /// coin toss: the same attack as the defence lands half its blows.
    #[test]
    fn an_evenly_matched_attack_and_defense_draws_blood() {
        let out = resolve_fight(
            &payload(vec![person(800.0, 1.0, 1.0)], vec![beast(1.0, 1.0, 1.0)]),
            &expected_tuning(),
        );
        let beast_result = side_result(&out, ForceId(2));
        assert!(
            beast_result.killed + beast_result.wounded > 0.0,
            "parity lands half its blows"
        );
        assert_eq!(out.victor, Some(ForceId(1)));
    }

    /// **Nothing below the old gate is a wall any more**: a bare-handed crowd lands on a mammoth at
    /// one blow in thirteen, so the damage is real, small, and near what the model says it is —
    /// averaged over seeds, since a live fight rolls it.
    #[test]
    fn a_bare_hand_still_lands_on_a_mammoth_at_its_odds() {
        const SEEDS: u64 = 500;
        const HANDS: f32 = 800.0;
        let tuning = rolled_tuning();
        let mammoth = stats(0.0, 12.0, MEGAFAUNA_DURABILITY);
        let hand = stats(1.0, 1.0, PERSON_DURABILITY);
        let expected = HANDS * expected_damage_per_blow(&hand, NEUTRAL_LANDING, &mammoth, &tuning);
        let mut total = 0.0;
        for seed in 0..SEEDS {
            let mut p = payload(
                vec![soldier("person", HANDS, 1.0, 1.0, PERSON_DURABILITY)],
                vec![soldier("mammoth", 1.0, 0.0, 12.0, MEGAFAUNA_DURABILITY)],
            );
            p.seed = seed;
            total += side_result(&resolve_fight(&p, &tuning), ForceId(2)).damage_dealt;
        }
        let mean = total / SEEDS as f32;
        assert!(mean > 0.0, "liveness: the bare hand lands");
        assert!(
            (mean - expected).abs() / expected < 0.1,
            "mean {mean} should sit near the expectation {expected}"
        );
    }

    #[test]
    fn a_five_to_one_mismatch_crushes_the_weak_side() {
        let out = resolve_fight(
            &payload(vec![person(5.0, 2.0, 1.0)], vec![person(1.0, 2.0, 1.0)]),
            &expected_tuning(),
        );
        assert_eq!(out.victor, Some(ForceId(1)));
        // Weak side takes 5 × (2/3) × 2 damage into its single 1-durability unit → annihilated.
        let weak = side_result(&out, ForceId(2));
        assert!((weak.killed + weak.wounded - 1.0).abs() < 1e-4);
        // **Compared as a SHARE of headcount, not as an absolute** — and that is the model, not a
        // weakened assertion. Damage is a quantity the enemy *deals*: the strong side takes the
        // damage its lone opponent can deal whatever its own size, so its absolute loss is flat and
        // its *share* is what a bigger party buys.
        let strong = side_result(&out, ForceId(1));
        let strong_share = (strong.killed + strong.wounded) / 5.0;
        let weak_share = weak.killed + weak.wounded; // headcount 1
        assert!(
            strong_share < weak_share,
            "strong side lost {strong_share} of itself, weak side {weak_share}"
        );
        // The loser lost its whole headcount (> 0.5) → driven off.
        assert!(out.disengaged);
    }

    /// **Excess damage spills to the next unit, exactly** — the property that makes "many small
    /// animals per turn" fall out of the weapon instead of being authored (§4.2). One attacker doing
    /// 20 against an undefended 2-durability quarry brings down ten, and doubling its attack doubles
    /// that.
    #[test]
    fn excess_damage_spills_to_the_next_unit_in_the_contingent() {
        let tuning = expected_tuning();
        let quarry = || soldier("quarry", 40.0, 0.0, 0.0, 2.0);
        let spear = resolve_fight(
            &payload(vec![person(1.0, 20.0, 1.0)], vec![quarry()]),
            &tuning,
        );
        assert!((side_result(&spear, ForceId(2)).killed - 10.0).abs() < 1e-4);
        let better = resolve_fight(
            &payload(vec![person(1.0, 40.0, 1.0)], vec![quarry()]),
            &tuning,
        );
        assert!((side_result(&better, ForceId(2)).killed - 20.0).abs() < 1e-4);
    }

    /// **The spill stops at the contingent's headcount** — twenty damage cannot bring down more
    /// quarry than is standing there.
    #[test]
    fn spillover_never_exceeds_the_units_present() {
        let out = resolve_fight(
            &payload(
                vec![person(1.0, 20.0, 1.0)],
                vec![soldier("quarry", 3.0, 0.0, 0.0, 2.0)],
            ),
            &expected_tuning(),
        );
        let quarry = side_result(&out, ForceId(2));
        assert!((quarry.killed + quarry.wounded - 3.0).abs() < 1e-4);
    }

    /// **A fight where every blow lands consumes no randomness** — the seed cannot change the
    /// outcome, which is what keeps `forecast == actual` an exact identity against an undefended
    /// quarry.
    #[test]
    fn a_certain_blow_is_seed_independent() {
        let tuning = rolled_tuning();
        let fight = |seed| {
            let mut p = payload(
                vec![person(9.0, 20.0, 1.0)],
                vec![soldier("quarry", 4.0, 0.0, 0.0, UNIT_DURABILITY)],
            );
            p.seed = seed;
            resolve_fight(&p, &tuning)
        };
        let baseline = fight(0);
        for seed in [1_u64, 7, 9_999, u64::MAX] {
            assert_eq!(fight(seed), baseline);
        }
    }

    /// **Variance is binomial in force size** (§4.7): three attackers are a gamble, thirty are
    /// reliable. Asserted as a spread across many seeds — paired with a liveness assertion that the
    /// small force's outcome moves at all, because a dead draw would "pass" a spread check.
    #[test]
    fn variance_shrinks_as_the_force_grows() {
        let tuning = rolled_tuning();
        let spread = |attackers: f32| {
            let mut seen: Vec<f32> = Vec::new();
            for seed in 0..200_u64 {
                // Attack 1 against defense 1 → a blow lands half the time and weighs 1, into
                // 1-durability quarry: one unit down per hit, so the per-attacker figure below IS the
                // realised hit rate. Quarry deep enough that the headcount clamp never binds.
                let mut p = payload(
                    vec![person(attackers, 1.0, 1.0)],
                    vec![soldier("quarry", 1_000.0, 0.0, 1.0, UNIT_DURABILITY)],
                );
                p.seed = seed;
                let out = resolve_fight(&p, &tuning);
                let down = side_result(&out, ForceId(2));
                seen.push((down.killed + down.wounded) / attackers);
            }
            let mean = seen.iter().sum::<f32>() / seen.len() as f32;
            let var = seen.iter().map(|v| (v - mean).powi(2)).sum::<f32>() / seen.len() as f32;
            (mean, var.sqrt())
        };
        let (small_mean, small_sd) = spread(3.0);
        let (large_mean, large_sd) = spread(300.0);
        // Liveness: the draw is real, and it is centred on the landing chance.
        assert!(
            small_sd > 0.0,
            "a landing chance below 1 must actually roll"
        );
        assert!((small_mean - 0.5).abs() < 0.1, "mean was {small_mean}");
        assert!((large_mean - 0.5).abs() < 0.02, "mean was {large_mean}");
        // The property: per-attacker variance falls as the force grows.
        assert!(
            large_sd < small_sd * 0.5,
            "large force sd {large_sd} should be far below the small force's {small_sd}"
        );
    }

    /// **A bigger party still buries fewer of its own** — but it buys that through the kill/wound
    /// *split*, not by making the beast swing less. The bodies here carry the roster's real
    /// `durability`, deliberately: at the fixture's neutral `1.0` the beast's damage exceeds a lone
    /// human entirely, the clamp-to-headcount binds, and the comparison measures the clamp instead of
    /// the property.
    #[test]
    fn adding_defenders_reduces_the_strong_sides_own_casualties() {
        let tuning = expected_tuning();
        let human = |count: f32| soldier("person", count, 1.0, 1.0, PERSON_DURABILITY);
        let dangerous_beast = || soldier("beast", 1.0, 8.0, 12.0, MEGAFAUNA_DURABILITY);
        // A lone human vs a dangerous beast (attack 8, defense 12).
        let solo = resolve_fight(&payload(vec![human(1.0)], vec![dangerous_beast()]), &tuning);
        // The same beast, but the party is reinforced with warriors.
        let reinforced =
            resolve_fight(&payload(vec![human(6.0)], vec![dangerous_beast()]), &tuning);
        let solo_people = side_result(&solo, ForceId(1));
        let reinforced_people = side_result(&reinforced, ForceId(1));
        // The beast deals the SAME total damage either way — it is one animal — so the same number of
        // people go down...
        assert!(
            ((solo_people.killed + solo_people.wounded)
                - (reinforced_people.killed + reinforced_people.wounded))
                .abs()
                < 1e-4,
            "one beast deals one beast's damage, whatever the party size"
        );
        // ...but FEWER of them are buried, because the blow is thinned across more defenders.
        assert!(reinforced_people.killed < solo_people.killed);
        // ...and the split shifts toward WOUNDED — the enemy's average attack is spread thinner across
        // the larger party, so a smaller share of each casualty is fatal.
        let solo_wound_share = solo_people.wounded / (solo_people.killed + solo_people.wounded);
        let reinf_wound_share =
            reinforced_people.wounded / (reinforced_people.killed + reinforced_people.wounded);
        assert!(reinf_wound_share > solo_wound_share);
    }

    #[test]
    fn higher_defense_raises_the_wounded_share() {
        let tuning = expected_tuning();
        let soft = resolve_fight(
            &payload(vec![person(3.0, 1.0, 1.0)], vec![beast(1.0, 8.0, 6.0)]),
            &tuning,
        );
        let armored = resolve_fight(
            &payload(vec![person(3.0, 1.0, 5.0)], vec![beast(1.0, 8.0, 6.0)]),
            &tuning,
        );
        let soft_people = side_result(&soft, ForceId(1));
        let armored_people = side_result(&armored, ForceId(1));
        let soft_share = soft_people.wounded / (soft_people.killed + soft_people.wounded);
        let armored_share =
            armored_people.wounded / (armored_people.killed + armored_people.wounded);
        assert!(armored_share > soft_share);
    }

    #[test]
    fn a_zero_attack_enemy_inflicts_no_casualties() {
        let out = resolve_fight(
            // Side 2 is harmless (attack 0) — a deer that just runs.
            &payload(vec![person(4.0, 1.0, 1.0)], vec![beast(1.0, 0.0, 1.0)]),
            &expected_tuning(),
        );
        let people = side_result(&out, ForceId(1));
        assert_eq!(people.killed, 0.0);
        assert_eq!(people.wounded, 0.0);
        assert_eq!(out.victor, Some(ForceId(1)));
    }

    /// **Damage banks toward the next body and hands back only WHOLE units** — the ledger's core
    /// contract (`docs/plan_hunt_through_combat.md` §4.2). Three sub-threshold turns bring nothing
    /// down and the fourth lands the kill, which a stateless `units_brought_down` never would.
    #[test]
    fn a_ledger_turns_sub_threshold_damage_into_a_kill() {
        let body = CombatStats {
            durability: MEGAFAUNA_DURABILITY,
            ..CombatStats::default()
        };
        /// A third of a body per turn — never enough on its own.
        const PER_TURN: f32 = MEGAFAUNA_DURABILITY / 3.0;
        let mut ledger = DamageLedger::default();
        assert_eq!(units_brought_down(PER_TURN, &body, 1.0).floor(), 0.0);

        assert_eq!(ledger.strike(PER_TURN, &body, 1.0), 0.0, "turn 1 banks");
        assert_eq!(ledger.strike(PER_TURN, &body, 1.0), 0.0, "turn 2 banks");
        assert!(ledger.pending() > 0.0, "the bank is real");
        assert_eq!(
            ledger.strike(PER_TURN, &body, 1.0),
            1.0,
            "the third turn completes the body"
        );
        assert_eq!(ledger.pending(), 0.0, "and the kill spends the bank");
    }

    /// **The bank never exceeds the bodies standing there.** A huge blow at a single animal does not
    /// bank a surplus to spend on whatever walks past next — the same clamp
    /// [`units_brought_down`] applies, so the two cannot disagree about a herd of one.
    #[test]
    fn a_ledger_never_banks_damage_the_bodies_could_not_soak() {
        let body = CombatStats {
            durability: MEGAFAUNA_DURABILITY,
            ..CombatStats::default()
        };
        let mut ledger = DamageLedger::default();
        let down = ledger.strike(MEGAFAUNA_DURABILITY * 50.0, &body, 1.0);
        assert_eq!(down, 1.0, "one animal standing, one animal down");
        assert_eq!(ledger.pending(), 0.0, "and nothing carried over");
    }

    /// **A FRACTIONAL standing count still completes a body, at the rate it implies.** The root
    /// cause of the denial forecast reporting *"never collapses"* on a herd a real party erased in
    /// two turns: a projection's retreat reads the binomial's **mean**, so it presents a `standing`
    /// below one animal, and clamping the running bank to `standing × durability` put that bank
    /// permanently under one body's worth — `down == 0` on every turn, for any damage, for ever.
    ///
    /// The rate is the assertion, not merely "it eventually kills something": at
    /// `standing = 0.8` the party lands `0.8 × durability` of deliverable damage a turn, so it must
    /// bring down **four** bodies in five turns, which is exactly the expectation a live seeded
    /// retreat pays over the same five turns.
    #[test]
    fn a_ledger_completes_a_body_against_a_fractional_standing_count() {
        const STANDING: f32 = 0.8;
        /// Five turns is the smallest window over which `0.8` bodies a turn is a whole number of
        /// bodies — so it is the shortest run that can assert a *rate* rather than an eventuality.
        const TURNS: u32 = 5;
        let body = CombatStats {
            durability: MEGAFAUNA_DURABILITY,
            ..CombatStats::default()
        };
        // Far more than the standing fraction can soak, so what is banked is the clamp, not the blow.
        let overwhelming = MEGAFAUNA_DURABILITY * 50.0;
        let mut ledger = DamageLedger::default();
        // The first turn is the accumulator doing its job rather than a fraction rounded up to a
        // body: nothing goes down, and the bank is real.
        assert_eq!(
            ledger.strike(overwhelming, &body, STANDING),
            0.0,
            "less than one body is standing there, so the first turn brings nothing down"
        );
        assert!(ledger.pending() > 0.0, "…but the bank it earned is real");
        // The turn above contributed nothing, so the run below is the remaining `TURNS - 1`.
        let mut down = 0.0_f32;
        for _ in 1..TURNS {
            down += ledger.strike(overwhelming, &body, STANDING);
        }
        assert_eq!(
            down,
            (STANDING * TURNS as f32).floor(),
            "a fractional engagement brings down bodies at the rate it implies — not zero for ever, \
             and not one a turn"
        );
    }

    /// **A party that lands only a sliver a turn still brings a body down in time** — there is no
    /// gate to bank zero against, so the ledger is the integral of a small positive rate and a
    /// mammoth falls to bare hands on a long enough horizon. Asserted as the turn count the rate
    /// implies, not "eventually".
    #[test]
    fn a_ledger_banks_a_sliver_a_turn_into_a_kill_on_the_horizon_the_rate_implies() {
        const HANDS: f32 = 800.0;
        let mammoth = stats(0.0, 12.0, MEGAFAUNA_DURABILITY);
        let hand = stats(1.0, 1.0, PERSON_DURABILITY);
        let per_turn =
            HANDS * expected_damage_per_blow(&hand, NEUTRAL_LANDING, &mammoth, &expected_tuning());
        assert!(
            per_turn > 0.0 && per_turn < MEGAFAUNA_DURABILITY,
            "a sliver: {per_turn}"
        );
        let turns_needed = (MEGAFAUNA_DURABILITY / per_turn).ceil() as u32;
        let mut ledger = DamageLedger::default();
        let mut down = 0.0;
        for turn in 1..=turns_needed {
            down += ledger.strike(per_turn, &mammoth, 1.0);
            if turn < turns_needed {
                assert_eq!(down, 0.0, "not before the rate says so (turn {turn})");
            }
        }
        assert_eq!(
            down, 1.0,
            "and then the whole body, after {turns_needed} turns"
        );
    }

    /// **`resolve_fight` reports the damage it dealt**, which is what a caller banking across turns
    /// needs: `killed + wounded` has already been divided by `durability` and clamped, so it cannot
    /// be inverted back into a flow.
    #[test]
    fn a_result_carries_the_damage_that_landed_not_only_the_bodies() {
        const HUNTERS: f32 = 10.0;
        const SPEAR_ATTACK: f32 = 20.0;
        let mammoth = stats(0.0, 12.0, MEGAFAUNA_DURABILITY);
        let hunter = stats(SPEAR_ATTACK, 1.0, UNIT_DURABILITY);
        let tuning = expected_tuning();
        let out = resolve_fight(
            &payload(
                vec![person(HUNTERS, SPEAR_ATTACK, 1.0)],
                vec![soldier("mammoth", 1.0, 0.0, 12.0, MEGAFAUNA_DURABILITY)],
            ),
            &tuning,
        );
        let quarry = side_result(&out, ForceId(2));
        // The resolver reports a FRACTION of a body, which is exactly the problem: a caller that
        // quantises to whole animals discards it, and the discarded part is what has to be banked.
        assert!(
            quarry.killed + quarry.wounded < 1.0,
            "no whole body goes down yet"
        );
        let expected =
            HUNTERS * expected_damage_per_blow(&hunter, NEUTRAL_LANDING, &mammoth, &tuning);
        assert!(
            (quarry.damage_dealt - expected).abs() < 1e-3,
            "…but the damage that landed is reported: {} vs {expected}",
            quarry.damage_dealt
        );
    }

    #[test]
    fn resolution_is_deterministic() {
        let p = payload(vec![person(4.0, 1.0, 2.0)], vec![beast(1.0, 8.0, 12.0)]);
        let a = resolve_fight(&p, &CombatTuning::default());
        let b = resolve_fight(&p, &CombatTuning::default());
        assert_eq!(a, b);
    }
}
