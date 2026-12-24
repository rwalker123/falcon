---
paths:
  - "clients/godot_thin_client/src/scripts/ui/production/**"
  - "clients/godot_thin_client/src/scripts/ui/hud/hud_production_vocab.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/hud_crafting_vocab.gd"
  - "clients/godot_thin_client/tools/ui_preview/chapters/production_overlay.gd"
  - "clients/godot_thin_client/tools/ui_preview/fixtures_production.gd"
  - "clients/godot_thin_client/tools/ui_preview/fixtures_crafting.gd"
---

# The Production overlay — the panels the Production map channel brings

`docs/plan_crafting_and_materials.md` §7 and issue #993. Production is a **map overlay channel**: while the
map's overlay channel is Production, three panels stand in the HUD's floating room — a top strip, a goods
rail and a detail panel — and the map carries the bench outlines. It replaced the free-floating
Materials & Crafting panel, whose class, controller, stage surface and tests no longer exist.

## ONE SWITCH, AND LAUNCHERS THAT ASK FOR IT

The overlay is open exactly while `OverlayChannels.brings_panels(active_channel)`. `Hud.note_overlay_channel`
reaches `ProductionController.note_channel`; nothing else opens or closes it.

- **Close is a request.** The strip's ✕, Esc and a repeated launcher emit `production_close_requested`;
  `Main._on_production_close_requested` clears the channel and the channel's change closes the panels.
- **Open is a request too.** The band header's ⚒ and the tribe page's ⚒ call `ProductionController.launch(band)`;
  an order's kit clause calls it with `toggles = false`. When the overlay is off, `launch` stores the scope
  and emits `open_requested` → `Hud.production_open_requested` →
  `Main._on_production_open_requested` → `set_overlay_channel(PRODUCTION_KEY)`; `note_channel` then consumes
  the stored scope instead of the selection. When it is on, `launch` re-scopes and re-renders, and the same
  launcher on the scope already showing asks for the close — the ⚒ has always toggled. A link inside another
  surface (the kit clause) never closes what it was pressed beside.
- A tribe launch is a band dict carrying `HudTribeVocab.OPEN_TRIBE_KEY`; the scope is then the tribe.
- A stage surface hides the group while it shows; the overlay stays the one switch and returns afterwards.
- The panels sit in `HudLayer.floating_room` through `ProductionLayout` (pure rect arithmetic), so a docked
  Band panel or the event bar's reservation shortens the room and the three panels clear it.

## THE SIM RESOLVES THE REFUSAL; THE OVERLAY RENDERS IT

Every refusal (`CraftOffer.reason` + `severity`), shortfall number and grade is resolved sim-side and shown
**verbatim** (`.claude/rules/core_sim/crafting.md` → "On the wire"). A client cannot join the band's batch
readings, the bounding tool, the recipe's grade seams and the item's wear quantum correctly from what rides
the wire. `reason` + `severity` are the contract, not `available`: *"Not needed yet"* is a shrug and shows no
line; *"Short 4.9 bone"* is a problem and is tinted by its published severity (`HudCraftingVocab.REASON_COLORS`).
No surface composes a refusal sentence of its own, and nothing is dimmed for being a shrug.

`ProductionStates` reads what an order is doing off the two fields the sim publishes (`blocked_reason` and its
severity) and nothing else; a crewless workable order is the sim's neutral *"No spare hands this turn"*, never
a danger.

## THE QUEUE GATE IS `queueable`, NOT `available`

Anything the band knows how to make may be queued. `queueable` (every required craft learned — the server's
own enqueue test) gates Make, a suggestion's Queue and the picker's radios; `available` (a pass can run now)
gates nothing. A queueable-but-short suggestion has a live Queue and a muted `shortfalls` line; the refusal
under a disabled button is for an unlearned craft only. Need never caps an order or disables a kit's Start;
the one disable is an item with no queueable recipe.

## Scope, rail, detail panel

