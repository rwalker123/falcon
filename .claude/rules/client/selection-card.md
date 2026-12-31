---
paths:
  - "clients/godot_thin_client/src/scripts/ui/hud/{SelectionCardController,SubjectDrawerController}.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/{HudSelectionState,hud_selection_vocab}.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/DetailFormat.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/SourceForecast.gd"
---

<!-- Extracted verbatim from lines 178-178;180-180;1612-1775 of clients/godot_thin_client/CLAUDE.md at blob 20553fb8f9b193b80338a8c06765d511b81b601e
     (the PRE-SPLIT original — read it with `git cat-file blob 20553fb8f9b193b80338a8c06765d511b81b601e`;
     clients/godot_thin_client/CLAUDE.md itself is now the hub, where the routing table lives).
     Regenerate with scripts/split_claude_md.sh -->

# The selection card — ONE card, ONE list, ONE drawer

**The card is the selection's detail card.** A selection shows the land panel
(`land-panel.md`); this card stands in the layout's `sheet` rect only when the panel's heading or a
verb opens it (`Hud.set_detail_card_open`, `is_detail_card_open`). It is still rendered on every
selection, so what it holds is current when it opens. A harness that reads the card opens it first.

## The land row and the Foraging row count everyone on the site

The land row's count and the Foraging door's crew are `HudWorkVocab.site_crew` — the hex's foragers plus the
site's builders (`patch_builders_staffed`), the figure the Work row and the sheet print — and their hovers
carry `site_crew_words` (`1 harvesting · 4 building`). See `labor-ui.md` → "ONE CREW FIGURE FOR A SITE".

**The Foraging and deposit count does not wait for the row to be a door.** `door_crews` is set whenever the
site has a crew (`site_crew > 0`), not only when the sheet can open, so a far work-party row (harvester on the
road, walking home, or none with builders present) states the same figure as the land row. The door's
`door_metas` entry stays gated on the sheet being openable.

