---
paths:
  - "clients/godot_thin_client/tools/ui_preview.gd"
  - "clients/godot_thin_client/tools/ui_preview/**"
  - "clients/godot_thin_client/tools/ui_preview.tscn"
---

<!-- Split out of .claude/rules/client/test-harnesses.md, which was itself extracted from
     clients/godot_thin_client/CLAUDE.md at blob 20553fb8f9b193b80338a8c06765d511b81b601e.
     The pseudo-table cells this file carries were re-wrapped at 100 columns; no wording changed. -->

# The `ui_preview` harness

The HUD PNG-walk harness and its chapter decomposition.

## `tools/ui_preview.gd` / `.tscn` + `tools/ui_preview/**`

Dev-only preview harness: instances the real `HudLayer` with canned selection/targeting data,
renders each state, and saves PNGs to `ui_preview_out/` (gitignored).

**A state lives in the CHAPTER that owns its arc, not in `ui_preview.gd`** — see "The harness is a
manifest; the states are chapters" below for the layout and where a new state or fixture goes. The
one-card selection layout has its own states — `tile_panel_land` / `tile_panel_no_forage` /
`tile_panel_herd` / **`tile_panel_crowded`** (3 bands + 2 herds: every row visible, drawer capped,
dock not scrolling — the frame the cap is judged on) / **`tile_panel_land_sticky`** (the
sticky-selection ASSERTION, driven through the REAL path: it instances MapView, wires Main's two
signals, clicks the crowded hex, clicks the land row, and replays whatever
`refresh_selection_payload` answers — the payload must not be `"unit"` and the land must still be
lit. Proven to fail with MapView's `select_occupant` `"land"` branch removed) /
**`tile_panel_deselect_keeps_tile`** (the twin ASSERTION for the MAP-click deselect, same idiom — a
real MapView with `set_fow_enabled(false)`, Main's three signals, `handle_hex_click` on a lone herd
and then on an empty hex — asserting the empty hex stays `selected_tile`, the occupant selection
clears, and `refresh_selection_payload` answers `"tile"`. The first click is load-bearing: the clear
branch only arms once an occupant is selected. Proven to fail on both the tile and the payload with
MapView's `selected_tile = Vector2i(-1, -1)` restored) / **`tile_panel_occupant_cycle`** (the
ASSERTION for issue #429 and for the LAND stop that completed it — re-clicking a hex cycles through
everything the tile PANEL lists, not just its bands — same idiom again: a real MapView with
`set_fow_enabled(false)`, Main's FOUR selection signals **plus the `roster_occupant_selected`
relay**, and repeated `handle_hex_click` calls on a hex holding one band and TWO herds, the smallest
stack that can prove every half of the issue. Eight assertions: click 1 lands on the band (bands
still win the first click, the land being the ring's LAST stop), click 2 advances PAST it to the
first herd, click 3 to the second (a multi-herd hex is not stuck on `herds[0]`), the cycled herd
survives the next snapshot's `refresh_selection_payload` → `reapply_selection` (the HUD's
sticky-choice auto-pick does not steal it back), **click 4 reaches the LAND**, **the LAND likewise
survives the next snapshot** — the assertion that catches the failure the `land_selected` →
`show_land_selection` → `note_choice_tile` seam exists to prevent, since the auto-pick fires on
exactly the two-empty-occupant-dicts state the land IS — click 5 WRAPS past it to the top, and a map
re-click after a PANEL roster-row click continues from that row, the property the identity-derived
advance buys.

**The roster relay is the load-bearing half of the wiring**: it is what re-enters `select_occupant`
mid-click, so reading `cycle_index` back out of the member instead of taking it as a parameter fails
this state. Proven to fail on exactly that mutation, and the land pair proven to fail (4 assertions,
this state's three plus the toggle's) when `Hud.show_land_selection` drops to a bare
`_selection.select_land()`. A **PNG-less companion block** rides after it for the smallest ring that
has a land stop — ONE herd, no band, re-using the deselect fixture — asserting the herd ↔ land
toggle in both directions and its wrap) / `tile_panel_unseen` (remembered hex: chips + land row +
the unknown-contents note, NO occupant rows) / **`tile_panel_unexplored_own_band`** (the pair of FoW
rules colliding: an UNEXPLORED hex holding your own expedition, with the LAND row clicked through
the real handler — no terrain rows AND a non-empty roster, the two conditions that between them once
hid every child of the drawer. Four assertions, two of them preconditions, asked of
`%OccupantDetail` itself because a PNG cannot tell a blank drawer from one that rendered fine.
Sabotage-verified against the unconditional roster skip) / `tile_panel_band` (the Band/City pointer
line, not a blank gap, **plus the drawer's VERB ROW** (issue #529) — the five ids of
`HudComposeVocab.BAND_VERBS` in order (`EXPECTED_VERB_IDS`, read off `HudWidgets.VERB_BUTTON_META`) —
and its behavioural ASSERTION: the hex carries three player bands, the SECOND is selected through the
real list path, and pressing the REAL Move must put the HUD into move-band targeting for **that**
band (302), not the faction default `_player_band` (301); `tile_panel_crowded` additionally asserts
the no-panel fallback shows exactly ONE verb row, the same five in the same order)
(`tile_panel_feed_shown` — `R` on, both growing left-dock cards
fitting — is RETIRED with the command feed; there is one growing card in that column now, and
`predator_feed` went with it, its alert styling having moved into `HudEventVocab` and onto the
`event_dock_*` frames below). **The temperature-mortality states** close the chapter (issue #614, `EXPECTED_CHECKPOINTS` 74 -> 104). **The model is seeded in the PROLOGUE**, beside `TileClimate.set_cut_points`, so it is live for every frame in the walk: a fixture sitting outside the survivable range must not be the one place the HUD still hides that, which is the whole of #614. Three existing frame families gained the warning and were judged on their merits rather than suppressed — `low_morale` (-2 °C, a band being punished BY the cold, where the ⚠ is the missing half of the drawer's `harsh climate` line), `climate_polar` (-6 °C, still lethal at 1.05 %/turn; **`climate_boreal` at 2 °C LOST its pill when the cold onset moved to 0 °C, and that is the point rather than a regression** — the survival line now lands exactly on the Polar/Boreal climate line, so do not re-cool that fixture to bring the pill back), and the no-pasture glacier (-14 °C, kept because the temperature is what MAKES it a glacier; softening it to a survivable reading would have been a worse lie than the one being fixed). The chapter renders **`tile_panel_lethal_cold`** (`Fair` beside `⚠ Polar · -10.0 °C` in DANGER — it was the defect's own 3.7 °C hex until the onset moved, and **a lethal TEMPERATE tile is no longer a state the game can reach**, so the state demonstrates lethal POLAR ground now), **`tile_panel_lethal_heat`** (the OTHER tail — at 50 °C, hotter than worldgen can produce, because the heat onset is 40 °C and calibrated to the range issue #622 opens up), **`tile_panel_lethal_near_line`**, **`tile_panel_survivable`** (the ABSENCE) and **`tile_panel_lethal_bandless`**. Twenty-four assertions, made on the chip SLOT LIST and the chips' faces, INK and hover rather than on the pixels, because no PNG can prove a missing warning is missing for the right reason (a tooltip does not render into a static capture at all); a frame-less sixth state at −80 °C proves the model's cap is what the rate comes out of (the cold cap only begins to bind at −57.14 °C and clips by hundredths of a percent there, so a fixture at the edge of the future range could not tell a capped rate from an uncapped one). **`tile_panel_lethal_near_line`'s temperature is DERIVED from the published onset** rather than typed: at a literal `5.98` it was stranded 6 ° inside the survivable band by the retune, which would have turned it silently into a second survivable-tile frame. **A seventh, frame-less block asserts the THREE-WAY BRANCH itself** — a hair either side of each onset, a reading between them, and the two tails priced at equal distances to prove their slopes differ — because a chip exercises ONE arm per frame and a single-tail bug would leave every frame above looking correct.

> #### ⛔ THE ASSERTIONS THAT SURVIVED THE MERGE INTO ONE CHIP
>
> The warning was its own `survivability` pill for one iteration and is now a ⚠ prefix + `DANGER` on the CLIMATE chip (four pills on the strip is more than a player reads). Three claims changed shape and are the ones worth keeping:
>
> - **The SLOT LIST is identical on both sides of the survival line.** `["sight", "habitability", "climate", "tags"]` lethal and survivable alike — a `survivability` key reappearing here IS the fourth pill coming back, and the frames differ too little to say so.
> - **The tint flip is asserted BOTH WAYS on the patch path.** Because the slot list no longer moves, a tile crossing the line under `reapply_selection` takes the in-place branch, so the node that was red and hoverable is the very node that must come back neutral and inert. The node identities are pinned in the same assertions, or a rebuild could hide a stale tint and still pass.
> - **`tile_panel_lethal_bandless`** — the one path the merge could have re-introduced the original defect down. With the mortality model published and the band cut points absent the chip must still render, `⚠ 3.7 °C`, degrees alone; hiding it (the old `has_bands()`-only gate) was cosmetic when the warning lived elsewhere and takes the ONLY warning off the card now. Its companion holds the other half: survivable ground with no cut points still renders NO chip, so the fallback cannot degenerate into "always show something". The state restores the prologue's cut points afterwards — they are a per-run constant every later frame's climate chip is drawn from.
>
> `tile_panel_lethal_near_line` keeps its own claim through the move: the `<0.1%` bound and the absence of a `0.0%` or a minus sign are now asserted on the CLIMATE chip's hover.

All twenty-four sabotage-verified, each restored. The original ten, in three runs: deleting the pill's descriptor (6 fail), reverting the Climate chip to the band alone plus dropping the lethality gate (3 fail), and breaking the mirror itself — the `abs()` and the `min` cap out of `death_rate` (3 fail, the heat tail and the cap). The four copy assertions, in three more: removing the below-floor branch so a tiny rate rounds to `0.0%` (2 fail); putting the cut clauses back into the cold template (4 fail, the exact-wording and the absence claims together); and coarsening `CHIP_CLIMATE_FORMAT` to whole degrees (3 fail, every climate-chip claim). The merge's own, in four: restoring the `has_bands()`-only gate (3 fail, the bandless state); treating every tile as lethal (5 fail, every survivable-side claim); dropping the ⚠ prefix and the `DANGER` tint (7 fail); and re-adding a separate `survivability` descriptor (5 fail — the slot-list claims AND both patch-in-place claims, which is what says the flip assertions really are watching the rebuild boundary).

Part 2 (the compose sheet) adds **`tile_panel_compose_forage`** /
**`tile_panel_compose_herd`** (the hunt sheet with its work-party section) /
**`tile_panel_compose_gated`** (a locked rung greyed AND its gate reasons rendered beside it, inside
the sheet) — all three must show the map UNDIMMED behind the sheet — and **`tile_panel_standing`**
(the CLOSED read state on a worked source: `⇊ 4 foragers · +2.74 /turn ⚠ · only 2 of 4 working`, the
⚠ and the note being the same two INDEPENDENT flags a Band-panel Current-actions row carries). Plus
four behavioural ASSERTIONS, each proven to fail before it was trusted: a snapshot
(`reapply_selection`) leaves the sheet OPEN, the same refresh CLOSES it when the subject is swapped
(the half that proves the first is not vacuous), starting move-band targeting closes it, and — with
a sheet and targeting BOTH active, the only configuration that can tell the order apart —
`Main.escape_claimant` answers `compose_sheet`.

**A state that exists to judge the picker/stepper/forecast/gate reasons must call the harness's
`_compose_forage` / `_compose_herd`** (which open the sheet); the drawer alone now shows only the
summary + button.

**FOUR ASSERTIONS WERE REPOINTED WHEN THE TOP-RIGHT HUD BLOCK WAS RETIRED** (issue #450 —
`TurnBlock`, `TopBar` and their eight Labels are deleted from `HudLayer.tscn`), and three of them
were about the same thing: the top-bar `⚒ Your people know:` strip. `world_reset` asked whether the
strip was visible before and after `reset_world_state()`; `two_meter_split` asked whether it named
Penning; `forage_fodder_known` asked whether it named the fifth track.

**All three now ask the CACHE** (`_topbar.faction_tracks` / `faction_knowledge`), which is a better
witness than the label was in every case — it is what the reset exists to clear, and what the
faction page's KNOWLEDGE zone reads — and `two_meter_split`'s is now an EQUALITY against its
fixture's own part-learned 0.45, where the strip's test was mere presence (it rendered a track at
any progress above zero). The fourth is `event_dock`'s: the readout block's authored-width claim is
**deleted** with the region it measured, and its `SIDE_TOP` clearance claim is re-aimed at the
**RIGHT DOCK**, which is what a top bar now shares a vertical band with — the `ContentRow` begins at
the top of the screen with `TopBar` gone.

**A chapter that touches a deleted node does not fail politely**: the three strip sites raised
runtime errors that ABORTED their chapters mid-way, which showed up as 40 missing `PASS` lines and
one unrelated-looking failure three chapters later, so grep the harnesses for a node's name before
deleting it from the scene.

**The frame set IS a STRICT BIT-IDENTITY REFERENCE — 274/274 frames byte-identical across
consecutive runs**, the property a HUD decomposition pass leans on: a frame that varies cannot be
pixel-diffed to prove a refactor changed nothing. Two runs of *identical* code used to differ in
**all 184**, and closing that took THREE fixes, not one. (1) **Animation time is frozen**
(`Engine.time_scale = 0.0` at the top of `_ready` — the `map_preview` / `blend_probe` treatment).
(2) **The canvas is pinned AND the maximize is taken DELIBERATELY.** `project.godot` opens MAXIMIZED
and macOS applies — and re-applies — that asynchronously: one measured run rendered **177 of its 184
frames at the monitor's 5120x1410 instead of the intended 1500x900** while the next rendered all 184
at 1500x900, so the runs disagreed on the HUD's LAYOUT (most frames were being judged at a width the
HUD never ships at), and even with the canvas pinned, *whether a run ever passed through the wide
window* left two byte-distinct clusters differing by ±1 on the antialiased edges of ~85 frames
(`window/stretch` is `canvas_items`/`expand`, so every control draws at a fractional 0.78 scale and
every edge is a coverage blend). Dodging the maximize is not available — a late one still landed
mid-run after 30 stable frames — so `_stabilize_canvas` ASKS for it, undoes it, and holds the canvas
for 30 CONSECUTIVE frames before state 1; `_ensure_canvas` (from `_settle`) and the `_capture`
geometry guard then never have to spend a frame mid-run, which is what keeps every state's
layout-pass count equal between runs. (3) **`BandCityPanel.config_path_override` is isolated**
alongside `NarrativeForkPanel`'s: the harness was writing the developer's real
`user://band_city_dock.cfg` (found holding its own `edge=2` / `tab="band"`) and READING the tab back
out of it, so `tile_panel_band` rendered the empty `work` zone in one run and `band` in the next off
nothing but that leftover file — it now asks for `ZONE_BAND` explicitly, the rule
`band_panel_preview` already carries.

**The freeze moved exactly 30 frames and every one was checked, not assumed**: 27 changed only in
the turn orb's calm breath — `0.5 - 0.5 * cos(t)` is at its FAINTEST, smallest instant at phase 0,
so `_pulse_time` is seeded to a quarter period (the breath's midpoint) rather than left to
degenerate; `tile_panel_band` and `herd_corral_under_herded` moved because the OLD frames were WRONG
(an empty work tab; a STALE capture whose rendered cap contradicted its own passing assertion); and
`telling_live_oral_arrival` now shows both pages mid-crossfade instead of only the outgoing one.

**A TWEEN IS THE HAZARD A SHADER `TIME` TERM IS NOT** — `TIME` still evaluates at t = 0, but a
`Tween` at `time_scale = 0` never advances AT ALL, so a page turn pins at `progress = 0`, i.e. the
page BEFORE the turn. `_settle` therefore drives every live tween to its END with one oversized
`custom_step` (`_flush_tweens`), and the ONE state that must capture a turn in flight calls
`_settle(false)` after stepping it a fixed 40% of its own duration — a chosen phase instead of a
raced one. TellingPanel's page turn is the only `create_tween` in the whole client.

**RE-CHECK RULE for anything animated added later** (the same one `map_preview` and `blend_probe`
carry): an AMPLITUDE term (`A * sin(t)`) — or any tween — vanishes or degenerates at phase 0, and a
frame that is deterministic because its subject disappeared is worse than one that varies, whereas
an offset or a midpoint idiom (`0.5 + 0.5 * sin(t)`) survives; classify the new term, and drive any
new tween, before trusting the freeze.

**A FIELD-PAIR GUARD rides on every frame:** `_guard_frame_herd_fields` deep-scans every herd
Dictionary the HUD holds as a state renders (plus every herd handed to `_compose_herd`) and FAILS
the run when `herders_needed_if_managed < herders_needed`, or when a herd carrying herders does not
carry the two EQUAL — the sim's `would_be_herders_needed` is `herd_herders_needed` minus its
ownership gate, so they diverge only on a not-yet-owned tameable herd
(`_tame_worker_cap_herd_fixture`: 0 and 10). It exists because `_under_herded_corral_fixture` set
only `herders_needed` while `DrawerComposeController._forecast_worker_cap` floors the INVESTMENT
rungs on `herders_needed_if_managed`: the floor read 0, the cap collapsed to 1, and the frame
rendered the exact opposite of the cap it documents with NOTHING logged. Managed fixtures now set
both through `HerdFx.set_managed_herders` (the guard caught two more half-set ones the hour it was
added), and it is proven non-vacuous by dropping the second field again — which fails the run.

**The forage-vector states (#426)** — `forage_three_accounts` / `forage_three_accounts_overdraw` /
`forage_dead_season`, built on `_hay_meadow_tile_fixture` / `_dead_season_tile_fixture`. They are
the first forage fixtures to pay anything but provisions, and both write their per-policy ROWS out
by hand rather than taking `BaseFx.seed_forage_rows`' derivation, which seeds the non-food accounts
to 0 by design — the "genuinely non-derivable row" case that helper's own docstring names.

**The hay meadow's two accounts bind DIFFERENTLY on purpose** (food is slow to gather off ground
that carries plenty, hay comes in fast off a meadow that regrows little), which is what makes a
per-account `min(w × per_worker, ceiling)` and a per-account overdraw verdict observably different
from ones applied to a total. **Its third account was TRADE**, retired with the axis by arc #527, so
these fixtures carry food and fodder alone. (Its column was once deliberately non-monotone — `Deplete`
carried a ×4 market markup that put its cell above Eradicate's — and the harvest-floor arc had already
retired that markup before the account went, since a deeper floor earns more only by taking more
BIOMASS.) Eight assertions ride them, each sabotage-verified to fail.

**The ZERO-CREW pairs** — `forage_unstaffed` / `forage_unassign` and their hunt twins
**`herd_hunt_unstaffed` / `herd_hunt_unassign`** — are judged as pairs, never singly: a crew of 0 is
an unassign on a source this band works and a no-op on one it does not, and only the pair can show
that the button, the rename and the improvement control all key off the same test (the rule is in
`labor-ui.md` → "A CREW OF 0 IS THREE STATES"). The hunt unassign state opens the sheet at its
STANDING crew first and asserts the improvement control is there, so its absence at 0 is a change
rather than a herd that is never offered a rung.

**The CORRAL-GATE pair `herd_corral_gated` / `herd_corral_ungated`** (they replaced
`herd_corral_locked_both` / `herd_corral_locked`) is an A/B on ONE fully-tamed herd with only the
faction's Penning moving between them — and the FIXTURE is the load-bearing part: the improvement
control offers one rung, so a gated Corral needs Tame retired, and the part-tamed herd those frames
used to stage renders an offered **Tame** and no gate at all. `two_meter_split` stages the same
shape for the same reason.

**Since the compose sheet stopped rendering a KNOWLEDGE-only gate at all, the A/B reads "no control"
→ "a live box" rather than "a Label" → "a live box"** (the claim is unchanged and sharper — the
animal is identical across the two, so Penning alone produces the offer), and the gated half is now
one of the two frames the SUPPRESSION rule is judged on, `forage_cultivate_locked` being the plant
one: each asserts the ABSENCE of any improvement control, no crop list, and — in the same frame — a
LIVE teaching line naming the craft being earned, which is what makes the removal a progression
rather than a hole. The gated control's SHAPE moved to a SOURCE gate that survives
(`improvement_offered_gated`, re-fixtured onto a TENDED patch on ground that will never take seed,
with Seed Selection KNOWN — `Sow`'s site refusal is the only source gate this sheet can still render,
`Cultivate` gating on knowledge alone and `Corral`'s ownership half being unreachable where only the
next rung is offered), and `forage_sow_locked` pins both halves at once by staging BOTH kinds of
reason and asserting the ground's refusal leads while the knowledge line appears nowhere.

**`forage_cultivate_stressed` IS THE POSITIVE HALF OF THAT MOVE, and it was asserting the bug.** No
rung on either web carries a health gate (`labor-ui.md` → the gate reshuffle's callout), so a Stressed
patch with Cultivation known OFFERS Cultivate; the frame's four claims are the non-Thriving
PRECONDITION, the live checkbox, the crop list beside it, and the ABSENCE of the retired ecology
refusal anywhere on the sheet. The needle for that absence is a chapter LITERAL
(`RETIRED_PHASE_GATE_NEEDLE`), the vocabulary const having gone with the gate. Sabotage-verified by
restoring the phase term: exactly those three claims fail — the precondition rightly does not — while
the gated frame beside them stays green.

**Re-fixture, never re-describe**: a frame whose stated subject stops occurring must get a fixture
that brings the subject back, since rewriting the comment lowers the bar to whatever the code
happens to do.

**The two-axis guards (#442 review).** `herd_compose_crew_noun_after_pen` pins that the sheet's
EYEBROW cannot be resolved against a stale improvement: tick Corral on a pen-ready herd, then open a
WILD herd's sheet — the header must read `ASSIGN HUNTERS`, not `ASSIGN HERDERS`, because
`ComposeState` does not clear `_hunt_improvement` on a source change and the eyebrow is built BEFORE
the re-seed. Its third assertion (the stepper's own axis) deliberately stays PASS under the sabotage
that fails the other two — the stepper was always right, and the header disagreeing with it IS the
defect. ⛔ Its companion is RETIRED: *"a PNG-less guard beside `quick_hunt_note` covers the same axis on
`Hud.quick_assign_hunters`."* Both existed because a reviewer found what neither the harness nor a
screenshot showed, and the first one still does — what went is the SHORTCUT, not the axis rule. The
`quick_hunt_note` frame and that guard left `chapters/tile_panel.gd` with the map's double-click
quick-hunt (`map-renderers.md` → "RETIRED — the double-click quick-hunt"), taking
`EXPECTED_CHECKPOINTS` 123 → 120 with them; the axis itself is a property of
`Hud._emit_assign_labor`, which the herd compose sheet drives through the same seam.

**The CHECKBOX-VISIBILITY pair rides on `herd_corral_ungated`** (#445): the offered box's
`unchecked` art composited over `HudStyle.PANEL_SOLID` must clear `CHECKBOX_INDICATOR_MIN_CONTRAST`,
and the `checked` art's colour with brightness divided out must sit within
`CHECKBOX_TICK_COLOUR_TOLERANCE` of `SIGNAL`.

**Neither is phrased as "an override is set", deliberately** — the first cut of that fix set
`icon_normal_color`, which a `CheckBox` ignores entirely, so an override-shaped assertion would have
passed on a control that rendered nothing; and the ticked half asks about HUE rather than contrast
because the stock tick chip is light and clears a contrast bar unchanged. Both sabotage-verified
against removing the `apply_checkbox` call.

**`turn_orb_unworked_rung`** is the neglect-clock frame: a 6-patch control set plus an under-crewed
herd, asserting that an improved source with NO crew raises a row, that a WORKED one and a RIVAL's
do not, that the countdown reads off the wire (`0` = biting now) and that a source with
`hasNeglectGrace == false` renders no countdown at all — the collision that bool exists to prevent.

**Writing it exposed a live defect**: the attention producers run BEFORE `ingest_snapshot_bands`
(load-bearing for the decline diff) but were asking the labor model for crew counts, i.e. LAST
turn's roster — so every improved patch alarmed as unworked on the first snapshot after a load. The
roster is threaded in now.

**The EVENT-DOCK block (issue #272)** runs last before the icon probe and instances a real
`EventDockPanel` — its own CanvasLayer, like the `tile_panel_band` band panel — then frees it, so it
cannot leak a reserved strip into the other ~239 frames. `Main` owns the reservation fan-out and is
never instanced here, so the harness pushes `reservation_changed` into `Hud.set_reserved_inset` by
hand; that is what makes the frames show the HUD reflowing off the strip. Five states:

**`event_dock_bottom`** (the shipped default — bottom edge, 2 rows, the `notable` floor,
opened-and-closed first so the alerts are READ and the bar is the plain newest-first one),
**`event_dock_top_expanded`** (the other edge with the log open — the bar must be a one-line TITLE,
asserted at exactly one row, and not a second printing of the log's own newest turn-group),
**`event_dock_everything_expanded`** (the `routine` floor, i.e. everything the retired feed carried,
with the log scrolling internally), **`event_dock_alerts_only`** (one row, alerts only — the
`status=feral` row must survive as a `cultivate` kind PROMOTED by its detail token, and every
receipt must be gone) and **`event_dock_pinned_alert`** (4 rows over a FRESH ingest, so the alerts
are unread again and the OLDEST event — a raid five turns back — holds the leading slot above three
newer Notable rows).

**Eleven PNG-less assertions ride the same block**, each saying something no picture can. The `seq`
family: the fixture's **two byte-identical turn-47 raids survive as TWO events** (the de-duplication
fix — under the old `tick\|kind\|label\|detail` signature they collapsed into one, so two wolf packs
raiding one band in one turn were reported as a single raid), a row with no usable `seq` ingested
twice **lands once** (the signature fallback still de-dupes), and two rows both carrying `seq: 0`
**do not collide** (`0` is the sentinel for "never pushed", not a key).

**The ROLLBACK trio** is the one to keep green: `CommandEventLog` is checkpoint state, so a restore
replays events REUSING sequence numbers the client has seen, and the harness drives exactly that — a
batch, a `reset()` (what a full frame does), then rows reusing those `seq` values with different
labels, asserting the new rows are held and the replaced ones are gone.

**The BAND-LABEL trio**: the sim's positional `Band 3` becomes the roster's own name, an id the
roster does not know is left alone, and the substitution **stops at a digit boundary** — a fixture
that CONSTRUCTS `"Four left Band 3 for Band 30"`, since the sim names only one band per label today
and no live event reaches the trap, which would make the assertion decorative.

**The IGNORED-KIND set** (eight) asks the STORED pool, never the rendered rows — "ignored" is a
stronger claim than "not shown", and a rendered-scope assertion narrows silently to whatever is on
screen: both inlets (`ingest_events` and `note_system`, the second being the one every live
`command_echo` actually arrives through, so a filter covering only the first would look right and do
nothing), the `seq` slot the dropped row must not burn, and the `Everything` floor with both
channels on — each beside a positive companion in the same batch, a genuine `system` fault and a
world event that must survive, without which they would all pass on a dock that ignored everything.
Sabotage-verified twice, and the two mutations fail DIFFERENT subsets: moving the filter into
`_visible_events()` fails the four pool-scoped assertions while the two visible-scoped ones stay
green (the render-scope blindness, demonstrated rather than asserted), and moving the ingest test
after the de-duplication fails the `seq`-slot one alone.

**The PERPENDICULAR-INSET set** (the live bug: a top bar drawn over a left-docked band panel)
instances a real `BandCityPanel` docked LEFT — a literal reservation width would prove nothing about
two rects actually clearing each other — and renders `event_dock_inset_left_panel` /
`event_dock_inset_bottom_panel`, asserting the bar's `offset_left` equals that panel's reserved
width, that the two global rects do not intersect on EITHER edge, and that the reservation the bar
publishes is unchanged. It takes a **negative control first, on the same two live nodes**: at zero
inset the rects genuinely DO overlap, so the claim is not satisfiable by two panels that happen
never to meet.

**The CO-EDGE set rides beside it** — `event_dock_co_edge_top` / `_bottom` / `_collapsed` /
`_control` / **`_expanded`** (the last being the only one with the log OPEN, i.e. the TALLEST the
displaced strip gets; it adds `_assert_strip_within_viewport`, which asks whether `_edge_offset +
_cross_axis_size()` still lands inside the viewport and PRINTS the slack, since the two clamps
governing those heights sum to 1.1 of the window and only their absolute caps keep the pair under
the 1080-px canvas floor — see `event-dock.md`), the bar and a `BandCityPanel` on the SAME
horizontal edge (the reported bug: the bar drawn over the panel), asserted as rect non-overlap
behind its own zero-offset negative control, with the collapsed and other-edge cases as the two
claims a latched or edge-blind offset would fail. `Main` is not instanced here either, so the
chapter restates the offset sum from the live panel's `get_dock()` / `current_reservation_size()`;
`_assert_bar_clears_co_edge` guards vacuity on the HORIZONTAL band, the opposite axis to
`_assert_bar_clears`, because two things on one edge share a vertical band for free. Spec in
`event-dock.md`. The **HUD-furniture** half rides beside it — the bar must clear the left dock, the
right dock and the top-bar readout block even with nothing docked at all, which is the case the
first inset fix got wrong — plus three assertions that each of those regions renders no wider than
the AUTHORED width the bar is bounded by, so a scene edit that outgrows a column fails here instead
of overlapping in play.

**`_assert_bar_clears` is what keeps those honest**: it refuses to pass on a bar/region pair that
shares no vertical band. The HUD's regions sit in different bands — a bottom bar is in the
`BottomBar`'s, a top bar in the `TopBar`'s, and only a bar tall enough to reach the `ContentRow` can
touch the docks — so "these rects do not overlap" is true for free of most pairs, and the first
version of this block passed with the fix reverted. Each claim is therefore made on the edge where
it bites: nav backing + turn orb on `SIDE_BOTTOM`, the readout block on `SIDE_TOP`, the two docks
with the log EXPANDED.

**The PROSE-RENDERING set** states its guarantee as a general property rather than a spot check: no
Label the dock renders may contain a `=`, guarded by two preconditions so it cannot pass vacuously
(the scan saw labels at all, and the pool really does hold raw `key=value` details for one to have
leaked from). Beside it, `detail_phrase` is driven directly for the cases a rendered row would pass
while silently DROPPING the fragment — an unknown value, an unknown numeric key, the reported
`category=settle_site at (64,36)`, a value containing a space (`species=Grey Wolf`, which a naive
split loses), and the hidden keys. Beside it the same discipline covers the wire's `{:.3}` casualty
numbers: no rendered detail may show a trailing-zero decimal, scanned over the rendered labels AND
`detail_phrase` across the whole retained pool — **the pool half is not belt-and-braces**, it is
what stopped the claim going vacuous when the one row carrying a padded number drifted outside the
log's five-turn window and the on-screen scan passed with the trim reverted. Driven cases pin the
rest: a fractional `1.750` survives un-rounded (the assertion that stops someone "simplifying" the
trim into an `int()`), a whole `2.000` loses its padding, a bare `100` is left alone (`rstrip("0")`
would answer `1`), and the label's own `killed=` is not repeated beside it.

**The casualty fixtures carry the sim's REAL wire shape** — `killed=`/`wounded=` at `{:.3}`, never
an invented `losses=` key — because the tidier fixture is exactly what made the scan vacuous the
first time.

**The WIDTH-CAP pair** asserts both halves — the strip equals the available band at the normal
canvas and equals `MAX_STRIP_WIDTH`, centred, at `ULTRAWIDE_WINDOW_SIZE` — because a cap hard-wired
on fails the first and one hard-wired off fails the second; that one state renders outside
`_ensure_canvas`'s pinned-canvas guard (which exists to keep every OTHER frame comparable) and
re-pins after, and it is the only frame in the set that reaches the configuration the complaint came
from.

**The OVERLAY pair** covers what the dock owes for floating over live map: real presses driven
through `Viewport.push_input` against the harness's own `_unhandled_input` (which stands in for
`MapView`'s hex picking), **sampled over nine points across the bar's rect** — the centre alone
lands on a row and is consumed whatever the root and card do, so it passed with both of their
filters set to `IGNORE` — with a precondition that a press on open canvas DOES reach
`_unhandled_input`, so a probe that never fires fails instead of passing everywhere.

**That precondition earned its keep twice**: the first attempt read `gui_get_hovered_control()`,
which answers "nothing" in this harness even over a `PanelContainer` that certainly consumes, and
the second found the harness's own full-rect backdrop `ColorRect` swallowing every press (it is
`MOUSE_FILTER_IGNORE` now — it stands in for a `Node2D` map that consumes nothing). Beside it,
`event_dock_over_bright_terrain` renders the strip against a pale field, since every other frame in
the set puts it on near-black and its opacity was never under any pressure. **"Nothing moves down"**
is asserted the same way — on `SIDE_TOP`, against both `LayoutRoot` offsets (taken on the bottom
edge it was true for free), with a negative control pushing the same size under a different id to
prove the reserved-inset path still works and it is the event dock that is exempt. That mirror
consults **`Main.MAP_ONLY_RESERVERS` itself** rather than restating its answer, so emptying that
table makes the harness fan out exactly as the live client would. A birth passing the DEFAULT floor
is asserted beside them — `born` shipped Routine, i.e. invisible unless the player chose
"Everything", and a rung table is one dict entry from that regression. Plus the expanded bar being
one row, and **the strip yields to the map** — measured as a PAIR, the widest bar with the log
closed AND the log open (which collapses the bar to one title line), because those are alternatives
rather than addends and neither is the worst case by inspection. Thirteen of them are
sabotage-verified, run in isolation so each says what it catches — rendering the raw detail leaks
`at=18,31` into the `=` assertion, gutting the generic fallback fails both unknown-token claims
while the table-driven ones correctly still pass (they test a different layer), removing the width
cap fails the ultrawide half, and hard-wiring it on fails the narrow half AND three clearance
claims, a 1280 strip in a 1216 band overhanging both columns — emptying `MAP_ONLY_RESERVERS` fails
"nothing moves down" (and turns every clearance claim VACUOUS, since a pushed HUD no longer shares a
band with the bar: a loud failure either way, never a silent pass), and zeroing the two column
widths fails all five clearance claims non-vacuously plus the three authored-width ones. Plus:
making `reset()` keep `_seen_seq` fails the rollback one, treating `seq: 0` as a key fails two, a
plain `String.replace` in the band substitution fails the boundary one, and hard-zeroing the dock's
`offset_left`/`offset_right` fails all three inset assertions while correctly leaving the zero
control and the reservation-unchanged claim green. It isolates a THIRD prefs file,
`EventDockPanel.config_path_override`, for the same two reasons as the second: the dock persists its
edge / row count / detail floor / channels and these states walk all four.

**The TWO-LINE FACE block (`chapters/button_faces.gd`, issue #383)** runs late in `CHAPTERS`, after
the event dock, and adds NO frame — it renders into an offscreen `SubViewport`, so the frame count
and the bit-identity claim are untouched. A face needing two font sizes is child `Label`s beside an
empty-`text` Button, and `font_color` — plus Godot's own disabled fade — reaches a Button's `text`
and nothing else, so a state coloured through the theme alone moves the BOX and leaves both lines
bright: an unavailable control that reads as available, visible only in the disabled/variant case
and so invisible in an ordinary screenshot. The chapter renders the hand-built face builder
(`_policy_rung_cell`) enabled and DISABLED and compares the PEAK LUMINANCE inside each line's own rect —
the state no live caller reaches today, hence the half nothing else can see. (Its CALLER half drove the
crew-target pills, which retired with the crew stepper, #871.)

**It is measured on pixels, not on "an override is set"**, the `_checkbox_indicator_contrast`
lesson: an override-shaped assertion passes on a control whose override reaches nothing the widget
actually draws with, so what is asserted is that the tint reaches the RENDERED GLYPHS. The peak is
read rather than a contrast-against-the-panel, because the disabled stylebox fades the box UNDER the
text and a contrast measure would conflate that with the fade being asserted.

**PIXELS CANNOT SAY HOW A LINE GOT DIM, which is why the `modulate` claim sits BESIDE them rather
than inside them** — a face dimmed by `modulate` (the double-dim `_policy_rung_cell`'s note rejects,
since it multiplies the box the disabled stylebox has already faded) reads to a luminance measure
exactly like a properly tinted one and passes every reading in the block.
`_face_modulate_is_identity` is what refuses that shape, asked of both states; the first cut of this
guard had the rationale backwards and would have shipped the forbidden implementation fully green.
Measured: `INK` 0.93 → `INK_FAINT` 0.50 on line 1, 0.70 → 0.39 on line 2, against a
`TWO_LINE_FACE_MIN_DIM` of 0.10, with an ink-floor precondition so the dim claims cannot pass on a
face that drew no glyphs. Sabotage-verified FOUR ways, each failing a DISJOINT subset: giving
`_crew_target_pill`'s second line a literal colour fails both caller-half second-line claims and the
pill's line-2 pixel claim (`0.93 → 0.93` — the line staying bright beside a faded box, the defect
itself); making `_policy_rung_cell` ignore its `tint` fails both rung pixel claims while the caller
half correctly stays green (a different layer); dropping `selected` from the crew-target caller
fails the two `primary` claims alone; and **repainting `_policy_rung_cell` at full ink with a dim
`cell.modulate` fails the modulate claim ALONE — all four of that rung's luminance readings stay
green (`0.93 → 0.49`, `0.70 → 0.38`)**, which is the demonstration that the two claims cover
different failures and neither is redundant.

**Under `--headless` its four pixel claims are skipped and CREDITED**
(`h._skip_checkpoints`, `_save`'s rule for an uncapturable frame): the chapter is judged on reaching
its end, and before the credit it reported `1 of 5` on every headless run, the one failure on a
clean tree.

Iterate on HUD styling without a server:
`scripts/preview.sh res://tools/ui_preview.tscn`

## The harness is a manifest; the states are chapters

`tools/ui_preview.gd` reached **11,847 lines**, of which a single `_ready()` was **5,945** — and it
took ~104 commits a quarter, a typical one landing 3-9 hunks scattered across it. Two worktrees
adding unrelated states therefore conflicted as a matter of course, and one merge had to reconcile
1,700 changed lines in this file alone. It is now ~730 lines plus a package:

| Path | Holds |
|---|---|
| `tools/ui_preview.gd` | The harness `Node`: `_settle` / `_save` / `_capture` / `_assert_hud`, the canvas + prefs + tween plumbing, the prologue that stands the HUD up, the icon-probe epilogue, `CHAPTERS` + `_instantiate_chapters`, and the one exit `_finish()` |
| `tools/ui_preview/chapters/*.gd` | One `RefCounted` per arc (`hunt`, `forage_crop`, `herd_graze_pen`, `event_dock`, `button_faces`, `forecast_seam`, …), each `run(harness)` plus the fixtures only it uses. A chapter need not render a frame — `button_faces` and `forecast_seam` are both PNG-less, and that is a normal shape |
| `tools/ui_preview/fixtures_*.gd` | Pure `static func` fixtures shared by two or more chapters — `base` (the primitives the other three build on), `band`, `herd`, `forage`, `tile`, `world`, and `rung`, which derives every patch and herd row's `current_rung` from the flags the row already carries and is shared with `map_preview` / `band_panel_preview` / `snapshot_alias_guard` (`test-harnesses.md` → "A fixture's STANDING RUNG is DERIVED, never typed") |
| `tools/ui_preview/node_query.gd`, `readouts.gd`, `compose_vocab.gd`, `input_probe.gd` | Shared `static` helpers: finding a control by identity, reading values back out of rendered text, **the turn-orb popover's rendered rows** (`turn_orb_popover_rows`, which was `turn_orb`'s own `_orb_rows` until `starting_loadout` became a second caller — a helper two chapters need is a shared static, not a copy in each), the compose spine vocabulary, and driving real pointer input through `Viewport.push_input` (the canvas→window conversion, a hover, the two gestures, a wheel notch, a press-and-cancelled-release click, and the `press_left` / `release_left` pair a caller drives apart when the press itself opens a popup) |

**Where a new thing goes.** A state → the chapter that owns its arc. A fixture used by one chapter
→ a method on that chapter. A fixture used by two → a `fixtures_*.gd` `static func`. **`ui_preview.gd`
itself takes a new line only when a whole chapter is added**, which is the property the split exists
for.

**`CHAPTERS` order is load-bearing.** Every state renders into ONE long-lived `HudLayer`, so a
chapter moved is a set of frames changed — `dock_fresh_profile_default` is first precisely so no
later state can leak a preference into it. Append within a chapter rather than reordering.

**The module preloads must stay a DAG.** GDScript rejects a cyclic `preload`, and the land, forage
and herd fixtures genuinely interlock (`food_tile_fixture` seeds forage rows; a herd fixture builds
on a food tile). `fixtures_base.gd` is the layer that breaks it: it holds exactly the primitives
reached from more than one of the three, and depends on none of them.

**A chapter reaches the harness through `h`, never the reverse.** A chapter is a `RefCounted`, so
`get_tree()` / `add_child()` and every `_hud` / `_settle` / `_save` call goes through `h`. `h` is
deliberately untyped: typing it needs either a `preload` of the harness (a cycle) or a `class_name`
on it, and the locals that lose inference as a result are annotated from the harness's own declared
return types where that is possible and left untyped where it is not — which costs a compile-time
check and nothing at runtime.

**The split was verified as a pure refactor, and that is the only way to attempt one here**: all 247
frames byte-identical by SHA-256, and the assertion list — 469 lines at the time — unchanged in
content and order, against a baseline captured first and confirmed reproducible across two runs. The
frame set's bit-identity (below) is what makes that check possible at all. **Do the same for any
later move**: capture the hashes and the sorted `ui_preview: PASS` lines BEFORE touching anything,
and take a control render when something else in the merge could move a frame on its own — that is
how the `button_faces` relocation was separated from the five band-panel frames its merge brought in.

**A BROKEN CHAPTER FAILS THE RUN; IT DOES NOT HANG IT — and `CHAPTERS` therefore holds PATHS, not
`preload`s.** The split's first cut `preload`ed each chapter, which makes a chapter's parse error a
parse error in `ui_preview.gd` itself: the engine answers `Could not preload resource script` and
then `Failed to load script "res://tools/ui_preview.gd"`, the scene's root node comes up with **no
script at all**, and `_ready` — where the whole walk and its closing `get_tree().quit()` live — never
runs. **The process then idles forever**: no PNG written, no `FAIL` printed, no exit status, and the
previous run's frames still sitting on disk looking like a completed set. One such process was found
alive after 59 minutes, and it is invisible to every check we have. The three parts of the fix:

- **`_instantiate_chapters` loads and instantiates the WHOLE roster up front**, before the prologue
  renders anything, and reports a bad one through `_fail` — the harness's `FAIL` token, naming the
  chapter — instead of dying of it. Discovering it mid-walk would leave a half-written frame set,
  which is the same lie one frame at a time.
- **The test is `GDScript.can_instantiate()`, NOT a null check.** `load` on a chapter that does not
  compile answers a **non-null, non-functional** `GDScript`; calling `new()` on it raises
  `Nonexistent function 'new'`, which ABORTS `_instantiate_chapters` — and GDScript answers an
  aborted (non-coroutine) call with the return type's **default**, so the caller sails on. Measured:
  the first cut of this fix rendered ONE frame, printed no `FAIL` and exited 0. `_ready` therefore
  also checks the roster **by count** against `CHAPTERS`, so any future abort in that function is a
  failure rather than a short walk.
- **`_finish()` is the only way out**, and the exit status is the run's own failure tally: a clean
  run exits `0`, a run with any `FAIL` in it exits non-zero, so `grep FAIL` and `$?` cannot disagree.
  **Nothing consumes the status** — no `xtask` task runs `ui_preview`, no CI job does, and the agent
  instructions read the output — so it is free for a caller to start relying on. All five sibling
  render harnesses derive their status the same way; the shared contract is `test-harnesses.md` →
  "The exit status IS the verdict".

**ONE HANG SHAPE THE WATCHDOG STRUCTURALLY CANNOT CATCH: a stall BEFORE the scene loads.** It arms
from its own `_ready`, so a run that never reaches the scene never arms it — and the symptom is
indistinguishable from a slow run: no `FAIL watchdog`, no exit, no PNGs. Observed once for 26 minutes
after an editor `godot --import` pass, where the next WINDOWED launch stalled during window creation;
the log stopped at the OpenGL line, with neither the `[TerrainDefinitions]` load nor `watchdog armed`
after it. **Those two lines are the diagnostic**: a log carrying them has a live scene and a live
guard, so the run is merely slow; a log without them is stuck outside both and will sit there
forever. `--headless` sidesteps it — the compile gate and every non-capture assertion still run
(measured: 163 of the windowed 194 `assert OK`, the rest belonging to states that need a viewport,
plus one `the window never held the pinned canvas` **warning**, which is the dummy renderer being
reported as the driver fact it is rather than counted against the run) — which makes it the fast way
to answer "does this still compile?" without waiting on a display. **It exits 0 on a clean tree**,
so `test-harnesses.md` → "The exit status IS the verdict" reads a headless run the same way it
reads a windowed one.

**Every other hang shape is caught by `preview_watchdog.gd`**, a sibling node in both preview scenes
— see its section in `test-harnesses.md`.

**A textually clean merge of this harness is not a working one.** Merging `main` into the split
auto-resolved `ui_preview.gd` with no conflict and produced a harness that did not parse: the
incoming block called `_find_crew_target`, a helper the split had moved to `Q.find_crew_target`. The
run rendered **zero** frames. Git cannot see that seam, so any merge touching this harness must be
rendered before it is trusted — an empty conflict list proves nothing here.

## `chapters/work_strip.gd` — the work strip on the sheets (issue #877)

Appended LAST in `CHAPTERS`. Four frames: `work_strip_forage_sheet` (an unworked patch, the strip with the
next rung on offer), `work_strip_forage_sheet_rung_card` (the chip pressed, the rung card open),
`work_strip_hunt_sheet`, and `work_strip_worked_sheet` (a worked patch, the chip filling and the footer's
`Show on map`). Two more frames, `work_strip_hands_to_bench_one` / `_two`, put the sim's `hands_to_bench`
sentence on its own line under the worked row's strip (the two-order string reads in full at the sheet's width); an empty sentence is asserted to
draw no label. `crafting_bench` asserts the High order's Priority hover carries the High line and a Normal's
does not.

The claims a frame cannot make: the card is a visible `Window` over the sheet's `CanvasLayer` (read off
`RungCardController.card()`), it dismisses, and an UNWORKED source's footer carries no `Show on map`
(there is no crew to stop or finish). The sheet's strip passes its own wire source to the rung card; a
tile that is not in `forage_patch_lookup` (every `ui_preview` fixture) opens its track only because of
that, which is why this chapter fails if the sheet's handlers fall back to the board's lookups.

The strip is read through `ForageFx.find_strip` / `strip_model` / `ladder_kind`, which answer in the old
improvement-control STATE WORDS (`IMPROVEMENT_STATE_OFFERED` / `RUNNING` / `DONE`) so the older chapters'
claims about a rung's state kept their shape. Claims about the retired face text (`≈N turns`, the pace
colours, the DONE label, the pointer line, the crew-split sentence on the sheet) were deleted rather than
re-aimed: nothing renders them.

## Charted sheets carry no verdict sentence

`Readout.verdict_text` answers `""` on every charted forage and renewing-deposit sheet, and the chapters
assert that as an ABSENCE paired with the chart's presence (`FLOOR_CHART_META`) or the yields row, never
alone. The hunt sheet's binding-limit sentence is still read through the same helper
(`chapters/hunt.gd`). A curveless or finite deposit keeps `deposit_verdict`, asserted at the producer
and on the extraction sheet. Claims that were only about the retired sentences' wording
(`forage_kept_curve_verdict`'s crew clause, the stripped/held aftermath trio, the at-floor `stock_face`
pair) were deleted, and `chapters/workings.gd`'s arrow and curve-draw claims now read the chart model's
`reached_turn` / `settled_fraction` off `DrawerComposeController._last_chart_model`.

## Worked-source mark states (issue #412)

**`ui_preview`** — nine behavioural assertions on `RungGates.next_rung_ready`, asserted DIRECTLY over
constructed sources because the predicate is pure and a PNG cannot tell an absent mark from a mark the
renderer skipped. One pair per condition, so a regression names which one broke. The ordering
assertion is the one to be careful with — see the `RungGates.gd` row in `labor-ui.md` for why it needs
a WILD sowable patch rather than the obvious tended one.

## Band fission — the arrival drawer, and the dock's prose branch (issue #511)

**THE ARRIVAL DRAWER HAS TWO ACTIONS AND ASSERTS NEITHER'S PRESENCE ANY MORE.** `expedition_panel` /
`expedition_returning` carried a PAIR of claims about a third arrival action — a settle button
offered to an arrived party and withheld from one under orders — and a band splits where it stands
now, so the affordance is GONE rather than renamed and both claims went with it. The surviving
assertion on the returning frame is that `Move` is still there, which is what tells a phase branch
that built nothing from one that built the right thing. **The two frames still render**; only the
callout's wording moved (`HudExpeditionVocab.EXPEDITION_AWAITING_CALLOUT` names the two actions the
drawer builds, and only those).

**A chapter that outlives a deleted `const` fails at LOAD, not at the call**, and that is the shape
to remember here: those assertions referenced `HudComposeVocab.PARTY_SETTLE_ACTION` after the
vocabulary block was retired, so `chapters/band_expedition.gd` — `CHAPTERS[0]` — would not compile
and the whole harness reported a bad chapter before writing a frame.

**`event_dock_band_founded`** (`chapters/event_dock.gd`, appended last) renders a SPLIT and a split
REFUSED at the ALERTS-ONLY floor, which is what proves the rung rather than showing two rows the
`notable` floor would have admitted anyway. Its two details are the pair the dock's prose branch
needs — one PROSE (the sim's refusal sentence, which no other fixture in that chapter stages, and
which carries TWO sentences because `SplitRefusals::explanation` reports every applicable refusal)
and one TOKENS (`status=split band=… parent=… x=… y=… workers=… share=… provisions=…`) — and the
token half is what proves the walk still runs for details that really are the machine contract. The
rule is in `event-dock.md` → "…but a detail the sim wrote as a SENTENCE".

**Both details are spelled out as chapter constants** rather than recomposed through
`SourceForecast`/`HudEventVocab`, the `_assert_horizon_floor_is_the_whole_trip` rule: an expectation
built from the code under test can only agree with itself. **They are the SIM's own shapes**, copied
from `server.rs handle_split_band` — a fixture in the shape of a retired handler asserts against a
payload no server can produce, which is what these two were when `handle_settle_expedition` went.

### The compose sheet's reset on close, and the unstaffed build

Two frames in `chapters/improvements.gd`, appended last. The behaviour is `labor-ui.md`'s and
`selection-card.md`'s; what belongs here is the shape of the drive.

**RETIRED — `compose_pool_take_full` / `compose_pool_take_freed`, with the shared pool they staged**
(`docs/plan_standing_upkeep.md` §2.5). They were an A/B on ONE band at `idle_workers == 0` proving
that the take and build steppers drew on ONE pool; there is one stepper on a sheet now, so the claim
has no second control to make. `Readout.build_crew_value` / `build_crew_can_add` / `build_crew_plus`
went with them, and **`Readout.stepper_count` replaced the set**: the surviving claim is the ABSENCE
of any build control, asserted by COUNT rather than by a retired meta, since a re-added row would
carry no tag and a tag search would pass vacuously.

**Its one lesson outlived it, and applies to any press-driven state here.** A press rebuilds the
controls and `queue_free`s the old row, **which stays in the tree until the frame ends** — so a settle
between presses is load-bearing (without it the second press lands on the freed row and nothing
moves), and any node COUNT taken in that window double-counts. `Readout.stepper_count` skips a control
that `is_queued_for_deletion()` for exactly that reason; it read 3 steppers on a one-stepper sheet
before it did.
- **`compose_reopen_reseeds` drives the close through the real path** (`close_compose_sheet` → the
  sheet's `closed` → `_on_compose_sheet_closed`), because the reset rides that signal; poking
  `ComposeState` would assert the harness's own write. The PAIR is the claim — the edit must be
  visible while the sheet is open, or "it shows the live crew on reopen" passes on a sheet that never
  took the edit.
- **`tile_build_unstaffed`'s map and herd claims are DRIVEN** — a badge is drawn to a canvas and no
  assertion reads a glyph back off one, and `herd_summary_lines` is pure. Each group is a pair or a
  triple, "always warn" passing any lone positive.

**One existing state was re-pointed**: `forage_crop_picker_sow` dialled its rung before the first
open, which `_show_tile`'s close now re-seeds away — the plant twin of the trap `_compose_herd`'s
docstring records. Open, dial, re-open.

**And ONE fixture had to grow hands**: `herd_kit_swap_over_geared` staged six hunters AND six keepers
on a band of ten idle, which the shared pool correctly refuses (the take clamped to four and the state
stopped being about an over-geared BUILD). Staged rather than worked around — that frame's claim is
about six armed keepers, and a band that cannot field six beside its hunters is not the band the claim
is about.

**A clean run is 332 frames / 1075 `PASS`, exit 0. RE-MEASURED, never summed** — this figure moved
three times in one arc and once across a merge, and a running total kept by addition would be wrong
by now. (The measurement above came back FIVE higher than the 895 recorded before it while the arc
#527 review added exactly ONE claim — the `Carrying:` mass one. Four `PASS`es had accumulated
un-recorded, which is the whole reason this line says re-measure. It read 989 here and MEASURED 994
immediately before the keeping-crew fix, which added three and no frame: the third under-kept claim,
plus two bare `assert`s in `chapters/herd_graze_pen.gd` converted to `_assert_hud` — a bare `assert`
prints no `PASS` and HALTS the run rather than reporting, which is why the conversion counts as two
found rather than two added.)

**THE KEEPING POOL (`docs/plan_standing_upkeep.md` §2.5) ADDED ONE FRAME AND MOVED CLAIMS RATHER THAN
GAINING THEM** — the measurement above came back two frames and one `PASS` off the recorded 320 / 997
while this arc added one frame and net-zero claims, which is this line's own instruction being earned
again. `herd_keeping_mid_build` is the new one (a herd mid-Tame; its claim has since inverted with the
`Keeping:` row's retirement — a build that IS being paid states nothing at all) and
`forage_no_food_basket`'s neighbour `forage_reopened_crews` kept its name while its subject shrank
from three crews to two — its keeping-stepper claims went with the stepper, replaced by ONE
structural claim that the sheet mounts exactly one untagged stepper. The under-kept pair's third
claim likewise moved from *"hunters do not hold a herd"* to *"a herd mid-build is not asking the pool
for keepers"*, since the first is now true by construction: no crew on a source can reach the
keeping.

**The compose sheet's own turn estimate is worth FIVE frames and TWELVE `PASS`.** Three are one
A/B plus a drag: `improvement_turns_lone_crew` / `improvement_turns_full_crew` (one patch, one floor,
**BUILD** crews 1 and 4 — `≈20 turns` against `≈5 turns`) and `improvement_turns_learning_floor` (the
same crew mid-DRAG at the Learning preset), all three in `chapters/improvements.gd`.
**WHAT THE A/B MOVES IS THE SITE'S BUILD CREW** (`docs/plan_labor_at_scale.md`) — the take crew has
not priced a build since §2.2, and a build is worked by its own site's crew, so the harness dials the
crew through `BandFx.staff_builders`, which writes `builders_staffed` / `builders_kitted` on every forage
patch and world herd the model holds (and `CrewFx.staffed`, which the chips re-read). A chapter that
staged a source therefore quotes its build at `workers` builders whichever band works it.
**The drag frame's claim INVERTED with the floor's retirement**: it used to assert a deeper floor
quoted a FASTER build (`learn_multiplier` scaled the accrual); a build crew is not pulling on the
source, so the same builders now read the SAME estimate at both floors, and the non-vacuity companion
is the take beneath it, which does still follow the dial. **A frame set
that renders one crew proves nothing here**: the defect was a sheet quoting the sim's committed-crew
answer, which renders a perfectly plausible number and simply never moves — so the A/B, not either
half, is the claim, and the negative beside it names the frozen value. The drag is driven through
`floor_changed(value, committed = false)`, the chart's live half, since only the live-refresh
registry can make the box follow a gesture that must not rebuild the sheet.

**`forage_reopened_crews` IS THE FRAME THAT PROVES ALL THREE CREWS ARE READABLE.** A band with
`idle_workers == 0` whose every hand is on ONE patch — 4 gatherers, 3 builders, 2 keepers, three
distinct counts so a seed that read the wrong field lands on a number the assertion names — reopened
on that patch's sheet. It was unreachable while `improvementWorkers` / `maintainWorkers` were
write-only: the steppers could only clamp at `idle`, so they opened at nobody with a maximum of
nobody. Six `PASS`: the regime itself (`idle == 0`, without which every claim below is about an
ordinary band), one per stepper opening on its own crew, the keeping stepper reaching PAST its seed
at zero idle, the keeping row stating `you have 2 of 3` off the wire, and the composed crop surviving
the reopen over ground with no `committed_species` at all — the case where the assignment's `species`
is the only record of what the player chose. In `chapters/forage_accounts.gd`.

**The GEAR half is a KIT SWAP, and it needs its own frames** — `herd_kit_swap_bare_build` /
`herd_kit_swap_geared_build` in `chapters/compose_rungs.gd`, one warren at one crew at one floor with
only the kit picker moving (`≈17 turns` against `≈11`). It lives in that chapter because both gear
terms ride the kit row and only that chapter stages a roster carrying the handling kit; no plant item
declares the build stat yet, so the crew A/B's frames exercise the ungeared arm alone. Its
saturation claims are DRIVEN beside the frames — a crew above the kit's own saturating crew cannot be
staffed on a frame without putting the assertion at the mercy of the stepper's cap.

**`herd_kit_swap_over_geared` is the BOUNDARY of that same form** — the same warren and kit over a
band holding a party's worth of hurdles, six armed keepers taking 51 work off a 50-unit Tame, reading
`50 work, ≈1 turn` rather than the bare `50 work` a withheld estimate leaves. It is the shipped
start-stock case (`_pen_axis_band` takes the gear's saturating crew as a parameter for it), and the
frame doubles as the only RENDERED singular clause in the corpus — no other fixture lands a one-turn
job. Three `PASS`: a precondition that the stepper really staffed the over-geared crew (a clamp below
it would leave the claims describing an ordinary build), the one-turn clause, and the negative naming
the bare price. Sabotage-verified by restoring the `BUILD_TURNS_NO_ESTIMATE` return — exactly the
one-turn claim and its negative fail, the precondition rightly staying green.

Sabotage-verified five ways, each failing a DISJOINT subset: reverting the running face to
`build_turns_remaining` fails the three crew-A/B claims; building the control outside the live
registry fails the two drag claims; resolving a FIXED kit instead of the offered one fails the geared
frame, the two-kits negative and the saturation claim; and dropping the `min` on the head count fails
the geared frame and both saturation claims while leaving the bare frame green (a kit that arms
nobody is unaffected by an uncapped head count).

**The estimate's own WORK PREDICATE is a third pair, and one of them is a NEGATIVE frame** —
`improvement_no_room_plant` (was `improvement_paused_plant`) and `improvement_stressed_advances`, one
Stressed patch with only the FLOOR moving: above its 22 / 100 stock nothing stands above the floor and
the face quotes NOTHING; beneath it the same patch reads `≈167 turns`. **The pair is the claim** — a
lone negative passes on a sheet that stopped quoting turns at all, and a lone positive on one with no
predicate. The animal half is `herd_tame_stalled`, re-fixtured onto a Stressed herd composed at
`FLOOR_MAX`, which is the reported case at its sharpest: ×2.00 is the largest multiplier on the axis,
so an omitted predicate quotes the FASTEST estimate in the game for a build going nowhere. Its
absence needle is the `≈` both count forms open with, never a specific count, which is what an
absence claim needs. Two more `PASS` ride the crew A/B for the singular/plural fork
(`DetailFormat.build_turns_clause`), driven rather than staged — no fixture lands a one-turn job.

Sabotage-verified two ways, DISJOINT: dropping the predicate from `build_turns_at` fails exactly the
two no-estimate claims (plant and animal) and nothing else; restoring the retired
`_improvement_paused_note` fails exactly the three pause-line absences (both plant frames and the
herd). **Those three absences are what the retargeting bought** — `improvement_paused_plant` asserted
the presence of that line, so the contradiction the review found was captured in this harness as a
pass.

**The work-costed build readout added SEVEN `PASS` and NO frame** (`docs/plan_unit_costed_work.md`
§11): five on the plant A/B in `chapters/improvements.gd` and two on `herd_corral` in
`chapters/herd_graze_pen.gd`. It **moved frames all over the corpus instead**, which is the shape to
expect from a readout arc — every meter row now states its job's size, so `food_tile`,
`forage_cultivate`, `herd_corral` and their siblings changed their answer without changing their
name. The claims and their three disjoint sabotages are in `selection-card.md` → "The build meter
says WORK".

**Its fixtures DERIVE `work_done` from the fraction they already state** (`BaseFx.price_plant_build`
/ `HerdFx.price_animal_build`), and every site that re-dials a meter calls one of them — a fixture
whose percentage and absolute disagree would render the exact confusion the readout exists to remove.

**THE 32 FLORA ICONS MOVED 100 FRAMES, AND THAT IS THE ARC LANDING RATHER THAN A REGRESSION.** Every
moved frame is one whose card carries a flora basket or the crop picker — plus the states rendered
after them, the tile card being long-lived in the HUD, which is why `turn_orb_*`, `terrain_legend_*`,
`narrative_fork_*` and `reserved_dock_*` are in the list. (The `terrain_legend_*` frames have since
been retired with the right dock's `L` card — the list is left as it was MEASURED rather than edited
to match a later tree, which is what makes it evidence.) **Five assertions failed on the way**, all
five for the right reason, and the re-aiming is the part worth knowing:

- **The liveness precondition fired exactly as designed.** `a real species key answers NO PATH —
  coverage is zero today` was written to fail the day art landed, and it did. It is now the POSITIVE
  half (`wild_emmer` must resolve *in the shipped directory*), with the degradation asserted beside
  it on **`hay_grass`** — the one roster member that will never have art, `icon_prompts.txt` recording
  the absence as deliberate ("32 prompts, 33 species"). A key that is merely un-drawn *yet* would put
  the claim in a race with the next batch of PNGs.
- **`_assert_food_layer_rows`' art claim is re-aimed, not relaxed.** It read `3 of 3` from
  `CropRoleSprites.SPRITE_DIR`; it now counts the tiers SEPARATELY and demands **2 species + 1 role**
  on one tile. A single "every row carries bundled art" count would pass with the whole species tier
  reverted, every row falling back to a role mark that is also bundled art.
- **The UNSTATED-role fixture had to change WHICH plant is untagged**, from `cotton` to `hay_grass`.
  The species tier outranks the role, so it also outranks the role's ABSENCE: once `cotton.png`
  existed, that row led with species art and the blank-slot path — the whole point of the fixture —
  became unreachable through it. Only a row with no species art AND no role can render the spacer.

Sabotage-verified by making `path_for` answer `""`: exactly the SIX species-tier claims fail (the
tile splits `0 species + 3 role`, i.e. the pre-art state restored) while all four role-tier claims
stay green — the demonstration that the two tiers are independently asserted rather than one claim
wearing two hats.

**THAT SABOTAGE REACHES `path_for` ALONE, AND FOR A WHILE THAT WAS THE WHOLE COVERAGE.** Every
`FloraSprites` claim in this harness went through the `RichTextLabel` host, so the OTHER accessor —
`texture_for`, whose one call site is `DrawerComposeController._build_crop_picker` — had no claim
anywhere: deleting the row's `if crop_art != null: btn.icon = …` block left the run at **exit 0 with
the full `PASS` tally** and nothing naming it. A frame diff is not the missing signal either, "A
harness renders the IMPORT CACHE" being the reason a picture cannot answer whether art resolved.
**Two `PASS` and no frame** now close it, in `chapters/forage_crop.gd` after
`forage_crop_picker_fodder` — that fixture being the one basket holding a species WITH art beside
the one that permanently has none. Asserted as a **pair** (a lone positive passes on a picker that
icons every row; a lone negative on one that resolves nothing), and reached by SPECIES KEY through
`HudWidgets.FLORA_CROP_ROW_SPECIES_META` / `ForageFx.find_crop_row_by_species`, never by face: a
row's label is a different axis from the id its art is composed from, and these fixtures pair
`wild_emmer` with "Wild Grain" on purpose. Sabotage-verified by disabling that `btn.icon` block —
exactly the POSITIVE claim fails (909 `PASS`, exit 1) and nothing else in the run does, the negative
correctly staying green.

**The flora-species precedence block (issue #339) added SEVEN `PASS` and NO frame**, in
`chapters/land_readouts.gd` beside `_assert_food_layer_rows`. It was written while `FloraSprites`
coverage was zero, when the species tier was unreachable on a shipped card and no frame could move —
the block points
`FloraSprites.sprite_dir_override` at `CropRoleSprites.SPRITE_DIR`, which does ship PNGs, drives
`DetailFormat.flora_composition_lines` through it and clears it again. **The row's ROLE is chosen so
its own art is a DIFFERENT file from the species-resolved one**, or "the species tier won" and "the
role tier coincided" would be the same green line. **The charset guard's claim is the one that had to
be re-aimed**: asked at the shipped directory it passes with `_is_valid_key` deleted (every key
answers `""` for free), so the live half is asked UNDER the override with two keys whose composed
paths really do load — `../crops/staple` and a capitalised `Staple` — while the four-shape contract
claim beside it stays deliberately vacuous. Sabotage-verified four ways, each failing a DISJOINT set:
dropping the species step from the chain fails the two row claims; ignoring the override fails those
two plus the precondition; deleting the charset guard fails the under-override claim ALONE (the
contract claim correctly stays green, which is the vacuity demonstrated rather than asserted); and
dropping `path_for`'s loaded check fails the two degradation claims **and three of
`_assert_food_layer_rows`' own** — every species then resolving to a nonexistent flora path that
displaces the role marks, which is exactly what that older group is there to catch.

### ⛔ A PRECONDITION ASSERTED OVER THE FIXTURE'S OWN CONSTANTS IS NOT A PRECONDITION

A claim whose job is *"the sim effect this whole block depends on is still applying"* has to reach the
**sim's** number. `land_readouts.gd` asserted a Field's boosted ceiling exceeded the ground under it
as `FIELD_GROUND_CAPACITY * FIELD_CAPACITY_GAIN > FIELD_GROUND_CAPACITY`, where the gain was a
harness-local `2.53` — that is `x * 2.53 > x`, arithmetic over two numbers the fixture wrote itself,
and it stays green with `labor_config.json`'s `field_capacity_gain` set to `1.0`, which is precisely
the day the block goes vacuous. The gain is now read out of `core_sim/src/data/labor_config.json`
(`forage.cultivation.field_capacity_gain`) as the sim-side twin
`climbing_to_field_does_not_compound_the_capacity_gain` already did, and **the read itself is a second
claim** — a config the harness failed to parse must fail loudly rather than fall back to a literal and
restore the tautology. The general shape is "a dead field cannot diverge": a fixture that supplies
both sides of its own comparison is measuring the harness.

### A flora fixture's `species` must be a real `flora_config.json` id

**The KEY is an asset lookup now, and a wrong one fails SILENTLY.** `FloraSprites` composes
`<species>.png` from the wire key, so a fixture keyed on a species the sim does not ship resolves no
art and renders the crop-ROLE mark — which is a legitimate state, indistinguishable from "this plant
has no art yet". The frame stays green while the thing it is evidence of has stopped happening on it,
the "a dead field cannot diverge" shape. The precedence block above does not cover this: it drives its
own composition with its own key, so it proves the mechanism and says nothing about the fixtures.

**Before `FloraSprites` the key was pure opaque payload** — nothing branched on the string, and the
one reader (`committed_species`) was supplied by the same fixture, so a fixture was self-consistent by
construction and could invent whatever it liked. That is why five invented keys accumulated unnoticed,
and **two of them were the roster's DISPLAY NAMES snake_cased** (`flax_fields` for `flax`,
`wild_grapevine` for `grapevine`) — a key derived from a display name rather than taken from the id,
which is the same defect class as `FaunaSprites`' table in issue #439. The other three were wholly
invented (`wild_grain`, `ground_nut`, `wild_wheat`).

**The LABELS are deliberately NOT aligned, and that is a separate axis.** A row reads its
`display_name`, never its key, so realigning keys alone moves **no frame** (measured: 309/309
byte-identical, 907 `PASS`) while renaming labels moves every frame carrying one. Worse, the two
`GATED_CROP_NEEDLE` claims are NEGATIVES matched on `"Wild Grain"` — a needle that no longer names
anything passes for free, so a label rename would turn both silently vacuous. So a fixture pairs a
roster ID with its own label on purpose (`wild_emmer` / "Wild Grain"), and each such site carries a
comment saying so; do not "tidy" the mismatch away.

**Two keys are deliberately left alone.** `marsh_reed` is not a rename — its nearest roster analogue
`reed_and_root` is a `staple` and that fixture needs a `fodder` row, so it is an invented plant
awaiting a decision, not a wrong id. And `_overlong_basket_tile_fixture`'s second "Ground Nut" row is
`wild_pulses` rather than the `wild_tubers` its twins took, because that basket already holds
`wild_tubers`: **one species key twice in one basket renders two names under one icon** the moment art
exists. `wild_wheat` (`map_preview`, `band_panel_preview`) and `sedge` (`snapshot_alias_guard`) are
other harnesses' and untouched.

**`forage_no_food_basket` is the newest frame** (`chapters/forage_accounts.gd`, appended last) and
carries **fourteen** `PASS`, counting the two compose-sheet fit claims every state in that chapter
takes. It is the reported tile — a wild basket of Tobacco 56% + Hay Grass 44%, which pays no calories
at all — and it stands at the junction of the two defects arc #527's axis alias left behind: the
worker cap read `max 1 worker useful here` beneath the sheet's own `13 clear it now` / `2 hold it
after`, and the PER TURN box named the fodder and never the tobacco.

**Its cap claim is a PAIR, and neither half is worth anything alone**: this patch clears
`MAX_USEFUL_BARREN` while `_dead_season_tile_fixture` — asked in the same frame's assertions — still
caps at 1, because "not barren" is trivially satisfied by a cap that stopped answering. The reach
claim is read off the RENDERED pills and finished through a real press of *clear it now*, since the
defect was the panel disagreeing with itself and the clamp lives in the press handler. The material
claims are composed at a crew deliberately BELOW the saturating one: at the clearing crew the take's
two arms are equal by construction, so a readout that never read the per-worker rate prints the same
number. Sabotage-verified — stubbing `SourceForecast.off_axis_useful_workers` to `NO_CREW_ANSWER`
fails exactly the three cap claims and leaves every material and fodder claim green, the two defects
being independent.

**`forage_cash_crop_field` is that tile ONE RUNG UP, and it carries the 2026-08-22 report** — a
completed 100%-tobacco Field with two tenders committed, which read `TENDERS 0` and `max 0 workers
useful here`. It is cut from `_no_food_basket_tile_fixture` so the only things that move are the
Field's own flags, the commitment, and the basket narrowing to the one crop a sown Field is
(`#433`). **Six `PASS` plus the chapter's two fit claims**, and each answers a different link of the
chain: the fixture really is a built Field paying no food and one material (without it every claim
below is about a wild patch); its material CEILING is composed rather than structurally empty (the
mechanism — a cap claim alone passes on a client that floors the cap and still has no ceiling); the
cap clears `MAX_USEFUL_BARREN`; and ⛔ **the STAGED count reaches the committed crew**, which is the
dangerous half and the one thing the frame cannot show, a `TENDERS 0` stepper being a perfectly
ordinary control. That claim is read off `ComposeState.forage_count()` — what the COMMIT sends —
rather than off the arithmetic above it, `clamp_forage_count` sitting between the two. Its scope is
`SourceForecast.pays_any_account`, asserted on this Field and paired against the dead-season patch,
which must still cap at one worker however many hands stand on it.

**`forage_cash_crop_gather` carries five `PASS`**: the crew composes at all,
each of the tile's two materials is quoted, **each has a ROW OF ITS OWN**, and the FOOD row still
reads. That last one is not padding — "quote the materials" is satisfied by a sheet that stopped
quoting the food, and the frame exists because a cash-crop tile's sheet quoted neither. The
two-rows claim is deliberately STRUCTURAL (`Readout.yields_account_number` per account) rather than a
needle for the sum's digits: that needle collided with the food row's own `after` reading the first
time it was written, which is a coincidence any numeric negative on this sheet is one tuning away
from.

The partly-equipped arc (issue #520) is worth
**three frames and fourteen `PASS`** of that, in three groups:

- **`band_kit_short` carries seven** — the row's fraction on the spears' own face, the popover's
  sentence on the SPEARS' line and not the SLED's, a short kit never called bare hands, the UNSTAFFED
  job's two (it states no shortfall and keeps the sound ▲, asserted on the same frame as a live
  shortfall because the two zeros are one glance apart), and the driven faction-rollup pair.
- **`band_kit_forage_short` carries three** — the FOUR-JOB denominator (`workersOnQuotedJob`): two
  baskets among four gatherers, asserted beside the claim that the perfectly-equipped SPEARS on the
  same band say nothing, which is what pins that the two rows were divided by different numbers.
- **`herd_hunt_gate_split` carries ONE**, and it used to carry four. ⛔ The other three were the
  crew-split sentence and its two negatives — *"the UNIFORM control appended to
  `herd_hunt_gate_effort` (without which the claim passes on a sheet that annotates every band) and
  the PNG-less re-compose at a party that fits inside the armed run"* — retired with the line itself
  (`labor-ui.md` → "RETIRED — the hunt crew-split sentence"). What survives is the KIT line, which
  is the sentence that replaced it on the same sheet. `chapters/hunt.gd`'s `EXPECTED_CHECKPOINTS`
  moved 377 → 374 with them — **the floor has to come down when a claim is retired on purpose**, or
  the chapter reports itself as having died part-way through.

**THREE existing frames moved, and none is a regression**: `band_kit` / `band_kit_expanded` /
`band_kit_bare` now sit over a STAFFED forage job, so their dry baskets read `(0/4)` and the popover
says *"— bare hands · none of your 4 workers carry one"*. Nothing else in either harness moved —
**that arc left `band_panel_preview` untouched**, which is the check that the shared
`fixtures_band.gd` additions are inert there (its own kit fixtures publish neither worker field,
which is the whole-row-absent case). *Arc #527 has since moved that harness for its own reasons; its
current tally lives in `harness-band-panel.md`, stated once.*

**Arc #527 (the `trade_goods` retirement) changed no frame COUNT at all, and that is the thing to
know about it**: three claims went with the account; the follow-up that gave a herd
`material_per_biomass` / `per_worker_material` added four to `herd_hunt_pelts_only`; and the
expedition half added three to `herd_hunt_pelts_raid`. **Every one moved a frame IN PLACE** — the
crop-picker frames swapped a trade scalar for per-material clauses, the wolf's compose sheet went
from quoting nothing to `0.11 HIDE`, and its raid went from reading as a denial mission to
`≈5 GREY WOLF` over `2.75 HIDE`. A frame that changes its answer without changing its name is what
makes that arc's history readable in one `git log -p`.

**Twelve** of those frames are the Materials &
Crafting chapter's: the ledger's own frame, its reserved-edge / event-bar / band-dock / co-edge /
collapsed variants, the two-tier and folded group heads, and the two stopped benches — the crew that
walked off and the store that cannot cover the next draw. **The figure is
MEASURED, never summed** — the count moved with the band-fission merge as well as with this arc, and
two arcs' deltas added by hand is how a tally stops matching its harness.

**The running totals are recorded as deltas, not as a chain**, because band fission both retired the
settle chapter's `PASS`es and added its own, so the old absolutes no longer add up to the current
one: the map-gesture state below is worth **nineteen** `PASS` and **no frame**; the crafting chapter
twelve frames and one hundred and four `PASS`es (counted on the `: PASS` delimiter, one of its own
assertions carrying the bare word in its prose); the band-compose arc three frames and twelve `PASS`es (the
drawer pair's three, the dock frame's three, and the two-band compose pair below).

**The crafting STOCK-ROW readout is worth six `PASS`es and NO frame** — measured, `1575 → 1581`, exit
0 both, **370 frames unchanged**. Two of the six ride the existing `crafting_panel` save and four are
PNG-less. **It moves about ten frames without adding one**, which is the accounting that matters here:
giving the fixture band a `cordage` material and two batches of it puts a fourth group in the rail of
every state built on `_crafting_band()` / `_two_tier_band()` — `crafting_panel`,
`crafting_panel_reserved_edges`, `crafting_panel_event_bar`, the three band-dock states, the
re-render state, both two-tier states and `crafting_bench_priority`.

**And the `1575` is a RUN, not a subtraction.** It was first reported as `1581 − 6`, which is exactly
the "never sum a delta onto a recorded figure" trap below wearing the other face — the arithmetic
happened to come out right, and it was still not evidence. The baseline was re-taken by restoring the
three changed client files to the PR's merge-base in place and running the harness.

**The band FODDER LEDGER arc is worth four frames and six `PASS`es** — measured, `1381 → 1387` and
`490 → 494` on one windowed run. Five of the six are `band_expedition`'s
(`band_hay_short` / `band_hay_covered` / `band_hay_empty_store` / `band_hay_and_pen`, whose block
makes every claim over FOUR line-sets at once) and one is `herd_graze_pen`'s (the pen's hay need,
appended to the existing self-feeding/foddered pair's block). `EXPECTED_CHECKPOINTS` moved 70 → 79
and 71 → 72 respectively.

**The PEN's `Fed:` ROW is worth one frame and five `PASS`** — measured, `1387 -> 1392` on one windowed
run. The frame is `herd_pen_no_fodder`, appended LAST in `chapters/herd_graze_pen.gd` so no frame
before it moves; the `PASS`es are that chapter's pen block growing from four assertions to nine, over
FOUR line-sets in ONE block. The four states differ only in which optional terms are present -
`all pasture`, a fodder share, `no fodder`, a shortfall clause with and without its `more` - so each
is the others' control, and checking one in a frame of its own is exactly the gap this arc has lost
three defects in. Two of the nine make claims no needle on a single state can: the fodder share pinned
as `fed - pasture` on a fixture where a division answers 12% to the subtraction's 7%, and the CORRAL
row pinned as the plain badge on both starving pens, which is the regression risk of collapsing
`corral_built_label` down to it. `_lines_any_contain_ci` is the chapter's case-insensitive twin, for a
RETIRED word that must not return in ANY spelling. The chapter's `EXPECTED_CHECKPOINTS` moved
72 -> 78.

**Its band frames are three states of ONE row and are judged together, not in three places.** Every
claim in the block is a CONTRAST — draining against covered, rendered against absent, in the
pull-down against on the row — and a contrast checked one half at a time is not checked: the runway
alone passes on a row that always reads a number, the gate alone on a row that renders for every band
in the game. So the fourth line-set is a plain forager band that must render NO Fodder row, and the
assertions compare the four against each other rather than each against itself.

**RESHAPING THAT ROW INTO THE FOOD ROW'S SHAPE cost one frame and six `PASS`** — measured,
`1392 -> 1398`, `EXPECTED_CHECKPOINTS` 79 -> 86. The frame is `band_hay_breakdown`, the Fodder
pull-down OPEN, appended after the block's dock frame is released so nothing before it moves; the
block itself went from five assertions to nine and gained two outside it. **The open pull-down is a
new STATE, so the four states stayed in the one block rather than splitting into a second family** —
what an inline append produces is a perfectly plausible popover beside a row that ALSO carries the
rows, which only a claim holding both halves at once can catch. So the block asserts the flows are in
`fodder_breakdown_lines` AND that none of them is in the produced lines, and the frame then asks the
opened POPOVER what it actually holds (a disclosure registered with an empty payload draws a card
with nothing in it and looks fine in a thumbnail).

**The WRAP is the thing that reshape removed, and it is MEASURED, not looked at**
(`_assert_fodder_row_fits`): two lines of a rendered vitals block look exactly like two rows, and no
`contains` can see the difference. The row's natural unwrapped run is measured in the drawer label's
OWN font at its OWN size plus the `[table=2]` gutter — **216px in a 354px column** — with the run cut
out of the parsed text by the row that FOLLOWS it, since `[table]` rows carry no line break into
`get_parsed_text()`. It is asserted on `band_hay_short`, the state the long row wrapped in.

**A pre-existing engine quirk visible in these frames:** the SECOND `[url]` row of a vitals table
draws no meta underline. It was Morale's row before the Fodder row landed between them and it is the
Fodder row's now; the BBCode is byte-identical for all of them (`_key_cell` builds every one), so it
is Godot's table-cell underline pass and not a client difference. Do not "fix" it in the formatter.

**MAKING THAT ROW UNCONDITIONAL cost one frame and fourteen `PASS`** — measured, `1504 -> 1518` on
one windowed run, `EXPECTED_CHECKPOINTS` 86 -> 101. The chapter has grown since, and its count went
**104 -> 101** when the row's two hover sentences were retired: five hover claims went and two took
their place, a negative on each host that no hay word reaches its block `tooltip_text` at all.
The frame is **`band_fodder_dormant`**, appended
after the pull-down state so nothing before it moves, and it is the first in this chapter to hold a
LIVE fodder row and a DORMANT one in ONE render — the dim treatment is a claim about a DIFFERENCE,
and a difference photographed one half at a time is not photographed.

**The setup ORDER is what makes two band-detail surfaces possible at all.** A selected player band is
the DOCK's subject wherever a dock exists and the Occupants drawer then renders a one-line pointer at
it, so a docked HUD has exactly ONE. The state selects the forager band with **no panel injected**
(the drawer's own fallback path, which every hay state above renders on) and injects the dock
afterwards; neither `set_band_city_panel` nor `render_band` re-renders the drawer. That precondition
is itself asserted — a drawer that had flipped to the pointer would carry one fodder row instead of
two and photograph perfectly tidily.

**The block also moves the faction's knowledge row and must put it back.** `_ingest_intensification`
REPLACES a faction's whole row, and `band_expedition` is the FIRST chapter — every chapter after it
inherits whatever this one leaves, so the block restores the untouched zeros on the way out
(`_push_knowledge_zero`). The row reads DORMANT whatever the faction knows: it states the band's own
larders. `band_fodder_no_herds` renders a band holding fodder no herd eats, whose runway reads
`no herds eat it` rather than `(∞)`; a covered band whose herds do eat keeps its figure.

**A `[url=` SEARCH OVER PRODUCED LINES IS A VACUOUS CARET TEST.** A line producer emits plain
`Key: value` strings and `detail_bbcode` is what draws the clickable run, so the needle can never
fire — measured: a dormant branch wrongly registering a full disclosure left that assertion green,
and only the rendered-surface half caught it. The honest question is `DisclosureController.state()`,
read BETWEEN the two productions (`unit_summary_lines` clears its rows on entry), with the LIVE
band's registration beside it so "registers nothing" cannot pass on a build that registers nothing
anywhere.

**Falsified four ways from this chapter**, each failing a disjoint set: dropping the dim treatment
(2), re-registering a hover on the dormant row (2), re-gating the row (9 — including the frame's own
both-surfaces precondition), and registering a disclosure on the dormant row (2). Those two negatives
are what the five hover claims became: **a sentence registered here reaches the whole block**, so the
failure they catch is the opposite of the old one — a hay sentence coming BACK and landing under
Growth or Morale.

**`band_hay_and_pen` is the frame that carries a BAND and a PEN at once**, which the drawer cannot do
on its own: a player band's detail moves into the Band/City dock when one is present, so the dock
states the band's `Fodder` ledger while the tile drawer states the starving pen's own
`Fed: ⚠ 47% — 40% pasture · 7% fodder · short 11.3 feed/turn` share of it — **one word across both**,
the pen row saying `fodder` as the band's store row always has. The dock is `SIDE_RIGHT` on purpose — a vertical dock is the TALL
tier, which keeps the Fodder row STANDALONE rather than merging it onto Food, the SHORT tier's merge
being `band_panel_preview`'s to hold. The chapter releases the panel and hands the reference band
back afterwards, the raid block's own restore idiom, so a stranded reserved edge cannot move frames
in later chapters.

**The bench's rate / finish / tint / clear block is worth sixteen of that hundred and four and one
frame** — measured on the `: PASS` delimiter over the contiguous run from the crew-of-zero frame's
first claim to the ✕-verb pair, the running bench's own five claims sitting up in state 1's block
instead. The frame is the pair's second half: a bench short of material publishes a REAL rate and is
stopped
anyway, which is the only shape that can say whether the estimate is withheld by the rate or by the
refusal. **It is also the pair the TINT is judged on** — the crewless bench's reason reads in the
quiet ink and the short bench's in `DANGER`, because whether a refusal is a fault or a prompt is the
sim's `blockedSeverity` and not the panel's reading of the wording; a third, PNG-less fixture stamps
`neutral` on a shortfall SENTENCE, which no sim resolves and which only a panel re-deriving the tint
from the words gets wrong. Restoring the always-`DANGER` tint fails the crewless claim and the
mismatch claim and leaves the shortage claim green. Sabotage-verified six further ways, each failing
a DISJOINT subset — dropping the `blockedReason`
half of the gate fails the short bench's two line claims ALONE, the crew-of-zero frame staying green
because its rate is zero; re-deriving the rate off the crew fails the five rate/estimate claims and
nothing else; a floor in place of the ceiling fails only the non-dividing remainder; drawing the ✕
unconditionally fails only the idle bench's absence claim; wiring the ✕ to Make's signal fails
both halves of the verb pair (`[]` against `[{…recipe_id: "baskets"}]`); and composing the tooltip
out of the recipe's inputs — the forbidden implementation — fails both tooltip halves at *"20 fibre
already cut"* against the 2 fibre · 0.2 hide the store really lost.

### A scroll over the card must not also drive the map

The last block of `chapters/crafting_bench.gd`, PNG-less. It guards `MapView`'s pointer-navigation
routing (`map-renderers.md` → "A POINTER-DRIVEN NAVIGATION INPUT IS DECLINED WHERE A CONTROL CLAIMS
THE PIXEL"), on the crafting card because that is the surface it was reported on — but the rule is
every floating and docked card's, and the state stands a real `MapView` up rather than owning one.

**Every claim is a PAIRING, because a one-sided one passes on a map that has stopped answering
gestures at all**: over the card the map must hold still, over open map the same event must still
move it. It runs all four probes for each of the three event kinds (pan gesture, pinch, wheel):

| probe | what only IT can say |
|---|---|
| the card's own CHROME (top-left corner, inside the card and outside the scroll) | the map's guard, with no `ScrollContainer` in the picture |
| the LEDGER parked at its top | the event reached the RIGHT surface — the scroll offset moved (and, for a pinch, rightly did not) |
| the LEDGER parked at its FLOOR | the reported case: a container with nothing left to give stops accepting a pan gesture |
| open map | the vacuity guard for all three above |

**THE LEDGER-AT-TOP PROBE IS THE WEAK ONE AND IT IS NOT THERE FOR THE MAP CLAIM.** A
`ScrollContainer` with room left accepts a scroll and a wheel itself, so over a scrolling ledger the
map holds still whatever `MapView` does — measured: the first cut of this state probed only the
ledger centre, and with the guard removed **only the PINCH failed**, no scroll container taking one.
That is the whole reason the chrome and floor probes exist.

**The open-map point is SEARCHED, and searched with a LEFT press.** A press is the one pointer input
the GUI pass really does stop, so "a press here reached `_unhandled_input`" is a reading of "this
pixel is open map" that is independent of the hover the fix under test is built on. A lattice walk
rather than a literal point, this frame carrying a left dock, a bottom bar and a centred card; the
state PRINTS the point it found and fails loudly when the frame offers none.

The `MapView` is `visible = false`, data only, and freed again — the `band_panel_preview` idiom, and
for its reason: a surviving instance paints a stray minimap thumbnail into every later frame, that
being its own `CanvasLayer` which `visible = false` does not hide. It is never handed a HUD
reference, so the minimap is never built at all.

**Sabotage-verified: with the guard removed the run fails exactly SEVEN** — the three chrome claims,
the three floor claims and the pinch's ledger claim — while all three open-map claims, both
ledger-took-it claims and the pinch's ledger-ignored-it claim stay green. **Zero frames moved**, in
this harness (295/295 byte-identical against a run with the block disabled) or in
`band_panel_preview` (93/93 against a run on the pre-change `MapView`, which also read the identical
235 `assert OK` / 342 `: PASS`).

### The compose sheet composes for the PANEL band, not the first one

**`compose_panel_band_hunt` / `compose_panel_band_forage`** (`chapters/hunt.gd`, appended last) guard
`Hud._resolve_assign_band` once founding makes a second band reachable. **BOTH sheets, because they
are two separate injections of that resolver** — one passing says nothing about the other, and the
playtest report named both.

**The ROSTER is the assertion.** Every other compose fixture in this harness is single-band, which is
exactly why nothing here caught the defect: with one band all three rungs of the resolver agree, so a
state that does not stage a SECOND band as the panel's subject passes for free. The pair stages the
panel band as the roster's second entry and gives the three candidate answers three deliberately
unlike idle counts — a parent with NONE (its crew left with the expedition), the colony's live 2, and
a stale render-time panel copy at 9 — so each wrong rung fails as its own number rather than hiding
inside another's.

Three claims per sheet, because they fail apart: the picker's rendered FACE (what the player read),
the composed band ENTITY (what a commit would name), and the crew stepper's CAP (what stopped the
player staffing the hunt). Sabotage-verified by restoring the bare `player_band()` fallback — exactly
those six fail, at `Band 1` / entity 841 / a stepper capped at 0, and nothing else in the run does.

**A leaked panel band is a real hazard in this harness**, and the shape to know: `tile_panel_band`
sets one through the real `render_band` path and never clears it, so every chapter after it runs with
a panel band the resolver now prefers. A resolver variant that returned the STORED panel dict when the
entity is absent from the roster failed four unrelated assertions in `tile_panel` and `compose_rungs`
for exactly that reason. The shipped one falls through to `player_band()` instead — which is also the
correct live behaviour, an unresolvable panel entity being a band that has left the world.

### …and on a WORKED source it opens on the working band, and a switch re-seeds

**`compose_working_band_forage` / `compose_band_switch_forage` and their hunt twins**
(`chapters/hunt.gd`, appended after the pair above) — four frames and forty `PASS`. The behaviour is
`labor-ui.md`'s; what belongs here is the shape of the fixture and of the drive.

**The roster is the assertion, again, and one band more than the pair above needs.** Three bands: the
ladder's own answer works NEITHER source, and the other two work BOTH. With the ladder's band among
the workers the tie goes to the ladder and the state passes with the rung removed; with only two bands
there is nowhere for a band SWITCH to go that is also a working band.

**The two standing crews are 2 and 3, and neither may be `HudConst.WORKER_STEP`** — a stepper reading
1 cannot tell a re-seed from the no-standing-assignment fallback. Both sit under either source's
max-useful ceiling, so what is rendered is the seed rather than a clamp of it.

**Four claims per state, because they fail apart**: the picker's FACE (what the player reads), the
STEPPER (what a commit would send), the commit VERB, and the improvement control's PRESENCE. A
vacuity guard rides between the two switches — the crew dialed to 0 on a band that really does work
the source, asserting the sheet really does say `Unassign` and really does drop the control, without
which "not `Unassign`" passes on a sheet that can no longer say it.

**The `Band:` picker is driven with REAL POINTER INPUT** (`_pick_actor_band` in `chapters/hunt.gd`:
the face, then the popup row, through `InputProbe`). `picker.emit_signal("item_selected", 0)` would
call the connected lambda by hand and leave every step between a click and `on_pick` untested — the
popup opening, the entry being reachable, and the engine deciding whether a pick is a CHANGE at all.
An `OptionButton` runs at `ACTION_MODE_BUTTON_PRESS`, so the popup is up before the release exists and
the two halves are driven apart. **Three things about driving a popup that are not obvious:**
- **The popup is an EMBEDDED subwindow, and `push_input` un-stretches an event into canvas space
  before forwarding to one** — so the press goes through `InputProbe.canvas_to_window`. A raw canvas
  point misses it entirely.
- **Hover feedback is not available**: `PopupMenu.get_focused_item()` answers `-1` for every pushed
  motion, so a hover-search cannot find a row. The entry's point is derived from the popup's own rect
  and item count, and `index_pressed` is LISTENED to so the derivation is CHECKED rather than trusted.
- **The popup is FREED under the probe** — the pick rebuilds the sheet the picker hangs off — so the
  teardown is `is_instance_valid`-guarded and the answer is read off a MEMBER. An unguarded
  `disconnect` raises, which aborts the call, and an aborted GDScript call answers with its return
  type's default: `0` is a legal entry index, so a "landed on entry 0" claim passes for a helper that
  never finished.

Sabotage-verified on two DISJOINT mutations: restoring the bare `set_*_band` write fails **eight** —
the re-seed claims on both webs, reading `got Unassign` and a missing improvement control, i.e. the
played defect — while the default claims stay green; returning `_resolve_assign_band()` unchanged from
`_band_working_source` fails exactly **four**, the default claims, at `Band 2, got Band 1`.

**Thirty-six existing frames moved with the standing-crew line's removal**, every one a compose sheet
on a source with a standing crew, plus `herd_band_picker_b`, whose switched band now re-seeds to the
`WORKER_STEP` floor instead of being hand-clamped by the chapter.

## The UNBOUNDED-RAID floor: a driven denial pair

**Every band fixture in both preview harnesses now states `expedition_forecast_horizon_turns`**, from
the one named `BandFx.FORECAST_HORIZON_TURNS`; a fixture without it takes the `*_NO_HORIZON_*` fallback
and renders the old hedge, which would pass a weakly-worded assertion. `marker_field_guard` carries the
field too, the in-flight denial readout reading it off the MARKER.

The DENIAL half is PNG-less and driven (`chapters/band_expedition.gd`): the `horizon` verdict's two
spans by equality — *"…after 60 turns of raiding"* with no band, *"…after 67 turns from launch"* with an
outbound leg — plus the no-lever fallback to the bare hedge. **The pair is the claim**: a builder that
ignored `travel` satisfies the first alone and one that always shifted satisfies the second alone. It
is driven rather than rendered because no denial fixture in either harness stages a `horizon` row, and
a sentence is a string — a frame shows a plausible verdict whichever clock it quotes.

## `chapters/trade.gd` — the cargo picker and a shipment in flight (arc #527, issue #517)

> #### THE SHEET IS ONE ROW PER GOOD NOW, AND THE CHAPTER WAS RE-AIMED WITH IT
>
> `band-city-panel.md` → "ONE ROW PER GOOD". `EXPECTED_CHECKPOINTS` **144**, RE-MEASURED. Frames
> added: `trade_cargo_grades_open` (the hide's two grades, best first) and `trade_sheet_prototype`
> (the approved prototype's own band, goods and numbers, for the side-by-side). `trade_cargo_over_cap`
> is now **`trade_cargo_fit_to_pack`** — a smaller party trims the load bottom up rather than greying
> the Send. `trade_hover_destination` is **retired** with the armed trade pick: the destination is a
> click on a ringed band while the sheet is open, and the remembered sighting rides the `To` row's
> hover. The claims that are this rework's: the opening sheet's two Send reasons, one row per good in
> order with no row for a stone pile held at zero, the hide's sub-line by EQUALITY, collapsed grades
> and a single-grade good with no disclosure, best grade first on `+` / spill / `−`, a full pack
> greying `+` and `All` with its reason, and the sent cargo and command line equal to the per-pile
> manifest's. Lines are found by `CARGO_ROW_KEY_META` and their own Labels, case-insensitively; a
> good's main line also carries `CARGO_GOOD_ROW_META`. **Sabotage-verified** by reversing the grade
> order: the four best-first claims fail, and the pack-clamp claims after them cascade.

> #### …AND IT RENDERS THE BAND PAGE'S PEOPLES TAB (issue #549)
>
> `EXPECTED_CHECKPOINTS` **180**, RE-MEASURED. Four frames on the right dock's Peoples tab,
> after the Food-ledger states and before the panel is released: `connections_roster` (thirty
> ties — growing, fading named by its remembered `subject_name`, fading named by its tile, 26 more
> fading, parked), `connections_roster_scrolled` (the list scrolled to its end, the parked tie in
> view), `connections_roster_ties_only` (only `update_connections` pushed: the neighbour's tie at 50%
> and fading, one more tie met, no population push) and `connections_roster_empty` (the neighbour,
> which knows nobody). The claims: the tab is its own zone and the band zone has no roster; every tie
> has a row; the badge counts the ties; the rows sit in the sanctioned `HudConnectionsVocab.LIST_NAME`
> scroll and overflow it; every row ends clear of the scrollbar's left edge (the gutter); the order
> is the roster's own sort (the ties are pushed out of order); on
> the ties-only frame the row reads the new strength and state, the tab and its scroll are the same
> nodes, and the badge reads the new count; the empty band has no badge. The chapter sets the turn
> to `ROSTER_TURN` and hands back the prior turn, ties and roster. Two more frames once the panel is
> released, on the no-dock drawer: `connections_roster_drawer` and
> `connections_roster_drawer_scrolled`, asserting the drawer carries the Trade section and then the
> roster, siblings in that order after Parties, with every tie, and that the drawer's own scroll
> reaches the roster.
> **Sabotage-verified**: dropping the `refresh_connections` call fails exactly the update claim
> (`75% · growing`) and the badge claim (`30, want 31`).

**Sits after `crafting_bench` in `CHAPTERS`** — it was appended last when it landed, and
`selective_gather`, `knowledge_panel` and `supply_network` have followed it since, which is exactly
the case the release note at the end of this paragraph exists for. **Seventeen frames and one hundred
and three `PASS`** (`EXPECTED_CHECKPOINTS := 120`) — nine for the shipment itself, then seven for the
typed cargo row (issue #620): `trade_cargo_typed`, `_typed_invalid`, `_typed_held`, `_typed_cap`,
`_max`, `_typed_then_stepped`, `_step_clamped`. Plus one more in `chapters/event_dock.gd`, where the
shipment's `destination=` label swap belongs beside the band-label trio it extends rather than in a
chapter that instantiates no dock. It injects a real `BandCityPanel` docked RIGHT on the PARTIES tab,
drives the whole shipment through the controls a player uses — the Trade verb on the shipper's band
drawer, the sheet in that drawer, its send arming the destination pick, the click on the map — and
releases the panel and hands the reference band back before it ends, so a chapter appended after it
starts where every other one does.

**Every control is driven, not set.** The drawer's Trade verb is pressed (by
`HudWidgets.VERB_BUTTON_META`, never by face), the send is pressed by `SEND_TRADE_CONFIRM_META`, the
hover and the click go through `HudLayer.notify_hex_hovered` / `notify_targeting_click` — MapView's
`tile_hovered` / `targeting_clicked` edges — the party is raised through its
stepper's `+` reading `PARTY_STEPPER_COUNT_META` back on each press, and each cargo row is loaded
through the row's OWN handles — repeated presses of its `+` (`_load`), an amount TYPED into its field
and committed with Enter (`_type_cargo`), or its `Max` (`_press_cargo_max`), all three since issue #620
— which is what exercises the clamp to the row's ceiling and the per-commit rebuild rather than the
members behind them.

**THE DESTINATION IS THE LAST STEP, AND THE CLICK COMMITS** — `trade_verb_row` (the verb row, and where
the 📦 mark must DRAW), `trade_sheet` (the sheet on the sender's own drawer, no pick armed, no
destination named on it), `trade_cargo_loaded`, then the send pressed: the pick armed and the send
drawn armed, and `trade_hover_destination` — the banner over the tied neighbour naming it with its
REMEMBERED position and the `≈` walk. Over the parked tie the banner gives the parked reason, and a
click there sends nothing with the pick still armed; the click on the neighbour sends ONE shipment
with the captured party, closes the sheet, and leaves both the selection and the Band panel on the
SENDER, and the tie highlight goes with the closed sheet.

**THE DESTINATION PRE-SELECTED ON THE MAP** — the sheet re-opened and re-loaded: its highlight rings
the live tie's hex and never the parked one (`TARGETING_HIGHLIGHT_TILES_KEY` read off the descriptor)
and is not targeting; a click on the ringed band sets the destination — `trade_sheet_destination`: the
`To` row naming it, the REMEMBERED sighting under it — sending nothing and moving neither the
selection nor the panel's subject. The row's `✕` (`HudWidgets.FIELD_CLEAR_META`) clears it, a second
click sets it again, and the Send then sends ONE shipment to it with no pick and closes the sheet.

**THE RING FOLLOWS THE TIED BAND.** The sheet is re-opened, and a new roster moves the neighbour to
`NEIGHBOUR_MOVED_TO`: the last descriptor `targeting_changed` handed MapView must ring the NEW hex and
not the old one, and a click on the new hex must pre-select it. Judged on the emitted descriptor
because that is the set MapView's click capture reads. **Sabotage-verified** by making
`TargetingController.refresh_live_targets` a no-op and dropping `set_preselect`'s changed-set check:
EXIT=1, exactly the ring claim fails (it still rings the old hex); the click claim stays green,
because the harness hands the click straight to `_try_preselect`, which resolves live. The sheet is
closed and the roster restored, then re-opened and re-loaded for the cargo states that follow.

**A lambda captures a local by VALUE**, so a witness assigning to a `var` outside it reports nothing
ever happened; the chapter's witnesses are containers.

**The claims that only a driven run can make:**

| claim | why nothing else says it |
|---|---|
| a click on the PARKED tie's last-seen tile sends nothing and the pick stays armed | a pick that accepted any tied band would send a shipment the server refuses |
| the committing click moves neither the selection nor the panel's subject | a click that also selected would put the destination's drawer under a sheet it no longer shows |
| the destination's position is worded as REMEMBERED, and the walk wears `≈` | the arc's keystone; a live-position render is indistinguishable in a screenshot |
| a material row names the pile's RATING | the fixture holds TWO `hide` piles at different ratings, which is the only shape that can fail |
| mass and cap composed from the FIXTURE's side | the harness and the sheet arrive at one number from opposite ends |
| an over-cap manifest disables the send | the client's courtesy, reached by shrinking the party rather than by growing the cargo, so the cap moves and the manifest does not |
| the shipment's materials are **not** summed | asserted as an ABSENCE — a row that added hide to bone still renders two plausible numbers and every other assertion passes |
| the in-flight `Carrying:` row weighs the WHOLE PACK against the cap | composed from the fixture's own terms (`12 food + 0.5 × 6.0 hay + 2.0 × (4.0 + 1.2)` = 25.4 of 40), so the row and the compose sheet's meter arrive at one number from opposite ends. It read `12.0 / 40.0` — the cargo's FOOD over the MASS cap — and every other claim on that row passed |
| a bale is PRICED, and the under-priced reading is asserted absent | issue #590. `trade_cargo_hay` loads the hay row beside the food and hide ones and reads the meter twice: the three-term mass must be there, and the two-term one (the manifest with its fodder term dropped) must NOT. A meter short of that term still shows a mass, a cap and a live send, so every other claim on the sheet passes on it — and the send it clears is one the server refuses |
| the shipment's hay is its own term and is **not** added to its food | the same absence assertion the materials get, for a worse reason: a `Carrying:` row quoting the two accounts' total looks like an ordinary shipment and promises the destination a food delivery its larder never receives |
| the destination `BandId` never appears on screen | the id is distinctive (`BandFx.FIXTURE_BAND_ID_OFFSET + entity`), so a leak has something to find |
| the `Bound for` row names the band anyway | the fixture publishes `expeditionDestinationName` as `""` — the LIVE shape, bands having no names — so the row can only read `Band 2` by joining the roster on the id beside it |

**`trade_verb_row` carries the GLYPH check, and that is not decoration.** A mark missing from this
client's fallback font renders as an INVISIBLE GAP — no tofu box, nothing an assertion can see — and
that is exactly what 🤝 did on the Food breakdown's transfer rows before it was replaced. The frame
is the only thing that catches it.

**The party fixture carries the hay lever** (`carry_fodder_weight`), which the native decoder echoes
onto every cohort, and the chapter publishes the per-material weights as the crafting catalogue
(`_publish_catalogue` → `MaterialCarry.set_catalogue`, the shipped hide 1.0 / bone 1.5 / fibre 0.4 /
wood 2.4 / stone 3.0; wire `MaterialDefState.carryWeight`). The shipper and prototype bands state the
pack echo under its #732 names — `carry_per_worker` / `carry_fodder_weight` (wire `carryPerWorker` /
`carryFodderWeight`, renamed from `expeditionTrade*`; the flat `carryMaterialWeight` is retired) — and the prototype band's pack is the shipped porter lift **12.0** (#1074; it was 7.0). Without the weights
the `Carrying:` row prices the pack at its food and the mass claim above goes green on the defect it
exists for. **The fodder weight is deliberately 0.5** — neither 1.0 nor the material
weight — because at either of those a three-term mass is indistinguishable from a two-term one that
lumped the hay in with the food, and every number in the chapter would pass on a client that dropped
the term.

**The Food-ledger half opens the disclosure, and it is now the ONLY thing that can see the two
terms**: the headline states the steady rate and deliberately says nothing about a transfer
(`band-readouts.md` → "The Food line's TRANSFERS are breakdown rows"). **Its label search starts at the HARNESS ROOT, not the
HUD**: a player band's detail renders into the Band/City panel, which is a sibling `CanvasLayer`
rather than a child of the HUD, so a HUD-rooted walk finds nothing and the click silently never
happens.

**A PNG-LESS THIRD OPENING RIDES AFTER IT — the COMMAND-REFRESHED frame** (issue #517): the same
band with `transfer_received` / `transfer_sent` zeroed and the per-turn pair intact, i.e. the frame
the sim rebuilds from live components after any dispatched command, asserting both `⇄` rows are still
itemized. **No picture can make that claim** — the two readings differ only in which field the rows
came from, and the wrong one renders no rows rather than wrong ones. It is judged as a PAIR with the
turn frame above, and the accumulator is ZEROED rather than left behind, because a client rendering
whichever term is non-zero would otherwise pass both. Sabotage-verified: pointing the rows back at
the accumulating pair fails exactly these two and nothing else in the run.


## The one-row rung readout, and the never-finishes repro (issue #545)

Two frames and a re-pointing pass across `chapters/improvements.gd`,
`chapters/herd_graze_pen.gd` and `chapters/compose_rungs.gd`. The behaviour is `selection-card.md`'s
and `labor-ui.md`'s; what belongs here is the shape of the drive and the fixture arithmetic it moved.

- **`improvement_never_finishes_unstarted` was the reported repro, and §4.6a INVERTED it** — it is
  `improvement_unstarted_standing_price` now. The frame is unchanged (a wild patch, Cultivate
  declared, one builder) and every claim on it flipped: the rate is not a build term any more, so the
  honest answer is the `≈50 turns` the frame used to name as the defect, and the `∞` it used to assert
  is what must now appear nowhere. See "The rate is not a tax on building" below.
- **`tile_two_meters_live` is the both-rows frame**, and its third claim is the SILENCE — a patch whose
  keeping is paid carries no mark on either row. Its Field meter and turn count are deliberately
  unlike every other build reading in the chapter, so a card rendering one rung's numbers on both rows
  cannot pass.
- **The five hazard states are asked of the PRODUCER as one conjunction** (`_hazard_states_all_marked`),
  because two of them render in states no frame stages and the claim is about the SET.
- **`_meter_value_markup` became `_rung_value_markup`**, and the needle is now the whole rendered value
  rather than a verb: the card states `≈11 turns (96%)` where it stated `Preparing 48 / 50 work (96%)`,
  so a needle built from a build verb would be asserting a readout that no longer exists.

**THE FIXTURES GREW THE RUNGS' OWN RATES, AND TWO STATES HAD TO BE RE-STAFFED FOR IT.**
`BaseFx.price_plant_build` now sets `patch_cultivation_upkeep_demand` / `patch_field_upkeep_demand`
and `HerdFx.price_animal_build` takes the animal rate as a PARAMETER — the animal rungs both declare
`1.0 × source_load`, so a warren's rate is not the reference herd's. **While** the rate was a real
term of the pace — it was briefly `crew − rate`, and is not now —
`improvement_stressed_advances` staffed THREE builders where it staffed one and the kit-swap counts
moved 17/11/9/4 → 25/17/11/6.

**§4.6a UNDID BOTH OF THOSE, WHICH IS WHY THIS BLOCK IS WORTH READING TWICE.** The rate stopped being
a build term, so the fixtures' rates stopped pacing anything and both re-staffings reverted: the
stressed frame is back to ONE builder at `≈50 turns`, and the kit-swap counts back to 17/11/9/4. The
rates themselves stayed — they are the offered face's STANDING PRICE now, quoted rather than
subtracted — so `price_plant_build` / `price_animal_build` still set them, and the kit-swap clause is
asserted WITH the standing half (`_kit_swap_held_price`).

**A clean run is 331 frames / 1051 `PASS`, exit 0 — RE-MEASURED**, as this file's own rule says. The
recorded figure before the DECLARED improvement state was **328 / 1040**, and the frame count moved by
three against ONE frame added — which is this line's own instruction being earned again: two frames
had accumulated un-recorded, exactly as four `PASS`es had the time before.

## The improvement control's DECLARED state, and the build line's three inks

One frame (`compose_offer_no_hands`, appended last in `chapters/improvements.gd`) and eleven claims.
The behaviour is `labor-ui.md`'s — "A DECLARATION IS NOT A BUILD" and "THE BUILD LINE'S STATE IS ITS
COLOUR"; what belongs here is the shape of the drive and the two re-pointings it forced.

- **`tile_build_unstaffed` gained the three claims that say the door opens both ways** — the control
  is a `CheckBox` in `IMPROVEMENT_STATE_DECLARED`, it is TICKED, and it is LIVE *on a band whose
  `effective_idle` is 0*. Three claims rather than one because they are one claim each about the three
  ways it used to fail: the wrong node type (a `Label` has no toggle), an unticked box (which would
  read as no declaration at all), and a disabled one (which cannot be undone).
- **`compose_offer_no_hands` KEPT ITS NAME AND ITS FIXTURE AND ASSERTS THE INVERSE** (§2.5). It staged
  a band whose every hand is on tile A and opened a sheet over an UNWORKED tile B, so the build pool
  was empty and the box greyed out with its reason. **Declaring costs no hands now** — ticking
  declares a build the site's crew works — so the state it stages has no refusal left in it, and what it
  asserts is that the box is OFFERED, LIVE, and mounts no builders control of any kind. The precondition
  (`effective_idle == 0`) is what keeps that a claim rather than a tautology: a fixture that had
  stopped being hand-starved would pass it for the wrong reason.
- **The three INKS are asserted as a set across three frames**, read as the RESOLVED font colour
  through `ForageFx.improvement_face_color` — a `Color` reader, because the pace has three states and
  the two `∞` ones read alike through the warned/not-warned bool it replaced (which survives, written
  in terms of it). `improvement_turns_lone_crew` is red-losing and `improvement_turns_full_crew`
  green-growing, asserted as a PAIR on one frame's claim so a face pinned to either ink fails the
  other; `improvement_rung_slipped` is the other red one, reached through the SLIDING state rather
  than through an arithmetic sign.
- **The retired threshold is now asserted as an outright ABSENCE, on both sides of the A/B**
  (§4.6a). The mechanism under it is gone: the keeping owes the rate at every fullness, so no rung
  declares a build-crew bar. `ForageFx.build_work_floor` / `build_work_floor_tooltip` and
  `BUILD_WORK_FLOOR_ABSENT` are deleted with it, since a scanner for a meta nothing stamps answers
  `absent` on every sheet in the game — an assertion that cannot fail. The sheet mounts no build crew
  row at all, so the surviving structural claim is `Readout.stepper_count` pinning the sheet at ONE
  stepper, which is what catches a build control re-added under any meta, any label or none.
- **TWO EXISTING CLAIMS WERE RE-POINTED, and both were asserting the bug.**
  `improvement_turns_*`'s *"amber while the crew is under it, and quiet once it is cleared"* was about
  the deleted note. And `herd_compose_reopen_fresh`'s precondition asserted that a WILD herd with Tame
  declared and nobody on it quotes a `Taming — 0%` METER — which is the one-way door in miniature. Its
  claim was never the meter: it is the stale-vs-fresh dict, and the baseline only has to establish
  that the sheet is not ALREADY quoting the taming herd's 4%. It asserts the DECLARED state and the
  absence of that meter instead.

## The rotting build sentinel, and the hand-off window (PR #557 review)

One frame and eight `PASS` across two chapters, for the two client-side defects the sim's
`BUILD_METER_ROTS` split and the crew-hand-off producer left behind. The behaviour is `labor-ui.md`'s
and `turn-orb.md`'s; what belongs here is the shape of the drive and the re-aiming it forced.

- **`tile_meter_rotting` is the fourth answer on the tile card**, appended straight after
  `tile_meter_never`, and it is judged **against** it rather than alone: the two are one step apart on
  the same patch at the same meter, and the whole claim is that they read DIFFERENTLY — same `∞`, same
  hazard mark, different words and different INK. Two claims, and the second is the one that would
  have caught the bug: the positive alone passes on a card rendering BOTH rows, so the holding row's
  exact value must be ABSENT from this frame.
- **The claim is word-AND-tint markup, and the tint is the half that was missing.** Both states lead
  with `RUNG_HAZARD_GLYPH`, so a claim about the mark passes on a rotting build painted amber.
- **`ForageFx.improvement_face_is_warned` became `improvement_face_stops`** and now answers for BOTH
  stopping inks. Hard-wired to `WARN` it FAILED on the redder, worse half of the claim it exists to
  make — which is exactly what happened when the sentinel was honoured, because the lone-builder A/B
  frames quote a NEGATIVE net (one hand against `plant:tended`'s 2 work) and had only ever read amber
  because the client flattened the two answers. Where a frame means one specific ink it compares
  `improvement_face_color` directly.
- **TWO EXISTING CLAIMS WERE ASSERTING THE FLATTENING.** `improvement_turns_lone_crew`'s pace claim
  read *"a HOLDING build line is amber"* for a crew the chapter's own constant doc already described
  as a negative net, and the unstarted repro's ink claim was the same one rung over (that frame has
  since inverted outright — see below).
  Both name the LOSING red now, and the holding ink's own frame is `tile_meter_never`, on the card,
  where a crew EXACTLY at the rate is staged.
- **`UNKNOWN_BUILD_TURNS_SENTINEL` moved `-3` → `-4`.** It stood for *whatever the wire grows next*
  and the wire grew it, so the harness was holding the client's failure to follow in place, green. **A
  sentinel-is-unknown claim has to be re-aimed the day the schema spells that value**; it is one past
  the last one defined, and it moves again the next time the schema grows.

**The hand-off block is PNG-LESS and DRIVEN** (`chapters/turn_orb.gd`, appended last), because both
failures render a perfectly ordinary popover — correctly shaped, worded and inked rows, just too many
of them, and only counting says so. The producer is asked directly
(`AttentionController.build_band_attention([], [])`, counting `crew_handoff` rows) over an events
array in each of the two shapes the wire really delivers:

| fixture | the failure only IT reaches |
|---|---|
| the full snapshot's whole retained RING — this turn's two hand-offs plus older ones | a producer with no `tick` filter re-dates the retention window to now |
| the mid-tick RECAPTURE, re-shipping this turn's rows at their own `seq`s | a producer with no `seq` set announces each one twice |
| the same rows re-stamped for the NEXT turn | the vacuity guard — both claims above pass on a producer that has stopped ingesting at all |

**The old rows are hand-offs in every other respect** — same action token, same status tokens — so a
filter keyed on anything but the tick lets them through; and they are chosen to push the count PAST
`ATTENTION_HANDOFF_MAX_ROWS`, a flood that stayed under the cap being counted correctly and still
wrong. **The details are spelled as chapter constants**, copied from `systems::labor`'s completion
pass, the `_assert_horizon_floor_is_the_whole_trip` rule: an expectation composed through
`AttentionController`'s own tokens can only agree with itself.

**The restore is load-bearing** — the window is cleared on a turn CHANGE, so an empty array ingested
against the turn already held leaves it exactly as it was and leaks three rows into every state after.

**Sabotage-verified, disjointly.** Restoring the old flattening in `build_turns_remaining` fails
exactly the rotting frame's DANGER-ink claim and nothing else in the run (the hazard-mark conjunction
correctly stays green — a flattened `-3` still reaches the STALLED hazard, which carries the mark,
which is why that claim cannot stand in for this one). Removing the tick/seq filter fails exactly the
ring and recapture claims, the vacuity guard correctly staying green.

**A clean run is 333 frames / 1077 `PASS`, exit 0 — RE-MEASURED**, as this file's own rule says.

## A site's build crew is dialled once and stamped on every source (`fixtures_crew.gd`)

A build is worked by its own site's crew (`docs/plan_labor_at_scale.md`), so the count rides each
source row as `builders_staffed` / `builders_kitted`, with `builders_cap` the fixture's own (it says a
build is declared). `CrewFx.staffed` holds the dialled number (`UNSET` leaves a fixture's own numbers
alone); a chapter dials it once with `BandFx.staff_builders` and every source that passes through
`ForageFx.floorify` — every show, compose and herd refresh in the harness — is stamped with it through
`CrewFx.stamp`. `BandFx.without_builders` resets it to zero and returns the band unchanged, a band dict
carrying no builders any more.

## The kit swap's A/B prices the build at the rung's own kit

`chapters/compose_rungs.gd`'s `herd_kit_swap_bare_build` / `_geared_build` hold the hunt picker FIXED:
the sheet does not price a build at its own picker's kit (`labor-ui.md` → "A BUILD IS PRICED AT THE KIT
ITS RUNG WANTS"). The claims are made on the PRODUCER — `build_turns_at` at the two kits' own resolved
gear (`KitRoster.build_gear`) — and the two frames show the sheet is otherwise identical under both.

- **`BandFx.staff_builders(band_labor, workers, _kit_id)` accepts a kit id for call sites that dial
  one and carries no state**: the kit is the rung's own, never a band role's.
- **The chapter's own synthetic handling entry (`HANDLING_KIT_ID`) and its `kit_tiers` row state
  `build_work_branch: animal`.** A worth without a branch serves NO web, so the geared reading would
  have read the bare answer for a reason that has nothing to do with the row under test.

## The rate is not a tax on building (`docs/plan_standing_upkeep.md` §4.6a)

No frame added, no frame removed, and **one frame renamed because its claim inverted**. The behaviour
is `labor-ui.md`'s; what belongs here is the fixture arithmetic, which moved in three places.

- **`improvement_never_finishes_unstarted` → `improvement_unstarted_standing_price`.** A wild patch
  with one builder now reads `≈50 turns` in green: nothing is banked, so nothing can rot, so the whole
  of that hand's output is progress. Its old positive (`∞`) is its new negative, and its old negative
  (`≈50 turns`) is its new positive — which is exactly why it was renamed rather than re-worded. A
  third PRECONDITION rides beside the two it already had: `meter_rot_per_turn` really is zero here. It
  gains a PNG-less step at the end — the same rung unstaffed back to nobody, so the OFFERED face can
  be read: **a RUNNING face carries no price at all**, so the standing-price claim can only be made
  where the rung is still an offer.
- **The turn A/B is staged on a SHORT-KEPT patch** (`_short_kept_food_tile` — a stated
  `meter_rot_per_turn` of 2.0 with the `patch_upkeep_shortfall` that explains it). The reference patch
  rots at nothing and every staffed builder on it climbs, so without the re-staging the lone-crew
  frame would quote `≈20 turns` in green and the two `∞` claims would have been asserted away. **The
  subtracted 2.0 is unchanged and its IDENTITY is not** — the counts (10 at four hands, `∞` at one)
  are the same numbers about a different mechanism, which the fixture's own doc says out loud.
- **The rot the fixture states is above what any shipped plant rung can bleed** (`plant:tended` 0.5,
  `plant:farm` 0.75, and the animal web zero by construction), so neither `∞` is reachable at a
  staffed build crew on shipped config. The client must still render both, so the state is staged;
  whether it is reachable in play is the sim's question.
- **`HerdFx.ANIMAL_METER_ROT` is a CONSTANT, not a parameter** — no animal rung declares a
  `meter_decay`, so an animal meter never goes backwards. It is stated rather than omitted because the
  closed form nets it: an absent field and a stated nothing are the same arithmetic, and only one of
  them says the nothing is a fact about the web.
- **`ForageFx.build_work_floor` / `build_work_floor_tooltip` / `BUILD_WORK_FLOOR_ABSENT` are deleted**
  with the meta they scanned for; the claim they served is an ABSENCE of any build control, asserted
  by `Readout.stepper_count`.

### …and the second landing: a PARKED build is not a failure

The sim's "no answer" boundary moved from *is anyone staffed* to *is there work banked*, so zero
builders became a reported state rather than a silence. Frame-count neutral again; **one frame renamed
for the same reason as before, its claim having inverted.**

- **`tile_meter_reverting` → `tile_meter_held`.** Same patch, same 96%, same nobody-on-it — and it
  reads `Held at 96%` in NEUTRAL ink with **no hazard mark**, where it read `⚠ Reverting 96%` in
  amber. The negative is asserted beside it (the mark is nowhere on that rung's value), because the
  whole point is an absence and a positive claim alone cannot see one.
- **The hazard SET shrank, and the shrink is asserted.** `_hazard_states_all_marked` carried *work
  banked and nobody on it* as state (2); it now carries the same state as a **`not held.contains(mark)`
  negative** inside the same conjunction, which is where the set is decided rather than sampled.
- **The turn A/B is staged at `plant:tended`'s OWN shipped rot (0.5), not a fixture figure.** Both
  crews outrun it — `≈40 turns` at one hand, `≈6` at four, both GREEN — which is the shipped plant web
  being honest: no plant rung bleeds faster than one worker banks, so a lone builder is slow rather
  than doomed. **The two `∞` states are reached at ZERO builders**, PNG-less on the same sheet: red
  `∞` on the short-kept patch, and the HELD pace asked of the producer for the half that is not a
  failure.
- **`build_pace` takes the CREW now**, because one wire value covers two states. The pair is asserted
  at the producer (`HOLDS` + no crew ⇒ `BUILD_PACE_HELD`, stops nothing; `HOLDS` + a crew ⇒
  `BUILD_PACE_HOLDING`, stops), since a frame can stage only one of them at a time.
- **`rung_row_value`'s `building` became `staffed`**, and the harness spells it `STAFFED` /
  `UNSTAFFED` rather than a bare bool: at a call site `false` says nothing about which of the two
  `BUILD_METER_HOLDS` readings the row is being asked for.
- **`band_panel_preview._assert_unbuilt_warning` asserts the MERGED note.** Its row still warns; what
  changed is that it wears the keeping note rather than a build-crew one, and the `unbuilt` model flag it
  read is gone.
- **`tile_two_meters_live` gained a PNG-less second reading with the keeping SHORT** — the one shape on
  which the at-risk mark has a choice of rows, and the shape a mark on the wrong row is invisible in.
  It asserts the routing at the producer (`at_risk_rung` answers Sow; `rung_is_under_kept` is true for
  Sow and false for Cultivate) **and** as rendered (the tended row keeps its badge unmarked), plus the
  third claim that makes the withheld mark safe: the card still carries its `At risk:` row. The
  negative rides `_hazard_states_all_marked`'s conjunction as state (6), so the SET decides whether a
  mark means anything rather than one frame sampling it.
- **`tile_meter_stalled` is the two-producer EQUALITY made visible** — a half-built Cultivate on a
  patch drawn below its own floor, nobody on it. The card renders the sim's `⚠ Stalled 96%` and the
  sheet answers `BUILD_TURNS_NO_ESTIMATE` for the same crew of zero, with the negative naming the
  reading a crew-gated work predicate produced (`held`). The precondition — the floor really does
  stand above this patch's stock — rides beside it, or the frame is about a patch with room to work in.
- **`_hazard_states_all_marked` grew a SEVENTH state: the routing on the UNBUILT arm.** `built` forks
  before the routing does, so the built-row negative said nothing about a Cultivate abandoned under a
  declared Sow; that state is asserted to carry its own mark **and no `≈`**, which is the reviewer's
  defect denied by name. `tile_two_meters_live` renders the same walk PNG-less, with the precondition
  that `build_verb` answers SOW while `at_risk_rung` answers CULTIVATE — the shape in which the two
  per-source numbers name different rungs.
- **The `held` FACE is rendered, not only asserted at the producer.** The A/B's own sheet is recomposed
  over the kept reference tile — **the same coordinates**, so the composition survives the swap and the
  only thing that moves is the shortfall — and the face reads `— held` where the short-kept one reads
  `— ∞ turns` at the identical crew of zero.

## The compose sheet's fit waits a second frame (`docs/plan_standing_upkeep.md` §4.6b)

`improvements.gd` carries a claim that the land card's `At risk:` block names the ROLE that pays
(`selection-card.md` → "…BUT IT NOW CARRIES A REMEDY SUB-ROW"), sabotage-verified by dropping the
append.

**ONE FRAME MOVED, AND IT MOVED BECAUSE A LATENT FIT RACE WAS FIXED RATHER THAN BECAUSE THE COPY
GREW.** `forage_fodder_locked`'s compose card rendered **782px against a panel demanding 789, with the
internal scroll DISABLED** — precisely the clamped-short state
`_assert_compose_sheet_card_holds_its_content` exists to catch, and the only state in the corpus
within one line of that boundary.

The cause is in `ComposeSheet.refit`, not in the fixture: it waits ONE frame, then `_fit_width`s the
card and reads `_body.get_combined_minimum_size().y` **in the same pass**, so the height it fits to is
the previous layout's wrapping. Lengthening the offered face's standing-price clause by three words
was enough to make the two readings differ by 19px — one line. **`refit` now waits a second frame
after the width fit**, and the state renders 801 (its correct fitted height) with every other compose
sheet's card, panel minimum and body minimum **unchanged to the pixel** — measured across all eleven
states that assertion rides.

**The measurement that identified it is worth keeping**: print `card.size`, the panel's combined
minimum and the BODY's minimum together for every state the assertion visits. `card − body_min` is the
chrome `refit` used, and where that differs from the same subtraction on the panel, the two readings
were taken at different widths.

## `chapters/selective_gather.gd` — the species chips, and what they cost (the selective gather)

**Appended LAST in `CHAPTERS`**, after `trade`, so no existing frame moves. Twelve frames and
fifty-two `PASS`. It ends by closing the sheet, resetting the compose source and handing the
reference band back, so a chapter appended after it starts where every other one does.

**THERE ARE TWO CHIP STATES AND THEY ARE ASSERTED OFF `HudWidgets.SPECIES_CHIP_STATE_META`, never off
ink** — a filled pill is a thing an assertion cannot measure, and the meta is what lets a claim be
about the CONTROL. The retired third state (*default-included*) is why the meta existed at all; it is
still the right instrument, because the frame now carries the distinction as a pill's PRESENCE and a
scan cannot read that either.

**THE PRESSED CHIP IS THE ONLY CHIP THAT MOVES, and that is the regression this chapter guards.**
Measured in play on a basket of two — Tobacco Fields 57% beside Wild Grapevine 43%, both drawn as
selected — pressing Tobacco turned Grapevine off. `forage_take_only_pressed_moves` presses one chip on
a two-plant basket and asserts the OTHER chip is exactly where it was; **a basket of exactly TWO is
what the claim needs**, since on three plants a set-writing toggle and a subtracting one both leave a
plausible-looking row. The hay meadow is staged for it rather than a fourth fixture built, its
arithmetic already closing.

**AND NARROWING BY CLICK IS A SUBTRACTION NOW**, so `forage_take_chip_priced` reaches the scarce plant
by unticking the other two — which makes it the one state in this chapter that presses a chip TWICE,
and so the only one that can see a second press land on the first press's own answer.

**The other subject is the PRICE, and no picture can judge it.** The defect this chapter is written
against is a sheet SITTING STILL when a chip is ticked, which renders a perfectly ordinary readout —
so every price claim is a RELATION between two rendered readings of the same tile, never a magnitude
compared against a constant the fixture also states.

| frame | what only IT can say |
|---|---|
| `forage_take_default` | with nothing ticked every chip reads SELECTED, the line says the whole basket comes home, and the whole basket's take + useful count are recorded as the baseline everything below is a relation against |
| `forage_take_chip_priced` | two real presses on real chips move BOTH the quoted food and the useful-worker count — `0.96 → 0.15 FOOD` at 3 hands becomes `0.05 → 0.01` at 1 |
| `forage_take_narrowed` | the sheet OPENS on the selection the band's own row carries, and prices it IDENTICALLY to the ticked one |
| `forage_take_zero_food` | a plant paying `0.0` food is PRICED — a live `1.22 → 0.18 FODDER`, no food row, no *not priced* aside |
| `forage_take_unquoted` | a selection the WIRE priced no rate for quotes nothing, in words |
| `forage_take_absent` | **the OTHER silence, and it says NOTHING** — a selection naming plants this tile no longer grows quotes no take and prints no sentence, in particular not the frame above's. The composer's own reason is asserted directly (`SELECTION_REASON_ABSENT`), that two-state split being what keeps the surviving sentence off this state; judged with the frame above and with a third claim neither may swallow: a crop paying `0.0` food is FULLY QUOTED |
| `forage_take_cultivate` | single-pick: exactly one chip lit, and the line NAMES the crop the game would settle on |
| `forage_take_cultivate_picked` | picking a crop MOVES the lit pill — it picks the basket's OTHER `can_cultivate` member, since picking the crop the resolver had already settled on would light the pill that was already lit — and the line says cultivating weeds the rest out |
| `forage_take_cash_narrowed` | **the case the feature was argued on** — tick cotton, see `3.55 FIBRE · 1.52 TOBACCO` where the *not priced* apology used to be, and no FOOD row |
| `forage_take_cash_merged` | flax + cotton, both fibre payers, composing into ONE fibre row |
| `forage_take_cash_grain` | the same basket narrowed to the grain: NO material row at all, and the food still quoted |
| `forage_take_only_pressed_moves` | **the reported bug** — a basket of two, one chip pressed, the other exactly where it was |
| `forage_take_last_plant_refused` | the last remaining plant cannot be unticked, and the row SAYS why in the consequence line's own slot |

**THE TICK IS DRIVEN AS A POINTER GESTURE** (`_press_chip`, through `InputProbe`), because the tick
is what broke: a state that wrote the selection into `ComposeState` and re-rendered would assert the
harness's own write rather than the control's effect. A chip is a plain `Button` under a
mouse-transparent face, so a press at its rect centre reaches it exactly as a player's does — and the
press FREES that button (the compose block rebuilds), so the helper settles before anything is counted
and the caller must not touch it after.

**`_press_chip`'s RETURN IS NOT THE REFUSAL'S WITNESS**, and reading it as one is the trap that state
walked into first: it answers whether a button was found and a pointer pushed at it, which is TRUE of
the refused press too. What is declined is the MODEL's edit, so the verdict is read off the rendered
chip (still selected) and the rendered sentence — plus the NEGATIVE that the line it replaced is
absent, without which "states the reason" passes on a row printing both sentences at once. A fourth
claim presses another chip and requires the sentence to be GONE, which is what pins the flag as a
one-transaction memory rather than something the row keeps saying.

**THE SCARCE PLANT IS CHOSEN TO MOVE BOTH ARMS OF THE TAKE'S `min`** — the tile's smallest share AND
its poorest converter — so a sheet that re-clamped the crew without re-pricing, or re-priced without
re-capping, fails one of the pair.

**THE PER-SPECIES RATES ARE DERIVED, NOT AUTHORED** (`_price_basket`). The wire's contract is an
identity — `Σ(share × rate) == provisionsPerBiomass` — so three rates written freehand would describe
a patch no server can publish, and the sheet's composition would then be checked against arithmetic
that does not close. The fixture states WEIGHTS and normalises them against the patch's own
basket-averaged rate, so the identity holds whatever that rate is; the hay meadow does the same one
member at a time (`0.6 × (rate / 0.6) + 0.4 × 0 == rate`).

**THE MERGE CLAIM IS ARITHMETIC ON THE COMPOSITION, NOT A READING OFF THE TAKE.** Flax and cotton pay
fibre at rates 3.5x apart, so a composition that took the LAST one rather than merging by material id
lands on `0.12` or `0.42` where the weighted mean is `0.24` — and a take is that mean through two more
clamps, so a frame showing a plausible number cannot separate the two answers. The chapter therefore
calls `SourceForecast.selection_rates` directly for the merge, with a **single-species control** beside
it (cotton alone must compose its own rate, unmerged) so the `0.24` is demonstrably neither plant's
number by accident. The rendered frame's claim is the weaker, complementary one: the sheet draws ONE
fibre row.

**THE THIRD PLANT IS A CONTROL, AND THE FIT ASSERTION RIDES THE MERGED FRAME.** `wild_emmer` pays the
whole cash tile's food and NO material, so `forage_take_cash_grain` can claim "no row" is
distinguishable from a zero on the same basket. `forage_take_cash_merged` carries
`_assert_compose_sheet_fits` / `_assert_compose_sheet_card_holds_its_content` because a narrowed take
states every account the selection pays and this is the widest readout the sheet can produce — the nine
standing fit states are all whole-basket sheets and cannot see it (measured: 300 demanded of 306
usable).

**THE CASH TILE'S PATCH VECTORS ARE COMPOSED FROM ITS ENTRIES', never authored beside them** — the
`Σ(share × rate)` identity the schema pins, on every account — for `_price_basket`'s reason one
account out: a fixture stating them freehand describes a patch no server can publish, and the
whole-basket half of every claim is then checked against arithmetic that does not close.

**THE ZERO-FOOD STATE IS A PAIR ON ONE BASKET.** Ticking the hay must state no food row; ticking the
grain in the same meadow must still state one — without the second half, "no food row" passes on a
readout that stopped stating the account. Fodder needs no knowledge, so the hay account is live beside the `0.0` this state exists for.

**THE BRACKET'S CLAIM IS A DRIVEN PROBE, NOT THE FIXTURE'S NUMBERS.** Both surfaces read the wire's
`standing_biomass` now, so the fixture's figures MATCH the tile card's split on purpose — a fixture
that made them disagree would put two bracket sets for one basket on one screen and read as a defect.
`_assert_bracket_follows_the_wire` instead moves ONE entry's published biomass to a value no share of
this tile can produce, recomposes, asserts the chip followed, and restores it — PNG-less, so the
frames after it are the frames before it.

**`forage_take_narrowed` PAYS FOR A SECOND `_settle` EXPLICITLY.** `ComposeSheet.refit` waits TWO
frames — width first, then the body's height at that width — and every other state here composes
twice and pays that frame incidentally; this one composes ONCE on purpose (the selection must come
off the band's row and nothing else), so without it the card renders at the previous fit's height.

**Three existing negatives were re-pointed when the chips landed, and they were asserting a rule this
arc narrows.** `ForageFx.GATED_CROP_NEEDLE` was `"Wild Grain"` — a plant name asserted absent from
the whole compose sheet, to prove the retired crop LIST was gone. The chip row puts one chip per
named plant back on that sheet, so all three states now name Wild Grain legitimately. What those
states still claim is true and worth asserting — a sheet composing a plain gather offers no crop
CHOICE — so the needle is `GATHER_SHEET_CROP_KEY_NEEDLE`, the chip row's SINGLE-PICK key (`Crop`),
which appears only where a rung is in flight. A plant name is no longer evidence of a crop picker.

**RETIRED — `forage_take_overstaffed`.** It staged a crew above the standing row's `workersNeeded`
and asserted a chip-row idle warning that no longer exists: the crew stepper's own
`max N useful here` note moves with the chips now, so a second sentence would be a second producer of
one verdict. Its claim survives, sharper, as `forage_take_chip_priced`'s useful-count half.

**A clean run is 346 frames / 1177 `PASS`, exit 0 — RE-MEASURED**, as this file's own rule says. The
toggle fix added the two frames above and eleven claims net (four retired with the third chip state and
the crop-picker distinction it carried, fifteen added across the subtraction, the regression and the
refusal).

## `chapters/starting_loadout.gd` — the outfitting picker (issue #629)

**Appended LAST in `CHAPTERS`**, after `supply_network`, so no existing frame moves. Eighteen frames
and one hundred and seventy-one assertions (`EXPECTED_CHECKPOINTS` **190**, RE-MEASURED by raising
the const to an impossible number and reading `reached` back — frames count too). It ends by
publishing SHUT windows, so the surface it stands up is gone before anything appended after it could
inherit it.

⛔ **ONE CARRY METER (#732).** Every window is capped by its `carry_capacity` in load — expanded item
units × `item_carry_weight` + Σ material units × that material's catalogue `carry_weight`, all 1.0 in this
chapter's fixture catalogue (a deliberate unit-weight one; `opening_card.gd` walks the shipped hide 1.0 / bone 1.5), so `big_game` (spears + sled) weighs 2 and `gathering` 1. The grant's WHOLE carry is **78**
with a **fixed 18 larder** inside it (`food_fixed`), so its goods allowance is 60; its held default
(4/4/4 kits = 20 items, bone 3 / fibre 17 / hide 8 = 28 units) weighs **48**, so the card opens on
`12 / 78 left` with a `Food 18` legend. Meter needles are LITERALS (`/ 78 left`,
`0 / 18 carry left`, `0 / 24 left`, `0 / 125 left`), never composed through
`CARRY_REST_FORMAT`. ⛔ **No meter in the chapter is negative or in `WARN`**: a band that is not
moving is never warned that it is over its carry (`starting-loadout.md` → "THE FREE ROOM FLOORS AT
ZERO").

⛔ **THE WINDOW RIDES THE COHORT, so the chapter pushes TWO seams in `Main`'s own order**:
`update_opening_loadout` (the campaign's half — the pick list, the craftable ids and the two carry
weights) and then
`update_band_alerts` (the bands, each carrying its own `loadout_window`). The campaign half has to
land first or the allocation has no pick list to be filtered against. Every re-push that used to
re-state the window is a roster push, and the SHUT state pushes both bands with their windows closed
rather than an empty roster: the bands are still there, it is their windows that shut.

> #### ⛔ THE CARD HOLDS NO DRAFT, SO THE CHAPTER IS A COMMAND LOG AS WELL AS A PICTURE WALK
>
> The sim outfits a band when it makes it and every stepper press sends a whole-order replacement
> (`starting-loadout.md`), so three things changed in how this chapter is driven:
>
> - **The emit sink is connected for the WHOLE chapter** (`_orders`, a METHOD not a lambda — a lambda
>   captures a local by VALUE and reports that nothing happened). A block that connected only for
>   itself would leave the fixtures unable to say what a band holds.
> - ⛔ **EVERY FIXTURE BAND PUBLISHES THE LAST ORDER THIS CARD SENT FOR IT** (`_held_kits` /
>   `_held_materials`), falling back to the default outfit. That is what a server does — it applies
>   the order and republishes the band — and a fixture re-stating a stale allocation would be a server
>   that ignored the player, which the card would rightly (and confusingly) adopt. **A REFUSED order is
>   popped off that record** in the rollback state, because no server saw it.
> - **The campaign fixture states no material pre-fill.** No client reads one (the wire carries no
>   kit pre-fill at all), so a client that seeded from the campaign section rather than the band's
>   window renders an EMPTY column here rather than a doubled one — which the held-counts claims catch
>   at `got 0`.

**MOST OF IT IS ASSERTIONS, AND THAT IS THE POINT.** Every claim the third column makes renders as a
plausible picture whatever it says — a row reading `×3`, a dash on a row that should read `×1`, a
knowledge-gated bench tool quietly present. So the arithmetic is asked of the rendered CONTROLS (by
meta, never by scraping a subtree's text) and the frames carry the layout.

| frame | what only IT can say |
|---|---|
| `starting_loadout` | the three columns fit side by side at the shipped width; the legend and the recipe rows draw the SAME five inks; the picker OPENED ITSELF on what the band holds — kits 4/4/4 and the pile on the profile's defaults, `12 / 78 left` over a `Food 18` legend — and the two-item `big_game` row says `· 2 carry` where the one-item `gathering` row says nothing about carry. **The card is placed at the top-left of the room on this ONE frame** — a first-render placement race that predates the per-band arc, confirmed by rendering the pre-arc client in the same environment; every later frame centres |
| `starting_loadout_picked` | three real presses of the Stalking kit's `+` move the meter — and **each one sent ONE order carrying the WHOLE allocation**, every kit and every resource the band holds, with no footer control touched. A replacement naming only the pressed row would order the rest away and reads as a perfectly correct line |
| — (PNG-less, on the same card) | ⛔ **a refused send takes the press back.** The `has_method` name `Main` probes for is asserted first (that probe fails SILENTLY), the row is seen to MOVE, then the emitted payload is handed to `revert_starting_loadout` — `band_panel_preview._assert_pending_assign_rollback`'s shape, and for its reason: a card showing one more kit than it ordered is an ordinary card. A fourth claim pushes the next frame and requires the rolled-back row to stay put, which is what says the un-sent order left no echo waiting |
| `starting_loadout_spent` | the carry spent to the unit — every `+` disabled, kit and resource alike, the bar full with **no remainder sliver**, and the footer control's face UNMOVED from the frame above |
| `starting_loadout_dismissed` | the dismissed state leaves a live reopen control on screen rather than nothing at all |
| `starting_loadout_reopened` | ⛔ **the footer control closes the card and SENDS NOTHING**, and nothing is lost by pressing it: the still-open frame the sim really sends, reopened, with every kit intact and no refusal and no forfeiture claim. The pair is the claim — a control that still ordered would double every press's send, and a card that came back empty would be the old defect in new words |
| `starting_loadout_orb_unspent` | the orb AMBER with one unit of carry still to pick, its popover row reading `Band not fully outfitted` / `Brackwater — 1 unspent` (by equality, and the noun `unit` absent) and wearing `Open ▸` |
| `starting_loadout_orb_ready` | the same orb BLUE with the carry full, reading `Band outfitted` / `Brackwater — everything is picked` — **still present, still `Open ▸`**, which is what says a dismissed card is reachable right up to the advance |

### The REFUSED pair runs last, after the flicker pair

A refused order moves no band row, so the card is put back by a `starting_loadout` `command_events`
row alone (`starting-loadout.md` → "A REFUSED ORDER IS AN EVENT ROW"). The block presses a `−` (the
flicker pair leaves the adopt band's carry with too little room for a `+` to be sure of landing),
pops that order off `_orders` because no server holds it, and feeds rows through
`HudLayer.ingest_command_events` — the seam `Main` uses. Its `seq` starts one above the card's own
cursor, since earlier chapters have already fed the HUD sequenced rows. **Every simulated snapshot
opens with `_next_snapshot()`** (`HudLayer.update_overlay`, which `Main` calls first in every
snapshot): the card treats a refusal read in the same snapshot as a newer published state as the
older fact, so a block that skipped the boundary would see its refusal swallowed by the previous
block's echo.

| frame | what only IT can say |
|---|---|
| `starting_loadout_refused` | the pick back on what the band holds, the carry meter with it, and the amber line last in the head, above the columns — `Not taken: <detail>. Picks reset to what the band holds.` — quoting the fixture's reason verbatim: `the order weighs 15.0 against a carry of 14.0`, the server's `OverCarry` shape. Asserted around it: an EARLIER turn's row moves nothing; the next press clears the line; the same row re-sent (a full snapshot's ring) does not reset that press |
| `starting_loadout_refused_long` | a reason too long for two lines held to TWO with an ellipsis, the whole text on the tooltip and a trailing full stop not doubled — the claim asks the label's `get_line_count` (above two) against `get_visible_line_count` (exactly two), so a reason that merely happened to fit cannot pass it |
| `starting_loadout_refused_in_flight` | ⛔ **A refused while B is still in flight: only A is forgotten.** The line shows as `Not taken: <detail>.` — without the word "reset", since nothing was — B's pick STAYS on screen and `BAND_UNECHOED` holds only B; B's own echo then clears the line and keeps B. A card that reset every in-flight order fails at B's pick |
| — (PNG-less, after it) | **B's echo and A's refusal in ONE snapshot**, in `Main`'s order (band first): no line over B's accepted picks, and nothing left in flight |

**`starting_loadout_whole_numbers` closes the grant blocks** (`_the_card_prints_whole_numbers`, after
the refused pair, on the adopt band). The reported screen was `Food 77.7`, `0.2 / 124.9 left`:
the band is re-published with a 124.9 carry and a FIXED larder leaving exactly 0.2 free, and the card
must read `0 / 125 left` (free room floors, the total rounds) and `Food 115`. Then one more unit
of larder puts the band 0.8 OVER, and the meter must read `0 / 125 left` again, not in `WARN` —
never negative. The goods precondition is read off the controller's floats, so only the printing is
under test.

### The TAKE arc is APPENDED, never interleaved

The take blocks run after the orb states and before the shut, and that order is load-bearing:
every state above them renders with exactly ONE window open, and `_orb_states` asserts the loadout row
is the orb's only entry — a second window opened earlier would make those two frames evidence of
somebody else's row.

| frame | what only IT can say |
|---|---|
| `starting_loadout_take` | a split's splinter stands its OWN card up; the subtitle names the home band; the ONE meter reads the splinter's own carry, `0 / 18 carry left` (6 goods + 12 food fill it), and never the grant's `/ 78 left`; the resources column lists what the HOME BAND holds — `clay` included, which the profile never offered — so a card drawing the pick list fails on the row list alone; ⛔ **the card draws the split's DEFAULT TAKE rather than zero**, asserted row by row (a kit the take does not name still reads 0, or "draws the standing take" passes on a column that put one number on every row); and ⛔ **the food line**: `Food 12 of 14` (the 18 carry less the 6 the standing take weighs, under its 14 share) and ` · fewer tools leave room for more` on the same quiet-ink line, asserted never `WARN`; the bar ends in a food segment with nothing free. The GRANT's card draws a FIXED `Food 18` with no choice clause, so "states the choice" cannot pass on a card that states it on every window |
| — (PNG-less, on the same card) | ⛔ **one press orders the WHOLE standing take, plus the press.** The splinter is already holding its dowry, so the row the player does not touch is exactly the row a replacement must still name — an order carrying only the pressed material would hand the rest back to the parent, which is the line that reads as ordinary. Claimed on the composed ORDER, read off the HUD's own `set_starting_loadout_requested`, and taken in BOTH directions (`+` then `−`). Between them: ⛔ **the press moves the food line before the server answers** (the preview, `Food 11 of 14`); the fibre `+` stays ENABLED although it costs food, food being no term of the carry check; and once the fixture echoes the order with its food staged at 10, **the line reads the WIRE's `Food 10 of 14`**, not the preview's 11 |
| `starting_loadout_take_refused` | ⛔ **a refused order rolls the food back with the picks.** The `−` above is out and unanswered, so the line previews `12`; a `starting_loadout` refusal puts the fibre back on what the band holds AND the line back on the wire's `Food 10 of 14`, the refusal line drawn under the meter and food lines. A card that kept previewing reads 12 for an order that never happened |
| — (PNG-less, after it) | ⛔ **the back-to-back presses** (`loadout/take_back_to_back`, `_assert_card_holds_its_column`): a `−` that clears the refusal line, then a `+`/`−` pair on a kit row, each ONE `_settle` apart — so every render lands on the frame the previous two-frame fit finished. The scroll region must fit inside the card and the footer must end on it. These two claims fail without `_card.queue_sort()` in `_fit_expanded_height` (`starting-loadout.md` → "THE CARD IS RE-SORTED AFTER THE HEIGHT IS APPLIED"); presses with no settle between them share one frame and one sort and do not reproduce it |
| `starting_loadout_take_capped` | ⛔ **the cap is the EXPANDED item list.** `big_game` stops at the SLED (five) rather than at its own six spears — with carry still left, so it is the SUPPLY that stopped it — `trapping` is then capped at zero with four traps still at home, and giving two sleds back frees it again: the one claim a per-row cap passes every other assertion on. PNG-less after it, **the carry binds a take row too**: hide clamps at its supply of 4, and fibre stops at 8 with 9 still at home, the pack full — `can_add` is BOTH caps |
| `starting_loadout_bands` | two open windows, two orb rows, two tabs — and pressing the HOME band's tab renders its GRANT again, its own `/ 78 left` meter and not the take's `/ 18`. It is one of the two ways to a second band's card; the row's own `Open ▸` is the other, and has its own claim below |

**THE SUPPLY IS AIMED AT THE SHARED ITEM.** Sleds are the scarcest line on purpose, so the failure
worth catching — two kit rows capped independently — is the one the fixture produces; and the walk
takes it from BOTH sides, since a per-row cap gets the release wrong as well as the exhaustion.

**THE FIXTURE'S DEFAULT TAKE IS INSIDE ITS OWN SUPPLY, by construction** — the sim publishes
`holdings + this take's standing units`, so the two standing `big_game` kits are already counted in
the six spears and five sleds, and the walk still reaches the same sled-bound ceiling of five. A
fixture whose supply excluded its own standing take would be one no server can send.

**Sabotage-verified on the two-budget card #732 retired**: with the take's published rows ignored
(the card back to drawing zero), exactly **seven** claims failed — both meter readings, both
standing-row readings, both halves of the composed order (`({ })`, the forfeit order literally) and
the reopen — while the band-id claim and every cap claim correctly stayed green.

⛔ **A ROW META IS READ BACK AS TEXT, so `str()` and never `String()`.** The band tab's meta is a band
id, and `String(<int>)` is not a constructor GDScript offers — it RAISES, which ABORTS the chapter
rather than failing a claim. It cost a run: the tab claims came back `[]` with two `SCRIPT ERROR`s
above them. The panel stamps the id as text and the chapter's two finders use `str()`.

**THE TAKE'S ORB ROW IS ASSERTED ON ITS DETAIL, not its label.** Both arms carry the same two labels
whatever the wording is, and the claim is that a take leads with its OWN band and NEVER says
`unspent` — what a grant leaves unspent is gone on the advance and what a take leaves is not.

### The orb's three live defects (the same reported screen)

Two frames and twelve claims appended after the switcher block, before the shut.

| frame | what only IT can say |
|---|---|
| `starting_loadout_orb_bands` | **the reported popover, fixed** — two loadout rows LEADING with different bands (`Brackwater — everything is picked` / `Thornhollow — 3 kits, 4 resources`) where the report showed the same sentence twice, both still wearing `Open ▸` |
| `starting_loadout_over_budget` | ⛔ **an over-full band that is not moving is NOT warned.** A band holding 7 `big_game` (14 items) and 16 bone against a carry of 24 — 6 over — reads `0 / 24 left` in the calm ink, never negative; NO label on the card wears `WARN`; the `+` is shut and the `−` open on the over-full row; and the orb row is the READY arm, `Band outfitted` / `Windmere — everything is picked` at `ready`, with `carry over` asserted absent |
| `starting_loadout_adopted` | ⛔ **an allocation this card never sent is the SIM's, and the card takes it whole.** Staged on the chapter's own fourth band: it draws what the band holds, the player orders one more, then its carry shrinks (20 → 14) and EVERY row is restated — including the one the player ordered, to a value the presses never reach, so "the published rows won" cannot be satisfied by a card that merely kept what it had. The orb row is asserted not to be the supply over-arm (`Band takes more than home holds`), and a last claim presses again and reads the composed ORDER, which is what says the send agrees with the card |
| — (PNG-less, on the same band) | ⛔ **two presses in a row, and the FIRST one's echo must not pull the card back.** The two frames a server sends for a pair of quick presses are pushed in order, and the card must read the second press after each. The second frame is not decoration: without it the block passes on a card that ignores published allocations altogether. **Sabotage-verified** by making every published allocation adopt — exactly this claim fails, at `(4, want 5)`, and the rest of the run stays green |

- **The `Open ▸` claim is a PRESS, not a reading.** Both rows wear the affordance whatever it reaches,
  so the row's own button is pressed (`Q.turn_orb_popover_rows` hands the `button` back for exactly
  this) and the SUBJECT is read off the card. The block runs with the card left on the HOME band by
  the switcher block, asserted as a precondition — a press that ignored the row's subject would leave
  it there and pass every wording claim on the screen.
- **The over-carry state is staged the only way a client can reach it**: the SIM publishes an
  allocation over the band's carry. The card draws a published allocation as-is (a second clamp here
  would disagree with the sim's own), and the claims are the ABSENCE of a warning: the meter floored
  at `0 / 24`, calm ink on the meter AND on every label (`_warn_labels_on_card() == 0`), and the
  READY row. Each half alone passes on a card that merely changed its wording.
- **The row's detail is asserted by EQUALITY against a literal** (`Windmere — everything is
  picked`), with the retired `carry over` wording asserted absent.

**History:** before the maintainer's rule this frame staged the opposite claim — `-6 / 24 carry left`
in warn ink and a `Band over its carry` row — and before #732 the two-budget card's `-6 / 22 left`
beside a row calling the band done.

**A clean run is 450 frames / 2166 `PASS`, exit 0 — RE-MEASURED windowed on this tree** when the
outfitting draft was deleted. **This chapter's own delta is FRAME-NEUTRAL** — `starting_loadout_resent`
became `_reopened` and `_draft_kept` became `_adopted`, both renamed because their claims inverted —
**plus sixteen assertions**, which is `EXPECTED_CHECKPOINTS` 120 → 136. The whole-run figures recorded
before it (425 / 2008 here when the chapter landed, 446 / 2115 further down this file) do not
reconcile with those two numbers, and that gap is drift accumulated un-recorded, as it has been every
previous time. Measure; do not sum. **The `starting_loadout.png` top-left placement is a first-render
race that PREDATES the arc**, attributed by measuring the pre-arc client beside it in the same
environment (the swap-the-changed-files-to-the-merge-base method above).

**THE TWO ORB FRAMES ARE A PAIR TOO, and the same argument applies**: either alone passes on an orb
whose accent never moves, so both are taken on one registry with only the allocation between them.

⛔ **ALL THREE OTHER HALVES OF THE REGISTRY ARE CLEARED FOR THEM, AND HANDED BACK AFTER.** The orb's
accent is the highest-ranked entry's and `ready` ranks below everything, so any other row present
paints both frames and they become evidence of nothing. **Clearing the band half alone was not
enough** — measured: the orb came back `DANGER` on BOTH arms, off a pending narrative fork this
long-lived HUD was still holding from the `telling` chapter — so the knowledge half and
`_pending_forks` go too, and a precondition asserts the loadout row really is the orb's only entry.
The fork and knowledge halves are written directly rather than through their setters, because
`update_pending_forks` also AUTO-OPENS the fork panel, which would have put a card over these frames.

**The accent is read off `TurnOrb._accent_color`, not inferred from the severity const** — a row can
carry `ready` and paint nothing, which is exactly what a rank of 0 does. And the READY ink's
separation from every palette's own `SIGNAL`/`WARN`/`DANGER`/`HEALTHY` is asserted **as data over all
four themes at once**, with a second claim that the four are DISTINCT: without it, one hex pasted
into four palettes passes as long as it clears each theme's accents, and it does not — it lands on
loam's blue `SIGNAL`.

Sabotage-verified three ways, each failing a DISJOINT set: `ready` returned to rank 0 fails **one**
(the complete arm's accent, the orb coming back cream — the "silently inert" failure demonstrated);
the producer falling silent once the pack is full fails **five** (the whole complete arm, including
the rendered row and its `Open ▸`); and one hex pasted into all four palettes fails **two** (the
separation claim at loam and the distinctness claim, `1 distinct of 4`).

**THE FOOTER CONTROL'S FACE IS A PAIR, and neither half is worth anything alone.** It is read off the
rendered button (never off a producer) with carry left and again with the pack full, and the claim
is that the two are EQUAL and both `Done`: a face asserted only where something is unspent passes on
a control that renames itself once the pack fills, and only where it is full on one that renames
itself while it is not. ⛔ **The NEGATIVE beside it is the arc's own** — `Set out`
must appear nowhere on the card: it was that button's face while it was the only thing that sent, and
a player who read it and never pressed it lost the lot. (Before that it read `Set out — forfeit 17
kits and 2 units`, naming the cost of ending the turn on a button that does not end the turn.)

**THE COUNT IS READ OFF THE LABEL'S OWN META, never its face.** The face is `×3` or a dash, and
parsing either back into a number is re-implementing the renderer in order to check it.

**THE `+` IS PRESSED THROUGH THE REAL BUTTON, and the button is re-found on every press** — the panel
rebuilds on each stepper move, so a cached node here is a freed control. The carry-spending loop is
bounded by `STEPPER_PRESS_LIMIT`, a GUARD rather than the expected count: a `+` that stopped working
would otherwise spin the chapter until the watchdog killed the run.

**⛔ ONE ASSERTION RIDES THE DISMISSED FRAME AND IS THE ONLY THING THAT CAN SEE ITS DEFECT.** Every
frame carries the window's section while it is open, so a controller that re-renders on *is the
SURFACE up* rather than *is the CARD up* re-expands the picker the player just dismissed — on the very
next snapshot and every one after it, which makes the window undismissible while each individual frame
looks exactly right. The chapter pushes a second identical window after dismissing and requires the
card to stay away. Sabotage-verified by reverting `is_expanded()` to `is_open()` in
`StartingLoadoutController._settle_subject` (it was `set_window` when measured): exactly that claim fails and nothing else in the run does.

⛔ **THIS CHAPTER CANNOT REPRODUCE THE CARD'S DEAD-SPACE DEFECT, AND THAT IS A PROPERTY OF `_settle`.**
A reported growth of ~400px on picking one kit could not be staged here under any condition tried —
five kit rows or nine, a tall room or one shortened until the internal scroll turned on, `_settle` or
bare `process_frame`s, press / unpress / re-press. `_settle` does `process_frame → force_draw →
process_frame`, and **a draw flushes the deferred container sort** that a minimum-size read depends
on, so this walk hands the card the very layout pass whose absence is the bug. Verified rather than
assumed: with the fix reverted the run is still green. **Do not read this walk's silence as evidence
that a fit is correct** — the same blindness covers every other card measured through `_settle`. The
card's OTHER fit race — the column sorted against a render's one-frame inflated label minimums — IS
reproduced, by presses spaced one `_settle` apart: the `loadout/take_back_to_back` claims above.

What it carries instead is a BOUND, `_assert_no_dead_space`, in every card state — and its first
version was **vacuous in exactly the reported case**: it asked the card against
`PanelContainer.get_combined_minimum_size()` and skipped itself when the scroll was on, but a card
grown past the room's ceiling turns the scroll ON, so with 400px injected it printed nothing and the
run stayed green. It asks the SCROLL REGION now, one-sided (shorter than the body is the ceiling doing
its job; taller is the defect), which needs no skip. With 400px injected it fails at `343 px of slack`
on the picked and spent states.

**THE KIT FIXTURE IS THE SHIPPED NINE-KIT ROSTER** (plus `none`, so the picker has something to drop).
It was five while chasing this defect and stayed nine: the client's own roster is what the card is laid
out against, and a fixture two-thirds of its height cannot show a column that is about to overflow.

**THE KITS THE BAND HOLDS ARE ASSERTED COUNT BY COUNT, not as a total.** The window's spread arrives
already fitted to the band's carry sim-side, so the failure worth catching is a client that re-fits
it — and with the fixture's spread (48 of 60) comfortably inside the carry, a second clamp would
leave a total that still looks reasonable. A kit the band does NOT hold is asserted at zero beside
them, without which "draws what it holds" passes on a column that put the same number on every row.
Sabotage-verified by ignoring the field: five claims fail, at `got 0`.

**THE FIXTURE OFFERS THE `none` KIT AND THE GATED RECIPE ON PURPOSE.** The picker has to drop the
first (by its empty `uses`) and never draw the second (it is in the recipe book and off
`craftable_recipe_ids`), so a fixture that omitted either would assert nothing.

**Its holdings weigh 48 of 60, deliberately NOT the whole carry** — a fixture whose band already
held its whole carry could not tell a working meter from one stuck at zero. And `earthmoving`
costs WOOD, which that pile holds none of, so one row is unreachable and must be present-and-dimmed
rather than filtered away.

### The two sabotages the deleted draft is judged on

Each fails a DISJOINT set, and each names the defect in its own words:

| the forbidden implementation | fails, and only |
|---|---|
| the press no longer SENDS (the draft, restored) | **nine**, led by `…and each press sent ONE order, with no Set out pressed (0 for 3 presses)` — which is the recorded session's whole bug. The cascade behind it is the second half of the demonstration: with nothing sent, the fixtures republish the defaults and the card's own picks are adopted away under it, so `the last unit really is spent` and the orb's whole READY arm go too. The chapter then falls 16 checkpoints short, which the count guard catches |
| every published allocation adopted (the `BAND_UNECHOED` test removed) | **one** — `loadout/flicker — the first press's echo does not pull the card back (4, want 5)`, the card dragged back to the first press's value while the player is looking at the second's. The other 2165 claims stay green, which is the decomposition: nothing else in the walk can see that rule |

## `chapters/band_expedition.gd` — what the band carries (#732)

`EXPECTED_CHECKPOINTS` re-measured by the run. The `Carry:` row and its `_carry_states` pair are retired with the row (`band-readouts.md`). What remains:

- **The food ledger's left-behind term.** The raided band fixture states `food_left_behind`
  0.80 (`PopulationCohortState.foodLeftBehind`, food a long move dropped), so the ledger draws a
  `Left behind` row beside the spoilage row, and the net-food identity the chapter
  asserts is `net == income − consumption − food_spoiled − food_left_behind`. One
  claim: the row is itemized AND the net differs from the same band with the term zeroed by exactly
  `DetailFormat.band_food_left_behind`.

## `chapters/band_expedition.gd` — the leader face picker (`_assert_leader_face_selection`)

Nine pure-function claims run once before the leader-block frames, because the fallbacks keep drawing
art after a broken hash, a lost `+1` (`leader_00.png`) or an inverted ward test, so no frame catches them.
`LeaderPortrait.portrait_path("Orrin")` is `leader_06.png` and `"Tamsin"` is `leader_02.png` (FNV-1a 32-bit
mod 8, plus one; the two differ, so the hash varies); the city and nation formats give the same slot 6;
a blank or whitespace name gives `""`; `era_for_band` is `ERA_CITY` for a band with a `city_id` and
`ERA_EARLY` for one with none or with `NO_CITY`; and every slot 1..8 of all three sets exists
(`ResourceLoader.exists`), the failure message listing the missing files. `band_expedition` declares no
`EXPECTED_CHECKPOINTS`, so these nine are not in a tally.

## `chapters/band_expedition.gd` — the culture morale term (#699)

`EXPECTED_CHECKPOINTS` **139**, RE-MEASURED: four frames and nine claims, appended after
the preceding block (`_ancestors_states`) so no earlier frame moves.

- **NEAR** — the reference band (entity 910) with `morale_culture` +0.006, its Morale disclosure
  opened: the popover itemizes `▲ +0.6%  near the ancestors` — frame
  **`band_morale_ancestors_near`**.
- **FAR** — the low-morale band (entity 911) with `morale_culture` −0.009, `morale_cause` 4
  (`DetailFormat.MORALE_CAUSE_CULTURE`) and a belief anchor at (12, 7): the Morale headline reads
  `— far from the ancestors` with no coordinates, and the popover itemizes
  `▼ −0.9%  far from the ancestors (12, 7)` and never the word `culture`, which the positive-unrest
  row owns — frame **`band_morale_ancestors_far`**. The tile card's sacred-ground row is
  asserted in `chapters/land_readouts.gd`.
- **KIN** — the same two bands tied in through kin (entities 912 / 913): `belief_relay_hops` 1 reads
  `+0.6%  near the ancestors, through kin (1 hop)` — frame **`band_morale_ancestors_kin_near`** — and
  3 on the far band reads `−0.9%  far from the ancestors (12, 7), through kin` with no hop count —
  frame **`band_morale_ancestors_kin_far`**. One PNG-less claim on `_morale_breakdown_lines`: 2 hops
  reads `(2 hops)`, 254 reads `(254+ hops)`, and 255 (unreached) keeps the plain `near the ancestors`.

The row needles are LITERALS, matched within one popover line, so a row that drew the other sign's
label or glyph fails.

## `chapters/band_expedition.gd` — the cohesion morale term (#700)

`EXPECTED_CHECKPOINTS` **172**, RE-MEASURED: one frame and four claims, appended after
`_belief_culture_states` (`_cohesion_states`) so no earlier frame moves.

- **COHESION** — the low-morale band (entity 920) with `morale_cohesion` −0.012, `morale_cause` 5
  (`DetailFormat.MORALE_CAUSE_COHESION`), `cohesion_headcount` 182 and `cohesion_ceiling` 150: the
  headline reads `— too many to hold together`, and the popover itemizes
  `▼ −1.2%  too many to hold together (182 in the band, holds 150)` — frame
  **`band_morale_cohesion`**. The two-lines-max copy rule is asserted by DIFFERENCE: the same band with the
  term zeroed is re-opened and the popover's extra wrapped lines must differ by at most one.
- **ABSENT** — a band at zero cohesion term draws no `too many to hold together` row.

## `chapters/land_readouts.gd` — the tile card's Sacred site row (#870, #703)

`EXPECTED_CHECKPOINTS` **130**: appended after the road-kit roster claim and before the roster restore.
The food tile carries `belief_weight` 0.6 and three source stocks (12.2 / 2.9 / 1.8) and is staged as a
player band's sacred site — frame **`tile_sacred_ground`**, `Sacred site: ▰▰▰▱▱ hallowed` over the
12-pip `From` split bar, with claims on the sources sentence, the pip total and the held hover. The
holder's anchor moved one hex over — **`tile_sacred_ground_unheld`**: the row stays, its hover reads
`None of your bands honours it.` Then weight 0 — **`tile_sacred_ground_none`**: no Sacred site and no
`From` row. `tile_branches.gd`'s `_tile` gives a tile with belief `belief_weight` 0.4 (the row's gate).

`map_preview` carries **`map_sacred_ground`** (+ `_legend`): not offered on a world with no weights,
offered with them, a zero tile the neutral grid fill, a stronger weight a stronger violet.
`band_panel_preview` carries **`band_panel_holds_under`** / **`_over`** (the People head's `· holds N`,
quiet vs `HudStyle.WARN`, tooltip asserted) and a no-ceiling band with no clause.

## The ⚠'s one producer, and the biomass quantiser (this arc)

Two PNG-less blocks appended to `chapters/hunt.gd`, one 2x2 re-pointed in
`chapters/forage_accounts.gd`, and one claim retired from `chapters/herd_improve.gd`. The behaviour is
`labor-ui.md`'s; what belongs here is the shape of the drive and what the sabotages fire.

- **`_overdraw_is_the_wires_answer` swaps the acting band for a COPY carrying a standing row**, asserts
  the three surfaces (`source_yield_readout`, `BandOverlayRenderer.yield_label_overdraw`, the compose
  model) **and their AGREEMENT**, and hands the band back. The agreement is asserted separately from
  the three readings, because three claims that each happen to coincide is not the same statement as
  *these surfaces cannot disagree*. Its PRECONDITION is that the retired `actual > sustainable`
  comparison answers the OPPOSITE of the wire on both halves of the A/B — an `actual` below its
  `sustainable` where the wire says true (the first harvest the schema names), a kill turn's spike
  where it says false — so neither claim can pass on a client that is still deriving.
- **`_wolf_material_take_assertions` is the boar pair's claim on the inedible web**, with the same
  vacuity guard: the retired crew-throughput line must really move across the crew range the reach arm
  pins, or *"flat"* is a claim about a fixture rather than about the fix. The oracle is
  `HerdFx.hunt_take_oracle` handed BIOMASS terms — that function names no account, so it is the same
  cross-check the deer's food terms get rather than a second oracle.
- **`_edible_take_is_unchanged_assertions` exists because nothing else could see the failure.**
  Measured: pointing `SourceForecast.body_quantum` at the published `bodyMass` instead of the food pair
  moved **forty-odd frames and failed not one assertion**. Every claim on those sheets is a relation, a
  presence or a word, so a take quoting the wrong number renders a perfectly plausible readout. It
  asserts the rendered FOOD account against the RETIRED food-keyed expression on the reference herd,
  over a precondition that that fixture's two pairings genuinely disagree.
- **The fixtures that grew terms did so rather than being worked around.** The wolf states
  `body_mass` / `per_worker_biomass` / `engage_rate`; `_quantisation_boar_herd` and `_cadence_herd`
  state `per_worker_biomass`, because two of the three blocks that read them do NOT floorify and a
  fixture whose take depends on which caller reached it first can disagree with itself.
- **`herd_improve.gd`'s *"the overdraw gate answers the same, build or no build"* is RETIRED**, not
  restated: it was `X == X` over a helper that no longer exists.

**`herd_overdraw_agrees` is the one FRAME this arc adds**, appended LAST in the hunt chapter so no
earlier state moves: the herd drawer's standing summary (`💀 3 hunters · +0.63 /turn ⚠`) beside the
compose sheet's readout (`1.23 → 0.00 FOOD · ⚠ OVERDRAWS THE HERD`) — the reported pair, agreeing, on
one source, with the sheet's own take deliberately ABOVE the row's steady rate so the mark is visibly
not a comparison of the two. **It is EVIDENCE, not the claim**: the third surface is painted into
MapView's canvas and only the driven block can ask it.

**TWELVE frames moved and every one is accounted for.** Nine lost a ⚠ the sheet used to invent (all
nine are UNWORKED fixtures — see `labor-ui.md` → "THE CONSEQUENCE IS THAT THE SHEET REPORTS RATHER THAN
PREVIEWS"), and `herd_hunt_pelts_only` / `herd_hunt_pelts_raid` are the wolf gaining a body: `0.40 HIDE`
where it read `0.22`, an animal-counted floor flag, and a party cap the engagement crew now floors.
**`herd_hunt_both_products` and `herd_hunt_material_take` moved for a tenth reason worth knowing**:
each is identical to the pixel down to its commit button and its CARD is 13px / 3px taller — the
documented `refit` fit sensitivity, tripped by a neighbouring sheet changing height. Every fit
assertion stays green.

**Sabotage-verified three ways, each failing a DISJOINT set.** A floor-keyed derivation restored in
`_source_overdraws` fails **seven** (the forage 2x2, both build-crew claims, and the hunt block's
compose-sheet and agreement halves). The crew-throughput line restored beside the delivered figure
fails **thirteen** — every material claim on both quarries, each naming the crew-scaled number. And the
quantum pointed at the published `bodyMass` fails **one**, the edible magnitude claim, at
`0.1365 against 0.2093`.

**A clean run is 352 frames / 1302 `PASS`, exit 0 — RE-MEASURED**, as this file's own rule says. The
recorded figure before this arc was 346 / 1177, the run MEASURED 347 / 1200 before a line of it was
touched, and 348 / 1227 was recorded mid-arc — un-recorded drift accumulating every time, which is this
line's own instruction being earned again.

> #### ⛔ AND THE COUNT IS MACHINE-CHECKED NOW, BECAUSE `EXIT=0` WAS NOT ENOUGH
>
> **A GDScript `assert` that fails inside a chapter aborts that chapter and the harness still exited
> `0`.** It was caught only by comparing the `PASS` count against a run from earlier the same session:
> a stale-closure regression killed `compose_rungs` partway, **67 claims never ran** — the forage-drawer
> restate, the herd restate and the whole kit/equipment-tier block — and every other gate was green
> (build, clippy, `decode-guard`, 1799 Rust tests, and this harness's own exit status).
>
> **Godot cannot surface the abort**: nothing in the process can read its own stderr, and an aborted
> coroutine returns exactly as a finished one does. So the harness asserts **its own work** instead —
> each chapter declares `const EXPECTED_CHECKPOINTS`, and `ui_preview.gd` samples a counter around
> `chapter.run(self)` and fails the run if the chapter falls short.
>
> - **Checkpoints, not assertions** — `_assert_hud` *and* `_save` both count, because `docks_legend`
>   makes **zero** assertions and renders frames only; an assertion-only floor would be `0` there and
>   leave the one chapter an abort truncates entirely unguarded.
> - **EVERY assertion sink counts, and one of them did not.** `_assert_turn_orb` is a second sink
>   beside `_assert_hud` — the turn-orb chapter's own — and it printed its PASS without touching the
>   counter, so fifteen claims escaped the tally `_assert_hud`'s docstring says no claim can escape.
>   An abort could have dropped the whole turn-orb guard set and still cleared that chapter's floor.
>   A new sink must increment `_checkpoint_count`, or it is a hole in exactly the guard it looks like
>   it is part of.
> - **A floor, not an equality** — adding claims must never fail the run; losing them is the failure.
> - **A chapter that declares nothing FAILS**, which is what makes it un-bypassable: were a missing
>   const merely unguarded, deleting it would be the silent bypass and every new chapter would start
>   unguarded.
> - **The number lives on the chapter**, never in a roster in `ui_preview.gd` — a table of 22 counts in
>   the harness is exactly the shared-edit surface the chapter split exists to remove. Read through
>   `get_script_constant_map()`; a `var` is deliberately not accepted, since the run could move it.
>
> Falsified twice, disjointly: the real regression restored, and a planted `assert(false)` at the top of
> `crafting_bench.run()`. Both `EXIT=1`, each naming the chapter and the count it reached.
>
> **So `$?` now covers a chapter dying mid-run.** It still does not cover a claim that is *present and
> wrong* — that is what the sabotage discipline is for.

## The knowledge arc's two chapters — the screen (slice B) and its orb rows (slice C)

`chapters/turn_orb.gd` grew the slice-C block; the screen's own chapter is below. Two things about
the turn-orb one are the arc's, not the orb's, and both are about SHARED WALK STATE:

- **It clears the faction's tracks for its band states and puts back what it inherited.** The
  knowledge producer is faction-wide and rides the band rows' own registry, and earlier chapters push
  tracks without always advancing the turn — so the screen's diff has not rolled since whichever of
  them last did, and the first turn tick here rolls everything they taught in between onto one orb.
  The ALL-CLEAR states stop being clear and the under-kept block's negative-control COUNT gains a row.
  Restoring is the other half: `compose_rungs` runs three chapters later and gates its hunt-compose
  frames on that knowledge, so leaving the tracks cleared moved four of its frames into judging a crew
  stepper under knowledge nobody meant to change.
- **It empties the band half at the CACHE (`set_band_attention([])`), never by ingesting a calm
  band.** `update_band_alerts` is not inert — `ingest_snapshot_bands` overwrites the walk's
  `player_band` / `player_bands` / `prev_band_sizes`, which later chapters render against. That was
  the first cut, and it moved the same four frames a second way.
- **It hands back the TURN as well**, which `docks_legend`'s `reserved_dock` draws on the orb face.
  The tracks go back at two different turns, because the knowledge diff only rolls when the turn
  moves and a single push would announce whatever the inherited tracks hold that the block's own
  staging did not.

**All three were found by PIXEL-DIFFING every frame against a run at `main`, not by the exit
status** — the run was green through all of it. The tell was a frame moving outside the orb's own
corner.

> #### ⛔ A GITIGNORED BUILD ARTIFACT MOVES EVERY FRAME, AND IT IS NOT YOUR CHANGE
>
> `clients/godot_thin_client/build_stamp.txt` is written by the build and read by `ClientBuild` into
> the bottom-centre `build cli … · srv ?` overlay, which **every frame draws**. It is absent on a
> fresh worktree (the overlay reads `dev-unknown`) and appears the moment something stamps it — so a
> baseline captured before that and a run captured after differ on **400+ frames**, in a 10px strip
> nobody looks at. Move it aside before capturing either side, or the diff drowns the real movers.

### `chapters/knowledge_panel.gd` — the knowledge screen (slice B)

**Appended LAST in `CHAPTERS`**, so no existing frame moves. Thirteen frames and 181 assertions (its
`EXPECTED_CHECKPOINTS` floor is the measured **145** — frames count too, so the three launcher-face
frames the cairn arc appended moved it 75 → 85, the loaded-world block moved it to 96, the ROW
layout (`docs/plan_knowledge_rows.md` slice A) moved it to 133 on two added frames, and the row
layout's review pass added the gutter-cap and narrow-room blocks and two height claims to the stress
block, taking it to 145 with NO new frame, **slice C's SUBJECT AREAS took it to 181 on four
added frames**, and that slice's review pass took it to **194** with NO new frame — the hand-fold
hand-over claims, the completed roster's Making/Forestry claims, and the folded-area-closes-the-
reading block;
the floor is RE-MEASURED, never the old number plus the claims anyone remembers adding, and the
surplus over that arithmetic is the drift that says why. **Two branches each raising this number is
a merge conflict whose answer is neither side** — take the measurement of the merged file), and **most
of it is PNG-less on purpose**: every claim this screen makes renders as a plausible picture whatever
it says — a pill reading `2`, a greyed row, the clause *"nothing is using it"*, a `3` on the launcher's
pip — so the derivation is asked of `KnowledgeRoster` directly, with models staged in the chapter, and
the frames are for the LAYOUT alone. The behaviour is `knowledge-panel.md`'s; what belongs here is the
shape of the drive.

| what only IT can say | how |
|---|---|
| a faction that knows NOTHING renders every ladder track, all `not begun` | asked of an EMPTY tracks dict, which is what the wire really sends on turn one |
| a domain with no nodes draws NO row | the craft fan is the only one that can be empty, the two ladder rows' nodes being DECLARED |
| the tracks that unlock nothing are exactly `UNLOCKLESS_TRACKS` | the derived set against the declared one — the ONLY thing that tells a deliberate omission from a forgotten `RUNG_KNOWLEDGE_TRACKS` entry, which reads identically |
| at-or-ABOVE, not the done FLAGS | a patch carrying `is_field` and NO `is_cultivated` must read Cultivation as in use — the reading a per-verb-flag test gets backwards |
| the two webs' pools do not cross | a plant patch must not satisfy an animal knowledge |
| a craft is in use four ways and NOT by a recipe existing | the negative runs FIRST with the whole recipe book present and nothing held, since "a recipe of this craft exists" is true of every craft on every turn |
| the cross-craft negative | holding an awl must not make Tanning in use — without it every craft goes in use the moment the band holds anything |
| a rival's patch, and a herd nobody works | asked of the CONTROLLER, where the two resolutions live, and staged the way the shipped scans read them (a different faction on the patch; the herd off the band's assignment list) |
| the five filter counts, by EQUALITY | over a model whose five filters all answer DIFFERENTLY — a fixture where two coincide cannot tell those two apart |
| a KNOWN track is never `close` | behind the precondition that there ARE known tracks for one to have leaked from |
| the FIRST observation reports nothing new, the next TURN does, a second snapshot in the same turn keeps it | three claims, and the middle one is what stops the first passing on a diff that never fires |
| "new this turn" implies KNOWN | an empty tracks row pushed with the diff still holding the key — the shape that rendered `New this turn 1` over a faction that knew nothing — with the diff's SURVIVAL asserted beside it, or the claim passes because the set was cleared |
| the pip's count, and that it survives a dock change | on a REAL `BandCityPanel`; the retention is invisible in any frame |
| a knowledge-only delta moves the pip | pushed with NOTHING else, which is what makes it a claim about the SECTION rather than about the frame |
| the pip clears when a tended patch appears | the honest trigger — opening the screen deliberately does not clear it |
| **a LOADED world does not announce what it arrived knowing** | the roster and the progress row pushed on ONE turn in `Main`'s order, then a tick — the shape a save/load actually produces, and the reason it is the ladder twin of the late-catalogue block. Four legs: the roster really carries the three as KNOWN (**first**, or the rest is vacuous), no `learned_this_turn`, no `new_this_turn`, no row out of `AttentionController.knowledge_attention` — the orb asked in its OWN terms, since the orb is the surface that shouted — and a track completing AFTER the load that must still be announced, without which a fix that merely went quiet passes |

**THE FIXTURES DERIVE THEIR STANDING RUNG** (`fixtures_rung.gd`), this tree's rule.
⛔ **AND A HERD FIXTURE IS KEYED `id`, NOT `herd_id`** — `HudBandLaborState.find_world_herd` matches on
`id`, so the other spelling is invisible to the assignment walk and every animal claim reads "nothing
is using it" for a reason that has nothing to do with the code under test. It cost a run.

⛔ **THE SECTIONS ARE PUSHED IN `Main`'s OWN ORDER** — knowledge, catalogues, patches, then
populations. This chapter's first cut pushed `update_band_alerts` first, so the pip was computed
against the previous block's tracks and read `2` where the controller read `1`: a fixture in any other
order is staging a snapshot no server sends. **That mismatch is also what found the live defect** —
the pip was pushed from `update_band_alerts` alone.

**The row and the filter pill are DRIVEN with real pointer input**, never `pressed.emit()`: a node row
is a `PanelContainer` with a `gui_input` handler and has no signal of its own to fake, and the harness
contract's reason applies either way — an emitted signal passes on a control that is covered,
zero-size or filtered out of the hit test, which is exactly the shape that row shipped in first (a
`Button` whose face was never laid out).

**Its FAILURE MESSAGES name what was FOUND, and the first cut named what was WANTED** — it printed
`not wanted`, so a failure read `in use (got true)` and said nothing about the verdict. An ABSENT node
is reported distinguishably too: a roster that dropped a track answers `false` to every question asked
of it, and "the node is missing" is not the same failure as "the node says in use".

**Frames:** `knowledge_panel` · `knowledge_panel_untouched` (**the frame this arc is about**) ·
`knowledge_panel_detail` · `knowledge_panel_filtered` · **`knowledge_panel_stress`** (24 synthetic
ladder branches, built in the chapter from `KnowledgeFx.ladder_roster()`'s row shape, with the card
still at its fixed width — `knowledge-panel.md` → "DOMAINS ARE ROWS") ·
**`knowledge_panel_empty_filter`** (the zero-match note, ON the filter row beside the pill that
earned it — the PLACEMENT is the claim a picture answers, every height claim beside it being about
the card not moving) · `knowledge_launcher_mark` / `_rail` / `_bar` (the launcher's bundled cairn at
each of the three action mounts, captured inside the pip block because that block is the only one
standing a REAL `BandCityPanel` up) · **the four SUBJECT-AREA states** appended last —
`knowledge_panel_areas` (everything open, the default), `knowledge_panel_area_filtered` (a filter
folding the area it does not match, which still says what is inside it),
`knowledge_panel_area_hand_fold` (a hand-made fold still shut on the way back to `All` beside the
filter-folded area that has reopened) and `knowledge_panel_area_fallbacks` (both degenerate branches
drawing, under `Husbandry` and `Other`).

**THE GROUPING AND THE FOLD RULE ARE ASKED OF `KnowledgeRoster`, NOT OF THE PICTURE** — a folded
heading and an open one are both perfectly ordinary frames, and only the SET says which is which.
`fixtures_knowledge.gd` gained `ladder_areas()` (the config's whole `areas` list, the three areas
nothing teaches under INCLUDED, so *"an area with no domains is never drawn"* is falsifiable) and
`ladder_roster_with_fallbacks()`, one row per fallback.

⛔ **THREE EXISTING CLAIMS WERE RE-AIMED BECAUSE A FILTER NOW FOLDS**, and each was asserting
something the arc deliberately changed. `_assert_filter_dims_rather_than_hides` read `8 of 10` —
its scope is the OPEN areas now, with the folded area's heading asserted present beside it so the
narrowing cannot become a hole. `_assert_the_empty_filter_note_does_not_move_the_card` read
`(820, 518) → (820, 390)` — a zero-match filter folds every area, so the CARD legitimately shortens
and the claim moved to `panel._header_height()`, which is the term the note could actually break.
And the STRESS block opens through `open_on_filter(FILTER_ALL)`: it inherited the previous state's
filter, which matches none of the synthetic tracks, so it was measuring a card holding two folded
headings and no rows — `vertical mode 0`, a claim about nothing.

**THE ROW LAYOUT'S OWN CLAIMS ARE RELATIONS BETWEEN TWO RENDERS, never magnitudes.** *The card does
not resize* is `panel.size` before and after a press, on BOTH axes and on the toggle back — and then
over EVERY node the roster carries, because `DETAIL_BLOCK_MIN_HEIGHT` is a MINIMUM and a reading
whose columns wrap past it makes the card breathe for that node alone. *The reading sits under its
own row* is an INDEX inside `_rows`, exactly one past the row carrying the selected node; "it is in
the panel" passes with the block appended at the bottom of a twelve-row list, which is the
arrangement this layout replaces. *Only one is ever open* is a COUNT of `DETAIL_META` nodes.

⛔ **AND THE SAME CLAIM IS MADE ACROSS A FILTER PRESS, because the note had its own way of moving the
card.** `_assert_the_empty_filter_note_does_not_move_the_card` parks on `learning` (3 matches),
presses through to `new` (0 — asserted as a precondition, with `learning`'s own count beside it, or
the whole block measures a filter that matches something) and requires `panel.size` unchanged. It
FAILED when written, at **477 → 499**: the note was a child of `_header`, `_header_height()` feeds
`fit_to_content`, and a caption mounted on a press grows the card by its own height. The note rides
the filter ROW now, which costs nothing — see `knowledge-panel.md`. The walk presses BACK and
asserts the note is GONE, without which the size claim is measured around a permanent fixture, and a
**minimum-WIDTH** claim rides beside them, that being the term the new placement could break.

**THE STRESS BLOCK ASSERTS BOTH AXES, and the height half is the one the arc's premise rests on.**
Its two width claims say the card did not grow sideways at 24 branches; they pass unchanged with the
vertical containment regressed, since a card that renders past the room's bottom edge is still 820
wide. So `panel.size.y` is asserted against the ROOM and `_scroll.vertical_scroll_mode` against
`SCROLL_MODE_AUTO` — that flip, off its `_ready` value of `DISABLED`, is the whole of *"a new branch
costs one row of height, on an axis that already scrolls"*.

⛔ **THE DOMAIN-NAME GUTTER IS A CAP, AND ITS BLOCK NEEDS AN OVER-LONG LABEL THE STRESS ROSTER CANNOT
PRODUCE.** `STRESS_BRANCH_FORMAT` yields `BRANCH 07`, which fits the 88px gutter, so the stress block
is blind to a name that does not — and an unlisted branch reaching `domain_label`'s capitalized
fallback is the SHIPPABLE way to get one. `_assert_a_long_domain_name_cannot_move_the_chips` stages
`water_management_and_irrigation` beside two ordinary branches and asserts every row's first chip
shares one `global_position.x`, with the label's natural width (192 against 88) asserted first or the
whole block is three short labels. The tooltip legs are the other half of the rule: a trimmed name
keeps the full label on its hover, through `HudWidgets.set_label_tooltip` so the hover is reachable
at all, and a name that FITS carries none.

⛔ **AND THE NARROW ROOM IS STAGED BY SWAPPING `room_bounds`, NOT BY SETTING A WIDTH.** A probe
`Control` stands in for the HUD's `FloatingRoom` so the real `_room()` → `refit` path runs;
`NARROW_ROOM_WIDTH` is `PANEL_MIN_WIDTH` plus the card's own margins, so the card clamps to exactly
its floor. **Then the probe is SQUEEZED to within one scrollbar of the height the card just said it
wanted** — that band is the only place the horizontal bar's reserve decides anything, since a taller
room lets the card grow and a much shorter one turns the vertical scroll on regardless. The claim is
that `card().size.y` stays inside the room AND the vertical scroll is live.

> **Three forms of that claim passed under sabotage before this one failed.** Asserting `_body`'s
> rect says nothing (a `ScrollContainer` sizes a `SIZE_FILL` child to the viewport, so it ends at the
> visible bottom either way); asserting the last row's rect says nothing (the `VBoxContainer` squeezes
> its children into whatever it was given); and comparing the content's minimum against the visible
> area says nothing in an unsqueezed room, because **Godot already charges the bar inside the card's
> own minimum** — a `ScrollContainer` with its vertical axis DISABLED reports its child's height PLUS
> the horizontal bar, and a Control is never drawn below its minimum. That is also what the defect
> really looks like: not a clipped last row, but a card that SPILLS past the room it was fitted to
> with the vertical scroll switched off. Measured on the sabotaged build at **463 in a 459 room**.

**A clean run is 461 frames / 2308 `PASS`, exit 0 — RE-MEASURED on the tree that merged #731's Trade
tab with main**: main's 457 / 2265 plus `supply_network.gd`'s two issue-#731 states
(`supply_food_party_rows`, `supply_food_headline_sums`) and the `trade.gd` crossing fixture, with main's
own additions landing in the same run. Measure; do not sum. The
figure recorded when this chapter landed was 353 / 1405; the loaded-world block added eleven claims
and no frame, the ROW layout added `knowledge_panel_stress`, `knowledge_panel_empty_filter` and their
claims, its review pass added twelve claims and no frame (453 / 2208 → 453 / 2220), slice C's
subject areas added four frames and thirty-two net claims, and slice C's own review pass added
thirteen claims and no frame (457 / 2252 → 457 / 2265). Everything else between them is drift
accumulated un-recorded, exactly as it had been the times before. Measure; do not sum.

⛔ **COMPLETING THE KNOWLEDGE FIXTURE TO ALL FIVE LADDER BRANCHES MOVED NO NUMBER ANYWHERE ELSE, and
that is the finding rather than the absence of one.** `fixtures_knowledge.gd` grew from seven
knowledges to the shipped ten — so the header's `All N` went 10 → 13, the untouched-faction claim
7 → 10, the tally partition 10 → 13 and the folded heading's own count 2 of 5 → 2 of 7 — and **every
one of those claims recomputes its expectation from the roster, so not a single one had to be
edited**. `band_panel_preview` is untouched at exit 0 (`tracks_all_at` walks the roster, so its
fixtures simply grew three tracks nothing on that surface reads). The claims that DID have to move
were the two written against the fixture's shape rather than against its content: `Making ==
[craft]`, which is false of the shipped config, and the domain-row count under each heading.

**NINE SABOTAGES, each failing a DISJOINT subset and each naming what it caught:**

| the forbidden implementation | fails, and only |
|---|---|
| the `progress <= 0.0` skip restored | the two greyed-track claims, plus the `all` pill (8 → 7) |
| the per-verb done FLAG instead of the rung comparison | the two at-or-ABOVE claims (`a FIELD stands above Tended`, `a pen stands above pastoral`) |
| a recipe of this craft merely EXISTING counts as in use | the three craft negatives |
| `close` as a bare progress threshold | the `close` pill (2 → 5) and `a KNOWN track is never close (3 leaked)` |
| `new this turn` no longer implying KNOWN | the coherence claim alone |
| the pip pushed from `update_band_alerts` alone | the knowledge-only-delta claim alone — **the live defect, in its own words** |
| the pip count living only on the button | the mount-rebuild claim and the inside-the-button claim |
| patch ownership ignored | the RIVAL's-patch claim alone |
| every herd on the wire counted as the faction's | the unworked-pen claim alone |
| the same-turn baseline fold narrowed back to `first_seen` | **5 of the loaded-world legs** — two tracks not-learned, their two roster nodes, and the orb's row count (`2 rows`) — with the three non-vacuous legs still PASSING, which is what shows the block was really staging known tracks. **The live defect, in its own words.** Only two of the three tracks fail, because this long-lived HUD had already folded `cultivation` in an earlier block; the sabotage is still decisive |

### TWO FRAMES MOVED FOR A REASON THAT WAS NOT THIS ARC, and proving that took a revert run

`band_morale_expanded` / `band_growth_expanded` came back different from a baseline captured earlier
the same session — the disclosure popover OPEN where the baseline showed it closed, which is what those
frames' own names and comments say they stage. **Neither carries an assertion**, so nothing in the run
said so either way.

It is not this arc: with the whole client reverted to the pre-change commit **in the same environment**
the two frames still differed from the baseline and matched the changed tree, byte for byte. What sits
between the two is a **`godot --import` pass**, run to register the new `class_name`s — the documented
"a harness renders the IMPORT CACHE, not the art on disk" hazard, reaching a popover rather than a
sprite. The new rendering is the correct one.

**The method is the part worth keeping**: swap the changed files to the earlier ref with `git show`,
re-run, compare, swap back, and confirm `git status` is clean. An unexplained frame move is not
evidence of anything until it has been attributed, and "my change is the only thing that moved" is an
assumption a single run can falsify.

> **`compose_band_switch_forage` FLAKED ONCE DURING THIS PASS AND PASSED CLEAN ON RE-RUN** — five
> failures cascading from one press that landed on the dismiss catcher, the documented synthetic-pointer
> race (`labor-ui.md` → "THE SHEET DISMISSES ON PRESS **AND** RELEASE"). A run that fails only that
> state's block is that race, not a regression; re-run before believing it.


## `event_dock_crew_cut` also pins the two rungs' MARKS, sampled off the render

The frame already staged all four `status=` rows plus a plain receipt in one fixture, which is what
made the glyph claim possible without a new frame: **a trimmed line and a lapsed line are in one
render**, and the whole defect was that they drew identically. A frame with only one of them is green
with the fix and green with the defect restored.

`_preview_dock_row_glyph` / `_preview_dock_row_glyph_color` find the row by the text of its LABEL
column and answer its **glyph column's** text and ink — `_make_event_row` builds each row as an
`HBoxContainer` whose first child is the glyph `Label`, so this reads what the player is looking at.
The expectation is the vocab's named const; composing both sides through `HudEventVocab` would assert
only that the table agrees with itself.

**The set is five row-level claims plus two that a new status can actually break:**

- the cut wears `STATUS_REDUCED_GLYPH`, the destroyed row wears `STATUS_SHED_GLYPH`, **the two are not
  equal**, the narrowed take wears the cut's mark, and both keep `HudStyle.WARN`;
- the **iff over the whole `DETAIL_STATUS_STYLE` table** — every token's glyph tracks its rung, in
  both directions — because every claim above names a token the chapter already stages and a token
  added later would pass all of them;
- **and that the two consts differ**, which is the precondition without which the iff is vacuous.

### Falsifications

`ui_preview` before the change **1344 PASS / 0 FAIL**, after **1350 / 0**, exit 0 both.

| Restored defect | Failures |
|---|---|
| `STATUS_REDUCED_GLYPH := "⚠"` (both marks the same const value) | **2** — `READ APART … ("⚠" vs "⚠")` and `the two marks BEING DIFFERENT` |
| the `status=trimmed` ROW re-pointed at `STATUS_SHED_GLYPH` (the shipped defect, literally) | **4** — the cut's mark, `READ APART`, the narrowed take's mark, and the table iff naming the row: `["status=trimmed(⚠ wants ▾)"]` |

**The first row is the honest finding.** With the two consts equal, the row-level equality claims and
the table iff **all pass vacuously** — the const moved under them — and only the two inequality claims
fail. That is exactly why the `BEING DIFFERENT` claim is in the set: it is not a restatement of the
iff, it is the thing that keeps the iff from being satisfiable by a table that marks everything alike.


### …and the SIXTH row: `status=stalled`, which is what that iff was for

The crafting bench's third shed token was added to the same fixture rather than to a frame of its own,
so all three rungs are in ONE render: five `▾` rows (both bench lines, the pruned take, the two
trimmed crews) and one `⚠` on the lapsed row, which is also the only amber-labelled one.

**The iff caught it the moment it was wrong, both ways** — under a `RUNG_ALERT` rung it named
`["status=stalled(▾ wants ⚠)"]`, and under a `STATUS_SHED_GLYPH` mark `["status=stalled(⚠ wants ▾)"]`.
That is the invariant behaving exactly as it was written for: a token added later passes every claim
that names the tokens the chapter already stages, and only a rule over the whole table sees it.

**Two staged bench rows, not one.** `announce_shed_bench` reuses `status=trimmed` with `kind=bench`
where hands remain, so `SHED_BENCH_TRIMMED_*` is the negative that stops the new token quietly
becoming *every* bench line. Confirmed rather than assumed: it reads Notable with the same `▾`.

**The rung claim is really about `RUNG_BY_KIND`.** `craft` is absent from it, so the line takes
`DEFAULT_RUNG` (`RUNG_ROUTINE`) — under the dock's own floor — and `…reaches the DEFAULT floor, which
`craft` alone would not have` is the claim that a missing `DETAIL_STATUS_STYLE` row would break.

> ⛔ **THE FRAME HAD TO OPEN THE LOG, AND THE BAR'S CAP IS WHY.** `RECENT_COUNT_MAX` is **4** and the
> fixture now stages **six** status rows, so collapsed the two oldest are pushed off the bar — which
> silently turned `trimmed` and the linked hunt row into rows nobody could sample, and showed up as
> `a CUT crew is drawn with the reduction mark "▾" (got "")` plus two link claims. Expanded,
> `_render_bar` draws a single title line and `_log_body` draws every visible event, so there is no
> double-count and every floor claim is unaffected — they read `_visible_events()`, not the drawn bar.
> **A fixture that grows past the bar's cap must open the log or it stops being one frame.**

### Falsifications

`ui_preview` before **1351 PASS / 0 FAIL**, after **1356 / 0**, exit 0 both. `band_panel_preview` is
untouched at **805 / 0**.

## The bench's RANK — one frame, twenty claims, three disjoint sabotages

`docs/plan_standing_upkeep.md` §4.9 item 9b's crafting half. The behaviour is `crafting-panel.md`'s;
what belongs here is the shape of the drive and the ONE measurement that moved the design.

**`crafting_bench_priority` is appended LAST in `chapters/crafting_bench.gd`**, after the map-gesture
block and before the chapter hands the HUD back, so no earlier frame moves. It is the whole new
state in one picture: an IDLE bench (no job, hence no ✕), a HIGH mark leading its line two, the
picker OPEN beneath it and its `High` rung lit against two unlit ones.

**A MARKED BENCH AND AN UNMARKED ONE CANNOT SHARE A PNG** — the card renders one band's bench — so
the unmarked half is a claim rather than a picture, made on the reference band in the same block and
**PAIRED** with the marked one. Neither is worth anything alone: *prints a prefix* passes on a panel
that always prints one, *prints nothing* on a panel that lost the mark entirely.

**⛔ THE LINK COSTS THE WELL NO ROW, AND ONE ASSERTION IS WHY.** Built as a fourth line under the
teach line, it added ~24px to every bench well — and `crafting_panel_band_dock_collapsed`'s ledger
clears its 1072px room by **18px**, so the state whose `expect_overflow` is `false` began scrolling
and the run failed there. The link rides the trailing edge of LINE TWO instead (the sub label expands
into the slack), which is a placement measurement made by an existing assertion rather than by
inspection.

**Every press is REAL POINTER INPUT** through `InputProbe` — the link's and each rung's —
`pressed.emit()` being unable to see a covered, disabled, zero-size or IGNORE-filtered control. The
command is asserted on the LINE through `MAIN_SCRIPT.format_bench_priority`, the work board's own
idiom, for **all three** levels: a commit hard-wired to `normal` satisfies any single-level claim.
Beside each, what did NOT go out — a mis-wired rung emitting `bench_remove` satisfies
a bare *something was emitted*.

**The LIT test is the SAME one `band_panel_preview._assert_work_priority_picker_lit` makes** — the
primary variant's own background — so the one control cannot be judged by two notions of "selected"
on the two surfaces that mount it.

### Falsifications

`ui_preview` before **1356 PASS / 0 FAIL / 349 frames**, after **1376 / 0 / 350**, exit 0 both.
`band_panel_preview` untouched at **805 / 0**, exit 0.

| Restored defect | Failures |
|---|---|
| the commit emits `WORK_PRIORITY_NORMAL` whatever rung was pressed | **2** — the `high` and `low` line claims, each naming `got "bench_priority 0 4971 normal"`. The `normal` claim correctly stays green |
| the link and the picker gated on `recipe_id != ""` (hidden on an idle bench) | **3** — `the bench well carries a \`Priority\` link to press`, `the picker renders on an IDLE bench`, `…opened on HIGH rather than on the default ()`. Both MARK claims stay green |
| the line-two prefix never rendered | **3** — the HIGH mark, its ink, and the LOW mark's face-and-ink pair. `a NORMAL bench prints no rank prefix` correctly stays green |

**None passed vacuously**, and each sabotage's green half is the pairing doing its job: the mark and
the control are independent, so a defect in one must leave the other's claims standing.

| Restored defect | Failures |
|---|---|
| `status=stalled` at `RUNG_ALERT` | **3** — `is Notable … (got alert)`; `NOT the Alert a lapsed row earns`; the iff naming `["status=stalled(▾ wants ⚠)"]` |
| `status=stalled` wearing `STATUS_SHED_GLYPH` | **2** — `wears the reduction mark beside the cut … (got "⚠")`; the iff naming `["status=stalled(⚠ wants ▾)"]` |
| its `DETAIL_STATUS_WORK_LINK` row removed | **2** — `exactly the 4 rows that NAME a band offer the jump (got 3 links)`; `asked [3, 5, 7], want [3, 5, 5, 7]` |

None passed vacuously: each restoration was named by at least one assertion that reads the RENDER and
one that reads the table.

## One ledger row per thing made, its recipes behind a link (`chapters/crafting_bench.gd`)

Two frames and the recipe block's claims, appended LAST in the chapter (`_recipe_states`) so no
earlier frame moves in count. The behaviour is `crafting-panel.md`'s — "ONE SHORT ROW PER THING
MADE"; what belongs here is the shape of the drive.

| frame | what only IT can say |
|---|---|
| `crafting_panel` (existing) | the ledger at rest: `Gear` · `Bench tools` · `Materials`, and `2 recipes` under Baskets and Spears only |
| `crafting_recipes_popup` | the popup under Spears' link, `Bone` / `Flint` with an Owned column of `×6` / `—` |
| `crafting_make_picker` | the picker under the Spears row: the short bone recipe's radio disabled with its reason, the flint one lit |

**The fixtures are the new wire shape**: one offer per recipe, one `suggested` per row, and two items
chosen as the two popup cases — Spears (bone makes `plain`, knapping makes `flint`, so each offer states
its own `owned_at_tier`) and Baskets (reed and withy make ONE tier, so both publish `-1`). The store
gained wood and stone, because the flint offer is published AVAILABLE and a band holding no stone
could not make it. The two-tier fixture moved off the invented `bronze` onto the shipped `flint`, and
both spear recipes can be made there, which is what makes Start's claim about the CHOICE: it presses
the non-suggested radio, so "sends the chosen one" and "sends the suggested one" answer differently.

**Every claim is a pair and every press is real pointer input** (`_press_control`, which now FAILS a
claim on a null control instead of raising — a raise aborts the chapter and surfaces only as the
checkpoint guard's short count). `Esc` is a real `InputEventKey` pushed through the viewport, and the
outside click lands on the card's own chrome. **The block opens by CLOSING the card**: the rank picker
the state above it leaves open is VIEW state the card carries until dismissal, and it sat over both
new frames on the first run.

⛔ **ONE STATE IS A SHAPE THE SHIPPED SIM DOES NOT SEND.** *Make is live when only the non-suggested
recipe can be made* stages a suggested recipe that cannot be made beside one that can; the sim's own
pick prefers an available recipe, so that never arrives. It is staged because the client's rule is
"any offer available" and nothing else can tell that from "the suggested one available" — paired with
the clubs row, whose only recipe is short and whose Make must stay disabled.

**Sabotage-verified in two runs.** Three disjoint mutations together — the popup's Owned column shown
unconditionally, Start sending the suggested recipe, Make gated on the suggested offer alone — fail
**exactly three** claims, one each, naming `["spears_flint"]` for the Start one. Then Make on a
two-recipe row sending its suggested recipe directly, plus the link drawn on every row: **fifteen** —
the whole picker chain (with three *the control to press was rendered* guards where the picker's
controls were never built) and the single-recipe link claim with the two role-line claims it took
down, while *Make on a single-recipe row sends that recipe* and *…opens no picker* correctly stay green.

### …and no tier word reaches an Owned cell

**No tier word reaches an Owned cell at all** (`crafting-panel.md` → "NO TIER WORD REACHES THE OWNED
CELL AT ALL"). The fixtures publish a `tier_id` on every batch they own, exactly as the sim does, which
is what gives the negative something to catch: *no Owned cell carries any tier word*, behind a
precondition that the band really publishes tier ids, asked of the two-tier band and of the reference
band. Beside it, *an Owned cell carries nothing beside its grades* is asked of the Spears cell as
*everything that is not a count or a legend word*, so a line composed client-side fails it. The
positive half is the popup's per-tier Owned column above (`×6` / `—` on Spears). Sabotage-verified by
rendering each batch's `tier_id` in the Owned cell: exactly **three** claims fail — the tier-word
negative on both bands and the nothing-beside-its-grades claim — while the popup's `×6` / `—` column
stays green. The fixture offers carry no `output_tier_name` / `output_tier_rank`: those fields are
not on the wire.

### …and a material is a thing made

`_assert_one_row_per_material_made`, PNG-less, at the end of `_recipe_states`. It pushes a recipe book
carrying two stock recipes that both make `hurdles` (labelled `Wood` and `Withy`, since the sim
requires labels on sibling recipes) and a band publishing an offer for each, one of them `suggested`,
and asks for exactly **one** `Hurdles` row carrying the `2 recipes` link — **paired** with the
reference band's single-recipe `Cordage` row, which must stay one row with NO link, or the first claim
passes on a panel that links every stock row. The recipe book and the band are handed back
afterwards, so no frame after it moves. Sabotage-verified by keying a stock row by its recipe again:
exactly **one** claim fails, naming `2 rows, no link`, while the Cordage half stays green.
**MEASURED ON THIS TREE: `455 / 2256`**, exit 0; `EXPECTED_CHECKPOINTS` **187**, RE-MEASURED by raising
the const to an impossible number and reading `reached 187` back.

## The event dock's long detail, and the compose layer (`chapters/event_dock.gd`)

Four frames and twenty-five `PASS`, appended to the event-dock chapter before it frees its panel —
so no earlier state moves and the chapter still hands the HUD back where it found it. RE-MEASURED off
the run rather than hand-summed, as this file's own rule says: a first draft of this line read "three
frames and fifteen", because `_assert_card_within_root` makes two claims per call and is called three
times. The behaviour is `event-dock.md`'s and `panel-framework.md`'s; what belongs here is the shape
of the drive.

- **`_report_event_row_columns` PRINTS the derivation's own terms** — the long detail's natural width,
  the cap, the widest row's minimum against the budget, and the log head / foot / card minimums
  against the floor. `DETAIL_MAX_WIDTH` is derived from measurements, and a derivation nobody
  re-measures goes stale silently; a red line there asks for a decision rather than a failing run.
  **It reports the WIDEST row, never the last one**: `GLYPH_COLUMN_WIDTH` is a floor rather than a
  clip, so an emoji kind glyph draws past it and two rows of different kinds do not cost the same —
  a figure taken off whichever row rendered last is 9px optimistic, which is most of the slack.
  It also splits a row's FURNITURE by whether the row carries a `Work tab` link (79 against 154 here,
  the link itself 66), which is the split `ROW_FURNITURE_WIDTH` is derived across. Furniture is taken
  as row minimum LESS the detail's, never as a sum of the controls the harness knows about — the
  failure being guarded is a control added to the line and left out of the budget, and a hand-summed
  figure would leave the new one out a second time.
- **`_assert_card_within_root` asserts the DRAWN rect and the combined MINIMUM alike.** The rect says
  what this window did; the minimum says what the card would demand of the narrowest strip the dock
  can ever be handed, and only the second survives a change of viewport. Made on both surfaces, since
  the expanded log is where a row's minimum propagates hardest (`_log_scroll` disables horizontal
  scrolling, which passes a child's minimum width straight through).
- **THREE DETAIL LENGTHS ON ONE FRAME, because the bound has three behaviours and no single row can
  show more than one.** A SHORT one (untouched — asserted as `not clip_text`, the flags rather than a
  width), a MEDIUM one past the bound that the row can still pay for in full, and the reported LONG
  one that no strip can. Without the medium row, "it grows" is unprovable; without the short one, the
  bound could be a fixed column trimming every row in the game with every other claim still green.
  - ⛔ **The short one's key must not be one `HudEventVocab.DETAIL_KEY_HIDDEN` swallows** — the first
    draft used `count=1`, which `detail_phrase` renders as `""`, so the row drew no detail label at
    all and the claim was about a control that was not there.
  - ⛔ **ITS CLAIM IS BOTH THE FLAGS AND A WIDTH, and the width half was lost once to a probe that
    reported the wrong units.** A `Label` built detached shapes at the DEFAULT theme's font SIZE
    rather than at its own override (33px against 27 for `Cold`), so `drawn >= probe natural` was
    failing a row that is in fact whole and the claim was weakened to `not clip_text` alone. The
    probe goes through `EventDockPanel.natural_label_width` now — which asks the font instead of the
    label's theme cache — so it reports drawn pixels and the width claim is back beside the flags.
    **A probe in the wrong units does not merely fail; it also silently weakens whatever assertion is
    rewritten around it.**
- **`event_dock_long_detail_floored` is where the growth half has to prove it did not undo the fix.**
  Squeezed to `MIN_STRIP_WIDTH` there is no slack to hand out, so the phrase must fall back on
  `DETAIL_MAX_WIDTH` exactly — asserted as trimmed AND as not below the bound, with
  `_assert_card_within_root` beside it. A growth flag that let the label demand its natural width
  again would put the card straight back outside its strip.
- **The reported row's own LABEL is asserted beside its phrase.** The two share the shortfall in
  proportion to what each wants, so the label keeps most of its text on the same row that grew the
  phrase — the failure a constant stretch ratio produces in one direction or the other.
- ⛔ **A FOURTH ROW MOUNTS A `Work tab` LINK, AND WITHOUT IT THE WHOLE BLOCK PROVED NOTHING ABOUT THE
  ROW THE BUG CAME FROM.** `_make_event_row` appends that `Button` only for a `status=trimmed|lapsed|
  pruned` detail carrying a `band=` id; the three rows above are a `died` and two `hunt`s, so no
  fixture here mounted one and `ROW_FURNITURE_WIDTH` was measured — and passed — on rows with no link
  column at all. Staged now as the reported shed line, with two preconditions that keep it honest: a
  count of the links actually mounted, and `ROW_FURNITURE_WIDTH` asserted to cover the widest
  furniture measured on the bar. **The second is the derivation itself as an assertion** — without it
  a row that grows a control fails on a card rect three claims later, naming the symptom rather than
  the stale term. A third claim pins the link drawn in full at the floored strip, which is what the
  budget now pays for.
- **`compose_sheet_over_event_dock` needs BOTH the frame and the index claim.** Stacking order is a
  property of the CanvasLayer indices rather than of any rect, so no pixel comparison can state it;
  and an index claim alone passes on a sheet that never opened. It also asserts the sheet's parent and
  that `_sync_to_viewport` still resolves to the whole viewport under the new parent — the identity
  transform of a sibling `CanvasLayer`, checked rather than assumed.
- ⛔ **THAT FRAME PUSHES RAW ZERO INSETS FOR ITS ONE STATE, AND WITHOUT THEM IT IS A PICTURE OF
  NOTHING.** The sheet floats beside the selection card, i.e. over the HUD's LEFT COLUMN — which is
  exactly the band `_preview_push_event_dock_insets` keeps the bar out of — so at the ordinary insets
  the two never share a pixel and the eye cannot judge which is on top. Zero insets are a real
  configuration (a dock with no HUD column beside it); the state restores the ordinary ones after, and
  a rect-intersection claim rides beside the frame as its non-vacuity guard.

**A clean run is 370 frames / 1589 `PASS`, exit 0 — RE-MEASURED.** (It was 370 / 1581 before
`docs/plan_standing_upkeep.md` §4.9 item 12c collapsed the plant web's crew noun. **NO FRAME MOVED IN
COUNT and forty-odd moved in CONTENT** — every plant compose sheet, every plant work row and every
`Harvesting kit` face — which is the shape of a rename: the states are the same states, reading
differently. The eight `PASS`es are five liveness claims on `_assert_plant_crew_noun` and the two
`_assert_plant_crew_noun_is_rung_blind` claims that carry the collapse itself, less one net from
`improvements`' inverted card-side block, which lost the *"names the good"* pair and gained a
containment claim, a figures claim and the liveness one.) The
figure this replaced (`365 / 1535`) had itself gone stale by five frames and forty `PASS`es before the
crafting stock-row change above touched it, which is the second time in a row that has happened —
**read this number as a date stamp, not as a live total**, and re-measure rather than trusting it. The
figure BEFORE that one (`357 / 1432`) had gone stale in the tree well before the arc below touched it,
which is exactly the trap the rule is written for: **never sum a delta onto a recorded figure — take a
baseline run first.**

### The frame diff that attributed this arc, and the one frame it could not explain

Nineteen frames differ from the pre-arc tree, and **the diff was taken against a build of the pre-arc
CLIENT rather than against the previous run of this one** — the `git show`/swap/re-run method above.
That mattered: an intermediate build of this arc was itself trimming rows, so a diff against it read
the fix as the regression.

Sixteen of the nineteen differ by **2 to 20 pixels** — sub-pixel antialiasing where a bounded label's
box rounds a pixel differently; the glyphs are complete and in the same place. Three are real and two
of those are the arc landing: `event_dock_band_founded` (a two-sentence prose refusal, 918px drawn, now
sharing its shortfall with its label instead of overflowing the card) and `event_dock_narrow_band`
(the deliberately squeezed 496px band, where the bound is meant to bite).

⛔ **THE THIRD IS `forage_take_default`, AND IT IS NOT A DETAIL-BOUND FRAME AT ALL** — its compose
sheet's card renders ~56px taller than its content. Attributed by isolation and then by measurement,
and the first attribution was WRONG: with the sheet parented back onto the HUD and the compose
`CanvasLayer` still created the frame differs identically, which pointed at frame timing and so at
`ComposeSheet.refit`'s discarding `_fit_pending` guard. That guard was a real defect and is fixed — it
coalesces now (`labor-ui.md`) — but the frame measures **identically before and after** it (card 766,
content 683, chrome 83): both of that state's two opens land before the first fit resumes from its
await, so the one fit that runs already measures the final body. The actual cause is `refit`'s own
`chrome` term over-counting the header row, which is left as a separate decision. **The lesson is the
method**: a plausible mechanism that explains the symptom is not the cause until the fix for it moves
the number.


## The material half's frames and the five it retired (`docs/plan_standing_upkeep.md` §4.9 item 12)

**MEASURED, BEFORE AND AFTER, ON THIS TREE**: `366 / 1518` → `365 / 1535`, exit 0 both times. Net one
frame FEWER and seventeen more `PASS`, and the arithmetic is worth writing down because the two move in
opposite directions.

**FIVE FRAMES RETIRED WITH THE BAND'S `Gear` ROW** — `band_kit`, `band_kit_expanded`, `band_kit_bare`,
`band_kit_short`, `band_kit_forage_short` — because the row they photographed no longer exists and the
`BAND_DISCLOSURE_KIT` caret they were driven through is no longer registered. **Their popover claims
survive whole**: `chapters/band_expedition.gd`'s kit block is DRIVEN and PNG-LESS now, reading
`DisclosureController.kit_breakdown_lines` directly, which is what `chapters/compose_rungs.gd`'s own
gear claims already did. Four ROW claims went with the frames (the row states all three kits; a spent
kit reads as a WORD in danger ink; the row states the spears' shortfall on their own face; the baskets
state theirs against the forage head count) plus the two `_assert_faction_kit_counts_the_short_band`
claims — the faction `Kit` row being retired too.

**FOUR FRAMES ADDED**: `band_standing_bill` and `band_standing_bill_expanded` (the `Upkeep:` row and
its open drill-down, `chapters/band_expedition.gd`), `tile_meter_blocked_materials` (the stuck reason
that NAMES a good, `chapters/improvements.gd`) and `event_dock_material` (both `kit_life` seams beside
the `material_shortfall` Alert, `chapters/event_dock.gd`).

⛔ **THE PER-CHAPTER `EXPECTED_CHECKPOINTS` FLOORS MOVED AND WERE RE-MEASURED, NOT ADJUSTED BY THE
DELTA.** `band_expedition` 101 → **102**, `improvements` 174 → **186**, `event_dock` 165 → **186**. The
first of those is the one that shows why: it lost eleven checkpoints and gained ten, and its recorded
floor was already under its real count, so a delta applied to the old number would have set a floor the
chapter could fall THROUGH silently. Raise the const to an impossible number, run once, read the
reported count, set it exactly.

**`band_panel_queue_expanded_autoscroll.png` IS NON-DETERMINISTIC BETWEEN RUNS** and is not attributable
to any change — measured directly: two consecutive runs of the unmodified tree agree with each other
and differ from a third. Anything comparing frame sets across runs has to expect it.

## The material-only row's two sentences (`chapters/crafting_bench.gd`)

Six `PASS` and NO frame, all six riding the existing `crafting_panel` save. The behaviour and the
claims' pairing are `crafting-panel.md`'s; what belongs here is the tally and the fixture correction.

**MEASURED, BEFORE AND AFTER, ON THIS TREE**: `370 / 1591` → `370 / 1597`, exit 0 both. The
before-figure was taken as a RUN on the merge base, not by subtracting six from the after — the
"never sum a delta onto a recorded figure" rule above — and it happened to agree with the recorded
`370 / 1589` to within the two `PASS`es that had drifted in un-recorded since, which is the usual
outcome and still not evidence.

**`crafting_bench`'s `EXPECTED_CHECKPOINTS` moved 143 → 149, RE-MEASURED rather than adjusted by the
delta** — the const was raised to an impossible number, the run read back `reached 149 checkpoints`,
and 149 was set exactly. Six claims added to a floor of 143 happens to be 149 here; that arithmetic
is a coincidence to check, never a substitute for the read.

**NO FRAME MOVED IN COUNT AND ELEVEN MOVED IN CONTENT** — every state built on `_crafting_band()` /
`_two_tier_band()` renders the ledger's one stock row, whose second line and whose refusal both
changed their wording. That is the shape of a copy fix: the same states, reading differently.

⛔ **THE FIXTURE'S OWN CORDAGE REFUSAL WAS STAGING A PAYLOAD NO SIM CAN RESOLVE.** It read
`Reed .70 → strong` — a `→ grade` tail on a material-only recipe — which `RecipeDef::grade_for` has
stopped producing, so the chapter was asserting against a shape the server cannot send. It is
`Reed, no loom` now, and the `baskets` KIT offer's existing `Reed, no loom → fair` became the
vacuity guard beside it: same bench material, same absent loom, one word of difference.

## The hint's pen column was a tautology (`chapters/compose_rungs.gd`, PR #589 review)

Three `PASS` REMOVED and no frame moved: `370 / 1597` → `370 / 1594`, exit 0 both, each figure a run
on this tree rather than a delta. The claims deleted were the two "penned" hint readings and the
wild/penned precondition beside them; the two WILD readings, which are real, are kept, and the
assertion is `_assert_the_hint_states_each_kits_own_items` — the name it now earns.

⛔ **THE DELETED CLAIMS COULD NOT FAIL.** They evaluated `KitRoster.tier_hint(kits, kit, band,
JOB_HUNT)` — the BYTE-IDENTICAL expression the wild pair uses, `tier_hint` having lost its source
parameter when issue #543 deleted `EquipmentStat::PenCarry` — while the corralled twins they were
named for were built and handed nowhere. A block whose stated purpose was *"the fence moves NOTHING"*
would therefore have stayed green under exactly the regression it named: a source parameter re-added
to `tier_hint`, or an `enclosed` read off anything but the quote.

**FOR THE HINT, THE INVARIANT IS NOW STRUCTURAL RATHER THAN TESTED**, and that is the trade this
records: restoring a real penned reading requires `tier_hint` to take a source again, which is the
change the assertion was about. `tier_hint` has no argument a pen can arrive through, so a penned
reading is not expressible; **a future source parameter on it is the signal to rebuild the
wild/penned equality**, and the assertion's own docstring says so at the point of edit. The fence
still crosses real code in `_assert_a_pen_prices_on_the_hunters_carry`, which drives
`DrawerComposeController._hunt_priced_herd` over `_corral_twin`'s pair — that helper survives, with
one caller instead of two.

**`compose_rungs`'s `EXPECTED_CHECKPOINTS` moved 90 → 104, RE-MEASURED**: the const was raised to an
impossible number, the run read back `reached 104 checkpoints`, and 104 was set. The declared 90 was
a STALE floor — the chapter had been reaching 107 before this change, so subtracting the three
removed claims from 90 would have left the guard 14 checkpoints slacker than the file it audits.

## The plant rung's material price, authored (the material half of upkeep)

Five `PASS` and NO frame, appended LAST in `chapters/improvements.gd` — it renders nothing and mounts
nothing, so no capture after it moves. `EXPECTED_CHECKPOINTS` 204 → **210**, RE-MEASURED rather than adjusted by the delta: the declared
204 was already one under the chapter's real count.

**It exists because `patch_crossref_guard` going green cannot tell a working wiring from a dead one.**
That guard proves `cultivation_upkeep_material_demand` / `field_upkeep_material_demand` reach
`tile_info` (`harness-headless-guards.md`), and on the shipped ladder they arrive carrying `[]` — no
plant rung declares a material — so a key that arrives empty renders exactly what a key that never
arrived renders. The state authors a plant material upkeep instead, which is this repo's own
convention for a path the shipped config does not reach (`equipment.json`'s bronze tier and
`materials.json`'s `varieties` are covered the same way).

**THE CLAIM IS WHAT THE ROW SAYS, by EQUALITY against a clause composed through the shipped formats**
— never that an aside exists, and never a `contains` a clause missing its material half would still
satisfy. `RungLadder.track` is prefix-parametric, so it is asked at `patch_`, which is the spelling
this arc's cross-ref put those keys in.

- **The two rungs carry four DIFFERENT figures** (2.0 / 0.35 work·stone against 4.0 / 0.6), so a
  producer reading one rung's key for the other row fails rather than passing on a coincidence. Each
  clears `MATERIAL_FLOW_MIN` / `UPKEEP_WORK_MIN`, so nothing is suppressed as noise.
- **The negative IS the shipped config's own state**: the same rung with an empty quote states its
  work term and no material clause at all — an empty list is *this rung eats nothing*, never a
  `0 stone`. Without it, a client appending the good's word to every rung passes above.
- **The rendered half is asserted on a DETACHED column.** The `⌃` track is a `PopupPanel` the BAND
  PANEL floats, and mounting one into this harness's long-lived `HudLayer` would change every frame
  after it; `RungLadder.build_track` into a freed `VBoxContainer` proves the clause reaches a real
  `Label` — the half a producer claim alone cannot make — and touches no scene.

**The other three of the arc's seven were already covered** and are worth not re-covering:
`improvements.gd`'s existing block authors `patch_upkeep_material_demand` /
`patch_upkeep_material_supplied` and asserts the tended row wears `⚠ slipping`, and
`tile_meter_blocked_materials` authors `patch_build_material_cost` and asserts the refusal NAMES the
good in DANGER ink. Those renderers were correct all along — only the cross-ref feeding them was
missing, which is why the fix moved no frame: a clean run is **1614 `PASS`, exit 0**, five more than
before with the same frame set.

## The DECLINE REASON and the DEATH RUNG (issue #614)

Two states close the client half of the cold-lethality arc, in the chapters that own their arcs.

**`turn_orb_decline_lethal_cold`** reproduces the reported playtest screen: five bands that all shrink
between the baseline and live snapshot, differing only in WHY. Band 1 is the case itself — freezing,
with a full larder, no emigrants and morale 1.0, so it satisfies none of `_decline_reason`'s original
four tests and the row shipped with an **empty detail line**. The frame carries the contrast in one
popover: `lethal cold` / `lethal heat` / *(blank, on survivable ground)* / `lethal cold` (outranking
emigration) / `starving` (outranking lethal).

**Three of the six assertions exist to stop the claim passing for the wrong reason.** A precondition
asserts the freezing band really is benign on every other axis — otherwise the row could be reading
`starving` and satisfying the test. The survivable band asserts the branch is not simply firing on
every shrinking band. And the two priority claims (freezing AND emigrating; freezing AND starving)
catch a branch inserted at the wrong height, which still answers a non-empty string and would look
fixed.

> ⛔ **THE ROWS ARE READ OFF `TurnOrb._entries`, NOT BY RE-RUNNING THE PRODUCER.** Producer 2 compares
> the live size against `_band_labor.prev_band_sizes()`, which `update_band_alerts` OVERWRITES with
> the live sizes immediately after building the attention array. A second `build_band_attention` call
> therefore sees every band at its own current size, finds no decline anywhere, and hands back an
> empty list that reads exactly like "no such row" — the first cut of this state failed all five
> assertions for that reason and none of them were about the feature.

**`event_dock_death_brackets`** puts all three brackets in one frame at the default detail floor: same
kind, same turn, same cause, only `bracket=` differing. Five assertions — the two promoted rungs, the
ELDER CONTROL (without which promoting the whole kind passes everything else), the drawn glyph split
(a promotion that filtered correctly and drew identically is the `trimmed`/`lapsed` defect again), and
the no-token fallback.

Sabotage-verified in two runs: removing the lethal branch from `_decline_reason` and the two
`bracket=` rows together (6 fail — including the empty-detail case, which is the whole bug); then
hoisting the lethal branch above starving with its `is_lethal` gate dropped, plus promoting `died`
outright (6 fail, two of them the control assertions — **and one PRE-EXISTING pinned-alert assertion
elsewhere in the suite**, which is the rung table's own guards catching a kind promoted wholesale).

## `chapters/supply_network.gd` — which link the goods crossed (issue #548)

**Appended LAST in `CHAPTERS`**, after `knowledge_panel`, so no existing frame moves. Six frames and
twenty-three assertions (`EXPECTED_CHECKPOINTS` **29** — frames count too; COUNTED off the source,
`23 + 6`, because the guard only fails on `reached < expected` and a const set above the truth is the one
error it cannot catch). It
ends by handing the reference band back, so a chapter appended after it starts where every other one
does. The behaviour is `band-readouts.md`'s; what belongs here is the shape of the fixtures and of the
drive.

**THE PAYLOAD IS ON THE WIRE** — all eight keys are published and decoded (`band-readouts.md` → "The
fallback, and what is on the wire"), so these frames photograph the shipped readout rather than a
proposal. The chapter began as a UX prototype rendered for review before the sim half existed, which
is why its fixtures stage the dict keys directly rather than driving a snapshot; the assertions are
what stop the states being four plausible pictures.

| frame | what only IT can say |
|---|---|
| `supply_quiet` | **the negative case** — a camp where nothing crossed either link carries its ordinary flows and NOT ONE transfer row, on EITHER account. Claimed on the `⇄` glyph rather than the two labels, so a row naming some third link kind cannot slip past |
| `supply_food_links` | both kinds as their own rows among `Gathered` / `Hunted` / `Consumed`, and the breakdown is rows ONLY — no sentence, no footer, no radius |
| `supply_food_route_both_ways` | both directions on one link netted into **ONE** `⇄ Trade route +1.00` row, with BOTH gross figures asserted absent — plus, PNG-less, the consequence of netting: a kind whose arrivals and departures cancel exactly renders no row |
| `supply_food_party_rows` | (issue #731) `⇄ Trade route` is the SHIPMENT alone; a party's haul reads `Brought home` and its launch larder `Party rations`, beside Hunted — and the three sum to the route arm the wire carries |
| `supply_food_headline_sums` | (issue #731) a camp that sent food out by local exchange (fixture cause `pooled`) and nothing else crossed: the rendered popover rows above the divider sum to the rendered `/turn` headline, which is the steady net alone; `supply_food_headline_oxenford` stages the playtest's figures (headline -0.02, `⇄ Local exchange +2.74` below the rule) |
| `supply_fodder_links` | the Fodder popover keeps `Grown` / `Pens` and gains the identical pair at its own one-decimal resolution — held beside `supply_food_links`, which is the consistency proof |

**THE CONSISTENCY CLAIM IS MECHANICAL, not two frames side by side.** `_transfer_phrases` strips both
ledgers' rows to the `⇄` phrase, dedupes and sorts, and compares the ARRAYS: if one account ever
re-words the link the other states, that fails. A pair of pictures cannot say it, and two accounts
wording one event two ways is a defect this readout has already been rejected for once.

⛔ **AND `_prose_lines` IS THE GUARD AGAINST THE OTHER REJECTION.** Every breakdown row carries the
shared indent, so any produced line that does NOT is a sentence, a footer or a paragraph. Two earlier
cuts explained themselves in prose and were rejected for it; prose is invisible to a `contains` test
for row text, so the claim is made over the line SHAPE instead.

**THE FIXTURE MOVES HAY DIFFERENTLY FROM GRAIN, DELIBERATELY** — same turn, same two links, different
amounts and one different direction. A ledger reading the other account's figures then fails here
instead of looking plausible on every frame.

⛔ **THERE IS NO LEGACY PATH LEFT TO ASSERT.** The chapter briefly stripped the four food keys off its
own fixture to claim the generic `From other bands` / `To other bands` pair still rendered. That
fallback is gone: `population_to_dict` inserts all eight keys **unconditionally**, so no server can
send a cohort without them and the state was a photograph of something unreachable. The negative case
is `supply_quiet` instead — every link term present and zero, which is the shape the decoder actually
produces.

**ONE frame outside this chapter moved: `trade_food_transfers`.** `chapters/trade.gd`'s four
assertions used to read `DetailFormat.FOOD_LABEL_TRANSFER_RECEIVED` / `_SENT`, and those constants no
longer exist — the fixture now stages the link-kind keys and the frame reads `⇄ Local exchange` /
`⇄ Trade route`. It had been green only because its fixture set the generic pair alone, which is the
trap: **a frame whose fixture is the last producer of a state can go on passing after the state
becomes unreachable**, and it then guards nothing while looking like coverage.

**A clean run is 420 frames / 1968 `PASS`, exit 0 — RE-MEASURED ON THE MERGED TREE**, as this file's
own rule says. It read `420 / 1950` on this branch and `413 / 1875` on `main`; **neither is the
merged answer and their sum is not either** — the two `EXPECTED_CHECKPOINTS` floors conflicted in the
same merge and came out at 103 and 369, one BETWEEN the two sides and one ABOVE both. Take the
measurement of the merged file, exactly as the merge callout below says.

The loadout chapter's `_assert_the_footer_says_how_to_get_back` rides the existing `starting_loadout`
frame: BOTH facts (the orb brings it back; the turn ends it), because either alone leaves the player
stuck, plus the retired `forfeit` negative. Sabotage-verified two ways — unmounting the note fails
both facts, trimming the second sentence fails the deadline alone.

## The forage kit line, driven through the real sheet (`chapters/forage_accounts.gd`)

⛔ **THE FORAGE WEB HAD NO COVERAGE AT ALL, WHICH IS HOW IT STAYED MUTE THROUGH THE WHOLE LIFE OF THE
LINE.** The hunt sheet was asserted from the start and the forage sheet never was, so nobody noticed
that `DrawerComposeController` handed the hunt kit row `_compose.hunt_count()` and handed the forage
row nothing.

**`_assert_the_forage_kit_line_reaches_the_sheet` is DRIVEN through `_compose_forage` and reads the
RENDERED label**, and that is the whole point: a claim made against `KitRoster.shortfall_line` would
have passed for the life of the bug, because the arithmetic was never wrong — the crew never reached
it. Four legs on one band with only the baskets held moving: short, owns-none, covered (silence, the
control), and **an UNSTAFFED forage job**, which is Ray's exact frame — `workersOnQuotedJob` is `0`
there, which is what made the symptom total silence rather than a wrong number.

⛔ **THE SHEET IS CLOSED BETWEEN LEGS.** Re-opening on the SAME tile is not a source change, so the
sheet is not rebuilt and the previous band's label is still hanging there — measured: all three legs
read `1 of 3` off the first one before the close was added.

**Sabotage-verified** by removing the crew from the forage mount: all four legs fail, and the
unstaffed one comes back `""` — the reported symptom, exactly.

## The combat gate's remedy is a PAIR (`chapters/hunt.gd`)

Two claims that used to assert the ARITHMETIC (*the refusal names BOTH terms*) are re-aimed at the
REMEDY rather than deleted, by EQUALITY against the vocabulary's own format, with the retired clause
asserted ABSENT beside them (`defense`, `casualties`). A third state composes the **`none`** kit on the
same herd and the same band and requires the OTHER sentence.

**Neither arm is worth anything alone** — a producer that always says *they need weapons* passes the
first two, one that always says *pick a kit* passes the third — so the two are taken on one fixture
with only the selected kit moving, plus an explicit claim that the sentences differ.

⛔ **THE KIT IS SET AFTER THE COMPOSE, NOT BEFORE.** `reset_hunt_source` clears the composed kit, so a
selection made ahead of it is thrown away and the sheet re-resolves the job DEFAULT — which names a
weapon, so the `none` state silently became a second copy of the armed arm and read `they need
weapons`. Caught by the pair; it is the reason the pair exists.

⛔ **AND THE ARMED PEN LINE IS CAPTURED AS TEXT, NOT HELD AS A NODE** — the re-compose rebuilds the
sheet, so a `pen_sheet` reference read afterwards answers for the state that replaced it. **The pen
fixture is a DOMESTICATED herd and a different species** (`Red Deer`): it keeps the mammoth's combat
terms, not its name.

Sabotage-verified two ways, DISJOINT: hard-wiring the ARMED remedy fails the two unarmed claims,
hard-wiring the UNARMED one fails the three armed claims.

## The coverage blend, and the table that IS the regression (`chapters/compose_rungs.gd`)

`_assert_the_crew_is_priced_on_the_gear_the_band_holds` asserts the arc's worked example verbatim —
9 gatherers, `per_worker_yield` 0.20, bare 1.6 against basket 8.0 — at **0, 1 and 9** baskets, both as
`KitRoster.carry_per_worker` arithmetic and through the real `priced_source` seam:

| baskets | carry per worker | food per worker |
|---|---|---|
| 0 | 1.6000 | 0.0400 |
| 1 | **2.3111** | **0.0578** |
| 9 | 8.0000 | 0.2000 |

**The three rows are ONE claim.** 0 and 9 alone are satisfied by a client that still steps at the
first unit; the middle row is what separates a blend from a step, and it is the reported defect
(`9 / 2 / 2`) in one number.

`_assert_the_worker_cap_is_re_solved` covers Part B, and its shape is a TRIPLE: the re-solved crew
(21) beside the flat quotient (18) — *the two agreeing is the failure* — a fully covered control where
the two forms correctly DO agree, and the `bare == 0` guard answering the armed crew rather than an
infinity.

⛔ **THE COVERAGE CHANGE MOVED NO FRAME — 587/587 byte-identical**, measured directly against a build
with both the blend and the re-solve reverted. No shipped fixture states the coverage terms, so every
existing state takes the absent-means-covered path, where `carry_per_worker` returns the equipped tier
and `crew_for_target` reduces to the identical `ceil(target / per_worker)`.

**Sabotage-verified** by reverting both at once: four claims fail, and the failure text IS the reported
bug — `0 baskets … (got 0.2000)` and `1 basket … (got 0.2000)`, the fully-equipped rate handed to a
party holding one basket, with the cap collapsing to `18 hands, not the flat 18`.

## The kit line's coverage states (`chapters/compose_rungs.gd`, `chapters/hunt.gd`)

**`_assert_the_kit_line_is_a_shortfall_warning` replaced `_assert_kit_hint_names_the_kits_own_items`**,
whose subject — *which item does the condition clause name* — went with the clause. The three coverage
states are ONE claim and are asserted together on one band with only the units held moving: covered
alone passes on a line that never renders, short alone on one that always does. Beside them: `none`
(a kit that carries nothing can leave nobody short), an unstated ledger (not accused), and the
**shortest-item** leg, which gives the sled a lower count than the spears so a line that always named
`item_ids[0]` fails.

**TWO NEIGHBOURING BLOCKS WERE RE-AIMED RATHER THAN DELETED** — they asserted the retired string but
their subjects (a kit resolves ITS OWN tiers; a dry crook does not move the sled's haul) are live, so
they ask `KitRoster.effective_tiers` now, which is the producer the line used to read.

**`hunt.gd`'s `GATE_SPLIT_COVERED_KIT_HINT` INVERTED to `""`.** It asserted the clause STAYS at full
coverage, arguing a player needs a `3 of 3` to watch become `3 of 4`; Ray's rule overrides that, and
the baseline it preserved is exactly what made the sheet say something meaningless every frame.

⛔ **AND A FIXTURE BUG SURFACED WITH IT.** `fixtures_band.kit_condition_rows` derived `count` from
`workers_holding`, which parts company with ownership on an UNSTAFFED job: the band owns crooks and
hoes but staffs no keeper, so those rows published *owns none* beside a healthy condition — a shape no
server can send. They state `KIT_UNSTAFFED_UNITS_OWNED` now. It was invisible until
`DetailFormat.kit_is_equipped` stopped inferring ownership from `remaining`.

**The ownership claim is DRIVEN, not staged**, for the reason that fixture bug illustrates: the sim
never publishes a live condition beside a zero count, so no fixture can carry the contradiction and a
rendered row would be evidence of nothing. It is a pair — the forbidden shape must read UNOWNED, and
an ordinary owned item must still read equipped, without which the first passes on a reader that
answers `false` to everything.

Sabotage-verified three ways, disjointly: the covered-state early return removed fails **two** (both
covered claims, at `Only 17 of 17 hunters carry spears`); `kit_is_equipped` reverted to the condition
test fails **one** (the driven ownership claim) — and **passed everything before that claim existed**,
which is why it was added; and ignoring `kit_defaults` fails **five** in the loadout chapter. The
figure recorded when the supply-network chapter landed was `403 / 1803`; the loadout chapter above adds
seven frames and thirty-two claims and the rest is drift accumulated un-recorded, exactly as it has been
every previous time. Measure; do not sum.

**The previous entry, kept for its history.** The
last figure recorded above it was `370 / 1594`; the gap is drift accumulated un-recorded, exactly as it
has been every previous time. Measure; do not sum.

> **AND A MERGE IS ONE OF THE WAYS IT DRIFTS.** This section landed on `main` reading `396 / 1761`
> and the cold-lethality arc above landed reading `1787`; neither was wrong when written, and both
> were stale the moment the two branches met, because each figure counts the OTHER branch's frames
> as absent. The merged figure was re-measured, not added — `396 + 7` and `1761 + 42` happen to land
> near it, and that arithmetic is exactly the habit this paragraph exists to break.

## The nearest-band readout's name (PR #634 review)

Three `PASS` and NO frame, appended LAST in `chapters/tile_panel.gd` — it renders nothing and frees
its map, so no capture before or after it moves. `EXPECTED_CHECKPOINTS` 116 → **123**, RE-MEASURED by
raising the const to an impossible number and reading `reached 123` back; the declared 116 was
already seven under the chapter's real count, so a delta applied to it would have set a floor the
chapter could fall through.

**`nearest_unit_label` is the only user-facing STRING the tile card composes out of a band**, and it
is the shape a harness must catch: it degraded to the raw ECS entity while every frame in the corpus
stayed byte-identical, because no fixture-fed state reaches `MapView._tile_info_at` and the card's
own formatter is currently unreferenced. So the claim is asked of `_tile_info_at` DIRECTLY, over a
real `MapView` with `set_fow_enabled(false)` — the `tile_panel_land_sticky` idiom — with a lone band
three tiles from a bare probe hex.

- **The fixture states `name` and NO `id`.** The marker's `id` is DERIVED from `name` by
  `HudFormat.band_name`; a hand-stamped `id` would let the claim pass on a fixture doing the
  derivation's job.
- **The two keys are each other's control.** `nearest_unit_label` must be the NAME *and*
  `nearest_unit_id` the entity, asserted in one breath — a claim about either alone passes on a card
  that has stopped distinguishing them. The distance precondition rides ahead of both, or they pass
  on the `""` an empty summary leaves.
- ⛔ **`str()`, NEVER `String()`.** `String(…)` is a constructor accepting only the string types, so
  it RAISES on the very int the regression puts in that slot — which aborts the chapter instead of
  reporting the claim. Measured: the first cut failed as a `SCRIPT ERROR` at that line and surfaced
  only as the checkpoint guard's `reached 121`. With `str()` the same sabotage names the value.

Sabotage-verified by restoring `nearest_unit.get("id", "")`: exactly the two label claims fail, both
naming `got "634"`, and the distance precondition correctly stays green.

**A clean run is 413 frames / 1885 `PASS`, exit 0 — RE-MEASURED.**

## The cap that is a shortage of spears (`chapters/hunt.gd`)

Two frames and six assertions, appended LAST in the hunt chapter, plus a stand-in server of their own.
The behaviour is `labor-ui.md`'s — "THE CAP'S NOTE NAMES THE SPEARS WHERE THE SPEARS ARE WHAT BOUND
IT"; what belongs here is the shape of the drive. `EXPECTED_CHECKPOINTS` 369 → **377**.

**THE THREE STATES ARE THE GATE READ OUT LOUD, and no one of them is worth anything alone**: the cap
IS the armed crew (`herd_hunt_short_of_spears`), the cap is the herd's own room with every hand armed
(`herd_hunt_plateau_is_the_herd`), and a PEN, which answers `armed_crew == max_workers` because there
is no attack-vs-defense gate behind a fence. The first two are one A/B on ONE aurochs with only the
reply's two numbers moving.

**TWO of the three falsify a `cap <= armed_crew` gate, and they falsify it DIFFERENTLY** — which is why
neither is the redundant one a later reader may drop. The herd-bound state is a fully armed band whose
cap the **herd** set (`6` against `26` armed), so `<=` holds, prints the gear note, and fails that
state's own refusal of it. The **pen** is a band whose gear is irrelevant because there is no fight to
gate (`26` armed against a cap of `5`), so `<=` blames spears for a bound that is the room. The pen's
precondition is asserted as a relation between the fixture and the render, since the `<=` reading has
nothing to get wrong on a pen whose cap is larger.

**THE CURVE IS COMPOSED, NOT TAKEN FROM `ForecastFx.crew_take_rows`** — rows that rise once per armed
hunter and then go flat, which is the shape a plateau of EITHER kind has and so the reason the reply
has to say which kind this one is. The PEN's rows still come from that helper (a pen has no engagement
stage, so its rows are the unbounded ones the whole plant web answers with), which is what puts the pen
on a cap of its own rather than on the curve's.

**THE FIXTURE HERD HAS ROOM TO SPARE** — 540 biomass, 4.5 aurochs, above the food peak — so nothing
about the herd caps a crew at four and the rendered cap is attributable to the band's gear alone.

**THE SENTENCE IS ASSERTED LITERALLY AND THE FORMAT IS TIED TO IT.** `SPEAR_SHORT_SENTENCE` is spelled
out, because a needle composed from `MAX_USEFUL_NOTE_GEAR_FORMAT` restates that constant against itself
and would follow any rewording of it, including back to blaming the herd; a second claim asserts the
shipped format at the fixture's own terms EQUALS that spelling, which is what stops the literal drifting
away from the constant it quotes. The two negatives (`SPEAR_SHORT_CLAUSE`, and the idle wording at the
same cap) are literal for the same reason.

**ONE EXISTING FRAME MOVED, AND IT MOVED TIGHTER.** `tile_panel_compose_forage` — the first compose
sheet of the chapter that runs after `hunt` — renders its card ~300px SHORTER, ending under its
`Harvest` button instead of trailing dead space, every glyph unchanged. That is `ComposeSheet.refit`'s
documented fit sensitivity to the sheet rendered before it, and the new frame is the correctly fitted
one. Measured by disabling the block's one call and diffing the whole set: **421 of 422 frames
byte-identical**, that frame the only mover.

## The `workings` chapter, reworked to the three surfaces (issue #650)

**Twenty-three frames and one hundred and fifty-nine checkpoints**, `EXPECTED_CHECKPOINTS` **159**
— RE-MEASURED by raising the const to an impossible number and reading `reached` back, as this
file's own rule says (the declared 118 had drifted to a real 121 before the first take-kit state
landed). **The const in `chapters/workings.gd` is the authority and this paragraph is the
description**: a figure here that disagrees with it is this file being stale, never a licence to lower
the const to match. The chapter has been re-measured that way repeatedly — a declared 43 against a
real 47, then a declared 91 against a real 95 — which is why a DELTA is never applied to the figure
written down: a delta on a stale count sets a floor the chapter can fall through. The chapter's subject is
`extraction-workings.md`'s; what belongs here is the shape of the drive and the three things it cost.

**FOUR FRAMES WERE RETIRED WITH THE `Workings ▸` POPUP** — `workings_two_seams`, `workings_over_cut`,
`workings_runway` and `workings_idle` — and their claims did not go with them: they are re-made
against the tile card's rows, the two compose sheets and the ladder's producer, which is where the
branch says those things now. `workings_unopened` kept its name and its subject. **The chapter's whole frame set is twenty-three** —
`workings_tile_card` / `workings_payoff_rows` / `workings_forestry_sheet` /
`workings_extraction_sheet` / `workings_unopened`, the two ORDER frames
(`workings_road_last` / `workings_road_remembered`), `workings_worked_buttons` and
`workings_just_assigned` below, the THREE `workings_floor_*` frames the preset loop emits
(`SourceForecast.FLOOR_PRESETS`, one frame per preset) with `workings_floor_held` and
`workings_floor_stripped` beside them, `workings_fresh_runway`, `workings_quarry_reach`,
`workings_far_party` / `workings_far_party_stone`, the pair `workings_tile_crews` /
`workings_tile_crews_other_band`, and
the take-kit pair `workings_forestry_kit` / `workings_extraction_kit` and the crew-curve pair
`workings_forestry_kit_curve` / `workings_forestry_kit_flagged_out_of_range`, with `workings_deadfall_kit`
between them, last (issue #663).

**THE TAKE-KIT PAIR PUSHES A ROSTER OF ITS OWN AND HANDS THE PREVIOUS ONE BACK.** The shared
`BandFx.kit_roster_fixture()` carries no `extract` kit and its `none` does not list the job, so every
deposit sheet earlier in the walk renders with no kit row; the states build the Sled, Woodcutting and
Stone kits plus an extract-listing `none` locally, which keeps those frames where they were.
`_wood_working` / `_stone_working` publish `offered_kit_ids` and a `default_kit_id` derived from their
rung (`_default_kit_for_rung`, the sim's table), and every fixture that moves a rung moves the default.

- **`workings_deadfall_kit`** is the floor rung: a deadfall wood offers Sled, Woodcutting and No kit
  and opens on the Sled kit; a band of three sleds and no axe at crew 3 reads no shortfall there, and
  `0 of 3 Woodcutting kits available` with the Woodcutting kit picked — the pair, so the silence
  cannot pass on a line that never renders.

- **A felling wood and a gathering rock on ONE hex are the claim**: each sheet lists EXACTLY the
  Sled kit, its branch kit and `No kit` — the roster carries both branch kits, so the other branch's
  being ABSENT is asserted by name beside the count — and marks exactly ONE entry `(default)`: the
  Woodcutting kit on the wood, the Sled kit on the rock. A job-wide default would mark one entry on both.
- **The commit's line is asserted for `kit woodcutting`, `kit none` and `kit sledding`** — `none`
  being the one pick an omitted token would get wrong, an absent token meaning the working's derived
  kit.
- ⛔ **THE ROCK IS OPENED STRAIGHT OVER THE WOOD'S OPEN SHEET, with `woodcutting` composed** — asserted as
  a precondition. A commit CLOSES the sheet and a close clears the deposit source, so a rock opened
  after a close would drop the pick for that reason and the claim would say nothing about the
  source-change reset. The same fact is why the `none` pick is written AFTER the sheet re-opens: a
  kit written before the open is dropped by the open.
- The pick itself is written through `ComposeState.set_deposit_kit_id` and the sheet re-opened, since
  the claim is about what the commit carries rather than about the popup; the pending entry each
  press writes is rolled back through `HudLayer.drop_pending_assign`.
- **Sabotage-verified twice, disjointly**: `JOB_EXTRACT` dropped from `SOURCE_DEFAULT_KIT_JOBS` fails
  both default-mark claims and the rock's opening/commit (4); the source-change reset removed fails
  the precondition and the rock's opening/commit (3), reading `No kit` where the rock's kit belongs.

**THE DEPOSIT CREW CURVE HAS A STAND-IN SERVER** (`fixtures_forecast.gd` →
`deposit_crew_take_answer`). A working that authors a reply under `DEPOSIT_CREW_TAKE_KEY` is answered
with it verbatim; every other working gets a BARE curve — `min(perWorkerBiomass × w, the room above
the floor)`, every hand armed, no next rung — which is why the earlier workings frames kept their
NEXT TURN figures and render no deal row. Ground holding no such working is refused
`unknown_deposit`.

- **`workings_forestry_kit_curve` reads the take and the deal off the authored row at the stepper's
  crew** — takes `[2.35, 5.40, 5.40, 6.95]`, next-rung takes `[2.55, 5.20, 7.50, 9.85]`, none of
  which the bare rate (`2.0 × w`) or the catalog deal (`2.0 × w`) lands on. At crew 3: NEXT TURN
  `5.40` (not `6.00`), `ONCE COPPICED 7.5` (not `6`). The stepper is then moved to 2 and both are
  asserted against row 2, which is what says the sheet reads the row AT the stepper rather than one
  fixed row. **The available line is the band's gear, read as the hunt's is**: the curve band
  (`_curve_band`) holds one sled and three axes, one WHOLE Woodcutting kit, so it reads `1 of 3` and
  then `1 of 2`; a band with three sleds and no axe reads `0 of 3` — sleds alone are no kit; `none`
  is then picked and the line must be silent. The reply's `armed_workers` is authored as the same
  whole-kit count, since the sim publishes one number for the curve and the committed row.
- ⛔ **THE CREW-DRAW READINGS ARE ASSERTED AGAINST AN ORACLE, AT CREW 3**
  (`_assert_draw_reads_the_curve`). The chapter walks the stock with `SourceForecast.project_stock` at
  the row's `5.40` and at the bare `6.00`, and the verdict must carry the first walk's lead
  (`settles at 56%`) and not the second's (`settles at 51%`). The hold pill must equal the smallest
  curve crew whose take covers the growth at the floor (2), not the bare `ceil(growth / 2.0)` (3). Each
  pair carries a precondition that the two readings DIFFER, and **the takes are shaped for that**: row
  2 repeats row 3's `5.40`, because the growth at the floor sits between `4.0` and `5.4`, so a curve
  rising by `2.0` a hand would name the same holding crew as the bare rate.
- ⛔ **THE SEAM IS RESET BEFORE THE STATE**, because the key is band · working · kit · floor · gear
  and says nothing about the fixture: the earlier wood states hold the BARE answer for the same key.
  The PENDING claim is read with no `await` after the open, the stand-in answering deferred as the
  socket does — and on a CLOSED-then-settled sheet, since an open over an open sheet leaves the
  previous render's `queue_free`d nodes in the tree for the rest of the frame and the claim would
  read those.
- **`workings_forestry_kit_flagged_out_of_range` is `in_range: false` on the same authored rows**, and
  the claim is that the flag HIDES NOTHING: the curve row at the stepper's crew is still on the sheet,
  the take equals the in-range frame's, and the commit is live. The server's curve no longer zeroes a
  far crew, so a client reading the flag as "no take" is the defect this frame exists to catch.
- **Sabotage-verified** by feeding `curve_chart_model`'s walk the bare `perWorkerBiomass × crew`:
  exactly ONE claim fails, `…the verdict at 3 is the curve's draw, not the bare rate's`, reading
  `settles at 51%` against the wanted `56%`, `EXIT=1`. The hold pill stays green under it, correctly —
  the pills come from `curve_crew_reaching`, not from the walk.

**THE FAR-PARTY PAIR RUNS ON THE TAKE-KIT ROSTER** (`_deposit_kit_roster`) with the job-level
`defaultExtractKitId` pushed as `none`, so its kit claim is the working-first precedence: the wood's
picker lists the Sled and Woodcutting kits and not the Stone kit, and — the wood standing on felling —
opens on `woodcutting` rather than the job's `none`. The far wood authors a curve (`_authored_curve(true)`), and beneath the rate-home headline the
sheet's `DEPOSIT_TAKE_AT_SOURCE_META` line must read the curve row's take at the stepper's crew by
equality — *Cut at the working: 2.35 wood a turn*.

### ⛔ AND `workings_worked_buttons` IS THE WORKED/UNWORKED PAIR ON THE LAND CARD

Appended after the two ORDER frames. The land's foot buttons are retired; a working's standing crew
now rides its DOOR ROW (`selection-card.md` → "THE LAND CARD'S ROWS ARE THE DOORS"), and this is the one
state in the corpus that stages a WORKED deposit — Ray's own card, two foresters on the wood — so it is
where that row can be read at all. The frame keeps its button-era name.

- **THE PAIR IS ON ONE HEX, which is what makes it a claim rather than a sample**: the band works the
  wood and not the rock, so the Wood row wears the full-ink workers figure and its count while the
  Stone row wears the dim figure alone. A mark that stated a count on every row satisfies the presence
  half on its own.
- **BOTH ROWS ARE STILL DOORS**: a crew of zero changes the mark, never whether the row opens its sheet.

The stacked-button machinery below survives for the HERD's `Assign … ▸` cell, which is still a button.

**THE HARNESS SIDE OF THE MOVE IS FOUR REPOINTINGS, NOT FOUR DELETIONS.** Every claim survived; what
changed is where it is read from. `Q.find_button_by_text` matches a stacked cell on its first line
and returns the PRESSABLE button under it (so every existing caller is untouched); `Q.action_button_face`
is what a caller asserts against instead of `Button.text`, which is empty by construction on a
stacked one; `Q.stacked_action_cell` / `_button` / `_summary` reach the parts; and `ui_preview.gd`'s
`_forage_open_button` descends into the cell, the host's direct child now being that cell rather than
a Button. `tile_panel`'s `_forage_summary_text` reads the summary through the cell for the same
reason, and `compose_rungs`' survives-the-restate claim compares the CELL's instance id — the button
under the face survives with it, and comparing the button against `get_child(0)` would compare two
different nodes and fail on a drawer that patched perfectly.

### ⛔ THE TWO ORDER FRAMES ARE A FOG PAIR, AND THE REMEMBERED ONE IS THE WHOLE POINT

`workings_road_last` / `workings_road_remembered` are appended after `workings_unopened` and before
the chapter hands the hex back bare, so nothing before them moves. They exist because Ray asked for
the `Road` ROW to close the tile card (`roads.md`), and the road block is COMPOSED above
`_tile_terrain_lines`' Discovered early return — so *"move it to the end"* has an implementation that
looks right on a live hex and drops the road from every REMEMBERED one.

- **They are this chapter's only states that stand all four row families on ONE hex** — the two
  seams, the human web with its basket, the animal web and a road — which is the only shape the
  ORDER is a claim about. Composed from the SHARED `BaseFx.food_tile_fixture()` with the deposits and
  the road re-homed onto this chapter's hex, rather than from the bare `_workings_tile`, which states
  deposits and nothing else.
- **The road is deliberately the FLOOR rung with no payoff and no bill** (`ROAD_PATH_METER`, friction
  at its neutral `1.0`), so the block is exactly ONE line and *the road is last*
  can be asserted by INDEX (`== lines.size() - 1`) rather than by a tail-scan whose own correctness
  would need arguing. The block's other four rows are already walked by `land_readouts.gd`'s eleven
  road frames.
- **The pair is the claim.** The live frame alone passes on a client that composes the road below the
  early return; the remembered frame alone passes on one that never moved it. The remembered half
  makes two claims for that reason — the road is still THERE, and it is still LAST.
- **And the deposits' own position is asserted beside them**, because the move reorders the ONE
  producer both blocks are emitted from: Wood and Stone must still sit above `Foraging`.

⛔ **THE CHAPTER STAGES ITS OWN BAND, AND WITHOUT ONE EVERY SHEET CLAIM IS ABOUT A CREW OF ZERO.** It
runs LAST in `CHAPTERS`, so the roster it inherits is whichever one the twenty-fifth chapter left; a
band with no idle worker clamps the compose sheet's stepper to 0, and that renders a perfectly
ordinary sheet — no take row, no deal row, and the pointer line's *send diggers here first* arm
instead of its live one. **Measured**: that is exactly how the chapter first failed, on four claims
that said nothing about the code under test. `BandFx.band_fixture()` is pushed through
`update_band_alerts` at the top, and the crew the sheet SETTLED on is read back off
`ComposeState.deposit_count()` rather than assumed — a deal asserted at a count the sheet refused is
a claim about a number nothing on screen shows.

⛔ **IT PUSHES ITS OWN RUNG CATALOG, THROUGH THE REAL INGEST** (`Hud.update_deposit_rungs`, the deposit view of `update_ladder_rungs`). Every
rung NAME, PRICE, PAYOFF and GATE on all three surfaces is read out of
`SubsistenceSection.ladderRungs`, so a chapter that staged no catalog would assert against raw wire
keys and against a ladder with no rows on it.

⛔ **AND THE LADDER IS ASSERTED OVER ITS PRODUCER, WITH NO FRAME OF ITS OWN.** The track is opened
from the WORK BOARD's workings roster and this harness stands up no Band panel, so the rendered frame
is `band_panel_preview`'s (`band_panel_workings_track`). What is asserted here is the five ROW STATES
the branch can reach — the new SITE gate, the CRAFT gate and its looked-up remedy, the free floor as
a FACT, a priced row leading with its pile and quoting no turns, and a row mid-build quoting the sim's
own countdown — because a frame can show one of them and the branch has five.

**Two claims are structural rather than textual, and each is the only thing that can see its
failure.** The payoff row's key is a BLANK rather than absent, so the claim is that the rendered
markup keeps exactly ONE `[table=`: a keyless line closes the card's table and every key below it
stops sharing a column with `Foraging`, which no `contains` can see. And the payoff rows are read
through the chapter's own `_payoff_values` scan rather than `Readout.detail_row_value`, because a hex
carrying two RAISED deposits emits two rows keyed `" "` and the shared reader answers with the first.

**Three gotchas cost a run each, all of them harness rather than feature:**

- **`h` is untyped, so every local taken off it needs an annotation.** Six `var x := h._hud…` lines
  failed to compile with `Cannot infer the type of "x"`, which takes the whole chapter down at LOAD
  and reports as `did not load`.
- **`Readout.verdict_text` includes the severity DOT**, the dot being a Label of the verdict row, so
  a sentence is asserted with `contains` and never `==`.
- **The readout's NOTE is uppercased by `_readout_unit_label`**, so the needle is the vocabulary's own
  word `.to_upper()` — `yields_text` does carry it, the note being a child of the row's own flow.

**A clean run is 446 frames / 2115 `PASS`, exit 0 — MEASURED windowed on this tree.** ⛔ **The
`--headless` run exits 1 here and that is the dummy renderer, not this chapter**: `button_faces`
skips two pixel probes for want of a renderer and falls 8 short of its own floor, which is that
harness's documented headless behaviour. Judge this harness windowed.

### The floor the sim discards, discarded here too (issue #650)

One frame and nine checkpoints appended LAST in `chapters/workings.gd`, before it hands the hex back
bare, so no earlier state moves. The behaviour is `extraction-workings.md`'s — "AND THE CREW'S HALF IS
DISCARDED WHERE THE GROUND NEVER RENEWS"; what belongs here is the shape of the drive.

**THE FIXTURE'S STOCK IS THE WHOLE DESIGN.** `_worked_down_quarry` sits at 700 of 2200, which is
BETWEEN `extraction:quarry`'s own floor (`0.15 × 2200` = 330) and the sheet's omitted-token default
(`0.5 × 2200` = 1100) — the one band of stock where the discarded floor changes an answer instead of
losing a `max` it was never going to win. A quarry at full stock composes a plausible number either
way, which is why the existing `workings_extraction_sheet` could not see this: it stands on
**gathering**, whose 0.85 rung floor beats the 0.5 default already, so the `max` is unchanged there
and that state passes with the defect restored.

**THE ROOM IS ASSERTED AGAINST THE PUBLISHED `reachable`, NEVER AGAINST A SECOND SUBTRACTION.** Rock's
curve is all zeros, so `room_next_turn` reduces to `stock − rung floor × capacity`, which IS
`extraction::deposit_reachable` at a crew that named no floor — so the fixture states 370 on the wire
and the claim is that the client's composition arrives at the same figure from the other end. A claim
recomposing that subtraction in the chapter could only agree with itself.

**THE CREW IS READ BACK, AND THAT IS WHAT MAKES THE TAKE CLAIM POSSIBLE AT ALL.** Composed at the
default the cap was ZERO, so `clamp_deposit_count` clamped the band's three diggers away and the take
went blank — a take asserted at an assumed crew would have failed for the wrong reason. The band
fixture staffs three so the sheet SEEDS there rather than at the `WORKER_STEP` floor.

**THE NARROWNESS CLAIMS ARE A PAIR ON THE RENEWING SCATTER, both directions** — the rung's 0.85
winning at the default, and a dial of 0.90 winning over the rung. Either alone passes on a
`composed_floor` that has stopped taking a maximum at all, which is the over-correction the condition
is one keystroke away from.

**Sabotage-verified** by restoring the unconditional `max`: exactly **five** claims fail and the
failure text is the defect in its own words — `composes at the rung's floor alone, never 0.50 (0.50)`,
`room … (0.0 of 370.0)`, `169 cutters (0)`, `3 diggers … (0)` and an empty take. The precondition and
both renewing claims correctly stay green, which is the decomposition: the condition and the maximum
are independent, so a defect in one leaves the other's claims standing.


## A band changes hands — one frame, seven claims (`chapters/event_dock.gd`)

`event_dock_band_changed_hands`, appended LAST in that chapter before it frees its panel, so no
earlier state moves and the chapter still hands the HUD back where it found it. The behaviour is
`event-dock.md`'s; what belongs here is the shape of the drive. `EXPECTED_CHECKPOINTS` 195 → **203**,
RE-MEASURED by raising the const to an impossible number and reading `reached` back — frames count
too, so the eight is seven claims plus the one `_save`.

**RENDERED AT THE ALERTS-ONLY FLOOR, which is `event_dock_band_founded`'s own idiom**: a frame taken
at the default floor would show a row `notable` admits anyway and prove nothing about the rung. The
DEFAULT floor is then asked PNG-LESS on the same ingest, and that is where the reported defect lives
— the kind was missing from `RUNG_BY_KIND`, so it took `RUNG_ROUTINE` and was filtered away for
every player on default settings. Both floor claims read `_visible_events()` rather than the drawn
bar, so they are about the FLOOR and not about which surface happens to be open; the rung itself is
read off the accumulator, a row drawn at the wrong importance looking perfectly right in a frame
whose floor admits everything.

**THE TWO SIDES ARE TWO INGESTS, NEVER ONE FIXTURE.** The feed is per-faction on the wire, so a
frame carrying `side=lost` and `side=gained` together is a frame no server sends — those rows are
what the two PLAYERS see. The gaining ingest sets `HANDOVER_BAND_LABELS` and the losing one CLEARS
them, which is the honest staging of each seat: the gaining faction's roster now holds the band, and
the losing faction's does not, so the sim's own `Band 4` standing on that half is the correct
reading rather than a missed substitution. Both labels are spelled out as chapter constants in the
sim's own shapes (`systems::population::push_band_changed_hands_events`), the
`_assert_horizon_floor_is_the_whole_trip` rule: an expectation recomposed through `HudEventVocab`
could only agree with itself. **The band labels are cleared on the way out**, as the existing
band-label trio clears them, or every later state inherits a roster name.

**THE EMPTY DETAIL COLUMN NEEDS ITS VACUITY CONTROL.** `detail_phrase` answering `""` is also what a
walk that had stopped running answers, so the same line with one extra token (`warriors=3`) is
driven beside it and must still render `Warriors 3`.

**Sabotage-verified** by deleting the `RUNG_BY_KIND` row: **exactly four** claims fail — the rung
(`got routine`), both floor claims and the losing side's — while the band-name join, the empty
detail and its control correctly stay green, which is the decomposition: the naming rule and the
prose walk are different layers and neither stands in for the rung. `EXIT=1`, 2169 `PASS`. Restored:
`EXIT=0`, **2173 `PASS`**, 0 `FAIL` — identical to the run before the sabotage.

## A far herd is an ordinary hunt: the expedition sheet's states are retired, and the far sheets carry the party section

`docs/plan_civilization_steps.md` §One work party — the herd sheet's hunting-EXPEDITION branch and the
forage sheet's range refusal are gone (`labor-ui.md` → "A FAR SOURCE IS AN ORDINARY SHEET"), and every
state that existed to render them is retired with them rather than re-described: a frame keeping a
retired state's name under a different picture is how a reader comes to trust a claim nobody makes.

**Retired from `chapters/hunt.gd`** — `herd_hunt_expedition` and its trip-readout claims, the six
`herd_hunt_forecast_*` raid states, `herd_hunt_expedition_automax`, the boar-raid set
(`herd_hunt_boar_raid` / `_max_useful` / `_raid_travel` / `_no_surplus` / `_eradicate`),
`herd_hunt_labor_bound` / `_deplete`, `herd_hunt_pelts_raid`, the empty-raid pair
(`herd_hunt_party_cannot_kill`, `herd_hunt_horizon_travel`) and every helper only they called. The
Wild Aurochs terms those helpers declared survive, because the sub-one, spear-short and retreat blocks
still read them. **From `chapters/band_expedition.gd`** — `expedition_launch_policy` / `_sustain`,
which rendered the Parties footer's retired hunt launch.

**`herd_hunt_far_party` is the screen Ray opens first**: a Wild Boar 8 hexes out from a band whose
apron is 2 (`_far_boar_band`, at the shipped one tile a turn), composed at `FAR_PARTY_HUNTERS` (2)
against a caravan reply the fixture herd AUTHORS (`ForecastFx.WORK_PARTY_FORECAST_KEY`).

⛔ **EVERY AUTHORED FIGURE IS ONE THE GAME CAN PRODUCE**, because these frames are what Ray looks at:
a 6-tile walk is 6 turns each way at `band_move_tiles_per_turn` 1; the first load lands no sooner than
the walk out, a pack's fill and the walk home (turn 19); the mean on the road cannot exceed the crew;
and the rate home sits below what the crew takes at the source. The first cut read *"3 turns out"* and
*"first load home in 5 turns"*, which no shipped config can produce. `food_forage_far_party`'s reply
is held to the same rule (19 tiles / 19 turns, one harvester, first load at 42). Its claims:

| claim | what only IT can say |
|---|---|
| the commit is `Hunt Here` and live | the sheet commits `assign_labor`, not a raid |
| no `Detach a party` / `Away ` on the sheet | the retired expedition sheet's words did not survive under the ordinary one |
| the section's ONE line, by EQUALITY through the shipped formats | `6 tiles away · first load home in 19 turns` — and NO rate line |
| no rot bullet in the PER TURN box | a walk nothing rots on draws none |
| the PER TURN food headline EQUALS the reply's `rate_home` | one food number per source: the sheet promises the `netRateHome` the committed row prints |
| …with no `now → after` | a steady rate home has no walk to the floor|
| the caption reads `ONCE RUNNING · PER TURN`, with no likely-take suffix | the caption fits the number shown — `next turn` a far party delivers nothing |
| no retired eating text ANYWHERE on the sheet (`RETIRED_EATING_NEEDLES`, every label, not just the section) | the eat-first rule's lines — `Party ate`, `Needs … food a turn from home`, the eats-everything reasons, `don't eat`, `unsupplied`, `deficit` — did not survive the rule's retirement |
| (on `herd_hunt_band_near` / `food_forage_band_near`) the caption still begins `NEXT TURN` | inside the apron the caption is untouched |
| (PNG-less, on `herd_hunt_band_far`) `_with_home_rate` is the identity on an empty view and on a no-party reply | inside the apron nothing changes |
| the recorded ASK carries the stepper's crew and `source_kind: hunt` | the section is priced at the crew being composed — the fixture's reply ignores the crew, so the rendered lines cannot say this |
| the section speaks no `trip` / `turns away` / `Send` | the standing-assignment register |
| the producer's edges (PNG-less, `work_party_section_lines`) | a road covering the run is the no-walk line alone; a one-tile walk with a one-turn first load reads singular; no first load is the distance alone |
| the section mounts | the liveness companion to the two absences below |
| the far spine EQUALS the local hunt's | the far sheet is the same sheet plus a section, never a second grammar |

**`herd_hunt_far_party_spoils` (#706)** follows `herd_hunt_far_party_small`: the far boar with a
reply whose whole carried take rots (`rate_home` 0, `spoiled_rate_home` 0.08). Claims: the PER TURN
box's rot bullet (`HudWidgets.WORK_PARTY_ROT_META`, read by `Readout.work_party_rot`) is
`HudWorkVocab.ROT_ALL_TEXT` at `VERDICT_SLOW`, and the WORK PARTY section stays one line. The partial
register is `food_forage_far_party`'s. The compose sheet keeps the taller state's height into
`herd_hunt_band_near`, so that frame's sheet bottom edge moved when this state was inserted.

**`herd_hunt_far_party_small` is Ray's playtest case, re-staged for the model that ships**: three
hunters (`SMALL_PARTY_*`) on a thin boar take, 4 hexes out from an apron of 2. Under the retired
eat-first rule this frame was a party eating its whole catch, with a DANGER deficit line; the band now
feeds its party through its ordinary consumption and the whole take walks home
(`.claude/rules/core_sim/work-party.md` → "RETIRED: an eat-first rule"), so it is a small, slow
caravan. Its reply is one the game can produce: `rate_home` 0.17, a 2-tile / 2-turn walk, `0.6` on
the road (one hunter), and a first load at turn 8 — a 2-turn walk out, about 4 turns to fill one
3-boar pack, a 2-turn walk home. Its claims:

| claim | what only IT can say |
|---|---|
| the section's one line by EQUALITY: the distance and the first load | the small caravan reads as an ordinary one |
| no retired eating text ANYWHERE on the rendered sheet | this is the frame the eat-first rule told Ray his party was starving on — a retired line surviving anywhere on it is exactly the failure |
| the ask carries the three hunters | the frame is priced at Ray's crew |
| the headline is `0.17` under `ONCE RUNNING · PER TURN` | the headline is the whole catch arriving home, the committed row's figure |

**`food_forage_far_party` carries the PARTIAL rot register** (#706): its patch reply rots 0.05 a turn
of the take on the walk, so the PER TURN box shows `0.05 food a turn rots on the way home` as an amber
bullet under the `0.12` headline (`ROT_RATE_FORMAT`, `VERDICT_SLOW`).

**The absences ride the two-band pair**: `herd_hunt_band_near` (the band on the herd, inside its
apron) mounts NO section, and `herd_hunt_band_far` (a far band whose herd authors no reply — the sim's
`posts_a_party: false`) mounts none either while still committing `Hunt Here`.

**`chapters/sight_fog.gd`'s `food_forage_out_of_range` IS `food_forage_far_party` now** — the same far
band and tile, re-aimed from the refusal to the party section: the commit is live, the retired
refusal's words are absent, and the section's one line matches the tile's authored reply, and its PER TURN food headline reads the
reply's rate home under the
`ONCE RUNNING · PER TURN` caption.
`food_forage_band_far` keeps its frame as the unauthored twin. **The deposit refusal went the same
way**: `chapters/workings.gd`'s `workings_out_of_range` is `workings_far_party` /
`workings_far_party_stone` now — the far wood and stone sheets mount the section, their headline reads
the reply's rate home in the working's MATERIAL, and the retired sentence is asserted absent.
`ForecastFx.work_party_answer` reads an extract ask's authored reply off the `deposits` row matching
the ask's `(x, y, material)`.

**`chapters/forecast_seam.gd` asks the WORK PARTY's question now.** Its world-boundary and
failure-class guards are about the seam's bookkeeping, not about any one question, and were made on
the hunting raid's; the plateau-direction guard (`expedition_useful_cap`) is retired with the cap it
tested. `EXPECTED_CHECKPOINTS` 16 → 14.

**Checkpoints**: `hunt.gd` 374 → 338 → **346** (the small-caravan frame and its claims), `band_expedition.gd` 127 → 125 → **119** (126 since #732's carry states, above), `sight_fog.gd` 14 →
**19**, `forecast_seam.gd` 16 → **14** — each RE-MEASURED off the harness's own `reached N` rather than
subtracted.

**Sabotage-verified on three disjoint mutations**, each restored:

- `_is_past_apron` answering `false` → **EXIT=1, exactly 4 failures** — both webs' section-equality
  claims, the crew-priced ask and the section-mounts liveness; every absence claim stays green, which
  is the pairing working.
- the far herd's ask priced at `WORKER_STEP` instead of the stepper → exactly the crew claim fails,
  the section's lines still passing (the fixture reply ignores the crew, which is why the ask is
  recorded);
- the forage commit re-gated on `_mount_work_range_refusal` → exactly the far patch's live-commit claim
  fails;
- `_with_home_rate` returning the model unchanged → **EXIT=1, exactly 3 failures**: both webs' headline
  claims (the far boar reading `0.12 → 0.00` against `0.08`, the far patch `0.32` against `0.12`) and the
  no-transition claim; the identity claim stays green;
- the caption forced back to the default past the apron → **EXIT=1, exactly 2 failures**, both webs'
  caption claims reading `NEXT TURN`; the two inside-the-apron caption claims stay green;
- a retired `They eat everything they catch` label mounted on the sheet OUTSIDE the party section →
  **EXIT=1, exactly 2 failures**: the whole-sheet eating claims on `herd_hunt_far_party` and
  `herd_hunt_far_party_small`; every section-equality claim stays green, which is why the claim reads
  every label rather than the section.

**A clean run is 445 frames / 2324 `PASS`, exit 0 — RE-MEASURED windowed** on the band-verbs branch
merged with the work party, not summed from either side.


## `chapters/crew_cap_parity.gd` — RETIRED with the crew stepper (#871)

The chapter proved the compose sheet's `+` and the Work row's `+` read one ceiling. Neither `+` exists
on a staffed source any more: the crew is the sim's, the row draws a read-only number, and the sheet's
only crew control is the Max stepper, bounded by the band's working-age people. The file and its
`CHAPTERS` entry are gone, and with them `SourceForecast.source_worker_cap_state`, `_composed_standing_row`
and the row's `can_add`. The idle-count fixtures the chapter forced into agreement
(`working_age` minus the rows) stay corrected.

## The crew bar on the compose sheets (`chapters/forage_accounts.gd`, `hunt.gd`, `workings.gd`)

The behaviour is `labor-ui.md` → "STAFFED SOURCES ON THE COMPOSE SHEETS". The forage chapter keeps two
frames, `forage_crew_split_sheet` (Max 3) and `forage_crew_split_sheet_stepped` (Max 2); the hunt chapter
`herd_crew_split_sheet`; the workings chapter four claims inside `_crew_curve_states`.

- **The patch authors its curve with a different `keep_hands` at every crew** (half a hand per worker), so
  a sheet reading the wrong row lands on a figure the claims name. The sheet is staged on a band that works
  NO patch, because a worked source states the snapshot row's own split and ignores the curve.
- **The Max is set on the OPEN sheet.** A close resets the composition, which is how the first cut read a
  Max of none at every step.
- The claims: the bar counts the staffed crew; its keepers are the curve row's `keep_hands` at that crew in
  whole people (`2 keep it up`, then `1 keep it up`); the hover begins with those words; and with the curve
  in flight no keeper is drawn.
- **The finders are shared.** `Readout.crew_split_marks` (`readouts.gd`) serves all three chapters, and it
  skips a bar whose ANCESTOR is queued for deletion (`_is_being_freed`): a rebuild `queue_free`s the previous
  generation's root, leaving its bar un-flagged and in the tree until the frame ends, and a node-only check
  read the generation that had just been replaced.

### The new controls' frames and claims

- `forage_unstaffed` / `herd_hunt_unstaffed`: a source the band does not work, with no Max. The commit is
  live (the sim staffs it) and the Max stepper reads `No max`.
- `herd_hunt_max_set`: the same sheet capped at `HUNT_MAX_FRAME_CAP`. The stepper reads the number, the
  staffed crew is held to it, and `Lower the max` is live.
- `herd_hunt_short_of_spears`: the gear line. Three states, the last two being what the line must NOT
  fire on: four spears in a pool of twenty-six (`Only 4 have spears — bare hands can't bring down a Wild
  Aurochs, so M more stay home`, crew 4), a fully armed band at a herd-bound plateau (no line), and a pen
  (no line; the sim answers `armed_crew == max_workers` there).
- `herd_hunt_unassign` / `forage_unassign`: a source the band works offers `Stop working here`, live, and
  KEEPS its rung control (the crew is the sim's, so a worked source always has a rung to take it to).
- `compose_reopen_reseeds`: a Max set on the open sheet is on screen, the crew beside it stays the sim's, and
  a reopen seeds the Max from the band's row (none).
- **`Readout.stepper_value` is the sheet's crew number, not a stepper.** It is found by
  `Q.find_live_meta_node`, which skips a subtree `queue_free` has flagged. `Readout.max_stepper_value` /
  `max_stepper_text` read the Max; `Readout.COMPOSE_STEPPERS_PER_SHEET` is the Max stepper, one per sheet.
- **A chapter that wants the forecast crew stages a band that works NO source.** A worked source states the
  snapshot row's crew and ignores the forecast (`herd_graze_pen.gd` `_band_without_hunt_rows`).
- **The retired pills' arithmetic is still pinned.** `Readout.crew_target_count(h._hud._drawercompose,
  Readout.TARGET_CLEAR | TARGET_HOLD)` reads the chart model's `crew_to_clear` / `crew_to_hold` through
  `DrawerComposeController.chart_crew_target`, so the engagement-aware and curve-aware targets stay asserted
  against the sim's own arithmetic. The pills' face, disabled state and press are not asserted: they are gone.
- **Fixtures carry the staffing.** The reference band's forage and hunt rows and the cultivating band's row
  state `max_workers`, `hold_crew`, `reach_crew`, `keepers_staffed` / `kitted_staffed` / `bare_staffed` and
  `useful_crew`, as the decoder would.
- `EXPECTED_CHECKPOINTS`: forage_crop **69**, forage_accounts **228**, selective_gather **81**,
  button_faces **5** (the pill half is gone; the policy rung's disabled-face probe stays).

## A rung slipping, beside its loss (`chapters/event_dock.gd`)

One frame and eight claims, appended last in the chapter: `event_dock_rung_slipping`, read at the
Routine floor. The behaviour is `event-dock.md` → "`slipping` is ROUTINE, and its loss is the
Alert".

- Two slips: the sim's shipped detail with no `band=`, and one carrying `band=5`.
- One loss: `status=feral reason=untended`.
- The claims:
  - the slip resolves to Routine and its row draws `▾`;
  - exactly one Work-tab link exists, and it is band 5's;
  - the loss is Alert and draws `⚠`;
  - the slip's detail reads `slipping` on the drawn row, with no `Progress` / `X` token, and the
    loss's reads `feral`;
  - a `trimmed` line still shows its tile, so the hiding stays scoped.
- `EXPECTED_CHECKPOINTS` **229**, re-measured.

**Sabotage-verified**: the slip at Alert with `⚠` fails two claims, and dropping it from the
work-link set fails the link claim. Dropping the status scoping fails both detail claims.

**A clean run is 467 frames / 2511 `PASS`, exit 0 — RE-MEASURED windowed.**

## `chapters/opening_card.gd` — the Telling's opening card, and its hand-off

Three frames and 32 checkpoints (`EXPECTED_CHECKPOINTS` **32**, read back off the run), appended
LAST in `CHAPTERS`. The behaviour is `starting-loadout.md` → "THE OPENING CARD"; what belongs here
is the shape of the drive.

- **Every block starts on a WORLD BOUNDARY** (`Hud.reset_world_state`), because that is the only
  thing that re-arms a once-per-world card. A reset also clears the outfitting card's catalogues and
  the Telling's book, which every earlier chapter relies on — that is why the chapter is last, and it
  ends on a boundary too. Each block re-pushes the equipment config and the campaign section after
  its reset.
- **The first block pushes the two inputs in `Main`'s order with no frame between** —
  `update_band_alerts` (the window) and then `ingest_command_events` (the beats). That is the order a
  real opening frame arrives in, and the one a decision taken where either lands gets wrong. The
  scrim-click block pushes the beats first, and the late block a whole snapshot late.
- **The two lines are the sim's own prose**, `beat_definitions.json`'s mythic wording at the
  fixture's band size, spelled out as chapter constants. A tick-3 beat and a tick-0 row of another
  kind ride the same ingest, and both must stay off the card.
- **The button and the scrim are pressed with real pointer input**, press and release with no frame
  between. The scrim point is derived from the card's own rect and asserted outside it. ESC is
  asserted through `Main.escape_claimant` with the HUD's own `is_opening_card_open`, then driven
  through `dismiss_opening_card`, the name `Main` calls.

| frame | what only IT can say |
|---|---|
| `opening_card` | the two opening lines as prose on the fork's card, one `Choose what we carry` button, the outfitting card at its pill behind the scrim |
| `opening_card_handoff` | the button opened the opening band's outfitting card |
| `opening_card_late` | a story arriving a snapshot after the window raises the card over the outfitting card, put away to its pill |

**Sabotage-verified** by making the hand-off do nothing and dropping the once-per-world flag: exactly
**five** claims fail — the three hand-offs (button, scrim, ESC), the late block's hand-back, and the
re-sent opening raising the card again. `EXIT=1`.

**A clean run is 470 frames / 2540 `PASS`, exit 0 — MEASURED windowed on this tree.**
`band_panel_preview` 1518 `PASS`, exit 0, on the same tree.

## The band's standing toward its people's heart (`chapters/band_expedition.gd`, issue #284)

Two frames and twelve assertions, appended after the carry states (`_heart_states`). The behaviour is
`band-city-panel.md` → "THE PEOPLE BLOCK ENDS ON THE BAND'S STANDING TOWARD ITS PEOPLE'S HEART".

- **`band_heart_draining`** — a heart band at bond 0.45, last seen 3 turns ago: the Bond line by
  EQUALITY and no out-of-touch line.
- **`band_heart_cut_off`** — a cut-off band at grievance 0.42 of 1.00: both amber lines by equality,
  the drifting line's ink, and no Bond meter in their place.
- **The paired negatives, PNG-less**: a LONE heart (bond 1.0), an unjudged band or party
  (`false / 0 / -1`) and a foreign REDACTED row (`false / 0 / 0`, the schema defaults — the case a gate
  keyed on the contact sentinel draws as a zero Bond) draw no row — without them "the row is drawn" passes on a block that draws it for
  every band — and a cut-off band never tied reads `never seen` with no drifting line at 0 grievance.
- **The block sets the labor model's turn to 40 and hands the walk's turn back**, so every contact
  turn is one a server can send (the walk's own turn is 0, and `turn − ago` would be negative).
- Two vocabulary claims ride the block: `band_broke_away` is Alert and `lost_touch` is Notable.

`EXPECTED_CHECKPOINTS` **154**, re-measured by raising the const to an impossible number and
reading `reached 154 checkpoints` back (the chapter also carries main's `_ancestors_states`). **A clean
run on the merged tree is 491 frames / 2707 `PASS` / 0 `FAIL`, exit 0.**

## The bench queue and the suggestions (`chapters/crafting_bench.gd`, issue #776)

Two frames appended LAST in the chapter — `crafting_queue_suggestions` and
`crafting_suggestion_picker` — and 26 claims; the behaviour and each claim's pairing are
`crafting-panel.md`'s. **`crafting_bench`'s `EXPECTED_CHECKPOINTS` moved 187 → 218, RE-MEASURED**: the
const was raised to an impossible number, the run read back `reached 218 checkpoints`, and 218 was
set. **Run totals on this tree: 2653 `PASS` / 0 `FAIL` / 482 frames, exit 0 (2662 / 0 / 483 after the short-head follow-up).**

**EVERY STATE BUILT ON `_crafting_band()` MOVED IN CONTENT, NONE IN COUNT.** The running bench now
publishes its one-order queue (`orders[0]`, `1/2`), so the well carries the head's `Made` stepper, the
progress line lost its `· 1 finished` clause (that count's one home is the stepper's `made/count`
face), the running Baskets row's Make reads live `Make` rather than the retired spent *On the bench*,
and the idle bench's crew `+` is live (the crew stays with the bench across orders).

⛔ **A HEAD ROW UNDER THE WELL FAILED `crafting_panel_band_dock_collapsed`'s FIT PRECONDITION**, which
is why the well is the head's row: with every order — head included — drawn as a row, the one-order
reference bench grew ~26px and that state's ledger, which fits its room with under 20px to spare,
began scrolling. Measured by the run (`FAIL — precondition: the collapsed BOTTOM-dock ledger fits
inside its room`), not estimated.

**The bench-wide crew stepper and its harness helpers are gone** (#873): the order rows' count steppers are
reached by `ORDER_DECREMENT_META` / `ORDER_INCREMENT_META` valued the order index, never by face.

**THE SHORT-HEAD FOLLOW-UP added one frame and nine claims** — `crafting_queue_short_head`
(`_short_head_state`, after the queue state): the well follows `BenchState.worked`, the skipped head
is a `WAITING` queue row with its tinted reason, and the head row's `+`/✕ send `order 0` while the
well's send `order 1`. Every fixture bench now carries `worked` and every order `blocked_reason` /
`blocked_severity`. **`EXPECTED_CHECKPOINTS` moved 218 → 228, RE-MEASURED** the same way (the run read
back `reached 228`); the PR #784 review's pausing-raise pair (a WAITING order's ↑ claims no pause) took it to 230 and the run to 2664 `PASS` / 0 `FAIL` / 483 frames.

## `chapters/migration_mode.gd` — the Move camp box (`docs/plan_roaming_bands.md`, #797)

Appended LAST in `CHAPTERS`, so no existing frame moves. Four frames — `herd_follow_unchecked`,
`herd_follow_checked`, `herd_follow_resident`, `herd_follow_reopened` — and `EXPECTED_CHECKPOINTS` 17
(frames count). The band stands 8 tiles from the herd with an apron of 2, so the WORK PARTY section is
mounted and the box can be measured ABOVE it on the rendered layout (`global_rect` y), not assumed from
build order. The claims are a set: the box exists on a migratory herd only (the resident frame is its
control), worded exactly, unchecked by default, with its one dim line; a ticked commit sends ONE hunt
line ending in the bare `follow` (`MAIN_SCRIPT.FOLLOW_TOKEN`) and an unticked one sends none; reopening a
followed row seeds the box checked and the herd card's worked line reads `moving with the herd`. The
commit line is captured off the real `assign_labor_requested` signal, and **each state clears the
pending overlay first**: a commit leaves its optimistic row behind and the sheet seeds from the
pending-aware map, so the previous state's `follow` would seed the next. The Work-tab row's frames and
claims are `harness-band-panel.md`'s.

## `chapters/crafting_bench.gd` — the auto-craft frames (issue #779)

Three frames and thirteen claims, appended LAST in the chapter (`_auto_craft_states`), so no earlier frame moves; `EXPECTED_CHECKPOINTS` 241 -> **258**, RE-MEASURED by raising the const and reading `reached` back. The behaviour is `crafting-panel.md` -> "AUTO-CRAFT".

- `crafting_auto_waiting` -- an auto head short of bone: the `AUTO` tag on the well title, the Skip link under the red blocked line, the switch ON. PNG-less beside it: a REAL press on the switch sends `bench_auto <f> <band> off` and on Skip `bench_auto_skip <f> <band>` (asserted on the command LINE through `Main.format_bench_auto*`), and the negatives that make the pair mean something -- a waiting head the PLAYER queued gets no Skip/tag, and Auto OFF hides Skip even on an auto-tagged head while the switch reads OFF.
- `crafting_auto_working` -- an auto order being worked, the clubs suggestion in `auto_skipped`: its note by equality (`Auto skipped — back when bone is in`), no red shortfall line, Queue live, no Skip. PNG-less: the same item with nothing short reads the free-bench line, and a queued auto order on a queue ROW wears the tag.
- `crafting_auto_idle` -- Auto on over an idle bench reads `Auto: nothing to make.` and not the Make-a-row prompt.
- `crafting_auto_wait_idle` / `crafting_auto_wait_note` -- `auto_wait_reason` as the idle sub line (`Auto: <reason>.`) and as the dim note under a bench with orders; an empty reason falls back / draws no note.
- `crafting_every_hand` -- an uncrewed order's long neutral `blocked_reason` renders on its row, whole on the tooltip.

- `crafting_build_queue_suggestion` (`_build_queue_suggestion_states`, after the auto frames) -- a declared-build suggestion reading `2 builders, for (12, 7)` (`1 builder, for (12, 7)` at one), the label being the build's own site name with no position (`HudWorkVocab.build_site_subject`). PNG-less beside it: a Sled short for a take AND a declared build keeps `3 hunters without`.

## `chapters/migration_mode.gd` — the need sheet (issue #798)

The ticked box now swaps the sheet: frame `herd_need_checked` (it replaced `herd_follow_checked`)
asserts the `When the band needs meat` block is mounted, `Readout.stepper_count` is 0, and no yield box
renders, and the commit line is asserted to carry `0 follow` (the zero-count token, then the bare
`follow` last). The other three frames and their claims are unchanged, which is also the claim that an
un-ticked sheet is the ordinary hunt sheet. The band states a `hunt_meals` row (2 animals' worth of food less half an animal) and the herd the
matching `keeping`; the chapter's sender authors the crew-take curve (0.5 animals a hunter, flat at 3.0,
plateau 6) because the stock boar curve is room-bound at 0.07 animals and cannot reach a meal. The frame
asserts the block reads `Sends 4 from its other work` (the first row reaching 2 animals, read off the
authored rows, not the function under test) and that 4 is below the useful crew (6). Six PNG-less claims
drive `SourceForecast.hunt_need_crew`: smallest reaching row, cap at useful, a meal no row reaches, no meal
for the class, a sub-animal meal asking one, and an unbounded useful crew passing through.
`EXPECTED_CHECKPOINTS` is 31.

## `chapters/station.gd` — the stationed party (issue #774)

Appended LAST in `CHAPTERS`, so no existing frame moves; it hands the reference band back. Six frames
(`station_peoples`, `station_parties`, `station_party_detail`, `station_sheet`, `station_sheet_people`,
`station_event_dock`); `EXPECTED_CHECKPOINTS` is the floor in the chapter. The behaviour is
`band-city-panel.md` -> "STATION PEOPLE" and `event-dock.md`'s `host=` bullet.

- **The sheet is opened through the roster's own link**, never by calling the verb: the link is the only
  way in, and the stepper is raised through its real `+`. The send is asserted on the command LINE
  through `Main.format_station_expedition` by equality.
- **The Peoples frame is four rows on purpose** — stationed, walking, offered, parked — because each row
  is the others' control: `Stationed` link on two rows with only one `stationed` word, an enabled link on
  exactly one, a greyed one on the parked tie.
- **Hosts are named only by their tie** (`subject_name`) for the stationed, offered and parked rows and
  by the roster for the walking one, so both labelling tiers are exercised, and no row or party row may
  carry the `FIXTURE_BAND_ID_OFFSET`-derived id.
- The dock block injects a real `EventDockPanel`, ingests the sim's own label shapes, and asserts the
  host swap, the Notable rung on the three involuntary endings and the Routine receipt on a recall.

## `chapters/fourth_rung.gd` -- a step the shipped ladder lacks (issue #175)

Appended LAST in `CHAPTERS`, so no earlier frame moves. Four frames (`fourth_rung_terrace_offered`,
`fourth_rung_terrace_part_built`, `fourth_rung_terrace_locked`, `fourth_rung_stud_offered`) and twelve claims
(`EXPECTED_CHECKPOINTS` 16, RE-MEASURED by a run). It pushes `RungFx.ladder_rungs(true)`, the
fixture catalog with `plant:terrace` (verb `terrace`, above the Farm) and `animal:stud` (verb `stud`,
above the Pen), then stands a Farm and a Pen beneath them. Nothing in `src/` names either step, so
every claim is evidence the generic `rung_quotes` path works: the `terrace` control is OFFERED beside a
DONE `sow`, it is named by the catalog's label, the source's ladder is `cultivate, sow, farm, terrace`, a
part-built Terrace draws its own tile-card row while an unstarted one draws none, and with the step's
knowledge unlearned no live control is offered (the sheet's teaching line names the catalog's
`unlock_knowledge`). The `stud` control is offered over a penned herd, which is `enclosed` by the
catalog's trait.

The fixture catalog states the five gate bools per rung from `intensification_ladder.json`, and gives
`terrace` and `stud` `requires_held_rung_below`. A patch holding only Tended is asserted NOT offered
Farm, and `RungGates.source_gates` is asserted to carry a gate for it. The unknown verbs wear
`FoodIcons.GENERIC_POLICY` (a plain mark) rather than no glyph.

The fixtures author the extra steps through `RungFx`'s `extra_step` keys (`terrace_*` on a patch,
`stud_*` on a herd, `can_terrace` on a composition entry). The chapter hands the shipped catalog back.

## `fixtures_rung.gd` authors the old flat keys and stamps the generic quotes

Fixtures keep stating the two shipped webs with their authoring keys (`is_cultivated`, `domestication`,
`corral_yield`, `can_sow`, ...). Those keys are read ONLY in `fixtures_rung.gd`, where
`stamp_patch` / `stamp_herd` turn them into `rung_quotes`, `current_rung` and each composition entry's
quotes, self-enriching them from the fixture catalog. Nothing in `src/` reads them.

- **`ForageFx.floorify`, `band_panel_preview._floorify` and `map_preview._display_snapshot` stamp for
  you** (`stamp_source` / `stamp_snapshot`), so a fixture that reaches the HUD arrives with quotes.
- **A fixture mutated AFTER it was handed over must be re-stamped**: the quotes were derived from the
  flat keys at stamp time. A claim that failed with *the control reads running where it should read
  offered* was this, every time.
- **A bare herd dict must say it is a herd** (`species`, `husbandry_ceiling` or `body_mass`), or
  `stamp_source` classes it a patch and it has no verbs.
- **A row that authors `rung_quotes` and no flat key is left alone**, which is how a fixture stages a
  rung the shipped ladder lacks.

## `chapters/worked_land_ranch.gd` -- off-site Farm and the Ranch (issue #175)

Appended LAST in `CHAPTERS`. Four frames (`worked_land_needs_lesson`, `worked_land_sow_offered`,
`pen_below_ranch`, `pen_is_a_ranch`) and `EXPECTED_CHECKPOINTS` 28. The same off-site tile is staged twice,
differing only in the server's `site_refusal` (`needs_lesson` / `""`) and the lesson: the first offers no
work and names the lesson, the second opens the sheet headed `Raise a farm`, on the single-pick `Crop` row, with a `Sow farm`
commit that emits a forage assign carrying a crop and no Sow checkbox. A gathering site is the control (no crop forced). The pen pair is one herd
at one ring short of the Ranch tier and at it; the knowledge notes and the `status=tier` feed phrase are
asserted PNG-less.

The fixture catalog mirrors `core_sim/src/data/intensification_ladder.json` (Farm, Pen with `size_tiers`).
The generic-step proof sits one step beyond it: `plant:terrace` (verb `terrace`) and `animal:stud` (verb
`stud`) in `fourth_rung.gd`; the `farm` / `ranch` names that section used to stage are now shipped steps.

## `chapters/dealings.gd` — early diplomacy's client half (issue #233, slice C1)

**Appended LAST in `CHAPTERS`**, after `worked_land_ranch`, so no existing frame moves; it frees its panel, restores
the world (`reset_world_state`, `FactionNames.reset`) and hands the reference band back. `EXPECTED_CHECKPOINTS`
is the floor in the chapter. Every fixture is shaped as `dict/dealings.rs` writes it, and **every command
is asserted by EQUALITY through the real `Main` builder**: a payload can be perfectly good and be spelled
into a line the server's parser refuses (the same lines were also fed to `parse_command_line` once, in a
throwaway test, and all parse).

- **A GIFT TAKES NOTHING BACK** (`_gift_states`, frame `dealings_gift_rows`): an incoming gift reads
  `They send 7.0 food as a gift` with Accept / Refuse and no Counter, its Accept sends the bare
  `answer_dealing 0 18 accept` and opens no sheet, the band's own gift reads `You gave 2.0 hide` awaiting
  their answer, and, as the pair, an incoming offer's Accept still opens the return sheet.
- **A TRADE PARTY IS THE TRADE TAB'S, END TO END** (`_road_states`, frames `dealings_road` and
  `dealings_road_waiting`). The chapter stages five parties of the home band (`_parties`): a shipment
  standing in Brackwater's camp (the party of the pending offer we sent and of the reply addressed to us),
  one heading out, one coming home, an **envoy** and a **scout**. Claims: the Parties head reads
  `2 out · 5 workers` (the envoy and the scout) and its badge `2`, no shipment's band is named there, the
  envoy reads `Waiting on an answer` and the scout `Awaiting orders`; the full set of five stays in
  `band_parties` and the Workforce `away` clause; `On the road` sits between `Waiting on an answer` and
  `This turn` with two rows (heading out, coming home) and not the camped party; each carries `Jump to
  party` and `Recall`, as do the offer row and the reply row (the reply beside `Take it` / `Reject it`,
  the offer row still two lines of copy); the offer addressed to us has no party links; pressing `Jump to
  party` focuses that party's tile. A dealings-only frame withdrawing the offer and reply moves the party
  onto a third road row in the SAME scroll, reading `Waiting on an answer`; restoring them takes it off
  again; with no trade party at all the section is not drawn. The chapter's `EXPECTED_CHECKPOINTS` was
  re-measured. The offer and the reply are between the same two bands but each names its own
  camped party by `party_band`, and a claim asserts each row's links reach its own party.
- **THE DEALINGS TAB IS GONE; THE CHAPTER KEEPS ITS NAME.** What it walks is the merged Trade tab
  (`Waiting on an answer`, `This turn`, `History`, in one scroll) and the Peoples tab's treaty proposals.
  `dealings_tab` asserts the three sections in order, the one sanctioned scroll, no SHORT tier, the six
  TRADE rows (a treaty proposal is not among them) and the Trade badge counting the four trade items that
  wait on the band, hot. `dealings_reply` drives the reply row: an incoming reply reads `<band> would give
  back <return> for your <cargo>` with `Take it` / `Reject it` and no counter, pressing them sends the
  bare `answer_dealing 0 16 accept` / `refuse` with their own receipts, and the outgoing one reads
  `Waiting for <band> to say yes to your <return>` with no action. `dealings_history` scrolls
  the tab to its foot and asserts every record of THIS band newest first (another band's is absent), the
  outcome words and inks, `gave … · got …` against `offered … for …` with an empty side left out, the
  same-people record read from both ends, and that a history-only frame refills the list in place (same
  scroll node, same offset, one more row). `dealings_tab_empty` is both empty states (`Nothing waiting`,
  `No trades yet`), each under its head, with the Trade badge gone. `dealings_peoples_treaty` is the
  treaty proposal on the Peoples tab: first on the tab, under `Waiting on an answer`, the same three
  actions, the Peoples badge counting it hot, and absent (the badge back to the tie count) once none
  waits. The feed block asserts the Notable set (`offered`, `accepted`, `refused`, `declined`,
  `expired`, `failed`, and a reply addressed to you) against the Routine one (`posted`, `withdrawn`,
  `settled`).
- **The gift setting is judged on the Trade tab** (`dealings_faction_page` asserts it is NOT on the
  faction page; `dealings_gift_setting` / `_off` assert it is the first row under the waiting head, labelled in the
  player's words, followed by the snapshot, with a hover that says what turning it on does, and that
  turning it off emits `set_accept_own_gifts 0 off`).
- **The dock is moved on purpose.** The harness's 1500px canvas clips the right dock, so the tab, the
  faction page and the orb are judged with the dock LEFT, and the sheets (which live in the tile drawer,
  covered by a left dock) with it RIGHT. `set_dock(SIDE_LEFT)` precedes everything: a panel built after
  another chapter inherits that chapter's persisted edge, and `set_dock` on the edge it already holds emits
  no reservation, so the HUD would not yield.
- **Seven states, five kinds plus the reply**: an offer addressed to the player, a proposal, a counter to the
  player's own proposal (the player is the shipper, so the legs swap seats), a treaty proposal carried by an
  envoy, an outgoing offer, and a reply in each direction. Each is the others' control: the assertions are that incoming sorts first, that an offer
  has no Counter, that the window is amber beside its number, that rows are two lines of copy, and that no
  row prints a raw id.
- **The answer sheet is driven through the row's own buttons and the picker's own `+`**, and ends in the
  composed command: `answer_dealing 0 11 accept food 3.000000`, a counter's `give … ask …` (give is the
  shipper's leg whoever speaks), and a treaty counter's `counter hospitality bundle give … ask …`. A sheet
  open on a dealing that has since lapsed closes itself.
- **Trade and scout** states pin the mode row's order (Gift, Offer, Propose), that Propose is greyed with its
  reason until a destination with a PUBLISHED standing link is picked and falls back to a gift when the row
  disappears, that an offer ends in ` offer` and a gift is the same line without it, the `propose_trade` line,
  and the scout's `strangers give pack food …` line beside the unchanged plain line.
- **The feed block** ingests the sim's own label and detail shapes for every status and asserts the rungs
  (an offer addressed to you and a breach against you are Notable; the player's own breach and every other
  status are Routine), that the sender band and the people are named by the tie's and the faction's published
  names, and that no detail leaks a token.
- **A section label is uppercased by its widget**, so the chapter matches needles case-insensitively (`_has`).

## `chapters/treaties.gd` — early diplomacy's second half (issue #233, slice C2)

**Appended after `dealings` in `CHAPTERS`**, reusing that chapter's fixtures (`DEALINGS.new()` for the home
band, ties and dealings; the same three peoples) and handing the reference band back like it.
`EXPECTED_CHECKPOINTS` is the floor in the chapter (re-measured by raising it and reading `reached`).
Frames and what only each can say:

| frame | claim |
|---|---|
| `treaties_peoples` | three people blocks ascending; `They: friendly` / `They: wary` (amber) / no `They:` at all for the people nobody reported on; the treaty in words; `End treaty` only where a treaty stands; the hospitality toggle in its three sources (treaty, override, default); `Their word` / `Our word` between the two; every block three lines of copy |
| `treaties_peoples_hover` | a **real engine tooltip** over a `They:` word, with the reasons in words, strongest first. The harness freezes `Engine.time_scale` at 0, and the tooltip delay is a scaled timer, so the chapter thaws the clock for the hover on a timer that ignores the scale (a plain timer would hang the run) and freezes it again |
| `treaties_end_confirm` / `_hospitality_breach_confirm` | the two confirms, each saying they will like you less and trust your word much less; confirming sends `end_treaty 0 1` / `set_hospitality 0 closed 1`; cancelling sends nothing; a plain flip asks nothing |
| `treaties_sheet_road` / `_road_filled` | the treaty sheet over a published standing link: Propose greyed with no term (the reason in amber beside it), a bundle that carries nothing greys it too, then `propose_treaty 0 <band> <dest> road_rights bundle give … ask …` |
| `treaties_sheet_envoy` / `_envoy_filled` | no road: the sheet names the band the envoy walks to, the party stepper, `send_envoy 0 <band> 2 <dest> road_rights hospitality` |
| `treaties_sheet_no_target` | no band of theirs known (Moorfolk's tie is parked): the send is greyed with its reason in amber |
| `treaties_sheet_remembered` | a people met only through a live remembered tie (`subject_faction`): a Peoples row, and the envoy goes to that band |
| `treaties_counter` / `_counter_bundle` | a treaty counter keeps the published terms ticked and adds a bundle: `answer_dealing 0 14 counter road_rights hospitality bundle … bundle …` |
| `treaties_envoy_party` | an envoy's Parties row (destination and terms), its hover, its `✉` mark, and **the six-tab bar fitting the strip** as the badges stand and with all five at two digits |

**Every command is asserted by EQUALITY through the real `Main` builder**, and the builders' refusals (no
terms, no destination, no party, no people, no state) are asserted too. **Fixture destinations differ in
`BandId` and entity**: the standing link's far end is the Brackwater tie, and the envoy people's band is
known only through a dealing.

## `chapters/tile_branches.gd` — the tile-sourced branches (monument and storage pit)

Appended LAST in `CHAPTERS`; six frames (`tile_branches_hidden` / `_rows` / `_site_greyed` /
`_crew_sheet` / `_step_card` / `_step_card_no_crew`) and `EXPECTED_CHECKPOINTS` 35. It transcribes both
shipped tile branches into one catalog and makes every claim per branch. It asserts the exact strings the
real builders make of the emitted payloads (`assign_labor 0 <band> tile belief 33 9 2`, `... food_stores
33 9 1`, `build raise 0 33 9`, `build dig 0 33 9`), each gate at the producer (`RungLadder.tile_track`)
per branch, and the dry-store stall as an amber aside on a still-open rung.

⛔ **A stale card is in the tree.** The road ladder's popup from earlier chapters still holds open rows
(`route:paved_road`), so the press helper filters rung rows by `<branch>:` — pressing "the first enabled
button" fires the road's. ⛔ **The map's belief lookup is pushed by hand** (`update_tile_beliefs`): the
chapter has no `MapView`, and a Work-tab row has no `tile_info`, so without it the site gate reads zero.


## The tile card's DOOR rows are asserted through `ui_preview/door_query.gd`

`DoorQ` (an all-`static` helper, preloaded by the chapters that need it) reads the markup `%TileDetail`
actually holds: `meta_for(hud, row_key, nth)` finds the door meta wrapping a row's key cell (`nth` for a
repeated key such as two `Road` rows), `press` emits the label's own `meta_clicked` with that meta,
`hover_text` drives `meta_hover_started` / `ended` and reads the tooltip, `washed(hud, wash_hex)` lists
the doors wearing a given `[cell bg=` wash, and `all_metas` counts the doors on the card. **A claim made
through it is about what is drawn and what a click does, never about the producer's own registry.**

- `chapters/tile_branches.gd`: the Sacred site / `Food stores` doors (no door before the lesson, a readout
  with the refusal on its hover, the exact crew line emitted after opening the sheet through the row),
  the hover wash, the ended -> started churn guard (zero markup writes), the selected wash and its removal
  on close, and the absence of the retired foot containers.
- `chapters/workings.gd` (`_assert_every_door_opens_its_sheet`): Foraging, Wood, Stone and two `Road`
  rows each open THEIR sheet / card (`ComposeState` kind + subject, the road card's index), readout rows
  carry no door meta and open nothing, and the card holds exactly five doors.
- `chapters/tile_panel.gd` (`tile_panel_standing`): the standing summary's facts on the Foraging row —
  the trailing worker figure with the `4` and the `⚠` in WARN ink, and the hover's text, note and tooltip. The door marks are read off the rendered row through `door_query.gd`'s `row_markup` / `mark_text` / `mark_tint` / `mark_in_column` / `assert_marks` (one workers image per door plus one per readout that states a crew, none on any other readout, the image in the third column), asserted in `tile_branches`, `tile_panel` and `workings`.

Sabotaged: an `open_door` arm that does nothing fails the Wood / Stone claims; a silenced
`door_selection_changed` fails every selected-wash claim.

## `chapters/band_orders.gd` -- the band-order sheets (#860)

Appended last in `CHAPTERS`. Frames `band_orders_stone_chief`, `_stone_yours`, `_wood_chief`,
`_wood_short`, `_food_below`, `_food_above`, `_fodder`, `_hunt_chief`, `_hunt_yours`. Every button is
found by its meta and pressed, and the line `Main.format_band_order` renders from the emitted payload
is compared with the grammar text. The fixtures reuse `chapters/workings.gd`'s deposits.

## `chapters/battles.gd` -- the battle panel and the cards below the event bar

Appended last in `CHAPTERS`, after `tribe_panel`. Frames `battle_mid`, `battle_regroup_pursue_off`,
`battle_surprised_tired`, `battles_below_event_bar`, `battle_settled` (`EXPECTED_CHECKPOINTS` counts
assertions plus frames). Fixtures are `tools/ui_preview/fixtures_battle.gd` (`BattleFx`): `battle(...)`
builds a battle at a camp with army 8 start / 6 standing, militia 6 / 1 and a pack of 9 / 5, and
`with_toe(band, armed_short, militia_short)` adds the army and militia `toe` rows (spears x5, bare hands x3;
bare hands x4).

The battle half asserts the header, one row per group, `Hold` primary, no `Retreat` on the militia, no
orders on the pack, the broken mark, the pursuit switch as a button, no outcome line while ongoing, and
that a settled battle keeps its panel after `update_battles([])` with the outcome stated and no orders
offered. The real-click command checks are `band_panel_preview`'s (`harness-band-panel.md`).

**`_under_event_bar`** stands up a REAL top-docked `EventDockPanel` with rows (published to the HUD as an
overlay the way `Main` does) and opens the battle panel and the order of battle together under it: each
card's top is asserted at or below the bar's bottom edge (`battles_below_event_bar`). The order of battle is
stacked under the battle panel (asserted: both visible, rects do not intersect).

**The cards are asserted to cover nothing else** (`_assert_clear_of_hud`): inside `Hud.center_room`
horizontally, clear of both dock regions, with an opaque ground.

`chapters/order_of_battle.gd` renders the two surfaces of #981 and asserts the commands by equality through `Main.format_unit_order` (`unit_new`, `unit_resize`, `war_party`, `unit_march`, `unit_recall`); the retired draft verb builds no line.

Every group in `BattleFx.battle` carries its own `break_point` (army 0.5, militia 0.35, pack 0.2, three
different values), and the chapter asserts each bar's tick sits at `1 - break_point` for its OWN group.
`armed_short` (3) and `militia_short` (2) differ on purpose, so the militia block's note is asserted to
state 2 and not the combined 3.


## `chapters/war_orders.gd` -- victory orders, unit battles, the war news (#850)

Appended LAST in `CHAPTERS`; `EXPECTED_CHECKPOINTS` 64. Frames `war_victory_orders`,
`war_unit_in_battle`, `war_unit_routed`, `war_battle_attacking`, `war_battle_defending`, `war_news`.
The command lines (`unit_victory 0 6 raze`, `battle_order 0 31 unit=5 regroup`, `... unit=5 hold
pursue=off`, `... unit=5 hold front=wear_down`, `battle_order 0 <camp> army regroup`) are asserted by
equality through the real `Main.format_*` builders. It closes the order-of-battle card before the
battle frames, since both sit at the top centre and the battle card would render beneath it.

## `chapters/victory_choice.gd` -- the victory choice on the battle result panel

Appended LAST in `CHAPTERS`; `EXPECTED_CHECKPOINTS` 3. Frames `victory_choice_panel`, `victory_nobody_stood`,
`oob_war_party_only`. Asserts: an onlooker's settled battle leaves no orb row but keeps its mark and hex entry; the
panel shows no victory block without an own occupation row (nor with another people's), the four buttons and
`Raids by itself if you give no order · decides in 3 turns` with one; Raze sends `unit_victory 0 5 raze`; the battle is
held a turn on while the row stands and dropped once it goes; the `YOU TOOK CINDERFORD` headline and the
`Nobody stood to fight.` line (0 defenders); the orb's single `Cinderford: choose what to do` row for an attack-mission
party (its detail counts down from the live turn, its Jump reopens the panel); the order-of-battle chart listing a war
party under the root, and its empty-state line returning when only the root is left. `war_orders.gd` asserts the
unit card's `Waiting on your choice` + `Open battle ▸` in place of the buttons.

## `chapters/war_orders.gd` -- the field battle and the leaderless unit

`_battle_in_the_open` renders `open_battle_attacking`, `open_battle_won`, `open_battle_defending` and
`open_battle_lost` from `BattleFx.field_battle(attacker_mine, outcome)` (camp 0, `site_kind` `field`, my unit
and the rival's, `attacker_unit` naming the lower id) and asserts the title, both sides' names, orders on mine
only, the order line naming the unit's own band, and the outcome words from my side for all three outcomes and
both attackers. `_open_feed` (`open_battle_feed`) feeds the two field rows and asserts neither says camp 0 and
the detail reads `In the open (33, 9)`. `_no_leader` (`oob_no_leader_orders`, `oob_no_leader_tab`) blanks one
unit's leader with `ArmyFx.leaderless` and asserts `No leader` in the box and header, the placeholder disc, and
the Leader tab's sentence.

## `chapters/camp_story.gd` — the camp-under-attack screens (#850)

Fixtures are `chapters/camp_story_fixtures.gd` (a camp at (40, 12), a 14-strong army, a three-round and a one-round battle with a `round_log`, an occupation). Every round row is stamped with its `turn` and each battle with `started_turn` (`StoryFx.STARTED_TURN`); `later_turn` keeps the WHOLE log and restamps the later rounds one turn on (the sim's shape, never a sliced log), and `multi_turn_battle(camp, turns, per_turn)` builds an N-turn fight. `_multi_turn` renders a 2x3 fight as the new turn replaying (`camp_turn2_replay`, the clock asserted at turn 2's first round), the timeline dragged back to turn 1 (`camp_turn1_dragged_back`, caption `TURN 1 · ROUND`) and a reopen at the end of the whole fight with all six rounds marked (`camp_turn_reopen`), asserts the rounds sum to the cost across the turn boundary, and judges the marks at real scale on an 8x3 fight (`camp_turns_long_end`, `camp_turns_long_mid`). `_reinforced_and_crowded` (`EXPECTED_CHECKPOINTS` 219 -> 227) asserts a turn-2 joiner (`StoryFx.reinforced_battle`) is absent from turn 1's "of N", bar whole and drops (`camp_reinforced_turn1`), and that a 20x1 fight's `RoundMarks.placed_labels` never overlap, label the lit mark, draw all 19 dividers and draw no tick or divider through a label (the tick band ends above the label band) (`camp_turns_crowded`, `camp_turns_crowded_mid`). Frames: `camp_warning`, `camp_gates`, `camp_gates_sally`, `camp_replay_round2`, `camp_battle_verdict`, `camp_replay_one_round`, `camp_battle_unsettled`, `camp_troop_status`, `camp_occupied_band`, `band_wounded`. The fork-held claims run with the warning card up (no fork panel under it). The battle claims assert one count (replay sum == cost lines == feed phrase, both sides), one surface, no controls on a settled battle, the controls on an unsettled one, no decimal or `strength` in any Label, and the way back from the orb row and the battlefield mark without a replay. Wounded claims: the OOB bar carries an amber segment and its tooltip names the wounded; the band panel shows the one amber wounded line and hides it at 0/0/0. Recon claims: a following party reads "Recon (following <army>)", a sighted scouts entry (`StoryFx.scouts()`, synthetic key) is targetable and raises no warning, and `scouts_sighted` is Notable. `battles.gd` and `war_orders.gd` feed settled battles to `hud.battles().update_battles` directly, so the camp story's own battle path does not replace the panel they assert on. Claims asserted beside them: the three warning buttons send `militia=all`, a `follow_unit` expedition and a session ignore; the gates answers send `militia=all`, `unit_attack` and move targeting; the end-turn caption names the camp and clears; a skipped replay finishes, and a one-round battle still plays; the order of battle shows a bar per unit and a cross on a broken one; the band panel opens on the OCCUPIED banner; the follow button reads recon and a following party is named Recon.

## `chapters/enemy_army_card.gd` — Strength, Readiness and the force card (#1003)

Frames: `enemy_card_far` (no weapons read: "Not enough to judge", no bar, Readiness Unknown), `enemy_card_close` (the Strength
range, the blue camp mark, the soldiers line, Worn with its chips and read turn), `enemy_card_followed`, `enemy_card_gates`,
`enemy_card_last_seen`, `enemy_card_readiness_unknown`, then the force card: `enemy_card_force` (seven units, a two-level chain, a
can't-make-out row, Strength unread), `enemy_card_force_units` (the same card scrolled to its rows) and `enemy_card_force_known`
(every unit made out and read: the summed range and the shared leader as the title). A unit row is pressed and the single card is
asserted to replace the force card. `camp_story.gd` adds `camp_warning_odds_unknown` (the odds bar with their Strength unread) and
asserts the known bar's numbers; `order_of_battle.gd` adds `oob_unit_header_warnings` (a unit header with Strength, a Worn
Readiness, Hungry and Near breaking). Fixtures: `StoryFx.CAMP_STRENGTH` / `ENEMY_STRENGTH_*`, `ArmyFx.readied`. Chips carry
per-index node names (`Chip_0`, `Warning_0`) because two siblings sharing a name are renamed by the engine and no longer found.

## The order of battle: the tab and the full view (#981)

`chapters/order_of_battle.gd` (`EXPECTED_CHECKPOINTS` 57) uses `fixtures_army.gd`'s `tribe_ten` (the guard is one
Squad), `city_hundreds` (Hundreds and Squads, one marching, one short) and `nation_large` (five armies, ~35
Squads). The tab is checked through `build_zone()` hosted on a card, since the preview does not render the faction
page's army zone: `oob_tab_tribe_ten`, `oob_tab_city`, `oob_tab_city_again`, `oob_tab_nation`, `oob_tab_empty`. The
full view: `oob_view_tribe_ten` (the greyed ghost slot), `oob_view_city` (the enabled slot), `oob_view_nation_default`
(the default folds), `oob_view_nation_problem` (after one stepper step: branch unfolded, Squad selected, Equipment),
`oob_view_nation_fit`, `oob_view_menu`, `oob_view_rename`, `oob_view_chooser`. Claims read the node names listed in
`hud-modules.md`'s order-of-battle row; the pick commit sends `unit_march` / `unit_attack` per ticked Squad by
equality. `sighting.gd` drives the same pick for an army and for a last-seen band. `band_panel_preview`'s faction
states expect four zones and the `Army` tab. Judge every run by exit status.

## `chapters/war_party_pick.gd` — the war party's form and pick, and `assembling` (#976, #969)

Appended LAST in `CHAPTERS`; `EXPECTED_CHECKPOINTS` 31. Frames: `war_party_form` (militia 10, `war_party_max` 6 -> max
6, `6 can go`), `war_party_form_none` (Start disabled, the reason line), `war_party_banner_below_strip` (a real
top-docked `EventDockPanel` publishing its overlay inset; the banner's top is asserted at or below the strip's bottom),
`war_party_pick_refusal_hint` (the hint at a pointer parked with `Viewport.warp_mouse`), `assembling_own_unit`,
`assembling_sighted_army`. The pick is armed through `BandPanelController._arm_war_party_pick` and committed by
`notify_targeting_click`; the sent lines are asserted by equality. The hint's absence from the feed is asserted off the
HUD's `system_note_requested`. `command_guard` records the two `war_party` spellings through the real server parser.

## `chapters/attack_mode.gd` — the send modes' multi-select (#987)

Drives attack mode through `Hud.show_attack_mode` against a two-level guard with six leaves (one marching, one in a
fight, so one cannot go), a sighted army of 9–15 and `attack_walks` rows, and clicks boxes through the chart's own hit
test (`ArmyChart._click` at a box's `box_screen_rect`). Frames: `oob_attack_mode_open`, `oob_attack_mode_multi`,
`oob_attack_mode_empty`. It asserts by equality that two ticked leaves send exactly two `unit_attack 0 <leaf> <enemy>`
lines, that leaving the mode empties the pick set, and the no-bleed claim: after the mode, a box press only selects
and the chart carries no tick square. Help mode's multi-select (`help_mode_multi`, one press sending two `unit_station`
lines) is asserted in `chapters/guard_stations.gd`, beside the guard fixtures it needs.
