---
paths:
  - "clients/godot_thin_client/src/scripts/ui/hud/{WarnOffState,WarnOffPlaces,WarnHexMark,WarnPlacesPanel,WarnPlacesController,WarnOffController,hud_warn_vocab}.gd"
  - "clients/godot_thin_client/src/scripts/ui/PlacesLayer.gd"
  - "clients/godot_thin_client/assets/overlay/places_shade.gdshader"
  - "clients/godot_thin_client/tools/ui_preview/chapters/warn_off.gd"
  - "clients/godot_thin_client/native/src/dict/dealings.rs"
---

# Warning another people off a source (#844)

`docs/plan_warn_off.md` is the design and `.claude/rules/core_sim/warn-off.md` is the sim. This file states
how the client holds it. The client reads the `warn_off` section and the appended `DealingState`,
`UnitState` and goodwill fields; it composes no sim number and guesses no missing field.

## The section and its model

`dict/dealings.rs` decodes `WarnOffSection` (`warn_off_to_dict`) on the snapshot path and the delta path.
It is a whole-section replace, and a delta that omits it leaves the model as it was. A herd id is a
**string** on the wire (`WarnSourceState.herdId`), so every source comparison is `WarnOffState.same_source`
and never an int compare. `WarnOffState` is held by `HudBandLaborState` beside the dealings and is reset
with them. It answers who works a source, who holds it, what was refused, promised or contracted, and
which hostility stands; the section's own `stay_default_turns` is what the Pay to stay sheet opens on.

## Where they work: one screen, one model

`WarnOffPlaces` (all-`static`) is the model. `places_for(people)` collects every place a people has on a hex
or a herd from `foreign_workings`, the holds, the contracts, the promises and the dealings, nearest first;
`state` is the first match of `answer` (a demand or stay offer waits on us), `held_ours`, `held_theirs`,
`paying`, `left`, `waiting` (our demand or offer waits on them), `refused`, `none`. Its `LOOKS` table is the
one look of each state (fill, alpha, edge, glow), shared by the panel's swatches, the tile card's mark and
the map. A place with no hex on the wire (a herd out of sight) is `NO_HEX`: it counts and lists, draws
nothing on the map and reads `Out of sight` for its nearest band. No coordinate is shown anywhere.

`WarnPlacesPanel` is a stage work screen (`HudStageVocab.ID_WARN_PLACES`, tab `Where they work`), an
`AutoSizingPanel` that hugs the left of the stage region: `PANEL_WIDTH` wide, narrower when the stage is,
its height the content's up to a cap with a scrolling body, and only the card takes clicks. It holds a
header (eyebrow and the panel's own ✕, the people's name in their colour, a `n / m` stepper), a grid of count buttons per open state
(`none`, "Nothing said", is the last: the key for the commonest hex and the way to step through those places), the picked place with chips when several places
share a hex, and below it a header of the place itself: a 32 px icon (the species art of a herd, else the mark of
the farm, tended patch, patch, deposit or land; the built step is `SourceForecast.standing_improvement`, and an unbuilt
deposit under wild plants reads as land because the section never says which they work) left of two lines, the place's name over the name of their band
that works it. A band the client holds no name for shows no second line, never an id. A box states what stands
(`none` has no box), then the actions: full-width buttons, one under another, at the panel's text size (14).
Hostile and nothing said shows the hostile line and **Send soldiers…** only, because the sim refuses a demand
while hostile. `WarnPlacesController` owns it: `open_for(people, source)`, `open_dealing`, `pick_hex`, the
stepper, the chips, and `view_now()`, which is the map's whole input (`active`, `us`, `people`, `places`,
`picked`, `lit`, `worked`).

**The form is the panel's own.** Pay to stay, Counter and Tell them to leave compose in a SECOND
`BandPanelController` (the "warn form host", `become_warn_form_host`) with its own `ComposeState`, so a
half-filled draft here never meets the band dock's. It emits `warn_form_changed` to redraw the panel and
`warn_form_sent` to close it, and its commands leave through the same `diplomacy_command_requested` relay,
so the sent lines are exactly the old ones (`command_guard`). The form is one text size throughout: *From* is
one row with an `OptionButton` (shown with more than one band of ours), *To* the same for their bands, an Envoy
stepper, a Turns stepper, the goods and one send button. The prose is on hovers: the send button's (what they
may do), the Turns key's (when the turns count from) and the Envoy key's (what the envoy does); a road keeps its
one line and a greyed send keeps its visible reason. When an answer opens the form it REPLACES the answer buttons
and a small `‹ Back` returns to them.

