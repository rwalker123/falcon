# Work trails and the hex card

The selected band's work is drawn on the land itself, and the plain hex hover tooltip becomes a
graphical card. This replaces the docked `BandSourceList` and its leader lines, which covered the map
and could not scale to tribes, cities and nations.

POC (the spec for look and behaviour): https://claude.ai/artifact/QbT6q3TXdgQbEm3VjsyFSJ.
Follow-up (not this change): #1031, the interactive card.

## 1. On the map, while a band is selected

Every mark below is for the **selected band's** worked sources only. The `⚒N` plate, the rung glyph,
the build arc and the worked ring stay exactly as they are for every **other** band. For the selected
band's own sources, the new outline replaces them, so one hex never wears both.

### 1a. The work outline (one per worked hex)

- **Shape.** A hex outline inset just inside the hex edge (about 0.84 of the radius). It starts at the
  top vertex and runs clockwise. It sits on a darker under-stroke so it reads on any terrain.
- **Jobs on one hex.** The perimeter is split between the jobs on that hex, in proportion to each
  job's **wanted crew**, with a small gap between jobs. A forage crew and a build crew on one hex, or a
  hunt and a working, are two arcs.
- **Solid and faint.** The solid part of an arc is `workers / wanted`. The rest of the arc is drawn
  faint, so a short-handed site shows a visible gap.
- **Wanted crew.** Read the sim's published figure for the row's kind, the same ceiling
  `SourceForecast.worked_row_ceiling` already resolves. Never invent a crew on the client. Where no
  ceiling is published, wanted equals workers, so the arc reads as full.
- **Builds in flight.** A build on the hex is its own arc, coloured as build, whose crew is
  `builders_staffed`. Build **progress** is a thin second outline further inside (about 0.70 of the
  radius), filled clockwise to the progress fraction that `RungGates.rung_in_progress` /
  `leg_in_progress` already give.

### 1b. The attention mark

One small round mark sits on the hex's **top vertex**. No shipped marker slot uses that spot. Only the
highest-ranked state is shown, in this order:

1. **Stalled build.** `build_is_stalled`. Red, with a `!`.
2. **Over-drawing or under-kept.** Amber, with a `!`.
3. **Overstaffed.** Amber, with a `!`.
4. **Next rung ready.** `RungGates.next_rung_ready`. Gold, with a chevron `⌃`.

Its hover is the existing attention sentence for that source. Amber and red pulse gently. Ready gets a
slow expanding halo.

### 1c. The trails and the goods on them

- **The trail.** One soft curved trail runs from each worked hex to the band's camp hex. It is a
  quadratic curve with a small, stable bend seeded from the tile. Its width grows with the crew and is
  capped. It is coloured by the hex's largest job and drawn at low alpha.
- **Far work parties.** A far party (`party_workers > 0`) uses the same trail. Its length *is* the
  caravan.
- **The goods.** Small dots travel along the trail toward camp, one colour per account: food, fodder,
  hide, fibre, bone, and each material.
- **Quiet by default.** Only the job's main account is drawn, with 1–4 dots, slow, at about 0.6
  alpha, and no by-products. The number of dots grows with the log of the rate and with the trail's
  length.
- **Full stream on focus.** When the pointer is on that hex, or a bar chip for one of its jobs is
  hovered or clicked (§2), more dots are drawn, the by-products join, the dots go to full alpha and
  move a bit faster.
- **Builds.** A build's dots run **outward** from camp, in the colour of its build material.
- **Ends.** Dots fade in and out over the last ~15% at each end of the trail.
- **Seams and fog.** A trail that crosses the wrap seam uses the connected-path idiom
  (`_unwrapped_path_points`, or the same walk). No trail is drawn to a hex the player cannot see.

### 1d. The ring on the camp token

- **What it shows.** A thin ring around the selected band's token shows its hands split by kind of
  work, starting at the top and going clockwise, with small gaps between kinds.
- **Kinds and sources.**
  - food (forage + hunt workers)
  - one kind per extract material
  - craft (`bench.workers`)
  - build (builders on `band` / `tile` / source builds)
  - roads (roadwork)
  - scouting
  - idle (`idle_workers`)
- **Warriors are not on the ring.** The army is not part of the workforce.
- **Placement.** The ring must not cover the name pill. Size it inside the token's footprint.

### 1e. Animation

- **Where it draws.** Trails, dots and the pulsing marks are drawn by a **new child `Node2D` of
  `MapView`**, with its own `_draw` and `_process`. It is not part of `MapView._draw`. It calls
  `queue_redraw` on itself only while a band is selected, the overlay is not hidden, and it has
  something to animate.
- **Why.** The map's `_draw` must not run every frame: it redraws every marker and badge.
- **Draw order.** Being drawn after its parent puts the layer above the markers. Dots are small and
  fade at both ends, so that is acceptable.
- **Static parts.** The outline arcs and the token ring are static and stay in
  `BandOverlayRenderer`, inside `MapView._draw`.
- **Profiling.** Use `TurnProfile`'s flag if the layer gets a cost line.

## 2. The work bar (bottom centre, while a band is selected)

- **Placement.** One compact bar, docked bottom-centre inside `MapView.unreserved_screen_rect()`,
  clear of the minimap cluster, the turn orb and the build stamp.
