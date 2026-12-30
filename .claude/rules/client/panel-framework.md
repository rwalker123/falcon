---
paths:
  - "clients/godot_thin_client/src/scripts/ui/{PanelCard,PanelDock,AutoSizingPanel}.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/DockScrollFit.gd"
---

<!-- Extracted verbatim from lines 203-203;1447-1552 of clients/godot_thin_client/CLAUDE.md at blob 20553fb8f9b193b80338a8c06765d511b81b601e
     (the PRE-SPLIT original — read it with `git cat-file blob 20553fb8f9b193b80338a8c06765d511b81b601e`;
     clients/godot_thin_client/CLAUDE.md itself is now the hub, where the routing table lives).
     Regenerate with scripts/split_claude_md.sh -->

# HUD panel framework — docked PanelCards

**Never reimplement bespoke height/scroll logic.** There are two shared helpers and
picking the wrong one *silently misbehaves* rather than failing, so choose by what the
panel IS:

- **Free-floating panel** (anchored against the viewport — the Inspector,
  `NarrativeForkPanel`) → `ui/AutoSizingPanel.gd`: attach it and call `fit_to_content`.
  It sizes against the *viewport* via `global_position` + anchors + `offset_bottom`.
- **Dock card** (a child of a `PanelDock` `VBoxContainer` — the subject drawer)
  → `PanelCard` + `ui/hud/DockScrollFit.gd`. The container overwrites a dock child's size
  every layout pass and the ceiling that matters is the *dock's* remaining height, not the
  window's — `AutoSizingPanel` there just fights the container.

Writing height math by hand means you picked the wrong helper, or found a third case worth
extracting — extract it rather than open-coding it.

### `AutoSizingPanel` IS A PLAIN `Control`, so BOTH axes need an explicit fit

Only a `Container` aggregates its children's minimum sizes. This node is a bare `Control`, so
**nothing a child demands ever reaches it**: it is whatever size the caller sets, and the
children lay out around that number whether or not they fit. That is exactly why the height
is fitted — and it makes `target_width` a **nominal width, not a cap and not a measurement**.

A card whose content can outgrow the nominal must say so with **`fit_width(content_width,
extra_width)`**, the width twin of `fit_to_content`, bounded by a **`max_width` declared per
fit from the live viewport** (a fixed pixel cap can only ever bite before the real bound —
the same argument the height ceiling already rests on). It is deliberately **opt-in**: a
caller that has never measured its content width keeps its fixed-width behaviour rather than
collapsing onto its widest child. `NarrativeForkPanel` is that caller — 660px of card around
a 169px content minimum, because its prose wraps — while `ComposeSheet` is the one that
needed it (see `labor-ui.md` → "THE CARD IS AS WIDE AS ITS WIDEST ROW").

**A caller that mounts fresh content must apply its nominal width BEFORE the frame it measures in.**
`fit_width(0, 0)` is how: with no content measurement it can only resolve to `target_width`. The
height a later `fit_to_content` reads is a function of the width the content was laid out at, so a
card that spent that frame at its previous width (zero, on a first mount) reports the wrapping of a
column that no longer exists — measured on a floating compose card left 100px
taller than its own content, which is the same lie as a card fitted too short, upside down.

`_fitted_width` is why the two fits cannot disagree: `fit_to_content` re-asserts the card's
width every pass, and re-asserting `target_width` there would silently undo `fit_width` on
the next height fit.

### THE ROOM'S CEILING OUTRANKS `min_height`, and that precedence is written out

`fit_to_content` bounds the card by `min(max_height, _height_ceiling())` and by `min_height`, and the
two can genuinely disagree: a card whose content wants more than the room has is the ordinary
short-window case — `WorkInspectorDialog` reaches it on a 1152x720 bottom dock, a 298px minimum against
a 291px room — and the answer there must be the ROOM, with the internal scroll carrying the rest. That
is what keeps *"a free-floating card never covers what it was cut back off"* structural rather than
incidental.

It used to be `clamp(desired, min_height, min(max_height, ceiling))`, which returns the ceiling in
Godot and is therefore bit-identical — **which is exactly the objection to it**: the one case where the
card's whole containment claim is decided was decided by which comparison the engine happens to write
first. The bounds are applied in order now and the ceiling plainly wins.

### "AGAINST THE VIEWPORT" MEANS AGAINST THE ROOM — `room_bounds`

The reserved-edge registry below insets `MapView` and the HUD's `LayoutRoot` by every docked
panel's strip, so once anything is docked the raw viewport is a rectangle **nothing else in
the client is using**. A free-floating card measured against it grows over the dock and over
whatever overlays the edge it just claimed — reported in play on the old crafting
card (retired into the Production overlay), which ran the full height of the window and covered the top of the screen.