- **Scope** (`ProductionScope`, a small Dictionary): the whole people, a tribe (a city is its tribe's entry, as
  `TribePicker` lists it) or one band. The strip's dropdown lists exactly `TribePicker`'s entries with the
  whole people first; the arrows walk top-level entries, then a tribe's members once one is picked.
  Selecting an own band on the map while the overlay is on scopes to it (`on_unit_selected`); deselecting
  never resets the scope.
- **`ProductionModel`** is the one place a number is derived (all-static over the scope's bands and the
  `ProductionBook`), so rail, good view and place view cannot sum a thing two ways. Material lots for several
  bands merge by reading signature (sorted `axis:band` clauses); one band lists each batch.
- **Rail** (`ProductionRail`): every good the scope has a tile for under the ledger's own heads. It opens with
  the scope's name at the detail panel's title size and a "Goods on hand" line (both scroll with it). The tile grid
  is as many columns as the rail's width holds at `TILE_MIN_WIDTH` (three at the nominal width, more as it grows);
  `ProductionController._sync_widths` hands the width in and re-renders when a resize crosses a column count.
- **Detail panel** is one of three views. The **good view** (what the scope holds, what it makes each turn and
  where, what it is made from, which places could make it; the role line and a bench tool's benefit come from
  `ProductionRoles`, joined out of published fields — a join that finds nothing renders no line). The **place
  view** (one band's bench: the header line, the queue, kit orders, Make next, kits; the bench is on top).
  The **benches list** for a scope of several benches with no good picked: the scope's name, "N bands · M working"
  (bands with an order in the working state), then one `ProductionBenchCard` per band (busy first, then idle) in a
  grid one column wide at nominal and two at the wide width. A card lists up to `CARD_MAX_ORDERS` orders with the
  place view's progress bar (`ProductionBenchRows.progress_fraction`), then "+N more"; an idle band's card says
  Idle and its "Make something" button opens that band's place.
- **Widths and placement** (`ProductionLayout.compute(room, detail_want)`, pure rect arithmetic; its header
  comment is the long form). Two arrangements. **Group** (a wide room, at least `RAIL_WIDTH + STRIP_WIDE_WIDTH +
  DETAIL_WIDTH + 2 * PANEL_GAP`): rail from the room's left edge, strip directly right of it, detail directly right
  of the strip, tops aligned, `PANEL_GAP` between each. The detail's left edge is a function of the room only and
  never moves between views; it grows rightward to the width its content asks for, up to a per-view maximum, and
  the rest is open map. The rail grows toward `RAIL_MAX_WIDTH` only once the detail room is full. **Edge-anchored**
  (nominal and narrow rooms): the pre-group formula, rail and detail against the room's edges with `MAP_GAP_MIN`
  between, shrinking to their floors; it never overlaps.
- **A detail view asks for its own width** (`ProductionController._want_for_view`): the good view is one column
  (`GOOD_CONTENT_WIDTH`); the place view lays out two columns (`PLACE_COLUMN_WIDTH` each, `ProductionColumns`) only
  when it has both a bench side and kits, otherwise one; the benches list is one card column up to
  `LIST_ONE_COLUMN_BANDS` bands, two beyond. `_sync_widths` re-renders when a column count or a view's two-column
  flag changes. Rows are tight: fixed-width name/words columns, with only text-bearing header lines and idle
  words expanding (a label with no width wraps a character per line); the harness bounds the largest horizontal
  void in any detail row at `MAX_ROW_VOID`.
- **The good view's Benches section ("Who's making it")** is one row per band with fixed columns: dot | band |
  what it is doing | bar | rate | Make. Order is making this good, then busy with something else, then idle;
  words are "Making N" / "Busy with <order>" (+ " +N more") / "Idle". A band busy elsewhere gets a dim dot and no bar
  or rate; a blocked order's sim reason shows under its row. There is no "Made per turn" section: the good's total
  rate stands beside Held ("+X a turn", `HELD_RATE_META`, nothing at zero). A one-band scope keeps the section only
  when that band has orders for the good.
- **Type scale**: nothing in the three panels draws under `MIN_FONT_SIZE` (13); the vocab names title 22, name 16,
  body 15, small 14, caption 13. Shared widgets built elsewhere at smaller sizes (priority picker, inline links) go
  through `ProductionWidgets.raise_to_floor`. The back control is a ghost button (`ProductionWidgets.back_button`)
  of at least `BACK_MIN_HEIGHT`, arrow larger than the name.
- **An order the chief queued** (`by_chief` true) wears a "Chief" chip, else "Auto" when `auto`; an absent key reads
  false.
- **All three panels describe one place.** Opening a bench (from the list or a good's benches) makes it the
  scope, so strip, rail and detail switch together, and the previous scope, picked good and a label are kept one
  level in `_return`. The back link (`_back_for`) restores that exactly; the good view links to the list it
  covers (or to the band's place in a one-band scope); a band scope with no return links up to its tribe, else
  the whole scope; a one-band people has no link. Choosing a scope (dropdown, arrows, launcher, map selection)
  clears `_return`.
- **The whole scope is named for the faction**: `ProductionScope.whole_label()` reads
  `FactionNames.name_of(PLAYER_FACTION_ID)` on every call as "<Name> faction", else "Entire faction", so the
  dropdown, titles and back links follow a name table that arrives late.
- **`ProductionPanel`** is `AutoSizingPanel` (free-floating, `panel-framework.md`); its body sits in a gutter
  margin (`SCROLL_GUTTER`) so the scroll bar never covers content.

## The bench is several orders at once, each with its own crew (#873)

The sim staffs every order each turn from the idle hands, highest priority first, so the overlay never
proposes a crew: there is no crew verb and no Crafters stepper. The header line is
`R of M orders running · C crafters · S spare` — R is orders with `crew_at_tool + crew_by_hand > 0`, M every
order, C = `bench.workers`, S the labor UI's `people_idle`. Each order row carries its count stepper, `↑` and
`✕` addressed by its published index: `−` is dead at `made + 1`, `↑` is absent at index 0. The delivered
count has one home, the `made/count` face.

## Ten verbs, one formatter each

The controller emits payload dictionaries; `Hud` relays them onto the `bench_*_requested` signals; `Main`
formats each with `Main.format_bench_*`: enqueue, order_count, remove, raise, priority, auto, auto_skip,
enqueue_kit, remove_kit, raise_kit. Each names the band by its durable `band_id` and an order by its index.
**No `workers` token is ever sent.** `command_guard` asserts the lines and that no line is built for a count of
zero or a raise of the head. The harness asserts every verb as the line `Main` produces, driven by real pointer input.

## Make, and what to make next

- **Make** on a good sends `count 1`; on several recipes it opens the Make picker (`ProductionMakePicker`):
  one radio line per recipe (label, cost, what it makes / lasts / grades), a count stepper where wanted,
  `Cancel` / `Start`. The recipe cannot change once the build starts. In the good view one band gets Make
  under Held; several bands get a Make per bench row.
- **Suggestions** are the sim's `craft_suggestions`, ranked by who is going without; the words are
  `ProductionSuggestionText` (consequence line, per-source hover, coming-up forecast). `IDLE MEANS IDLE`: the
  header's `S spare` is the figure the labor UI tells the player.
- **A raw material that will stop a craft is named** on the order (`short_to_finish`, a forecast riding the
  sub line's tooltip) and on the suggestion (`shortfalls`, a muted line): `Short 6.0 wood`,
  `Short 12.0 wood for all 6`, one decimal, never summed client-side.
- **Auto-craft**: the bench's Auto switch, the `AUTO` tag, an amber underlined Skip link when the sim has
  skipped the suggestion, and the dimmed suggestion.
- **A whole kit is one bench order** (#780): `ProductionKits` is the picker's arithmetic (passes =
  `ceil(N / output_per_pass)`, need against `materials_free`, exact, one decimal) and `ProductionKitSection`
  its rows. A kit order is ONE box (WORKING / WAITING / QUEUED, `<Kit> ×N`, progress, parts summed while
  folded, the whole kit's ↑ and ✕); the whole head row is the fold target. A kit row reads **claims**, not
  headcounts (`claimed` / `short` / `have` / `queued`): `Not used`, `<Item> N short, Q coming`, or
  `All N <noun> equipped`.
- **"For the tribe"** (#864): `HudCraftingVocab.for_tribe_mark(n, total)` words how much of a line is the
  tribe's; the tribe/bench list's lines are `<Item> ×N — making` and `— needed`
  (`ProductionBenchListView._tribe_lines`).
- **An order lends hands to a hunt**: its sub line ends `· n lent to the hunt` (`ORDER_LENT_FORMAT`), nothing at 0.

## Not on screen yet

Used per turn and how long a stock lasts (#1156), Nearby / Pick several (#1157) and Asked for / footing /
Keep (#1158) are designed and unbuilt; they are `Coming later` lines in the player manual. The rung ladder
and workshop hexes (#1116) and a Logistics row (#1076) have no hint on screen.

## Harness

`tools/ui_preview/chapters/production_overlay.gd` is the overlay's chapter and `fixtures_production.gd` /
`fixtures_crafting.gd` its fixtures (sim-shaped: crewed working orders, neutral and danger refusals, real
basket recipes with costs). It renders the busy bench, the kit picker, a three-recipe Make picker and the
28-bench good view at 1280x720 and 1920x1080, drives every control as real pointer input, and stands a real
`BandCityPanel` docked left and bottom to press the ⚒. `harness-ui-preview.md` has the tally rules.

## Key scripts

All under `clients/godot_thin_client/src/scripts/ui/production/` unless a path says otherwise.

| Script | Purpose |
|--------|---------|
| `ProductionController.gd` | `RefCounted` controller: mounts the three panels, owns scope / picked good / open place, the one switch (`note_channel`), `launch`, the ten bench verb payloads and `open_requested` / `close_requested` |
| `ProductionBook.gd` | The per-world catalogues (materials, rating vocabulary, recipe book, craft tracks, equipment config); a non-Array leaves the last value standing |
| `ProductionModel.gd` | Every number shown, derived once; all-static |
| `ProductionScope.gd` | The scope Dictionary, its dropdown entries, the walk |
| `ProductionStates.gd` | What an order is doing, read from the sim's two fields |
| `ProductionRoles.gd` | The role line and tool benefit, joined out of published fields |
| `ProductionLayout.gd` | Where the three panels sit in the room |
| `ProductionPanel.gd` | One scrolling panel (`AutoSizingPanel`) with its scroll-bar gutter |
| `ProductionStrip.gd` | The top strip: title, scope dropdown and walkers, counts, ✕ |
| `ProductionRail.gd` | The goods rail |
| `ProductionGoodView.gd` | The detail panel's good view |
| `ProductionPlaceView.gd` | The detail panel's place view: bench, Make next, kits; emits the verb signals |
| `ProductionBenchRows.gd` / `ProductionBenchListView.gd` / `ProductionBenchCard.gd` | The shared bench-row helpers (state bar, order name and progress), the benches list with its heading and tribe lines, and one band's card |
| `ProductionColumns.gd` | The two-up column row the place view builds when it has both a bench side and kits |
| `ProductionMakePicker.gd` | The recipe choice and count |
| `ProductionKits.gd` / `ProductionKitSection.gd` | The kit arithmetic and the kits section |
| `ProductionSuggestionText.gd` | The words of a Make next row |
| `ProductionWidgets.gd` | Tile, chip, state dot, split bar, caption and link |
| `ui/hud/hud_production_vocab.gd` | `HudProductionVocab`: the overlay's words, launcher glyph and tooltip, geometry |
| `ui/hud/hud_crafting_vocab.gd` | `HudCraftingVocab`: wire keys, formats, metas and geometry shared with the bench rows |