**One reading, refreshed in place.** The land row and the Foraging door both read
`SelectionCardController.forage_site_crew` (pending-aware hands plus the site's builders, builders off the LIVE
patch lookup, falling back to the tile's `patch_builders_staffed`). Every Foraging door entry is registered in
`door_crews` even at a crew of nothing and carries a `recount` Callable; `Hud.update_band_alerts` and
`update_forage_patches` call `Hud._refresh_tile_crew_counts` (`SelectionCardController.refresh_rows`, which patches the land row in place, then `SubjectDrawerController.refresh_land_crew`), which re-reads each entry and rewrites
the MARKUP only (the markup diff skips an unchanged string), so a card first rendered before the bands and
patches arrived does not keep its empty mark while the land row, refreshed by the roster, reads the crew.

**Deposit door rows and the hover words refresh the same way.** A deposit's entry carries a `recount` too (hands
across player bands plus the builders on the working's LIVE `deposits` row, `_live_working`), and every door
entry that states a split carries `rewords` and the `words` it last drew: `refresh_land_crew` swaps that sentence
inside the row's hover (`_swap_hover_words`) so a stale `1 harvesting` never sits beside a fresh count.
`Hud.update_deposits` relays to the same `_refresh_tile_crew_counts` as the roster and patch feeds.

## Key scripts

| Script | Purpose |
|--------|---------|
| `ui/hud/SelectionCardController.gd` | `RefCounted` controller (HUD decomposition Phase 2b, `docs/plan_hud_decomposition.md`) owning the selection card's **IDENTITY/LIST half** — the tile-card header, the pinned condition-**chip** strip, and the whole **roster / subject list** (LAND row + Bands/Wildlife sub-groups), plus the roster-row clicks and the fresh-hex auto-select. The state-isolated half (zero drawer coupling, zero shared compose/band-tint state), so it split off ahead of the drawer (Phase 2c-2b then took the drawer's COMPOSE half into `DrawerComposeController`; HudLayer keeps the drawer's RENDER DISPATCH). Hud holds it as `_selectioncard`, constructed in `_ready` after `_turnorb`, handed the three card nodes (`tile_panel`/`tile_chips`/`subject_list`) + the SAME `_selection`/`_band_labor` model instances (BY REFERENCE) and NOTHING ELSE — the one injected Callable it used to take (`_alloc_hint_label`) went away when that factory moved to the all-`static` `HudWidgets`, which it now calls directly; it reads the forage/hunt worker counts straight off `_band_labor.workers_for_forage`/`workers_for_hunt` (those readers moved onto the labor model). **THE IS-THIS-MINE TEST IS ONE STATIC ON `HudConst`, AND IT FAILS CLOSED.** `HudConst.is_player_unit(unit)` is a `class_name` static every host calls directly — no preload, no injection, no `Callable` through a constructor, which was the objection the six private `_is_player_unit` copies were justified by. A row that carries NO `faction` key defaults to `HudConst.NO_FACTION_ID` and is therefore NOT the player's; defaulting it to `PLAYER_FACTION_ID` made an unattributed row the player's own and exempted it from every foreign-disclosure gate. Owns the moved Phase-2a diff caches `_tile_chip_slots` / `_subject_row_keys`, so the in-place chip/row updaters travel with it and a same-tile restate still patches nodes rather than tearing them down (`tile_panel_no_flash`). **The render seam:** `HudLayer._render_selection_panel` stays the ORCHESTRATOR — it resets the band-tint scalars, calls `_selectioncard.render(tile_info)` (roster + tile-card + chips + auto-select + list), then `_drawer.render_subject_drawer()` (`SubjectDrawerController`, Phase 2c-3). **The row-click seam:** a roster/land click mutates `_selection` and emits the controller's OWN `subject_changed` → `HudLayer._on_selection_subject_changed` (close compose sheet → re-render), plus `roster_occupant_selected(kind, id)` **RELAYED** onto `HudLayer.roster_occupant_selected` → Main (the TurnOrbController pattern); the auto-pick emits only the relayed `roster_occupant_selected` (it runs mid-render). Publics HudLayer's band/labor navigation calls back into: `render`, `select_roster_occupant`, **`select_land_subject`** (the `note_choice_tile` + `select_land` pair BOTH ways of choosing the land go through — the land row here, and the map's select-then-cycle land stop via `Hud.show_land_selection`; it emits nothing, each caller announcing its own), `find_roster_unit`/`find_roster_herd`, `tile_contents_unseen`. Behaviour identical to the old inlined selection-card code |
| `ui/hud/SubjectDrawerController.gd` | `RefCounted` controller (HUD decomposition Phase 2c-3, `docs/plan_hud_decomposition.md`) owning the selection card's **DRAWER RENDER DISPATCH** — the last piece of the selection card to leave `Hud.gd`, after `SelectionCardController` (identity/list) and `DrawerComposeController` (compose). It holds the **one-drawer dispatch** (`render_subject_drawer` → `_render_land_drawer` vs `_render_occupant_drawer` → `_render_unknown_contents_note`), the **land-drawer content producer** (`_tile_terrain_lines` + its `_graze_stock_lines` / `_stock_value` leaves), the **`%AllocationPanel` occupant branches** (`_build_allocation_panel` — the no-dock fallback stacking `BandPanelController`'s three BAND zone builders (a band declares three zones; the faction page's fourth is `FactionRollup`'s and never reaches this host) — plus `_build_expedition_panel` / `_build_band_verb_actions` / `_make_band_verb_row`), the **pending band verb's sheet mount** (`_mount_verb_form`, over `BandPanelController.build_verb_form`), and the **height-capping fit path** (`fit_subject_drawer`). It owns the drawer's RENDER diff state (`_tile_detail_lines_cache` + the fit-flight/last-height guards). Hud holds it as `_drawer`, constructed in `_ready` after `_bandpanel` (it dispatches into `_bandpanel` and `_drawercompose`). **THE BAND VERBS ARE THE BAND PANEL'S** — the drawer's verb row is built from `HudComposeVocab.BAND_VERBS` and calls `BandPanelController.verb_enabled` / `dispatch_verb`; the EXPEDITION panel's own Move stays a typed `.connect()` to `TargetingController.begin_move_band`. **THE IS-THIS-MINE TEST IS ONE STATIC ON `HudConst`, AND IT FAILS CLOSED.** `HudConst.is_player_unit(unit)` is a `class_name` static every host calls directly — no preload, no injection, no `Callable` through a constructor, which was the objection the six private `_is_player_unit` copies were justified by. A row that carries NO `faction` key defaults to `HudConst.NO_FACTION_ID` and is therefore NOT the player's; defaulting it to `PLAYER_FACTION_ID` made an unattributed row the player's own and exempted it from every foreign-disclosure gate. Collaborators: the SAME `_selection` / `_band_labor` model instances BY REFERENCE, `_selectioncard` (`tile_contents_unseen` + `selected_terrain_label`), `_drawercompose` (`refresh_compose_sheet` / `build_herd_drawer_actions` / the land rows' `open_door` / `open_door_meta` / `tile_branch_models`), `_bandpanel` (`has_panel` / `render_band` / the three zone builders / `confirm_recall_expedition`), `_banddetail` (`unit_summary_lines`), and the HUD CanvasLayer as the **host** its fit awaits a frame through (a `RefCounted` has no `get_tree()`). **The drawer scene nodes it writes stay `@onready` on HudLayer and are passed in** (`tile_detail` / `occupant_detail` / `allocation_panel` / `herd_assign_controls` / `subject_body` / `subject_scroll` + read-only `left_dock_scroll`) — a `%Name` node loses `unique_name_in_owner` if reparented. **THE FIT PATH IS THE HIGH-RISK PIECE:** `fit_subject_drawer` `await`s `_host.get_tree().process_frame` and is wired to `subject_body.minimum_size_changed` + `viewport.size_changed.bind(true)` (the force-past-the-gate flag) in HudLayer's `_ready`, plus `_refit_left_dock`'s forced refit — all repointed here. **The two calling-in seams STAY on HudLayer:** `_render_selection_panel` (reflectively-reached coordinator core) and `_refresh_disclosure_hosts` (the two-host fan-out — it also renders the band panel) both call `_drawer.render_subject_drawer()`. Word tables/formats/thresholds stay on `HudLayer` and are read back as `HudLayer.X`. Behaviour identical to the old inlined drawer-dispatch code |
| `ui/hud/DoorChipArt.gd` | All-static builder of the door mark: a runtime outline-less `ImageTexture` per (kind, state, ink, count, font) with the `workers` figure, the crew count of a crewed mark, and a `›` chevron, registered under `res://.door_chip/` and shown through `[img]` (see "THE DOOR'S MARK IS BARE INK") |
| `ui/hud/MeterBarArt.gd` | All-static builder of the ONE meter bar (Height, Sacred site, the Beliefs popover): a cached rounded-track runtime image with solid fill stretches, shown through `[img]`. |
- **The selection card — ONE card, ONE list, ONE drawer** (`Hud.gd`,
  `docs/plan_tile_panel_layout.md`; this SUPERSEDES the earlier split Tile + Occupants
  cards). A populated hex used to ask the left dock for ~1450px of content — two inline,
  permanently-expanded compose blocks — so the action buttons fell below the fold. The hex is
  now **one left-dock `PanelCard`** (`TilePanel`, priority 10, title = the coordinates):
  - **`%TileChips`** — a pinned `HFlowContainer` of the tile's STANDING CONDITION, so the facts
    you reason with while composing never scroll away: Sight (`_sight_value_color`, SIGNAL when
    live) · Habitability (`TileHabitability.rating_for`/`color_for`) · **Climate, which is also the
    LETHAL-TEMPERATURE WARNING** (issue #614): it carries the BAND AND THE TEMPERATURE and reads
    `Boreal · 2.0 °C` in neutral INK_DIM on survivable ground, `⚠ Polar · -10.0 °C` in
    `HudStyle.DANGER` when `TileSurvivability` says the sim is killing there, with
    `⚠ Severe cold: +1.8% deaths/turn` on its hover — one clause, naming what
    happens to the people. **It was two chips for one iteration and four pills is too many**; the band
    name and the death rate are two readings of the SAME number and that number was already on this
    face, so the ⚠ and the tint moved onto it and the `survivability` slot is gone (`band-readouts.md`
    has why it merged with climate and NOT with habitability, and why the missing-cut-points fallback
    became a safety case). The SLOT is `climate` in both states, so a tile crossing the survival line
    takes the in-place patch path rather than a rebuild · Tags (skipped when empty/`none`) · Site. **Each
    chip is skipped when its field is absent**, exactly as the equivalent row is, so a rehydrated
    tile never shows an invented rating; on an Unexplored hex ONLY the Sight chip renders. Chrome
    comes from `HudStyle.chip_stylebox(border)` — the palette owns it, never an open-coded box.
    **A chip FACE is a word, not a sentence** — `Remembered — not in sight now` was the widest
    element in the strip, so the Sight chip reads `In sight` / `Remembered` / `Unexplored`
    (`_tile_sight_chip_value`) and the full sentence moves to `_make_chip`'s optional `tooltip`
    (the only chip that takes one; the rest stay mouse-transparent). One value behind both forms.
    **THE CHIPS REPLACE THOSE ROWS, THEY DO NOT ACCOMPANY THEM** — see `_tile_terrain_lines`.
  - **`%SubjectList`** — the selectable list, with **the LAND as its first row**
    (`_build_land_row`, no group header) above the `Bands (N)` / `Armies (N)` / `Wildlife (N)` sub-groups. The
    land is the same KIND of thing they are — a subject on this hex you can put workers on. Its
    label is the BIOME name, its mark the tile's food-module icon (`FoodIcons.for_site`/`SiteSprites`,
    the same one the map marker draws) and NO SYMBOL where the tile carries no module, its dot the
    patch's ecology tier, and its
    meta the shortest true form: `N` + the drawn forage mark when staffed · else the module label ·
    else `No forage` (gated
    on the module KEY, never its `"None"` label). Selecting it emits
    **`roster_occupant_selected("land", -1)`** — an ADDITIVE third kind on the existing `(kind, id)`
    contract (Main forwards it blindly to `MapView.select_occupant`, so Main needed no change). It
    moves no ring — there is no occupant, and the hex outline already marks the tile — but MapView's
    `"land"` branch **clears `selected_unit_id` / `selected_herd_id`** (leaving `selected_tile` alone —
    the land IS that hex — while `cycle_index` follows the pick, the land being the map cycle's last
    stop, so the next map re-click continues from it to the top of the ring). **That clear is what
    makes the land selectable at all on an occupied hex:** `refresh_selection_payload`
    answers `kind: "unit"` for as long as `selected_unit_id >= 0`, so without it the per-snapshot
    refresh restored the band and the tile branch was never reached.
    **The map click also REACHES the land, on any hex that has an occupant.** The select-then-cycle
    ring is everything this list shows — bands, then armies, then battles, then herds, then the land last — so re-clicking a hex
    walks to the land row exactly as clicking it does, and MapView announces it with its own
    `land_selected` signal relayed through `Main` to **`Hud.show_land_selection`**, which records the
    choice tile through `SelectionCardController.select_land_subject` (the same pair the land ROW
    click uses). Without that recording the auto-select rule below fires on the two empty occupant
    dicts the land state consists of and puts the first band straight back. See
    "Select-then-cycle" for the ring's order and the empty-hex case.

    **The map click deselects the same way.** Clicking a hex with no band or herd while an occupant
    is selected runs `MapView._handle_entity_selection`'s clear branch, which drops
    `selected_unit_id` / `selected_herd_id` and emits `selection_cleared` — and leaves `selected_tile`
    on the hex just clicked, because `handle_hex_click` ran `_emit_tile_selection` one call earlier
    and that hex IS the new selection. So deselecting an occupant on the map keeps the tile selected
    (its white outline stays drawn) and falls back to the LAND card: `refresh_selection_payload`
    reaches its `{"kind": "tile"}` branch, and `Hud.clear_selection` re-renders from the `tile_info`
    that `show_tile_selection` populated on the same click. Clearing the tile there instead left the
    hex with only its faint hover outline and no card (issue #405). Guarded by ui_preview
    `tile_panel_deselect_keeps_tile`, which drives the real path — a MapView with fog off, Main's
    three signals wired, a click on the herd then a click on empty land — and asserts the tile, the
    cleared occupant and the `"tile"` payload. Verified to FAIL with the tile clear restored.
  - **`%SubjectScroll` / `%SubjectBody`** — the ONE drawer, filled by whichever row is lit and
    **height-capped** via `DockScrollFit.fit_height` against the room left in the dock
    (`SUBJECT_DRAWER_MIN_HEIGHT` floor), so a crowded hex scrolls INSIDE the drawer instead of
    dragging the dock. Only one drawer is ever open — rows are ~30px, a compose block is 300+, so
    making the drawer the scarce shared resource is what bounds the card. The fit **waits a whole
    frame** (not just `call_deferred`): the drawer's content height is a function of its width, so
    a measurement taken before the new subject lays out reports the previous one's wrapping. A 1px
    `HudStyle.hairline_stylebox()` rule (`%SubjectDivider`, the same LINE_SOFT weight
    `header_stylebox` draws under a title) marks where the list ends and the drawer begins —
    without it the drawer's first row runs straight on from the last wildlife row.
  - **The LAND drawer renders only what a CHIP CANNOT CARRY** (`_tile_terrain_lines`, whose ONE
    caller is `_render_land_drawer` — the map hover tooltip builds its own text): Height · the
    river lines · **`Foraging` and its indented basket, then `Grazing`** (the two food webs, named
    for who eats them and rendered adjacent — `land-readouts.md` → "The tile card's TWO FOOD-WEB
    ROWS"; the `Forage:` module row is deleted, and each web's ecology phase now rides its own stock
    row) · Crop / Cultivation / Field. **It emits ROWS and no FoW sentence at all** — each unseen
    state's one sentence is the roster's own unknown-contents note, rendered directly beneath this
    label. The drawer used to add a second one in BOTH states (`Last seen — information incomplete.
    Scout to update.` / `Not yet scouted — send a band to reveal this area.`), each immediately above
    a note saying the same thing, with the Sight chip saying it a third time; see `land-readouts.md` →
    "An unseen hex says so ONCE, and promises nothing it cannot do". **An unexplored hex therefore produces
    NO rows and the label hides** (`_render_land_drawer` gates on `lines.is_empty()`) — a visible
    empty `RichTextLabel` still claims its line height and would read as a blank gap. **That same
    emptiness is passed on as `_render_unknown_contents_note(force)`**, which without it skips itself
    on a non-empty roster and left the whole LAND drawer blank on an Unexplored hex holding your own
    party (every child hidden at once) — see `land-readouts.md` → "An unseen hex says so ONCE".
    Sight / Habitability / Climate / Tags / Site are the CHIPS'
    and `Biome` is the land ROW's own label, so printing any of them here restated the strip
    verbatim (§8's "no restated identity"). The `TILE_SIGHT_KEY` / `Habitability` cases in
    `DetailFormat.detail_bbcode` stay — it is a shared key→tint registry every detail surface consults.
  - **THE DRAWER IS THE READ STATE; THE COMPOSE SHEET IS THE WRITE STATE** (Part 2 of
    `docs/plan_tile_panel_layout.md`, §10-§17). Capping the drawer bounded the card but did not make
    it SMALL — the two compose blocks were still ~270px of always-expanded picker sitting permanently
    in a column that also has to show the land, the roster and the detail rows. Composing is **modal
    by nature** (open, decide, commit, done), so the herd drawer's `%HerdAssignControls` ends at a
    single **`Assign hunters ▸` / `Assign herders ▸`** control (`build_herd_drawer_actions`), the LAND
    drawer has **no action container at all** (its sheets open from the card's door rows, below), and
    the block itself renders into the floating `ui/hud/ComposeSheet.gd`. `%AllocationPanel` stays
    INLINE (for an expedition it is two buttons and a callout).
    - ⛔ **THE HERD CONTROL'S STANDING SUMMARY IS ITS SECOND LINE, NOT A ROW ABOVE IT.** Ray, on the
      deposit drawer: *"See the 2 foresters +0.60 wood. That looks strange there … I think that would
      look more at home inside the button. We should make it the second line on the button."* The
      mechanism and its three traps (the empty-`text` button under a painted face, the
      `MOUSE_FILTER_IGNORE` sweep that keeps it pressable, and the re-mute the in-place patch owes) are
      on `HudWidgets.build_stacked_action_button`. **A herd nobody works keeps its single line** and
      grows no blank second one: a summary exists only where this faction holds a standing assignment.
      The LAND's summary has since moved onto its door rows' trailing worker mark and hover, see "THE LAND
      CARD'S ROWS ARE THE DOORS" below.
    - **EVERY BUTTON THE TILE CARD RENDERS DRAWS ITS LABEL AT `HudComposeVocab.TILE_ACTION_LABEL_FONT_SIZE`**
      — the herd's `Assign … ▸` face and `Move` (the land has no buttons). Ray: *"we are getting more
      buttons now … make the font for the `Assign …` label smaller, let's try 25% to see how it
      looks. Make that change for all the buttons in the TILE panel."* It is 25% off Godot's stock
      theme size, which is what these buttons drew at (`HudStyle.apply_button` writes styleboxes and
      colours and no font size), and it is ONE const because it is being tuned. The second line has its
      own (`TILE_ACTION_SUMMARY_FONT_SIZE`), smaller again, so retuning the label cannot leave the
      readout competing with it. ⛔ **THAT ONE IS NOT THE SAME RATIO APPLIED TWICE** — the label's 25%
      lands it at 9, and the Options pane's `ui_scale` floor of 0.75 draws a 9 at under 7px, so it is
      10. Ray specified the ratio for the LABEL; the readout under it is sized to stay readable.
    - ⛔ **THE LAND CARD'S ROWS ARE THE DOORS** to the sheets that used to hang beneath it as a stack of
      foot buttons (`Assign harvesters ▸`, `Assign foresters ▸` / `Assign diggers ▸`, `Road ▸`, the
      tile branches' step and crew buttons). The rows of `%TileDetail`'s table that name a source ARE
      the controls, and every sheet they open (`open_forage_compose`, `open_deposit_compose`,
      `open_tile_compose`, `_open_road_ladder`) is unchanged:

      | row | opens | is a door exactly when |
      |---|---|---|
      | `Foraging` | the forage sheet | `_forage_compose_available` |
      | each deposit's material row | THAT working's deposit sheet | `_deposit_compose_available` |
      | each `Road` row | the ladder card for that road's index | the road exists |
      | `Sacred site` / the branch row | the tile build sheet (the store page where something stands) | the branch is offered and `_tile_compose_available` |

      The tile-sourced rows are driven off the catalog (`DrawerComposeController.tile_branch_models`,
      `HudTileVocab.readout_row_key`): a branch whose site term is belief is stated by the dead's own
      `Sacred site` row, any other branch gets a row keyed by its display name (`Food stores`) valued by
      the rung the tile stands at. Nothing names a branch. Where a gate is false the row stays a plain
      readout; the readouts (Height, Grazing, the basket, `Cultivation`, rivers, the blank-key payoff
      rows) are never doors.
      - **The markup**: each cell of a door row (key, value, and the mark column) is one
        `[url=door:<kind>:<subject>]` (`HudDisclosureVocab.door_meta`; the engine has no nested metas, so
        it REPLACES the `hover:` run on that row and `DetailFormat.Context.door_tooltips` hands the row's
        `row_tooltips` sentence to the host), and the row ends in the **workers mark**, in its own third
        column (below). Doors are
        registered by LINE INDEX (`Context.door_metas`), never by row key, since keys repeat (`Road` x N).
      - **The washes**: every cell of a hovered door wears `[cell bg=#…]` `HudStyle.DOOR_HOVER_WASH_HEX`
        (a neutral faint `INK` tint), of the door whose sheet is open `DOOR_SELECTED_WASH_HEX` (`SIGNAL`,
        this HUD's LIVE ink, the same family the compose-open button's `primary` wears while its sheet is
        open); selected outranks hovered. `[cell bg=]` paints one continuous band across the row's cells, and the
        table is still ONE `[table=` per run of rows. **`[cell expand=N]` was measured in Godot 4.7.2 and
        does NOT widen a table** (it only squeezes the other column), so the band is made to span the label
        by padding: only each table's WIDEST marked value is padded with non-breaking spaces, up to the
        label's inner width less the mark column, and every other row rides the column it sets
        (`Context.fill_width`; `DetailFormat._fill_door_values`; see "THE MARK IS A THIRD COLUMN" below).
        The host re-renders on the label's `resized`.
      - **Dispatch and state live in `SubjectDrawerController`** (`meta_clicked` → `open_door`, which
        re-resolves the live tile / working at press time and never captures a dict). **Hover
        re-renders only when the hovered door CHANGES**; a hover-ended defers its clear one frame so an
        ended -> started pair for one meta costs nothing, and an ended the label fires during our own
        `.text` write is ignored. **The selected wash follows the OPEN SHEET, never a click memo**:
        `DrawerComposeController.open_door_meta` reads the compose sheet's `ComposeState` kind +
        subject (or the road card's open state + index), and `door_selection_changed` fires from
        `refresh_drawer_actions` / the road card's `popup_hide` only when that answer moved.
      - **THE DOOR'S MARK IS BARE INK, AND THE ONLY ONE.** Every door row ends in one inline image (`DoorChipArt`,
        all-static): the `workers` figure (`FIGURE_PX`, a text line tall, at least the row text's cap height), the crew
        count when crewed, and an anti-aliased `›` chevron, drawn at 2x and shown as `[img=Wx18]` (`DoorChipArt.PILL_*`,
        run format `HudDisclosureVocab.DOOR_PILL_IMG_FORMAT`). **There is no outline and no fill**: it was a rounded
        pill, dropped because the row's own feedback now says *clickable* (the chevron, the hover wash, and the
        pointing-hand cursor the `RichTextLabel` gives any meta; a hover-sentence row such as Sacred site gets the
        hand too, which the engine does not let one tell apart). A `[cell border=…]` chip was built first and rejected:
        the borders of stacked rows merge into a grid and a wrapped row stretches its box to two lines. Textures are
        cached by (kind, state, ink, count, font) and registered under
        `res://.door_chip/<kind>_<state>_<ink>[_<count>_<size>_<font id>].png` with `take_over_path` (kept referenced in
        `_textures`: the resource cache holds the path only weakly, and a freed texture makes `[img]` print "Resource file
        not found"). The state is in the path, which is what `door_query.mark_state` reads (`crewed`, `state`, `count`,
        `count_font_size`). **Ink**: uncrewed `INK_DIM` (the dim figure is the "nobody is on this" read), crewed `INK`,
        hovered and open `SIGNAL` over `DOOR_HOVER_WASH_HEX` / `DOOR_SELECTED_WASH_HEX`. **The crew count is drawn INSIDE
        the mark**, between figure and chevron, in a font SMALLER than the row's (`COUNT_FONT_SIZE_DELTA`) taken from the
        label's own font (`DoorChipArt` blits the glyphs through the `TextServer`), so the mark is `width_for(count)`
        wide. There is no count text beside it: only the standing summary's `⚠` in `WARN` stays as text before it. An
        uncrewed door has no number and keeps the base `PILL_WIDTH_PX`. The mark cell is a plain `[cell]` (the row wash spans all three cells); the
        pill is an inline image on the cell's FIRST line, so a wrapped value never stretches it. A readout row wears no
        pill, **except one that states a crew above zero** (a refused tile branch with a crew standing on it): the plain
        `INK` figure and count, outside any url, since a pill means *click to open* and only doors wear it. The crew rides
        `Context.door_crews` (`{line index: {crew, warn}}`), filled by the producer beside `door_metas`; it is never
        appended to the value text, so the Work tab's roster value (`deposit_row_value`) is unchanged. A door's mark is
        inside its `[url]` run, so it is part of the clickable row.
      - **THE MARK IS A THIRD COLUMN, SO EVERY FIGURE SITS ON ONE x.** The land card renders as `[table=3]`
        (key | value | mark) whenever `Context.fill_width` is set. The mark cell holds a no-break filler topping every
        row's count (and its `⚠`) up to the card's WIDEST warning-plus-pill (`FILL_COUNT_TOKEN`, carrying each row's own
        width), then the warning, then the pill, so the column is one width (`mark_col_width`) and every pill ENDS on
        one x whatever its count: an uncrewed pill lines up with a crewed one. The wash spans all three cells. **Only the WIDEST marked value of
        each table is padded** (`_fill_door_values`, to the label's inner width less the mark column and
        `FILL_SAFETY_MARGIN`); every other value rides the column the widest sets, so a padding error cannot
        misalign a row. Widths are measured the way the label draws them (`_rendered_width`: each glyph's advance
        rounded to device pixels at `Context.fill_scale`, the canvas stretch the host reads off the label) because
        `get_string_size` alone is a pixel short per glyph and spread the figures 7px; the pad's remainder is filled with
        NBSPs at `DOOR_FINE_PAD_FONT_SIZE` (fractions of a pixel, no-break). **Across two tables the figures can still
        differ by ~2px** (each table's widest value is measured separately). A value too long for its row wraps in
        the value column and the figure stays in the mark column.
        ⛔ **THE PILLS END FLUSH WITH THE LABEL BECAUSE THE PAD IS MEASURED.** The estimated pad ends the column 9-19px short at
        one stretch scale and wraps a value at another (glyph advances under the label's hinting). `SubjectDrawerController.
        _flush_markup` lays each `[table=` of the markup out in an unseen, unwrapped scratch `RichTextLabel` wearing the real
        label's fonts, reads its true width, and folds `label width - FLUSH_MARGIN_PX - measured` into the pad
        (`Context.fill_correction`) before the one write: no extra frame, no second write. A width of 0 (nothing laid out)
        or one more than `FLUSH_MAX_CORRECTION_PX` from the target (a table the REAL label wraps, which an unwrapped scratch
        cannot describe) leaves the estimate alone. Measured ends 3-4px short of the label (was 9-19).
        ⛔ **THE LAND CARD'S ROWS ARE ONE DOOR BLOCK, THEN THE FACTS.** Every door row (deposits, roads, tile branches,
        Foraging with its plants and rung rows) comes first and contiguous, so the work pills form one column; Grazing sits
        directly under them; a dashed rule (`BREAKDOWN_DIVIDER_LINE`) ends the block and the land facts follow. The
        grouping is `SubjectDrawerController._regroup_land_lines`, the producer's last step, which moves the line-index
        keyed `Context` maps with the lines. The rule splits the card into two tables, so the door block and the facts
        have separate key widths. Guards: `work_strip._user_card_order_claims`, `tile_branches._row_order_claims`.
        ⛔ **A TABLE'S VALUE COLUMN IS AS WIDE AS ITS WIDEST VALUE, MARKED OR NOT.** The pad widens only the widest MARKED
        value, so an unmarked value wider than the room the marked rows leave (the 12-cell `Height` meter on tile 38,16)
        made key + value + mark column wider than the label: the table overflowed, the key wrapped, and the card fell back
        to the inline marks. `DetailFormat._split_wide_rows` lifts such a row (measured by the host through
        `Context.measure_width`, since a meter's glyphs are art the font advances do not describe) out into a `[table=2]` of
        its own between two halves of the `[table=3]`; each piece pads its OWN widest marked value (`FILL_PIECE`), so every
        piece's pills end at the label's edge. `_pad_keys` pins every key cell of the run to the run's widest key, measured
        (`Context.pad_unit` / `fine_pad_unit` are the host's measured widths of the pad glyphs: the estimated unit came out
        15% short in a key cell), so keys do not wrap and values and bars keep one x across the pieces. A half left empty
        is dropped. **Height and Sacred site are each ONE drawn bar**
        (`MeterBarArt`, a rounded track `METER_BAR_LENGTH_PX` long, height `METER_BAR_HEIGHT_PER_CAP` of the row font's cap
        height, a continuous fill from the left, shown as an inline `[img]` registered like `DoorChipArt`), the text AFTER it.
        Height fills `relative_height / HEIGHT_VALUE_MAX` in `INK` (`DetailFormat.height_run`); Sacred site fills its
        weight, split into dead / gatherings / monument stretches by largest remainder at pixel resolution (each stocked
        source keeps `SACRED_SOURCE_MIN_PX`), the word from the 5-step. Both rows are `ctx.value_runs`. Where the room beside a
        key is short (a 294px label), the words of Sacred site wrap under the bar. The pad correction measures only tables that carry a door mark. `SubjectDrawerController._layout_width` keeps the
        layout it has when the label grows by no more than a scrollbar (the bar appearing and vanishing re-laid the card
        out forever); the pad correction measures only `[table=3]` pieces. Guard: `work_strip._user_card_columns` renders
        the reported tile at docks 500/470/460/440 and asserts no inline fallback, fit, one key width, one pill width and
        flush ends; with the split disabled the 440 case fails. The second reported tile (44,25: a trail road, the rivers,
        a Height bar beside the wide `Sacred site` key) runs the same claims at docks 500 down to 320 plus: the Road row
        has no second line and its hover opens with the loss sentence, the Height row is as tall as one line, the crew
        count is inside the Foraging mark in a smaller font, the figure is at least the cap height, the texture has no outline or fill, hovering a door row washes it and lights its mark, and the cursor over door rows is the pointing hand.
        **The column is also CHECKED AFTER THE RENDER, and the scale is the stretch's.** The table has a
        minimum width of its own, so `SubjectDrawerController._verify_mark_column` reads the label's laid-out
        `get_content_width()` after the markup is written and, if it exceeds the label's width, re-renders ONCE with every
        mark inline after its value (`fill_width` 0: a two-column table that wraps instead of clipping the count). The wait
        restarts whenever a markup is written meanwhile (`_markup_serial`: the scrollbar appearing re-renders at a narrower
        width, and a reading taken against the old width reported an overflow that was never there), and a content width of 0
        is an unlaid-out label, not an overflow. In the inline shape `DOOR_MARK_INLINE_GAP` (a no-break space then a plain one,
        so the mark can wrap to the next line rather than force an overflow) separates the value from its mark, never flush.
        ⛔ **THE SHAPE DECISION SURVIVES A RESTATE.** The lines recompose on every snapshot, and resetting the choice there
        made every End Turn render the three-column table, find a frame later that it overflowed, and re-render inline (a
        different height the drawer then re-fitted): the card visibly vanished and redrew. `_marks_inline` is now keyed on
        the tile AND the digit-stripped shape of its rows (`_land_tile_key`, so a number changing never re-decides it and a
        row appearing does) and on the label width it was decided at (`_marks_inline_width`); it is re-decided only for
        that or a width that moved by more than a scrollbar's own (`_scrollbar_width`, so the bar appearing cannot flip the
        shape back and forth). `_apply_land_markup` is re-entrancy guarded. `Context.fill_scale` is
        `viewport.get_final_transform() * label.get_global_transform_with_canvas()`:
        the label's canvas transform alone is always 1.0, and the stretch scale (a fullscreen window) is what the device-pixel
        hinting depends on. Guarded by `chapters/work_strip.gd` `_mark_column_never_clipped` (a scrolling drawer and stretch
        scales above 1: content width fits the label and the Foraging count is in the parsed text), `_door_chip_widths`
        (the reported ~420px card and wider hold the column shape and end within `CHIP_FLUSH_SLACK` of the label; the forced
        inline fallback carries its gap) and `chapters/tile_panel.gd`'s `tile_panel_no_flash` (a same-tile restate writes the
        land markup at most once and moves neither the shape nor the drawer's height).
      - **THE STANDING SUMMARY IS THE ROW'S**: the crew on that mark (every player band summed,
        pending-aware; the deposit rows' `HudDepositVocab.crew_mark`), the `⚠` of an over-take beside it, and on the row's HOVER
        the summary's text line, its `note`, its `muted_note` and its tooltip, in that order, after any
        sentence the row already registers. They come from the same `_standing_summary_model` call the
        retired button made. A tile branch the site term refuses stays a readout whose hover is the
        refusal (`HudTileVocab.refusal_hover`: the short reason, then the long one).
      - **THE TILE BRANCH STEP CARD** (Monument / Storage pit) is reached row → build sheet or store page → the work-strip
        ladder chip (`DrawerComposeController._mount_tile_strip`), the same chip the Work tab's tile row wears
        (`BandPanelController.tile_strip_row`, `RungCardController.open_tile_track`).
    - **The builders were NOT reparented — they were PARAMETERISED.** `_build_forage_assign_controls(
      tile_info, target)` / `_build_herd_assign_controls(herd, target)` take an explicit target
      container, because reparenting a `%Name` node silently clears `unique_name_in_owner` and breaks
      every lookup in the owner script (`PanelCard`'s contract note). Every rebuild path (stepper
      tick, policy click, band-picker change) re-runs the same builder against the same target, so the
      compose state members (`_forage_assign_*` / `_hunt_assign_*` and the autofill one-shots) are
      untouched — the sheet is a different HOST, not a different state model. **Gate-reason lines
      travel WITH the picker**: they explain the greyed buttons, so they belong beside them.
    - ⛔ **EXTEND-PEN LEFT THE DRAWER** (`docs/plan_standing_upkeep.md` §4.9 item 12c). The dead claim,
      verbatim: *"Extend-pen stays in the DRAWER. It is a one-click standing action on a built pen, not
      a compose flow; hiding it behind a sheet you must open first would be worse. So
      `_build_herd_drawer_actions` renders it (or the "Fencing N%" badge) directly."* The second
      sentence was true and was never the whole reason — reported from play, the button produced a
      **declared build**, making it the one build in the game declared from somewhere other
      than the work tab. It is a `⌃` on the work row's standing-rung mark now, and it opens a PRICE
      rather than committing on the click, a ring drawing `animal:pen`'s own hurdle pile since §2.7.
      **The `Fencing N%` badge retired outright** — the Work row dates and stops the ring.
      `band-city-panel.md` → "`extend_pen` is declared from the standing-rung mark" has the whole of
      it, the `has_track`-is-false mechanism included.
    - **The standing summary reuses `SourceForecast.source_yield_readout` — it never recomputes a rate.**
      `♻ 3 foragers · +2.74 /turn`, policy glyph from `FoodIcons.for_policy`, and the SAME two
      INDEPENDENT flags a Band-panel Current-actions row wears: the ⚠ overdraw (ecological, the
      sim-answered `overdraws`) and the `· only N of M working` overstaff note (labor). `has_yield` is
      the one key the readout needs that is not on the wire assignment, so it is set locally; every
      number comes off the assignment the sim sent. Unstaffed → no second line, just the label.
    - **LIFECYCLE.** Opens on the drawer button; one sheet at a time. Closes on commit, the `✕`, a
      catcher click, `Esc`, a **selection change** (`show_*_selection` / `_select_roster_occupant` /
      `_on_land_row_selected` / `clear_selection`) or a **targeting flow starting** (`_on_move_band_
      pressed` / `_on_send_expedition_pressed` — a sheet floating
      over the map while the player is asked to click a hex is a trap). **A SNAPSHOT MUST NOT CLOSE
      IT** — `reapply_selection` runs every turn and closing would make the sheet unusable under
      autoplay; `_refresh_compose_sheet` (called from `_render_subject_drawer`, the snapshot
      chokepoint, and again from `update_band_alerts` so a staffing change lands too) re-renders it
      IN PLACE and closes only when the composed subject is actually gone. `close_compose_sheet` is
      idempotent, and `ComposeSheet.closed` is what clears `_compose_kind`/`_compose_subject`, so the
      two can never disagree about whether a sheet is open.
    - **ESC PRECEDENCE.** `Hud.is_compose_sheet_open()` is checked BEFORE `is_targeting_active()` —
      the sheet is the innermost surface. The chain is `Main.escape_claimant(pause_open,
      compose_open, targeting, work_inspector_open, knowledge_detail_open)`, a pure static extracted
      so the ORDER is assertable without standing up the app scene; `Main._unhandled_input` matches
      on its answer. **The fourth term is the Band panel's work-inspector dialog**
      (`docs/plan_standing_upkeep.md` §4.9 item 12d), which sits behind targeting and ahead of the
      pause menu: it is the OUTERMOST working surface of the three — the sheet is transient and
      modal, targeting is a question the client has asked and is waiting on, and this one is still
      there afterwards, so it yields. **The fifth is the knowledge screen's open READING**
      (`knowledge-panel.md`), which claims the key only while a reading is open and never merely
      because the screen is.
    - **Nothing is re-derived.** Every yield, forecast, ceiling and gate reason comes from the same
      call it came from when the block lived in the drawer, and the work range gate / herd
      local-vs-expedition branch still read the **selected band's** position, explicitly threaded.
  - `_selected_subject` (`SUBJECT_LAND|UNIT|HERD`) says which KIND of row is lit;
    `_selected_unit`/`_selected_herd` stay authoritative for WHICH. **The auto-select rule is
    unchanged plus a land fallback**: first roster unit → else first herd → else the land — but it
    fires **only where the player has not already chosen on THIS hex**. `_subject_choice_tile`
    (set by `_select_roster_occupant` and the land-row click, `(-1,-1)` = never) is what tells a
    fresh hex from a decided one: choosing the LAND row clears both occupant dicts, so without it
    the per-snapshot `reapply_selection("tile", …)` re-ran the default and **stole the selection
    back to the first band**, making the land unselectable on any occupied hex. A new hex has
    different coords, so the default is preserved exactly. **This guard is only half the fix** — it
    covers the `reapply_selection("tile", …)` path, which on an occupied hex is only ever reached
    because the land row also clears MapView's own occupant selection (see `%SubjectList`). Guarded
    by ui_preview `tile_panel_land_sticky`, which drives the REAL path — it instances MapView, wires
    the two signals Main wires, clicks the hex, clicks the land row and feeds back whatever
    `refresh_selection_payload` answers (never a hardcoded `"tile"`, which would assert a path the
    bug cannot reach). Verified to FAIL with MapView's `"land"` branch removed.
  - Each occupant row is a `Button` hosting a mouse-transparent
  HBox — a selection accent, a **vitality dot**, name, size, and (bands) an
  activity glyph; a **wildlife** row reads **species + its STAFFING** — the hunters on the herd in
  the same `<count> <activity mark>` form the land row uses (`<deer> Red Deer   1 <hunt>`, twin of
  `<site> Savanna   2 <forage>`; both marks are bundled art since issue #249 — see "The TRAILING mark is
  the same story one slot over" below),
  with the unworked-but-huntable form `0 <hunt>` and *no* meta or mark at all on a non-huntable herd. The
  **size class** moved into the herd drawer's first row (`Size: Big game`) because the row's one
  meta slot now belongs to the count — but a **predator reads `Size: Big predator`, not `Big game`**
  (a carnivore is a hunter, not quarry; `DetailFormat` branches the `"%s game"`/`"%s predator"` format
  AND the wild-ceiling hint `Wild game`/`Wild predator — hunt only` on `is_predator`, the same
  `prey_sense_radius > 0` signal the prey-sense ring keys on — Predators Phase 1a). **A detail row never restates what its
  roster row already shows** (the same rule the Band/City panel header follows). The roster
  row IS the identity line — name + size/staffing — so every drawer dropped
  the rows that echoed it: band → `Unit` + `Size`; herd → `Herd` / `Species`
  (the name appeared three times); expedition → `Unit` + `Party` (`Party`
  printed the same `size` field the row's meta shows). **THE FAUNA ID IS A DATABASE KEY AND IS
  NEVER RENDERED** (`game_fowl_27` means nothing to a player and crowded out the two things that
  do). It briefly rode the row as a dim meta on the theory that the command feed named herds by
  it — the right fix was to stop the FEED leaking it (a launch handler notes `fauna_label`, the
  species, while the command line keeps `fauna_id`), not to teach the player the key. It stays
  **data**: the row's `pressed` bind and every `assign_labor` / `tame` address
  the herd by it. Renders of it elsewhere are **fallbacks only**
  (`SourceForecast.herd_display_name` / `_herd_label_for_id` reach for `id` only when species AND label are
  both missing) — never the normal path.
  **AND THERE IS A FOURTH CASE, which is the one that actually leaked** (issue #378): not a herd
  whose strings are empty, but **no herd dict at all**. `_herd_label_for_id`'s three tiers — the tile
  roster, the selected herd, the snapshot herd list — every one of them needs the herd to be in a live
  array, and a **raiding party's own quarry is guaranteed to leave all three**: herd telemetry is
  fog-gated to hexes lit *right now*, a detached party is deliberately not a vision source
  (`visibility_systems.rs`, `Without<Expedition>`), and local extinction prunes the herd outright. So a
  party outlives every array that could name its target, and the Parties zone rendered
  `game_boar_88` — a row beside two healthy ones reading `Wild Boar`.
  The fix is on the wire, not a fourth client tier over the same dead arrays: the sim resolves the
  species at launch, where the herd is in the registry by construction, and carries it on the party as
  **`expeditionTargetSpecies`**. `_herd_label_for_id` consults the party's own declared name
  (`HudBandLaborState.expedition_target_label`) **last** — while the herd is visible the live telemetry
  is the better answer, since the party's copy is a launch-time snapshot. That accessor is a pure
  filter over `_player_expeditions`, **not a name cache**: the parties array is replaced wholesale each
  snapshot, so it can only answer for a herd some live party is hunting now.
  The target's live `(x, y)` still comes from the herd list and is still absent here — that is a
  separate statement. What's left in a drawer is only what the row can't show — herd: Size / Herd (the stock pair, with
  its ecology phase riding it — see `herd-readouts.md`) / Husbandry / Corral; expedition: Mission / Target / Phase / Carried /
  Collapse / Position. **A herd states NO `Position`**: `herd_summary_lines` renders in this drawer and
  nowhere else, and the card's own `TILE (x, y)` header sits two rows above it, so the row was the
  same coordinate pair twice on one card. Its `Next waypoint` is a different fact — where the herd
  is HEADING — and stays. The expedition's `Position` is NOT the same row: a party is somewhere
  other than the tile whose card you are reading. **The expedition's `Phase` keeps its WORDS** — the compact
  Active-expeditions row is where the glyph vocabulary belongs; the drawer IS the disclosure. **It
  has no `Policy` or `Orders` row**. In the drawer,
  `%OccupantDetail` is the selected occupant's
  **detail** for **herds/expeditions** (`_herd_summary_lines` +
  `%HerdAssignControls`; expedition → `_build_expedition_panel` into
  `%AllocationPanel`). **Player-band detail relocated into
  the dockable `BandCityPanel`** (see **Band/City dockable panel** below): the list
  still lists the band, but its summary + labor allocation render in the panel — the drawer
  renders the one-line `BAND_PANEL_POINTER_TEXT` pointer instead, since an empty drawer is now
  VISIBLE furniture and would read as a rendering fault. **The band's VERB ROW stays here beside that
  pointer** (`_build_band_verb_actions` / `_make_band_verb_row`, `docs/plan_tile_panel_layout.md`
  §18, issue #529) — the band's orders are MAP actions and the player is already on the map with this
  hex open, so crossing to another panel to give them is the wrong shape. See "THE BAND DRAWER'S VERB
  ROW" below. `Clear all` is deliberately NOT here — returning every worker to idle is a heavier action
  that belongs beside the labor allocation it clears. `BandCityPanel` and
  `_build_allocation_sections` are untouched. Selecting a row (`_on_roster_row_selected`) re-homes the
  selection and emits `roster_occupant_selected(kind, id)`; **Main forwards it to
  `MapView.select_occupant`, which moves the map selection ring** (sets
  `selected_unit_id`/`selected_herd_id`) with no hex click. A fresh tile click
  auto-selects the first occupant through the same path. The **vitality dot is
  unified** across map/roster/drawer: a band's dot uses `BandFoodStatus.color_for_turns`
  (`turns_of_food` → green/amber/red), a herd's uses `_ecology_tier_color`
  (`ecology_phase` → thriving green / stressed amber / collapsing red), sharing the
  exact `HudStyle` HEALTHY/WARN/DANGER constants. Non-player bands list with a neutral
  dot and no allocation panel (their larder/orders aren't ours to see). (The Tile card
  has no camp action — the `found_camp` command was removed end-to-end.)


## THE BAND DRAWER'S VERB ROW, AND THE VERB SHEET UNDER IT (issue #529)

A selected PLAYER band's drawer offers the same four verbs the Band panel's action bar registers —
Move, Scout, Trade, Split — built from **`HudComposeVocab.BAND_VERBS`**, in the same order, with
the same face (`BandCityPanel.make_icon_button`, public and `static` so the no-dock host needs no panel
instance), the same `enabled` predicate (`BandPanelController.verb_enabled`) and the same dispatch
(`dispatch_verb`). It replaced the single `Move` button that stood here.

- **The row acts on THIS row's band** — the one picked in the list, re-read live from the roster —
  which is the whole point on a hex carrying several. `ui_preview`'s tile-panel chapter asserts both
  hosts carry the five ids in order and that Move targets the list-selected band, never the faction
  default.
- **Both hosts build it through `_make_band_verb_row`**: the docked path beside the panel pointer, and
  the no-panel fallback under the stacked zones.
- **Each button carries `HudWidgets.VERB_BUTTON_META`** (the verb's registry id) — the faces are art or
  a glyph and are never matched on.

**A pending verb's sheet mounts in the drawer of the band it is FOR** (`_mount_verb_form`), under that
band's verb row — and only there: `_verb_form_matches` requires the selected unit to BE the verb's
band, so another band on the same hex, the hex's land or its herds never show it. Pressing a sheet verb
selects the band on its own hex (`BandPanelController._select_band_on_map`), so the sheet opens where
it was asked for. `render_subject_drawer` detaches the previous sheet FIRST, synchronously
(`BandPanelController.detach_verb_form`), because every branch clears or hides `%AllocationPanel` and
the sheet may hold a focused cargo field whose `focus_exited` must land inside the teardown window. A
branch that HID the host leaves the previous subject's content parented under it, so the mount clears
the host before showing it again.

- **The sheet's target is a map click that selects nothing** (`targeting.md` → "THE BAND VERBS' TARGET
  IS THE LAST STEP"), so the drawer keeps showing the band and its sheet — send drawn armed — while the
  player picks, and the commit closes the sheet under the same selection.
- **The Band panel's subject stays on the sender** while a verb is pending for it
  (`BandPanelController.holds_panel_subject`), so another band selected on the hex does not take the
  panel.
- **The sheet drops when the selection leaves its hex.** `HudLayer`'s `show_tile_selection` /
  `show_unit_selection` / `show_herd_selection` / `clear_selection` call
  `BandPanelController.note_selection_tile` before rendering; a verb whose anchor differs is closed and
  its armed pick with it. The per-snapshot restate (`reapply_selection`) does not call it.

## A DISABLED CONTROL SAYS WHY

**Every greyed control's hover names the reason it is greyed, in plain words, and what to do** —
`No free workers — take someone off a work row to scout.` A greyed face whose hover only names the
control reads as a bug. One clause per failed condition, each on its own line, all of them leading
the hover with the control's ordinary tooltip after (`HudWidgets.disabled_tooltip`; the separator is
`HudWorkVocab.DISABLED_REASON_SEPARATOR`). An enabled control keeps its ordinary tooltip unchanged.

- **The reason comes from the gate that greys the control, never from a second test.** The band verbs
  ask `BandPanelController.verb_block_reasons`, and `verb_enabled` is that list being empty;
  `verb_tooltip` composes the hover for both the drawer's verb row and the panel's action bar. The
  queue arrows and cargo steppers take a `blocked_reason` whose emptiness IS the enabled state. (The work
  row's crew `+` and the compose sheets' crew `+` that used to carry one are retired with the crew stepper,
  #871: the crew is the sim's and the Max stepper is bounded only by the band's working-age people.)
- **The panel's action bar carries a live hover.** `BandCityPanel.register_action` takes an optional
  `live_tooltip` Callable re-asked wherever `enabled` is (`refresh_actions`), because the reason moves
  with the band the predicate reads. It changes text only, never geometry.
- **The shared stepper explains both buttons.** `HudWidgets.add_stepper_controls` hovers a greyed `−`
  with `STEPPER_MINUS_AT_ZERO_REASON` on its own and a greyed `+` with the caller's
  `plus_blocked_reason`; `build_party_stepper_row` defaults that to `PARTY_AT_MAX_REASON` and the split
  sheet passes `SPLIT_AT_MAX_REASON`. A caller that greys a `+` without a reason leaves it silent.
- **Godot shows a tooltip on a disabled `Button`** — the face still takes the pointer. `ui_preview`'s
  tile-panel chapter (`_assert_greyed_verbs_say_why`) hovers a greyed Scout through the real input
  pass and reads the engine's tooltip popup back. That hover has to run the clock: the harness
  freezes `Engine.time_scale`, and the viewport's tooltip delay is a scaled timer that never fires at
  `0`.

## ⛔ THE DRAWER FIT MEASURES AFTER THE FRAME'S SORT, NEVER BEFORE IT

Reported from play: stepping the Split sheet's workers 4 → 5 grew the tile card a band of empty space
under its last line. **The mechanism:** an OS click lands in the frame's INPUT step, so the sheet
rebuild it triggers adds fresh wrapping Labels (`alloc_hint_label`) that have no width until the
END-of-frame container sort. `fit_subject_drawer` resumed on that same frame's `process_frame` —
which fires BEFORE the deferred flush — and read the body one word per line (≈1600px against a real
574), then sized the drawer's scroll to `min(that, the dock's room)`. The settle that followed arrived
as a second request while the fit was in flight, which the fit DROPPED, so whether the card ever came
back depended on frame timing.

- **The fit now awaits `process_frame` AND THEN `RenderingServer.frame_pre_draw`**, which fires after
  the flush: every Label added that frame has its width and its real height when it is read.
- **A request mid-flight is folded in, not dropped** — the measurement is taken after it, and a FORCED
  one (the dock's room moved) keeps its force (`_subject_fit_force_requested`).
- **A harness click cannot reproduce the race** (`push_input` runs from the PROCESS step, so the sort
  already happened). `band_panel_preview._assert_drawer_fit_survives_an_unsettled_rebuild` stages it
  exactly — a callback connected to `process_frame` ahead of the fit's own wait adds a wrapping
  sentence in the frame the fit resumes in — and asserts the drawer is NEVER sized past its settled
  body, not for a frame (the old fit sized it 707 over a 574 body).
  `_assert_split_card_fits_through_stepper` also walks the stepper up and down by real clicks and
  checks card height = its combined minimum and drawer = its body after every press.
- Every band verb's sheet mounts in this one drawer (`_mount_verb_form`), so the one fit covers them
  all.

## The roster row's leading MARK is a node, and the patch path must SWAP it (issue #439)

A land / herd row used to fuse its glyph into the name (`_roster_name_label("%s %s" % [glyph, name])`).
It cannot, now that the mark is bundled art: a texture does not live inside a `Label.text`. The mark is
therefore its own child ahead of the name, built by **`HudWidgets.build_marker_icon`** (the one builder
every HUD text surface shares — see `hud-modules.md` for what it is and why it is a `TextureRect`), and
the name label carries the name ALONE so the meta beside it goes on absorbing the row's slack.
**A COUNT IS NEVER CLIPPED; ON A COUNT ROW THE NAME GIVES.** The LAND row's meta (the module label, which the
drawer states in full) is the row's expendable half: `_roster_meta_label` is `SIZE_EXPAND_FILL`, clipped, ellipsised.
The band, herd and army rows carry a number, so they build the pair the other way round: `_elastic_name_label`
(expand-fill, clipped, ellipsis) and `_fixed_count_label` (shrink-end, no clip, so its minimum width is its text and
follows an in-place `_set_row_meta` from "9" to "11"). The band row's hover leads with the full `Band, People` name
(`_band_row_tooltip`), then the settlement-stage label.

**THE TRAP IS THE IN-PLACE PATCH PATH.** These rows are patched rather than rebuilt (`_set_row_name` /
`_store_row_refs` / `button.get_meta`), and the mark is a **`TextureRect` when the subject has bundled
art and a glyph `Label` when it does not** — a distinction a row can cross between restates: a tile
gains or loses a food module, a herd's label resolves to a species the client has no art for. Writing
`.text` to a `TextureRect` is a **silent no-op**, so a patch that only wrote to the existing node would
leave a stale mark beside a freshly-patched name, which is the exact staleness the patch path exists to
avoid. `_set_row_icon` therefore patches the one property when the kind is unchanged and **swaps the
node at its own child index** when it flips, re-stashing it on the button — so the common case stays
rebuild-free and the flip is still correct.

**THE GLYPH FALLBACK'S INK IS APPLIED, NOT INHERITED, AND BOTH PATHS OWE IT.** Fusing the glyph into
the name label used to give it that label's `font_color` for free; as its own bare `Label` it inherits
nothing (this client applies no `Theme`), so a glyph nobody colours renders at Godot's stock
near-white — brighter than the `INK_DIM` name beside it and no longer dimming or brightening with the
row. The pair is decided in ONE place, `_roster_row_ink(selected)`, which `_roster_name_label` /
`_set_row_name` and `_row_icon` / `_set_row_icon` all read, so the mark and the name cannot disagree
about how lit the row is. **`_set_row_icon` re-applies it on the patch path**, not only at build time:
a row's lit state changes without the row being rebuilt — that is what the patch path is FOR — so a
mark coloured only at birth keeps its original ink while the name moves. Art takes no colour: a marker
sprite is drawn untinted (`hud-modules.md` → `build_marker_icon`). `ui_preview`'s `tile_panel` chapter
holds both halves on the frame `tile_panel_stage_glyph_lit`, as claims about the colours the two labels
actually RESOLVE (`get_theme_color`, which answers the stock default when no override is set — an "an
override is set" assertion would pass on the bug, which IS a missing override): a band standing on a
config-defined settlement stage renders the server's emoji, so it is dim while the land row is the lit
subject and bright once it is selected, and the selection change PATCHES rather than rebuilds. They
fail DISJOINTLY — dropping the build-time colour fails only the unlit one, dropping the patch-path
re-apply only the lit one.

⛔ **THE CLAIM USED TO RIDE THE LAND ROW'S NEUTRAL `◈`, AND THAT MARK IS GONE.** A module-less land row
wears **no symbol**: the `◈` was never a site, it was the ABSENCE of one, drawn beside a meta that
already reads `No forage`, so the row stated "nothing here" twice and one of the two was a mark the
player had no way to read. What did NOT go with it is the mark NODE — an empty glyph still builds a
`Label` at `ROSTER_ROW_ICON_BOX`, so the biome name keeps its column instead of sliding a box left on
ground that offers nothing, and `tile_panel_no_forage` asserts both halves (no symbol, and the slot
still at the box's width) because no frame can hold either. The mark COLUMN itself is claimed one
restate later, where a marked band row and the module-less land row are on screen together and their
two names must start at the same x.

`row_icon` is deliberately **not** the `glyph_label` meta slot: that is the row's TRAILING activity
mark, a different question in a different place, and folding them would make one meta key mean two
things.

### The BAND row's leading mark is its SETTLEMENT STAGE, and a PARTY's is its MISSION

The band row was the one subject row with no leading mark at all — a dot, a name and a size — so
nothing on it said *band* rather than some other kind of subject, and it broke the one-column-of-marks
rule the land and wildlife rows keep. It now leads with the settlement stage, resolved **sprite-first
then emoji** (`_band_row_sprite` → `StageSprites.for_stage(settlement_stage_id)`, else
`_band_row_glyph` → the server's `settlement_stage_icon`). That is the SAME pair, in the same order,
that `BandMarkerRenderer._draw_band_token` and the band/city panel header resolve, so one band wears
one stage mark at every scale. The sprite miss is load-bearing rather than defensive:
`settlement_stage_config.json` is user-editable, so a game can define rungs past the three bundled
ones and those keep rendering their configured emoji. On the map that order is load-bearing for a
second reason — the token's empty-glyph branch returns early, so a sprite-mapped stage whose glyph
happened to be blank would draw a placeholder square; nothing short-circuits on the row, and the two
surfaces stay in the same order so they cannot drift apart.

**A DETACHED PARTY TAKES NO STAGE MARK.** A party is not a settlement and must not read as one — the
map says so by returning early on `is_expedition` before any stage glyph is reached — so the row wears
its MISSION's mark instead (`HudFormat.expedition_mission_glyph`: ⚑ scout, 📦 trade,
the scout flag for an absent or unrecognised mission). That resolver is the one place the
`PANEL_EXPEDITION_*_GLYPH` constants are chosen between, so a party's subject row, its Active-expeditions
row and its map marker cannot name the same mission three different marks. Parties genuinely reach this
row: `_assemble_roster` lists your OWN units even on an unseen hex precisely because a scouting party
routinely stands on ground it cannot see, and the selected-subject append puts a party on the roster
whenever one is picked.

**IT NEEDS NO NEW ROW-KEY FLAG.** The mark is on EVERY band row, so it is not an optional child, and
the only thing that varies — art vs emoji — is the node-kind flip `_set_row_icon` already swaps in
place (the same trap, one row kind over). `ui_preview`'s `tile_panel` chapter carries the claims on the
existing patch-path block: that a band row leads with **that stage's own texture** (compared against
`StageSprites.for_stage`, since a `TextureRect` holding the wrong art is still a `TextureRect`), that a
stage with no bundled art swaps the node for the server's emoji `Label`, and that it swaps back — both
directions, since only one of them is the branch `_set_row_icon` tests first.

### The TRAILING mark is the same story one slot over, and ALL THREE row kinds share it (issue #249)

The activity glyphs (`HudSelectionVocab.ACTIVITY_GLYPHS`) went the same way the leading marks did:
`forage` / `hunt` / `scout` resolve bundled art through **`ACTIVITY_MARKS`**, a SECOND table beside
the glyphs rather than a widening of them — `TurnOrb.KIND_ICON_SPRITE`'s shape, and for the same
reason, that `_activity_glyph` answers in Strings and its callers want a glyph.

**THE LAND ROW AND THE HERD ROW ROUTE THROUGH IT TOO, and that is the point.** Their staffing metas
used to be `"%d %s"` — the count and the activity emoji welded into one `Label`, which a texture
cannot live inside. `LAND_META_WORKERS_FORMAT` / `HERD_META_WORKERS_FORMAT` are the COUNT alone now
and the mark is its own trailing node, so `2 <forage>` on a hex, `1 <hunt>` on a herd and a band's own
activity are one column of drawn marks down the subject list. Splitting only the band row would have
left a drawn sprig beside an emoji bow two rows under it, which is the *half a set* failure
`sprites-widgets.md` → "`HudSprites` keys the ACTIVITY" exists to name.

### THE `<count> <mark>` PAIR IS THE CARD'S BAND-INDEPENDENT LEVEL, AND A WORKING BORROWED IT

⛔ **`_forage_workers_on_tile` AND `_hunt_workers_on_herd` SUM ACROSS EVERY PLAYER BAND**, so the
land row's meta and the herd row's state what the FACTION has on that source rather than what the
band the player happens to have picked has. That is not incidental: it is what makes the pair the
*minimal* reading of a source — true whichever subject is selected, and on the one surface whose
subject is the ground. The band-specific reading is the Work board's own rosters, which take the
panel band's crew and add its bill.

**A WORKING'S ROWS NOW READ THE SAME WAY** (issue #650). Ray asked for the tile to say a deposit was
being worked *"the same [as] we do for forage sites"*, and the mechanism he meant is this pair;
`SubjectDrawerController._cutters_on_working` is `_forage_workers_on_tile` for a `(tile, material)`
working, and `HudDepositVocab.crew_mark` hands that count to the row's mark. It rides the per-MATERIAL
detail row rather than this roster row, because a hex carries up to two workings and a roster row has
exactly one meta and one mark — collapsing a wood crew and a stone crew into one is the very
distinction the `material` field exists to make. Full spec in `extraction-workings.md` → "THE CREW
CLAUSE IS THE TILE'S ONLY ACTIVITY INDICATION".

⛔ **ON THE CARD THE WORKING'S MARK IS THE `workers` FIGURE, NOT THE `⚒` GLYPH.** The row is a door, and
every door ends in the workers mark (see "THE LAND CARD'S ROWS ARE THE DOORS"), drawn as an inline
`[img]` in the table's third column, since a `Key: value` detail line has no node to swap. The map's
source badge keeps `HudSelectionVocab.SOURCE_CREW_MARK` (`⚒`, `overlay-channels.md`); the two state
the same count, so one hex cannot say `⚒4` under its marker and a different number on its card.

**THE PATCH PATH OWES THE SAME NODE SWAP, and a row crosses the line by doing its job.**
`_set_row_activity_mark` is `_set_row_icon`'s twin: the mark is a `TextureRect` while a band forages
and a glyph `Label` the turn its crew goes IDLE. Writing `.text` to a `TextureRect` is a silent
no-op, so same kind ⇒ patch the property, different kind ⇒ swap the node at its own index and
re-stash it.

⛔ **`idle` IS THE ANCHOR, AND IT IS THE ONLY PERMANENT ONE.** It is `·`, a tinted symbolic glyph
that #249's rule keeps as text forever, so the flip stays reachable for good — every other activity
in `ACTIVITY_MARKS` is drawn. This was first written against `warrior` as "the activity with no
art", and `ui_preview`'s assertion built on that anchor FAILED the moment `warrior.png` shipped
later in the same branch. An art-pending activity is a moving anchor; do not re-anchor on one.

**AN EMPTY ACTIVITY STILL GETS A NODE, at a zero box.** A hex can BECOME a gathering site between
restates while its row is PATCHED rather than rebuilt — the land row's key is `["land"]` and carries
no such flag — so a slot created only where a mark was wanted could never be filled in later. The
zero-width empty `Label` is what the swap has to work with, and it costs the row nothing while it is
empty.

⛔ **THE HERD ROW IS NOT THE SAME CASE, and the difference is its ROW KEY.** A herd's huntability
rides that key (`["herd", id, _herd_row_meta(h) != ""]`), so a herd becoming huntable is a
STRUCTURAL change that REBUILDS the list rather than patching it — `_update_herd_row`'s own doc says
as much. The always-present node still earns its place there (one builder, one shape for all three
row kinds), but do not read this paragraph as licence to drop that flag from the herd key: without
it a newly-huntable herd would patch in the drawn hunt mark and show NO count, `meta_label` being
stashed only when it existed at build time. **The box travels with
the text on the patch path** for the mirror reason: an activity that goes away must give its width
back, or an unstaffed row keeps a mark-sized hole.

**A FOREIGN band states `""`, not idle.** We cannot see what their people are doing, which is a
different claim from *nothing* — and a PLAYER band whose wire `activity` is blank is normalised to
idle in `_band_row_activity`, because `_activity_glyph` has always fallen back to the idle `·` and the
mark builder now reads `""` as *no mark at all*. Without that normalisation a player band would
silently lose its dot the moment the field came through empty.

**No frame can hold this claim** — both renderings are a perfectly ordinary row, and the stale one is
stale only against a tile that is not in the same picture. `ui_preview`'s `tile_panel` chapter asserts it
instead, on the same-tile restate block: one land row loses its `food_module` between two
`reapply_selection`s, with a precondition that the roster really PATCHED (identical child instance ids —
otherwise a rebuild would launder the bug) and the before/after classes read off `row_icon`.
Sabotage-verified: dropping the swap fails exactly that one assertion.


## ONE ROW PER LIVE METER, AND THE TURNS LEAD IT (issue #545)

`docs/plan_unit_costed_work.md` §11 put a rung's SIZE on the card — a rung declares a fixed size in
WORK UNITS, a crew produces work units per turn, and TURNS ARE THE OUTPUT — and it did it by adding
lines. A herd being tamed cost four:

```
Husbandry    Domesticating 0.3 / 100 work (0%)
             ≈308 turns at this crew
Keepers      1 — drawn from the band's Husbandry
Keeping      still being built — its own crew pays 0.7 work a turn, worth 1 builder
```

Reported from play: the last two could not be read. **Both existed to say *there is nothing to do
here*, and both said the same number twice** — one as a demand in hands, one as a rate in work — while
the reading a glance actually wants was buried on the second line. So the block is ONE row:

```
Husbandry   ≈308 turns (0%)      building — the turns LEAD, the meter is context
Husbandry   🐄 Domesticated 100% built
Husbandry   🐄 Domesticated 92% ⚠ built, and its keeping is short
```

**Both webs, identically, through ONE composer** — `DetailFormat.rung_row_value`, which the tile
card's `Cultivation` / `Field` rows and the herd drawer's `Husbandry` / `Corral` rows all render
through, so a rung's state cannot be worded one way on a patch and another on a herd. The plant side
reads `Cultivation ≈50 turns (0%)` / `🌾 Tended 100%` / `🌾 Tended 92% ⚠`.

- **THE WORK ABSOLUTES CAME OFF THE CARD.** `0.3 / 100 work` is what you read while COMPOSING a build,
  beside the stepper that moves it, so `DetailFormat.build_meter_value` stays and is now the compose
  sheet's alone. The card states the outcome; the sheet states the transaction.
- **THE PERCENTAGE STAYS ON A BUILT RUNG, and it is not decoration.** A completed meter sits exactly
  at its own cost, so `92%` is a rung that has ALREADY begun eroding — the one number on the card that
  shows it, and exactly what a glance should catch.
- **`built` IS THE ACHIEVEMENT FLAG, NEVER `progress >= 1`.** Fullness and achievement stay orthogonal
  (`SourceForecast.build_verb`'s own note): a patch at 92% is still tended AND is being repaired, so
  passing the meter as the fork would make a rung's LOSS and a rung's REPAIR one edge.
- **BOTH ROWS RENDER WHEN BOTH METERS ARE LIVE**, each labelled by its own rung and carrying its own
  state and its own hazard — `Cultivation 🌾 Tended 100%` over `Field ≈30 turns (12%)`, and
  `Husbandry 🐄 Domesticated 100%` over `Corral ≈6 turns (40%)`. A single merged row would silently
  drop either the rung you hold or the build in flight.
- **The rung row is gated on `built OR meter > 0 OR declared`**, which is what makes the declared-and-
  unmanned state renderable at a meter of ZERO (see the section below).
- **`your gear: −17 work off this job` SURVIVED as the one indented sub-row** (`build_gear_lines`,
  which is what `build_estimate_lines` became once the turn estimate moved into the row). It renders
  only above zero, is the only way a player can tell a tool is worth carrying to a garden and not to a
  farm, and was no part of the four-line block that made a rung unreadable. It is PER SOURCE, so it
  hangs off whichever meter a crew is actually filling.
- **THE `at this crew` TAIL WENT WITH THE SUB-ROW, and nothing is lost.** It existed because an
  indented estimate under a meter had to say whose answer it was; the row IS the crew's answer now, and
  the state and the count can no longer disagree because they are one string.

### THE ABSENCE OF A HAZARD IS THE ONLY SIGNAL THAT THINGS ARE FINE

That is what deleting the `Keeping:` row costs, and it is the rule everything above rests on: **a
failure state that renders bare reads as success.** It is the same trap as the unstaffed build one
section down, where a calm `0%` was taken for work in progress. So `rung_row_value` forks, and every
FAILURE state leads with `HudSelectionVocab.RUNG_HAZARD_GLYPH`:

| state | reads | why it is not the one above it |
|---|---|---|
| declared, nobody on its crew, nothing banked | `⚠ Not started — no builders assigned` | there is no meter to state — `0 / 50 (0%)` is that zero written three ways |
| **work banked, nobody on it, keeping COVERS it** | **`Held at 42%` — no mark, neutral ink** | **it is a decision, not a failure** (see below) |
| banked work on a rung that is NOT the one in flight | `Held at 42%`, or `⚠ Reverting 42%` when its keeping is short | the source's ONE countdown is about the OTHER rung |
| a crew on it banking exactly the ROT | `⚠ ∞ turns (42%)` | somebody IS on it and their turn is being wasted; the remedy is MORE of them |
| under the rot, staffed or not | `⚠ ∞ turns, losing ground (42%)` | the work already bought is going BACK — so it is RED, not amber |
| built, and the keeping pool is short | `🌾 Tended 92% ⚠` | the rung is HELD and slipping, which no build crew fixes |
| **the site's build crew is ON it and its own gate refuses** | **`⚠ Blocked 96% — your builders are held here`**, over an indented remedy | **the hands are staffed and STUCK** — see below |
| **part-built, nobody on it, and no build declared** | **`99% built · not being built`**, unmarked; **`⚠ 99% built · not being built, losing ground`** in red where `meterRotPerTurn > 0` | **nobody is on it at all**, so *Stalled* names the wrong situation — see below |

> #### ⛔ THE BLOCKED ROW NAMES THE CAUSE THE SIM PUBLISHES (§4.6b, §4.7)
>
> `BUILD_TURNS_QUEUE_BLOCKED` (`-4`) is the site's build crew standing on a declared build whose gate
> refuses — so the crew is spending its turns on a build that cannot advance. It is not the `Stalled`
> row: that one is a crew of nobody meeting a `-1`, where the wasted resource is the rung, and this one
> wastes the crew's whole turn.
>
> **The keeping shortfall is not a conjunct of any rung's `eligible`.** It reaches a build only
> *indirectly*, by suppressing regrowth until the stock drops under the floor — so staffing a keeping
> crew is not the remedy for a `-4` in general, and a blocked row that names only that leaves the
> player fixing the wrong thing.
>
> **`SourceForecast.build_blocked_reason` reads the sim's own `buildBlockedReason`**, a short cause key
> published by the one site that mints the sentinel.
> **The sim decides `eligible`, so the sim says why** — the client has
> its own `RungGates` machinery and re-deriving here would be a second producer of one verdict.
> `HudSelectionVocab.BUILD_BLOCKED_REASONS` owns the wording for every key  **plus a fallback**, on
> `SOW_REFUSAL_REASONS`' precedent: an unrecognised key states that the client cannot name the reason,
> because a blank line under a hazard mark is what this whole repair exists to delete.
>
> **`DetailFormat.build_blocked_lines` is the ONE producer**, and both surfaces that show a
> blocked build call it — this card and the Work row's tooltip, the date column having room for
> the headline alone.
>
> **THE `escapement` REASON CARRIES ITS DEPENDENCY AND ITS NUMBERS** (found in playtest: a Tame Wild
> Boar read `Blocked 3%` over *"Fewer animals here than you leave standing."* and the player could not
> tell why). The rung builds only while the crew is actually taking from the source, and the take room
> is `max(0, B - floor x K)`, so the sentence says both: `Builds only while you hunt it — 61 here, you
> leave 67 (50%) standing.` (plant: `…harvest it — 12 here, you leave 15 (50%) standing.`, from
> `BUILD_BLOCKED_ESCAPEMENT_*_FORMAT`). The figures are in the units the card's own stock row prints —
> a herd counts bodies (`Herd 61 / 133`), a patch is whole biomass — the middle one is
> `ceil(floor x ceiling)`, and the percent is the floor of the assignment working the source
> (`HudBandLaborState.working_floor_hunt` / `_forage`; the Work row passes its model's floor). They
> are composed in `DetailFormat.escapement_reason_numbers`, threaded through `build_blocked_lines`'
> `leave_floor`; a caller with no floor (or a source with no ceiling) gets the numberless
> `BUILD_BLOCKED_ESCAPEMENT_HERD` / `_PLANT` sentences, which keep the dependency. **The sentence is
> still ONE sentence, but with the figures it wraps to two lines on the tile card's ~245px column** —
> the one-line budget the cut remedy bought is spent on the numbers.
>
> **`predators_ate_growth` IS THE SECOND ESCAPEMENT-SHAPED CAUSE** (animal Tame only, same
> `buildBlockedReason` path). Each turn the herd regrows, a predator pack eats that growth, and THEN
> the Tame gate looks for take room, so a herd can be refused while standing above the player's own
> floor — the escapement sentence would then blame a floor that was not the cause. The sentence names
> the predator and quotes the same two figures (no percent): `Grey Wolf Pack ate this turn's growth —
> 61 here, you leave 67 standing.` Without reachable numbers: `… ate this turn's growth, so there was
> none to spare.`; with no predator named (empty key): `Predators ate …`. The wire carries the
> predator as its fauna_config species KEY (`predator_eaten_by`, `"wolf"`; `predator_eaten` is the
> biomass drawn, decoded in `dict/subsistence.rs`); the client holds no fauna roster, so
> `DetailFormat.predator_display_name` takes the `species` display name of a visible herd of that
> species (matched through `FoodIcons.species_key_for`, used as-is) and falls back to the humanized
> key (`Wolf`) where none is in view. `build_blocked_lines` takes the world herds for that lookup.
> Frames: `herd_blocked_escapement`, `herd_blocked_predators` (`chapters/improvements.gd`, a boar at
> 61 / 133 with a 50% floor); the escapement patch frame's stock sits below its line, since a stock
> above it reads as if there were room.
>
> **THE KEEPING REMEDY SURVIVES, NARROWED TO THE ONE KEY IT IS TRUE OF.** It renders where the cause is
> `escapement` **and** the keeping is actually short — and it renders **beside** the cause, never
> instead of it. They are two facts with two different remedies (the floor or the stock; versus
> `assign_labor … husbandry <n>`), and letting either suppress the other is how the player was left
> fixing the wrong one. `at_risk_lines`' own under-kept note was withholding itself against *any*
> blocked queue and now yields only to that same predicate, so a knowledge- or crop-blocked source
> keeps it.

> #### ⛔ THE HELD ROW IS THE ONE STATE HERE THAT MUST **NOT** BE MARKED (§4.6a)
>
> **Parking a half-built improvement is a legitimate thing to do.** Stop the build crew on a Cultivate
> at 50%, leave the site's keeping staffed, and the meter holds there indefinitely — the keeping pool
> owes an at-risk meter at every fullness (`docs/plan_standing_upkeep.md` §2.4), so nothing is being
> lost. **Marking it is how a player is taught to ignore the mark**, which costs every other row in
> this table its meaning; that is this whole section's rule, pointed the other way.
>
> **It says `Held` in WORDS rather than `∞ turns`, and so does the COMPOSE FACE** (`build_turns_clause`
> takes the crew for it). The two `∞` rows are statements about a CREW and there is none here — and the
> glyph is the larder runway's, shared on the strength of a player learning a mark once and reading it
> everywhere, so spending it where nothing is wrong teaches that it sometimes means nothing is wrong.
> The two producers saying the SAME WORD about the same state is what makes the pair trustworthy.
>
> **It replaced `⚠ Reverting 42%`, which was this surface's OWN producer of the state.** That row
> fired on *work banked and nobody on it* — an inference that a parked meter must be bleeding, true
> only while an unbuilt rung was billed to its build crew. **The wire answers it now**: `-2` where the
> keeping covers it, `-3` where it does not. The crew is still read, and is not a second opinion — it
> is the one fact `BUILD_METER_HOLDS` cannot carry, choosing between two wordings of one sentinel.

**ONE MORE STATE EXISTS AND IT IS MARKED TOO** — `⚠ Stalled 42%`, the sim's `-1` on a source with
builders on it: a rung whose knowledge, site or species gate does not hold, or whose crew stands over
an empty escapement room. It gets its own word, and must not render as a bare percentage, which is the
silence this family exists to remove. **It reads alike to the HELD row in INK and could not be more
different in meaning** — *no answer* against *no problem* — which is exactly why the held row spends a
word on saying so.

> #### ⛔ `-1` IS TWO STATES, AND WHETHER A BUILD IS DECLARED IS WHAT SEPARATES THEM
>
> ⛔ **THIS STATE READ `⚠ Lapsed 99%` AND NOBODY COULD SAY WHAT IT MEANT** — reported from play on
> a Field 94% sown under a Tended Patch, the maintainer unable to read it either. The word named no
> fact a player can check, and the mark said *something is going wrong* about a meter that was
> stable. It now states the two facts the wire carries — `RUNG_UNQUEUED_FORMAT`, `94% built · not
> queued` — and earns the mark ONLY where the meter is losing work: `DetailFormat.unqueued_rung_value`
> swaps in `RUNG_UNQUEUED_ROTTING_FORMAT` (red, through `RUNG_ROTTING_PHRASE`) when the source's
> `meterRotPerTurn > 0` and the at-risk meter is this rung's. This reverses the earlier reading that a
> stable lapse wears the mark because the payoff is already lost: that loss is a fact about the
> standing rung, which the row above states, and not something going wrong with this meter.
>
> ⛔ **"WAS THIS RUNG EVER FINISHED" IS NOT ON THE WIRE**, so the face cannot say *Field lost*. The
> three conjuncts below are met by a Field gone feral a hair short of full, by a withdrawn build
> with work banked, and by a Sow nobody ever declared; what all three share is what the face states.
>
> **AN UNQUEUED RUNG IS THE SAME `-1` ON A SOURCE NO BAND HAS A BUILD DECLARED ON.** Measured in play at tile (78, 20): a Field completed on tick 88 and went feral on
> tick 89 (*"untended, the ground is reverting"*), which dropped the standing rung back to
> `plant:tended`. **A declared build retires the turn its destination rung completes**, so the
> feral turn found nothing left to carry the meter: at tick 93 the patch still held 49.612 of 49.624
> work, publishing `-1` on the countdown and no declared build, with the yield
> already fallen from a Field's 12.48 to a tended patch's 1.39.
>
> **THE FORK IS THE WIRE'S OWN DECLARATION, THREADED IN LIKE `build_crew`**
> (`SourceForecast.build_is_declared`, true while the source's `builders_cap` is above zero) — three
> conjuncts inside `DetailFormat.build_sentinel_value`: `-1`, a meter above `BUILD_PERCENT_EMPTY`,
> and no declared build. It is emphatically **not** the crew fork on `-1` that was built and reverted:
> `RungDef::build_accrual`'s `eligible` takes no crew count, so a refused gate answers `-1` at any
> staffing and a client guessing from a crew disagreed with its own compose sheet.
>
> **THE THIRD CONJUNCT IS WHAT KEEPS A NEVER-STARTED RUNG OUT.** An untouched rung sits at `0%` in no
> queue too, and has nothing built to report.
>
> **NEITHER NEIGHBOURING WORD FITS, AND BOTH WERE CHECKED.** `RUNG_REVERTING_FORMAT` is a rung its
> keeping does NOT cover, actively slipping — this one published `upkeepShortfall 0` and
> `meterRotPerTurn 0`, so it is stable, and *Reverting* would send the player to an account that is
> already paid. `RUNG_HELD_FORMAT` is a deliberate park with the keeping covered, and carries **no
> mark** for that reason — the neutral would be the reassuring reading of a loss already taken.
>
> **THE HOVER IS WHERE THE REMEDY LIVES**, the mark being two words on a ~245px card:
> `DetailFormat.lapsed_hover_text` is two lines: `99% built · not being built` (plus ` · losing 0.5/turn`
> while the meter is rotting and the source publishes `meter_rot_per_turn`) over `Fix: start it again from ⌃ on its row`.
> It is routed off the value the row already composed (`DetailFormat.note_lapsed_hover`, keyed on
> `RUNG_UNQUEUED_PHRASE`, taking the meter and the rot from the caller), not re-derived — one verdict, one
> producer.
>
> ⛔ **IT NAMES NO CAUSE, and it opened with one for a release.** *"The ground went feral and lost
> this rung"* is a PLANT-web sentence on a hover `note_lapsed_hover` also registers on `HUSBANDRY_ROW`
> and `CORRAL_ROW` — a herd part-way through a Tame with no build declared was told about ground it does
> not have. And a feral field is only one of the ways in: **stopping** a build with work
> banked satisfies the same three conjuncts (`build_turns` at `-1`, a meter above empty, no build)
> with nothing having gone feral at all. The FACTS are right in every case; only the cause was a
> guess, so the sentence states the state and the remedy and asserts nothing about how it got there.

### `100%` MEANS DONE, SO `HudFormat.progress_percent` FLOORS

`round()` is what let that Field print `100`: 0.9997586 rounds up, and the card then read
`⚠ Stalled 100%` — a full meter with a hazard on it, which gives the player no reason to look for
the twelve thousandths of work still missing. **Every caller of this helper is a COMPLETION meter** —
the knowledge tracks, the crafting track, pen fencing, the four build meters, the rung gates — and in
all of them `100%` is a claim that a thing is finished.

**THE `clampf` IS WHAT MAKES FLOORING SAFE AT THE TOP END.** A genuinely complete source publishes
`>= 1.0`, often a hair over; the clamp pins it to exactly `1.0`, so it still prints `100`. Flooring
therefore makes `100%` reachable **only** at a true completion — the property the readout was always
supposed to have. The clamp is not protecting against the rounding; it is what lets the floor be
exact, which is why reverting to `round()` "for symmetry" reintroduces the bug.

**IT MOVED NOTHING ELSE.** Measured by running both harnesses under `floor` and under `round` and
diffing every printed readout: the only line that differs across ~2000 claims and 512 frames is the
feral-Field fixture the change exists for.

**THE BUILT ROW'S MARK IS ROUTED TO THE AT-RISK RUNG** (`SourceForecast.rung_is_under_kept`, §4.6a).
`is_under_kept` answers for the SOURCE — one pool, one shortfall — and **only one meter on a source is
ever at risk**: the newest one carrying work, which is what the published shortfall is resolved
through (`at_risk_rung`, the client's copy of the sim's newest-first walk). A patch mid-Sow is billed
for the FIELD, so a `⚠` on the tended row beneath would point the player at ground that is fine — and
a false mark costs every true one its meaning exactly as a missing one does.

**THE ROUTING USED TO BE ACCIDENTAL.** The test carried a `build_is_in_flight` gate, there to keep the
mark off a source whose bill the build crew owed; the pooled keeping deleted that gate's reason and
merged the test with `is_unbuilt_and_unpaid`, and with the gate went the routing it had been doing by
side effect. **It decides which ROW shows a number, never the number** — the same job `build_verb`
already does for the build verb, off the same table. **And it withholds a mark from a ROW, never the
fact**: the source-level `At risk:` row still states what the shortfall costs and how long is left.

> #### ⛔ THE COUNTDOWN IS PER SOURCE TOO, AND IT NEEDED THE SAME ROUTING
>
> **`buildTurnsRemaining` describes ONE rung — whichever `build_verb` names — and the card has two
> rows.** Found by review: a Cultivate abandoned at 60% (never completed, so `built` is false) with a
> `Sow` declared over it publishes the FIELD's countdown, and the Cultivation row printed
> `≈30 turns (60%)` for a meter nobody is touching.
>
> **THE TWO PER-SOURCE NUMBERS NEED NOT NAME THE SAME RUNG**, which is why each is routed on its own
> question: on that patch `at_risk_rung` answers CULTIVATE (the newest meter carrying work) and
> `build_verb` answers SOW. A row asking either question of the other gets a confident wrong answer.
>
> A row that is not the rung in flight therefore states **what it is** rather than a number that is not
> its own: `RUNG_HELD_FORMAT` where the keeping covers it, `RUNG_REVERTING_FORMAT` where it does not.
> **That format came back for exactly this.** Retiring it was right for the at-risk meter — the sim's
> `-2`/`-3` replaced it there — and wrong for the other row, which the sim's answer cannot reach.
>
> **`rung_row_value`'s last argument is a STRING (`declared_rung`), not the bool it replaced**, so both
> facts a row needs come from one place: *is this the rung the player declared* (the unstarted row) and
> *is this the rung in flight* (`build_verb`'s answer, which honours a declaration only at a zero
> meter). Two separately-passed bools could disagree; one string cannot. **`SubjectDrawerController`'s
> `building_rung` retired with it** — comparing against the raw declaration is what put the source's
> countdown on whichever row happened to name the declared verb, and the GEAR line hangs off
> `build_verb`'s answer now for the same reason.

**THE TINT IS DECIDED ONCE FOR FOUR ROWS, AND IT KEYS ON THE MARK.** `DetailFormat.rung_value_hex` is
what `cultivation_value_hex` / `field_value_hex` / `husbandry_value_hex` / `corral_value_hex` all
delegate to — **red on the ROTTING row's own phrase**, amber on the hazard glyph, signal green on the
rung's own BUILT badge, neutral ink otherwise. Each of those used to guess by substring (`no
builders`, then `Reverting`, then the badge word), so every new hazard state needed its own guess and
could ship without its colour. **The HELD row is in no branch at all** and takes the neutral fall-
through, which is the render: a state that is fine by having no entry cannot acquire a colour by
someone adding a row. The one case above the rule is the STARVING pen, which is DANGER red
because the herd is shrinking right now.

**THE ROTTING TEST RUNS FIRST, and that ordering is the whole of it.** That row wears BOTH needles —
it leads with the hazard mark like every other failure state, and must, or the mark stops meaning
*something is wrong here* — so an amber branch tested first swallows it and the schema's promised
red/yellow split exists on the wire and nowhere on screen. `HudSelectionVocab.RUNG_ROTTING_PHRASE` is
passed INTO `RUNG_ROTTING_FORMAT` rather than spelled inside it, so the phrase the row prints and the
phrase the tint tests are one string — the BUILT badges' own shape.

**AND A FULL-WIDTH SENTENCE THAT LEADS WITH THE MARK IS A WARNING**, which is now a rule in
`detail_bbcode` rather than a list of known sentences. It tested `line == OVERGRAZING_WARNING` by
equality, so every other hazard sentence rendered in the muted `INK_DIM` a descriptive line gets.

### RETIRED — `Keepers:`, `Keeping:`, and finally `At risk:` itself

> #### ⛔ THE `At risk:` ROW IS GONE. THE RUNG ROW SAYS ONE WORD AND THE HOVER SAYS THE REST (§4.7)
>
> Ray, on the three-line block this section used to specify: *"the messaging is pretty bad in the TILE
> panel. Again, way too wordy… get rid of the short 2 work… completely and make the tooltip be the
> 'This ground is slipping…' text."*
>
> **What renders now is one row and one hover.** The rung row appends the hazard mark alone —
> `🌾 Tended 90% ⚠` (`🐄 Domesticated 100% ⚠` on the animal web; the state word was dropped, the hover says it) — and the block's
> `tooltip_text` carries the remedy alone: *"This ground is slipping — add hands to this row's
> crew."* (it named the Agriculture role until `docs/plan_site_crews.md` retired the keeping pools).
> **No shortfall figure and no countdown appear on this card at all.**
>
> `UPKEEP_RISK_ROW`, `UPKEEP_LOST_SOON_FORMAT`, `UPKEEP_LOST_NOW_FORMAT` and `at_risk_lines` are all
> retired. Two of those formats were the last player-facing uses of the word **rung**, which the
> player never sees anywhere else — they see Cultivate, Sow, Tame, Corral.
>
> - **THE COUNTDOWN SURVIVES ON THE WORK BOARD'S HOVER AND NOWHERE ELSE**, and the asymmetry is the
>   design rather than an oversight: the board is where staffing is decided *this turn*, so *how long
>   you have* is actionable there; on the tile card it is a number you cannot act on. **One producer
>   with a flag, never two producers** — `under_kept_tooltip(kind, rung_word, grace)`.
> - **THE HOVER IS THE BLOCK'S, NOT THE ROW'S, AND THAT IS FORCED.** `[hint=…]` is **not parsed by
>   this Godot build**: it renders literally *and* breaks the parser for the remainder of the cell, so
>   the row spilled raw markup across the card (measured — see `sprites-widgets.md`). A detail surface
>   is one `RichTextLabel`, so the remedy rides that label. One source per block and at most one
>   at-risk rung per source, so it is a wider target and never a different subject.
> - **The land cache diffs the MARKUP, not the lines.** A hover that moved while the lines stood still
>   was skipped otherwise.

The rest of this section records how the row got there, and is superseded by the callout above:

`DetailFormat.upkeep_lines` was `at_risk_lines`, and it emitted the `At risk:` row alone:

- **`Keeping:` stated a standing bill on every source that owed anything.** A rung's keeping only
  becomes a decision when it is SHORT — which is exactly when `At risk:` renders — so the bill went and
  its failure stayed. `UPKEEP_ROW`, `UPKEEP_VALUE_FORMAT`, the keeper/builder noun pairs,
  `UPKEEP_MID_BUILD_FORMAT` and `UPKEEP_UNBUILT_VALUE` went with it.
- **The mid-build sentence's job is the rung row's `∞` now.** *"Its builders are not covering that —
  this rung is sliding back"* was the row saying a build's crew is under the rate, on a surface that is
  not the row the player would act on. `BUILD_TURNS_NEVER` says it where the meter is.
- **`Keepers:` stated a DEMAND in hands, every turn, on a herd where nothing was wrong.** What a head
  count is for is *am I short* — which the rung row's ⚠ hover carries, with the count, and only when the
  pool has failed to cover this herd. `KEEPERS_ROW`, `HERDERS_STAFFED_FORMAT`, `HERDERS_UNDER_FORMAT`,
  `herders_label` and `herders_value_hex` are gone.
- **`At risk:` is WARN-inked now** (`_value_hex`'s own case). It fell through to neutral INK for as
  long as the calm `Keeping:` row above it carried the context; as the whole detail behind a marked
  rung, a shortfall stated in the same ink as a stock reading is the reassuring direction again.
- **The ROW itself takes no `kind`.** The rung row above states WHICH rung is in trouble and the
  four-hazard fork decides the mark; this states what the trouble costs, off the published shortfall
  alone, so it covers both sides of the meter without re-deciding which side it is on.
- **…BUT IT NOW CARRIES A REMEDY SUB-ROW, AND THAT ONE DOES** (§4.6b). `at_risk_lines(src, prefix,
  kind)` appends the work board's own note — `HudWorkVocab.under_kept_note_for_source` — indented
  under the countdown: *"This ground is slipping — add hands to this row's crew."* The row
  stated what was being LOST and never where the hands come from, and one surface up the map's `⚠`
  badge could not be interrogated at all: `BandOverlayRenderer._draw_source_badge` paints it with
  `draw_string` into `MapView`'s canvas, so it is not a Control and can hold no `tooltip_text`. **The
  source's own card is therefore where that mark is interrogated**, and the words are the work row's,
  so the two surfaces cannot phrase one hazard differently.
  - **`under_kept_note_for_source` exists because the two kind vocabularies COLLIDE SILENTLY.**
    `SOURCE_KIND_HERD` is `"herd"` and `LABOR_KIND_HUNT` is `"hunt"`, so handing a source kind
    straight to the labor-keyed picker answers with the PLANT web's sentence on an animal source — a
    wrong answer that looks like a right one. It delegates rather than re-spelling the pair.
  - **A BLOCKED BUILD SUPPRESSES IT**, because `build_blocked_lines` is already saying it on the row
    the countdown is about; both would be one instruction twice on one card.
  - Asserted on `improvement_rung_slipped` and sabotage-verified by dropping the append — exactly
    that one claim fails.

**The four per-rung BUILD VERBS went too** — `Preparing` / `Sowing` / `Domesticating` / `Building`
each headlined a row that now leads with a number. The compose sheet keeps its own participles
(`HudComposeVocab.IMPROVEMENT_RUNNING_LABELS`), because a sheet is COMPOSING that verb rather than
reporting it. **`Reverting` went too, in §4.6a** — `HudSelectionVocab.RUNG_HELD_FORMAT` is what a
parked meter reads now, and the losing half is the rotting row's.

**The FIVE answers `buildTurnsRemaining` publishes all render** — a count is a finish date, `-2` is an
amber `∞` (`BUILD_METER_HOLDS`, the meter standing still), `-3` a red one saying *losing ground*
(`BUILD_METER_ROTS`, the meter going backwards), `-4` is `Blocked` (`BUILD_TURNS_QUEUE_BLOCKED`, §4.6b — the
crew staffed and refused, above), `-1` is *no answer*. **`-3` was split out of `-2` and
this client did not follow for a release**, flattening it back to *no answer* and so rendering a build
actively bleeding banked work as the STALLED hazard — *a gate refuses this, no crew size fixes it* —
when the remedy is precisely more hands; the long form is in `labor-ui.md` → "THE SECOND `∞` IS RED".

**And `-1` is no longer allowed to render as nothing on a row a crew IS on**: it is the `Stalled`
hazard there, and it stays
silent only where the row itself does not render. **THE CLIENT DERIVES NONE OF IT**: an unstaffed
source and a refused gate both reach this reader as `-1`, and re-deriving either would call every idle
improvement on the map a never-finisher.

**Frames + assertions.** `tile_meter_building` / `tile_meter_held` / `tile_meter_never` /
**`tile_meter_rotting`** / **`tile_meter_blocked`** / `tile_build_unstaffed`
(`chapters/improvements.gd`) carry the plant hazards as WORD-AND-TINT markup — ONE patch at ONE meter
value, with only the band's assignment and the published sentinel moving. `tile_meter_held` and
`tile_meter_never` are judged as a PAIR, since they are one step apart and the whole claim is that
they read differently; `tile_meter_blocked` carries its own PNG-less negative — the same `-4` with the
keeping PAID, which must render the hazard row and no remedy line at all.
`tile_two_meters_live` is the both-rows frame, and its third claim is the SILENCE: a patch whose
keeping is paid must carry no mark on either row, or the mark means nothing on the states that do.
`improvement_unstarted_standing_price` is the compose-sheet pre-commit quote (see `labor-ui.md`). `herd_corral`
carries the animal both-rows case with the gear line under the building rung; `herd_under_herded`
carries hazard 4, the built row's `⚠` beside the shed sentence and the `At risk:` countdown.

**All five hazard states are ASKED OF THE PRODUCER as one conjunction** (`_hazard_states_all_marked`),
because two of them render in states no frame in the chapter stages and the claim is about the SET: any
state escaping the mark is the bug, and a per-state frame samples rather than closes it.

**The fixtures DERIVE `work_done` from the fraction they already state** (`BaseFx.price_plant_build` /
`HerdFx.price_animal_build`), so a fixture that re-dials a meter cannot end up with a percentage and
an absolute that disagree — which is the one thing this readout exists to make visible.

### A build DECLARED THIS TURN IS NOT A STALLED ONE — the fifth sentinel (`-5`, §4.9)

`buildTurnsRemaining` carried two facts on one value and the client rendered both as a hazard.
`sim_schema::BUILD_NOT_YET_ESTIMATED` (`-5`) now separates them:

| value | what the sim is saying | the face |
|---|---|---|
| `-1` `NO_BUILD_TURNS_ESTIMATE` | **the estimate pass RAN and had no number** — nobody on it, a gate refusing, a running build banking nothing | `⚠ Stalled N%`, WARN |
| `-5` `BUILD_NOT_YET_ESTIMATED` | **no pass has ever run for this build** — the player declared it since the last turn resolved | `Declared N%`, **neutral INK, no mark** |

**Reported from play**: a fresh `Cultivate (4, 19)` reading `⚠ Stalled 0%` on its Work row
with its crew staffed and nothing wrong, which the next turn then cleared by itself. **A mark that
appears when nothing is wrong and vanishes on its own is the worst shape a warning can have** — it
teaches the player to ignore every other mark, which costs the whole family its meaning (see "THE
ABSENCE OF A HAZARD IS THE ONLY SIGNAL THAT THINGS ARE FINE" above).

**THE DISTINGUISHING FACT IS THE ESTIMATE PASS, NEVER THE METER, and the client cannot see it.** A
genuinely stalled build sits at `0%` too, so no progress comparison separates them. What does is that
`publish_build_chain` stamps every build it walks and the decay passes clear the stamp each turn — so
*declared AND still carrying the cleared stamp* is exactly *declared since the last pass*. The client
holds neither the declarations' history nor the passes; it reads the word the wire sends and
re-derives nothing.

**IT LANDED INSIDE THE TWO EXISTING FORKS, WHICH IS THE WHOLE POINT OF THEM.**
`DetailFormat.build_sentinel_value` is the one place a countdown's sentinels are worded and
`SourceForecast.build_pace` the one place they are classified — extracted precisely because this
family had already left a reader behind twice (`-3` split out of `-2`, then `-4` beside them). `-5` is
the third time, and it is a branch in each rather than a third fork anywhere.

- **`build_pace` needed an explicit arm even though nothing renders a "pace" for `-5`.** Its
  fall-through is `BUILD_PACE_GROWING` — *the meter climbs and the face quotes a real count* — so a
  missing arm paints a compose face `HudStyle.HEALTHY` off a number that does not exist. `-5` answers
  `BUILD_PACE_UNKNOWN`: no verdict, neutral render.
- **The tint needed no leaf at all, and that is the tint rule working.** `rung_value_hex` is *red if
  it says the meter is going backwards, amber if it carries the hazard mark, green if it carries the
  BUILT badge, neutral otherwise*; `Declared N%` carries none of those needles and falls through to
  `INK_HEX`. A face that MEANT to be amber would have to earn it by wearing the mark — which is what
  keeps a new state from shipping without its colour, in both directions.

**THE SWEEP — every reader of the family, and why each is neutral for `-5`:**

| reader | how it answers | change |
|---|---|---|
| `SourceForecast.build_turns_remaining` | the ONE wire read | **passes `-5` through**; it used to collapse it onto `-1`, which is the whole defect |
| `SourceForecast.build_pace` | the ONE pace classifier | **new `UNKNOWN` arm** (see above) |
| `build_is_losing` / `build_is_stalled` | written on `build_pace` | unchanged — false for `-5`, so the MAP badge and the work row's rung slot are both quiet |
| `DetailFormat.build_sentinel_value` | the ONE sentinel wording | **new neutral branch**, tested before `-1` |
| `build_countdown_value` / `build_completion_value` / `rung_row_value` | all delegate to it | unchanged — the tile card, the herd drawer and the Work row's date column follow for free |
| `DetailFormat.build_turns_clause` | `<= BUILD_TURNS_NONE_TO_STATE` | unchanged — no clause, which is right |
| `rung_value_hex` | the one tint rule | unchanged — neutral by the needle test |
| `HudWidgets.improvement_pace_color` / `_stops` | read `build_pace` | unchanged — neutral once the arm exists |
| `SourceForecast.floor_climbing`, `husbandry_payoff_lines` | `> 0` guards | unchanged — every negative already excluded |
| `MapView` `patch_build_turns_remaining` | verbatim `int` copy | unchanged — the family must survive the copy as itself |
| `RungLadder` leg turns | a different wire field | out of scope — the sim's leg publisher has no `-5` arm |

### A build DECLARED with nobody on it is a fourth state, and it said nothing at all

The `-1` rule above is right and it left a hole. A source **whose build nobody has staffed** answers
`BUILD_TURNS_NO_ESTIMATE`, correctly — nobody has promised anything there — so every meter surface
rendered no line; and a rung row is gated on `progress > 0`, so at a meter of zero the tile card and
the herd drawer rendered **no row either**. Reported from play: declare a Cultivate with no builders
on the site's crew and everything reads as though work is under way — the compose sheet quoting
`Cultivating 0 / 50 work (0%)`, a `0%` rung plate on the map — with nothing anywhere saying nothing
is happening. **A declared-but-unstaffed build is an actionable standing fact, not an absence of
information**, exactly as the `∞` one state over is.

**`SourceForecast.unstaffed_build_state` is the ONE fork, and it keeps three states apart:**

| crew | meter | answer | what it means |
|---|---|---|---|
| 0 | 0 | `BUILD_UNSTAFFED_UNSTARTED` | **not started — nobody assigned** |
| 0 | >0 | `BUILD_STAFFED` — **the WIRE answers it**, `-2` held or `-3` losing | held on purpose, or losing ground |
| >0 | any | `BUILD_STAFFED`; the estimate speaks for the pace | somebody is on it |

**IT ANSWERS ONE STATE NOW** (§4.6a). `BUILD_UNSTAFFED_SLIDING` read *work banked + nobody on it ⇒
bleeding*, an INFERENCE that the pooled keeping made wrong half the time — a parked build whose keeping
is met simply holds. The sim publishes the real fork for zero builders and `build_pace` classifies it,
so there is one producer of that state and a client-side rot test would be a second opinion about a
number the sim owns. The one state left cannot collide with the `∞` face, so the fork is still one
function rather than four surfaces each deciding for themselves.
`unstaffed_build_of(progress, crew)` is the same fork asked of an ALREADY-RESOLVED rung, for the map
badge, which has just resolved both through `RungGates.rung_in_progress`.

**Nothing new is asked of the wire.** The declaration (`LaborAssignment.improvement`), the hands (the
source row's own `builders_staffed`, with `builders_cap` saying whether a build is declared at all) and
the meter are all published; the client derives the state.

Four surfaces, and each says it in its own register:

- **The tile card** renders the rung row it used to suppress, valued
  `DetailFormat.BUILD_UNSTARTED_VALUE` (`⚠ Not started — no builders assigned`) in WARN. Above zero
  the row is the wire's own verdict, and the **real build crew** chooses only the WORDING of
  `BUILD_METER_HOLDS`: a crew treading water, or a build parked on purpose. **It was a bool meaning
  *this rung is the one in flight*, which is a different question** — found by review, and it parts
  from the crew on a state this arc built a whole readout for: a completed Cultivate that later erodes
  below its retention bar carries no declared improvement (completion clears it), so the bool could
  answer *staffed* on a meter nobody is touching and the row wore the amber `⚠ ∞ turns` where the
  deliberate-hold `Held at 92%` belongs. `SourceForecast.build_crew_staffed` is the count both webs
  pass.
- **The herd drawer** takes the rung as a parameter — `herd_summary_lines`' trailing
  `unstaffed_build`, and since §4.6a the `build_crew` beside it — because a pure producer over one herd
  dict cannot see the player's labor row. **On this web `HOLDS` always means parked**: no animal rung
  declares a `meter_decay`, so an animal meter never goes backwards and no crew can be treading water
  on one.
- **The compose sheet** puts it in the improvement control's WARN note slot
  (`HudComposeVocab.BUILD_UNSTARTED_NOTE`) and inks the face through the same pace the `∞` uses.
  There is no sliding note: at zero builders `build_turns_at` still answers, so a note would restate
  the line directly above it and would claim a loss on a meter the player parked.
- **The map badge** drops the percentage for `🌱⚠` in `HudStyle.WARN` — see `overlay-channels.md`.

**The tint is decided ONCE for four rows.** `DetailFormat.BUILD_UNSTAFFED_NEEDLE` is what
`cultivation_value_hex` / `field_value_hex` / `husbandry_value_hex` / `corral_value_hex` all match,
and `BUILD_UNSTARTED_VALUE` is BUILT from it, so the words and the test cannot drift.

**THE DECLARATION AND THE CREW ARE BOTH THE SOURCE'S OWN, AND BOTH ARE CONFIRMED.** The declaration is
the source's `LaborAssignment.improvement` and the hands are the source row's own `builders_staffed`
(`SourceForecast.build_crew_staffed`, read by the caller off the dict it holds). So
`HudBandLaborState.unstaffed_build_forage` / `_hunt` take that crew as a parameter and walk
`labor_assignments` of the bands that work the source for the CONFIRMED declaration. There is no
pending overlay for a declaration to read, and the reader composes safely with the pending-aware
`building_rung` beside it on the tile card — a fresh commit has no confirmed declaration yet, so this
reader answers nothing.

**The crew also chooses only the WORDING of a verdict the wire already computed** (`BUILD_METER_HOLDS`
is a crew treading water or a build parked on purpose), and that verdict was resolved against the
confirmed crew. Reading an optimistic crew there would classify last turn's number with next turn's
hands.

**Declaring with no hands free stays LEGAL, and stopping is `unqueue`.** Declaring costs nothing and
loses nothing while the build waits for hands; the crew chip's stop sends
`unqueue <faction> <source>` and withdraws it. The bug this state was written for was that a
declaration was invisible, not that it was possible, so nothing here blocks a declaration.

**Frames + assertions.** `tile_build_unstaffed` (`chapters/improvements.gd`) carries the tile card's
row as word-AND-tint markup, the sheet's note, and the NEGATIVE that names the defect — the build's
own word must appear nowhere on the card, in any ink. The map's three answers and the herd drawer's
pair are DRIVEN beside it: a plate is drawn to a canvas and no assertion can read a glyph back off
one, and the herd's producer is pure. Each group is a pair or a triple, because "always warn" passes
any lone positive. Sabotage-verified on two DISJOINT mutations: making `unstaffed_build_of` always
answer `BUILD_STAFFED` fails exactly the sheet's note and the map's two unstaffed answers, while the
card claims stay green (a different seam); making `HudBandLaborState._unstaffed_build` always answer
`IMPROVEMENT_NONE` fails exactly the card's row.

## Army rows on the hex (#850, #984)

The roster lists **one army row per people** on the selected hex, after Bands and before Wildlife, under an `Armies (N)` header (N = peoples)
(`ArmyTree.armies_on_tile`, reached through a provider `Hud` hands the card — it holds neither the army nor the order of
battle). Mine reads `<name>` (the faction-colour square says it is mine): the lowest unit above all of my units there in the order-of-battle tree, or
`N units` when that is the people's box; the count is total soldiers, the hover states unit count, soldiers and the shared
status. The name is the row's elastic half: it clips with an ellipsis (`OVERRUN_TRIM_ELLIPSIS`, `_elastic_name_label`, shared with the band and herd rows, so the soldier count keeps its width) and the hover leads with the full name. Another people's reads `<people> army` with its sighted units' summed size, the hover stating unit count and in
sight / last seen N turns ago. The row has no icon: no symbol reads as a leader, so the mark slot stays empty.
Choosing mine lights `HudSelectionState.SUBJECT_ARMY` holding my row — a short card (`HudArmyVocab.own_card_lines`: Army, Soldiers, Units when more than one, Status when shared; no Attack) — and opens the order of battle on the row's unit (`army_unit_requested` →
`OrderOfBattleController.show_unit`), from the map ring stop and the panel row alike; rows are lit by `ArmyTree.occupant_key` match on both sides. `refresh_army` leaves an own army alone; `refresh_own_army` (called from `Hud.update_army`) re-selects it while my units remain on its hex and falls back to the land when none do. Choosing another people's lights `SUBJECT_ARMY` too: a read-only
drawer card for that people's FIRST sighted unit, the enemy-army card below.
**THE ENEMY-ARMY CARD IS A DESIGNED SCOUTING REPORT** (`ui/hud/EnemyArmyCard.gd`; `docs/plan_battles.md` → "Decided: what a sighting tells (#971)"), not text
rows, and it is the ONE card reached three ways: the tile card's army row, and the warning and At-the-gates cards' *See their army ›* link
(`CampThreatCard.see_army_requested` → `CampStoryController.see_army_requested` → `Hud.show_sighted_army`, which asks the map to select the army's hex, then
`SelectionCardController.show_sighted_army` lights the card; the controller finds the sighted entry first, so a unit gone from the list emits nothing and the
rebuilt card drops the link). `SubjectDrawerController._render_army_drawer` hides `%OccupantDetail` and the allocation panel for another people's army and
mounts the card (built once, sitting right under `%OccupantDetail` in `%SubjectBody`); my own army row keeps the text card. The wire has no `size`: the count is
`size_low`..`size_high`, shown by `HudArmyVocab.range_text` as `N` when equal else `L–H` (en dash); numeric uses (odds, symbol peaks, the row's `warriors`) read
`size_high`, and `ArmyTree` rows carry `warriors_low` beside it. Top to bottom: **header** (their symbol, drawn by `UnitSymbolRenderer.draw_symbol` off
`UnitSymbolRenderer.sighted_spec`, the name, `<people> · <level word>`, and an eye with `round(certainty × 5)` pips whose tooltip is
`SIGHTED_CARD_CERTAINTY_TOOLTIP`); **status band** (`HudArmyVocab.enemy_status` → `{tone, text, detail}`: raising / marching on a camp with turns away /
marching with a heading / at a camp's gates / in battle / going home / last seen turn T · N turns ago); **Strength** (`docs/plan_battles.md` → "Decided: Strength, Readiness and the force card (#1003)": the headline is the
`strength_low`–`strength_high` range in large type with the word "strength" beside it, "our best guess" or "exact count", and `StrengthBar`
under it: solid `0..low`, striped `low..high`, scaled to `max(high, ours) × 1.15`, with a blue mark labelled
`<camp name> <camp_strength>` for OUR camp the army closes on or stands at the gates of — `CampStoryController.camp_view`,
which reads the band's `camp_strength` as the sim states it, and no mark when it is neither closing nor at the gates; the bar's one
tooltip sentence says what solid, striped and blue are. **With no weapons read (`has_strength` false) the headline is "Not enough to
judge", the hint "Get within N hexes to see their arms" (`HudArmyVocab.intel_weapons_tiles`, read off `army_learning`) and no bar.** The soldiers line under it is `850–1,300 soldiers · mostly
spears, some bows` (`HudArmyVocab.soldiers_line`: the two commonest seen weapons, "mostly" when the first is over half the seen
weapon units, lower-case plurals from the item names, the arms part dropped when none are seen); a recon entry reads `hands` and
has neither Strength nor Readiness); **READINESS** (`ReadinessBlock`, shared with the force card and the order of battle's unit header:
a 10-step gauge with `round(readiness × 10)` pips lit and the word Fresh / Worn / Battered in green / amber / red, chips "N wounded"
(`wounded`, when above 0) and "Tired" (`fatigue` above 0); unknown reads "Unknown" with "Get right beside them to see how fit they
are."; a reading taken before this turn adds `· turn T` from `wounded_seen_turn`); **THEIR ORDERS** (armies only: "Followed N turns" or "Follow
them with recon", a three-dot track filled per known order, then Stance as a split bar plus `N% defence`, Front line as the own-orders front word, Pursuit as the
own-orders pursue word; unknown is a dim `?` over the plain label); **buttons**, which are NOT in the scrolling body: `EnemyArmyCard.actions`
(`EnemyArmyActions`) is mounted in `CardContent` directly under `%SubjectScroll`, so they never fall below the fold, and the drawer's height cap
subtracts their height (`SubjectDrawerController._pinned_actions_height`) (Attack, in sight only; *Send recon* — `CampStoryController.send_recon`, the
exact `send_expedition ... follow` the warning card sends, recording the warning's answer only when the army is closing — or *Recall recon* when one of our
parties has `expedition_follow_unit` on this army, `recall_recon` being the warning card's Change undo; none of either for a recon entry or out of sight). An army
out of sight is the same card faded (`FADED_MODULATE`) with no button row. With all three blocks known the card is taller than the drawer's cap, so the body
scrolls above the pinned buttons. Chapter:
`ui_preview/chapters/enemy_army_card.gd` (far, close, followed, at the gates, last seen, Readiness unknown, and the force card).

**THE FORCE CARD** (`ui/hud/ForceCard.gd`) opens instead of the single card when the hex holds two or more in-sight `kind` army
sighted entries of one faction (`ArmyTree.force_members` / `is_force`), from the tile card's army row and from *See their army ›* alike.
`SelectionCardController._select_sighted` puts the members on the lit army under `FORCE_MEMBERS_KEY`, `SubjectDrawerController` renders
the force card when that key is there and the enemy-army card when not (they share the body and the pinned action row's slot), and
`refresh_army` keeps the force following each new sighted list. A unit row emits `unit_requested`, relayed to
`SelectionCardController.open_force_unit`, which lights that unit's own single card. The title is the lowest leader every unit shares
when EVERY unit is made out (`ArmyTree.force_leader`), else `<people> army`; the subtitle `<people> · N units seen`. Strength is the sum of
the units' ranges, shown only when every unit has one (else the same "Not enough to judge" form); Readiness is the mean weighted by
`strength_high` over the units that have one, the chips summing their wounded. The rows are `ArmyTree.force_rows`: each made-out
unit's `chain` (nearest leader first) is walked top-down into a tree, a leader is a non-clickable header row and a unit sits one
step under its nearest leader, largest first; units not made out fold into ONE dashed "Can't make them out" row carrying their summed
range or "Not enough to judge". A unit row is one line: the level mark, the name, the small bar with its range, then one small mark per order learned of that unit (`OrderMarks`: the stance split bar, the front-line glyph, the pursuit glyph -- the single card's own `StanceBar` / `GlyphBox`, each tooltipped with the single card's sentence; an order not learned draws nothing; the slot is a fixed width on every row so the bar and range columns align). The bar is solid to `strength_low` and faint to `strength_high` on one scale for the
card; a unit with no Strength shows its soldiers range and an empty bar. Attack and Send recon act on the force's largest unit (`ArmyTree.force_target`: highest `strength_high` among those with a Strength read, else highest `size_high`).
A hex with exactly one army row and no band selects it on arrival. A row click emits
`roster_occupant_selected("army", ArmyTree.occupant_key(row))`, which re-anchors the map's select-then-cycle on the army
and clears its band/herd ids, so the next snapshot's `refresh_selection_payload` cannot restore a stale band over the
card. The map reaches the same rows through `army_selected` → `Hud.show_army_selection` → `apply_army_row` (the row
click's HUD half, no echo back); `reapply_selection("tile")` keeps a lit army on its own hex; `_resolve_auto_selected_subject`
leaves an army subject alone; the lit army follows each new `sighted_armies` list and falls back to the land when it
leaves it. A unit that is an army's march party is not a band, so it is never in Bands (`map-renderers.md`).

An **emptied home guard** (a garrisoned unit with `warriors` 0 and `soldiers_want` above 0, `ArmyTree.is_emptied_guard`) is still listed by `ArmyTree.units_on_tile`, so its hex shows an own army row reading the unit's name and a count of 0 (the long-name ellipsis rule is unchanged: the count stays whole); a unit with 0 soldiers and 0 wanted, and a unit out in the field with none left, is not listed. The map draws it as a red shield (`map-markers.md`).
