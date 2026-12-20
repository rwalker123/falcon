---
paths:
  - "core_sim/src/orders.rs"
  - "core_sim/src/seats.rs"
  - "core_sim/tests/seats.rs"
  - "core_sim/tests/query_seat_gate.rs"
  - "core_sim/src/start_profile.rs"
  - "core_sim/src/world_roster.rs"
  - "core_sim/src/data/start_profiles.json"
  - "core_sim/src/data/simulation_config.json"
  - "core_sim/src/personalities.rs"
  - "core_sim/src/data/personalities.json"
  - "core_sim/src/culture.rs"
  - "core_sim/src/culture_corruption_config.rs"
  - "core_sim/src/systems/culture_pressure.rs"
  - "core_sim/tests/culture_pressure.rs"
  - "core_sim/src/metrics.rs"
  - "core_sim/src/victory.rs"
  - "sim_runtime/proto/command.proto"
  - "core_sim/src/bin/server.rs"
  - "core_sim/src/systems/mod.rs"
  - "core_sim/src/systems/worldgen.rs"
  - "core_sim/src/systems/population.rs"
  - "core_sim/src/starting_loadout.rs"
  - "core_sim/tests/faction_support/mod.rs"
  - "core_sim/tests/multi_faction_start.rs"
  - "core_sim/tests/defection.rs"
  - "core_sim/tests/band_changed_hands.rs"
  - "core_sim/src/snapshot/capture.rs"
  - "core_sim/src/snapshot/population.rs"
  - "core_sim/tests/foreign_band_redaction.rs"
  - "core_sim/tests/frame_is_viewer_scoped.rs"
  - "core_sim/src/snapshot/economy.rs"
  - "core_sim/src/snapshot/knowledge.rs"
  - "core_sim/src/snapshot/campaign.rs"
  - "core_sim/src/snapshot/subsistence.rs"
  - "core_sim/src/snapshot/crafting.rs"
  - "core_sim/src/great_discovery.rs"
  - "core_sim/src/knowledge_ledger.rs"
---

# Factions — who plays the world, and who is allowed to command

`FactionRegistry` (`orders.rs`) is the answer to *"which factions does this world have, and how is
each one driven"*. Everything downstream — the turn queue's await set, the espionage rosters, the
counter-intel budgets, the security policies — is built from its `factions` list, so the registry is
the single place a world's roster is decided.

## The roster is ONE HUMAN PLUS N AI, and the player picks N

A world's roster is not authored anywhere. It is a **count of AI factions**, chosen by the player at
New Game, and the registry is built from it: `FactionId(0)` is always the human the player commands,
and ids `1..=N` are the sim's. Pick 2 and the world holds three peoples; pick 0 and it is the
single-faction world that has always shipped.

**The count is rivals, not roster size.** The registry is built from one total
(`with_ai_factions(n)`, `ai_faction_count()` reads it back), which is what keeps the off-by-one out of
every caller's head — nobody has to remember whether "2 factions" includes themselves. The player
picks that total **per start archetype** — see "Start archetypes" below — and the ids are handed out
in catalog order.

Two things fall out of that shape, and both used to be rules enforced against an authored list:

- **Ids are positional**, so a duplicate id or a gap is unrepresentable rather than validated
  against. The registry's `control` map is keyed by id; a duplicate would silently collapse two
  factions into one entry, and a gap would leave an id in `factions` with no control.
- **"Non-empty" and "at least one human" are structural.** There is always a faction 0 for worldgen
  to place, always somebody to play it, and always somebody for the turn queue to await. Nothing can
  express a world without them, so nothing has to check for one. What replaced those two checks is
  the **ceiling** below: `N >= 0` is the `u32`, and the map decides the rest.

> **The start profile no longer declares a roster.** `StartProfileOverrides.factions`, `FactionSpec`,
> `default_factions`, `validate_factions` and `faction_roster_error` are all gone. A profile that
> named who plays the world made the roster authored content a player could not reach — which is the
> whole reason it moved. A profile still stocks the opening (per archetype: units, knowledge,
> inventory, the loadout window), and swapping one mid-session leaves the peoples alone. `FactionControl` stays: the
> registry still *records* how each faction is driven, it is simply derived from an id's position.

## The registry's invariant, and its one constructor

```rust
pub struct FactionRegistry {
    factions: Vec<FactionId>,
    control: BTreeMap<FactionId, FactionControl>,
}
```

**`control` is keyed by exactly the ids in `factions`.** `FactionRegistry::with_ai_factions(n)` is
the only constructor there is, and it derives *both* fields from one count, so the two cannot be
written apart; a `debug_assert!` there states the invariant. **The one mutator is
`add_ai_faction`** — a people breaking away mid-game (`independence.md`) — which appends the next
positional id under `FactionControl::Ai` to both fields from that one id, and asserts the invariant
plus positional ids after it. `Default` is exactly
`with_ai_factions(0)`, so "the default world" has one statement rather than two, and
`ai_faction_count()` reads the count back off the roster.
Readers ask through `factions()`, `control_of`, `is_ai` and `contains` rather than touching either
field, and an unregistered faction answers `None` / `false` rather than panicking — a faction nobody
declared is not the sim's to drive.

**Both fields are private, and privacy is what makes the invariant an invariant.** While they were
`pub` the `debug_assert!` guarded only the constructor, and three integration fixtures wrote
`factions.factions = vec![FactionId(0), FactionId(1)]` onto a default registry — leaving the
one-entry control map behind, so `FactionId(1)` was listed while `contains(FactionId(1))` was false
and `control_of` was `None`. That is exactly the "registered but uncontrolled" state this section
calls meaningless, and it is the state in which `apply_command`'s membership gate silently drops a
faction's commands. Serde reads and writes private fields, so nothing about the save format depends
on their visibility.

`FactionControl` is `Human | Ai`. There is no third arm: every faction is either somebody's to play
or something the sim drives. It still lives in `start_profile.rs` — where it was declared, and moving
it would churn every import for nothing — but nothing declares it any more: id 0 is `Human` and every
id after it is `Ai`, by construction.

## Where the roster comes from

- **`build_headless_app`** seeds the registry from `unattended_archetype_counts` — **no rivals of
  any archetype** unless that archetype's `default_count` in `start_profiles.json` pins some —
  clamped (`granted_archetype_counts`) against that file's own grid, before
  `TurnQueue::new(registry.factions().to_vec())`. It also writes
  `config.start_archetype_assignment` from the granted counts. Pinning the count
  therefore extends the await set with no further edit. This is the roster a test harness and a
  `ResetMap` rebuild start from — the shipped server boots idle and builds no world at all.
  ⛔ It is deliberately **not** the map-scaled count a New Game screen pre-selects; see "THE OFFER
  AND THE UNATTENDED ROSTER ARE TWO NUMBERS" below.
- **`seed_faction_roster`** (`world_roster.rs`) seeds the registry **and everything else the boot path
  seeds from it** from the per-archetype counts a `new_game` carried — and rewrites
  `start_archetype_assignment` for the Startup the caller runs next. It has to: `rebuild_world_from_config` calls
  `build_headless_app` *first*, so the replacement app arrives holding the **config file's** roster,
  clamped against the **config file's** grid — and a `new_game` is neither of those things. See the
  table below for the set. The count it takes is expected to be already clamped, because only the
  caller knows which grid the world is being built on.
- **`apply_start_profile` does NOT touch the roster**, and no longer can: a profile declares none.
  A `set_start_profile` mid-session restocks the opening and leaves the peoples alone.
- **`ResetMap` carries the roster it had**, per archetype, re-clamped in catalog order to the grid
  it is moving to (`start_archetype_assignment.counts(..)` in the dispatch arm). The per-archetype
  counts are a world-build parameter that rides the save header (`WorldIdentity.archetype_counts`,
  format version 36), and `apply_save` rebuilds the assignment from them by archetype id — so a
  loaded game followed by `ResetMap` carries the split it was built with. A resize is a map reroll, not a re-pick of who
  is playing — and without the re-clamp a shrink could register more factions than the new map
  seats, while a grow would silently drop this world's rivals back to the config default.
- **`save::apply_save`** rebuilds the `TurnQueue` from the registry it has just restored, beside that
  restore rather than in the load handler. A load's replacement app is also a `build_headless_app`,
  so its queue awaits the *file's* profile; a two-faction save opened on the shipped one-faction
  profile would otherwise resolve turns without ever awaiting faction 1. The rollback path
  (`bin/server.rs`) rebuilds it from the registry for its own reason — the discarded future's
  submissions must not survive — and the two now say the same thing. **The load needs nothing
  further**: every other roster-derived resource is checkpoint state and comes back with the save.
- **`FactionRegistry::default()`** is one human faction — `FactionId(0)`, `control { 0: Human }` —
  and is what a test harness or any other construction path that never asked for rivals gets. It is
  `with_ai_factions(0)`, not a second statement of it.
- **`StartProfileOverrides` derives `Default` again.** It was hand-written for one reason — a derived
  `Default` gave `factions` an *empty* `Vec` regardless of the serde attribute — and with the roster
  gone every field's default is the empty one.

### ⛔ THE ROSTER-DERIVED SET IS SIX RESOURCES, AND A RUNTIME PATH OWES ALL OF THEM

`build_headless_app` builds six things from `faction_registry.factions()`. Re-seeding some of them
on a roster change is the *same defect* as re-seeding none, one resource further along — and worse to
read, because the next person infers the short list is the whole list.

| Resource | `new_game` / `ResetMap` | A load |
|---|---|---|
| `FactionRegistry` | re-seeded in `seed_faction_roster` | restored — `SimState` |
| `TurnQueue` | rebuilt from that registry | **rebuilt in `apply_save`** — server-side order intake, so no payload carries it |
| `CounterIntelBudgets` | re-seeded, through `CounterIntelBudgets::new` | restored — `SimState` |
| `FactionSecurityPolicies` | re-seeded, through `FactionSecurityPolicies::new(.., Standard)` | restored — `SimState` |
| `FactionBorderPolicies` | re-seeded, through `FactionBorderPolicies::new` (every faction open) | restored — `SimState` |
| `FactionNames` | **minted by worldgen** (`spawn_initial_world`) from the roster and the final map seed; `build_headless_app` inserts it empty, and every `new_game` / `ResetMap` runs Startup after seeding the roster. See `band-names.md` → "Faction names" | restored — `SimState` (the save wins over a pool edit) |
| `EspionageRoster` | **deliberately not** — `initialise_espionage_roster` is a `Startup` system that seeds from whatever registry it finds, and the caller runs Startup afterwards | restored — `SimState` |

Every re-seed goes through the **boot path's own constructors**, so a fresh faction's starting state
has one definition rather than two.

**The runtime path is `systems::independence::grow_faction_roster`**, and it owes all six too (plus the free-breeding latch a people inherits from the one it breaks from, `FreeBreedingPeoples`, which is faction-keyed state rather than one of the six): a
people born mid-game is extended through each resource's `seed_faction` (the seam its `new` loops
over), `FactionNames::mint_faction` (worldgen's permutation), `EspionageRoster::seed_from_catalog`
and `TurnQueue::add_faction` (awaited from the next turn). The registry is therefore **checkpoint
state** (`SimState::factions`), no longer a world static. The per-resource table and the sweep of
every other faction-keyed map are `independence.md` → "The roster grows at runtime".

**None of `CounterIntelBudgets`, `FactionSecurityPolicies` or `FactionBorderPolicies` can report its
own omission.**
`CounterIntelBudgets::available` answers `scalar_zero` for a faction with no row and
`FactionSecurityPolicies::policy` answers its `default_policy` and `FactionBorderPolicies::is_open`
answers open — each of which *is* the seeded value — so a forgotten faction is silently
indistinguishable from a seeded one at every reader. That is why both policy resources carry a
`contains`: the row's presence is the only thing a test can assert on.
## THE MAP DECIDES THE CEILING, AND THE SIM IS THE AUTHORITY

**How many peoples a map can seat is stated once**, in `systems/worldgen.rs` beside the placement it
constrains:

| Function | Answers |
|---|---|
| `max_faction_starts(grid, min_separation, land_fraction)` | how many starts fit at ONE separation — `area / (d² · √3/2) · √land_fraction`, rounded, never below 1 |
| `faction_start_land_fraction(presets, preset_id)` | the land share to discount by: that preset's `target_land_pct` |
| `archetype_ceiling(site_count, earlier_total)` | `max(0, site_count − 1 − earlier_total)`: the human seat is the 1, `earlier_total` the starts of earlier archetypes |
| `archetype_capacities(archetypes, grid, land_fraction)` | per archetype, in catalog order: `site_count` (`max_faction_starts` at ITS separation) and the `default_count` a New Game control **pre-selects** |
| `unattended_archetype_counts(archetypes)` | what a process **nobody picked for** builds a world with — each archetype's `default_count` pin, else 0 — see the split below |
| `granted_archetype_counts(requested, archetypes, grid, land_fraction)` | what a request is actually granted, **clamped in catalog order** against the earlier GRANTED counts, warning `worldgen.archetype_count_clamped` with both numbers per clamp that binds |

### Hex-lattice sites, one lattice per archetype

Each archetype has its own separation, so each has its own lattice of start sites:
`site_count_k = max_faction_starts(grid, archetype_k.min_separation, land_fraction)`. Placement lays
archetypes down in catalog order, and **every start of an earlier archetype (and the human seat)
consumes one site of a later archetype's lattice, one for one**:

`ceiling_k = max(0, site_count_k − 1 − Σ_{j<k} count_j)`

For `k = 0` that is the old `starts − 1`. A **default** per archetype is its `default_count` pin if
set, else `floor(ceiling_k × default_share)` when the archetype sets a `default_share`, else
`min(ceiling_k, DEFAULT_ARCHETYPE_COUNT_FLOOR + ceiling_k / DEFAULT_ARCHETYPE_COUNT_CEILING_DIVISOR)`
with `ceiling_k` computed against the earlier archetypes' **defaults**; a ceiling of 0 gives a default
of 0. One function computes all of it, and boot, `new_game`, `ResetMap` and the query all call it.
The client does **not** restate the pre-selection: it receives `site_count` and `default_count` per
archetype and computes only the ceiling above from the earlier rows' current counts (the contract is
the comment on `ArchetypeCapacity` in `command.proto`).