**`room_bounds` is the seam, and it is one rect for both jobs.** Set it to the Control the
registry has already inset (the HUD's `LayoutRoot`) and `available_room(margin)` gives the
caller its placement rect while `fit_to_content` takes its ceiling from the same rect, so the
placement and the height fit cannot disagree about how much room there is.

**WHICH PART of that rect is the ceiling is decided by where the card will SIT, and the caller
declares it with `centred_in_room`.** A card pinned where it is and growing downward (the
compose sheets, the fork card) may use only what lies below its own top edge — a fit that took
the whole room would run it off the bottom with its internal scroll left disabled. A card the
caller CENTRES once the fit is done is nowhere in particular at fit time, so it may use the
room's whole height, and it is measured **without being moved**: the ceiling comes off the room
rect, never off `global_position.y`. The constraint is the same either way — a centred card
measured against the room beneath it throws away everything above it, which is the measured
clamp the Production overlay's old card recorded — but satisfying it by parking the card at the top of the
room, measuring, and centring it again puts the card there for a whole RENDERED frame, because
a measurement can only be taken a frame after its content was mounted. That is a visible jump on
both axes every re-render.

It is **opt-in, and `null` is the correct answer for a card that IS a reserver** — the
Inspector reserves its own edge, so it must be measured against the whole window. A card
handed a room it cannot fit does not overflow: `fit_to_content` turns its internal scroll on
exactly when the content did not fit.

### AN OVERLAY IS A SECOND KIND OF NEIGHBOUR — `Hud.set_overlay_inset`

The event dock reserves nothing by design (it overlays the map — `event-dock.md`), so it is
not in the reservation registry and a card bounded by `LayoutRoot` shares a band with it: the
Production card's header was reported drawn *underneath* a top-docked event bar.

**A docked panel is drawn under the bar by its container; a free-floating card is drawn
through it**, because it places itself by arithmetic against a rect. So the fix is a rect and
not a reservation — making the bar a reserver would push the whole map layout down and undo a
decision that has nothing to do with whoever is colliding with it.

`Hud.set_overlay_inset(id, edge, size)` is the registry for it, the same `{edge, size}` shape
keyed by the same StringName id, and it writes a SECOND node: **`FloatingRoom`**, which is
`LayoutRoot`'s rect pulled further off every overlay. `LayoutRoot` is untouched, so the HUD's
own layout does not move; free-floating cards take `FloatingRoom` as their `room_bounds` and
get both bounds from one rect.

Three properties it is easy to get wrong:

- **`size` is ABSOLUTE — the depth covered measured from the screen edge**, already including
  whatever displacement pushed the surface inboard. The per-edge totals are therefore a
  **maximum**, where reservations are a **sum**: a reserved strip and an overlay drawn inboard
  of it overlap rather than stack.

  **On a SHARED edge the maximum rests on that absoluteness and on nothing else**, so it is worth
  knowing what makes it true. With the band panel and the event bar both on `SIDE_BOTTOM`, the bar
  publishes `_edge_offset + _cross_axis_size()` and `_edge_offset` is
  `Main._update_event_dock_edge_offset`'s sum over every reserver on that edge — the band panel
  included, since it keeps its `_reservations` entry whether or not the HUD yields. So the deeper
  term **contains** the shallower and the maximum drops nothing. Take the offset out of
  `occupied_extent()` and it stops being true immediately: the panel's 335 outranks the bar's 66,
  the room's bottom becomes 335, and the card is drawn straight through the bar
  (the retired `crafting_panel_co_edge_bottom` failed on exactly that, at `card bottom 805 vs bar top 751`).
  **An overlay whose `size` is its own height rather than its depth from the edge cannot be
  registered here** — it must publish the absolute figure or the max will lose it.
- **`size <= 0` releases it, which is what a hidden surface publishes.** The event dock's
  `occupied_extent()` answers 0 while suppressed; it does NOT shrink when empty, because its
  height is content-independent by design.
- **The room must re-fit when EITHER registry moves, not only when a card opens.** The bar is
  toggleable (`R`), flips edge, and grows a row on a preference change; a docked panel arrives,
  changes edge, collapses and is released — all under an already-open card, and none of them is a
  snapshot. So `set_reserved_inset` and `set_overlay_inset` both end in `Hud._refit_floating_cards`
  → the free-floating cards' re-fit, which re-fits (never re-renders — the payload is
  unchanged and a rebuild would lose the player's scroll position). **The reserved half is the one
  that reads as optional and is not**: a card open while the Band/City panel docked stayed fitted to
  a room that no longer existed and was sliced mid-row by the panel. `EventDockPanel` publishes
  `occupancy_changed(edge, extent)` from `_apply_dock_layout`, the one choke point every input to
  its geometry already runs through, and `Main` relays it; the initial value is seeded by hand in
  `_connect_event_dock`, the dock's own `_ready` having emitted before the parent could connect.

### …AND THE OTHER ANSWER IS TO DRAW ABOVE THE OVERLAY — `HudLayer.compose_host()`

Insetting is the right answer for a card that is READ. It is the wrong one for a surface that is
WRITTEN INTO, and the two cases split on the pointer rather than on the pixels: the event bar is
`MOUSE_FILTER_STOP` by design (it eats its own clicks so the map beneath does not get them), so a
modal sheet drawn under it is not merely obscured — every control under the bar's rect is
**unreachable**, including the `✕` that would put the sheet away. Reported from play with screenshots
on the forage/hunt compose sheet.

**So a modal write surface takes a CanvasLayer above the overlay's**, and the ladder is stated in
`HudLayer.COMPOSE_LAYER_INDEX` as the relation rather than as its value —
`WORK_INSPECTOR_LAYER_INDEX + 1`, with `BandCityPanel.LAYER_INDEX` (103) and
`EventDockPanel.LAYER_INDEX` (104) below it and `Main`'s `PauseLayer` (200) still over everything.
**Stating it as a relation is what let a fourth rung be inserted with no digit edited anywhere**:
`docs/plan_standing_upkeep.md` §4.9 item 12d put the Band panel's work-inspector dialog on its own
layer between the bar and the sheet, so the compose const now resolves to 106 and the sheet is still
one above whatever precedes it. `compose_host()` is the node, created in
`HudLayer._ready` (the same in-code idiom `EventDockPanel._ready` and `OverlayPicker` use), and
`DrawerComposeController._ensure_compose_sheet` is its client.

**WHICH CASE TAKES WHICH:**

| the surface | the answer |
|---|---|
| a free-floating card you READ — the crafting ledger, the knowledge screen | `set_overlay_inset` → `FloatingRoom`, i.e. **dodge** the bar |
| a MODAL surface you WRITE INTO — a compose sheet | a CanvasLayer **above** the overlay's; no `room_bounds`, no inset |
| a PERSISTENT NON-MODAL surface you write into — the Band panel's `WorkInspectorDialog` | the same: a CanvasLayer above the overlay's, no `room_bounds`, and **no catcher either**, because the surface it floats over has to stay live underneath (`band-city-panel.md` → "THE WORK INSPECTOR IS A DIALOG") |

**A modal surface gains no `room_bounds`, deliberately.** It covers the bar rather than dodging it,
and giving it both would be two mechanisms answering one question.

**AND THE SHEET KEEPS ITS FULL-WINDOW DISMISS CATCHER, WHICH MAKES A CLICK ON THE BAR A DISMISSAL.**
`ComposeSheet` IS its catcher (`MOUSE_FILTER_STOP`, card nested inside it), so once it is on top a
press anywhere outside the card — the event bar included — closes the sheet and does not reach the
bar. That is the intended behaviour for a modal write surface, not a regression to carve the bar's
band out of: one click puts the sheet away and the bar is still there for the second.

**AND THE BAND/CITY PANEL IS NOW UNDER THAT CATCHER TOO — a decision, not a side effect.**
`COMPOSE_LAYER_INDEX` is 106, above `BandCityPanel.LAYER_INDEX` (103), the dock's 104 and the work
inspector's 105,
where the sheet used to sit at the HUD's 101, i.e. **under** the panel. So with a sheet open the
first click anywhere on the Band/City panel is swallowed as a dismissal instead of reaching the
panel. That is accepted and is not to be re-litigated: no integer is both above 104 and below 103,
and carving the catcher back is the option that was explicitly declined. A click on the panel IS a
click outside the sheet, and one click to put a transient write surface away before using the
persistent command centre is the wanted behaviour.

**THE ONE LOOPHOLE IT OPENS IS CLOSED AT THE SOURCE.** The sheet's improvement control carries a
live `Work tab` link that jumps the Band panel to that band's Work board (see
`.claude/rules/client/labor-ui.md` → "ONE LINE, AND `Work tab` IS A LIVE LINK") — so a sheet left
open would land the player on a board whose first press, the `⌃` the sentence just told them to use,
hits the catcher. `DrawerComposeController._navigate_to_work_tab` closes the sheet as it emits, and
it is the only control inside a compose surface that navigates to another one: everything else the
sheet emits is a command, and those already close through `close_compose_sheet()`.