**The card fits its content on every render.** `refit` places the card at once and sizes its height one frame on, when
the layout has run: a wrapped label that has not been laid out is a pixel wide and wants a line per word, so a height measured
in the frame the content was built was the room's ceiling (a card 915 px tall around 380 px of content, for the frames
before the second fit). `content_height()` includes the card frame's margins, and the harness asserts the height against it one
frame after a press and after going from a tall state to a short one.

**Whose goods a counter names.** Countering a `demand` is us paying from our stores: the pack meter and the held
limit apply, and the wire line is unchanged. Countering a `stay_offer` keeps the payer the sim kept, which is THEM
(`counter_stay` clones the old offer): the form reads `They pay`, opens on the turns and goods they offered, lets
the player name any tradeable good and amount (the leg editor, named not drawn), has no pack meter, and sends as
`Ask for this`. The seed is `_warn_their_leg`.

**Where it is entered.** Every other people with a place on a hex wears its name in its colour with a small
hex mark on the tile card's title line (`SelectionCardController.people_mark_pressed`); it opens the panel
on that place. The Peoples tab's row for a people with places is one button (`WarnPlacesRow_<faction>`:
mark, `38 places`, a swatch and count per open state, `→`). A waiting `demand` or `stay_offer` of THEIRS is one line on
the waiting list (`Answer →`); our own outgoing demands and stay offers are not on it and not in its count (only
what waits on us is), while outgoing treaty and peace proposals stay. The people's row counts only `answer`,
`waiting`, `refused`, `paying`, `held_ours` and `held_theirs` (`WarnOffPlaces.ROW_STATES`) and the orb's row for it opens the panel on that place; a band with exactly one
such dealing opens it from the dock's flag. Peace and treaty rows are unchanged.

## The map in places view

The map is brought to the area the PLAYER CAN SEE, not the viewport: the stage region right of the card
(`WarnPlacesPanel.clear_rect`, in HUD canvas units, read by `WarnPlacesController.clear_area` a frame after the
screen opens, once the stage has laid itself out). It travels with the request (`place_tile_requested(x, y, clear)`,
`places_reveal_requested(hexes, clear)`, relayed by `Hud` and connected by `Main`) and `MapView._clear_local` converts
it through `canvas_to_local`, so the interface scale and the dock insets count. A hex is in view only when the whole
hex lies in that area (a hex behind the card is not); a move centres the hex in the area (`focus_on_tile`'s focus
point), and a clear area narrower than a hex still centres it there. Opening with nothing picked, when none of their
places is in view, moves the map to the nearest place and picks nothing (the same on a step to another people); a count
press or a pick moves to that place and selects its hex, and a hex already in the area leaves the map alone. Near a
pole the map's own pan clamp stops a hex reaching the centre. The work bar rides its own canvas layer (100) above the shade, so the shade never dims it.

`StageController.is_showing(ID_WARN_PLACES)` decides the view: it is on only while the screen SHOWS, off while
it is held behind another tab and while the stage is suspended for a map pick (`suspended_changed`).
`WarnPlacesController.places_view_changed(view)` -> `Hud.places_view_changed` -> `Main` ->
`MapView.set_places_view`; the pick travels back the same way (`MapView.place_pick_requested` ->
`Main` -> `Hud.pick_place_hex`), and a click on a place hex picks it while the normal selection also happens.

`PlacesLayer` is a child of `MapView`, synced at the end of `_draw`. A `ColorRect` carries
`places_shade.gdshader`, which finds the odd-r hex under each fragment, reads a one-pixel-per-hex R8 mask of
lit hexes (places and our bands' hexes), wraps the column modulo the grid width and shades every unlit hex:
one quad, no seams, correct at far zoom and across wrap images. Over it, `PlacesMarks` draws each place in
its state's look, a glow ring on `answer` hexes that runs on the layer's own process and only while one
exists (the map is not redrawn for it), a thin border in OUR people's colour (`MapView.faction_color` of the
`us` id, never a constant) round each group of touching hexes our bands work (`HexRegionBorder`), shaded with a hex the view shades
(`PlacesLayer.worked_color`), and a thick white outline on the picked hex. Other
peoples' outlines are switched off while the view is on (`BandOverlayRenderer.outlines_off`).

