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
map's overlay channel is Production, ONE menu (`ProductionMenu`) is a tab on the panel stage — the bar, a
Goods on hand column and a bench column — and the map carries the bench outlines. It replaced the free-floating
Materials & Crafting panel, whose class, controller and tests no longer exist.

## ONE SWITCH, AND LAUNCHERS THAT ASK FOR IT

The overlay is open exactly while `OverlayChannels.brings_panels(active_channel)`. `Hud.note_overlay_channel`
reaches `ProductionController.note_channel`; nothing else opens or closes it.

- **Close is a request.** The bar's ✕, the stage's Close and a repeated launcher emit `production_close_requested`;
  `Main._on_production_close_requested` clears the channel and the channel's change closes the panels.
- **Open is a request too.** The band header's ⚒ and the tribe page's ⚒ call `ProductionController.launch(band)`;
  an order's kit clause calls it with `toggles = false`. When the overlay is off, `launch` stores the scope
  and emits `open_requested` → `Hud.production_open_requested` →
  `Main._on_production_open_requested` → `set_overlay_channel(PRODUCTION_KEY)`; `note_channel` then consumes
  the stored scope instead of the selection. When it is on, `launch` re-scopes and re-renders, and the same
  launcher on the scope already showing asks for the close — the ⚒ has always toggled. A link inside another
  surface (the kit clause) never closes what it was pressed beside.
- A tribe launch is a band dict carrying `HudTribeVocab.OPEN_TRIBE_KEY`; the scope is then the tribe.
- **The menu is a stage WORK screen** (`HudStageVocab.ID_PRODUCTION`, `panel-framework.md` → "The panel stage"), and
  **its tab is held exactly while the channel is on.** `note_channel` on is `show_work`, off is `withdraw`; the
  stage's closer emits the close request. Another tab in front leaves the channel, its outlines and the scope alone.
- **A launcher never works out of sight.** Pressed while the tab is behind another, it brings it forward; it closes
  only a tab that is SHOWING on the same scope. The menu once hid itself whenever the stage held anything, so ⚒ with
  Outfitting or Knowledge open turned the channel on with nothing to see and the next press turned it off.
- **Picking Production in the ◐ menu brings a tab that is behind forward too**, through the picker's own
  `channel_picked`. `note_channel` cannot do it: the picker re-asserts the channel on every snapshot, so the tab would
  jump in front of whatever the player was reading.
- **There is no Esc step of its own**: Esc is the stage's Back, which closes the tab when it is the leftmost.
- The menu is centred in the stage's region (`StageController.region()`, below the strip), like every other surface,
  through `ProductionLayout` (pure rect arithmetic). **Folding the goods never moves it**: the left edge is always the
  one the menu has with goods open, folded or not, so a fold only draws in its right side.
- **A room narrower than `ProductionLayout.menu_min_width(true)` shows one column at a time.** The bench is the
  default; the folded goods strip's caret puts the goods in its place, and the caret again or a picked good brings the
  bench back. The remembered fold (`ProductionMenu.goods_open`) is the wide room's and is not touched. The bar is two lines
  there: the title, scope and ✕, then the running-out stepper and the counts.

## THE SIM RESOLVES THE REFUSAL; THE OVERLAY RENDERS IT

Every refusal (`CraftOffer.reason` + `severity`), shortfall number and grade is resolved sim-side and shown
**verbatim** (`.claude/rules/core_sim/crafting.md` → "On the wire"). A client cannot join the band's batch
readings, the bounding tool, the recipe's grade seams and the item's wear quantum correctly from what rides
the wire. `reason` + `severity` are the contract, not `available`: *"Not needed yet"* is a shrug and shows no
line; *"Short 4.9 bone"* is a problem and is tinted by its published severity (`HudCraftingVocab.REASON_COLORS`).
No surface composes a refusal sentence of its own, and nothing is dimmed for being a shrug.

`ProductionStates` reads what an order is doing off the published `blocked_severity`, `rate_per_turn` and
`short_to_finish`: danger is short of an input, neutral short of hands, else a rate above 0 is working and no rate is
**queued**. **An order nobody is working shows the worst of what holds it back**: with `short_to_finish` rows it is
short of an input even where the sim's severity is neutral or empty (stock for the next item, not for the run), and
`ProductionOrderRow.reasons_of` puts the shortage first, in the danger ink. An order being worked stays working with
the shortage as a quiet note. `block_of_order` is the severity and rate alone, what `bench_owed` asks. Queued is
no reason published and nobody putting work in; its crafters lent to a hunt is one way. A crewless workable order is the sim's neutral *"No spare hands this turn"*, never a danger. Where one state stands for
several orders (`worst_of`): input shortage, then hands, then working, then queued, then idle, so a band with one
working and one queued order reads as working. The map outline and its legend carry all four order states, and the
benches list's "M working" counts no queued order.

## THE QUEUE GATE IS `queueable`, NOT `available`

Anything the band knows how to make may be queued. `queueable` (every required craft learned — the server's
own enqueue test) gates Make, a suggestion's Make and the picker's radios; `available` (a pass can run now)
gates nothing. A queueable-but-short suggestion has a live Make and a muted `shortfalls` line; the refusal
under a disabled button is for an unlearned craft only. Need never caps an order or disables a kit's Start;
the one disable is an item with no queueable recipe.

## The one menu (`ProductionMenu`)

One card centred in the region, its top at the region's top. The **bar** (Production, previous / picker / next, the
totals, ✕) spans the full width; under it are TWO COLUMNS: **Goods on hand** on the left, a hairline, and the
**bench** on the right. The rail, strip and detail panels it replaced are gone, with their widths and arrangements.

