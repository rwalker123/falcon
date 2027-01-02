---
paths:
  - "clients/godot_thin_client/src/scripts/ui/ScreenLayout.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/ScreenLayoutController.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/LandPanel*.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/hud_land_panel_vocab.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/Job*.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/Big{View,Front,Pages}.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/Band{FormController,FormView,FormGoods,GroupsModel,Row}.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/{Scout,Trade,Split}FormModel.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/FormParts.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/hud_form_vocab.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/AboutData.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/hud_job_vocab.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/hud_object_vocab.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/ObjectPicture.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/ThingsRow.gd"
  - "clients/godot_thin_client/tools/ui_preview/chapters/{picture_panels,band_groups,party_forms}.gd"
  - "clients/godot_thin_client/assets/objects/**"
  - "clients/godot_thin_client/tools/ui_preview/chapters/land_panel.gd"
  - "clients/godot_thin_client/src/scripts/ui/LookStyle.gd"
  - "clients/godot_thin_client/src/scripts/ui/GlassLayer.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/hud_painting_vocab.gd"
  - "clients/godot_thin_client/assets/overlay/glass*"
  - "clients/godot_thin_client/assets/paintings/**"
  - "clients/godot_thin_client/assets/fonts/alegreya/**"
  - "clients/godot_thin_client/tools/screen_layout_guard.gd"
---

# The new look and the land panel

The map is the screen: new surfaces lie on it as glass, in their own type. The design is
`docs/plan_interface_look.md`, with pictures and source in `docs/prototypes/interface_look/`.

## Key scripts