## The sheets and the answers

**Tell them to leave** and **Pay to stay** are one compose mission (`COMPOSE_MISSION_WARN`) in the shape
of the treaty sheet: a carrier road, else an envoy with a party stepper. The sending band defaults to one
with a standing link, else the nearest, and the sheet's destination is the working's band, else a known
band of theirs. Pay to stay and the answer **Counter** share one sheet: the turns stepper opens on the
dealing's turns, or the published default, over the goods picker, and sends `counter turns=<n> pay ...`.
The kinds `demand`, `stay_offer`, `peace` are `HudWarnVocab.NON_TRADE_KINDS`, join `treaty_proposal` on the
Peoples tab and its badge, and never reach the Trade tab. A demand's **Leave** confirms first.

## Soldiers, holding and the order of battle

**Send soldiers…** with a Squad opens the order of battle's March chooser aimed at the source with no map pick;
with none it opens the War party form of the lone band (`BandPanelController.open_war_party_at_source`, `war_party
... tile|herd`). It is greyed with its reason on hover when no band of theirs is known or no band can send
(`WarnOffController.send_block`). Under a contract it confirms first. `March on…`'s map pick also takes a click
on a tile or a herd another people works, tried after an army and a camp. A holding unit's Raze (only when
`can_raze`, confirming), Take… (only when `can_take`, `take_band` preselected, greyed with no band of ours) and
Recall are in `ArmyDetailColumn` and nowhere else. A herd is named by its species (`WarnSourceNames`, filled from
the world herds); a tile reads `land at (x, y)`. The held-against orb row covers herds and jumps to the herd's
hex while it is in view.

## Breaking a promise

`PromiseGate` stands where the player's own commands leave `Main` (labor, build and deposit verbs, tribe
works, a chief or tribe proposal, a denial raid). Its classifiers mirror the sim's `SourceRef::of_target`
(forage, extract and tile rows; any hunt row, a need-row that follows the herd included, since it musters by itself), `of_build`
(no road), the tribe work's tile, the raid's herd and an approved proposal's tile (read from the band's
`chief_proposals` row, or the `@x,y` of a tribe `build_key`). Any count asks, `No max` included; stopping a row,
a road, a scout, a band-wide role and a deferral never ask. The HUD's optimistic write is held while the question
is open; `Cancel` rolls it back as a refused send does. A tile-less chief proposal for a herd cannot be gated:
the herd id is not on the wire.

## The map outline

`warn_off.foreign_workings` also feeds the map: `Main` hands the rows to `MapView.set_foreign_workings` beside
`update_warn_off`, and the hexes another people works wear a border in that people's colour (border only:
no ring, plate or badge). The other peoples' fields and pens the living land draws go into the same set. The rules are in `overlay-channels.md` -> "Worked-source marks".

## Feed

`source_scattered` and `hostility` are Notable receipts and an Alert only when bad news for the viewer
(`HudWarnVocab.is_bad_news`: a crew of ours scattered, hostility someone else opened). A line with a `source=`
token wears a `Go there` link (`EventDockPanel.source_place_requested`, relayed by `Main` to
`HudLayer.show_source_place`); hostility lines carry no place and no link.

## Who may warn off, and where

