---
paths:
  - "clients/godot_thin_client/src/scripts/ui/hud/hud_flora_vocab.gd"
  - "clients/godot_thin_client/src/scripts/ui/{FoodIcons,TileHabitability,TileClimate}.gd"
---

<!-- Extracted verbatim from lines 2705-2957 of clients/godot_thin_client/CLAUDE.md at blob 20553fb8f9b193b80338a8c06765d511b81b601e
     (the PRE-SPLIT original — read it with `git cat-file blob 20553fb8f9b193b80338a8c06765d511b81b601e`;
     clients/godot_thin_client/CLAUDE.md itself is now the hub, where the routing table lives).
     Regenerate with scripts/split_claude_md.sh -->

# Land readouts — forage, flora, the crop picker, pasture, the meters

- **Forage-patch cultivation readout** (`Hud.gd` `_tile_terrain_lines`): a forage tile's
  intensification state, mirroring the herd Husbandry row. `native/src/lib.rs
  forage_patches_to_array` decodes `foragePatches[]` (`ForagePatchState`) into both the
  snapshot and delta dicts under `forage_patches`; `MapView.display_snapshot` ingests it into
  the tile-keyed `forage_patch_lookup`, and `_tile_info_at` cross-refs it onto `tile_info`
  (`cultivation_progress` / `is_cultivated` / `patch_ecology_phase` / `patch_has_owner` /
  `patch_owner` / `patch_biomass` / `patch_carrying_capacity` / `patch_tile_capacity`, plus the
  harvest-floor instrument's four
  — `patch_per_worker_biomass` / `patch_regrowth_samples` / `patch_collapse_fraction` /
  `patch_stressed_fraction` — all in `FOW_DISCOVERED_HIDDEN_KEYS` **except
  `patch_tile_capacity`**, so a remembered tile redacts the patch's own ceiling and keeps the
  **ground's** (see "Fog splits a stock from its CAPACITY" below); the cross-ref is an explicit key list, so a decoded field left
  off it is absent on the plant web alone — see `labor-ui.md` → "THE PATCH'S FORECAST FIELDS REACH THE
  SHEET THROUGH `tile_info`"). The
  land's lines carry a **Cultivation** row: "N%" while the patch is being tended, "🌾 Tended Patch"
  (SIGNAL tint via `_cultivation_value_hex`) once `is_cultivated` — and, beside it, its own
  **Field** row for plant rung 3: "Sowing N%" → "▦ Field" (`patch_field_progress` / `patch_is_field`,
  `_field_label` / `_field_value_hex`). The two are **independent meters on one source** and never
  merge: `Sow` needs no prior patch (seed travels), so a Field may stand on ground that was never
  tended. See `core_sim` intensification ladder — cultivation, and the two-meter split above.
  The patch's stock and its **ecology phase** ride the **`Foraging`** row (see "The TWO
  FOOD-WEB ROWS" below), not rows of their own. The module's internal `seasonal_weight` is **not**
  printed anywhere (it is a yield coefficient, meaningless to the player); it still drives the sim's
  yield. ui_preview: `food_tile` (Thriving) / `food_tile_stressed` (⚠ Stressed) / `tended_tile`.
- **The TWO FOOD-WEB ROWS — `Foraging` above `Grazing`, and nothing between them**
  (`SubjectDrawerController._tile_terrain_lines` + its `_graze_stock_lines` / `_stock_value` leaves;
  keys in `HudFloraVocab.FORAGING_KEY` / `GRAZING_KEY`). One row per web, each `stock / ceiling ·
  phase`, with the human web's basket indented beneath it:
  ```
  Height     5  ▬▭▭▭▭▭▭▭▭▭
  Foraging   205 / 205 · Thriving
     🌾 Wild Tubers    38%  (77)
     🧵 Cotton Fields   31%  (64)
     🐄 Hay Grass      31%  (64)
  Grazing    130 / 130 · Thriving
  ```
  This replaced **four interleaved rows** — `Pasture` / `Pasture ecology`, then the module row and
  the basket, then `Forage biomass` / `Ecology` — and each of the three faults it fixed was confirmed
  in playtest by a reader who mistook one web for the other three times:
  - **THE NAMES INVERTED EACH OTHER.** The stock rows were `Pasture` (bare) and `Forage biomass`
    (qualified) while the ecology rows were `Pasture ecology` (qualified) and `Ecology` (bare), so
    the unqualified word meant the ANIMAL web in one pair and the HUMAN web in the other. `Foraging`
    / `Grazing` are named for **who eats it**, the one axis on which they cannot invert.
  - **THE HUMAN WEB WAS SPLIT IN HALF** by the animal one sitting between its two halves. The pair is
    now consecutive, Foraging first — this is a forage-oriented card, and **adjacency is what stops
    the conflation**. A comparison the player cannot make in one glance is not a comparison.
  - **THE PHASE IS INLINE**, not a standing row. `DetailFormat._value_hex` keys BOTH row names to the
    shared `ecology_value_hex`, which matches the phase word wherever in the value it sits, so
    folding the rows forked no styling path: a stressed patch, a stressed pasture and a stressed herd
    still read identically.
  Each row renders only where that web has a stock at all — never a `0 / 0`, which reads as a
  starved stock rather than an absent one. **The `Foraging` gate is
  `DetailFormat.patch_capacity(tile_info) > 0.0`, NOT the raw `patch_carrying_capacity`**
  (`SubjectDrawerController.gd`), because that field is **redacted on a remembered hex** and the
  accessor falls back to `patch_tile_capacity`; reading the raw field drops the row entirely on
  exactly the tiles the card exists to remember. `Grazing` gates on `graze_capacity > 0`. `MapView.tile_graze`
  holds only tiles that carry pasture, as the sim's `GrazeRegistry` does, so "no pasture" is an absent
  reading.
  **AND THE `Foraging` ROW HAS A SECOND GATE THE `Grazing` ROW DOES NOT: the ground must be a
  GATHERING SITE** (`DetailFormat.tile_is_gathering_site`, issue #464). The row's label is a **VERB**,
  and the sim's plant rungs 1–3 all carry `requires_gathering_site`, so on ground that is not one the
  verb is impossible and the row is a property readout for a capability the player does not have.
  It rendered `Foraging 205 / 205 · Thriving` over a Wild Emmer basket on ground no crew could ever be
  put on, while the land said `No forage`. **The asymmetry with `Grazing` is the point, not an oversight**: pasture feeds
  herds with no player action at all, so it is a fact about the ground rather than an offer, and it
  keeps its row on ground nobody gathers. See "The row is an AFFORDANCE" below.
  **A REMEMBERED TILE STATES BOTH ROWS WITH BOTH STOCKS WITHHELD** — see "Fog splits a stock from its
  CAPACITY" below, which is the one home for that rule.
  **The `Forage:` MODULE ROW WAS DELETED OUTRIGHT.** `Riverine / Delta — River Garden` named a
  category the player can neither choose nor change, and the basket says the same thing in the terms
  a decision is actually made in. Nothing replaced it; the module still drives the land row's glyph
  and the sim's yield, and `_format_food_kind_label` + `_value_hex`'s `"Forage"` case went with it.
  ui_preview: `tile_food_layers` (the three-role reference tile) / `food_tile` (staples only) /
  `tile_pasture_stressed` (the phase inline and amber) / `tile_pasture_none` + `tile_panel_no_forage`
  (each web absent) / `tile_sight_remembered` (both webs, capacity only).
- **The BASKET — the plant COMPOSITION** (Flora Roster F1/F5; snapshot
  `ForagePatchState.composition:[FloraShareInfo]` → decoded in `native/src/dict/subsistence.rs` as a
  `composition` array of `{species, display_name, share, role, …}`, cross-refed by
  `MapView._tile_info_at` as `patch_composition`). The big view of the land lists it as its own plants
  section (`AboutData._plants`): each plant's name with its role and `crop` tags, its **share**, and on
  the hover the biomass standing. A patch's job lists the same plants as its take rows
  (`JobModelGather`). `DetailFormat.flora_composition_lines` builds the indented lines under `Foraging`.
  It names the plants the tile's forage capacity is MADE OF — **naming decomposes, it does not add**.
  Three rules: the wire list is **already sorted** (share DESC, then species key ASC) and is rendered
  **verbatim, never re-sorted**; the **displayed percentages always sum to 100** —
  `SourceForecast.flora_basket_entries` folds the rounding remainder into the LARGEST share (the
  first entry); and an empty / absent list renders **no rows** (a biome that carries no forage).
  **The basket itself is NOT in `FOW_DISCOVERED_HIDDEN_KEYS`** — it is a pure function of the BIOME —
  **but it does not render on a remembered tile**, because a remembered tile has no standing STOCK to
  decompose and each row states the biomass its share amounts to. (It is the STOCK that stops it, not
  the capacity, which a remembered tile now keeps: the `Foraging` row above the basket still renders,
  reading `— / 205`.) With nothing to split, the rows would be exactly the free-floating "three more
  resources" list this layout exists to stop.
  ui_preview: `tile_food_layers` (all three roles, and the biomass-remainder test — 38/31/31 of 205
  naively rounds to 206) / `tile_food_layers_unstated` (the same tile with one role missing from the
  wire: that row renders no icon) / `food_tile` / `tile_panel_land` (the fixture's shares naively round
  to 101%, so those frames ARE the percentage rounding test), `tile_growing_here` +
  `tile_growing_here_variant` (TWO Alluvial Plain tiles with DIFFERENT baskets — the visible
  per-tile-realization proof on the card), and `tile_panel_no_forage` (no list → no rows).
  Six `_assert_food_layer_rows` assertions carry what a frame cannot — that the biomasses sum to the
  ceiling, that an unstated role renders no icon while its neighbours keep theirs, that `Grazing`
  follows `Foraging`'s basket with nothing between, that the unstated row **still holds its slot's
  width**, and that the marks are **bundled art rather than the emoji fallback** — each
  sabotage-verified. The last two are #463's, and each exists because of a way the others pass
  vacuously: every assertion in the group survives all three PNGs failing to load (`for_crop_role`
  then answers the emoji and any needle built from it falls back in step), so ONE assertion has to
  name `CropRoleSprites.SPRITE_DIR` directly; and "no icon" does not distinguish a blank slot from no
  slot at all, which is the difference between a tidy column and one untagged plant shifting every
  name in the list. **The slot assertion is POSITIONAL (`begins_with`), never a `contains`** — its
  first cut asked `row.contains(FoodIcons.crop_role_spacer(px))` and PASSED with the spacer file
  deleted, because that helper answers `""` when there is no art and `contains("")` is true of every
  string. An empty needle is this repo's easiest vacuity trap and a helper that degrades to `""` is
  how you walk into it.
  **TWO ROWS, TWO QUESTIONS — the COMMITTED crop BESIDE the standing basket** (`docs/plan_flora_roster.md`
  §4.3, issue #433; `ForagePatchState.committedSpecies` / `committedDisplayName` → decoded in the same
  `forage_patches_to_array` as `committed_species` / `committed_display_name`, cross-refed by
  `_tile_info_at` as `patch_committed_species` / `patch_committed_display_name`). `Crop: Wild Emmer`
  (`FLORA_CROP_ROW`) answers **what you committed to**; the basket beneath it answers **what is actually
  growing right now**. They are different facts and both render, the committed member marked in
  `HudStyle.SIGNAL` inside the list so the eye connects them.
  > **This row was an either/or until #433, and that was a real bug** (caught in playtest). It rendered
  > `Crop:` **instead of** the basket on the reasoning that "committing displaces the rest of the basket"
  > — which the reweight model deleted, and which was never true *during the build* anyway: the species
  > is recorded on the **first worked turn**, ~25 turns before the rung completes, so picking a crop made
  > a 64/36 tile read as 100% that crop while nothing in the sim had moved. Showing both rows is also
  > what makes weeding legible — you watch the losing member fall (36% → 4%) as the build lands.
  `committedSpecies == ""` means **the wild mixed basket**, not "unknown", so the row switches on it
  rather than treating it as missing data. `Crop` is well under `_split_detail_kv`'s 16-char key limit,
  so it aligns as a table row like any other. Committed-ness is patch STATE (unlike the biome-derived
  basket), but it needs no `FOW_DISCOVERED_HIDDEN_KEYS` entry: the row sits under `Forage:`, past the
  discovered early-return, so a remembered tile never reaches it. **The SIGNAL mark is nested inside the
  neutral wrap `detail_bbcode` puts on every 🌿 row, and the indent + sprig stay OUTSIDE it** — that
  renderer branch matches on `begins_with(MORALE_BREAKDOWN_INDENT)` plus the literal glyph, so wrapping
  either one hides the row from its own formatter. ui_preview: `food_tile` (uncommitted) /
  `food_tile_crop` (committed, still building — the basket unchanged beside the Crop row, the bug's own
  frame) / `food_tile_crop_tended` (the completed Tended Patch, the basket visibly weeded). **All three
  states are needed:** a fixture covering only "committed" passes without ever testing the
  building-vs-complete distinction, which is the whole defect.
- **THE CROP — committing is a DECISION, not a server default** (`FloraShareInfo.canCultivate` / `canSow`
  → decoded beside `share` as `can_cultivate` / `can_sow`). A patch's job states it as a Crop column and
  big-view rows (`JobModelGather.crop_rows`, over `SourceForecast.flora_basket_entries`, wire order);
  the rung card's crop step asks the same question when a rung is declared (`RungLadder.crop_choices` /
  `build_crop_step`).
  - **THE TWO FLAGS ARE SPECIES-GLOBAL** — "can this plant *ever* climb this rung"
    (`DrawerComposeController._flora_entry_allows`), not "is this a good idea here". A plant that cannot
    be grown stays **visible and disabled with its reason**: that a tile carries Oak Mast you cannot farm
    is information about the LAND. **A legal-but-marginal crop is NEVER disabled.**
  - `_resolve_crop_selection` re-resolves the pick every render: the player's while it is still legal on
    this tile and rung, else the **highest-share legal** entry, which is the sim's own
    `default_species_for_rung`. `""` is always a valid thing to send.
  - The wire line is `assign_labor <f> <b> forage <x> <y> [floor] [species] <workers>` — the worker count
    is always last, the species omitted when empty, and the FLOOR is told from the species by whether the
    token parses as a number.
  - **Each crop's payoff is per rung and per account** (`_flora_entry_payoff` /
    `_flora_entry_fodder_payoff` / `_flora_entry_material_payoff`, the `cultivate_*` / `sow_*` figures on
    the basket entry). They are the sim's own numbers: no arithmetic on them. A zero payoff is an answer
    and is said. The two rungs legitimately differ: a sown Field is 100% its crop, a tended patch keeps
    its neighbours as volunteers.
  - **NEVER SUM MATERIALS INTO ONE FIGURE.** Each is stated by name (`0.29 fibre`); an empty array means
    this plant pays none and renders no clause, never `0.00`.
  - **THE PATCH'S OWN MATERIAL RATES ARE A DIFFERENT QUESTION.** `sow_material_payoff` /
    `cultivate_material_payoff` say what one SPECIES would pay if built on;
    `patch_material_per_biomass` / `patch_per_worker_material` say what THIS GROUND pays the crew
    gathering it now.
  - ui_preview: `ui_preview/chapters/forage_crop.gd`.
