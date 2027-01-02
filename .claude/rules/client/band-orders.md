---
paths:
  - "clients/godot_thin_client/src/scripts/ui/hud/hud_orders_vocab.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/BandOrdersController.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/BandOrdersSheets.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/{JobController,JobModelKind}.gd"
  - "clients/godot_thin_client/tools/ui_preview/chapters/job_kind.gd"
  - "clients/godot_thin_client/tools/ui_preview/chapters/band_orders.gd"
---

# Band orders -- the chief on the work list and in the jobs (#860)

The sim half is `.claude/rules/core_sim/work-party.md` (the band-order sections and wire paragraph);
the design is `docs/plan_labor_at_scale.md` -> "Band orders -- the chief", with the visual reference
in `docs/prototypes/band_orders/`. This file is the client's: what is drawn from the wire, where, and
what each button sends.

## The wire the client reads

- `band_orders` on a band dict (a band with a leader only): one dict per order -- `kind` (`food`,
  `fodder` or a material id), `target`, `priority` (lowercase word), `chief_owned`, `draw`, `on_hand`,
  `has_site` / `site_x` / `site_y`, `sustainable`, `has_consumers`, `hold_heads` / `hold_wanted`,
  `refill_heads` / `refill_wanted`, `take`, `limit` (`""` / `"hands"` / `"kit"` / `"land"`), `limit_item`
  (the equipment id when `limit` is `"kit"`), `limit_count` (units of that item missing across the order's
  rows), `land_gives`. `"kit"` can be set with no hands short. For food and fodder `target` and `on_hand` are **turns** and
  `draw` / `take` are units a turn; for a material all of them are units.
  `take` is the steady income for food (a hunt's loads averaged), and what landed last turn for the rest.
  A food source's own figure in the job follows the same rule per row (`HudOrdersVocab.food_of`, the sim's
  `steady_food`). `take` is the whole band's, so every row that brings the product in is listed and the rows add
  up to it. The split between the chief's crews and the player's is the total's tooltip, shown only when the
  player's rows bring some in.
- `order_kind` and `chief_owned` on every labor row: the order the row is listed under (`""` for a
  player-crewed row). `HudOrdersVocab` is the only reader of both.
- The command is `band_order <faction> <band> <kind> set <target> <priority> | release [row] |
  claim [row]`, rendered by `Main.format_band_order` from the `band_order_requested` payload.
  `BandOrdersController` is the only emitter; `HudLayer` relays it. There is no optimistic write to the
  rows: the server restaffs at once and the next snapshot carries the order and its rows. The order's job
  shows the pressed name or priority until then (`HeldPress`, `land-panel.md`).

## The orders on the work list

Each order is one row of the work list under `The leaders' orders` (`band-city-panel.md` -> "The work list"),
in the order `HudOrdersVocab.shown_orders` ranks them: Food, Fodder, then the materials in wire order. A
released order (`chief_owned` false) stands among the work rows. A press opens the order's job.

- **The state is the first match of `HudOrdersVocab.state_of`**: (1) `sustainable < draw` -> amber `Falling X
  a turn — <why>`; (2) `take < draw` and (hold short or `limit` is not `""`) -> red Falling, worded by the
  limit; (3) a short hold or refill crew, or a `"kit"` limit with `on_hand < target` -> amber `Refilling
  slowly — <reason>`; (4) refill wanted with no refill heads -> amber Holding; (5) `on_hand >= target` -> `At
  target`; (6) green Refilling with its ETA (`eta_turns`).
- **The wire's `limit` words what holds an order up** (`limit_phrase`): `"hands"` keeps the hand wording;
  `"kit"` names the item with `limit_count` (`kit_noun` agrees it with the count); `"land"` gives no hand
  count; `""` names no shortfall. Under `"kit"` that item is dropped from the `short …` clause.

## A stand, a source and the whole order

- **A stand or a source is its own job** (`JobModelGather`, `JobModelHunt`, `JobModel.deposit`), never the
  whole order. A chief's row says `<Leader> sends them` and its verb is `Crew it yourself` (release with the
  row's address) and its controls read as facts only, with no `Stop` (the sim refuses a hand command on it). A player's row or place under a
  chief-owned order offers `Let <leader>` (claim with its address) beside its own `Start` / `Stop`. On a stone
  or wood stand the notes carry `could keep it for you` with a hand-it link (claim of the whole kind) while
  the player runs the order, or the no-row line (`BandOrdersSheets.no_row_words`) where the chief owns it and
  the stand has no row.
- **The whole order is a job in the bottom panel**, opened from the work list's order row and from a Stores row
  below its goal (`order_sheet_requested` -> `JobController.open_kind`): `land-panel.md` -> "A whole kind
  of work". The fodder job's `What eats it` list reads every tamed or penned herd the band's people keep
  that draws fodder (`_band_eating_herds`; a tamed herd its range feeds outright draws none and is not
  listed): fodder a turn is `fodder_draw + pen_fodder_shortfall`, and the range share of the split bar is
  `pen_pasture_fraction`. The order's `has_consumers` is "keeps a tamed or penned herd".
- **Wire rows name their tile `target_x` / `target_y`**, never `x` / `y`: the source and stand lists read
  those. (`x` / `y` belong to herd dicts and the work row models, which is where the pen line and
  `BandOrdersController` read them.)
- **Council wording**: `HudOrdersVocab.who_verb` conjugates for an elders' council (`The elders keep`).

## Key scripts

| Script | Purpose |
|--------|---------|
| `ui/hud/hud_orders_vocab.gd` | `HudOrdersVocab`: every word of the arc, the wire readers, `state_of`, `eta_turns`, `summary_of`, `by_product_rows`. |
| `ui/hud/BandOrdersController.gd` | The sends, the row lookups (`side_of`, `order_for_source`) and the request to open an order's job. |
| `ui/hud/BandOrdersSheets.gd` | What an order runs: its rows, their names and takes, the portrait and the words a job says about one row. |
| `ui/hud/JobModelKind.gd` | The whole order's job: title, verbs, columns and big-view sections. |
| `tools/ui_preview/chapters/job_kind.gd` | A whole order's job, led and player-run: every press, the pick rules, a place and the way back. |
| `tools/ui_preview/chapters/band_orders.gd` | The order and row jobs, each button pressed and its `band_order` line compared. |

## What is approximated

- A site is named by the map's terrain label through `Main` -> `Hud.set_terrain_label_lookup` ->
  `BandOrdersController.site_name` (`Karst Highland (21, 14)`); the order itself carries no name, and the
  bare coordinates stand in until the lookup is injected.
- The fodder job's per-herd fodder is `fodder_draw + pen_fodder_shortfall`; the sim publishes no single
  per-pen demand figure.
- A player row's offer picks the fodder order when the row's `fodder_yield` exceeds its food yield, else
  the food order.
- On screen the word is **fodder** everywhere; `Hay Meadow` and `hay grass` stay as plant and place names.
