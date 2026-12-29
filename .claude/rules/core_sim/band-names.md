---
paths:
  - "core_sim/src/band_names.rs"
  - "core_sim/src/data/band_names.json"
  - "core_sim/src/faction_names.rs"
  - "core_sim/src/data/faction_names.json"
  - "core_sim/tests/faction_names.rs"
  - "core_sim/src/components.rs"
  - "core_sim/tests/band_names.rs"
  - "core_sim/src/tribe_names.rs"
  - "core_sim/src/data/tribe_names.json"
  # The four founding sites below. The mint/inherit split is this rule's centrepiece and these are
  # the ONLY files that can break it — a party spawn that minted instead of inheriting would take a
  # name slot its faction never founded a band for, and nothing else in the tree can do that.
  - "core_sim/src/systems/worldgen.rs"
  - "core_sim/src/systems/fission.rs"
  - "core_sim/src/bin/server.rs"
---

# Band and faction names: the sim owns them, and they are identity

A band used to have no name. The Godot client fabricated one from a **row number**, in two places
that counted differently — `HudFormat.band_display_name` numbered the expedition-filtered roster
while `MapView` ran its own counter over the raw wire array — so one live expedition made the map
call a band *"Band 5"* while the hunt picker called the same band *"Band 4"*. Worse, a band dying
shifted every row after it, silently renaming bands the player had learned.

