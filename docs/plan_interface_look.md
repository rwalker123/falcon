# The land leads — one look for the interface, starting with work

Issues **#1205** (Work tab and Tile panel), **#1226** (the look), **#1220** (layout by screen size).
Settled with Ray in pictures, 2026-12-28 to 2026-12-30. Client only: no schema, no sim, no commands.

**The prototype is the reference.** Playable: https://claude.ai/artifact/BTVUAFAENi9zQTLvNf8JE5
(pages "One job", "Turn and map" and "Many wards"). Pictures, paintings and source are kept in
`docs/prototypes/interface_look/`. Where this page and a picture disagree, the picture wins, except
for the points in "Changed since the pictures".

**This changes how the game looks and is worked, never what it does.** Every rule, limit and command stays as
it is today. A picture that shows something the game cannot do is wrong, and the game wins.

## 1. The idea

- **The map is the screen.** Panels are see-through and lie on it. Nothing solid, nothing boxed.
- **The worst thing is the biggest thing.** One heading leads the screen, and it is whatever is in
  most trouble.
- **The land shows itself.** A selected hex is a painting of that ground with its work named on it.
- **More detail is a zoom.** A list row opens the bottom panel. The bottom panel's heading opens a
  big view about that one thing. One ✕ closes everything.

## 2. The look

| Part | Rule |
|---|---|
| **Panel** | Warm brown `rgb(46,33,22)` at 83%, the map blurred behind it (9 px), long faded edges. No solid black, no border, no corner radius, no panel inside a panel |
| **Type** | Alegreya for headings, Alegreya Sans for everything else, lining figures. Nothing under 18 px |
| **Ink** | Main `#f3e8d2`, quiet `#d2c3a6`, switched off `#b5a488` |
| **Red** `#ffa587` | Real danger, at the game's own lines (food under 5 turns, morale under 25%) |
| **Gold** `#e9c46a` | Chosen, or lit on the map |
| **Pressable** | A word with one thin underline. No buttons drawn as boxes |
| **Selected** | A light wash across the row, `#f3e8d2` at 14% |
| **One of many** | `‹ 3 of 12 ›`. The middle opens the big view |
| **Bars** | Square ends. Red for the short part, straw for the rest |
| **Pictures** | Real painted art bled off the edge, faded into the panel. **Objects and people are pictures, ideas are words** (Ray, playtest of step 3): a stand of wheat, a herd, a store or a crew is painted with one number beside it; morale, a choice or a warning is a word |
| **Shape and colour** | Danger never rides on colour alone: a broken outline on the map, a diamond on the small map |

### Never use (Ray's list)

Rounded cards. Pills and badges. Boxes inside boxes. Grey-blue panels. Tabs with number badges. An icon
beside every label. Amber for more than one meaning. Text under 18 px. A sentence where a number or a
bar would do. Anything that explains why it is empty. Overly wordy explanations on screen where maybe an Icon
or Tooltip would be better.

## 3. The screen

Sizes at 1920×1080.

| Place | What | Size |
|---|---|---|
| Left | The list: page names on top, one row per kind of work | 620 wide, text in the first 468 |
| Bottom, beside the list | The bottom panel: a hex, a kind of work, a job, or what needs you | 1300 × 336 |
| Top, beside the list | This turn's events, two lines | text about 380 wide |
| Bottom right | Small map over the turn orb | orb 136 |
| Top right | Kept free for the storyteller | |
| Left, over the list | Big views | 1430 × full height |

**Ultrawide:** panels keep their size and the extra width is all map. The bottom panel stays beside the
list, and the arrows for "what needs you" move into it.

**Small screens (Steam Deck):** the same parts, one at a time. Big views take the whole screen, the
small map becomes the word "Map", events drop to one line.

### The size rule

At 1280×800 the game draws its 1920×1080 layout at two-thirds, which is why text is unreadable there.

- **Draw at full size on any screen smaller than 1920×1080,** down to a floor of 1280×800. A smaller
  window shrinks from that floor. A bigger screen scales up as it does now.