- **Left of the bar.** The band's settlement-stage icon, its name and its total hands.
- **The chips.** One chip per kind on the ring (§1d), in the ring's order, drawn only when that kind
  has hands. Each chip shows:
  - the kind's icon (existing HUD art: food, wood, stone, craft, roadbuilding, scout, workers)
  - the hands, as a number
  - a thin staffed bar of hands against wanted
  - its main income per turn in its own account. The food chip shows food; a material chip shows
    that material. Craft, roads and scouting show no rate. Build shows `N builds`.
- **Chip hover text.** The full sentence: `Food · 276 of 302 hands · +98 food, +9 fodder… a turn ·
  26 more wanted`.
- **Hovering a chip** highlights that kind: every other kind's arcs, trails and dots drop to about 12%
  alpha.
- **Clicking a chip** pins that highlight. Clicking it again clears it.
- **The eye button.** On the right of the bar. While held down, it hides the whole overlay (arcs,
  trails, dots, marks, ring) so the player can see the map under it.
- **Size.** The bar never grows with the number of sites, only with the number of kinds.
- **It derives nothing.** Every figure comes from the same row model the map draws from.

## 3. The hex card (replaces the plain tooltip, always: selected band or not)

`Hud.show_tooltip`'s single-`Label` panel is replaced by a graphical card. It uses the same trigger,
the same `tile_hovered` signal and the same over-UI suppression. It is built as a real `Control` from
a stateless row-model producer, so #1031 can add an action per row without rebuilding it. Every row
carries an empty action slot.

### The card's content

- **Header.** The terrain label, with the hex coordinates dim on the right.
- **Tags.** A row of small pills:
  - the food module label
  - the temperature, where the tile carries one
  - water or river (from `RiverEdges`)
  - `last seen` on a discovered-but-not-visible tile
  - on a worked hex, the working band's stage icon with `<band> · N hexes`
- **Rows.** Each row has an icon, a name, a right-hand figure and a thin bar, with a second dim line
  beneath:
  - **Settlement / band on the hex.** Its stage icon, its name and the stage word. No bar.
  - **Remembered bands.** The `ConnectionsRoster.remembered_hover_line` sentence as a dim line. Keep
    the existing harness assertion working against its new home.
  - **Herd.** Species, head count, and a bar for population against its carrying figure where one is
    published. The second line is `wild` or `penned`.
  - **Forage patch.** Its name, and its standing stock as a % of capacity with a bar.
  - **Wood or stone working.** The material, `stock of capacity`, a bar, and
    `grows back` / `does not grow back` (`HudDepositVocab.renews`).
  - **Work on the hex.** Every player band's jobs there: the job's verb and target as the name,
    `workers/wanted`, the staffed bar, and the attention state in its colour on the right.
    - The **rates** line (e.g. `+18 food · +2.1 fodder`) is shown **only when that band is the
      selected band**.
    - With nothing selected, or another band selected, the second line is empty and the state stays.
    - Builds show `N% built` in place of rates in both cases.
- **The old count lines go.** The old `Units: N` / `Herds: N` count lines are replaced by these rows.

### Behaviour

- **Placement.** The card sits beside the hovered hex: right of it, and flipped left near the edge. It
  is clamped clear of the work bar while that is shown.
- **Pointer.** It never takes the pointer (`MOUSE_FILTER_IGNORE`) in this change.
- **Fog.** Fog rules are unchanged: the card shows what `_apply_visibility_to_info` already leaves. A
  discovered tile shows the land rows only.
- **Data plumbing.** Herds, patch and workings for the hex reach the card through the hover payload,
  built once when the hovered hex changes, never per frame.

## 3b. Trade (the selected band's exchange, on the same overlay)

Trade is not only food: **every good moves** — food, fodder and each material at whatever rating. Every
figure, dot and sentence is per good.

- **Local exchange links.** A link from the camp to each `pooling_links` partner the map shows, in
  `HudStyle.TRADE`. Pooling names no counterparty, so direction is the selected band's OWN net per good: a
  good netted in flows toward the camp on every link, a good netted out flows away. No link has a figure of
  its own. Quiet: the largest good only (1–4 slow, dim dots). Focus (pointer on a partner's hex, or the
  chip hovered or pinned): every good at the rich-stream rule.
- **Trade parties.** A party of the band on a trade mission draws a dashed trail camp → where it is →
  its destination; its cargo accounts flow toward the destination, or home on return. Its hands are a
  **Trade** slice of the token ring; pooling uses no hands and adds no slice.
- **The Trade chip.** One chip, label `Trade`, the ledger's `⇄` and trade icon. It appears with any pooling
  link, any crossing this turn or a trade party. Figure: the largest net good, signed (`−3 stone`); with no
  hands the hands slot shows `⇄`. The hover sentence lists every good by link
  (`Local exchange: +1.2 food, −3 stone a turn · Trade route: party of 3 carrying 20 stone to Ashford`).
  Hover or pin dims the other kinds; links, trails and dots stay bright.
- **Hex card.** The selected band's own hex gets a `Trade` row with that sentence; a trade party's hex gets a
  row naming its cargo and destination.
- The minimap's Trade network layer is unchanged.

## 4. Retired

- `BandSourceList.gd` and its `CanvasLayer`, its leader lines (`draw_row_link` /
  `_draw_worked_link`), `_update_source_list`, the pager, the footer total and the `Work tab ▸` link.
- The `map_preview` source-list states are replaced by states for §1–§2.
- `compute_source_rows` stays as **the** row model that §1, §2 and the card's work rows read. Extend
  it rather than adding a second producer.

## 5. Not in this change

- Selecting a whole tribe on the map.
- A motion on/off Option.
- The interactive card (#1031).