| Script | What it owns |
|--------|--------------|
| `ui/ScreenLayout.gd` | Every new surface's rectangle, as pure maths in canvas px |
| `ui/hud/ScreenLayoutController.gd` | The live layout: gathers the inputs, places the corner and the events pane, says when the rects changed |
| `ui/LookStyle.gd` | Colours, type sizes, the Alegreya fonts, the widget builders, the Theme |
| `ui/GlassLayer.gd` | The panes under the surfaces (`assets/overlay/glass*.gdshader*`) |
| `ui/hud/hud_painting_vocab.gd` | Which painting each selection wears |
| `ui/hud/LandPanelModel.gd` | What the panel says, as a plain Dictionary; column order |
| `ui/hud/LandPanelPaging.gd` | What one page of that holds, measured for the view: columns or things by px, the hex heading's width |
| `ui/hud/LandPanel.gd` | The view: painting, names, verbs, the things or job row (or columns), the pager, ✕ |
| `ui/hud/LandPanelController.gd` | Gathers the selection's facts, answers presses, owns when the left card shows |
| `ui/hud/JobModelAbout.gd` | The big view of what is picked: every column written out, the card's lines as `name value` rows, plants, units, what is on the hex |
| `ui/hud/AboutData.gd` | Reads what that view is written from off the drawer, the chips and the sighted armies |
| `ui/hud/hud_land_panel_vocab.gd` | Every word and number of the panel |
| `ui/hud/JobController.gd` | Which job is open and whether its big view is; gathers its facts and answers its presses |
| `ui/hud/JobModel.gd` | What a job's panel and big view say, as plain Dictionaries (deposits, and the parts every job shares) |
| `ui/hud/JobModelHunt.gd` | The same for a herd's job |
| `ui/hud/JobModelGather.gd` | The same for a plant patch's job |
| `ui/hud/JobModelKind.gd` | The same for a whole order's job |
| `ui/hud/BigView.gd` | The big view: heading line, the pages and the foot (pager, reason, go button) |
| `ui/hud/JobBigFront.gd` | What page one of a source's big view says, and what is left for the later pages |
| `ui/hud/HeldPress.gd` | A choice shown before the server has answered it |
| `ui/hud/JobPlaceFront.gd` | The same page one for a whole order, a store, a new store and a road |
| `ui/hud/BigFront.gd` | The view of page one: what the player sets |
| `ui/hud/BigPages.gd` | Deals the later pages' sections into columns and pages; heights in, indices out |
| `ui/hud/FormParts.gd` | The parts both the forms and the jobs are built from: picture, spinner, pager, go button, reason |
| `ui/hud/BandGroupsModel.gd` | What our own band's panel says: one group per kind of work, food and morale |
| `ui/hud/BandRow.gd` | The view of those groups |
| `ui/hud/BandFormController.gd` | Opens, draws and presses Scout, Trade and Split in the big view; the form's state and command lines stay `BandPanelController`'s |
| `ui/hud/BandFormView.gd` | The view of a party form: its blocks, its goods lists by pages, the typed amount |
| `ui/hud/BandFormGoods.gd` | A goods list's rows as data, and how an amount reads |
| `ui/hud/{Scout,Trade,Split}FormModel.gd` | One form each, as data |
| `ui/hud/hud_form_vocab.gd` | Every word and number of the forms |
| `ui/hud/JobFloorChart.gd` | The floor chart in the new look, on `HarvestFloorChart`'s model and input |
| `ui/hud/hud_job_vocab.gd` | Every word and number of a job |
| `ui/hud/JobModelStore.gd` | The store's job: heading, columns, big-view sections, goods order and goal steps |
| `ui/hud/JobParts.gd` | A job's small panel: turns its model into parts (people, yield, spins, next, go) and the heading words it keeps |
| `ui/hud/JobRow.gd` | The view of those parts, and which leave when the row is narrow |
| `ui/hud/ThingsRow.gd` | The hex's things as pictures, with the gold ring and the tag that names a press |
| `ui/hud/ObjectPicture.gd` | One object picture at a height, lit or dimmed |
| `ui/hud/hud_object_vocab.gd` | Which picture each thing, good, tool, rung and crew wears (`assets/objects/`) |
| `ui/hud/JobModelRoad.gd` | The road's job: heading, columns, ladder rows and notes |
| `ui/hud/JobNotes.gd` | A job's own sentences: rewords every work note the model carries |
| `ui/hud/BuildingsController.gd` · `BuildingsModel.gd` · `BuildingsView.gd` | The Build panel of one hex: which side, building and page; what it says; its view. Holds no command of its own |
| `ui/hud/WildBuilds.gd` | What the hex's wild things can have built on them, as choices of that panel |
| `ui/hud/RungStops.gd` · `RungSpinner.gd` | The Build rule read off the ladder, and the `‹ stop ›` control both `Build up to` and `Improve` use |
| `ui/hud/FromPart.gd` | `From ‹ band ›` beside a button that sends people |
| `ui/hud/JobReason.gd` | The one true reason nobody would go, and the control it is about |
| `ui/hud/PartyPanelModel.gd` | A party's panel: people, where it is bound, food and goods |
| `ui/hud/HeldSlots.gd` | Sizes and choices decided once per selection |
| `ui/hud/HoverAbove.gd` | Lifts a row's hovers clear of its controls |
| `ui/StepControl.gd` | The one `−` and `+` of a count: steps, Shift, the held repeat |

## One layout owner

`ScreenLayout.compute` takes the canvas, the reserved edges (keyed by `Side`), the events height, the
size of what stands in the corner and whether the panel is open. A new surface reads a rect from it
and places nothing itself.

- **The detail card never lies over the painting.** It ends at the panel's top edge and scrolls; where there
  is not room for that (and always in the small layout) the panel drops its painting while the card is open.
- **The events, the card and the panel's words share one left edge** (`ScreenLayout.text_inset`).
- **The small layout with the panel open puts the small map behind the word `Map`** above the orb; a new pick
  puts it away again.
- **`small` is the canvas under 1600x900**, so a high Interface scale reaches the small layout too.
- **A short room costs painting, not text.** The panel is 336 high at most and its text block keeps
  176 from the foot (212 for a job, whose people stand taller).
- **`clear` never falls below 320x240**, and then lies under the events or the panel.
- **The detail card rises over the events** rather than stand lower than `CARD_MIN_HEIGHT` (the collapsed
  rows are then hidden). Where even that leaves less, the card takes the whole room and the panel is not drawn
  until the card closes; its foot is then not faded, and it scrolls to the form of an open verb.
- **The corner never meets the panel's words**: where it cannot stand above them, the words, verbs and ✕ end to
  its left, and `Map` is offered only where the opened map fits above them.
- **The small layout's text ends at the room's right edge less 20**, or at the panel's edge when the
  panel is narrower than the room.