### An AREA estimate discounted for water, not a lattice count

Points held at a minimum distance `d` are a packing problem, and the densest packing in the plane is
the hexagonal one, whose cell area is `d²·√3/2`. Dividing the map's area by that cell is the natural
smooth estimate of *"how many starts that far apart fit"*, and the sea is then discounted out of it.

**The lattice count it replaced was a bad model, not merely an optimistic one.** It counted points
at `0, s, 2s, …` per axis — `⌊(extent−1)/d⌋+1` each way — which is a **step function of the grid**,
and the steps were coarse enough for a player to see: at a separation of 20 the shipped Small
(66×42) and Standard (80×52) grids both fit 4 columns × 3 rows, so both offered **11 rivals**,
though Standard has half again the area. The whole shipped ladder read 5 / 11 / 11 / 23 / 27. The
area form has no steps, and it separates them.

> #### ⛔ `√land_fraction` IS AN AFTER-THE-FACT FIT TO 25 POINTS, NOT A DERIVATION
>
> A sweep of 25 generated maps (the 5 shipped grids × 5 seeds) measured what the land **actually**
> seats without the picker relaxing: **4-6** starts on Tiny, **5-7** Small, **8-9** Standard,
> **11-13** Large, **15-20** Huge. Against those, a plain `land_fraction` multiplier came in about
> **2× under** — a spaced lattice samples clumped continents far better than a uniform-area model
> does, so scaling the area by the land share double-counts the loss — while **`√land_fraction`**
> landed within the noise of their means.
>
> The square root is **the shape that matched the measurement**. There is no argument from first
> principles behind it, and a change to worldgen's continent shaping (`macro_land`, erosion, the
> contour anchor) is a reason to **re-measure**, not to trust it.

**It is an estimate, so it can be wrong in both directions**, and only one of them is affordable:
the relaxation below degrades gracefully, so **over-promising costs spacing while under-promising
costs a seat nobody can ask for**. It is calibrated to sit at or just under the measured means for
that reason — which also means it is no longer the *achievable* count the lattice was. The
relaxation is the net beneath it, not a competing rule.

### What each shipped map size offers and pre-selects

At the shipped archetype separations (`major` 20, `minor` 8 — `start_profiles.json`) and the
`earthlike` preset's `target_land_pct` of 0.38. The sizes are the client's (`clients/godot_thin_client/src/scripts/MapSizes.gd`); the sim
has no size registry, because a size is a number the player sends.

| Size | Grid | Measured major seats | Major `site_count` (ceiling = −1) | Major default | Minor `site_count` | Minor default |
|---|---|---|---|---|---|---|
| Tiny | 56×36 | 4-6 | **4** (3) | **2** | **22** | **4** |
| Small | 66×42 | 5-7 | **5** (4) | **3** | **31** | **6** |
| Standard | 80×52 | 8-9 | **7** (6) | **4** | **46** | **10** |
| Large | 104×64 | 11-13 | **12** (11) | **6** | **74** | **16** |
| Huge | 128×80 | 15-20 | **18** (17) | **9** | **114** | **26** |

The major columns are the old single-roster table (ceiling 3/4/6/11/17, default 2/3/4/6/9) unchanged.
The **minor default** is a quarter of what fits: `floor(0.25 × ceiling_minor)` (`minor.default_share`)
against the minor lattice *after* the majors' defaults have taken their sites
(`ceiling_minor = site_count − 1 − major_default`), so a Standard map pre-selects 10 minors beside
4 majors. `major` sets no share and keeps the floor-plus-half rule (2/3/4/6/9). A `default_count`
pin on `minor` overrides the share.

Pinned by `core_sim/tests/faction_start_capacity.rs`, which reads the levers out of the shipped
configs rather than restating them, so a tuning change to any of them has to look at this table
and agree to it. The pre-selections are also asserted as *properties* there — strictly increasing
across the five sizes, all five distinct, each within its own ceiling — so a retune has to keep the
shape as well as agree to the numbers.

> **The consecutive area ratios, for whoever next asks whether the sizes are far enough apart:**
> Small is **1.375×** Tiny, Standard **1.501×** Small, Large **1.600×** Standard, Huge **1.538×**
> Large. Tiny→Small is the tightest step in the ladder by a clear margin. It costs nothing today —
> the pre-selection rule below separates them anyway — but it is the pair to look at first if the
> two ever need to read as meaningfully different worlds.

### ⛔ THE OFFER AND THE UNATTENDED ROSTER ARE TWO NUMBERS, AND THEY ARE NOT THE SAME PATH

A New Game screen **pre-selects `DEFAULT_ARCHETYPE_COUNT_FLOOR + ceiling / DEFAULT_ARCHETYPE_COUNT_CEILING_DIVISOR`**
per archetype with no `default_share` — `1 + ceiling/2` in integer arithmetic, then clamped to the
ceiling. An archetype with a `default_share` (`minor`: 0.25) pre-selects `floor(ceiling × share)`
instead; the share is validated finite and in `(0, 1]`, and a `default_count` pin beats both. The floor term is one rival on
any map that can seat one, because a world with nobody else in it is the thing this game is least
interesting as; the divisor adds half of what the map holds on top, which is far enough below the
ceiling that the pre-selection is never the cramped end a player has to dial back from. The clamp is
what keeps a degenerate grid (a ceiling of 0 or 1) from pre-selecting a start it has nowhere to put.
The floor and divisor are **named constants, not config levers**, because `default_count` already pins
the pre-selection outright; `default_share` is the per-archetype lever for a share of what fits.

> **A share of the ceiling cannot express this ladder — which is why the rule's SHAPE changed and
> not its constant.** The pre-selection used to be `DEFAULT_AI_FACTIONS_SHARE_OF_CEILING` (0.34,
> floored) of the ceiling, which gave Tiny and Small the same **1**: at ceilings of 3 and 4 no single
> fraction separates them while also keeping Standard, Large and Huge apart. Two map sizes that
> pre-select the same count read as the same world on the one control that says how populated a game
> will feel. `1 + ceiling/2` gives 2/3/4/6/9 over 3/4/6/11/17 — strictly increasing, all distinct,
> and starting with company rather than with a number the player has to notice and raise.

**An unattended process gets none of that.** `build_headless_app`, a test harness, and a `new_game`
that listed no count for an archetype all resolve through `unattended_archetype_counts`, which is
`UNATTENDED_ARCHETYPE_COUNT` — **none** — unless the archetype's `default_count` pins a number. There is still no
AI driving a rival, so a faction nobody asked for would sit and pass; the split is what lets the
screen offer a populated world without a `cargo run` server quietly gaining peoples.

**A client that shows the pre-selection must SEND it.** Leaving an archetype out of `new_game`'s
counts is a request for its unattended count, not for the number the capacity query just answered
with.

**Clamped, never refused.** A player who asked for more peoples than the map holds still gets a game;
refusing would leave somebody who moved a slider with no world at all. Every path that takes counts
— boot, `new_game`, `ResetMap` — goes through `granted_archetype_counts`, so there is one
implementation of *"the map decides"*. (An archetype **id the profile does not carry** is the one
refusal: `new_game.rejected=unknown_archetype`, and no world is built.)

**There is no boot panic left to write.** The count is a `u32`, so `N >= 0` is the type; the only
other rule is the clamp, and it binds at boot the same way it binds at runtime — because the grid the
config file was parsed against is not necessarily the grid a world is built on.

### How the client learns the default and the max — a QUERY, not a header field

The New Game screen needs both numbers, and it needs them **for the grid the player is choosing**,
on a screen where **there is no world**. Neither half fits a snapshot header:

- The shipped server **boots idle** and publishes no frame at all until `new_game`, so a header field
  would be unavailable on exactly the screen that needs it.
- The ceiling is a property of the map **about to be built**. A header describes the world the server
  is running, which on the New Game screen is either nothing or the previous game.

So it rides the query channel — `QueryPayload::FactionCapacity { width, height, profile_id }` →
`QueryReply::FactionCapacity { archetypes: [{ id, display_label, site_count, default_count }] }`, one
row per archetype of the asked profile in catalog order (an empty or unknown `profile_id` reads as
the active profile) — answered by `answer_query` **ahead of the `world_active` gate**, from the live
`SimulationConfig` and the grid in the ask. That is character for character the arrangement `list_saves` already has, and for the same
reason: a player opens the load menu before there is a world too. **The `.fbs` is unchanged**; this
is the command protocol, not the snapshot.

The point of answering it at all is that the rule must not be reimplemented in GDScript: a client
computing its own spinner bounds would be a second copy of the ceiling, free to disagree with the
clamp the server actually applies.

> #### ⛔ THE ANSWER IS NOT PER-MAP: THE QUERY CARRIES NO PRESET
>
> `FactionCapacityQuery` is a width and a height. The land discount is a **preset** property, so
> `answer_query` takes it from the preset the **server currently holds** — its own
> `SimulationConfig.map_preset_id` — not from whatever the player has selected in a preset picker.
> On a preset whose `target_land_pct` differs sharply from the server's, the offered ceiling is
> wrong in whichever direction the difference runs.
>
> It is bounded twice and so is a misleading control rather than a broken world: `handle_new_game`
> re-derives the land fraction from the preset the world is **actually** built on and clamps against
> that, and the relaxation sits beneath that in turn. Fixing it properly means putting the preset id
> on the query — both halves, wire and client.

> **The answer is read off the config the SERVER currently holds**, while a `new_game` rebuild
> re-reads every config from disk (`config-loading.md` → staged overrides). A staged override to
> a start profile's separations between the ask and the pick would therefore move the ceiling under
> the answer. The clamp is what makes that harmless — the pick is granted down, never refused.

## Start archetypes — more than one kind of people in a world

A start profile carries an ordered `archetypes` array (`start_profile.rs` `StartArchetype`), and the
per-people opening **moved from the profile onto each entry**: `starting_units`,
`starting_knowledge_tags`, `inventory`, `opening_loadout`, plus `id`, `display_label`,
`min_separation` and `default_count`. Profile-wide fields (`victory_modes_enabled`, `food_modules`,
display text) stay on the profile. Validation: at least one archetype, unique ids, `min_separation > 0`
(`deny_unknown_fields` on the entry), and every archetype's loadout through the same checks. The
shipped `late_forager_tribe` has `major` (a 30-person band, kits in its default outfit, separation 20,
label "Rivals") and `minor` (a 12-person band, **no kits** in its default outfit, separation 8, label
"Minor peoples").

- **Roster ids are handed out in catalog order**: faction 0 is the human and always takes archetype 0,
  then archetype 0's rivals, then archetype 1's, and so on. The mapping is
  `StartArchetypeAssignment` (`from_counts`, `archetype_index`, `counts`), held in
  `SimulationConfig.start_archetype_assignment` beside `start_profile_overrides`.