- **Width** is the goods column plus what the bench rows need at full (`PLACE_ROW_WIDTH` plus the card chrome),
  shrinking with the room until the bench is `MENU_MIN_WIDTH`. It is the BENCH that shrinks, never the goods column
  (the smallest room the harness makes, 1280x720 beside the band dock, is about 748 px against the 661 the open
  column needs). The hairline has `GOODS_RULE_GAP` clear on each side, counted in `ProductionLayout.goods_span`.
  `ProductionLayout.bench_content_width(menu_width, goods_open)` is the one answer to how wide the bench's content
  is; `ProductionController._sync_widths` uses it for the place level and the one-column pages
  (`GOOD_CONTENT_WIDTH`, the benches list). The width never changes between views.
- **The goods column** is a fixed `ProductionLayout.goods_open_width()` (four `GOODS_TILE_WIDTH` tiles, their gaps
  and a scroll gutter). Its heading (caret, "Goods on hand") is one press target that folds it to a slim strip
  (`GOODS_FOLDED_WIDTH`) holding just the caret, with "Goods on hand" on its hover; the menu is that much narrower
  and the bench keeps its width. The fold is remembered for the session in `ProductionMenu.goods_open` (static),
  across closing the menu and changing village. Both headings stand on one height with their words centred, so they
  read level. Goods says "Goods on hand" and never the scope's name.
- **The bench column** has a heading that names what its body shows (the scope, a band, a good with its own art, or
  "What to make"; while a make step is open, the good being made). It has no caret and is not a press target: the
  bench is always open. **The body prints no title of its own**, so no name appears twice; a back button stays at
  the top of the body.
- **Each column scrolls on its own** and gets the full height between the bar and the card's foot. The card is the
  taller column's natural height, at most the room (`ProductionMenu._fit`); goods' natural height is that of its
  tallest tab, so switching tabs never resizes the card. The good page's header and footer count as fixed height beside the scrolling bench body. Drag and drop
  and its edge scrolling run in the bench body's own scroll.
- **Clicking a good** shows its page in the bench column beside the goods, with the picked tile marked.
- **Scope marks** (`ProductionScope.mark_of_scope` / `mark_of_band` / `mark_control`, the one helper no surface
  bypasses): a band wears the art of ITS OWN `settlement_stage_id` (`StageSprites`), else its stage glyph; a tribe
  wears `chief`, except a city (`tribe_settlement_stage_id` = `city`), which keeps its stage art; the whole people
  has none. Marks are untinted, `SCOPE_ICON_HEAD` in headings and `SCOPE_ICON_ROW` elsewhere: the section headings,
  the scope picker's face and entries, the back button, the bench cards and the band tick list.
- **Benches and crafters are counted by their marks** (`ProductionWidgets.count_mark`: art, figure, the whole phrase
  on the hover): both in the bar, the crafter mark alone on the cards (a band has one bench; its page's heading
  says it in words). The marks draw at `COUNT_MARK_SIZE` (26) and `COUNT_MARK_SMALL_SIZE` (20). `bench` is not
  `carpenters_bench`, a good of its own, and `crafter` is not `workers`, the digger every other job wears.
- **Scope** (`ProductionScope`, a small Dictionary): the whole people, a tribe (a city is its tribe's entry, as
  `TribePicker` lists it) or one band. The bar's dropdown lists exactly `TribePicker`'s entries with the
  whole people first; the arrows walk top-level entries, then a tribe's members once one is picked.
  Selecting an own band on the map while the overlay is on scopes to it (`on_unit_selected`); deselecting
  never resets the scope.
- **`ProductionModel`** is the one place a number is derived (all-static over the scope's bands and the
  `ProductionBook`), so rail, good view and place view cannot sum a thing two ways. Material lots for several
  bands merge by reading signature (sorted `axis:band` clauses); one band lists each batch. A material has a
  tile while the scope holds some, a recipe offers it, or a store row says something makes or uses it, so one
  that has run out stays on the list.
- **Rail** (`ProductionRail`): a row of tabs under the goods heading, one per group the scope has in the ledger's
  order (Gear, Bench tools, Materials), then only that group's tiles, four across. The tabs are the shared page
  tab (`ui/hud/PanelTabs.gd`: icon over word, the open one bordered on three sides and joined to the page below,
  read off `PanelTabs.OPEN_META`), as are the good page's and the What to make page's; their icons are
  `HudProductionVocab.GROUP_TAB_MARKS` and `GOOD_TAB_MARKS`. They sit outside the scrolling tiles
  (`ProductionMenu.mount_goods_tabs`). The active tab is remembered for the session by group id
  (`ProductionRail.active_group`); a group the scope lacks shows the first one without forgetting the choice. A
  CHANGE of the picked good to one in another group moves the tab to it; a snapshot re-render never moves it.
- **A goods tile** is art (`GOODS_TILE_ICON_SIZE`), the count under it and the green `+n` line; no name. Its hover
  is the name, then "N on hand", then "+n a turn" when something makes it, then the turns left while it is falling. A good with no art prints its name small
  where the art would be, so it is never blank. Every tile in a tab is `GOODS_TILE_WIDTH` x `GOODS_TILE_HEIGHT`.
  `ProductionWidgets.tile` is shared with the What to make page and the good page, which keep their names (an empty
  `name_text` leaves the name out). Materials with no art in the shipped data: grape, tea, tobacco.