- **A panel that ends short of the room fades there, and the words stop `CARD_FADE` short of that edge.**
- `cargo xtask screen-layout-guard` checks every canvas, and `UiScaler`'s size rule.

## The live layout

`Hud` holds one `ScreenLayoutController` (`screen_layout()`). A surface reads `rect(key)` and
`is_small()` and follows `layout_changed`; inputs coalesce into one pass a frame.

- **Inputs**: every reserver's true size (`set_reservation`), the events' height and whether they
  stand on glass (`set_events`), whether the bottom panel is open (`set_panel_open`), whether a stage
  screen is showing (`set_stage_showing`), the canvas and the corner's size.
- **A stage screen hides the panel** (`panel_allowed()` and `panel_allowed_changed`).
- **The corner** is the small map (`map-renderers.md`) above the turn orb, bottom right. In the small
  layout with the panel open the orb stands alone above the panel, compact, with the need line flanked by its
  arrows (`turn-orb.md`).
- **A stage screen keeps off the corner** (`stage_cut`): beside the small map while that leaves
  `HudStageVocab.BESIDE_MAP_MIN_WIDTH`, otherwise above the orb alone, the small map hidden until
  the screen goes.
- **The map takes `clear`** and what covers it (`Main.forward_screen_layout`, `map-renderers.md`).
- **The glass layer is the controller's** (`glass()`), the first child of the HUD layer.

## The look

- **A surface sets `LookStyle.theme()` on its own root**, never globally, so old screens and map
  labels keep their fonts. `HudStyle` is not read or changed.
- **A font loaded from a file has no fallbacks.** `LookStyle` adds the symbol chain with
  `SymbolFonts.add_to`; any other new font must do the same or ✕ and − draw from the OS.
- **Nothing under 18 px**: the builders clamp to `MIN_FONT_SIZE`.
- **A link's underline is drawn by the button**, `UNDERLINE_GAP` under the word's baseline; a
  disabled one has none and carries its reason as the tooltip (`set_link_enabled`). A chosen word that cannot
  be pressed keeps its mark and full ink. It is never thinner than one screen pixel (`underline_thickness`),
  or a shrunk canvas drops it.

## Pictures

**Objects and people are pictures; ideas are words.** A plant, a good, a tool, a building and a worker are
painted; `Take`, `Morale`, `Run by` are written.

- **A picture stands for one thing on every screen** (`HudObjectVocab`). A key with no file falls to a named
  stand-in there, never to an empty box. A file is `assets/objects/<key>.webp`; `object_prompts.txt` holds the
  prompt each was painted from.
- **No crew shows one figure twice.** A crew lists up to `CREW_MOST` different people (`GATHER_CREW`,
  `HUNT_CREW`, …); a larger crew is the same three and the count says how many. Figures stand at one scale: a
  crouched one has a height factor.
- **The small panel holds only what a player usually sets**: at most two spins (`Take`, `Run by`) and one go
  button. Most hands, the exact share left standing, the kit and the priority are in the big view. A job opened
  by `Send hands` (and not run by a leader) also carries the `At most` stepper, until another job is opened.
- **A press is named before it is made**: pointing at or focusing a thing rings it gold and its tag says what
  a press does.

## The panel