- **⛔ Transient, NOT `SimState`.** It is rebuilt by every world-build path (boot, `new_game`,
  `ResetMap`) and read only by worldgen (`spawn_initial_world`: stock, knowledge, inventory, units,
  placement) and, on the same world-build pass, `outfit_band_with_defaults` (each faction's default
  outfit is its own archetype's). **Nothing after world build reads it** — what a faction was stocked
  with is on its bands — so a load rebuilds it only from the header's counts, and the post-build `UnpickableMaterial` check
  in `apply_starting_loadout` reads the human archetype's pick list. `carry_world_identity` carries it
  across a hot reload.
- **The wire** names an archetype by id: `new_game <preset> <w> <h> <seed> <profile> [<id>=<count> ...]`
  (`NewGameCommand.archetype_counts`); an archetype not listed is its unattended count, an unknown id
  rejects the command. `FactionCapacityReply.archetypes` carries `id`, `display_label`, `site_count`
  and `default_count` per archetype for the profile named by `FactionCapacityQuery.profile_id`.
- **The human's card is archetype 0's**: `CampaignProfileState` and `openingLoadout` on the frame
  describe the human seat's people.

## Personalities — the cultural lean a starting faction is born with

`src/data/personalities.json` (`personalities.rs`, `PERSONALITIES_PATH`) is a catalog of
`{ id, culture_lean: { <axis key>: offset }, weight }`. At world build every faction in the roster —
the human, the majors and the minors alike — draws one: a weighted pick from one `splitmix64` of
`map_seed ^ PERSONALITY_SALT ^ faction_id`, so the draw is a pure function of the world and the
faction. A faction born mid-game (fission, independence) draws nothing.

**An offset's sign follows the axis name**: the axis `a_b` runs from `−span` (pole `a`) to `+span`
(pole `b`), the convention the Syncretic↔Purist reads already assume (`receptiveness = 1 −
purist/span`). Shipped: `purist` `syncretic_purist +0.8`, `syncretic` `syncretic_purist −0.8`,
`warlike` `passive_aggressive +0.5`, `wanderers` `expansionist_insular −0.5`, `homebodies`
`expansionist_insular +0.5`, `steady` no lean; all weight 1.0.

The lean is applied to each **starting** band's culture **modifier**, not its baseline (the baseline
relaxes back to the parent province, so only the modifier persists): worldgen inserts a transient
`StartingCultureLean` component on the band, and `reconcile_band_culture_layers` hands it to
`CultureManager::attach_band_with_lean` on the band's first layer, which adds it to
`seeded_modifiers_for_band` (clamped to `±CULTURE_TRAIT_SPAN`) and then **removes** the component.
Fission's `attach_band_from_source` is untouched — a splinter inherits its source as it always has.

## Command authorization

Five gates, at five different distances from the player.

- **The seat, in the dispatcher, before the log.** `seat_authorizes(&SeatRegistry, ConnectionId,
  &Command)` (`bin/server.rs`) asks *is this connection the claimant of the faction this command
  names* — see "Seats" below for the model and for why the gate is in `dispatch_connection_command`
  rather than inside `apply_command`.
- **The seat again, on the query channel.** `query_seat_refusal(&SeatRegistry, ConnectionId,
  &QueryPayload)` (`bin/server.rs`) applies the same rule to the faction a *question* reads. A query
  is answered rather than applied, so it never passes the gate above; without this one the fog the
  per-seat frame buys is undone one channel over — see "A question is gated too" below.
- **Membership, once, at `apply_command`** (`bin/server.rs`). `commanding_faction(&Command)` names
  the faction *issuing* each command — deliberately exhaustive with no `_` arm, so a new verb must
  state whether it is somebody's order or the server's own business. A command whose faction is not
  in the registry is dropped with `warn!(target: "shadow_scale::command", …
  "command.rejected=unknown_faction")` and never reaches its handler. It emits **no**
  `CommandEventFailure`: the feed is per-faction, and filing a failure under a faction that does not
  exist is the exact defect the gate removes (before it, such a command ran to its handler and was
  refused downstream by `no_such_band` / `wrong_faction`, which reads as a real faction that happens
  to own nothing).
- **The seat count, for the verbs that only make sense alone.** `solo_only_verb(&Command)`
  (`bin/server.rs`) names the verbs a *shared* world refuses whoever sends them; `seat_authorizes`
  applies it against `SeatRegistry::is_shared`. See "Fog off is a solo verb" below — it is the whole
  set, and the one gate keyed on how many players there are rather than on who asked.
- **Ownership, per resolver.** `resolve_starting_unit_entity`, `resolve_expedition_entity` and
  `band_entity_and_tile` all require `cohort.faction == faction`: a band id is a durable, guessable
  handle, so a resolver matching on the id alone would hand a caller another faction's band.
  `road_verb_refusal` *also* checks band ownership and is what produces the message a player reads
  ("Band {id} is not one of your people…"); the resolver's gate is defence in depth behind it, not
  its replacement.

**A faction in a payload is gated when the verb ACTS AS it, and free when the verb only NAMES it.**
The distinction is the verb's own, not the envelope's: `Command::QueueEspionageMission` carries
`QueueMissionParams::owner`, and `handle_queue_espionage_mission` takes the agent out of *that*
faction's roster and spends *that* faction's budget — so `commanding_faction` returns it, exactly as
it returns the `faction` on the envelope of `UpdateCounterIntelPolicy` and `AdjustCounterIntelBudget`.
A **target** is the free half: `QueueMissionParams::target_owner` is who the mission is aimed at, and
`resolve_shipment` deliberately never asks faction at all — a cross-faction trade destination works by
construction.

The two espionage **catalog** verbs, `UpdateEspionageGenerators` and `UpdateEspionageQueueDefaults`,
name no faction anywhere: they edit `EspionageCatalog` — the agent-generator templates and the queue
defaults — which is world tuning of the same shape as `SetCrisisAutoSeed`. `commanding_faction`
answering `None` for those two is a statement about their payload, not an exemption.

> ⛔ **THE `None` ARM IS NOW AN AUTHORIZATION DECISION, WHICH IT WAS NOT BEFORE SEATS.**
> `commanding_faction` used to feed only the membership check, so answering `None` for a
> faction-bearing payload merely skipped a registry lookup — invisible. `seat_authorizes` reuses the
> same classifier, so `None` now reads *"anybody may send this"*. That is how a queued espionage
> mission came to be sendable with another seat's `owner`: the arm was written when it cost nothing.
> A new verb carrying a faction in its payload must say which half it is.

## Seats — a connection claims the faction it drives

> **The sim knows seats. It never knows who fills one.**

A world has N faction seats — the `FactionRegistry` roster above. A seat is **occupied** by whatever
command-socket connection has claimed it, or **vacant**, and that sentence is the whole model of "who
is playing" (`docs/plan_multiplayer_seats.md` §1). A human client and an AI process are the same kind
of thing: a socket, sending commands. `core_sim/src/seats.rs` holds the model;
`bin/server.rs` wires it.

**None of it is `SimState`.** A save is a world with N seats, and who sat in them is a fact about
*this process's sockets*. `SeatRegistry` and `SeatTurnGate` are therefore **main-loop locals** beside
`world_active` and `command_log`, not `Resource`s — which is also why `sim_state_coverage.rs` has no
row for them and must not gain one.

### A connection has an identity, and the seat names the faction

`spawn_command_listener` mints a fresh opaque `ConnectionId` per **accepted socket**; the command
channel carries `(ConnectionId, Command)` rather than a bare `Command`. Before that the faction a
command acted on was whatever the client wrote on the wire, and the only check was "does this faction
exist" — so any connection could command any faction.

`ConnectionId::INTERNAL` (0) is the **server's own voice** — the config-file watchers and the
in-process `CommandSenderResource`. The allocator starts at 1, so it can never collide with a socket,
and it holds no seat, which is exactly right for what it sends: world verbs that name no faction.

**A claim is `CommandPayload::ClaimSeat` (proto field 71) and its answer rides `QueryReplyEnvelope`**
— the command socket's one way back, the same envelope a save's answer uses. No new port, no second
socket. The answer carries a freshly minted `seat_token`: the claim is what ties a seat's command
socket to its stream socket, and the token is what the **stream socket presents** — `network.rs`'s
greeting, which `snapshot-socket.md` describes. So the order is fixed: claim first, then connect the
stream and greet with the token you were handed.

#### A token is a secret; the connection id is an identity

`SeatToken` is a **random `u64`, minted per granted claim** from `rand::thread_rng()` (the OS-seeded
CSPRNG `core_sim` already depends on) and held in the registry beside the `ConnectionId` that claimed
the seat. The two are separate values because they answer opposite requirements:

| | `ConnectionId` | `SeatToken` |
|---|---|---|
| Minted by | `ConnectionIdAllocator`, a sequential counter | `SeatToken::mint()`, at random per **claim** |
| Read by | a **human**, in log lines (`connection=5`, `command.rejected=… connection=7`) | the **server**, resolving a stream greeting to a seat |
| Wanted property | short and followable across a session's log | unguessable — a bearer is sent that seat's private world |

Making the *identity* random would have cost the log its readable connection numbers; leaving the
*token* sequential meant `1, 2, 3` bought another seat's frames. Splitting them is also what lets the
identity stay in the log while the secret stays out of it: **a token is never logged, whole or in
part.** `SeatToken`'s `Debug` is redacted and it has no `Display`, so a `{:?}` or a `%token` cannot
leak it; `seat.claimed` names the connection and the faction, which is the half a human wants.

Two consequences worth stating:

- **The sentinel is excluded by construction.** `0` means *"no token"* everywhere downstream — a
  refusal's reply (`NO_SEAT_TOKEN`), `SeatToken::NONE`, the fallback for a peer that greets with
  nothing — so `mint()` draws from the range strictly above it rather than filtering after the fact.
  A collision *between* live tokens is deliberately not checked: over a `u64` the birthday bound is
  orders of magnitude beyond any seat count.
- **Re-claiming a seat mints a new secret.** The token belongs to the claim, not to the connection,
  so a released seat's old token names nothing from that moment — which is the same property
  `set_seats` gives the delivery side (`snapshot-socket.md`).

`command.proto`'s `ClaimSeatReply.seat_token` comment carries the same contract, in the same words:
that comment is the **only** statement of it a third-party client author reads, so a `.proto` calling
it a legible connection id invites exactly the logging the redacted `Debug` makes unrepresentable in
Rust and the client mirrors with `SEAT_TOKEN_LOG_REDACTION`.

⛔ **A token never enters the simulation.** It is session state like the rest of `seats.rs`: not in
`SimState`, not in the command log, not in a published frame, and drawn from a source no `map_seed`
can reach. That is what keeps `determinism.rs` and `replay_determinism.rs` blind to it — a token
drawn from a sim RNG would have made a replay reproduce a secret, and a seeded one would have made it
predictable.

Three refusals, all in `SeatRegistry::claim` and all reaching the client as a
`sim_runtime::commands::seat_error` token:

| Token | When |
|---|---|
| `unknown_seat` | The faction id is in no seat of this world's roster |
| `seat_occupied` | Another live connection holds it — **first claim wins**, and there is no takeover because claiming is not authentication |
| `already_seated` | This connection already holds a seat. One seat per connection, so even re-claiming the seat it already holds is refused rather than silently moved |

A closing connection's read loop delivers `Command::ReleaseSeat` — not a wire payload, so no client
can free another's seat — which is what makes "occupied" honest: a crashed player process can
reconnect and claim again. `retain_claimed_seats` drops the claims a world rebuild (`new_game`,
`reset_map`, a load) leaves naming a faction the new roster does not have.

### The gate refuses; it never rewrites

A faction-bearing command from a connection that does not hold that faction's seat is **refused and
logged** (`command.rejected=not_this_connections_seat`), never re-addressed to the seat the connection
actually holds: a silent correction would apply *something* and hide the client bug that sent it (plan
§4.1 — *"an error, not a hint"*). It follows that a connection which has claimed no seat may send only
the commands `commanding_faction` answers `None` for.

> ⛔ **The gate is in `dispatch_connection_command`, ahead of `log_dispatched_command` — deliberately
> not inside `apply_command`.** The dispatcher logs a command *before* it applies it, and
> `apply_command` is **also the replay path**. A refusal raised inside `apply_command` would leave the
> refused command sitting in the timeline, where a replay — which has no connections and no seats —
> would apply it. A command that was refused never happened, so it never enters the log.
> `commanding_faction` is still the only place a command's faction is read; the gate only asks the
> registry about the answer.