- **The bench section shows one of four views.** The **good view** (one good's page, below). The **place
  view** (one band's bench in ONE column: the queue with kit orders, then Make next; no Kits section). The
  **benches list** for a scope of several benches with no good picked: "N bands · M working" (bands with an order
  in the working state), then one `ProductionBenchCard` per band (busy first, then idle) in one column. In the
  whole scope the cards stand under their tribes, built from the same `TribeRoster.subjects` walk as the bar's
  picker so the two list the same units: a heading per tribe or city (mark, name, its own counts) that scopes to it,
  its cards set in by `TRIBE_MEMBER_INDENT`, then the bands in no tribe. A tribe scope is one flat list. A card lists
  up to `CARD_MAX_ORDERS` orders with the place view's progress bar (`ProductionBenchRows.progress_fraction`), then
  "+N more"; an idle band's card says Idle and its "Make something" button opens that band's What to make page.
  **Each card's name line ends in the band's Auto switch**, the place view's own builder (`ProductionWidgets.auto_switch`),
  aligned down the list; the name clips first at a narrow width. A press sends that band's `bench_auto` through
  `ProductionBenchListView.auto_requested(entity, on)` -> `ProductionController._on_auto_from_card` and does not open
  the page. An idle bench with Auto on says why in place of "Idle" (`ProductionBenchRows.idle_auto_sub`, the place view's
  words). The place view never hides, locks or relabels the switch, so neither does the list. There is no tribe-wide
  or people-wide switch.
  The **What to make** page.
- **Rows are tight**: fixed-width name/words columns, with only text-bearing header lines and idle words expanding
  (a label with no width wraps a character per line); the harness bounds the largest horizontal void in any bench
  row at `MAX_ROW_VOID`.
- **The good page** (`ProductionGoodView`) is three nodes: `header` (back link, the held line, the tabs), the view
  itself (the open tab, which scrolls) and `footer` (Make). `ProductionMenu` mounts header and footer above and
  below its bench scroll, so neither moves. The **held line** is on every tab: one total whatever the grades or lots
  (the "Not made" chip for none) and `Lasts N turns` / `Out` in its tone.
- **Tabs** (the rail's `ProductionWidgets.tab`): **Make**, **Stock**, and with several bands in scope **Who's making
  it**. A good no recipe makes has **Stock** alone, the size it is beside Make. `ProductionGoodView.chosen_tab` (static, the
  session's) is what the player last pressed; `""` or a tab this good lacks shows the first, keeping the choice. A
  tab change or another good puts the scroll back to the top. The running-out stepper opens pages by the same rule.
- **Make, one band:** the count and the recipe rows (`ProductionMakePicker.body`), or the sim's reason in their
  place; the footer holds one full-width Make, its hover the recipe-is-fixed note where there are several recipes. A
  recipe row's hover sets each cost against what the band holds (`cost_lines`).
- **Make, several bands:** the band picker itself (`ProductionBandPicker`): the count, "N each · M in all", All
  idle, and one tick row per band with an offer — checkbox, name, state in quiet ink ("Idle", "Busy with Spears +1
  more", "Making 5", from `ProductionBenchRows.doing_text`) — ordered idle, making it, busy, then cannot (disabled,
  the sim's reason in place of the state and as the hover). A row's hover names the recipe that band will use (where
  there are several) and its costs against what the band holds. The first idle band starts ticked, else the first
  that can. The footer Make is disabled with nothing ticked.
- **Stock:** up to three titled sections, headed like the bench page's (`ProductionWidgets.section_heading`, a
  `section_rule` between two). **Each turn** (below) always. **Quality**: a `GridContainer` with `Amount` and one
  column per axis (the union over the lots, in published order, `–` where a lot lacks one), or `Count` and `Grade`
  for an item; band words in ink, not chips; absent when no lot has a reading or no grade is known, since the held
  line already gives the amount. Its heading's hover is `ProductionRoles.spent_first`: which lot of the recipe's
  INPUT the bench takes first, so it names that input, not the good on the page. **Used for**: bench tools only
  (`ProductionRoles.used_for`, the benefit sentence on its hover). No craft name or craft track otherwise.
- **Who's making it:** dot | band | "Making N" | bar | rate for each band with an order for the good, a blocked
  order's reason under its row; `NOBODY_MAKING` when none.
- **View state** on `ProductionGoodView` (count, recipe, ticks) survives snapshots; a rebuild drops only ticks of
  bands that left or can no longer queue. A change of good or scope, or leaving the page, resets it.
- **After Make.** One band in scope: the controller opens that band's bench (`_on_place_opened`, whose back link
  returns to the good). Several: one `make_requested` per ticked band with that band's `default_choice`, and the page
  shows Who's making it without that counting as the chosen tab.
- **The added row is lit** after a Make from the good page, What to make or a Make next picker. The controller notes
  the published bench before the command goes (`_expect_row`), and lights a row only when a later bench shows a new
  or grown order of that recipe, or a new kit order (`ProductionPlaceView.added_key`); it gives up after
  `MADE_ROW_WAIT_MSEC`, so a refused command lights nothing. The wash (`light`) holds `MADE_ROW_LIT_MSEC`, fading at
  the end, and `ProductionMenu.reveal_bench` scrolls to it. The sim appends every enqueue as its own order.
- **Type scale**: nothing in the menu draws under `MIN_FONT_SIZE` (11); the vocab names title 16, name 14,
  body 13, small 12, caption 11, a tile's count 15: the Band panel's scale, one step up for the titles. Carets and
  the bar's arrows are glyphs that render small for their size and keep larger ones. Shared widgets built elsewhere at smaller sizes (priority picker, inline links) go
  through `ProductionWidgets.raise_to_floor`. The back control is a ghost button (`ProductionWidgets.back_button`)
  of at least `BACK_MIN_HEIGHT`, arrow larger than the name.
- **An order the chief queued** (`by_chief` true) wears a "Chief" chip, else "Auto" when `auto`; an absent key reads
  false. **The chief sizes it**: its count is plain text (same column and text position as a stepper row's) with the
  hover "The chief sets this count", and it has no X (the slot stays empty). Priority, the up arrow, open and close
  and drag stay. He sizes his order to exactly the gear his jobs lack on every restaff, so an edited count was undone
  at once and a removed order came straight back; a player who wants more starts an order of their own, which is a
  separate row. The sim refuses the count and remove verbs for such an order. **An Auto order's count is plain text
  too** ("Auto sets this count"), since the fill and the chief both re-size it, but it keeps its X.
- **The whole menu describes one place.** Opening a bench (from the list or a good's benches) makes it the
  scope, so the bar, the goods and the bench section switch together, and the previous scope, picked good, a label
  and its mark are kept one level in `_return`. The back link (`_back_for`) restores that exactly; the good view links to the list it
  covers (or to the band's place in a one-band scope); a band scope with no return links up to its tribe, else
  the whole scope; a one-band people has no link. Choosing a scope (dropdown, arrows, launcher, map selection)
  clears `_return`.
- **The whole scope is named for the faction**: `ProductionScope.whole_label()` reads
  `FactionNames.name_of(PLAYER_FACTION_ID)` on every call as "<Name> faction", else "Entire faction", so the
  dropdown, titles and back links follow a name table that arrives late.
- **`ProductionMenu`** is `AutoSizingPanel` (free-floating, `panel-framework.md`) but sizes its two scrolling
  columns itself, since the base class fits one scroll; each body sits in a gutter margin
  (`SCROLL_GUTTER`) so the scroll bar never covers content.

## Made, used and how long it lasts (#1156)

- **Every per-turn figure is read from the bands' `store_rows`** (`made` / `used` by source, `stock`, `net`,
  `runout`; `.claude/rules/core_sim/logistics.md` → "Made and used, by source"). The row's `made` already holds
  the bench's share, so nothing is summed from bench orders or `material_upkeep_income`: the income row holds
  the bench too, and adding the two counts a bench-made material twice.
- **Turns left** (`ProductionModel.turns_left`): one band in scope reads its row's published `runout`; several
  read `total stock / -(total net)` over their rows, and are not falling when the total net is
  no further below 0 than `NO_FLOW` (the sim's own tolerance, so float residue is no runout). Words
  (`turns_text`): `Lasts N turns` (rounded down), `Lasts 50+ turns` above `LASTS_CAP_TURNS`, `Runs out this
  turn` under one turn with stock left, `Out` with none.
- **Tone** (`tone_of`) compares the WHOLE turns the player is shown with the sim's `stock_warning` cuts
  (danger at or under `danger_turns`, warn at or under `warn_turns`, else quiet), so one figure has one tone:
  2.9 turns reads `Lasts 2 turns` in danger. The levers ride `Hud.update_stock_warning` into
  `ProductionBook.stock_warning`; a delta carries them only on a change.
- **A goods tile** of a falling good wears a ring round its art (`ProductionRing`, filled `turns / ring_turns`,
  in the tone's colour; the fill reads the unrounded turns) and, with the whole turns at or under `ring_turns`,
  a corner badge of them (a quiet one light on dark, edged in its tone; an urgent one filled). The unfilled
  ring is dark on the picked tile and light elsewhere. Art sits in the same box with or without a ring, and
  the `+n` line keeps its space when empty, so the art stands at one height on every tile.
- **The goods rail stands A to Z by name in each group** (`ProductionModel.by_name`, over `rail_groups`), so a tile
  keeps its place from turn to turn. Turns left and wear never move it: a material a bench takes every other turn
  falls and recovers, and a sort on it shuffles the rail. The ring, the badge and the running-out stepper (soonest
  first) carry the urgency. What to make keeps `rail_groups`' own order.
- **Each turn** is `Made` and `Used` as split bars on one scale (the longer total fills the width), a total at
  each row's end and a hover per segment. Under each bar, from the bar's left edge, that side's sources in the
  bar's order (`from` for Made and `by` for Used, then swatch, name, amount), wrapping; there is no shared colour key. A zero side writes `0` and
  has no bar and no source line; both rows stand even when both are 0, so the tab is never empty. A source keeps
  one colour in both bars and none is the danger or warn tint (`HudProductionVocab.flow_color`).
- **The bar's running-out stepper** (`ProblemStepper`, the box the order of battle's problem stepper draws), left
  of the benches count, over `ProductionModel.running_out` (the scope's goods at danger, soonest first):
  `‹ ⚠ 5 running out ›` before a step, `‹ ⚠ 1 of 5 running out ›` on one, in danger ink, absent at 0. ‹ and › step
  and loop; the words step forward; from no position forward goes to the first and back to the last. A step opens the
  good's rail tab, unfolds the rail, lights the tile, scrolls it into view and opens its page by the tile press's
  path. **No index is stored:** the position is the picked good's place in the list, so a tile pressed by hand moves
  it, a reordered snapshot cannot point it at the wrong good, and a good outside the list (or no good page) is no
  position. The scope name gives way in a narrow bar.

## The bench is several orders at once, each with its own crew (#873)

The sim staffs every order each turn from the idle hands, highest priority first, so the overlay never
proposes a crew: there is no crew verb and no Crafters stepper. The heading is ONE line,
the section heading `Bench`, then in dim ink `C crafting` (`bench.workers`), or *No one crafting* for none, with the Auto
switch and the one Make button on its right. How many people are free is not shown: nothing here acts on it, and an
order waiting for hands says so on its dot.
`R of M orders running` and the set-aside total ride its hover. A band has one bench, so the line carries no
mark. Narrow panels drop the caption, never wrap.

## ONE ROW DESIGN for everything on the bench (`ProductionOrderRow`)

An item, a kit order, a part of a kit are all drawn by `ProductionOrderRow.line` (Make next has its own row,
below): one closed row, `ORDER_ROW_HEIGHT` tall, in fixed columns that align down the whole list and never shift:
caret | state dot | icon | name (+ Chief / Auto chip, the for-tribe mark) | bar | `made of total` | up | remove. The name takes the width the fixed columns leave; its chips ride at that column's right end. A column a row has nothing for keeps its slot (the
head order's ↑, a part's ↑ and ✕), and every cell carries `ROW_CELL_META` so a harness reads its x. Narrow
panels drop the bar first, then the icon (`level_for`, set by the controller from the detail width); never the
name, count or buttons. A closed row has no status column, box or state word: the dot carries the state.

- **The state dot** (`ProductionWidgets.state_dot`) is green, amber or red filled, or a hollow quiet-ink ring for
  queued (heavier than an idle bench's faint ring). It is drawn at `STATE_DOT_SIZE` inside a `STATE_DOT_TARGET`
  pointer target. What an order's state says is ONE ordered list (`ProductionOrderRow.status_lines`), read by the
  dot's hover (`dot_tip`) and the opened row, so the two cannot differ: what holds it back, worst first (the sim's
  reason verbatim, the shortfall forecast), and where the sim refuses nothing the state words (`Working. About 3
  turns left.`, `Queued. Nobody is working on it yet.`), first unless the shortage is the worse news.
- **A kit row**: dot = working when any part is worked, else its worst part; bar = `(done + Σ count × part
  fraction) / total`; count = made of total. Hover: for a working kit the longest part estimate (only when every
  unfinished part has a rate) and any stopped part; else the first part at the worst severity, named
  (`Spears: Short 1.2 bone`). ↑ and ✕ act on the whole kit.
- **Shift and a click moves a count by ten** (`COUNT_STEP_SHIFT`), on every `−` and `+` in Production: item and kit
  rows, both make pickers' footers and the kit picker's head. All of them are `ProductionWidgets.count_button`, which
  reads Shift off the click's own event and stops at the count's floor, so a Shift-click near the floor lands on it.
- **The count column is a stepper on every order row the player owns**: `- 0 of 13 +`. The words between the buttons
  have ONE width, that of `ROW_COUNT_WIDEST` ("999 of 999") measured from the font, and the column is sized from it
  (`ProductionOrderRow.count_width`), so the buttons stand at the same x on every row however many digits the
  figures have. Its buttons act without opening or closing the row. An item's `−` is dead at `made + 1` (floor tooltip), as the order's ✕ is what stops one. A kit row
  counts WHOLE kits, `kits_made` of `kits` (the name carries no `×N`), and its `−` is dead when `kits - 1 <=
  kits_made`; its buttons send `bench_kit_count <faction> <band> kit_order <id> count <n>`. The bar stays the
  fine-grained work fraction. At the narrow levels the stepper stays.
- **The list is grouped by priority**: three headings, High, Normal, Low (body size in dim ink, a step under `Bench`), always drawn while the bench has
  any order, each group in queue order. An empty group shows an outlined **Drag here** pill, always and not only
  during a drag, so a player can see that rows move between groups. That is a stable sort of the
  stored queue by priority, which is how the sim works it. Everything under a heading (rows, kit parts, the open
  block, the pill, the insertion line) is set in by `GROUP_INDENT`: the name column gives up the width (`inset` on the
  row spec, subtracted from its least width, so `level_for` is unaffected) and every later column keeps its place. Rows carry no High / Low chip, the heading says it; the
  Chief chip stays. Every command still names an order by its STORED index, never its displayed position.
- **The arrow stays**: `bench_raise` / `bench_raise_kit` move a unit up one within its group and, from the top of
  a group, into the bottom of the next group up (rank-aware on the server). It is absent only on the first unit of
  High.
- **Drag and drop sets priority and order** (`ProductionBenchGroups`, the engine's own drag through
  `set_drag_forwarding`). A "unit" is one order or a whole kit order. Any unit row drags, a kit by its row (its parts
  and details travel with it); a part does not, and a button stays a button. A grip at the far left of the row
  (`ProductionGrip`, two columns of three dots, brighter while the pointer is on the row, the drag cursor) shows it
  can. A plain click still opens the row: `ProductionWidgets.hover_row` opens on release, and a drag or a move past
  `CLICK_MOVE_TOLERANCE` spoils the click. While dragging the source block dims, a compact icon-and-name preview
  follows the cursor, and one bright line shows where the unit will land. A pointer at a heading's height targets
  the top of that group; elsewhere the target is the nearest BOUNDARY between
  unit blocks, or an empty group's pill (which lights up in place of the line), to the pointer, so the line never
  lands inside an open kit or an open row's details; where nothing would change (just above or below itself) no line is drawn and a
  drop sends nothing, as it does outside the list. Near the top or bottom edge of the scroll area the list scrolls.
- **A drop sends one verb**: `bench_move <faction> <band> (order <i> | kit_order <id>) priority <high|normal|low>
  place <k>`, `place` being the 0-based position among that group's units counted WITHOUT the dragged one.
- **Esc cancels a drag and nothing else.** The engine does not cancel a drag on Esc here, and `Main._unhandled_input`
  reads the same key as the stage's Back (which can close the menu). The list reads Esc in `_input` while a drag is
  in flight, cancels it and marks the key handled, so `Main.escape_claimant` is never asked.
- **A snapshot mid-drag is held** (`ProductionPlaceView._held`) and applied when the drag ends, so the list is
  never rebuilt under the cursor. A drop is checked against the NEWEST orders: a dragged order that is gone, or
  whose index now names another order (its key differs), sends nothing.
- **The open row stays the same order after a move.** An open key counts which of a recipe's orders it is in stored
  order, so moving one past another of its recipe swaps their keys; the drop re-keys the open row from a prediction
  of the new stored order (grouped by priority, the moved unit at its place in its group). Merely regrouping the
  display changes no key.
- **Pressing a row** (not its buttons) opens it in place, one at a time, and pressing again closes it. An open item
  shows two blocks with a `section_rule` between. **How it stands:** one line per `status_lines` entry, a
  `ProductionWidgets.state_dot` in its own column and the words in normal ink beside it (danger red, neutral amber,
  working green, queued the hollow ring; a shortage on a worked order is amber here while its closed dot stays
  green), then Skip on its own line where it applies. The lines come from the
  order's `blocked_reasons` (a reason an entry; `blocked_reason` is the same joined with ` · ` for one-line surfaces) and
  one line per `short_to_finish` material they do not already name (`ProductionOrderRow.reasons_of`). The block's edge
  is drawn in the group's indent (`OPEN_BLOCK_REACH`), clear of the grip. **Settings:** two columns, a fixed caption column and every
  value on one left edge: Priority (buttons as wide as their words), Crafters (words, then the crew marks, which are
  absent with nobody and no seat), and only when present Recipe, Grade, Set aside, Lent and Extra kit (a spare
  order). An open kit shows its status lines (the working time, the stopped part), then its parts as whole rows
  shifted right by `ROW_PART_INDENT` (caret, dot, icon and name; the indent comes out of the name column so every
  later column keeps its x) with a thin guide line down their left. A part shows `0 of 3` as plain text with no
  stepper, no caret and nothing to open (the server refuses a count on a part); its state is on its dot's and its
  name's hover.
- **The open row and what it reveals sit in ONE block** (`ProductionOrderRow.block`): a lighter wash, a coloured
  left edge drawn over the row's gutter (it takes no layout room), and a little space above and below. The caret
  is drawn at `ROW_CARET_FONT_SIZE` and turns down; the open row's name is emboldened.
- **Open state follows the order, not its index** (`ProductionPlaceView._order_keys`: a kit order is its id, a
  loose order its recipe and which of that recipe's orders it is), survives snapshots, and resets when the band
  changes.
- **The page has two sections, `Bench` and `Make next`**, headed in one style (`ProductionWidgets.section_heading`:
  under the page's title, over a cap; `Coming up` stays a cap inside Make next). A hairline
  (`section_rule`) and the page's section spacing stand between them, only when there is a Make next section.
- **A Make next row** (`ProductionOrderRow.suggestion_line`) is icon | `<Item> ×N` (and the for-tribe mark) over its
  reason | Make. It has no caret, grip or dot column: the icon stands at the section's left edge and Make shares the
  right edge of the bench heading's Make. The reason (the consequence, the wear-out words, or a refused item's
  reason) is ALWAYS on its own line under the name, at every width, and wraps short of Make. The sources,
  shortfall and Auto-skipped note ride its hover. Rows stand `SUGGESTION_SEPARATION` apart. The recipe picker opens
  close under its row, set in to the name's left edge.
- **There is no Kits section on a band's page.** Kits are made, and read as `N of M`, on the What to make page.

## Twelve verbs, one formatter each

The controller emits payload dictionaries; `Hud` relays them onto the `bench_*_requested` signals; `Main`
formats each with `Main.format_bench_*`: enqueue, order_count, remove, raise, priority, auto, auto_skip,
enqueue_kit, remove_kit, raise_kit, kit_count, move. Each names the band by its durable `band_id` and an order by its index.
**No `workers` token is ever sent.** `command_guard` asserts the lines and that no line is built for a count of
zero. A raise names any order from index 0: the first stored order can stand below the top of High, and the server
refuses only the first unit of High. The harness asserts every verb as the line `Main` produces, driven by real pointer input.

## Make, and what to make next

- **One Make on a band's page** sits on the bench caption, there whenever the band has any offer or kit need.
  It opens the band's **What to make** page (`ProductionMakeListView`, a page of the bench section, not an
  inline box). No kit row has a button and no "Outfit" word exists in Production.
- **What to make** opens with a search field (name, case-insensitive; `ui/SearchGlyph.gd` draws the magnifying
  glass at its right end while it is empty, where the clear button then stands), then a row of tabs, Kits, Gear,
  Bench tools and Materials, drawn by the same `ProductionWidgets.tab` as Goods on hand's. Only the open tab's tiles
  show, without the group caption, and tiles keep their names: the goods rail's own icons and in-group order
  (`ProductionModel.rail_groups` over this one band), with a kit as a tile too ("7 of 7" where in use, "Not used"
  otherwise, the kit's own mark else its job's). Only what some recipe or kit can produce is listed, so a raw
  material with no recipe is absent. In each tab what the band can make now comes first and the rest are greyed,
  the sim's reason on hover; pressing a greyed tile opens its step with that reason in place of the picker. A
  group with nothing in it has no tab; no match shows one line.
- **The tab is remembered for the session** (`ProductionMakeListView.active_tab`, separate from the goods tab; a
  group this band lacks shows the first tab without forgetting the choice). **Search looks through every group**:
  while the field has text every match shows under its group's caption with no tab lit, and clearing it returns to
  the tab; pressing a tab clears the search and shows that tab. The search field is never rebuilt, so it keeps focus
  while typing. While not searching the body is as tall as the tallest tab (every tile is `MAKE_TILE_HEIGHT`, rows
  from the page's width), so a tab switch never resizes the card. The tabs sit in the bench body's one scroll, so
  they scroll with the page. Back from a step keeps the tab.
- **The make step** is on the same page: a good gets `ProductionMakePicker` (recipe, count, Make), a kit gets
  `ProductionKitSection.picker` (how many, per-part recipes, Make). Back returns to the list with its search
  and the panel's scroll kept; Make sends the order and `finished` returns the controller to the band's page.
  From an idle card the page's back returns to the benches list. State is view state on the page; a different
  band, a picked good, a scope change or the overlay closing resets it (`ProductionController._close_make`).
- **The search field is never rebuilt**: it is a permanent child of the page and a snapshot re-renders only the
  header and body around it, so text, caret and focus survive. It is a `LineEdit`, so `TextEntryFocus` holds
  the keyboard while it has focus; Esc in it releases focus and is spent there, and hiding the page releases it.
  The controller sets the page's visibility once per render, never hide-then-show, which would drop the focus.
- **Both pickers draw one item the same way** (`ProductionRecipeRows`): a box with the item's art, name and
  `have N · make N`, over one full-width row per recipe. The whole row is the press target and the chosen one is
  lit; an item with one recipe shows its cost and nothing to choose. A cost is the material's art, amount and name,
  red when the band is short of it. **Each material keeps one column down an item's recipes**, as wide as its own
  longest figure, because the widest items take five materials between their recipes and fixed cells would wrap.
- **An amount never rounds to nothing**: `ProductionWidgets.amount_text` is one decimal, two where one would read
  `0`, and `<0.01` below that (a trap takes 0.05 bone).
- **A good's Make** sends `count 1` by default; several recipes show the picker's rows (label, cost,
  what it makes / lasts / grades), under a count stepper and over `Cancel` / `Make`. The recipe cannot change once the
  build starts. The good page draws the body alone and puts its own Make in the footer (above).
- **Suggestions** are the sim's `craft_suggestions`, ranked by who is going without; the words are
  `ProductionSuggestionText` (consequence line, per-source hover, coming-up forecast).
- **A raw material that will stop a craft is named** on the order (`short_to_finish`, a forecast riding the
  sub line's tooltip) and on the suggestion (`shortfalls`, a muted line): `Short 6.0 wood`,
  `Short 12.0 wood for all 6`, one decimal, never summed client-side.
- **Auto-craft**: the bench's Auto switch, the `AUTO` tag, an amber underlined Skip link while Auto is on and the
  first stored order is a danger-blocked Auto order that is not the chief's (`_skip_applies`), and the dimmed
  suggestion.
- **A whole kit is one bench order** (#780): `ProductionKits` is the picker's arithmetic (passes =
  `ceil(N / output_per_pass)`, need against `materials_free`, exact, one decimal) and `ProductionKitSection`
  the kit step's picker. A kit order is ONE row like an item's (`<Kit>`, a whole-kit stepper, the whole kit's ↑ and ✕), opening to its parts.
  A kit's `N of M` on the What to make tile reads **claims**, not headcounts (`claimed` / `short` / `have` /
  `queued`): `Not used`, `<Item> N short, Q coming`, or `All N <noun> equipped`.
- **"For the tribe"** (#864): `HudCraftingVocab.for_tribe_mark(n, total)` words how much of a line is the
  tribe's; the tribe/bench list's lines are `<Item> ×N — making` and `— needed`
  (`ProductionBenchListView._tribe_lines`).
- **Made for another band** (#1079): a bench order carries `purpose` (0 own need, 1 another band asked, 2 spare up
  to the chief's goal) and `for_bands` (`[{band_id, units}]`). The row wears `for Ashfell` / `for Ashfell +1`
  (hover: one `2 for Ashfell` line per band; a purpose-1 order at Low adds that only crafters with nothing else to
  do make it) (`ProductionPlaceView._asked_marks`), beside the tribe mark; a kit part wears neither. A purpose-2
  (spare) order has no mark: its Chief chip's hover says it is extra kit (`CHIEF_SPARE_TAG_TOOLTIP`) and its opened
  row carries `DETAIL_SPARE`. Only the chief's sizing assigns that purpose, so such an order always has the chip.
  Band ids are named by `HudFormat.band_name_for_id` over `ProductionPlaceView.bands`, which reads `another band`
  for an id no band answers to. A suggestion source of kind `asked` (`asked_band`) is a neighbour's request, never a
  crew or a tile: when every source is asked the consequence reads `Ashfell needs 3` / `Ashfell and 1 more need 5`
  and the hover has one `Ashfell: 3 needed, 6 people going without` line each; any other mix keeps the crew wording
  (`workers without`).
- **An item's name is never trimmed or pushed out by its marks** (#1079), at every menu width. `ProductionOrderRow._plan`
  measures the name and every chip (tribe, `for X`, Chief / Auto): when they fit the name column they stay on
  the name's line; when they do not, ALL the chips go on a second line (`_second_line`, cell `marks`) that starts at the
  name's left edge and runs to the row's buttons, wrapping where it must. A row with no marks keeps `ORDER_ROW_HEIGHT`.
  The dash that leads the tribe mark is dropped on the second line. A name wider than its column alone still
  ellipsizes and carries its full text on its hover. The unit's block (`block()`) holds
  the whole stacked row, so the drop line (`ProductionBenchGroups._target_at`, which reads block edges) follows the
  taller rows; `ui_preview/chapters/logistics_make_for.gd` asserts name, mark and drop geometry at 1280x720 and 3840x1050.
- **An order lends hands to a hunt**: its sub line ends `· n lent to the hunt` (`ORDER_LENT_FORMAT`), nothing at 0.

## Not on screen yet

Nearby / Pick several (#1157) and Asked for / footing /
Keep (#1158) are designed and unbuilt; they are `Coming later` lines in the player manual. The rung ladder
and workshop hexes (#1116) and a Logistics row (#1076) have no hint on screen.

## Harness

`tools/ui_preview/chapters/production_overlay.gd` is the overlay's chapter and `fixtures_production.gd` /
`fixtures_crafting.gd` its fixtures (sim-shaped: crewed working orders, neutral and danger refusals, real
basket recipes with costs). It renders the busy bench, the kit picker, a three-recipe Make picker and the
28-bench good view at 1280x720 and 1920x1080, drives every control as real pointer input, and stands a real
`BandCityPanel` docked left and bottom to press the ⚒. Its last states (`_flow_states`) cover made and used,
turns left, the rings, badges and tones and the running-out stepper, the spare order, the four dot states and the good page's tabs, footer and lit row, at 1280x720 and 3840x1050
(`production_flow_*`); `FixturesProduction.store_rows` derives a band's rows from its bench orders.
`harness-ui-preview.md` has the tally rules.

## Key scripts

All under `clients/godot_thin_client/src/scripts/ui/production/` unless a path says otherwise.

| Script | Purpose |
|--------|---------|
| `ProductionController.gd` | `RefCounted` controller: mounts the menu, owns scope / picked good / open place, the one switch (`note_channel`), `launch`, the ten bench verb payloads and `open_requested` / `close_requested` |
| `ProductionBook.gd` | The per-world catalogues (materials, rating vocabulary, recipe book, craft tracks, equipment config); a non-Array leaves the last value standing |
| `ProductionModel.gd` | Every number shown, derived once; all-static |
| `ProductionScope.gd` | The scope Dictionary, its dropdown entries, the walk, and the one scope-mark helper |
| `ProductionStates.gd` | What an order is doing, read from the sim's two fields |
| `ProductionRoles.gd` | What a bench tool is for and buys, and which input lot is spent first, joined out of published fields |
| `ProductionLayout.gd` | Where the menu sits in the room, the goods column's width and the bench content width (rect arithmetic) |
| `ProductionMenu.gd` | The one menu: bar slot, the goods and bench columns with their headings and scrolling bodies, the remembered fold |
| `ProductionStrip.gd` | The bar: title, scope dropdown and walkers, the running-out stepper, counts, ✕ |
| `ui/hud/PanelTabs.gd` | All-`static` builder of the one page tab and its row, used here through `ProductionWidgets.tab` / `tab_row` |
| `ProductionRail.gd` | The goods tabs and the active group's icon tiles (the goods column) |
| `ProductionRing.gd` | A goods tile's art box and the turns-left ring drawn round it |
| `ProductionFlowBar.gd` | One split bar of a good's made or used, a segment per source |
| `ProductionGoodView.gd` | One good's page: fixed header and footer around the Make / Stock / Who's making it tabs |
| `ProductionPlaceView.gd` | The bench section's place view: heading, orders and kit orders, Make next; emits the verb signals |
| `ProductionOrderRow.gd` | The one closed row (fixed columns, width levels, the state dot's words); all-static |
| `ProductionBenchGroups.gd` / `ProductionGrip.gd` | The priority-grouped list and its drag and drop (target, line, autoscroll, Esc); the drag grip |
| `ProductionBenchRows.gd` / `ProductionBenchListView.gd` / `ProductionBenchCard.gd` | The shared bench-row helpers (state bar, order name and progress), the benches list with its heading and tribe lines, and one band's card |
| `ProductionMakePicker.gd` | The recipe choice and count, and the count stepper both pickers share |
| `ProductionRecipeRows.gd` | One item's box and its recipe rows, shared by the good picker and the kit step; owns the cost columns |
| `ProductionBandPicker.gd` | The band picker: count and tick rows per band, All idle; all-static, the good view owns its state |
| `ProductionKits.gd` / `ProductionKitSection.gd` | The kit arithmetic; the kit step's picker |
| `ProductionMakeListView.gd` | The band's What to make page: search, grouped tiles, the make step; the search field is never rebuilt |
| `ui/hud/ProblemStepper.gd` | The `‹ words ›` box a count of problems is stepped through with |
| `ProductionSuggestionText.gd` | The words of a Make next row |
| `ProductionWidgets.gd` | Tile, chip, state dot, split bar, caption and link |
| `ui/hud/hud_production_vocab.gd` | `HudProductionVocab`: the overlay's words, launcher glyph and tooltip, geometry |
| `ui/hud/hud_crafting_vocab.gd` | `HudCraftingVocab`: wire keys, formats, metas and geometry shared with the bench rows |