The panel stands whenever a hex is selected and `panel_allowed()`. The **left card** (the Tile card, in
the layout's `sheet` rect) stands only for a station, the answer to a dealing, a treaty and a warning to
leave, under the band's name. Scout, Trade and Split open in the big view.

Pressing the heading opens the **big view of what is picked** (`JobController` subject `about`); `N more`
opens it at `Here`. The panel under it stays the picked thing's own. A new pick, the heading, `✕` and Esc
close it. Every fact of the card is a column, written out there with its hover, or an `About` row. A card
line nobody mapped shows as a row: only the keys in `ABOUT_HERD_SAID` and `AboutData`'s `said` list, and a
value the columns already say, are left out.

- **Presses reuse the card's own paths.** A name goes through the roster's selection, so the map's
  click cycle stays in step. A column name opens the same sheet or popup as the card's row, hung
  above the column.
- **The model's columns are its facts; the panel draws pictures of them.** `layout: "things"` (a hex) draws
  `items` through `ThingsRow`, `layout: "job"` draws `parts` through `JobRow`; the columns are written out in the
  big view. A band, an army and a party with no `layout` still draw columns.
- **Picking a herd opens its job** (`JobController.adopt_herd`; nothing is sent) wherever
  `herd_compose_available` says it can be hunted or herded. Any other herd is its picture, its head and a dim
  button with the reason. The herd's job is the pick itself, so Esc lets both go and the ground's name goes back.
- **A hunt by need** has no stepper (the server holds its count at 0) and says `out` or `hunts when needed`.
  Builders with nobody hunting read `building`.
- **A deadly climate is the first word of the heading line**, in the danger colour, over land, bands and parties.
- **The heading line's quiet words are one comma-joined lower-case list, no word twice.** A people's, a
  site's and a leader's name keep their capitals. Every danger word keeps its room. What gives way for it, in order:
  the other names, `N more` (the card lists everything), then the climate's reading, which goes to hover.
  A landmark hex is headed by the wonder's name, with the terrain first among the words.
- **Red is for real danger only**: food under the critical runway, critical morale, a place being lost, a
  deadly climate, a people at war with us, a predator on the herd.
- **A job's figure line is its hands, a comma and one thing**: the loss (`farm lost in 2 turns`, red), else a
  short kit (`1 axe short`), else the warning word, else what it is doing (`building, 3 turns`), else what it
  brings (`+6.8 food`). What that pushes out is in the hover. A pair too long for the column puts the second
  part on the line under, and the first then has no comma. One nobody works leads with what is there
  (`30 here`, `90 of 100`), a paused build reads `0 building`, and a store with hands on it says what it holds
  on the line below.
- **The loss names what is lost**, in the rung's own word (`patch` where nothing is built), so it does not
  read as the hands. A herd is never `lost`: short of keeping it sheds animals, reads `drifting` in main ink,
  and the turns until they start are in the hover.
- **The column has 128 px under the heading line**, and its rows fill it (`COLUMN_TOP`, `EXTRA_ROW`): a taller row
  puts a chosen word's gold line off the foot of the screen. With the second part on its own line the note loses its
  stepper-height box; with a stepper under it too, that line gives up the spare height round its letters
  (`UNDER_TUCK_TOP`/`UNDER_TUCK_FOOT`), so the figures stay level with their neighbours.
- **Warning words are main ink, never a glyph** (`HudSelectionVocab.WARN_WORD_*`): `slipping` (a plant rung
  going back with nothing yet to lose, or short of a good), `drifting` (the same of a herd), `taking too much`
  (a take past the regrowth, said over `too many`), `too many`, `out of reach`, `food spoiling`. The card's
  matching rows say the same words.
- **Everything that can be built is one `Build` picture**, which opens the Build panel.
- **A worked herd `Gives` its real rate**; one nobody works `Could give`.
- **Rates have one decimal, stocks are whole with thousands separated**, and a stepper at 0 reads `no limit`.
- **The words and figures take the mouse.** They are children of the panel's `STOP` blocker, so a click, wheel or
  right press on them never reaches the map; the painting above lets it through. No panel button takes focus.
- **The panel reads its facts once a snapshot** (`request_refresh`), also while a stage screen hides it, and reads
  again when `panel_allowed_changed` fires.
- **The stepper sets the row's Max** through `BandPanelController.set_source_max`, and shows only
  where one band of the player's works the job and no chief runs it.
- **A stock that is thriving says so under its number** where the column has a free line, else on the
  hover; a herd under predators or in a starving pen, whose verb reads `Send herders`, says it nowhere.
- **A rival's strength has a bar only beside our own figure.**
- **A column has one line under the figure.** A stepper takes the place of the bar and the note,
  and the note moves to the hover.
- **A name or side that does not fit** has a short form (`name_short`, `side_short`); the whole one
  is on hover.
- **Columns are ordered** danger, warning, worked, open to work, plain facts, `Build` last. Columns that do not
  fit are on pages (`‹ 1 of 2 ›` on the names' row); the page holds across snapshots and a new hex resets it. A
  subject with no columns leaves only the heading strip.
- **The model is rebuilt on a snapshot and the view patches nodes in place**, so a hover survives.
- **A compose sheet with the detail card hidden** anchors on the band panel's card
  (`DrawerComposeController`).
- `left_column_width()` is 0: the left column holds only the floating detail card, so neither the
  events nor the band panel make room for it.

## Built, then improved

- **What costs upkeep is built.** The hex's wild things only gather, hunt, cut and dig. The first rung that
  has to be kept (a tended patch, a tamed herd, a felling, a quarry, a road, a store, a monument, or a farm on
  ground nobody can gather on) is ordered from the Build panel.
- **Once it stands it is a thing on the hex**, and its own page's `Improve` takes it further. Something being
  raised shows its new name and how far along it is.
- **`Build up to` and `Improve` step through stops** (`RungStops`): the rungs above what stands that an order
  can name. What an order holds is unchanged; only the door moved.
- **A build on a source nobody works sends the job's Start line, then the build line.** A farm sends its crop's
  assign line alone. `Build` stays dim until a crop, or `Sim picks`, is chosen.
- **The Build panel has two sides**, what stands and what could be built, pictures on the left, the picked one on
  the right, the go button at the foot.

## Nothing moves on a press

- **A row and a panel keep their sizes for as long as the same thing is picked** (`HeldSlots`): a press changes
  words, figures and pictures.
- **Every count uses `StepControl`**: Shift steps 10, a hold repeats and speeds up, and the command goes once,
  when the hold ends. Its tables (`STEPS`, `PACES`) are where a new modifier goes.
- **Whoever is sent stands by the button that sends them** (`FromPart`), on every panel and page.

## Our own band

`layout: "crew"`: the band's people by what they do, in place of columns (`BandGroupsModel`, `BandRow`).

- **One group per kind of work the band has hands on**, in `WorkOverlayModel.build_kinds`' order: a picture,
  the count and one word. Roads and food say what is short of them, a kind at full count does not.
- **The idle stand on every page and last in the row**, and are not drawn when nobody is idle. The row shrinks
  its figures to the smallest size before it pages.
- **Food and morale stand at the right**: turns of food (with how fast it changes on hover), and morale with its
  direction. Food falling is red.
- **Looking at a group lights its places on the map, and a press pins them** (`overlay-channels.md`). A group whose
  hands are all on one job opens that job.
- **The band's verbs are the heading line's** (`Move`, `Scout`, `Trade`, `Split`), from `HudComposeVocab.BAND_VERBS`.

## The party forms

Scout, Trade and Split open in the big view (`BandFormController`). The controller asks the form's model for its
blocks and the view draws them; `BandPanelController` keeps the state and composes the commands.

- **`form_state()` is a reader.** What a snapshot takes away (hands, pack room) is settled in one step that runs
  on every snapshot while a verb is pending, with the form drawn or stepped aside for a map pick.
- **A map pick puts the form away and brings it back**, as it was. Its stage screen stays suspended through the
  pick. Choosing who to trade with rings the known bands and the banner says so. Nobody left to send ends the pick.
- **A dim go button says one reason in words beside it**, the first to mend; its hover lists them all.
- **A typed amount is committed before whatever takes the press**, so the first click on another control acts.
- **Amounts read with one decimal, none when whole** (`BandFormGoods.amount_text`). Display only.
- **Each goods list has its own pager.** Page Up and Page Down turn the list holding the focus, else the first
  (`KeyboardArbiter`, `CLASS_PAGE`).
- **Two lists that do not fit side by side are two pages** at the small size, with the same words and smaller pictures.

## One job

A wood or stone working, a herd, a plant patch and a whole order open in this panel as a **job**.

- **The job's edits live in `ComposeState`.** On a working the band already cuts each change sends at once; on
  one it does not, nothing is sent before `Start`. Closing the job drops what was composed.
- **An open job follows the band's row** (`ComposeState.follow_row`): it seeds from the effective row, pending
  included, and adopts each setting the row has since changed; a rolled-back send takes the whole row. A
  priority rides no pending row, so a pressed one holds only until a snapshot replaces the band. A press
  redraws the job before it is composed (`JobController._pressed_facts`), and nothing is adopted while a dial
  is held.
- **The heading line** is the material, `‹ ›` over the hex's workings, the band, then the verbs. The big view's
  adds the ground as the way back and who sends the hands.
- **The row** is the people, what they bring (the main good; the rest on hover), `Take`, `Improve` on a built
  thing, `Run by`, `From` and the go button. Where it is too narrow the pictures shrink first, then parts leave in
  `JobParts.DROP_ORDER`. There is one go button; `Stop` stays a word in the heading.
- **`Run by` is the claim and release commands as a spin.** On a job not yet started it is held in
  `ComposeState.run_by_leader`, and `Start` then sends the leader's claim.
- **`Run by` and an order's Priority show the press at once** (`HeldPress`): the server takes about a third of
  a second to restaff a town. The choice stands until a snapshot agrees with it or every press has had its
  snapshot, so two quick presses do not flash and a refused one goes back. The crew and yield wait for the
  answer, since only the server knows them.
- **`Take` steps the three presets** in the order of what they leave. A share set by hand reads `leaves N%`.
- **The big view's first page is what the player sets** (`JobBigFront`): the crew and its most hands, what it
  brings and what it settles to, the kit, the priority and who runs it; beside them `Take`, the share left standing and the
  chart. **The later pages are what there is to know**: the improvements, the plants, the coming turns, the
  herd's facts, the notes. A figure is said once in the whole view.
- **An order, a store and a road have that first page too** (`JobPlaceFront`): an order's people, good, Priority,
  `Keep in store` and `Run by`, with its places and what eats it on the next; a store's picture, fill and
  keepers; a new store's picture, cost and `Who`, whose `Build` is the foot's button alone when there is one
  rung. A job with no yield curve (`known` false, so every pen in a live game) has the herd's stock and feed
  where the chart would be.
- **The foot is the same on every page**: the pager, one reason or warning, the go button. A dim button always
  has its reason there. Notes that do not reach the foot stand at the end of the later pages.
- **A page not turned to cannot be seen or pressed**, also while it is being measured: `BigView._layout`
  itself makes it transparent, so no frame between a snapshot and the next cut shows two pages. No page
  ends on a heading.
- **The view is as tall as its tallest page, on every page**, and stands on the bottom edge. A section that
  draws nothing is left out of the model (a ground with no painting), since a section's height is counted.
- **A section goes in its own column, else the other one, else the next page** (`BigPages.deal`).
- **Nothing scrolls.** What does not fit is on a page (`‹ 1 of 2 ›`).
- **The big view** is `ScreenLayout`'s `BIG` rect, as wide as what it holds (`ScreenLayout.big_fit`): its
  columns, then the fade, inside the room less the corner (the whole room on
  a small screen). Columns narrow before anything enters the fade. The panel, card, events and build label are
  not drawn under it.
- **A job's hex is left in sight**: opening one, stepping to the next and going back to the ground each emit
  `HudLayer.selection_in_sight_requested`, which `Main` gives `MapView.keep_selection_in_sight`.
- **Distance is hexes in a straight line** (`JobModel`), in The party and in Who alike.
- **Kit bars count this job's hands** (`KitRoster.item_coverage`): the scarcest item is the kit's `N of M
  equipped`. The stepper drops ` kit` from the name; the big view keeps it.
- **A job says `a turn` and `about`** (`JobModel.plain`), never `/turn` or `≈`.
- **A job's notes are its own sentences** (`JobNotes`, over the whole model): no glyph, no `Fix:`, no `row`,
  no `worker`. Advice is kept only where that setting is live in this job. A work string a job can show
  gets a rule there; a harness check that asserts a note's absence spells the job's words, not the tab's.
- **Nothing the panel says is missing from its big view.** Store, road, order and pen feed columns are
  written out there (`JobModel.written_columns`); `ui_preview` checks the figures on every job frame.
- **A far site says `N hexes away` in every job's heading** (`JobModel.far_quiet`), with the first load's
  turns, or that none gets home, where nothing reaches home yet. A column too narrow uses `short`.
- **A rung goes by its published name** (`JobModel.rung_name`) in the panel, the job and the big view. The
  `Once` line's figure is the crew on the job (`with these hands`), not the finished rung's lasting yield.
- **A new farm asks Crop first**: the first column, with what the pick gives over it, and the first
  section of the big view, which draws no wild stand.
- **Past the band's reach the take is what reaches home**: `none reaches home` at zero, `under 0.1 <material>`
  where it prints as zero, and nothing while the answer is awaited.
  The next turns' sum counts what is cut at the working, and says `cut there`.
- **Esc** steps back one thing: big view, job, hex.
- **A map pick closes the big view**, which covers the map; the job stays.

### A herd's job

- **Subject `herd:<id>`**, held by the herd's own selection: it follows the herd from hex to hex and closes
  when another thing is picked or the herd is gone. `‹ ›` steps the hex's herds, then its workings.
- **It reads and sends through the coordinator**: `JobReadsHunt.herd_facts` and `herd_*` share
  `_hunt_reading`, so a command line is the sheet's own. `JobModelHunt` holds the words.
- **Columns** (the big view's): Hands or Herders, Take, Kit, Priority (none on a follow hunt), Feed (a pen),
  Improve. `Move camp` is a switch in the heading, gold under it when on.
- **Turn bars stand only on a worked row's arrival schedule**; a new hunt states its take in words.
- **A worked herd states its row's published rates**, the list's. The forecast is for a new hunt and a
  floor drag. A good that brings nothing is not listed.
- **The notes drop what a herd's job cannot mean**: no limit sentence on a managed herd, no `is lost`
  countdown (no animal rung's meter decays), and losing animals is one line.
- **The hunt sheet is gone**: the job is the one place a herd is composed.

### A patch's job

- **Subject `patch:<x>,<y>`.** Every player door to gathering opens it; `‹ ›` steps the hex's plants, then
  herds, then workings. The gather sheet is gone.
- **`_forage_reading` is what the job reads**, so `patch_facts` and the `patch_*` presses send the gather's
  command lines. `JobModelGather` holds the words.
- **Columns** (the big view's): Hands, Take, Kit, Priority, Crop (a crop rung declared, building or committed, or
  ground off the gathering sites), Improve. The plants carried home are quiet words in the heading and
  `Carry home` in the big view.
- **A plant's share of the take** is its share of the basket times its per-biomass rate, so the lines sum to
  the Hands figure.
- **Off the gathering sites** the job is `New farm` and `Start` needs a crop.
- **A stop that asks for a crop** opens the big view's crop list and sends nothing. The press that orders the build
  sends the crop, then the declaration.

### A whole kind of work

- **Subject `kind:<band>:<kind>`** (food, fodder, stone, wood): a leader's order, opened from the list
  and from a Stores row below its goal. A band with no leader has no orders, so no job.
- **Opening keeps what is picked**; with nothing picked the band's camp is picked. No `‹ ›`. It closes when
  another thing is picked, or the band or the order is gone.
- **Columns:** Hands, Keep in store, Priority, Places. `JobModelKind` holds the words; `JobReads.kind_facts`
  gathers.
- **Keep in store is the Stores goal**: the same `send_goal`, good, step and floor. A pressed figure is held
  until a snapshot replaces the row. With no Stores row there is no `− +`.
- **Places**: most hands first, then nearest; past `PLACES_SHOWN` rows the ones with no hands and nothing coming
  in fold behind a link. A hunt by need has no hands and still brings food, so it never folds.
- **A place is a link** that picks its hex and opens that place's own job; `the elders send them` there comes
  back.
- **A wire row names its herd `fauna_id`** (`BandOrdersSheets.herd_of`).

### A store's job

- **Subject `tile:<x>,<y>:<branch>`** (storehouse, granary, drying rack, monument), one job for a hex with
  nothing yet and for what stands, is being built or is falling in. Every door opens it
  (`open_tile_job`, or `open_tribe_tile_job` with the tribe pinned) and picks the hex.
- **Standing:** heading is the store's name; quiet words give the ground, who keeps it, the state and who may
  use it. Verbs: `Fetch` (the open band lists the store and it holds something), then `Stop` while someone
  looks after it, else `Send workers` (one of ours owns it) or `Take over` (nobody does). Columns: Holds (a
  store only), Hands, Improve, and Who only with a keeper to pick.
- **Nothing there yet:** `New storehouse`, verb `Build` (dim with its reason on hover), columns Needs and
  Kept by. The ladder's `Build` on bare ground is the same press. A band sends `assign_labor <f> <b> tile
  <branch> <x> <y> 0` then `build <verb> <f> <x> <y>`; a tribe sends `tribe_work <f> <b> <branch> <x> <y>
  <first rung>`, the rung named because a work with no rung only places the branch's root. The job shows
  building until a snapshot replaces it.
- **Stop:** a tribe's store sends `tribe_work <f> <b> stop <branch> <x> <y>`, a band's own `stop_labor`. The
  hover says what is lost (`HudStoresVocab.stop_tip`; `turns_if_unkept` is the number, `-1` for none).
  `Send workers` and `Take over` go to the owner, or to the picked band or tribe where there is none. A band's
  own store is kept by `store_owner_band`.
- **Goods** (big view): one row per good, `N held`, a goal stepper: `Any` is unset, `None` is 0. `-` from Any
  sets None, `+` sets held plus one step. `store_goal <f> <x> <y> <branch> <good> <n|clear>`. Steppers need a
  tribe with a leader; without one the goals read as text. A tribe's goods store lists every good it can take;
  a band's own and a food store list what they hold. The order is fixed when the job opens (held most first,
  then goals with none held, then by name) and a press never moves a row or the page.
- **Only the bands' share counts as theirs:** every reader uses `held_part` (`amount - sheltered`); the Holds
  figure counts the whole `stored_weight`. A sheltered line lists the bands' own goods on hover. A bench tool
  lying in the store is a row with no stepper.
- **Another people's store** publishes nothing and is not read as standing.
- **Who:** a tribe replaces its members, with the fold to list them; the picked member stays listed.

### A road's job

- **Subject `road:<x>,<y>:<index>`**, one per road on the hex. The `Road` row and the panel's road column
  both open it (`open_road_job`).
- **Heading:** the road's name, or `New road` where nothing is built above a path. Quiet words give the
  ground, who keeps it and `being built` or `washing out`. Verb `Stop keeping it` where one of our bands
  keeps it (`abandon <f> road <x> <y>`).
- **Columns:** Improve (next rung, work and turns, `Build` or the gate's reason), Hands (builders, or the
  hands its keeping wants), `Kept by` / `Who`, and Condition only while it is short of keeping.
- **Big view:** the whole route ladder (`RungLadder.route_track`), notes on what the road gives and costs,
  the painting, and `Who` with the same default picks and fold as the store's.
- **Build:** a band sends `build grade|pave <f> <b> <x> <y>`, a tribe `tribe_work <f> <b> route <x> <y>
  <rung>`. A rung already building sends nothing. The press stays on the job, which shows the building.

## The glass

- **It goes first in the HUD layer.** A pane reads the screen as drawn so far, so anything under it
  in draw order is blurred and anything above it is not. Popups and tooltips are windows of their
  own and are not read.
- **The blur is mipmap plus two rings of taps**, sized in canvas px through `fwidth`, so it holds at
  every stretch. It draws the same under Forward+ and `gl_compatibility`.
- **A screen-reading shader costs a screen copy even when its branch is off**, so blur off
  (`GlassLayer.blur_enabled`) is a second shader; the fade is shared in `glass_fade.gdshaderinc`.
- **The fade is a uniform (`pane_alpha`)**: a shader that assigns `COLOR` drops `modulate`.
- **No pane takes the mouse.** The surface over it takes clicks where it is solid.

## The paintings

One row per terrain id and per fauna species. `focus_y` is the fraction of the picture's height that stands
in the middle of the panel's strip (`FOCUS`, `FOCUS_DEFAULT` for a file not listed); an animal's stands it
whole in the strip.

- **A ground's file is its `terrain_config.json` `name`**, except the older short names the `TERRAIN` rows
  spell out.
- **A species' file is its `FoodIcons.species_key_for` key**, spaces as underscores.
- **A subject with no painting of its own stands on the ground's** (an unknown species, a party, an army
  without one): `LandPanelController` falls back to `land_painting` for the hex. Unexplored ground has none.
- **People appear only for work done on the hex.** `hills`, `emmer_field`, `land0` and `land1` show workers
  and are reached only through `for_land`'s `jobs`.
- **`pen.webp` shows aurochs**, so only an aurochs pen wears it; sheep, goats and ibex wear `sheep_pen`, and
  any other penned species its wild picture.
- **A band wears its settlement stage** (`camp`, `village`, `city` for a town or city; `camp` when unknown).
- **A food store wears `granary`** where nothing else is worked on the hex.
- **A bright ground (snow, salt, steam) is drawn darker** (`SHADES`), not a second file.