- **`HudBandLaborState.has_tribe()` is the one question**: any player band with a `tribe_id` or a `city_id` (a
  lone band can found a city with no tribe). Demands, unasked pay-to-stay and treaties are a tribe's; a people
  with none can only send soldiers at a place it works too. The sim states `ours_too` on each
  `foreign_workings` row and `treaty_peoples` on the treaty section; the client decodes both and never derives
  either (a band's own crew on the hex does not make a place `ours_too`).
- **The panel's three cases** (`WarnPlacesController._fill_place`): tribe and `ours_too` -> the form with its
  Leave / Pay switch; no tribe and `ours_too` -> `Send soldiers...` alone, its hover saying it makes the two
  peoples enemies (no confirm: the only confirm is the contract breach); not `ours_too`, state `none`, not
  hostile -> no buttons and the dim line *Your people don't work here.* (`WarnPlacesPanel.P_DIM`). Everything
  that already stands (waiting, refused, paying, held, left, an answer owed) keeps its actions: a demand or
  offer made TO us is answered in full with or without a tribe.
- **The Peoples tab moved.** `PeoplesDiplomacy` draws the block in three modes: `MODE_FULL` (the tribe and
  city pages: every line, the places row, the whole strip), `MODE_READ_ONLY` (a band of a people with a tribe:
  name, words, hostile line, a treaty line only when one is in force) and `MODE_NO_TRIBE` (read-only plus the
  band's own waiting answers and the strip without `Propose a treaty`: `Offer peace...` under a hostile
  people, `End treaty` where one outlived the tribe, and `Welcome`; that people has no other page to press
  them on). `Propose a treaty` is greyed, never hidden, for a people not in `treaty_peoples`; the hover is the
  true reason (`HudBandLaborState.in_touch_with`: no live tie -> *None of your bands is in touch with them
  now.*, else *They have no tribe yet. Only tribes make treaties.*).
- **Answers route to where they are taken** (`BandPanelController.focus_dealings`): a treaty or warn-off
  answer for a people with a tribe opens the tribe's or city's page on its Peoples tab (a lone band: the
  nearest tribe's); with no tribe, the band's own tab.
- **Sheets opened from a tribe page** seat their sending band on the map selection without leaving the page
  (`_seat_sheet_band`, `SelectionCardController.select_unlisted_band` when the hex's roster lacks it), carry
  the `From` picker (`_build_from_row`, one control for the panel's forms and both sheets), default to the
  member with a standing link, else the one nearest a band of theirs it knows (`_sender_for_people`), and
  survive the page's re-render (`_peoples_sheet_is_for`).

## Hostility and the Peoples tab

A hostile people's row carries the danger line `Hostile since turn N · <who> attacked first`, offers
**Offer peace…** in place of **Propose a treaty**, and greys the dealings the sim refuses while hostile with
`HudWarnVocab.HOSTILE_REFUSAL`. A gift stays open. Promises and contracts are read in the Where they work
panel, not on the row.

## Harness

`command_guard` drives every new verb and form through the real parser, with the destination BandId and
entity stated for `demand_leave`, `offer_stay` and `propose_peace`, and the reply `counter_stay` for the
paying counter. `ui_preview`'s `warn_off` chapter renders every panel state, the name marks, the waiting line and orb entry, the form's isolation, the view
following the stage, the sheets, the Peoples row and danger line, a narrow stage, and a real map at 38 places,
far zoom and a real 3840x1050 frame (the harness asserts the image's size; the window is borderless for it, since
the desktop clamps a bordered window's height), each with asserted claims: the form's layout and text size, the
Back round trip, each kind of place (Farm, tended patch, patch, deposit, land, herd by species) with its name and
icon, the `2 / 3` stepper, the reveal on open, the picked hex wholly in the clear area and clear of the card (at 1920x1080,
3840x1050 and interface scale 1.15), and the centring of the tile card's name marks. `map_preview`'s places states assert the shade, each state's
lit hex, the wrap seam, far zoom and the worked outline's colour for a player who is not faction 0.

## Key scripts

| Script | Purpose |
|--------|---------|
| `ui/hud/hud_warn_vocab.gd` (`HudWarnVocab`) | Every word, key and command const of the arc; static funcs only for source wording |
| `ui/hud/WarnOffState.gd` | The section's model, with the source-matching and who-works queries |
| `ui/hud/WarnOffPlaces.gd` | The places model and the look table of each state, shared by panel, mark and map |
| `ui/hud/WarnHexMark.gd` | The small hex swatch control, and the shared hex-edge polyline (dashed, dotted) |
| `ui/hud/WarnPlacesPanel.gd` | The Where they work card: header, counts, picked place, stands box, actions |
| `ui/hud/WarnPlacesController.gd` | Owns the panel and the places view: open, step, pick, actions, `view_now()` |
| `ui/PlacesLayer.gd` · `assets/overlay/places_shade.gdshader` | The map's shade, place marks, glow, worked and picked outlines |
| `ui/HexRegionBorder.gd` | The one outer border of a group of touching hexes, shared by the map's people borders and `PlacesLayer` |
| `ui/hud/PromiseGate.gd` | The break-your-word question and its classifiers |
| `ui/hud/WarnSourceNames.gd` | Herd id to species label for source sentences |
| `ui/hud/WarnOffController.gd` | The soldiers send and its block, the map pick on a source |