**A sibling CanvasLayer carries an identity transform**, so nothing about either surface's geometry
moved: `ComposeSheet._sync_to_viewport` reads `get_viewport().get_visible_rect()` and writes a
parent-local `position`, and resolves to the same global rect it did as a child of the HUD.
`event_dock.gd`'s `compose_sheet_over_event_dock` asserts that rather than assuming it, beside the layer
indices and a rendered frame — stacking order is a property of the indices and no pixel comparison can
state it, while an index claim alone passes on a sheet that never opened.

### THE TWO REGISTRIES ARE COMPLEMENTS — `Main.push_hud_strip`

A reserver the HUD does **not** yield to is not a reserver that has gone away; it is a surface that
covers pixels without taking space, which is the paragraph above reached from the opposite
direction. `Main._reserver_overlays_hud` withholds a horizontal band dock's strip from the HUD
(see "Reserved-edge docking" and `band-city-panel.md` for what that buys), and that exemption is
about the HUD's own **containers**: they go on laying out through the strip and the band card is
simply drawn over them. A free-floating card is the one surface that is not — it places itself by
arithmetic against `FloatingRoom` — so with neither registry naming the strip it is drawn *through*
the panel.

**`Main.push_hud_strip(hud, id, edge, size, overlays)` is therefore the one publisher, and it
charges exactly one of the two.** `overlays` is `band_dock_overlays_hud`'s verdict; this is what the
verdict MEANS to the HUD. Both are `static` and node-free because the offline harnesses fan a
reservation out by hand, and a harness publishing half of it renders a card the live client bounds —
which is also the reason to call it rather than restate it (`band_panel_preview`, `production_overlay`
and `tile_panel` all do).