**The cure is not a better counter, it is that a name is not a position.** The sim mints a name at
founding, publishes it on every cohort, and carries it through the checkpoint (issue #615).

## The three properties, and where each one comes from

| Property | What makes it true |
|---|---|
| **Durable** — a band's name never changes | It is a `BandName` component minted once at founding and never rewritten. Nothing recomputes it per frame, so nothing about another band can move it. |
| **Deterministic** — a save, a reload and a replay agree | The name is a pure function of `(map_seed, faction, slot)`. See the permutation below. |
| **Unique within a faction** — no two of a faction's bands share a name | `slot` is strictly increasing per faction and `(slot / len, permutation[slot % len])` recovers `slot`, so the map from slot to string is injective. No probing, no collision check, anywhere. |

## The permutation

`BandNameCatalog::name_for_slot` shuffles `0..len` with
`SmallRng::seed_from_u64(splitmix64(map_seed ^ BAND_NAME_SALT ^ faction))` — the repo's
domain-subseed idiom (cf. `PALETTE_SEED_SALT`) — and takes `permutation[slot % len]`. Past the end
of the pool the cycle number is appended as a roman numeral (`Ashfell`, then `Ashfell II`), decimal
above 3999 where roman has no standard spelling. Exhaustion needs 193 bands in one faction; it is
correct rather than merely unlikely.

**The permutation is rebuilt per mint rather than cached.** Minting happens a handful of times per
game, and a cache would be extra checkpoint state earning nothing.

**`splitmix64` lives in `hashing.rs` and there is exactly one of it.** It had been copy-pasted into
`hydrology.rs` and `flora_config.rs`; a mixer is a contract about bits, and three worlds that must
reproduce from a seed cannot each own a copy that could drift by one shift.

## Four founding sites: mint at two, INHERIT at two — and a re-mint on a clash

| Site | What it does |
|---|---|
| `systems/worldgen.rs` — the campaign's opening bands | **Mints.** Worldgen creates the world, so it opens the name space too: it builds `BandNameAllocator` locally and `insert_resource`s it beside `BandIdAllocator`, for the same reason — a `ResMut` param would oblige every hand-rolled test `World` to remember to install one. |
| `systems/fission.rs` — a splinter | **Mints a fresh name.** A splinter walks out with the parent's food, kit and culture, but the parent is still standing and two living bands may not answer to one name. It is a new band. |
| `bin/server.rs` — a scout party | **Inherits the home band's `BandName`.** |
| `bin/server.rs` — a hunt / trade / raid party | **Inherits the home band's `BandName`.** |
| `systems/labor.rs` — a band that goes over to another people | **Keeps its name, re-mints only on a clash.** A remnant flip (`factions.md` → "A band that changes people takes what is its own") keeps the name it had unless a band of the new people already answers to it; then it mints on the **new** people's permutation, drawing until a slot is free, and its parties out carry the new name |

> **A detached party must NOT mint.** A party is the home band's people walking somewhere, not a
> second identity. Minting there would consume a name slot the faction never founded a band for, and
> put two names on screen for one group of people. The party still takes its own **`BandId`** — the
> id is a handle for addressing it in a command, the name is who the people are, and those are
> different questions.

**Both allocators are threaded through worldgen's spawn helpers as one `BandIdentitySource`**, on
`StartKit`'s rationale: four more parameters on four signatures would say the same thing four times,
and keeping the two together makes it structurally hard to hand a band an id and forget its name.

## The checkpoint carries the name AND the counters

`BandRecord::name` and `SimState::band_names`. The counters matter as much as the strings: a restore
that put the bands back but left a faction's slot at `Default` would re-issue a name already on
screen for the next band founded.

**`restore_sim_state` installs the checkpoint's counters OUTRIGHT**, on the line below the
`BandIdAllocator` it now matches. The checkpoint is the authority on where every founding counter
stood, and it is safe to take literally because the restore despawns every checkpoint-owned band
before respawning — afterwards no living band holds a slot the checkpoint does not.

> **A rewind must lower the counter, and that is the whole point.** This once merged under a
> per-faction `max`, which sounds conservative and is the opposite: replaying the command log from
> `log.origin` in a process that had already advanced, or loading an earlier save into a live one,
> left each counter at its high-water mark — so a splinter founded during the replay minted a
> *different* name than it held in the run being replayed, breaking the determinism promised above.
> The clamp API was deleted with the merge, so there is nothing left to reach for.

`core_sim/tests/band_names.rs` drives the real capture/restore path twice over. It **kills a band
between capture and restore**, asserting the survivors against the pre-death capture — a positional
scheme sneaking back in fails there. And it **re-founds a splinter across a rewind**, asserting the
counter comes back to the checkpoint's value and the second splinter mints the first one's name;
that is the replay-determinism claim made executable, and it fails against the merge.

## On the wire

`PopulationCohortState.name`, appended last (the wire is append-only and field order is the
contract). Always written, even when empty: a field the sim leaves out and a field the sim says is
blank must not be the same frame.

**Empty means the sim has no name for this cohort**, which is only reachable from a hand-built
fixture, and a client renders that as its `Band #<id>` fallback — *never* by counting rows.
`bin/server.rs`'s `every_published_cohort_names_itself_and_a_party_carries_its_home_bands_name`
asserts on the **encoded envelope**, both halves together: every row carries a name, and the party's
equals its home band's. Either half alone is unfalsifiable — "every row has a name" passes on a party
that minted a second one, and "the party matches its home band" passes on a frame where both are
blank.

## Tribe and city names

A tribe is "`<X>` tribe" and the city that grows from it "`<X>`" (`tribe_names.rs`). `X` is a name of
its own, never a member band's; bands keep theirs.

- **The pool** (`data/tribe_names.json`) is invented single-word place names, disjoint from the band
  and faction pools (a unit test asserts it). Its permutation is one per world,
  `splitmix64(map_seed ^ TRIBE_NAME_SALT)`, through `band_names::permuted_name`.
- **One world-wide counter** (`TribeNameAllocator`, `SimState::tribe_names`), so two peoples never
  share a name. It also holds every name a tribe or city has ever had (lower-cased), and minting
  passes over them: a dissolved tribe's name, minted, typed or from a scenario, is not minted again.
- **Who mints.** `found_tribe` (a tribe of a city's wards takes the city's name instead) and
  `advance_cities` for a lone band's city. A name is taken from the pool only once the tribe or city
  is certain to be founded.
- **A city and its tribe share the name.** `advance_tribes` renames a standing tribe whose members are
  wards of a city to the city's name.
- **`tribe_rename <faction> <band> <name...>`** (`rename_tribe`) renames the tribe and city together.
  The name is the bare one (spaces collapsed, one trailing " tribe" or " City" dropped) and is refused
  empty (`empty_name`), over `leadership_config.tribe_name_max_chars` (`name_too_long`), another
  tribe's or city's (`name_taken`), or one of the people's bands' (`name_is_a_band`), compared without
  case. A player may return to a name the tribe held before. Feed: "The Velmar tribe is now the Oskar
  tribe"; a city: "Velmar City is now Oskar City".
- **Derived names.** A guard's title (`army::system::guard_title`) is stored on the unit, so the verb
  re-syncs the order of battle. Leader home and post names, `tribeName` and `cityName` are read from
  the registries at capture. A sighted army's remembered name updates when it is next seen.

## Config files

| File | Key | Purpose |
|---|---|---|
| `src/data/faction_names.json` | `names` (**40 entries**) | The pool a faction's name is drawn from. **Content, not tuning**, on the band pool's rules: distinct (`FactionNamesError::Duplicate` / `Empty`), digit- and space-free so a cycle suffix never collides with a bare name, and file order is an index space — editing it renames factions in a NEW world only, since a save carries its names. `FACTION_NAMES_PATH` override on the shared boot seam |
| `src/data/tribe_names.json` | `names` (**129 entries**) | The pool a tribe's or lone city's name is drawn from. **Content, not tuning**, loaded on the shared boot seam with a `TRIBE_NAMES_PATH` override; a duplicate or empty pool is refused (`TribeNamesError`) |
| `src/data/band_names.json` | `names` (**193 entries**) | The pool a band's name is drawn from. **Content, not tuning** — curated words evoking a stone-age people and the land they live on, not a syllable-masher. Loads on the shared boot seam (`config-loading.md`) with a `BAND_NAMES_PATH` override. **Entries must be distinct**: the uniqueness guarantee is a property of this list having no repeats, so `BandNameCatalog::from_json_str` returns `BandNamesError::Duplicate` rather than silently deduplicating, and an empty list is `BandNamesError::Empty`. Entries carry no digits — a decimal cycle suffix must not be confusable with a name |

**Editing the list renumbers the world.** File order is the index space the permutation shuffles, so
adding or removing an entry changes which name a given slot resolves to, and a world generated before
the edit reads differently after it.

## Faction names — the same rule, one permutation per WORLD

A faction was an id and nothing else, and the client faked three names for it. It now has a name on
exactly the band rule — minted by the sim, published, carried by the checkpoint — with one
difference that follows from what a faction is.

| | Band | Faction |
|---|---|---|
| Pool | `data/band_names.json` — compounds of the land a band lives on | `data/faction_names.json` — one invented collective noun a people calls itself (*the Veldari*) |
| Permutation | **one per faction**: `splitmix64(map_seed ^ BAND_NAME_SALT ^ faction)` | **one per world**: `splitmix64(map_seed ^ FACTION_NAME_SALT)` |
| Index | the faction's next name slot | the faction id |
| Unique within | a faction (two peoples' bands may share a name) | the world (two factions never share one) |
| Minted | at each founding site | once, by worldgen, for the whole roster |

**The shuffle and the cycle suffix are ONE implementation** — `band_names::permuted_name`, called by
both catalogs with their own salted seed — and so is the pool validation
(`band_names::validate_name_pool`: empty or repeating pools are refused). A roster past the pool's
end takes the roman cycle suffix exactly as bands do, so it stays distinct at any size.

**Minted in `spawn_initial_world`**, beside the band counters, from the roster worldgen is placing and
the seed it generates from: that is the one place both are final. `build_headless_app` inserts an
empty `FactionNames` so the resource always exists; `new_game` and `ResetMap` rebuild through Startup
and so re-mint. **A re-rolled seed renames both factions and bands; a pinned seed renames neither** —
the two follow the same rule on a `ResetMap`.

**The save wins.** `FactionNames` rides `SimState::faction_names`, so a load restores the strings it
carried rather than re-deriving them: editing the pool after a game was saved never renames that
game's factions. `faction_names::a_save_keeps_its_names_even_when_the_pool_would_now_say_otherwise`
pins it by saving a name the current pool would not mint.

**Event labels never bake the name.** `population::faction_label` renders `Faction {id}` and every
line carries the id as `from=`/`to=` — `band_label`'s rule, for its reason: the client substitutes
its own name for the rendering by joining on the token, and a baked name is a second copy the join
cannot find.

**On the wire:** `CampaignSection.factionNames:[FactionNameState{faction, name}]`, appended last,
whole-diffed (a per-world constant, so it diffs out after the first frame). **World-visible** — every
faction's row rides every seat's frame, because a name reveals nothing the roster count does not.
The native decoder publishes it as the dict key `faction_names` = `[{faction, name}]`.
`faction_names::every_factions_name_is_on_the_encoded_snapshot` reads it off the encoded envelope for
a four-faction roster.

## See also

- `.claude/rules/core_sim/checkpoints.md` — what a checkpoint carries and the rules it is built by
- `.claude/rules/core_sim/fission.md` — the split verb whose splinter mints here
- `.claude/rules/core_sim/config-loading.md` — the boot seam the catalog loads on