**A refused command publishes nothing.** `dispatch_connection_command` returns whether the seat gate
let the command through, and the loop `continue`s past `settle_open_turn_and_publish` on a refusal:
nothing about the world or the seats changed, so there is no turn to settle and no frame to send. The
republish it used to do was half of a loop — the client reconciles its fog preference against every
snapshot, so a refused `set_fog off` produced a frame that produced the next `set_fog off`, one per
applied frame (#1137; the client half is `client/fog-of-war.md` → "A disagreement is SENT ONCE").

The client cannot learn of a refusal from the reply, so the snapshot says whether fog may go off:
`VisionSection.fogOffAllowed` (carried on every frame, like `fogEnabled`) is `SnapshotAudiences::
fog_off_allowed` — false while more than one seat is occupied, the same claims `SeatRegistry::is_shared`
reads. The client uses it to tell the player why fog cannot be turned off and to re-ask once it
reopens. Both edges publish: a **release** through `release_seat_and_settle`, and a **granted claim**
through `claim_seat_and_publish` (a recapture, no turn, so the seated player is told at once rather
than at the next turn). **A claim recaptures only when it flips `fogOffAllowed`** — the second seat,
never the first or the third. Every recapture builds one frame per occupied seat, so a claim that
republished unconditionally made seating N rivals cost about N²/2 captures. A refused claim
publishes nothing.

**The claim that makes the world shared turns fog ON.** A player who turned fog off while alone
would otherwise keep a clear map beside a rival while the client, reading `fogOffAllowed`, says fog
stays on. `claim_seat_and_publish` sends `SetFogEnabled { enabled: true }` through
`dispatch_connection_command` — the same path a client's `set_fog on` takes, so the herd list, the
raster and the held-section restatement all follow — and logs `fog.forced_on reason=world_shared`.
Nothing turns it back off when the player is alone again: the client re-sends its saved preference
once `fogOffAllowed` returns to true.

**Host verbs go the other way.** `Rollback` and `Turn` move the world for *everyone* — the first
rewinds it (a debug tool with one player, a grief vector with several, plan §4.4) and the second
resolves it — so a **seated** connection may not send them. "Host" is defined as *holding no seat*:
the operator channel (the Inspector, the CLI, `ConnectionId::INTERNAL`). That is as much authority as
this phase can express, claiming being explicitly not authentication, and it buys the property the
plan asks for — a *player* cannot rewind the world the other players are in.

### Fog off is a solo verb, and a seated second player closes it

`fog_enabled` is read by the **capture**, not by a renderer. `snapshot_forage_patches`'
`improvement_is_legible` short-circuits on `!fog_enabled`, so with fog off *every* seat's frame
publishes every rival patch's `owner`, its cultivation and field progress, its rung yields and its true
`carrying_capacity`; the foreign-band redaction drops to tier 2 for every band on the map, and
`herd_is_visible` stops filtering. So `set_fog` is a convenience while there is nobody to disclose to
and a **disclosure switch** the moment there is — which is what the callout under "the herd path's
visibility seam" forbids it from becoming.

The rule is therefore about the *world*, not about the sender: `solo_only_verb` names the verb and
`SeatRegistry::is_shared` answers whether a second seat is occupied, and a refusal is logged
(`command.rejected=another_player_is_seated`). With one seat — single player, the `F` key, the Options
switch, every dev session — nothing changes at all, and the switch opens again when the second player
leaves.

**Only turning fog OFF is gated; turning it back ON is never refused.** Fog on hides, so it discloses
nothing. Gating both directions stranded a world: a client pushes its "fog off" preference on turn
one, an AI rival claims its seat afterwards, and from then on nobody could fog the world again (a
playtest found it; `fog_off_is_refused_once_a_second_seat_is_occupied` pins both halves).

> ⛔ **THIS IS DELIBERATELY NOT A HOST VERB.** "Host" means *holds no seat*, and any process may
> connect and simply decline to claim one — so host-gating `set_fog` would move the hole rather than
> close it. It is refused from the operator channel too, for the same reason it is refused from a seat:
> with two players in the world, fog off discloses both of their worlds to both of them.
>
> Nor is it only a grief vector. The client pushes its local `ClientSettings.fog_of_war_enabled`
> preference and re-checks it on every snapshot, so **two players with opposite preferences would flip
> the world's fog against each other indefinitely**, one command per frame each.

After a rollback the world is behind every occupant's memory and plans. The full frame
`handle_rollback` publishes **is** the `Command::Resync` answer — and there is one per seat.
`publish_full_frame_for_all()` re-baselines every seat and `deliver(seat, frame)` addresses each
frame to that seat's own stream clients, so a rewind hands no seat another's world;
`rollback.resync_delivered` names who each one was for, one line per claimant.

### A question is gated too, and a refusal comes back as a reply

Six of the queries carry a client-supplied `faction_id` and are answered out of that faction's
private state — `DenialRaidForecastQuery` (the party needed to break a herd, bounded by that band's
workers), `HuntCrewTakeQuery` (a per-crew-size take curve), `WorkPartyForecastQuery` (a far row's
caravan), `ForageCrewTakeQuery` and `DepositCrewTakeQuery` (a working's per-crew-size cut, off the band's gear and rows) and `StaffingPreviewQuery` (a dry run of the band's whole restaff, off its labor allocation). A connection asking one of them about
another seat's faction is refused: same disclosure class as a foreign band's internals on the frame,
one channel over.

**A query is not an order, so it has its own classifier.** `Command::Query` is in
`commanding_faction`'s `None` set deliberately — the same precedent `ClaimSeat` sets beside it — and
routing a question through the order path would put it in the replay log, in the command-failure feed
and through `apply_command`'s membership check, none of which a question belongs in. So
`querying_faction(&QueryPayload)` names the faction a *question reads*, and `query_seat_refusal` asks
`SeatRegistry` about the answer in the loop's `Command::Query` arm, ahead of `answer_query`. Like
`commanding_faction` it is an **exhaustive match with no `_` arm**: a sixth question is a compile
error until it declares whether it names a faction, because the leak a wildcard allows is invisible
in a single-seat game.

| Asked by | About | Answer |
|---|---|---|
| the connection holding that faction's seat | its own faction | answered on the merits, exactly as before seats existed |
| any other connection, seated or not | someone else's faction | `QueryReply::Error(query_error::NOT_YOUR_SEAT)`, logged `query.refused=not_this_connections_seat` |
| any connection at all | `ListSaves`, `FactionCapacity` | answered — neither names a faction |

⛔ **The refusal is delivered, never dropped.** A refused *command* returns silently (the client learns
from the world not changing), but a client that asked a question is holding a forecast sheet open
waiting for the answer, so a dropped query is a sheet that spins forever. The refusal rides
`QueryReplyEnvelope` like any other, and `ForecastQuery.gd` renders the token through the same failure
line it renders `unknown_herd` with.

`ListSaves` and `FactionCapacity` are exempt because they name no faction *and* are asked from
`LandingScreen.gd` before `Main` exists — before a world, and therefore before any seat — and are
answered ahead of the `world_active` gate so the load menu opens with no world. The client mirrors
this split from the other end in `bridge/query.rs`'s `names_a_faction`, which puts the three
faction-bearing questions on the seated command link and keeps the two faction-free ones on a
connection per round trip.

### Waiting is the default; auto-submit is the timeout

`TurnQueue` awaits every registered faction, control-blind, and needs no seat knowledge. The seat
model decides *which of those the live loop waits for*, in `SeatTurnGate::assess`:

- **A vacant seat never holds the turn.** It is not in the wait set, and the resolve auto-submits it.
  That is what makes a single-human game with N vacant rivals behave exactly as it always has.
- **The turn is only in flight once an occupied seat has submitted.** Without that precondition a
  connected client that never sent orders would find the server resolving turns underneath it every
  `seat_turn_timeout_seconds`, and a server with no seat claimed would resolve them in a hot loop.
  *"Somebody is waiting"* is the whole justification for a timeout, so it is also its precondition.
- **The timeout applies to AI seats only.** A claim says whether it is an AI seat (`ClaimSeatCommand.ai`,
  proto field 3; `SeatRegistry::claim_as`): `sim_ai` and the launcher's rivals claim with `ai: true`, the
  Godot client does not. `assess` arms and fires the deadline only when every silent occupied seat is an
  AI seat; a silent occupied human seat holds the turn (`TurnWait::Wait { deadline: None }`) for as long as
  it is occupied. A release or disconnect still vacates the seat and the turn resolves. A real online game
  may want a limit for every seat; that is a later lever.
- **An occupied AI seat still silent when the wait runs out is auto-submitted** and the turn resolves
  without it — the wedged-process breaker (plan §4.2). The
  deadline is per turn, measured once from the first occupied seat's submission, so a later command in
  the same turn does not push it out.

The main loop blocks on `recv_deadline` when a wait is armed and on plain `recv` when it is not, so an
idle server is still idle.

**A `ReleaseSeat` re-assesses the gate, because vacating a seat is exactly the input that changes its
answer.** With one seat submitted and another silent the gate is armed on the silent one, so its
disconnect makes `assess` answer `Resolve` — a vacant seat never holds the turn — and the remaining
players must not sit out `seat_turn_timeout_seconds` for somebody who has gone. `assess` is consulted
only by `settle_open_turn` or on a deadline wake, so `release_seat_and_settle` is the release and the
settle in one function: the loop's arm `continue`s past the settle at the foot of the loop, and the
two halves being separable is what let the second go missing.

> ⛔ **THE TIMEOUT IS A LIVE-PATH SCHEDULING DECISION AND NEVER A RULE INSIDE THE RESOLVE.**
> `resolve_turn_with_auto_orders` keeps its **unconditional** force-submit because `LogEntry::Turn`
> re-enters it on replay. A real seat's submission is a logged `Command::Orders`, so a replay finds
> that faction already submitted and the force-submit catches exactly the seats the original run
> auto-submitted — the vacant ones and the ones that timed out. **Replay is correct by construction
> rather than by reproducing a timer**, and nothing on the replay path consults a clock. Auto-submitted
> orders are deliberately *not* logged: a synthetic `Orders` entry would be a second copy of the same
> fact, free to disagree with it.

**`handle_order_submission` does not resolve the turn.** It used to, which put a resolution inside
`apply_command` — the replay path — so that turn carried no `LogEntry::Turn` and
`CommandLog::prefix_len_for`, which counts those to find "the world at tick N", could not see it: a
rollback to that tick reported it out of reach. `resolve_and_log_turn` is now the one place the live
path resolves and logs, and both the host's `Turn` and a seat-driven resolution go through it.

### One frame per seat, and an unseated connection gets none

**A published frame is one viewer's world, so a world with N occupied seats captures N frames.**
`capture_snapshot` loops over `SnapshotAudiences` — the seats, rewritten from `SeatRegistry` whenever
one is claimed or released — and hands the publisher one snapshot per seat. **An empty list means the
single `ViewerFaction`**, which is the idle boot app, every library test, and a server before its
first claim; it is not a fallback for a *connected* client that holds no seat.

`SnapshotAudiences` is the one piece of the seat model that **is** a resource, and only because the
capture is an ECS system and has to read it. It is still session state and carries no world: it sits
in `sim_state_coverage.rs`'s not-sim-state table with its reason, beside `SnapshotHistory`.

> ⛔ **PUBLICATION STATE IS PER SEAT, AND SHARING ANY OF IT IS A SILENT DEFECT.**
> `SeatPublishState` — every `Whole`/`Indexed` baseline, the publication `frame_seq`, the
> `command_events` cursor, the encoded bytes and the seat's own ring — is a statement about *what
> this client currently holds*, so there is one per audience. Two seats sharing one would give each
> a delta chain with gaps in it (a client drops a delta whose `base_frame_seq` it is not holding) and
> an event feed missing whatever the other seat's frame took (`event-feed.md`). What stays
> world-level in `PublishState` is the **sink** and the last frame's profile.

**A seat's publication state is created by its first publication and dropped when the seat is
released.** A fresh state has `frame_seq == 0`, which is what makes a joining seat's first frame a
full baseline rather than a delta against rows it never received; and a stale one left behind by a
disconnect would baseline the *next* occupant of that seat against a world it has not been sent.

> ⛔ **A SEAT'S FIRST PUBLICATION IS ITS BASELINE WHATEVER THE `Publication` KIND — INCLUDING A
> RECAPTURE.**
> A recapture deliberately *holds* its baseline, which is what makes its deltas cumulative
> (`turn-profiling.md`). Held on a state holding nothing there is no baseline to hold and nothing
> cumulative to preserve, and what it produced instead was a delta naming `base_frame_seq == 0` — a
> frame the client cannot apply. It dropped it, asked to resync, and `publish_full_frame_for` answered
> `resync.no_world` because the same arm pushed no ring entry either; after the client's retry budget
> it reported a **live** world as gone. `SeatPublishState::publish` states the rule once, at the top,
> so it holds by construction rather than by each creation path remembering to force a turn first.
>
> Both paths reach it in normal play: a command-link reconnect drops the state (`sync_seat_delivery`)
> and the next world-mutating command recaptures onto the fresh one; a turn is merely the case that
> happened to be covered.

**A rollback rewinds every seat, and each to its own frame.** `handle_rollback` recaptures — which
builds a frame per audience — then `reset_all_to_latest_entry` + `publish_full_frame_for_all`, one
fresh full frame per seat, delivered to that seat's own stream clients. The publication **sequence**
is deliberately not rewound; `turn-profiling.md` has why. `Command::Resync` is the same thing for one
seat, and it is answered by the **dispatcher** rather than by `apply_command`: a resync is about a
*connection*, `apply_command` has none, and it is the replay path (so `Resync` is not replayable
either — replaying it would re-publish a frame for a socket that is gone). A resync from a connection
holding **no** seat is answered with nothing, because there is no world to name and no client to send
it to.

## Every faction gets land, people and an opening

Worldgen places **every registered faction**, not faction 0. `spawn_initial_world` takes the
`FactionRegistry` and loops the roster over the four things a people needs to exist: a start tile, a
spawned roster of bands around it, the profile's seeded stockpile, and the profile's seeded
knowledge. There is no `PLAYER_FACTION` constant any more — it was the single place the whole
opening was hard-wired to `FactionId(0)`, and every one of its readers now asks the roster.

**The registry is an `Option<Res<..>>` in that system**, like the start-kit handles beside it:
`build_headless_app` inserts it before Startup, but 44 hand-rolled test `World`s do not, and worldgen
must not panic on them. Absent reads as `FactionRegistry::default()` — the one human faction those
worlds have always had.

### The starts are scored once and picked greedily, a minimum distance apart

`faction_start_tiles` scores every land tile with `score_start_tiles` — **the same per-tile scoring as
before, unchanged**, because this arc changed *selection*, not what makes ground good — **once**, and
then lays the archetypes down in catalog order through `place_archetype_starts`, each at its own
`min_separation` against EVERY start already placed: majors first (the human, faction 0, still takes
the argmax), then the minors into the gaps. Both passes below run **per archetype**, and the relaxed
pass warns `worldgen.start_separation_relaxed=unachievable faction= archetype= min_separation= achieved=`.
It picks one start per faction:

- The **first** pick is the argmax over every land tile, so a one-faction world opens on exactly the
  tile it always has. Pinned by `multi_faction_start::a_one_faction_world_opens_on_the_tile_it_has_always_opened_on`.
- Each **later** faction takes the highest-scoring remaining tile that is at least its archetype's
  `min_separation` from every start already picked (of any archetype).
- **Ties keep the strict `>` over the row-major scan**, so the lowest `(y, then x)` maximum wins.
  Determinism is load-bearing: a replay that picked a different maximum would build a different world
  from the same seed. A real map's winner is a wide *unique* maximum, so the tie-break is only
  observable on a synthetic grid — which is where `start_tile_selection_tests` guards it.
- **Distance is Euclidean, compared squared**, matching the curated food-site pass's `min_spacing`
  idiom, so the file has one notion of "far enough apart".

> #### Relaxation degrades GRACEFULLY, and never fails
>
> **A cramped map is a worse world, not a dead one** — a faction left unplaced has no land, no band
> and nobody to play it, which is a strictly worse outcome than two peoples starting near each
> other. So `faction_start_tiles` never refuses a faction. It picks in **two passes**:
>
> 1. among the candidates that clear the archetype's `min_separation`, **the highest score**;
> 2. when none clear it, **the candidate that maximises the minimum distance to every start already
>    placed (of any archetype)** — score is only the tie-break, and the row-major `(y, then x)` order breaks the rest,
>    so determinism is unchanged. It warns
>    `worldgen.start_separation_relaxed=unachievable` with the faction, the target and the distance
>    actually achieved.
>
> > ⛔ **Pass 2 is NOT "take the best remaining tile", and that rule — the one this arc originally
> > shipped — was the bug.** Good ground clusters, so the highest-scoring *remaining* tile is
> > normally a **neighbour of the start that just took the highest-scoring tile outright**. The
> > moment the separation stopped being satisfiable, peoples stacked on adjacent hexes: the worst
> > possible answer for the exact case the fallback exists to handle.
> >
> > Reported from a playtest and reproduced on `map_seed 10954655273796111774` at the shipped 80×52
> > earthlike grid. The separation is *met* there at 1/2/3 rivals (33.1 / 24.4 / 23.4 tiles) — the
> > trigger is the **rival count**, because the ceiling was then a land-blind lattice count and the
> > New Game screen offered up to 11 rivals on that grid. (It now offers 6 — the ceiling above is
> > land-aware — but the fixture keeps the 11-rival case: the relaxation is the net *beneath* the
> > ceiling and has to hold at any count something installs, and retiring the case would retire the
> > evidence with the offer.) Achieved minimum pairwise distance, before → after:
> > 8 rivals **9.5 → 17.1**, 9 rivals **1.0 → 16.8**, 10 rivals **1.0 → 16.0**, 11 rivals
> > **1.0 → 15.5**. Counts at or below 7 rivals are byte-identical — pass 1 is untouched.
> >
> > Guarded by `start_tile_selection_tests::a_separation_nothing_can_satisfy_spreads_the_starts_out`
> > (a flat grid whose four relaxed picks must be its four corners) and
> > `multi_faction_start::the_playtest_map_spreads_a_full_rival_roster_instead_of_stacking_it` (the
> > reported map at a full roster). Both fail at an achieved distance of **1.00** against the old
> > rule.

### `spawn_default_population_clusters` stays faction 0's alone

The no-`starting_units` fallback — a lattice of 1,000-person clusters around one point — is the
degenerate/debug path, and no campaign profile takes it. Giving every faction a copy would multiply a
scaffold, not place a people, so the call site passes `FactionId(0)` explicitly.

## `StartLocation` is per-faction, and two readers ask it faction-blind

`StartLocation` is a `BTreeMap<FactionId, UVec2>`. `position_for(faction)` is the ordinary read;
`anchor_position()` is the **map's** anchor — the lowest-id faction's start — for readers asking
about the world rather than about a people:

| Reader | Asks | Why |
|---|---|---|
| `snapshot/capture.rs` | `position_for(viewer_faction.0)` | a frame is captured for one viewer, so the wire's single `StartMarkerState` carries **that viewer's** opening ground. The `.fbs` is unchanged — there is no per-faction marker table |
| `fauna.rs` `spawn_initial_herds` | `anchor_position()` | the migratory-herd anchor is a property of the **map**, not of a people: long-range herds range across the whole world |
| the worldgen suites (`food_site_water_bias`, `graze_distribution`) | `anchor_position()` | they assert about the terrain, and have no faction to ask with |

`Default` is the **empty** map, which is what ~20 integration fixtures insert as scaffolding, so none
of them needed an edit. That shape change **bumped `SAVE_FORMAT_VERSION` to 7** — see the changelog
table on that constant, where per-faction victory is the row after it.

## One opening-loadout window PER FACTION

`stamp_starting_loadout` opens a window for the lowest `BandId` **within each faction**. It used to
take the globally lowest `BandId` carrying `StartingUnit` with no faction filter, justified by
worldgen hard-coding every cohort to `FactionId(0)`; that premise is gone. A globally-lowest pick
would hand the whole opening allocation to whichever faction happened to be placed first and leave
every other people unoutfitted — no kits, no material, and nothing on screen to say why.

## Defection is the unhappy trickle with the same-people filter lifted

Design of record: `docs/plan_band_fission.md` §Defection (#512). **One rule**: the wellbeing trickle
that moves people between a faction's own bands (`advance_population_migration`, `campaign.md` →
Layer 3b) also moves them to **another people's** band — nothing else about its shape changes.

- **Push.** Only a band below `migration.morale_threshold` sheds anyone, at
  `total × migration_move_fraction(morale)`. A well-fed band never loses a person.
- **Pull.** The destination's morale is `≥ attractive_morale` and `> source + min_morale_gap`, within
  reach of the source's home tile: `hex_distance − road_bonus <= base_reach`, a road between the two
  camps bringing a farther band in (`campaign.md` → Layer 3b has the seam).
- **Own people first.** The search keeps two bests — own people's and other peoples' — and takes the
  foreign one only when the own one is `None`. A foreign band that is happier than every own band
  still loses to any qualifying own band.
- **Perception is band-to-band.** A foreign destination must be tied to the SOURCE BAND by a live
  tie (`ConnectionLedger::tie_is_live(src, dst)`). A band with no `BandId` cannot be tie-checked and is
  never a cross-people source or destination. There is no faction-level contact question
  (`connections.md` → "The question a rider asks the ledger").
- **Consent is the receiver's.** `FactionBorderPolicies::admits(treaties, dst_faction, src_faction)`
  (below). A closed
  border leaves the leavers with no destination, and the existing *trapped* rule multiplies their
  grievance — so a closed border costs the people it shuts out, never the one that closed it.
- **Knowledge travels in proportion.** A cross-people move credits the destination people's
  `DiscoveryProgressLedger` with `scale_migration_fragments(source knowledge)` × `moved / total`
  (the source's pre-move total), and merges the same payload into the destination band's own
  `knowledge`. See `ecs-systems.md` → "Migration is the live path".
- **A remnant too small to staff itself goes over.** After a cross-people move, if the source's
  `available_workers(working)` is below `expedition_config.json` → `settle.parent_min_workers`, its
  `cohort.faction` becomes the destination's and `push_band_changed_hands_events` tells both peoples.
  The band keeps its entity, id, stores and kit, and takes its roads, its parties and (unless it
  clashes) its name — see below. A same-people move never triggers it.

**Order-independence.** Every destination is chosen from one entity-sorted pre-move snapshot, every
move is tallied before any is applied, and a band's faction changes only in the apply pass, after
every destination has been chosen — so which band flips and where people went never depends on
query order.

**The feed.** A cross-people move names the other people on both sides — `to=` on the source's
`migrated` line, `from=` on the destination's — each filed under its own faction; see
`event-feed.md` → "One EVENT, two ROWS".

### A band that changes people takes what is its own

`systems::labor::follow_the_band_to_its_new_people` runs once at the end of
`advance_population_migration`, after every band's faction is final, over that turn's flips in
`BandId` order:

| State | What it does on a flip |
|---|---|
| `routes::RoadKeeper.faction` | every road the band keeps is re-pointed at the new people, so it lights *their* fog. `RoadKeeper` carries the faction beside the band because the fog grant reads a faction; it must never disagree with the keeper band's own `cohort.faction` |
| `BandName` | **kept**, unless a band of the new people already answers to it — then re-minted on the **new** people's permutation through `BandNameAllocator::mint` (`band-names.md`), drawing slots until one no other band of theirs uses. Slots are injective per faction, so the draw ends. The collision set is read after the earlier flips of the same turn, so two bands going over together cannot land on one name |
| `ForagePatch::owner` / `Herd::owner` — the people who raised an improvement | every patch or herd the band has a labor row on (staffed or held at zero hands) and the **old** people own passes to the new people — **unless another band still of the old people works it too**, in which case the old people keep it. Only the owner moves; the rung and its build progress stay as they are. The shared-source test reads factions after every earlier flip this turn, so two bands of one people going over together take a patch they both worked |
| a party already out (`Expedition.home_band` → this band) | its `cohort.faction` follows (the party's families went over), and it carries the re-minted name if there was one. It folds back into its band through the ordinary `Returning` arm, which never asks a faction. The losing people hears nothing beyond the band's own `band_changed_hands` pair |
| the band's entity, `BandId`, stores, kit, bench, labor rows, declared builds, `StartingLoadout` window | keyed to the band itself, not to a people — nothing to move |

**What is deliberately NOT moved:** `ExpeditionMission::Trade::destination_faction` and every
`TransferCounterparty` — facts fixed at booking about whose band a shipment was addressed to, never
branched on.

Guards: `defection::{a_band_that_goes_over_takes_the_roads_it_keeps,
a_band_that_goes_over_takes_the_improvements_only_it_works,
a_band_that_goes_over_keeps_its_name_unless_its_new_people_already_use_it,
a_party_out_from_a_band_that_goes_over_goes_with_it_and_still_comes_home}` — each paired with its
control (a road another band keeps stays put; a patch a sibling of the old people still works stays
theirs; no clash, no rename).

### A detached party goes whole

`advance_party_defection` (Population chain, after `advance_population_migration`). A party carries
its **home band's** morale. Each turn the home band is below `migration.morale_threshold` **and** the
party saw — on its own sweep **this turn** — a foreign band within `base_reach` hex steps of the
party's tile (no road bonus — a party in the field is off the road) that passes the pull test against the home band's morale and belongs to an open people, the party
accrues `migration_move_fraction(home morale)` onto `Expedition::defection_pull`; any other turn
resets it to `0`. At `defection.party_pull_threshold` the whole party joins the best such band
(highest morale, ties to the lowest `BandId`).

- **"Saw this turn" is `PartySightings`**, a derived resource `advance_expeditions` fills from its own
  observe loop and `advance_party_defection` drains — not `Expedition::pending_contacts`, which is a
  report buffer that the comm flush empties, so it can say neither "this turn" nor survive the turn a
  party walks home past a camp.
- **The join is `fold_party_into_band`**, the homecoming's own routine: people, pack and any cargo
  land in the receiving band, which books them under `TransferCause::PartyDefected` (wire code `8`),
  naming the band the party was sent out from, so its food ledger identity still closes. The party's
  kit does not transfer — a homecoming does not return it either.
- **The losing people is told one generic line and nothing else** — *"Your scouting party has left
  your control."* See `event-feed.md` for what its detail may and may not carry.
- `defection_pull` rides `ExpeditionRecord` with the rest of the party, so a rollback or a load
  keeps a defection that was already under way.

### Open Borders — `FactionBorderPolicies`

One faction-wide bool per people (`default_open`), **default open for every faction**, seeded from
the roster (the roster-derived set above) and checkpointed in `SimState`, plus the people's
**per-people overrides** (`(host, from) → open`, `set_override`). `set_open_borders <faction>
<open|closed> [<other_faction>]` (`SetOpenBordersCommand`, proto field **76**, `other_faction` = 3)
sets the default, or with a people named the setting toward that one people; it is gated like every
faction-bearing order (`commanding_faction` → the seat gate and the membership check). Nothing drives
it for an AI faction. The frame publishes the **viewer's own** row only —
`CampaignSection.factionPolicies` (`FactionPolicyState { faction, openBorders, acceptOwnGifts,
borderOverrides }`), another people's borders being theirs to know.

**Consent is ONE function, `FactionBorderPolicies::admits(treaties, host, from)`**: own people (yes),
then an **open-borders treaty term** (yes), then the host's **override** for that people, then the
default. Every reader asks it — the unhappy trickle's destination, a defecting party, a stationed
party's launch and its every-turn post check, the breeding shed — and nothing reads the default alone.
Closing the border toward a people the host holds an open-borders term with **ends the treaty** (a
breach, `diplomacy.md` → "Treaties").

A people's own bands never ask it: moving between your own camps is not crossing a border.

## Culture strength and pressure — one people's weight on one band of another (#820)

Design of record: `docs/plan_minor_peoples.md` §"Peaceful absorption". Engine:
`core_sim/src/systems/culture_pressure.rs` (`advance_culture_pressure`, `CulturePressureLedger`).
**This slice is read-only**: it measures, publishes and tells the owner; no band changes hands.

`advance_culture_pressure` runs in the Population chain directly after `advance_culture_splits`, so
every band's people is final for the turn. It reads the contact ties as the previous Visibility
stage left them.

### Strength, per people

`strength = base + Σ weight_i × (input_i / reference_i)` (`culture.strength` in
`culture_corruption_config.json`: base **1.0**, weights belief **1.0** / ties **0.5** / discoveries
**0.5**, references **20** / **4** / **2**; `base` and every reference `> 0`, weights `>= 0`). Inputs
are **not clamped** — belief never decays, so an old rooted people keeps growing heavier. Computed
for every people with at least one resident band.

- **Belief** — the sum of `BeliefRegistry::get` over the **distinct** `belief_anchor` tiles of the
  people's resident bands. Three bands anchored on one cemetery count it once.
- **Ties** — the number of **distinct foreign bands** (a resident band of any other people) with a
  live tie (`ConnectionLedger` strength above `NO_TIE`, either direction) to **any** of the people's
  resident bands. Faction comes from each endpoint's `PopulationCohort.faction`; the edge carries no
  faction (`connections.md`). A foreign band reached through four edges counts once.
- **Discoveries** — `DiscoveredSites::for_faction(f).len()`.

### Pressure, per (band of A, people B)

`pressure = (strength_B / strength_A) × (people_B / people_A) ^ size_exponent` (`culture.joining`:
`size_exponent` **0.5**). Only a pair where the band holds a live tie to a resident band of B, and B
is not the band's own people, gets a reading. A band with no such tie has no pressure from B. Equal
sizes ±1 person with triple the strength read ≈ 2.9 (`3 × sqrt(12/13) = 2.88`).

**Both sizes are whole-people head-counts**: every `PopulationCohort` of the faction, resident bands
and detached expedition parties alike, summed fresh in the system. `metrics.population_by_faction`
is not used — it is one turn stale by the time this stage runs.

**"Close"** is `max_axis_gap(band culture, faction_trait_average(B's resident bands, weighted by
cohort.size)) <= joining.max_culture_distance` (**0.3**). `culture::max_axis_gap` is the same
per-axis max-|Δ| `CultureLayer::evaluate_divergence` computes, extracted so divergence and joining
share one metric (it returns a `Scalar`, the type the layers hold). A band with no culture layer is
not close.

### Phases and the two clocks

| Phase | Needs |
|---|---|
| Pulled | `pressure >= joining.pulled` (**1.5**) |
| Asked | `asked_turns >= joining.turns` (**10**) |
| Forced | `forced_turns >= joining.turns` |

`asked_turns` increments each turn `pressure >= joining.asked` (**2.0**) **and** close, and resets to
`0` the turn that fails; `forced_turns` is the same at `joining.forced` (**4.0**). Phase is Forced if
the forced clock has run, else Asked if the asked clock has, else Pulled at `pressure >= pulled`.
`joining` validates `0 < pulled <= asked <= forced`, `turns >= 1`, `max_culture_distance >= 0`,
`size_exponent >= 0`.

**Only pairs at Pulled or above are stored** (`CulturePressureLedger::pairs`, keyed
`(BandId, FactionId)`). Below `pulled` the asked condition cannot hold, so no clock is lost by
dropping the entry; a pair that falls out is removed and its clock restarts. Each entry records the
band's owner when it was read: an entry whose owner is no longer the band's restarts, and a band
whose own people is the pulling one has no pair. The ledger is rebuilt whole each turn, so a dead
band leaves no row.

### The event and the wire

`CommandEventKind::CulturePull` (`"culture_pull"`) fires **once, on entry** into Pulled-or-above from
no entry — the `LostTouch` on-transition precedent (`independence.md`). It does not fire while the
pull stands and does not fire on Pulled→Asked or Asked→Forced. Filed under the band's owner; detail
`band=<id> faction=<pulling people's id>`.

`PopulationCohortState.culturePressures:[CulturePressureState]` (`faction`, `pressure`, `phase`
0 none / 1 pulled / 2 asked / 3 forced, `close`, `turnsToNext`) is published from the ledger at
capture, sorted by pressure descending then faction ascending. `turnsToNext` is the turns left on the
clock toward the next phase: `turns − asked_turns` in Pulled with the asked clock running,
`turns − forced_turns` in Asked with the forced clock running, else `0`. **Owner-only**: it is not on
`redacted_population_state`'s allow-list, so a foreign viewer's row is empty by construction
(`core_sim/tests/culture_pressure.rs` pins it with fog off, where the redacted row exists).

The ledger is checkpoint state (`SimState::culture_pressure`, `SAVE_FORMAT_VERSION` 45): the clocks
run across turns and the capture publishes the rows before a restored world has run a turn.

## What a foreign band publishes — THREE TIERS, by what the viewer can see

A snapshot is **one viewer's view**. Herds are fog-filtered, connections are filtered on the
observer's faction and roads are gated on `Discovered` — the band list was the one collection
published whole, with no `With`, no faction predicate and no visibility test on
`PopulationSnapshotQuery`. Every connected client therefore received every band's complete internal
state: morale, larder, runway, knowledge fragments, labor assignments, equipment, bench, declared
builds, reachable stockpile, outfitting window, exact position — and its **pending defection**. The
Godot client declined to *draw* most of it, which is presentation, not a boundary.

| Tier | Which band | What the frame carries |
|---|---|---|
| 1 | **your own** | the full row, unchanged in every field |
| 2 | **a foreign band standing where you can see** | a **redacted** row: `entity`, `band_id`, `faction`, `name`, `current_x`/`current_y`, `size`, `settlement_stage`. Everything else at its default |
| 3 | **a foreign band anywhere else** | **no row at all** |

**A foreign army or recon party is never a tier-2 row.** A party on an `Attack` march, or a recon party following
an army (`ScoutPack.follow`), is published only as its `ArmySection.sighted` entry (`battles.md` -> "Sighting is a
decision"); a band row for it would be drawn as a camp. So the viewer sees such a party exactly when its sighted set
holds it, which is what lets a recon party stay concealed (`sighting::seen_from`) on ground the viewer can see.

**Tier 2 exists rather than folding into tier 3** because the client already colours foreign markers
by faction and draws them: with no row there is nothing to draw, and rendering that works today
breaks. What it publishes is what standing on a ridge watching a stranger's camp tells you — where
they are, who they are, roughly how many. `size` comes from `cohort.size`, which is exactly the
`size` the owner's own row publishes, so an observer and the owner never disagree about how many
people are standing there.

**`entity` is on the list because it is the DELTA'S ROW KEY**, not a fact about the band:
`diff_new` keys populations by it, so omitting it would collide every redacted row onto `0` and
leave the append-only delta unable to tell two of them apart.

### The redaction is an ALLOW-LIST, not a set of deletions

**`settlement_stage` is on the list because the client draws the marker from it** (id/label/icon);
left at default, foreign bands render as a gray box. The owner's stage reads store, food and belief
as well as people, so the redacted row does NOT copy it: it publishes the stage the band's **people
alone** reach (`SettlementStageConfig::people_only_index(cohort.size)`), and `size` is already
published, so it discloses nothing new. A foreign town or city reads as a village.

`redacted_population_state` names seven fields and takes **everything else from `Default`**. A row
built the other way round — full, then blanked — fails open on exactly the field nobody thought
about, and the wire is append-only, so there is always a next field. Built this way, a field added
to `PopulationCohortState` later is redacted by construction.

**A non-optional table is redacted by being DEFAULT-VALUED, not by being absent.**
`PopulationCohortState.bench` is a plain `BenchState`, so the codec writes a bench on every row and
always will; the default bench is an *idle* one — empty recipe, no crew, no progress — which says
nothing about the band. `core_sim/tests/foreign_band_redaction.rs` accordingly asserts the bench's
**content**, not its presence.

### The gate is the herd path's visibility seam, and fog is NOT a disclosure switch

Tier 2 vs tier 3 asks `VisibilityLedger::is_visible(viewer, x, y)` and short-circuits on
`config.fog_enabled` — character for character the question `HerdSnapshotInputs::herd_is_visible`
asks, so there is one notion of *"the viewer can see this"* rather than a second one free to drift.
`Active`, not `Discovered`, for the herd list's reason: ground you saw two hundred turns ago says
nothing about where a band is camped today. It **fails closed** — a band whose tile does not resolve,
and an absent faction map, both read as not-visible, matching the all-unexplored raster
`visibility_raster_from_ledger` emits in the same state.

> #### ⛔ `fog_enabled` MOVES THE LINE BETWEEN TIERS 2 AND 3, NEVER BETWEEN 1 AND 2
>
> Fog decides what you can **see**; it is not an entitlement switch. With fog off every foreign band
> gets a row — you can see where their camps are — and every one of those rows is still **redacted**.
> Wiring `fog_enabled` into the ownership branch would turn a rendering/debug convenience into a
> data-disclosure toggle, which is the failure this callout exists to name. The patch path made it one
> anyway, from the other end — see "Fog off is a solo verb" for the gate that closes it.

### What follows from redacting, downstream of the row

- **`snapshot_demographics` reports nothing for a foreign faction.** It aggregates the published
  whole-people triple, which a redacted row leaves at zero. That is the correct answer — a rival's
  age structure is not yours to read — rather than a gap.
- The sentiment / corruption / military overlays are built from the same published list, so they no
  longer carry a rival's morale or unrest either. One seam, one answer.
- `population_state` guarantees `size == children + working + elders` for a band you own. A redacted
  row deliberately publishes the **scale without the structure**, which is what looking at a camp
  from a distance gives you; that invariant is an own-band one.

**The `.fbs` did not change**, deliberately: every redacted field expresses "absent" as its existing
default on the existing table, so there is no append and no merge hazard.

## Which frame sections are viewer-scoped

⛔ **A PUBLISHED FRAME IS ONE VIEWER'S VIEW.** The band list was the first unfiltered section found,
and one unfiltered section meant the *section list* needed sweeping rather than one spelling
correcting. It did: at the time of the sweep, **thirteen** faction-keyed sections were published
whole to every client.

**The rule, per section:** the viewer's own rows in full; a rival's absent. A section whose subject
has **no thing on the map to look at** — a stockpile total, a knowledge track, a stance — has no
"visible" middle tier at all, so there is nothing to redact it down to; the band list's three tiers
apply only where the row describes something that can be *seen*.

| Frame section | Built in | Scope |
|---|---|---|
| `populations` | `snapshot/capture.rs` + `snapshot/population.rs` | **Three tiers** — see the section above |
| `demographics` | `snapshot/population.rs` | **Viewer** — derived from the redacted band list, so a foreign faction aggregates to nothing |
| `foragePatches` | `snapshot/subsistence.rs` | **The row is terrain and always rides; the IMPROVEMENT on it follows the GROUND and the BUILDER'S state follows the BUILDER** — two rules, see below |
| `herds` | `snapshot/subsistence.rs` | **Fog-filtered** (`Active`), plus your own animals wherever they stand — and the BUILDER'S state on a visible rival's herd is withheld on the plant web's rule |
| `routes` | `snapshot/routes.rs` | **Fog-filtered** (`Discovered`) — a road does not wander off |
| `connections` | `snapshot/connections.rs` | **Viewer** — edges whose *observer* band is the viewer's |
| `factionInventory` | `snapshot/economy.rs` | **Viewer** |
| `sedentarization` | `snapshot/subsistence.rs` | **Viewer** |
| `mobility` | `snapshot/subsistence.rs` | **Viewer** - the roaming counterpart of `sedentarization`, a bare number with no visible tier |
| `intensificationKnowledge` | `snapshot/subsistence.rs` | **Viewer** |
| `craftKnowledge` | `snapshot/crafting.rs` | **Viewer** |
| `discoveryProgress` | `snapshot/knowledge.rs` | **Viewer** |
| `contactLessons` | `snapshot/knowledge.rs` | **Viewer** — lessons whose *observer* people is the viewer's; the subject people is named whatever faction it is, on `connections`' exemption |
| `discoveredSites` | `snapshot/knowledge.rs` | **Viewer** — the row is whose scouts have been there, not what is on the ground |
| `greatDiscoveryProgress` | `great_discovery.rs` | **Viewer** — it carries `covert` and an ETA |
| `greatDiscoveries` | `great_discovery.rs` | **Viewer + any record flagged `publicly_deployed`** — see the exemption below |
| `greatDiscoveryTelemetry` | `great_discovery.rs` | **Viewer** — and each counter is defined as *how many rows of the list beside it*; see "A derived aggregate is faction-keyed data" |
| `knowledgeLedger` / `knowledgeTimeline` / `knowledgeMetrics` | `knowledge_ledger.rs` | **Viewer** — entries by `owner_faction`, timeline by `source_faction` (world-level lines, which carry none, are kept), metrics recomputed over the viewer's own entries |
| `battles` | `snapshot/battles.rs` | **Participants plus onlookers** — a battle rides the frame of the camp's people, the attacker's and every people with a unit group in it, and of any other people whose map holds the battle's site tile (the camp's tile, or the field hex) `Active` (the herd list's seam, `fog_enabled` short-circuit; `battles.md` -> "The wire"). Not fog-redacted: an in-sight battle is observed, so its groups, losses and round log publish whole |
| `commandEvents` | `snapshot/campaign.rs` | **Viewer** |
| `pendingForks` / `stanceAxes` / `voiceMedium` | `snapshot/campaign.rs` | **Viewer** |
| `openingLoadout` | `snapshot/campaign.rs` | **Viewer** — already took `viewer_faction` for its known-crafts list |
| `tiles`, the rasters, `foodModules`, `climateBands`, the catalogues (`kits`, `materials`, `recipes`, `ladderKnowledge`, `ladderRungs`, `ladderBranches`, `campaignProfiles`) | various | **World** — terrain and per-world constants, carrying no faction. The client fogs the map from `visibilityRaster` |
| `victory.modes[].progress` | `snapshot/campaign.rs` | **Viewer** — progress is one people's, so the frame carries the viewer's mode rows and nobody else's (`VictoryState::modes_for`) |
| `victory.winner` | `snapshot/campaign.rs` | **World** — a winner is public by definition, and it names the faction that actually achieved it |
| `factionPolicies` | `snapshot/campaign.rs` | **Viewer** — your own Open Borders row and standing answer to a gift from your own people only |
| `dealings` | `snapshot/dealings.rs` | **Viewer** — the pending dealings addressed to the viewer's people or sent by them (`diplomacy.md`) |
| `goodwill` | `snapshot/goodwill.rs` | **Viewer** — what other peoples are *known* to think of the viewer's (carried news, never the live opinion), plus the word cuts, plus `own`: the viewer's **own** live opinion of each other people, never another people's (`diplomacy.md`) |
| `factionNames` | `snapshot/capture.rs` | **World** — every faction's name; a name reveals nothing the roster count does not (`band-names.md` → "Faction names") |

### ⛔ A DERIVED AGGREGATE IS FACTION-KEYED DATA, EVEN WITH NO FACTION FIELD

**A count, sum, max or any/all over per-faction state launders that state into a figure that looks
world-level.** It carries no `faction`, so a sweep that enumerates sections whose *rows* are keyed by
faction walks straight past it — which is exactly what happened to `greatDiscoveryTelemetry`, whose
`totalResolved` was `ledger.records.len()`: every faction's resolved discoveries, including the ones
the viewer-scoped `greatDiscoveries` list beside it deliberately withholds. The symptom on the client
was a panel printing *"Resolved discoveries: 7"* above a list of 2.

**The rule that replaces "is it filtered": an aggregate is defined as *how many rows of the list it
summarises*.** "Filtered" passes on any number that happens to be small; agreement with the list is
the claim a reader of the panel actually depends on, and it is what a test can pin. Where a counter
summarises no published list, it is scoped by the same predicate the list would use, shared as a
named function so the two cannot drift — `discovery_reaches_viewer` and
`constellation_is_a_candidate` exist for that reason and have two callers each.

| Published aggregate | Verdict |
|---|---|
| `greatDiscoveryTelemetry.totalResolved` / `.activeConstellations` / `.pendingCandidates` | **Was world, now viewer.** All three counted across every faction. `.activeConstellations` then had to be made to agree with its list a second time — see below |
| `knowledgeMetrics` (leak warnings/criticals, countermeasures, common knowledge) | **Viewer** — recomputed over the viewer's own ledger entries |
| `header.populationCount` | **Viewer for free** — it counts the already-filtered band list |
| `demographics` | **Viewer for free** — same reason: it aggregates the redacted band rows |
| the sentiment / corruption / military rasters | **Viewer for free** — all three are built from the filtered `population_states` |
| `openingLoadout.craftableRecipeIds` | **Viewer for free** — an `all()` over a known-crafts map already resolved for `viewer_faction` |
| `crisisTelemetry` (`modifiersActive`, `warningsActive`, `criticalsActive`, the gauges) | **World, correctly.** A crisis is an event on the map; `ActiveCrisisLedger` is not keyed by faction, and `CrisisGaugeState.band` is a *severity* band, not a band of people |
| `powerMetrics`, `header.tileCount` / `.powerCount` / `.influencerCount` | **World, correctly** — none of the underlying rows carries a faction |
| `sentiment`, `axisBias` | **World, correctly** — culture-wide axes with no per-faction storage |
| `greatDiscoveryDefinitions` | **World, correctly** — *how many constellations exist to chase* is the legitimately world-level number in this arc, and it ships as a catalogue with no faction at all |
| `victory.modes[].progress` | **Was world, now viewer.** It was the aggregate-leak category's worst case — not a filter that was missing but a *model* that was absent: progress was evaluated from the world's `SimulationMetrics` and the winner hard-coded `FactionId(0)`. Victory is per faction now (`campaign.md` → "Victory is evaluated PER FACTION"), and the published rows are the viewer's |
| `cultureLayers` / `cultureTensions` | **World, correctly.** `CultureOwner` *can* name a band — but only global, regional and tile-local layers are ever published (`capture.rs`), so no band-scoped layer reaches the wire |

#### ⛔ "AGREES WITH THE LIST" MEANS ONE PREDICATE, NOT TWO THAT HAPPEN TO MATCH

`activeConstellations` was scoped to the viewer and still disagreed with the list beside it, in the
other direction: `snapshot_progress` published a row for **every unresolved** constellation while
`snapshot_telemetry` counted only the **started** ones. `GreatDiscoveryReadiness` pre-seeds an entry
per definition per faction, so a fresh world shipped `N` rows all reading `progress == 0` under a
count of `0`.

**Both now spend `constellation_is_in_flight`** — unresolved *and* started — and the zero-progress
rows are gone from the list: a constellation nobody has started is not in progress, and `N` rows of
zeros is noise on a wire whose `greatDiscoveryDefinitions` catalogue already states what there is to
chase. The client is unaffected: its *"everything you could chase"* list is that catalogue, and its
progress panel already carries the copy for an empty one (*"Your people are not pursuing a Great
Discovery."*).

**The test that was supposed to catch this asserted something weaker than the rule it was written
for.** `frame_is_viewer_scoped.rs` counted the published rows `.filter(|row| row.progress() > 0)`,
so it compared the counter's own predicate with itself and agreed. The filter is gone — and with one
shared predicate the agreement now holds *by construction*, which is why **which** predicate is
pinned separately, by `an_unstarted_constellation_is_not_a_published_progress_row`. A shared
predicate makes an agreement test unfalsifiable; the content claim has to be asserted on its own.

### Three deliberate exemptions, and why each stays

1. **`connections` publishes an edge whose *subject* is foreign.** That is the point of a connection:
   the row exists because the viewer's band met theirs. It is already filtered on the **observer**.
2. **A trade shipment names a destination band in another faction** (`expeditionDestinationBand` on
   the party's own row). A cross-faction shipment is a thing you deliberately sent; withholding its
   destination would break the verb.
3. **`greatDiscoveries` carries a rival's `publicly_deployed` record.** `mark_public` is a live
   mutator and the flag's whole meaning is *"this faction has shown the world"* — withholding such a
   record would leave the flag observable only to its owner, the one reader it is not for. A
   discovery kept quiet stays quiet, and `greatDiscoveryProgress` takes **no** such exemption.

### The improvement follows the GROUND; the BUILDER'S state follows the builder

A `foragePatch` row is a fact about a **tile**, and tiles are published whole — so the row always
rides, and its ecology half (biomass, phase, standing crop) is world-visible like the terrain it
describes. What is *not* a fact about the tile is the improvement standing on it. **Two different
rules divide that row, and conflating them is what produced both of its leaks.**

**① The improvement follows the ground.** `owner`, `rungQuotes[plant:tended].reached` / `rungQuotes[plant:tended].progress`, `rungQuotes[plant:farm].reached`
/ `rungQuotes[plant:farm].progress` and everything derived from the patch's rung are a fact about a *people*, and
before the sweep every client got them for every patch on the map — a live readout of exactly which
ground a rival was farming. They are legible where the viewer's own hand built them, and where a
rival's are on ground the viewer has **explored** — `is_discovered`, not `is_visible`, on
`route_states`' precedent: **a field is built into the ground and does not wander off**, so having
seen it once remains true. (A herd is the opposite case and uses `Active`.) The staleness that buys —
a field that has since gone feral still reading as a field — is the staleness a remembered road
already carries.

**② The builder's state follows the builder.** *Who* is raising that improvement, *with what kit*,
*how many turns from done* and *how many builders are on it* is not a fact about the ground at all —
it is the builder's internal state, the same category as the larder, the bench and the declared
builds a foreign band's row already withholds. So `buildTurnsRemaining`, `buildersStaffed` /
`buildersKitted` / `buildersCap` / `buildToe`, `buildWorkFromGear`, `buildBlockedReason`, `buildDestinationRung` / `buildDestinationCapacity` and
`buildLegs` are the **viewer's own bands or nothing**, on explored ground exactly as on unexplored.
Both source tables carry it, plants and herds alike; a per-web asymmetry here would be a second
model.

> **The per-site build and keeping kits were the first three names on that list and are no longer
> on the wire.** A site's tools follow from its own rung and are published per pool on the cohort
> (`docs/plan_pool_toe.md` §4), so there is nothing left for the rule to withhold.

> #### ⛔ RULE ① IS AN ALLOW-LIST ON THE **SOURCE**, NOT A LIST OF FIELDS
>
> It shipped as a **deny-list of five names** — the two flags, the two meters and `owner` — and the
> row beside those five confirmed exactly what they denied. `carryingCapacity` is the tile's `K`
> **times the Field rung's interpolated capacity gain**, `rungQuotes[plant:tended].foodYield` / `rungQuotes[plant:farm].foodYield` are
> `rung_payoff` read off the patch's rung, `provisionsPerBiomass` is the *committed* conversion, and
> `composition` / `committedSpecies` are the weeded basket. **So `carryingCapacity != tileCapacity`
> was an exact test for "this rival tile carries a standing improvement", published on the row that
> said it did not.** A client declining to draw it under fog is presentation, not a boundary — the
> same standard the band redaction is held to.
>
> A deny-list fails open on the field nobody thought of, and this *was* that failure. So the
> redaction is of the **source**: a row the viewer may not read the improvement on is built from
> `ForagePatch::as_wild_ground` — the same patch with the ladder position, the standing, the
> committed species, the owner, the keeping bill and the build scratch at their unimproved values,
> and `carrying_capacity` back at the land's own `K`. Every one of the ~40 published values derives
> from that struct, so **a field added to the row later is redacted by construction**, exactly as a
> field added to `PopulationCohortState` is redacted by `redacted_population_state` taking everything
> else from `Default`.
>
> **WILD GROUND, NOT ZEROS.** Zero would be a lie about terrain the map already publishes whole, and
> the tile's own ecology is world-visible. The bar is that **no pair of published fields may differ
> only because of an improvement the row denies** — which is why the wild twin also re-classifies its
> `ecology_phase` against the wild capacity rather than carrying the improved reading.
>
> **The two capacity fields are consequently EQUAL on a redacted row**, deliberately, and
> `tileCapacity` is no longer "the fog-safe twin the client renders instead": there is nothing left
> for a client to be safe from.

> #### ⛔ RULE ② IS ENFORCED AT THE CAPTURE'S ITERATOR, and the two source tables share it
>
> `resolve_queued_build_sources` / `resolve_worked_sources` key purely by tile and herd id, so they cannot tell
> whose declaration it was — an unfiltered walk resolved *every* faction's declared builds onto the
> shared source tables. `snapshot/capture.rs` filters both allocation iterators on
> `cohort.faction == viewer_faction`, which is also what `WorkedSources::patch`'s own contract had
> always claimed (*"`("", false)` when no band **of the faction** works it"*).
>
> **The stamped scratch needs the same gate and does not come from those indices.**
> `buildTurnsRemaining` / `buildWorkFromGear` / `buildLegs` are written onto
> the patch and the herd by `publish_build_chain` for whichever band worked the source, and the
> stamp records no faction. What the two filtered indices give is the membership that answers *"could
> one of our bands have stamped this"* — the source has a build declared by a viewer band
> (`QueuedBuildSources::patch_is_queued`) or a viewer band **works** it (`WorkedSources::patch_is_worked`) —
> and those are precisely the two ways `publish_build_chain` reaches a source at all. Where neither
> holds, the row is built from `ForagePatch::without_build_estimate` / `Herd::without_build_estimate`.
>
> **Those spend `clear_build_estimate`, the same seam `advance_cultivation` / `advance_husbandry`
> clear the scratch with every turn** — one definition of *what the per-turn build scratch is*, so a
> seventh field added to the decay pass is withheld from a foreign viewer for free. The clone is
> skipped on a source carrying no build, which is nearly all of them.
>
> **It does not narrow the viewer's own compose sheet.** `buildTurnsRemaining` is a *projection* on a
> source nothing has declared, and a source the viewer's band works is inside the membership — so the
> quote a player reads before committing is untouched.

> **`hasOwner` is why "unowned" and "owned by faction 0" are different readings.** The wire carries a
> presence bit beside `owner:uint`, because faction 0 is a real faction and `owner == 0` cannot mean
> *no owner*. A reader testing `owner != 0` silently drops every patch the first faction tends.

`core_sim/tests/patch_row_is_viewer_scoped.rs` pins all of it on the encoded envelope: a rival's
Field on unexplored ground publishes a row **identical, field for field, to the one that tile
published while it was wild**; the same row carries no kit, date or place; the viewer's own row reads
through in every one of them; and a rival's Field on **explored** ground still reads as a Field while
still naming no builder — which is what stops the redaction quietly widening into "a rival publishes
nothing".

### What the sweep could not observe, and why that is not a gap

`pendingForks` / `stanceAxes` / `voiceMedium` are filtered, and the filter is **currently
unobservable**: the Telling samples for *the registry's lowest id* (the tripwire below), so no other
faction has ever had a row for the filter to drop. The filter is in place ahead of that tripwire
being cleared rather than after it.

### The delta is safe under filtering, for two different reasons

- **`diff_appended`** (the event feed) ships rows with `seq > cursor` and advances the cursor to the
  highest seq it *shipped*, so the gaps a filter leaves in the sequence are rows that were never the
  client's to hold.
- **The indexed diffs** key on `(faction, id)` and several carry no `removed_*` list. That is safe
  here because a viewer never changes mid-session, so a filtered row never transitions from present
  to absent — the state that would strand a stale row on the client. **Per-seat publication keeps
  that true rather than breaking it**: a seat *is* a faction, so the viewer behind one set of
  baselines never changes for as long as that set exists — and when the seat is released, the whole
  set is dropped and its next occupant is baselined on a full frame.

## The single-faction assumptions that are still live

Two places still read a one-faction world into a roster that may hold more. **Victory used to be a
third and is not any more** — it is evaluated per faction and the winner is whoever achieved it; see
`campaign.md` → "Victory is evaluated PER FACTION".

| Site | What it assumes |
|---|---|
| `telling/mod.rs` (signal sampling) | Takes the registry's **lowest id** as "the player" and filters every band view to it; its own comment says there is no `player_faction` accessor. |
| `visibility.rs` `ViewerFaction` | **No longer an assumption — it is the seatless default.** The capture publishes one frame per occupied seat and falls back to this resource only when *no* seat is claimed (see "One frame per seat" above), which is the idle boot app and every library test. It stays a global resource because those paths, and `export_map`, still want one view of a world nobody is playing. |

## The two-faction fixture

`core_sim/tests/faction_support/mod.rs` builds both arms of every comparison — `one_faction_world()`
and `two_faction_world()`, plus `world_with(ai_factions, tune)` for a world that also needs a config
edit (`NO_RIVALS` / `ONE_RIVAL` name the two counts). **The roster is installed before the first
`update()`**, which is when `Startup` and therefore `spawn_initial_world` run; that is what makes
worldgen place two factions without editing a shipped config file or setting a process-global env var
a parallel test would race on. It rebuilds the
`TurnQueue` from the roster too, for the reason the roster-derived-set table above gives.

The control arm is not optional: it is what distinguishes *"the second faction got its own"* from
*"the first faction got it twice"* and from *"nothing changed at all"*.

## Config files

| File | Key | Default | Purpose |
|---|---|---|---|
| `src/data/start_profiles.json` | `archetypes[*].default_share` | **absent** (`minor`: **0.25**) | **The share of what fits that a New Game screen pre-selects**: `floor(ceiling × share)`, the ceiling computed against the earlier archetypes' defaults. Absent: the floor-plus-half rule. Finite and in `(0, 1]` or the profile is refused; a `default_count` pin beats it. No effect on an unattended boot |
| `src/data/start_profiles.json` | `archetypes[*].default_count` | **`null`** | **The pin on how many of this archetype a world gets, or `null` for "derive it".** `null` is not `0` — the same distinction an unlisted vs `=0` `new_game` count draws. Unpinned (shipped): the New Game screen pre-selects a share of what the chosen grid seats, and an **unattended** boot takes **none**, because a faction nobody asked for would sit and pass. Pinned to `n`: **both** become `n` — the escape hatch a headless run, a test or a designer uses to boot with rivals without touching the UI. Counts **rivals, not the roster**. Clamped by the ceiling above, never refused. (Retired from `simulation_config.json`, where it was one number for the whole roster) |
| `src/data/simulation_config.json` | `seat_turn_timeout_seconds` | **120.0** s | **How long an open turn waits for an occupied AI seat that has gone silent** (a silent human seat holds the turn while occupied) before the server submits `end_turn` for it and resolves. A wedge-breaker, not a chess clock: a turn is legitimately minutes of a human's thinking, so a snug value would end turns players were still taking, and the cost of being generous is that one genuinely dead process holds the others up once, for this long. A **vacant** seat is never waited for, so this has no effect on a single-human game. Read from the live config on every decision, so a hot reload moves it; validated positive and finite at parse (`NonPositiveSeatTurnTimeout`), because 0 would auto-submit for a live player the instant anyone else was ready — not a short wait but no waiting at all |
| `src/data/expedition_config.json` | `defection.party_pull_threshold` | **0.3** | **The pull a detached party must accrue before it joins another people** (see "A detached party goes whole"). At rock-bottom home morale (rate `max_rate` 0.15) it is 2 turns in sight; at morale 0.2 (rate 0.03), 10. Too low and a party defects the turn it glimpses a camp; too high and it never sits near one long enough. `0` is legal (defect on the first qualifying turn); validated finite and `>= 0` at parse. Every other defection number is the trickle's own `wellbeing_config.json` → `migration.*` — one rule, one set of dials. Ships in the Workbench as an `expedition` row |
| `src/data/start_profiles.json` | `archetypes[*].min_separation` | **20** (`major`), **8** (`minor`) tiles | How far apart worldgen tries to put one of this archetype's starts from every start already placed — 20 is a quarter of the shipped map's width, far enough that two majors do not open sharing one food shed; 8 lets a minor people fill a gap between majors. Euclidean, compared squared. A **target**: on a map with no land pair that far apart, worldgen relaxes (per archetype) and warns rather than failing to place a faction. Validated `> 0` at parse (`StartProfilesError::ZeroArchetypeSeparation`), because zero would let two peoples open on the same hex. (Retired from `simulation_config.json`'s `faction_start_min_separation`) |
| `src/data/personalities.json` | `personalities[*]` (`id`, `culture_lean`, `weight`) | six entries, weight **1.0** each | The cultural lean a starting faction is born with — see "Personalities" below. `PERSONALITIES_PATH` overrides the file. Validated: at least one entry, unique ids, every `culture_lean` key a known culture axis key, weight finite and `> 0` |
| `src/data/culture_corruption_config.json` | `culture.strength` (`base` **1.0**; `weights` belief **1.0** / ties **0.5** / discoveries **0.5**; `references` **20.0** / **4.0** / **2.0**) | as listed | A people's weight of tradition, `base + Σ weight × input / reference` — see "Culture strength and pressure". `base` and every reference finite and `> 0`, weights finite and `>= 0` (`CultureCorruptionConfig::from_json_str`). PLAYTEST DIALS |
| `src/data/culture_corruption_config.json` | `culture.joining` (`size_exponent` **0.5**, `pulled` **1.5**, `asked` **2.0**, `forced` **4.0**, `max_culture_distance` **0.3**, `turns` **10**) | as listed | The pressure formula's size exponent, the three phase thresholds, how close a band's culture must be, and how many turns the asked / forced conditions must hold. Validated `0 < pulled <= asked <= forced`, `turns >= 1`, `max_culture_distance >= 0`, `size_exponent >= 0`. PLAYTEST DIALS |

## Saves win over profile edits

`FactionRegistry` is **ground truth in the save** — `SimState::factions`, captured whole and restored
whole (checkpoint state since a people can break away mid-game, `independence.md`). The archetype
counts, by contrast, are a *request*: each archetype's `default_count` is re-read on every world
build. The pick that built this world rides the save header as a world-build parameter
(`WorldIdentity.archetype_counts`, see "Start archetypes"), which is what a `ResetMap` after a load
rebuilds from.

So the two can drift, and the rule is that **the save's registry wins**: a world loaded from a save
has the roster it was created with, whatever the config default says now. That is the same reason
`WorldStatics` is saved rather than recomputed — re-deriving a world's ground truth from
tuning that has moved produces a *different world*.

## AI tuning is not a start-profile field

A start profile is per campaign and AI tuning is per seat, so it lives in `sim_ai/data/ai_profiles.json`
(`docs/plan_ai_opponents.md` §7, `.claude/rules/core_sim/ai-driver.md`), on the other side of a socket.