- **`workers == 0` is the sim's unassign**, always allowed, so an unassign is never gated on a raw count:
  a job's `Stop` sends it (`patch_stop`).

## The row is an AFFORDANCE, not a property — one predicate, three surfaces

**`DetailFormat.tile_is_gathering_site(tile_info)` is the ONE test** behind all three of the
client's answers to *"can anyone work this ground?"*, and it exists because they used to disagree:

| Surface | What it does on ground that is not a gathering site |
|---|---|
| `LandPanelController` | offers no gathering column |
| `DrawerComposeController._forage_compose_available` | opens no gathering job |
| `SubjectDrawerController._tile_terrain_lines` | **states no `Foraging` row and no basket** (#464) |

All three ask this one predicate.

**It is the module KEY, never its label** — a tile with no site still ships the label `"None"`, which
would render as a site called "None". And **the wire only ever carries the curated sites**
(`foodModules` ← the sim's `FoodSiteRegistry`, a spatially-quota'd 130–134 entries per map — 8% of
land, biased toward fresh water since #466), so
presence *is* the answer; there is no "carries a food module but is not a site" case to distinguish
client-side, even though that describes most land tiles in the sim.

**THE SIM OWNS THIS RULE NOW, AND DID NOT BEFORE.** Until #464 the gathering-site requirement existed
in *one GDScript predicate* — `_forage_compose_available` — and nowhere else in the game: the sim
accepted `assign_labor … forage` on any patch, so the client was refusing a command the server would
have honoured, and the rule lived where the sim could not see it. It is now
`RungSiteRequirement::requires_gathering_site` on plant rungs 1–3, enforced in the command validators
(`.claude/rules/core_sim/cultivation.md`). The client half is a **reflection** of that rule, not the
rule itself.

**WHAT IS DELIBERATELY NOT GATED.** The remembered (Discovered) branch of `_tile_terrain_lines` takes
no site test and cannot: `food_module` is in `FOW_DISCOVERED_HIDDEN_KEYS`, so a remembered tile has no
reading to gate on, and inferring "not a site" from the redacted key would drop the `Foraging: — / K`
row from **every** remembered hex — the exact card `_assert_fog_stock_parity` exists to prevent. A
remembered tile states each web's capacity and withholds its stock; whether the ground can be worked
*now* is a question about the present, which is what a remembered tile does not know. The build meters
(`Crop` / `Cultivation` / `Field`) are likewise ungated — they state a standing INVESTMENT, and hiding
one would hide work already paid for.

**When rung 4 (Farm) drops `requires_gathering_site`, the block returns on the ground it unlocks**, and
that reappearance is the discovery the rung is made of. ui_preview: `tile_panel_ungathered` (the #464
tile — the `tile_food_layers` fixture with its **site keys** cleared together, `food_module` and the
two that describe the same site, on distinct coordinates so the frame is its own; **every patch,
graze and composition key is identical**, which is what makes the pair a controlled comparison) with
four assertions: no `Foraging` row, no basket, `Grazing` still stated, and — the half without which
the rest pass against a producer that stopped emitting food-web rows entirely — the SAME tile as a
gathering site still stating both. Sabotage-verified: dropping the gate fails the first two and leaves
the last two green.

## Fog splits a stock from its CAPACITY, never one web from the other

**On a remembered (Discovered) tile both webs state their capacity and neither states its stock** —
`Foraging: — / 205` over `Grazing: — / 130`, the same two rows in the same order as the live card
(issue #462).

The rule this replaced cut between the WEBS: grass was "a property of the ground, remembered", while
the whole forage-patch payload was "live contents, redacted". Coherent, and it does not actually
separate the two — a stand of wild tubers is no less a property of the ground than a stand of grass —
so it just got applied to one of them. What it cost was a card on which the pasture was the ONLY stock
pair on screen, which is exactly the condition under which a reader carries the grazing capacity into
their model of the forage patch. It caused that in play more than once, including the case that
prompted the tile-card redesign: a floodplain reading `Pasture 130 / 130` while the harvest floor was
computed against the forage patch's 205.

**The line that does separate them runs inside each web.** It rests on a sim guarantee, not on taste:

- **A carrying capacity is ground.** `advance_forage_regrowth` recomputes `K` from the tile *every
  turn*, and `GrazePatch`'s is *"the tile's biome-derived graze capacity … the land's property, not
  any animal's"*. So the value the client is sent for a hex it cannot see IS the value that hex last
  showed, and rendering it leaks nothing. That is what makes remembering it honest with **no
  last-known store anywhere in the client** — and there is none; "remembered" here has only ever meant
  "the sim says Discovered, so we hide some of what it sent us".
  > **⛔ THE FORAGE HALF OF THIS STOPPED BEING TRUE, AND `patch_carrying_capacity` IS NOW REDACTED.**
  > The invariant this rested on read *"no rung below 4 raises `K` and none lowers it"*. The
  > **lowers** half still holds (issue #433). The **raises** half does not: since the Field's model
  > was rebuilt, `plant:farm` multiplies the tile's `K` by `field_capacity_gain` (2.53), interpolated
  > on the patch's ladder position. So the wire's `carryingCapacity` is **live state carrying the
  > rung** — a Discovered hex was publishing a capacity `2.53×` its biome's base while
  > `patch_is_field` and `patch_field_progress` were redacted beside it, handing over a reading finer
  > than the boolean the list was hiding.
  >
  > **The fix redacts the GAIN, not the capacity, so this section's rule survives intact.** The sim
  > publishes `tileCapacity` — the ground's own `K`, a pure function of terrain — and
  > `patch_carrying_capacity` joined `FOW_DISCOVERED_HIDDEN_KEYS`. A remembered hex still states both
  > webs' capacity (issue #462), and it states the **land's**. `DetailFormat.patch_capacity` is the
  > one function that picks: the patch's ceiling where the key is present, the ground's where fog
  > erased it. **Presence, not zero** — `_apply_visibility_to_info` *erases* hidden keys.
  >
  > **The harvest-floor readers deliberately stayed on `patch_carrying_capacity`**: a floor is a
  > fraction of the stand actually standing, so the boosted number is the right one, and none of them
  > renders on a hex the player cannot see. All five already return early on a missing capacity.
  >
  > **This is also why `forage::patch_tender_loads` reads the TILE's `K`** (`cultivation.md` → "THE
  > UPKEEP SCALE READS THE **TILE's** K"): an upkeep quote scaled off the *patch's* capacity would
  > have carried the same rung into the same gap, one field over.

- **A biomass is live.** It moves every turn as the ground is grazed or gathered, by herds and rival
  bands a remembered tile cannot see, so a remembered reading is stale by construction. The ecology
  phase goes with it, being `classify_ecology_phase`'s reading OF that biomass.

**The sim ships both webs' payload for every tile every turn, with no visibility filter at all**
(`snapshot/map.rs`, `snapshot/subsistence.rs::snapshot_forage_patches` — neither takes a visibility
argument; the sim's only fog gates are the visibility raster and the herd display list). So this
redaction is wholly client-side, and the pre-fix `Grazing 130 / 130` on a fogged hex was not a memory
at all — it was that turn's live value, arriving through a hole in the redaction list.

### Where each half lives, and why the render is a BRANCH rather than a consequence

- `MapView.FOW_DISCOVERED_HIDDEN_KEYS` holds `graze_biomass` / `graze_ecology_phase` /
  `patch_biomass` / `patch_ecology_phase` — and `patch_carrying_capacity`, which is the **asymmetry**
  with `graze_capacity` and is deliberate: the forage ceiling carries the Field rung's gain and the
  graze one does not (the herd density multipliers land on `Herd::carrying_capacity`, a different
  field). `patch_tile_capacity` is the unredacted plant term, and `DetailFormat.patch_capacity` is
  the ONE function that picks between the two.
- `SubjectDrawerController._tile_terrain_lines` derives `stock_known` from the VISIBILITY STATE and
  threads it into the two symmetric leaves `_forage_stock_lines` / `_graze_stock_lines`, which share
  `_stock_value`. **The flag is not inferred from an absent key**: the pair's meaning is positional,
  so a card must state what it states by decision — a leaky fixture (and every ui_preview fixture is
  one; they set `visibility_state` and redact nothing) would otherwise render a false frame.
- `HudFloraVocab.STOCK_UNKNOWN_FORMAT` is the `— / %.0f` face, built structurally from
  `STOCK_UNKNOWN_GLYPH` so the row and the harness searching it cannot drift. The em-dash holds the
  numerator's place rather than the row being dropped, which keeps the pair parallel with the live
  card — and it is the one glyph that cannot be misread as a quantity. **That is the whole point of
  the form**: the `Remembered` word, the unknown-contents sentence and the map's mist tint were all
  already on screen when the confusion happened. They label the TILE; nothing labelled the NUMBER.

### An unseen hex says so ONCE, and promises nothing it cannot do

**`_tile_terrain_lines` emits ROWS and no fog-of-war sentence.** Each unseen state's one sentence is
`AboutData._ground_rows`' (`HudConst.OCCUPANTS_UNKNOWN_REMEMBERED` / `_UNEXPLORED`, or
`OCCUPANTS_UNSEEN_OTHERS_HINT` where something of yours stands there).

**A remembered hex's sentence names no verb.** Scouting makes a hex **Discovered** — precisely the state being described — so it can
never take a hex out of it. Current contents need **sight**: a band standing there now.
`OCCUPANTS_UNKNOWN_REMEMBERED` is therefore a bare statement, while **`OCCUPANTS_UNKNOWN_UNEXPLORED` keeps its verb** —
there sending a band genuinely does make the hex discovered. **FoW copy names a verb only where the
verb changes the state being described.**

**An unexplored hex produces no rows at all**, so the sentence is all the ground says there. Frames:
`tile_sight_unexplored` / `tile_panel_unseen` / `tile_sight_remembered` /
`tile_panel_unexplored_own_band`.

**The harvest-floor chart still correctly disappears**, and not because the capacity is hidden:
`SourceForecast.floor_chart_model`'s `known` gate needs `patch_regrowth_samples` (redacted) as well as
a capacity, so un-redacting the ceiling cannot light it. Planning a harvest on a hex you cannot see
stays impossible. The same holds for `escapement_room` (biomass-gated) and `take_draws_down`
(curve-gated).

**Guarded by ui_preview's `_assert_fog_stock_parity`** (frame: `tile_sight_remembered`), seven
assertions, each sabotage-verified: both webs render in the live order; each states its capacity with
the stock unknown; neither carries a phase; the basket does not render; the SAME fixture in sight
still states both stocks in full (the half without which the rest pass on a blank card); and — the
half a fixture alone cannot reach — a tile put through the REAL `FOW_DISCOVERED_HIDDEN_KEYS` still
states both capacity rows, reading identically to the unredacted one. **That last pair now catches
the FALLBACK breaking** rather than the key moving: `patch_carrying_capacity` *is* redacted, so a
`DetailFormat.patch_capacity` that read the redacted key straight would fail its own `capacity > 0`
guard and ship a card with no `Foraging` row at all, which every other assertion would survive.
**It is still not enough on its own** — the fixture behind it stands below rung 3, where the ground
and the ceiling are the same number, so it cannot see which one was picked. That is what
`_assert_fog_field_capacity_is_the_ground` is for.

## The Farm row, Worked Land and the teaching line (issue #175)

The field rung is named **Farm** (`plant:farm`) everywhere. On ground that is not a gathering site the
gathering rows and job show only where the server's quote admits (`tile_is_workable`);
where it answers `needs_lesson` the land carries one `Farming` row, `Learn Worked Land — work a farm`
(two lines at most), built from the knowledge roster's name and the catalog's teaching rung. Barren tiles
carry no patch quotes and `RungFx.stamp_source` conjures none for them.

## A meter row for another people's build names the people

A rung row (`Cultivation` / `Field`) whose rung is unreached and whose patch is owned by
another people (`patch_has_owner` and `patch_owner != PLAYER_FACTION_ID`) reads `⚑ Lothari · 20%`
(`HudSelectionVocab.RUNG_FOREIGN_FORMAT`, composed by `DetailFormat.foreign_rung_value`) instead of the
crew-dependent readings of `rung_row_value`, and takes WARN ink through the `RUNG_FOREIGN_MARK` needle in
`rung_value_hex`. A rung already reached keeps its ordinary built row. Our own build on the same patch is
unchanged. A herd's Husbandry / Corral rows do the same off the herd's own `has_owner`/`owner` (`⚑ Lothari · 30%`); a rung with no meter yet states no row. Frame `other_people_build_herd`.
Frame: `other_people_build_tile` (`chapters/worked_land_ranch.gd`, with the owned-by-us control by equality).

The foreign meter row names the band AND the people when the builder is on the roster:
`⚑ Netherford, Lothari · 86%` (`HudFormat.band_with_people`). With the builder unnamed or off the roster
it falls back to the people alone.