- **Fewer things, not smaller things.** Under 1600×900 of room the small-screen layout is used.
- **The Interface scale slider multiplies the result,** so 150% on a 1920×1080 screen gets the
  small-screen layout too.
- `MapView` undoes the interface scale to hold the map still, so both must read the same number.

## 4. Where every control goes

Taken from an inventory of the client at `5aabbe7d5`. **An old panel is removed only when every row
that belongs to it here is working in the new one.**

### The list (was the Work tab)

| Today | New home |
|---|---|
| Panel docked to any edge, fold, dock chooser | Fixed on the left |
| Band, ward, tribe, city, faction pages and their tabs | The page names on top; the breadcrumb is the line above the name |
| ◀ ▶ subject, rename | `‹ Rushford ›`; the middle opens All wards (or all bands), where renaming lives |
| A row per source | A row per kind of work: picture, places, hands, yield or the one warning |
| Orders group, "Yours" | "The elders' orders" and the rows above it |
| "Also coming in" | The line of small stores (Hide, Bone, Fibre) |
| Buildings in Groundwork | Their own rows at the end: Granary, Drying rack, Monument. A row with one place opens that place |
| Roadwork, road crew, Even / Best first | A Roads row; the choice is in its bottom panel |
| Low output, idle hands | "1,519 hands free" at the top; low output leads the page when it is the worst thing |
| Sort, Unassign all work | All wards |
| The work bar at the bottom of the map (#1143) | The band's bottom panel: its people painted at their work, a count under each group. Pointing at a group lights its places |
| Faction page: Needs you, Building now | "Needs you" (section 5); a Building row |
| Production, Knowledge buttons | Two words at the foot of the list, on every page. A long list scrolls behind them |

### The bottom panel (was the Tile panel)

| Today | New home |
|---|---|
| Header, sight, habitability, climate, tags, site chips | The heading and the quiet words after it. Deadly cold or heat is red |
| Subject list | One line of names when a hex holds more than one thing; clicking the hex again steps through |
| Land: deposits, forage, crop, grazing, stores, roads | One column per job on this ground; `‹ 1 of 2 ›` when they do not all fit |
| Improvement states and warnings | The third line of that column |
| Own band: Move, Scout, Trade, Split | Words at the end of the heading line. Its people by kind of work, food and morale; the rest in its big view |
| Party: Move, Recall | The same |
| Herd, pen, predator | Its painting; how many, what it could give, how often it fights back, what it could become. "Hunt" ends the heading line |
| Rival band, people chip | Its name; the people's name opens Shared sites |
| Rival army: Attack, Send recon, strength | Strength as a range against our own, soldiers, state, how sure we are. An army only heard of says "Unknown" and offers Send recon alone |
| Battle this turn | A name in the line of names; opens its results |
| Unseen and remembered ground | Unseen: heading only. Remembered: last known facts, with the word "remembered" |
| The hover card on the map | Stays, in the new look |

**What you can do always stands at the end of the heading line, just before the ✕**, for a job, a band, a
herd, an army and a store alike. A verb that cannot be used now is dim with no underline, and pointing at
it says why.

**A list that can grow is a stepper, `‹ name ›`,** and pressing the name opens the whole list. Only a choice that
will always be two or three words (Priority, Leave standing) is written out.

### One job (was the compose sheets)

Pressing a job, on a hex or from a kind of work, fills the bottom panel with that one job. The pictures are
`Job…`, `New…` and `Store…` in `docs/prototypes/interface_look/boards/`.

| Setting today | New home |
|---|---|
| Max workers | **Hands**: how many work and what they bring, then `at most − 12 +` |
| Leave standing | **Leave standing**: the setting large, "69% now" beside it, a bar with a gold mark at the setting, then Everything · Best · Learning. Stone does not grow back, so it shows **Left** instead |
| Kit | **Kit**: how many are equipped, then `‹ Spears ›`. Only kits that work on this herd or place are offered, so aurochs never show traps. The name opens the big view, which lists them all with what is short, however many there come to be |
| Priority | **Priority**: Low · Normal · High |
| Ladder chip, "Take it to…", builders, extend the pen | **Improve**: the next step, its turns and hands, and "Build". A finished farm shows its **Crop** there |
| Chief's strip | "The elders send them". The columns then show facts only, and "Crew it yourself" brings the controls. "Let the elders" gives it back |
| Move camp with the herd | "Move camp with them", at the end of the heading line |
| Stop working here | "Stop", at the end of the heading line |
| Show on map | Goes: the place is already lit |
| Floor chart, forecast, full ladder, crops, kit list, party on the road | The job's big view, from its heading. Pressing the chart, or − +, sets any 5% step |

A setting applies as it is changed. A new job starts with the word "Start", since nothing is sent
before that.

**Where the rest of today's sheets goes.** Nothing below is a new rule or command.

| Today | New home |
|---|---|
| The things on one hex | `‹ Wild tubers ›` steps through them. The ground's name is the first quiet word and goes back to the hex |
| Which band does the job | Its name in the quiet words, a link where another band could do it. It opens the big view at **Who**, a list with each band's free hands and distance |
| The link to a leader's whole kind of work | "the elders send them" in the quiet words |
| Giving one place, or all of them, to the leader | "Let the elders" on a job gives that place; on a kind of work it gives them all |
| Which plants to carry home | **Carry home** in the big view, one line a plant. In the panel "only flax" stands in the quiet words when some are left behind |
| Leave the kill | Two words in the big view under **The party**: Carry it home · Leave it. The panel says "leaving the kill" |
| Cancel a build | "Cancel" in **Improve**, in place of "Build" |
| Sowing ground past the band's reach | The same panel headed "New farm": Hands, Crop, Kit, Priority, and "Start", dim until a crop is picked |
| Who would leave which work | The line under Hands: "2 from Harvest". With nobody to come it says so and names the priority that would bring them |
| Cannot hurt the herd, short of weapons | The Kit column in red; the whole sentence in the big view and on hover |
| Moving camp with the herd | A word that turns on and off, and sends at once for a herd already hunted. The columns then say when hunters are sent |
| Runway of stone, loads on the way, rot, what is learned, hands lent to a bench | Lines under the big view's **Next turns** |
| Roads | A job like the others: Improve, Hands, Kept by, and "Stop keeping it" ending the heading line |
| The first build of a store, rack or monument | Needs, Hands, Kept by, and "Build". When it cannot be built, the reason is the hover and the line under Needs |
| Done, Applied | Go: a setting applies as it is changed |

- **✕ and Esc step back one thing at a time** from the big view: big view, job, hex. ✕ in the panel lets the hex go.
- **Forms (Scout, Trade, Split and the answers to other peoples) stand in the card on the left**, which holds
  nothing else now. They need the map in sight to pick a place, and are too tall for the bottom panel.
- **A store's hands and priority are shown only as far as the game has them today.** The picture shows controls
  no command stands behind.

- **A whole kind of work** (all the wood, stone, food or fodder a leader looks after) is what the order sheet
  was. Its row in the list opens it: hands and when the store is full, how much to keep, priority, a stepper
  through its places, and "Crew it all yourself". Its big view lists every place with its hands and yield, and
  for fodder what eats it. Pictures: `Kind…`.
- **A store:** what it holds, its hands, priority, "Fetch" and "Stop". "Take over" and "Send workers" show when
  nobody looks after it, as today. A tribe's storehouse opens its goods, each with its goal, in the same list
  as Stores.
- **"Stores" is the Stores tab made large:** every good with a bar, a mark at the goal, the change each turn and
  − + for the goal, what is short first. A good's name opens Supply, "Send" ends the heading line, and the tab's
  other marks stay: goods lying in the open, "Build" a storehouse, hands that need the good, what is on its way.
- **The figure for each step of the ladder counts the tools for that step,** so 9 hands at "0.6 a hand"
  match the "+5.4 wood" beside them.
- **Ward Focus** is a line under the ward's name, and a column in All wards.
- **Fetch and Send** keep their contents in the big view.

## 5. What needs you, and the turn

- **The orb** is a ring of hearth stones with the turn number and one word, which is what a press does:
  Answer, Look, Fight, Outfit, End turn. Waiting while other seats play.
- **Order:** what must be answered, then danger, then what the leaders propose.
- **A new danger stops the first press once.** The second ends the turn. The same trouble does not stop
  the next turn.
- **Half a second's pause after the word changes,** so a double press cannot end the turn.
- **Outfit** guards the opening kit: ending turn 1 closes that window.
- **"Needs you"** groups like with like: "Sow a farm, 5 wards, Approve 5".
- **Approve all skips a place promised to another people** and leaves it listed. `PromiseGate` asks one
  question at a time and drops the one before it.
- **Answered questions stay listed** with "You chose…" and can be changed until the turn ends.
- **News is not a need.** Hand-offs and lessons learned go to the events.
- **"1 of 6" holds its place** while the list changes, so each group needs a steady identity. The
  "+N more" caps on some rows go, or the counts are wrong.

## 6. The small map and the map view

- **Only the land you know,** no frame. Pressing or dragging moves the view.
- **"Map" and − + sit on its top edge,** half overlapping it over a soft fade, with the map moved down.
  When a map view is on, its colour key takes the place of the word "Map", with its name and ✕ just above.
- **Shapes:** round for your wards, a diamond for one in danger, a square for another people.
- **The map view zooms out to all known land.** The camera cannot do this today: its furthest zoom fills
  the screen instead of fitting the world. The world also wraps, so known land is cut at its widest gap.
- **The list comes from the overlay registry,** so a new overlay appears by itself. The developer ones
  stay in the Inspector.
- **Five clear steps** in each colour scale. Each overlay has its own colours, and worker counts step
  aside while one is on.
- **The thumbnails are fixed art.** Several overlays are only built when chosen.

## 7. How it is built

- **One layout owner.** It takes the canvas size and gives the list, bottom, events, corner, big-view
  and clear rectangles. Every new surface reads it. The band-dock rules in `Main.gd` are not extended.
- **The map runs under the panels.** Today a left dock cuts the map off at its edge, so there is nothing
  there to blur. Centring, zoom, fit, the pan limits and the small map's frame all use the clear
  rectangle, and the map can be pushed far enough to bring any edge hex out from under a panel.
- **One glass layer** just above the map draws every panel's backing in one pass with a blur, a tint and
  a fade. Pop-up windows cannot blur the map and get plain brown. If the blur costs too much on a weak
  machine it is switched off; at 83% little is lost.
- **A faded edge must not swallow map clicks.** Only the solid part takes the mouse.
- **A new style module beside `HudStyle`,** not a fifth palette: `HudStyle` is used about 2,500 times and
  a palette flips every screen at once. A screen moves over whole. When the last one has moved,
  `HudStyle` goes.
- **Fonts are set on each new surface,** not globally: a global change moves every old screen and every
  map label at the same time.
- **Every step is looked at** at 1920×1080, 1280×800 and 3840×1050 over a real map, with 12 wards. The
  preview harnesses draw a flat backdrop, where the blur does not show.

## 8. The steps

All of it goes in one PR (#1242), step by step. Ray can play each step before the next starts. Until the last,
the game shows both looks.

1. (#1233) **Pictures for what the prototype does not show:** one job and its big view, an own band, a herd and
   a rival army in the bottom panel, a store, and the foot of the list. Agreed before step 2.
2. (#1234) **The look and the Tile panel:** the layout owner, the glass, the type and the size rule, first seen
   on the bottom panel. Events go to the top; the small map and orb go bottom right as they are.
3. (#1235) **One job:** the settings in the bottom panel and the job's big view. The compose sheets go.
4. (#1236) **The list:** on the left over the map, for every page. The docking choice and the work bar go.
   The other tabs sit in the new frame with their old insides.
5. (#1237) **All wards and All events.**
6. (#1238) **The turn orb and "Needs you".**
7. (#1239) **The small map and the map view.**
8. **Steam Deck finish** (#1220): what the size rule and the steps above left.

After these, under #1226: Knowledge, Production, Peoples (#1163), Military and the menus.

Two ideas from the turn orb round come after the main build: letting leaders always do a kind of work
(#1240, a new rule), and map views for Peoples and Wards (#1241).

## 9. Changed since the pictures

- `Many`, `Wards`, `Ward`, `Log` and the Tile panel boards still show "Map" and − + under the small map. They go
  on top of it, as in `Turn` and `Job`.
- The list is fixed on the left, so the panel no longer docks to other edges.
- The four colour themes (`ember`, `loam`, `kiln`, `console`) go with `HudStyle`, since the new look
  fixes what each colour means. #569 needs a new subject then.
- **A resource nobody works leads with the amount** ("60 here"), not with "0" hands. A worked one leads with its
  hands and what they bring ("11 hands, +6.8 food").
- **Stores that are not built share one last column, "Build"**, with a word for each kind of store.
- **No details card** (Ray, playtest of step 2):
  - No "2 more" columns. Every column that fits is shown; when they do not all fit, `‹ 1 of 2 ›` turns the
    row to the rest, in the same place.
  - Pressing a column fills the panel with that one thing, and `‹ Wild tubers ›` steps to the next one.
  - That thing's heading opens its big view, which holds the plant mix.
- **Pictures instead of dense text** (Ray, playtest of step 3, boards `Pic…`). These replace the `Job`, `JobNew`,
  `Herd` and `Band` boards where they differ:
  - A hex shows what is on it as painted things, one number each; pressing one opens it. The ground's facts are in
    the big view.
  - A job shows who goes, what they bring and one big button, with at most two choices, `Take` and `Run by`.
  - Max, the leave-standing share, kit and priority are in the big view, and Max and priority on the Work tab.
  - Scout, Trade and Split open in the big view, never in a card on the left.
  - A big view's first page is what the player sets: the people, what they bring, the kit, priority and the
    take chart, each figure once, with the one button at the foot. Later pages are what there is to know: the
    improvements and plants as pictures, then the rest. (Boards `PicBig`, `PicBigHunt`, `PicBigLand`,
    `PicBigHex`.)
  - **No scroll bars.** What does not fit is pages, `‹ 1 of 2 ›`, so arrows or a controller can turn them.
  - Never two buttons that answer the same question, and never the same figure drawn twice in one crew.
- **What needs upkeep is a build; what is built is improved** (Ray, second playtest of step 3, boards `PicHexBuilt`,
  `PicStanding`, `PicBuild`). No exceptions, herds included.
  - Gathering, hunting, cutting and digging need no upkeep: they are jobs on the wild thing. A tended patch, a tamed
    herd, a felling, a quarry, a road, a store and a monument are built, from the hex's one `Build`.
  - Once built, it is a thing on the hex. Pressing it opens its page, and `Improve` there takes it further.
  - Both are spinners over how far to go, so more steps can be added later without more buttons.
  - Three or more buildings on a hex stand as one thing, `3 buildings`, which opens the panel with `Standing` and `Build`.
- **A press changes words, figures and pictures, never a place or a size.** Each opening measures once.
- **Who goes stands beside the button that sends them**, `From ‹ Rushford ›`, closest band first.
- **Every − and + is one control:** Shift steps by 10, and holding it down repeats and speeds up.
- **Built in #1235:** one job in the bottom panel and its big view for gathering, farms, hunting, herds,
  wood, stone, roads, stores, monuments, first builds and a whole order; the big view of what is picked.
  The compose, order and store sheets, the details card's text, chips and list, and the army cards are
  gone, and so is the left card in play.
- **Left to #1236:** the Stores big view, the Fetch and Send windows, and the Work tab's wording.
- **Events stand at the top only.** The choice of docking them at the bottom is gone, since the bottom panel
  is there.
- **A band's painting follows its stage:** a camp, a thatched village, then a town.
- **Every ground and every animal has its own painting**: 38 grounds, 20 species.
- **A hex on the map and its painting look like the same place.** Alluvial plain, tundra and peatland got new
  hexes for this: meadow green, moss and rust, heather.

## 10. Not decided

- **People, crops and buildings on each ground.** Today a worked hex has four paintings to choose from.