The depth published to the overlay registry is absolute from the screen edge, as that registry
requires: only a HORIZONTAL band dock reaches the overlay branch, and the only reservers that could
displace one inboard (`RESERVER_PRIORITY`) are the two LEFT-edge dev surfaces, so a horizontal
dock's own `_edge_offset` is 0 whenever a size is published this way.

**A card pinned narrower than its content does not fail; it lies.** The inner
`PanelContainer` — a real Container — grows out of the card and draws the background at the
content's width, so the card *looks* right while its own rect, and every placement decision
made from it, is the nominal number.

**And the same is true of a card fitted too SHORT, with one extra consequence:** the panel grows out
of the bottom instead, and `fit_to_content`'s scroll test — which compares the caller's own
`content_height + extra_height` against the room below the card — under-reports by the same amount, so
a sheet that genuinely does not fit is left with its scroll DISABLED and runs off the screen. Whatever
a caller passes as `extra_height` must therefore be the chrome that is really there. `ComposeSheet`
measured its title label where its header ROW carries a taller ✕ button; the autopsy and the two
assertions that pin it are in `labor-ui.md` → "THE HEIGHT CHROME IS THE HEADER **ROW**".

## Key scripts

| Script | Purpose |
|--------|---------|
| `ui/AutoSizingPanel.gd` | Shared helper for panels that expand to fit content — `fit_to_content` (height, ceiling `max_height`) and `fit_width` (width, ceiling `max_width`), plus `available_room(margin)`, all measured against `room_bounds` where one was set and against the raw viewport where it was not. **`centred_in_room`** picks which half of the room the height ceiling is (see above) and **`has_fitted_width()`** answers whether a width has ever been applied, which is how a caller applies its nominal before the measuring frame on the FIRST mount only. Callers: the Inspector, `ui/hud/WorkInspectorDialog.gd` and `ui/hud/CraftingPanel.gd` (the one that sets `room_bounds`, to the HUD's `FloatingRoom`) |
| `ui/hud/StageController.gd` · `hud_stage_vocab.gd` | **The panel stage** (`docs/plan_panel_stage.md`): the one place every opened screen and every question the game asks is shown. `RefCounted` held by `Hud.gd` as `_stage` (`hud.stage()`), built BEFORE the controllers it is handed to. It owns the region (`floating_room` ∩ `center_room`, below a permanent strip), the history (ordered ids + the showing index), the strip, and the waiting queue. API: `show_work(id, node, title, closer)` for screens the player opened, `ask(id, node, title, present, closer, parkable, parker)` for questions, `bring_forward`, `take`, `withdraw`, `close`, `not_now`, `back`, `reset`, `refit_room`, `refit_surface`. Signals `changed`, `waiting_requested` (the badge). Surface ids and strings are `HudStageVocab` |

## HUD Panel Framework (Docked PanelCards)

The HUD (`HudLayer.tscn`) owns the screen regions with one layout authority — a
`RootColumn` VBox split into `TopBar` / `ContentRow(LeftDock · center · RightDock)`
/ `BottomBar`. No panel positions itself with absolute offsets into a region;
everything is container-sized so regions never collide.

### Reserved-edge docking (4-edge, multi-reserver registry)
A docked panel does not overlap or rearrange gameplay panels — it *reserves* a
strip of one screen edge, shrinking the game area to fit beside it, as if the
window were that much smaller. The mechanism is a **reservation registry** keyed
by reserver id, so multiple panels can reserve (possibly different) edges at once:

- **`MapView.set_reserved_inset(id: StringName, edge: int, size: float)`** and
  **`Hud.set_reserved_inset(id, edge, size)`** — `edge` is a Godot `Side` const
  (`SIDE_LEFT/SIDE_TOP/SIDE_RIGHT/SIDE_BOTTOM`); `size <= 0` releases the reserver.
  Each stores `{edge, size}` under `id` and recomputes four per-edge totals
  (`left/right/top/bottom` = Σ of sizes whose edge matches).
- **`Main._apply_reservation(id, edge, size)`** fans a reserver's contribution out
  to both surfaces. Three reservers today, all of them panels that span their edge:
  the **Inspector** (`&"inspector"`, `SIDE_LEFT` — `reserved_width()` /
  `reserved_width_changed` on show/hide + live drag-resize), the **Workbench**
  (`&"workbench"`, `SIDE_LEFT`, the designer surface replacing the Inspector) and the **Band/City
  panel** (`&"band_panel"`, its currently-docked edge — see below). **The event dock
  is not one of them** — it overlays (`event-dock.md`).
- **`Main.RESERVER_PRIORITY` = `{inspector: 0, workbench: 0, band_panel: 1}`** — the
  stable stacking order for co-edge reservers, LOWER sitting against the screen edge.
  It is read by `_update_band_panel_edge_offset()`, which offsets the Band panel
  inboard by the Σ sizes of lower-priority reservers on its own edge. A new reserver
  therefore only has to pick a number; the offset falls out. The Inspector and the
  Workbench share a rank because they are alternatives — opening either closes the
  other — so they are never co-edge with each other.
- **A NON-RESERVER CAN STILL BE DISPLACED, and that is a third thing again.**
  `Main._update_event_dock_edge_offset()` sums every reserver on the edge the event
  dock is docked to and pushes the total to `EventDockPanel.set_edge_offset`, so a
  co-edge band panel keeps the screen edge and the bar is drawn just past it. It
  takes **no priority test** where `_update_band_panel_edge_offset` needs one: the
  dock reserves nothing, so nothing can stack against it and it is by construction
  the innermost thing on its edge. Giving it a `RESERVER_PRIORITY` row instead is
  the reflex mistake — it would reintroduce the full-width reservation two bullets
  down. Recomputed on every `_apply_reservation` AND on the dock's own
  `dock_changed`, which is the only thing that can see the bar change edge.
- **`Main._update_event_dock_insets()` is the PERPENDICULAR axis, and it is NOT
  priority.** `RESERVER_PRIORITY` orders reservers stacked ALONG one shared edge;
  a top/bottom strip and a left/right column are never co-edge, so priority has
  nothing to say about them and `_update_band_panel_edge_offset` correctly ignores
  the pairing. What the horizontal bar needs instead is to be pulled IN from the
  vertical columns — it starts right of whatever is docked left and stops left of
  whatever is docked right. Recomputed on every `_apply_reservation`, so a panel
  changing edge or collapsing moves the bar. It changes where the strip is DRAWN,
  never what it reserves. Conflating the two axes is the easy mistake, and it is
  the one that shipped: a `SIDE_TOP` bar spanning the raw window drew straight
  over the `SIDE_LEFT` band panel's tab bar.
- **A reservation is FULL WIDTH, and that is why not every panel wants one.**
  Every reserver insets both surfaces — the map so its content cannot hide under
  the strip, the HUD so its bars and docks reflow beside it — across the whole
  edge. The event dock briefly reserved and then stopped: its strip is bounded to
  the centre band, so the full-width reservation pushed the map down for a bar
  that filled only the middle of it and left bare background at the ends. It
  **overlays** instead (`event-dock.md`), and is not in this registry at all. A
  panel that does not span its edge should ask whether it should be reserving.

### The HUD's own side columns are AUTHORED, and a horizontal panel must respect them

A panel that spans the HUD's width draws over the left dock and the right dock —
neither of which is a reserver, so bounding against the reservation registry
alone is not enough. `Hud.left_column_width()` / `right_column_width()` publish
those widths, and they read `custom_minimum_size.x` off the scene's own regions
rather than measuring content:

| Region | Authored | Why it cannot drift |
|---|---|---|
| `LeftDock` | 360 | `PanelDock` zeroes the stack's horizontal minimum on construction, so no card can widen the column |
| `RightDock` | 344 | its card minimum (320) plus its authored margins (8 + 16), authored as the outer minimum so the published number is the one it renders at |

**THE THIRD REGION IS GONE, AND IT WAS THE ONE THIS RULE WAS WRITTEN FOR.** `TurnBlock` — the
top-right readout column carrying `Turn N`, `Units · Logistics · Sentiment`, the Sedentarization
meter, the `Pop …` demographics line, the discovered-sites strip and the `⚒ Your people know:`
strip — is retired outright (issue #450), and `TopBar` with it, the block having been its only
content besides the spacer that pushed it right. It is why the rule exists: the block had **no**
minimum of its own, was pure text width, and rendered 419px against the 344 it was later authored
to — a measured width deciding a panel's edge, which is exactly what must not happen.

Two consequences: `right_column_width()` is one region's authored minimum rather than the wider of a
pair, and the `ContentRow` now starts at the top of the screen, so **a TOP-edge bar or card shares a
vertical band with the RIGHT DOCK** where it used to share one with the readouts. The clearance
claims moved with it, not away.

**A bar whose edge tracked a MEASURED width is the flicker rule again**: it would
jump when the player selects a tile and the selection card appears, or when a
metric gains a digit — and worse than on the band panel, since an event arrives
every turn. `ui_preview` asserts the live rects never exceed the authored numbers,
so a scene edit that outgrows a column fails loudly instead of the bar quietly
overlapping.
- **`MapView`** applies the totals via three coordinated pieces:
  1. `_get_adjusted_viewport_size()` subtracts `left+right` on x and `top+bottom`
     on y, so fit, pan-clamp, draw extents, hit-testing and the minimap indicator
     all treat the remaining rect as the whole viewport.
  2. The node is translated by the **leading** insets only (`position =
     Vector2(left, top)`; trailing right/bottom just shrink the viewport), so the
     reduced coordinate space renders beside the panel(s). Because
     `get_local_mouse_position()` accounts for the node transform, clicks stay
     correct without touching any screen↔hex math.
  3. `_apply_view_clip()` (in `_draw`, via `RenderingServer.canvas_item_set_clip`)
     clips every draw command to the usable rect whenever **any** inset > 0. The
     map is **cover-fit**, so its content is larger than the reduced viewport and
     would otherwise overflow into a reserved strip; clipping confines it.
  - `_is_local_point_in_view()` bounds hit-testing to the full adjusted-viewport
    rect on **both** axes (`0 ≤ local ≤ adjusted` in x and y), so a click under a
    left/top/right/bottom strip is rejected, not just a left one.
- **`Hud`** applies the four totals to `LayoutRoot` offsets: `offset_left = left`,
  `offset_top = top`, `offset_right = -right`, `offset_bottom = -bottom`, so every
  bar and dock lives in the smaller rect.

Because the HUD, reservers, and map all sit under the same `content_scale`
transform, each reservation is a single canvas-space value that applies to all
surfaces with no per-surface scaling. Panels keep their natural docks.

### PanelCard (`ui/PanelCard.gd`)
The single building block for every dock panel. It is a `PanelContainer` (never a
bare `Panel`) that owns the chrome — styled background + title header — and hosts
caller content in a plain `VBoxContainer`. Because it is container-sized, it
always reports a correct minimum size, so the dock reflows automatically.

- **Content contract:** author one child `VBoxContainer` named `CardContent`. The
  card inserts its title header as that container's first row and **never
  reparents the authored widgets** — reparenting them into a runtime wrapper
  silently clears `unique_name_in_owner`, so `%Name` references from the owner
  script break. Reference inner widgets by unique name (`%Name`).
- **Rule:** no anchor-positioned children inside a card. Anchor layout inside a
  container parent is what made the legacy `Panel`s overlap.
- **THE TITLE MAY NEVER SET THE CARD'S WIDTH.** The header is a `PanelContainer`
  over an `HBoxContainer` of two `Label`s — `CardKind` (the eyebrow) and
  `CardTitle`, which is `SIZE_EXPAND_FILL` with `clip_text` +
  `OVERRUN_TRIM_ELLIPSIS` and a `tooltip_text` carrying the untrimmed string
  (set from `resized`, and left EMPTY when the title fits, so no card explains a
  line the player can already read). It was a `bbcode` `RichTextLabel` with
  `fit_content = true` and `AUTOWRAP_OFF`, which made a title's unwrapped width a
  hard card minimum: a 58-character title dragged the right column to **489**,
  137px past `Hud.RIGHT_COLUMN_CEILING` — and that ceiling is an upper bound a
  forward-reasoning predicate consumes, so a card wider than it is drawn THROUGH
  the readouts. **The node type is the fix, not a property**: `RichTextLabel`
  exposes neither `clip_text` nor `text_overrun_behavior` (checked against
  Godot 4.7's `extension_api.json`), and its `fit_content` drives both axes with
  no per-axis switch. `TellingPanel._build_chrome` still depends on the header
  being child index 0 of `CardContent`; it is.
- **The KIND eyebrow is deliberately still unbounded.** An `HBox` pays every
  child its minimum before the expanding one gets anything, so trimming both
  would collapse both to slivers instead of spending the shortfall on the one
  string that can be arbitrarily long. `card_kind` is a one-word authored
  vocabulary with a single value today (`"Tile"`); a long one could widen a card
  again. A conscious limit, not an oversight.
- API: `card_title` / `set_card_title()`, `get_content()`, `hotkey_hint`
  (renders the toggle key in the header, e.g. `"Terrain Types (L)"`; leave empty
  for panels with no show/hide hotkey), and `set_title_color()` — for a card whose
  TITLE is itself a signal rather than just a name (today only the Telling panel,
  whose title and accent age with the narrator's medium). Most cards should leave
  the title on the shared `HudStyle.INK`.
- Replaces the bespoke `ui/AutoSizingPanel.gd` height math — the dock's own
  `ScrollContainer` owns overflow, so cards only size to content. A card whose
  content grows without bound caps itself against the dock via the shared
  `ui/hud/DockScrollFit.gd` (the subject drawer is the remaining caller, the command
  feed having been retired); the Telling panel grows to fit its own bounded page
  capped at `PAGE_MAX_HEIGHT` and needs neither.

### PanelDock (`ui/PanelDock.gd`)
Ordered controller for one dock region's `VBoxContainer`. Panels `add(panel,
priority)` to register; the dock reparents them in priority order. Visibility is
data-driven — `set_relevant(panel, false)` (or `panel.visible = false`) removes a
panel from layout flow and the stack reflows with no gap. Hud builds `left_dock`
and `right_dock` in `_ready()`.

**The current roster:** LEFT = Tile 10 · Stockpile 20. **The command feed card is
gone** (issue #272): its events are the event dock's now (`event-dock.md`), `R` toggles
that instead, and the left column is the selection card's again — which is what its
40%-of-dock `DockScrollFit` cap existed to protect in the first place.
RIGHT = **Telling 10** · Victory 20. **The Terrain Types card that held slot 30 is gone**, with `L`
and `LegendController`: the map's legend rides the minimap picker's own popover now
(`overlay-channels.md`). Victory is
`set_relevant(false)` by default and toggled by `V` (`Hud.toggle_victory`,
persisting to `user://narrative.cfg` `[hud_panels]` — the
same file the voice register and the Telling panel's collapsed state use; do not
add a third prefs file). A card that ships hidden must go through `set_relevant`
rather than a bare `visible = false` so the dock reflows without leaving a gap.

**Scroll behaviour:** on construction the dock disables **horizontal** scrolling
on its enclosing `ScrollContainer` and zeroes the stack's horizontal minimum, so
the stack always fills the dock width and content wraps to fit rather than
spilling under a sideways scrollbar (which reads as unpolished for a game HUD).
**Vertical** scroll mode is *not* set by PanelDock — it is configured per dock in
the scene (`HudLayer.tscn`); both docks use `AUTO`, so a scrollbar appears only
when the stack actually overflows.

**Migration status:** `TilePanel` (the one selection card), `TellingPanel`, and
`TerrainLegendPanel` are now `PanelCard`s (the last two dropped the bespoke
`AutoSizingPanel` height math and the legend's absolute `PRESET_TOP_RIGHT`
positioning that used to overlap the Victory panel). `StockpilePanel` and
`VictoryPanel` are still plain `PanelContainer`s (correctly container-sized, but
not yet cards). `AutoSizingPanel.gd`'s callers are the Inspector,
`ui/hud/WorkInspectorDialog.gd` and `ui/production/ProductionPanel.gd` — each the
free-floating case by the test at the top of this file: its ceiling is the
VIEWPORT, not a dock's remaining height, so `PanelCard` + `DockScrollFit` there
would fight a container that does not exist.

---


## The panel stage

Every screen the player opens (Production, Knowledge, the order of battle, the outfitting card, the battle panel) and every question the game asks (the opening card, the narrative fork, the camp warning, At the gates) is a surface on ONE stage (`StageController`). Compose sheets, the replay, the work inspector, popovers and the faction page's army ZONE (the summary, not the order of battle view) are not.

- **The stage supplies the room; surfaces do not position themselves.** Each surface node is reparented into a per-surface slot under the stage root, which sits at the canvas origin so coordinates are preserved. The stage sets `room_bounds` on the node to the region and calls `refit()` when the node has one (a node with none is centred at its minimum size). An `AutoSizingPanel` surface still centres itself against that region; the sizing helper is unchanged.
- **The stage hides the SLOT, never `node.visible`**, so `node.visible` keeps meaning "open".
- **A strip rides the top of the region**: `‹ Back`, one tab per held surface (the showing one gold text with a gold underline, the others dim), and a right-aligned red pill `N waiting for you`. The pill opens the orb's attention list.
- **Back** steps to the tab on the left. On the leftmost tab it is `✕ Close` for a work screen and `‹ Not now` for a question (parked unanswered, never retaken on its own). Esc is one Back step (`Main.escape_claimant`, `ESC_STAGE_BACK`, after the knowledge reading and before the pause menu).
- **A question waits when the stage is busy**: it gets an orb row and counts in the pill, and takes the stage when it is empty or when its row or the pill is clicked. A work screen the player opens always takes the stage.
- **The store page is a work surface too** (`HudStageVocab.ID_STORE`, `StorePage`): one tab whose title is the store's kind word; `show_work` on the held id brings it forward, and `_adopt_entry` (and `set_title`, for a snapshot that renames it behind another tab) keeps the strip's tab title current. See `band-city-panel.md` -> "The store page".
- **`close(id)` removes the entry BEFORE running the closer**, so an owner's `close` is `if stage.is_open(ID): stage.close(ID); return` and the closer re-enters it to do the real work. `withdraw(id)` removes without any closer (the question is gone). `ask` on a held id only refreshes the entry, so a re-render of a held surface is the owner's job; `show_work` on a held id brings it forward, so refresh paths guard with `if not stage.is_open(id)`.
- The outfitting card's collapsed reopen pill is not a surface: its node returns to the HUD and re-places itself against the stage region (`StartingLoadoutController.refit_room`).
- **Removing a held entry keeps the showing one showing.** `_remove_at` re-points `_showing` only when the removed entry IS the showing one (the tab to its left, else the new first); an entry behind it just shifts the index. Applies to `close`, `withdraw` and `not_now`; pinned by `stage/remove` asserts in `stage.gd`.
- **The stage steps aside for a map pick.** `StageController.set_suspended(true)` hides the stage root (strip and surface) while `TargetingController` reports any non-empty descriptor through `targeting_changed`: an armed pick (move band, scout tile, march, war party) AND the passive pre-select of an open Trade sheet. History, showing tab and scroll are untouched, and `set_suspended(false)` brings it back as it was. A question that arrives meanwhile queues as waiting (orb row, badge) and takes an EMPTY stage on resume. `Hud` wires `targeting_changed` to it. Because the stage is hidden during a pick, the banner publishes no overlay inset (the old `TARGETING_BANNER_OVERLAY` registration is gone). Frames `stage_hidden_during_pick`, `stage_restored_after_pick`, `stage_hidden_during_move_pick`, `stage_hidden_during_scout_pick`, `stage_hidden_during_trade_pick`.
- **THE HUD'S DRAW ORDER IS ONE LIST, back to front: map, stage, docked chrome (`LayoutRoot`: docks, bars, the orb), popover layer.** `Hud` moves the stage root before `LayoutRoot` (`StageController.root()`), so a docked panel wins any overlap and picking follows the draw order; the stage region is already the gap between the docks. `HudLayer.popover_layer()` is the top-most container, raised to the last child on each call, that transient popovers parent into (the turn orb's catcher and popover). The orb's popover was once drawn under the stage card and the card took its clicks; `stage.gd` pins the order and the pick (`stage_orb_popover_over_card`).
- **A stage surface is never wider than the stage.** The nominal width yields to a narrower region: a surface sets `target_width = min(nominal, room.x)` and `max_width = room.x` on every refit (no `maxf` against the nominal), and its content has to shrink to that (wrapped text, scaled or stacked columns), not push the card out. A node that is not an `AutoSizingPanel` takes the region through `set_room_width(width)`, which `StageController` calls before `refit()` (the camp warning and gates cards). **The rect to judge is the DRAWN card's**: an `AutoSizingPanel` is a plain `Control`, so it takes the width it is given while the `PanelContainer` inside it grows to its own minimum and spills out on the right. Two screens overflowed at 1920x1080 for that reason while a check on the outer rect passed (#1185).
  Pinned by `ui_preview/chapters/stage_narrow.gd` and `stage_fit.gd`; frames `stage_narrow_*`, `stage_room_*`.
  A side dock keeps its 440px at every interface scale, so a scale well above 1.0 with a side dock leaves the stage less than the 568px these chapters hold the surfaces to.
- **The strip is never wider than the stage either** (`StageController._fit_strip`, run BEFORE the strip is sized, since a
  Control's size is clamped to its current minimum): tabs whose titles do not fit trim
  with the whole title as their tooltip, and while everything fits each tab is its title's own width.
- **The strip is shown only while the stage holds something.** Empty, it is hidden (it is visible in `stage_two_surfaces`, `stage_question_waits`, `stage_back` and `stage_answer_outlined`, and absent in `stage_answered_row`).
- **The strip is centred and never wider than `STRIP_MAX_WIDTH`** (the order of battle's `VIEW_MAX_WIDTH`), one width for
  every surface, so its tabs do not move when another comes forward.
- The strip reserves its height permanently, so every surface has that much less room than `floating_room` alone.
- Frames: `stage_two_surfaces`, `stage_question_waits`, `stage_back`, `stage_answered_row`, `stage_answer_outlined` (`ui_preview/chapters/stage.gd`).
