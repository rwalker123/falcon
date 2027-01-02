---
paths:
  - "clients/godot_thin_client/tools/band_panel_preview.gd"
  - "clients/godot_thin_client/tools/band_panel_preview.tscn"
  - "clients/godot_thin_client/tools/band_panel_trade_tab.gd"
  # `command_guard` is gated HERE, not in `harness-headless-guards.md`, because the rationale it
  # needs is the KIT PICKER's: it `preload`s `BandFx.kit_roster_fixture()` — one of the tree's three
  # cross-harness preloads — and the "compose a NON-DEFAULT kit on every path, and write the id
  # BEFORE the sheet opens" rule is what keeps its assertion capable of failing.
  - "clients/godot_thin_client/tools/command_guard.gd"
  - "clients/godot_thin_client/tools/command_guard.tscn"
  # The party panel arc spans two harnesses, so the `ui_preview` chapter that covers it loads this file
  # as well as `harness-ui-preview.md`.
  - "clients/godot_thin_client/tools/ui_preview/chapters/band_expedition.gd"
---

<!-- Split out of .claude/rules/client/test-harnesses.md, which was itself extracted from
     clients/godot_thin_client/CLAUDE.md at blob 20553fb8f9b193b80338a8c06765d511b81b601e.
     The pseudo-table cells this file carries were re-wrapped at 100 columns; no wording changed. -->

# The `band_panel_preview` harness

The Band/City panel PNG harness, and the arcs whose frames ride it. The work list is covered elsewhere:
`ui_preview`'s chapters `work_list` (model, view, every warning kind) and `work_page` (every press and the
command it sends).

## The Militia card and the battle panel (`_warrior_card_states`)

**The default band fixture carries `militia` 0** in BOTH fixture homes, `BandFx.band_fixture()` and this
file's own `_band_fixture()`.

**The Warrior card carries no kit picker and no gear line.** The Scout card is the only role card with a
picker, so `_assert_role_card_gear` states the Scout half alone (a picker and no gear line, and its
tooltip omits the kit's sight line) and `band_panel_role_kits` renders both cards for the level-height
claim and the Scouting range card's.

Two frames, `band_panel_militia_card_short` (4 militia, 3 short, a band in no tribe) and
`band_panel_militia_card_levied` (2 levied by a tribe): the card draws, the amber `3 short of weapons` alert
is there, `War party…` is offered in no tribe and gone in one, the levy line reads, the skill bar reads `Raw`,
`+` sends `militia=5` through the real builder, and the stance slider, front picker, `TOE` button, None/Half/All
buttons and the Order of battle link are each asserted ABSENT.

**`_battle_real_input_states` follows it, and every press in it is a real click** (`_drive_click`, never
`pressed.emit()`): a battle pushed through `update_battles` opens the battle panel
(`band_panel_battle_mid`); a click on the army's `Retreat`, its pursuit switch and its `Wear them down`
send exactly `battle_order 0 <camp> army retreat`, `battle_order 0 <camp> army hold pursue=off` and
`battle_order 0 <camp> army hold front=wear_down`, read through the real `Main.format_battle_order` by
equality; and a click on the panel's `Close` button closes it and emits `battle_panel_closed` once.

## A state that errors at run time must not vanish: the script-error logger

Godot prints `SCRIPT ERROR` and aborts only the failing call, which answers its return type's default;
the coroutine awaiting it carries on. This harness is one long `await`ing walk, so a runtime error inside
a state never reaches `_fail`: the states after it still run, the aborted state's remaining claims are
never made, and the run exits 0. (Measured: the battle real-input state's `PASS` lines were simply absent
from a run that exited 0, with `SCRIPT ERROR` the only evidence.)

`tools/script_error_logger.gd` is a `Logger` the harness registers with `OS.add_logger` at the top of
`_ready`; the engine tells it of every script error whichever state raised it, and `_finish` removes it
and fails the run if any arrived, naming the first (`file:line in function: message`). It covers every
state, including ones added later. A begin/end bracket per state was considered and rejected: an abort
skips the CALL SITE's own end, so the bracket would have to live inside each of ~60 state functions and
before each of their `return`s.

Sabotage-verified on an old state: a `["no_such_key"]` read injected at the top of
`_assert_tribe_scout_card` took the run from exit 0 / 1376 `PASS` to exit 1 / 1371, with `FAIL — 1 SCRIPT
ERROR(s) aborted a state mid-way … in _assert_tribe_scout_card`.

## The faction page's `Fodder:` row and its open drill-down

**One frame and twelve `: PASS`** — measured `138 / 803` → `139 / 815` on one windowed run, `assert
OK` unchanged at 436 (the claims go through `_assert_band_panel`, not the zone-fit helpers). The
frame is **`band_panel_faction_fodder`**, the drill-down OPEN under `Fodder ▾ 100.0 · -1.0 /turn`.

**IT RENDERS BEFORE THE PAGE'S OTHER ASSERTIONS, AND THAT IS LOAD-BEARING.** The breakdown popover is
an EMBEDDED subwindow, so it hides the moment GUI focus moves — and `_assert_faction_page` drives real
controls: `_assert_faction_party_row_jumps_home` presses a summary row's link, and the re-render that
follows frees the focused button and takes the card down with it. Measured directly: the popover
opened, and was gone one `process_frame` later, leaving a frame that photographed a CLOSED caret and
an assertion that read `_breakdown_popover_key` as empty. So the state sits immediately after
`band_panel_faction`'s own save, before anything is pressed, and closes its own popover behind it.
**Do not move it below the assertions to keep the block tidy.**

**`_faction_roster`'s SECOND band was given a fodder larder, and the first was deliberately left
without one.** The faction stock is therefore one band's — distinguishable from an average, and from
a drill-down filtered down to the bands that have a larder — and the open card carries a band WITH
hay beside a band with none, which is the contrast a roster of two equal larders could not make. The
numbers are `ui_preview`'s `band_hay_short` ledger, so the two harnesses describe one shape.

**The rate is asserted AGAINST the food scale as well as for its own.** `format_yield_fodder` prints
`-1.0 /turn` where `format_yield` would print `-1.00 /turn`; a page spelling its two larders' rates
at two resolutions is the drift the paired claim exists to catch, and the positive alone passes on a
build that prints both.

**Falsified by registering the faction disclosure with an EMPTY row set: 7 failures**, and the split
is the point — the summary row's sum and rate still PASS (the row renders fine), while every
drill-down claim fails. A card with nothing in it looks entirely plausible in a thumbnail.

### …and its DORMANT form, beside a live row

**One more frame and eleven `: PASS`** — thirteen when it landed (measured `139 / 815` → `140 / 828`,
`assert OK` still 436), two fewer since the dormant row's two hover sentences were retired and the
pair asserting them became ONE negative: no hay word reaches the block's `tooltip_text` at all.
The frame is **`band_panel_faction_fodder_dormant`**: the faction page's dim `Fodder  —` with no
caret, beside a band's live `Fodder ▸ 100.0  (100 turns)` in the drawer.

**BOTH STATES SHARE ONE RENDER, by DETACHING the panel rather than by selecting into it.** A selected
player band is the panel.s subject wherever a panel exists, so `set_band_city_panel(null)` is called
*after* the dormant faction page has been painted: dropping the controller's reference does not touch
the zones the panel is already drawing, so the page stays on screen while the drawer takes a band with
a real hay ledger down its own fallback path. `ui_preview`'s `band_fodder_dormant` is the mirror image
of the same trick. The frame asserts that precondition, because a drawer that had gone to the
band-panel pointer would photograph one fodder row instead of two and look entirely tidy.

**THE RESTORE MUST NOT CYCLE.** `_panel_is_faction` is never cleared by detaching, so a `CYCLE_PREV`
on the way out walks OFF the page rather than back onto it — and every faction assertion below then
reads a band's own vitals. Measured as four unrelated-looking failures (`PEOPLE reads the whole
faction`, the Food alert, the runway, the weighted morale) before the cycle was dropped;
`refresh_snapshot` re-renders the page on the push by itself.

**TWO NEEDLES FOR ONE ROW, because `detail_bbcode` splits `Key: value` into two `[cell]`s.** The
rendered BBCode never contains `Fodder: `, so the page is searched for the row's DIM run nested
inside the neutral value tint, while the band's line — asked of the producer — still carries the key.
Both come off `DetailFormat`'s own consts, so neither can drift from what is drawn. A needle written
as the producer's line silently found nothing on the page (measured).

**THE GATE CLAIM IS STAGED ON THE FLOOR, not on zero.** `_fodderless_faction_roster` strips every
larder to HALF `SourceForecast.FODDER_FLOW_MIN` — a real quantity the shared per-band test refuses
and a `store > 0` faction gate would admit — so "the two agree" is a discriminator rather than a
restatement that zero is zero.

**Falsified four ways.** Dropping the dim at the shared builder: **4** here and **2** in `ui_preview`,
which is itself the evidence that one builder serves both scales. Registering a disclosure on the
dormant row: **2** (the rendered caret and the registration, which are different claims — a payload
the row merely failed to draw a caret for is still live). Swapping the fold for an independent
`store > 0` gate: **8**, including the explicit agreement claim. Removing the page's new
`clear_rows` call: **2** — the stale-caret defect this arc found, which is what that guard is for.

## `tools/band_panel_preview.gd` / `.tscn`

Dev-only preview harness for the **Band/City panel**: instances the real `BandCityPanel` +
`HudLayer`, injects the panel into the HUD, pushes a seeded player band through
`update_band_alerts`, and dumps `band_panel_*.png` frames of it so the list and the HUD beside it can be eyeballed
without a server: `scripts/preview.sh res://tools/band_panel_preview.tscn`.

**It isolates BOTH prefs files** — `NarrativeForkPanel.config_path_override` *and*
`BandCityPanel.config_path_override` (the open-page and sort prefs). Without the second one the
harness read whichever page the previous run left selected — so the band-zone frames
silently rendered the work or parties zone instead — and then wrote its own tab walk back over the
player's `user://band_city_dock.cfg`. Any state that judges a specific page must
still `set_active_tab` explicitly (`DEFAULT_TAB` is `work`). Disclosure states drive the REAL click
path: `_click_disclosure` emits `meta_clicked` on the live vitals label with the very `[url]` meta
its own text carries, never a poke at Hud state.

**The same herd FIELD-PAIR guard rides here** (`_guard_frame_herd_fields`, called from `_save`):
both of this harness's managed herds — the mid-build-pen aurochs and the under-contained corral —
shipped setting only the ownership-gated `herders_needed`, so any compose sheet opened on them would
floor the INVESTMENT rungs' worker cap on an absent `herders_needed_if_managed`; they now set both
through `_set_managed_herders`, a deep scan over every herd dict the HUD holds fails the run when
`herders_needed_if_managed < herders_needed` **or when a herd with a non-zero gated count does not
carry the two EQUAL** (a gated count above zero means the herd is already managed, so the would-be
crew is the same crew — the two sim functions differ only by the gate it has passed), and the pass
line carries the scanned count so a vacuous scan is visible.

**IT REPORTS THROUGH THE FAMILY CONTRACT** (see "The exit status IS the verdict"): every failure
goes through `_fail`, which prints `band_panel_preview: FAIL — …` and counts, and `_finish()`
derives the status from that tally, so `$?` and `grep FAIL` cannot disagree. `_assert_band_panel` is
a thin front for the same sink — `PASS` on success, `_fail(label)` otherwise.

**The hang guard is the ONE reporter outside that contract**, and it must be: a `Watchdog` sibling
node (`tools/preview_watchdog.gd`) prints `band_panel_preview: FAIL watchdog — …` and quits 1
itself, because the case it exists for is the harness script being dead — there is no `_failures`
left to increment and no `_finish()` left to reach. Its token is `FAIL watchdog — `, NOT the
family's `FAIL — `, so a scanner keyed to the family separator reads a 180 s stall as a clean run.

**It does NOT share `ui_preview`'s chapter-loading defect** — it loads no chapters — but it does
share the shape underneath: the whole run is one long `await`ing `_ready()` ending in
`get_tree().quit()`, and any of the three scenes/scripts it `preload`s failing to compile takes its
own parse down with it, leaving the root scriptless and the process idling forever. `_settle`
reports progress and `_finish()` disarms the guard, and its 60 frames are byte-identical with the
guard in place.

## Worked-source mark states (issue #412)

**`band_panel_preview`** — `band_panel_rung_ready` / `band_panel_rung_ready_filter`, with five
assertions (the mark is SELECTIVE: two of three rows offer a rung) plus two for the forage jump naming
the LAND. Both jump assertions are mutation-tested.

## The kit roster, and what `command_guard` proves about it

- **`BandFx.kit_roster_fixture()` is the ONE roster and BOTH preview harnesses plus `command_guard`
  drive it** — `band_panel_preview` and `command_guard` `preload` `tools/ui_preview/fixtures_band.gd`
  for it. It is world config the sim publishes once, not a per-harness prop, and two copies could quote
  different tiers or a different job default while the `kit <id>` token is asserted against one of them.
  Every entry states all THREE tiers with the BARE value on each axis its kit does not use, which is the
  wire's own shape and is what `KitRoster.unequipped_tier` reads the bare-handed tier off; `none` is
  authored LAST, exactly as `equipment.json` authors it.
- **`band_panel_preview` shares a SECOND fixture module, and every patch and herd row here goes
  through it**: `tools/ui_preview/fixtures_rung.gd` stamps each fixture's `current_rung` off its own
  flags (`test-harnesses.md` → "A fixture's STANDING RUNG is DERIVED, never typed"). The stamp rides
  the fixture FUNCTION's return — `return RUNG_FX.stamp_herds([...])` — which is one place per
  function to forget rather than one place per row, and a row re-dialled afterwards is re-stamped
  where it is re-dialled.
- **`command_guard` composes a NON-DEFAULT kit on every path**, because `Main._kit_token` omits the
  tail at the job default and the omitted line is byte-identical to the pre-roster one. The composed
  id must be written BEFORE the send is pressed: the send captures the sheet's values into the armed
  pick, so a selection written afterwards is not the one the click carries.
- **The Rust half ASSERTS the kit, and the drives alone did not.** Each entry is
  `{kind, line, expected_kit}` (`_record` takes the expectation off the drive's own payload, and
  FAILS when a drive composed the job default — that line's assertion could never fail), and
  `xtask/src/command_guard.rs` compares it against what `parse_command_line` recovered. Without it a
  `Main._kit_token` regressed to `""` left every line parsing, every `EXPECTED_KINDS` count intact
  and the gate PASSING while no kit reached the server. It also refuses a run in which **no** line
  expects a non-default kit, the vacuity twin of the differing-handles precondition. `kit_failure` is
  pulled out of the loop and unit-tested (`cargo test -p xtask`) over lines the real parser produces,
  so the regression is reachable without launching Godot.

## A ROLE PASSES **TWO** GATES, AND THE GUARD DRIVES EVERY ONE OF THEM NOW

**A role the text grammar did not name was unstaffable for a whole slice.** Reported from live play: a
staffing `+` did nothing and the event dock read *"Not connected to the server."* The client was
connected. `sim_runtime::command_text`'s `assign_labor` role match enumerated a closed set and returned
`UnexpectedToken` for anything else — and the native bridge (`bridge/command.rs` → `send_line`)
**parses a line before it sends it**, so the command was rejected locally and never reached the
socket.

- **A role has to be admitted TWICE, by two files that do not know about each other**: the text grammar
  in `sim_runtime`, and the sim's own `handle_assign_labor`. A claim that the sim parses a role is true
  of the handler and says nothing about the grammar.
- **THIS GATE EXISTS TO CATCH EXACTLY THAT, AND IT PASSED**, because its band-wide-role drive was a
  single `scout` line. An assertion that passes because the case was never asked is the failure mode
  this repo keeps re-learning; a guard whose whole purpose is "the client's lines parse" must ask about
  **every** line the client can build, not one representative.
- **The drive is a sweep over `ASSIGN_LABOR_ROLES`** — scout · warrior · roadwork — each with a
  non-default kit. **The retired roles** (`RETIRED_ASSIGN_LABOR_ROLES`: agriculture · husbandry ·
  quarrywork · builders, spelled as strings because their `HudConst` constants retired) are asserted to
  build NO line (`docs/plan_site_crews.md`, `docs/plan_labor_at_scale.md`).
- **Every site verb is driven in every form it takes** (`docs/plan_site_crews.md` §2.4):
  `work_priority` in the patch, herd and working forms, `unqueue` in all four (patch, herd,
  working `<x> <y> <material>`, road `road <x> <y>`) — counted per form in `EXPECTED_KINDS`, and driven
  through the controls' own emitters so a payload missing `material` or `road` fails the parse check as
  the patch it would name. `work_priority`'s road form is asserted to build NO line, and
  `_assert_retired_kit_verbs` asserts `Main` has no `format_build_kit` / `format_upkeep_kit` and the HUD
  no signal for either.
- **`_assert_every_role_is_emittable` closes the other direction**: every listed role builds a real line
  from `Main.format_assign_labor`, and an unknown role builds NOTHING — so the list is a list rather
  than a builder that accepts anything.
- **What it cannot do is stated in the code rather than left implied.** Nothing in GDScript can see a
  role added to `format_assign_labor`'s `match` and *not* to this list — that arm is literals with no
  reflectable set. What it does catch is the direction this defect actually travelled: a role the
  builder and the sim both know and the text grammar does not.
- **`EXPECTED_KINDS`' count is re-derived from the role list at runtime**, because a `const` initializer
  cannot call `Array.size()` — attempting it is a hard parse error that hangs the guard SILENTLY, which
  is this family's documented failure mode arriving on the fix for another one.

Sabotage-verified by reverting a Rust role addition: the guard fails naming the form and the token —
`the server parser REJECTED 'assign_labor 0 71204 <role> 2' — UnexpectedToken("<role>")`.

## `command_guard`'s SHIPMENT drive asserts an AMOUNT, not a handle (arc #527, issue #517)

`_drive_send_trade_expedition` is the one drive whose subject is a number. Everything else in this
gate asks *"is this the right band / the right kit"*; a manifest asks *"is this an amount the band
actually holds"*, and a client that gets it wrong emits a line that parses, names the right band and
carries the right kit — every other assertion in the file green.

- **The piles are FRACTIONAL and authored in the sim's own TICKS** (`TRADE_FOOD_HELD_TICKS`
  21_050_001, `TRADE_FODDER_HELD_TICKS` 84_050_001, `TRADE_HIDE_HELD_TICKS` 4_567_891), so the
  entry's `cargo_held_ticks` and the Rust
  half's comparison are exact — a decimal here would re-round the very thing being compared. The food
  pile is adversarial TWICE: a tenth rounds it up to `21.1`, and flooring it onto the fixed-point grid
  alone still emits `21.050001`, which the parser's `f32` round-trip lands one tick ABOVE the pile.
- **THE HAY PILE IS DRIVEN BECAUSE THE TWO COMMODITIES LOOK ALIKE** (issue #590). Food and hay are
  both `is_material` false, so the only thing keeping a hay press out of the `food` token is the
  manifest row's own `id` — and the Rust half looks each emitted token's pile up BY NAME
  (`sim_runtime::commands::FODDER_CARGO_KEY`), so a `fodder` amount checked against the food pile
  fails here rather than in play. The pile also sits on hay's own coarser scale (~84 units against
  food's ~21). That pile is what once drove `CARGO_LOAD_MAX_PRESSES` to 128; since the row gained a
  `Max` button (issue #620) the hay drive is **one press**, and the constant came back down to **32**.
  **It is a TOOLING ceiling and never a statement about the step** — moving it must not be confused
  with changing `COMPOSE_CARGO_STEP`, which is a game-design lever.
- **The rows are loaded two ways, and the split is deliberate.** Hay goes through its `Max` button
  (`_load_pile_with_max`), which is the control a player reaches for at that scale and which must
  *disable* itself on the press — a `Max` that answered with nothing would leave the drive emitting a
  zero it never noticed. **Food and hide stay on the `+` loop**, because `Max` floors to a tenth and
  the whole subject of the Rust half below is an exact fractional holding (`21.049995`,
  `4.567889`) surviving the `f32` round trip. Driving every row with `Max` would leave that gate
  comparing whole tenths against whole tenths — vacuous against the case it exists for.
- **A press clamps to the row's CEILING, not to the pile.** `_set_cargo_amount` takes a
  caller-resolved `row_max` (`min(held, remaining pack space ÷ this row's weight)`), so `+` greys out
  when the *pack* is full even where the band holds more. A drive that wrote the manifest itself
  would test its own arithmetic; driving the controls tests the sheet's.
- **The Rust half quantises what the parser recovered the way the SIM does** (`scalar_ticks`, the
  `f32` multiply included — `f64` here would agree with a client the server refuses) and refuses a run
  in which no shipment was composed from a fractional pile, the vacuity twin of the kit and
  differing-handles preconditions: whole units survive any rounding.
- **The destination is the click the sheet's send arms** (`notify_targeting_click` on where the tie
  last saw the band), the same path `ui_preview`'s trade chapter drives.
- **`manifest_failures` is unit-tested** (`cargo test -p xtask`) over lines the real parser produces —
  both rounded spellings failing, the floored one passing — so the regression is reachable without
  launching Godot, the treatment `kit_failure` already has.

## `command_guard`'s OUTFITTING drive — the verb that gained a band (the per-band loadout arc)

`set_starting_loadout` used to address a faction and default to its band, so it was not in this gate
at all. Every band has an outfitting window of its own now — the spawned band's grant, and a take on
the home band for every splinter a split makes — so the band is **positional and required**, and this
is the gate that says the client sends the durable `BandId` down it rather than the ECS `entity` the
picker also holds. `xtask/src/command_guard.rs`'s `band_handle` gained the matching arm; the emitted
line is `set_starting_loadout 0 71204 kit big_game 2 material hide 5`, the band token being the
fixture's `BAND_ID` and never its deliberately different `BAND_ENTITY`.

- ⛔ **IT IS DRIVEN THROUGH A ROW'S OWN `+`, AND IT WAS THE FOOTER BUTTON.** That control closed
  nothing and sent everything; the outfitting draft is deleted, so it closes the card and sends
  nothing, and a press on it captures no line at all. The command is composed on a STEPPER press now
  (`_press_row_plus`, by the row's `HudLoadoutVocab.MATERIAL_ROW_META` and then by the stepper's `+`
  face, `HudWidgets.add_stepper_controls` stamping no meta on either button), which is the only way to
  reach the code a player reaches. Still driven LAST: pushing an open window earlier would stand a card
  up over every drive above it.
- **The window rides the BAND fixture** (`_outfitting_band_fixture`), which is what makes the emitted
  band the one this gate already asserts everything else against.
- **The order is one kit line and one material line, and the KIT line comes from a row nobody
  pressed.** The band HOLDS its default outfit — the sim applies it when it makes the band — so the
  window's own `kits` / `materials` are what the card draws, and one press on the material row sends
  the whole allocation: both tails, from one gesture. What is read off the line is the BAND TOKEN; a
  longer order would be more tokens saying the same thing. Both budgets sit above the allocation, the
  client drawing a published one as-is.
- **It carries no `expected_kit`.** `SetStartingLoadout` has no kit AXIS — its `kit <id> <n>` tail is
  an allocation rather than the selection `Main._kit_token` omits — so `kit_token` answers
  `NotKitBearing` and the kit gate correctly says nothing about it.

## The BAND VERBS block (issue #529)

Judged mostly PNG-less:

- **`_assert_band_verbs_registered`** — the five verb ids lead the action registry in
  `HudComposeVocab.BAND_VERBS` order, ahead of `⚒` and `▲`.
- **`_assert_parties_zone_has_no_footer`** — the parties zone carries no verb button
  (`LandPanel.ACTION_META`) and no send.
- **`_assert_band_verbs_dispatch`** — every verb pressed through the panel's REAL `action_invoked`
  reaches `dispatch_verb`, judged by what it does: Move arms the tile pick (under a banner naming the
  band), and Scout, Trade and Split each open their sheet on the band's own hex with NO pick
  armed; each is closed through the sheet's own close.
- **`_open_verb_sheet`** opens a sheet the way a player does: the panel band selected on its own hex
  (the map's `unit_selected` hop, which this harness has no map to make), then the verb through the
  real `action_invoked`.
- **`_assert_verb_sheet_mounted`** (on `band_panel_compose_scout`) — the
  sheet is in the drawer of the band it is for (the band is the selection), under the
  `VERB · from <band>` header, and nowhere on the panel. **`_assert_sheet_names_no_target`** — the
  sheet names no herd standing in the world and holds no chooser.
- **`_assert_send_armed`** (on `band_panel_compose_scout`, the frame of the armed sheet) — the send
  armed the verb's pick, the sheet stays open, and the send is drawn pressed.
- **`_assert_escape_cancels_the_pick_first`** — with `Main.escape_claimant` and the real HUD readers:
  armed, Esc is `ESC_TARGETING`; after the cancel the sheet is still open with its send un-armed, and
  the next Esc is `ESC_VERB_FORM`.
- **`_assert_scout_click_commits`** — `notify_targeting_click` on `SCOUT_TARGET_TILE` sends exactly one
  party, to that tile, with the sheet's party; the pick is down, the sheet closed, and the band still
  the selection (a targeting click selects nothing).
- **`_assert_verbs_gate_on_idle`** (on `band_panel_no_idle`) — Scout and Trade disabled on the
  bar, Move and Split live.
- **`_open_split_sheet`** opens the split sheet through `_open_verb_sheet` and writes only its stepper.

The action-registry block unregisters the verbs to test an empty bar and re-registers them through
`_register_band_verbs()`, so the states after it see the shipped registration.

## The RECALL VERB pair

Claims no frame can carry — each is about a tooltip or a dialog. The behaviour they guard is specified
in `band-city-panel.md` → "THE RECALL VERB FOLLOWS THE SIM".

**`_assert_row_recall_confirms` is a set of THREE presses, and the set is the claim.** A rule that
showed one verb everywhere satisfies any one of them alone. Each drives the REAL `_build_party_row` and
the REAL `pressed` handler — never `confirm_recall_expedition` directly, the row's own ✕ being where a
caller could drift — and each asserts the verb, the tooltip and the ceremony:

| fixture | differs by | verb | press |
|---|---|---|---|
| `_in_field_expedition_fixture` | — | Recall | dialog, no emit |
| `_in_camp_expedition_fixture` | POSITION alone | Cancel | emit, no dialog |
| `_in_camp_with_report_owed_fixture` | `pending_reveal_count` alone | Recall | dialog, no emit |

- **It pushes its own roster first and restores the previous one after.** `party_cancels_in_camp`
  resolves the home band through `player_band_by_entity`, so a camped party whose band is not in
  `_player_bands` answers "in the field" for the wrong reason — and the state after this block reads
  the roster it was left with (`update_band_alerts` keeps a losing-population diff).
- **It COUNTS the HUD's dialogs rather than looking for one.** `_dismiss_dialogs` frees with
  `queue_free`, which is deferred, so the previous press's dialog is still a child when the next
  assertion runs — measured: the camped party reported `dialog=true` on its first green run.
- Sabotage-verified in BOTH directions, each failing a disjoint set: pinning the predicate TRUE fails
  the field party's three and the report-owed party's three; pinning it FALSE fails the camped party's
  three alone.

## The build states and the rollback (`docs/plan_standing_upkeep.md` §4.6a/b)

Two blocks land at the end of the run. Order is load-bearing here as everywhere: each restores the
reference band and the herd roster on its way out, and the rollback block leaves the pending overlay
empty.

**`_render_work_build_state_states` — the WORK ROW's build states, as a SET.** ONE band, FOUR forage
rows differing only in their meter and the wire's own countdown: climbing (`🌱45%`, `SIGNAL_DEEP`),
declared-with-nobody-on-it (`🌱⚠`, `WARN`), losing ground (the same stalled face, from the wire's `-3`
rather than from the staffing), and parked-with-keeping-covered (`🌱60%`, `SIGNAL_DEEP`). All four
faces and all four inks are asserted by EQUALITY, and the faces are composed from `HudWorkVocab`'s own
formats so the claim is the FORK and not the format.

- **The SET is the claim.** A row builder that marked EVERYTHING passes the two stalled claims; one
  that marked NOTHING passes the two healthy ones. Sabotage-verified in both directions, each failing
  a disjoint pair.
- **EACH ROW CARRIES ITS OWN `builders_staffed`, which is what makes four states reachable at once.**
  The declared-with-nobody-on-it row has none, and the others differ by meter and countdown, so the
  states have somewhere to differ on one board.
- **`_assert_work_row_and_badge_agree` is the two-surface claim, and no per-surface assertion can make
  it** — each is perfectly self-consistent while contradicting the other. The row's face comes off the
  RENDERED board (`HudWorkVocab.WORK_ROW_BUILD_STATE_META`, valued the face, because the three states
  differ by one glyph and a text search would only confirm the string already assumed); the badge's
  verdict is composed the way `BandOverlayRenderer` composes it. Its COUNTS —
  four build rows, exactly two stalled — are what stop a hard-wired verdict agreeing with itself.
- **`_work_row_build_faces` keys on the row's NAME label, found by `SIZE_EXPAND_FILL`.** Every other
  slot in a work row is a fixed column, so that flag is the one structural handle on the label whose
  text the assertion is trying to join against.

**`_assert_pending_assign_rollback` — PNG-LESS, and it has to be**: a card showing three scouts is a
perfectly ordinary card. It asserts the two `has_method` names `Main` probes for (a failed probe fails
SILENTLY, so a rename would simply stop rolling anything back), drives the REAL `_emit_assign_labor`
for both writes so the payload under test is the one `Main` receives, then drops ONE and requires an
unrelated pending edit on the same band to SURVIVE. **The survivor is half the claim** — a rollback
that cleared the whole overlay passes the first half and is a worse bug. Sabotage-verified: erasing
the entity's whole record fails exactly the survivor claim.

> **What it does NOT drive is `Main`'s one-line `if not _send_formatted_command(...)`.** `Main` is a
> scene node with a `_ready` this harness does not stand up, so the block drives everything up to and
> including the method that handler reaches by name. The seam it cannot reach is one comparison.

## THE LEG IN FLIGHT — the two-leg fixture existed and could not tell the defect from the fix

**`_track_climbing_patch_fixtures` had staged a two-leg entry since the destination track landed, and
no assertion in this file could have caught the reported defect on it**, because its band's forage row
carried **no `improvement` token**. The wire publishes one — `snapshot::population::resolved_build_job`
is `patch_build_verb`'s answer, which honours a declaration at or above the rung being raised, so a
`sow` on untended ground publishes `sow` — and without it the client's own `build_verb` fell through
to the Cultivate meter and the board read the leg **by accident**. `_track_band_fixture(build_job)`
states it, which is what makes `band_panel_rung_track_climbing` reproduce the played state.

The claim is that the two readouts — the row's title (the DESTINATION, what the player
ordered) and the rung mark's leg percentage — name ONE rung, with the wanted percent composed through
the TILE CARD's own producer, so the claim is that two surfaces AGREE and a literal on each side cannot
let both be separately plausible.

**The fixtures a percentage needs, because a row quoting the wrong rung's meter renders a perfectly
plausible row:**

- the reported two-leg `sow`, on `band_panel_rung_track_climbing`;
- **the FIRST turn of banked work** (`TRACK_FIRST_TURN_WORK_DONE`, one unit of fifty ⇒ 2%) — the
  state that actually catches the bug, since at 60% a renderer that had merely swapped one meter for
  another passes;
- **a single-leg `sow` on already-tended ground, which must be UNCHANGED** — its leg IS its
  destination, and without it "read the leg" is satisfied by a renderer that always names the rung
  below the one declared;
- **a PEN RING**, which is not a leg at all: it widens the rung its herd already stands on, so the
  ladder credit is structurally zero for its whole life. Its percentage is the herd's own
  `pen_extend_progress / pen_extend_cost`, and the fixture pair (30 of 40 work ⇒ 75%) differs from the
  herd drawer's `herd_pen_extending` (42 of 70 ⇒ 60%) on purpose, so a row that reached for the wrong
  ring fails on the number instead of coinciding with it.

## The `-5` producers — a fresh declaration and a stalled one must read apart (§4.9)

The wire's `-5` (`BUILD_TURNS_NOT_YET_ESTIMATED`) means *declared since the last turn resolved, so no
estimate pass has run for it*, and the defect it fixed was that a fresh declaration and a genuine stall
looked identical. **`_assert_not_yet_estimated_producers` IS PNG-LESS AND DELIBERATELY SO.** Three of
the four swept producers cannot be seen in any one frame — a pace tints a compose face, a stall verdict
marks a map badge — and the stated failure mode in this client is *two producers disagreeing about one
meter*. It asks the producers themselves (`build_turns_remaining` passes `-5` through and specifically not onto
`-1`; `build_pace` answers `BUILD_PACE_UNKNOWN` and neither stops the sheet nor paints it as climbing;
`build_is_stalled` is false for a staffed `-5` **and still true for a `-3` beside it**, so the verdict
has not simply stopped firing; `build_turns_clause` states no clause), so a consumer rendering
correctly off a producer that has quietly stopped passing the sentinel still fails here.

### `UNKNOWN_BUILD_TURNS_SENTINEL` had to be re-aimed, for the THIRD time

`tools/ui_preview/chapters/improvements.gd` keeps a value *one past the last the schema defines* and
asserts that an unrecognised negative renders as the STALLED hazard. It was `-5`. **The day the wire
spelled `-5`, that claim stopped pinning the rule and started pinning the bug** — it was asserting the
`⚠ Stalled` that this fix removes, and it is what failed the `ui_preview` run. It moves to `-6`; the
constant's own doc has said since its second re-aim that this is required maintenance, and this is the
third round. **It is the sharpest of the three**, because `-5` is the one value the client must render
as a NEUTRAL face rather than merely a different one.

### Falsifications

| Restored defect | Failure |
|---|---|
| `build_pace` loses its `-5` arm (a swept consumer left un-swept) | `` `build_pace` answers no verdict for it (got "growing") `` and `neither stops the sheet nor paints it as climbing` |
| `build_turns_remaining` collapses `-5` onto `-1` again (the root) | both producer claims |

## The material half's frames (`docs/plan_standing_upkeep.md` §4.9 item 12)

**MEASURED, BEFORE AND AFTER, ON THIS TREE**: `140 frames / 828 : PASS / 436 assert OK` →
`144 / 853 / 448`, exit 0 both times.

**FIVE FRAMES ADDED, ONE RETIRED.**

- **`band_panel_rung_pen_price` / `band_panel_rung_pen_short`** — the `⌃` track's price asides on the
  corral-ready Aurochs of the DECLARE board, whose next rung is the one rung on the shipped ladder that
  eats a material. **The pair is the claim**: a band whose shelf covers the pile gets the price and the
  hold cost and NO stall warning; a band two hurdles short of six gains the third aside in WARN ink.
  *"The stall warning renders"* passes on a card that renders it always, and *"it does not"* on a card
  that never does.
- **`band_panel_work_material_short`** — the work row's good-shortfall note beside a hands-shortfall
  one, ON ONE BOARD, with the inspector open on the good-short row. The ink is a render-site decision
  and no model claim can see it, so the frame and the drawn `Label`'s `font_color` are both asserted.
- **`band_panel_standing_bill` / `band_panel_standing_bill_expanded`** — the `Upkeep:` row and its open
  per-good popover, plus the PNG-less negative that a band owing no good draws no row AND registers no
  caret.
- **`band_panel_kit_expanded` RETIRED** with the `Gear` row's popover. `_assert_gear_breakdown_states_every_kit`
  survives whole, retargeted at `DisclosureController.kit_breakdown_lines` — every claim it made was
  about the COMPOSITION, and that producer is untouched.

**The faction page gained `_assert_faction_standing_bill` and lost the `Kit` row's presence claim.**
`_faction_roster`'s BOTH bands now owe a good, deliberately: on a roster where one band owes, a sum and
its single term are the same number and a page that had stopped summing would render identically. The
shelves are 6.0 and 0.2, so the faction figure (6.2) is distinguishable from the mean, from the worst
and from either band alone — and only the second band is inside the critical runway, which is exactly
the case the alert clause exists for.

> ### ⛔ AN EXPECTATION ASKED OF THE PRODUCER UNDER TEST PASSED ITS OWN FALSIFICATION
>
> `_assert_material_short_note` composed its expected sentence through `HudWorkVocab.material_short_note`.
> With that arm restored to `return ""` the expectation collapsed to `""`, the row's note was `""`, and
> **the claim passed over the defect it exists to catch** — three of the four sibling claims failed and
> this one did not. It composes from `WORK_ROW_MATERIAL_SHORT_FORMAT` and the fixture's own numbers now.
>
> **The hover claim had the identical shape one layer up** and was found the same way: it built a
> tooltip through `under_kept_tooltip` and then searched it for the string it had just handed in. It
> reads the row model's own `tooltip` now.
>
> This is the second instance of the rule already written down in this file for `_assert_map_path_states_kit`
> — *an expectation re-derived through the code under test asserts nothing* — and both were found by
> the falsification pass rather than by review.

**Falsification counts, each defect restored on its own:**

| Defect restored | Failures |
|---|---|
| `_build_price_asides` / `_hold_price_asides` → `[]` | 4 (the pile aside, the hold aside, the stall aside, its WARN ink) |
| `material_short_note` → `""` | 4 (the sentence, the DANGER severity, the hover, the drawn ink) |
| `band_has_material_upkeep` → `false` | 9 band-page (2 row, 2 caret-never-clicked, 5 popover) |
| `FactionRollup._upkeep_line` → `""` | 5 (the sum, the rate, the drill-down size, the per-band runway, the jump) |

## The HARVEST rename's half here (`docs/plan_standing_upkeep.md` §4.9 item 12c)

**MEASURED, BEFORE AND AFTER, ON THIS TREE**: `855 : PASS / 448 assert OK` → `858 / 448`, exit 0 both
times. **NO FRAME ADDED AND NONE RETIRED**; the board's plant rows and the pen row's shortfall
sentence read differently inside the frames they already had.

The three `: PASS` are the material note's two new claims (it does not say the source EATS the good;
it names the remedy) and `_assert_work_sort_groups_by_kind`.

> ### ⛔ CLAIM 4 OF `_assert_work_sort_stable` LOST ITS FALSIFIER TO THE RENAME
>
> *The DEFAULT sort groups by KIND* was made to bite by a managed plant row reading `Tend (…)`, which
> sorts AFTER every `Hunt …` row while its `kind` is still `forage`. Every plant row reads
> `Harvest (…)` now and **`"Harvest" < "Hunt"`**, so label order and kind order COINCIDE on every
> board the shipped vocabulary can produce and a label-only comparator satisfies the claim.
>
> **Measured rather than reasoned**: dropping the kind term from `_work_name_sorts_before` fails
> **exactly one** assertion, and it is `_assert_work_sort_groups_by_kind` — the new synthetic pair
> whose labels run opposite to their kinds — not the mixed-rung fixture that used to carry it. The
> fixture's labels are composed from `WORK_ROW_PLANT_FORMAT` so it still describes a board the game can
> draw; what it can no longer do is falsify.
>
> **THE SYNTHETIC LABELS ARE MARKED AS SYNTHETIC AND MUST STAY SO.** They are the one place in this
> harness where a work row's label is not a string the client can produce, and the reason is written
> at the constants: no shipped label can express the disagreement any more.

**`_material_short_sentence` DROPPED ITS SOURCE-NOUN ARGUMENT and kept its shape.** The ⛔ at its head
— composed from the FORMAT and the fixture's own numbers, **never** through `material_short_note` —
is unchanged and is why the rename could not launder itself through the expectation.

**A RETIRED THING NEEDS A TEST THAT IT IS GONE**, so the retired tail is spelled as a needle
(`MATERIAL_SHORT_RETIRED_EATS_NEEDLE`, `" eats."`) rather than reached through a const that no longer
exists — and it is asserted as a PAIR with the remedy's presence, or *"the sentence lost a clause"*
passes.

**Falsification counts, each defect restored on its own:**

| Defect restored | Failures |
|---|---|
| the retired `a turn this pen eats` tail | **2** here — the EATS needle and the remedy — naming the played sentence |
| `_work_name_sorts_before` drops its kind term | **1** here — the synthetic pair, `(hunt, forage)` |
| `plant_crew_label` → `""` | **0** here, **30** in `ui_preview` (the five states' four surfaces, their agreement claims, the five liveness claims and both rung-blind claims) |
| the card-side material sentence restored | **0** here, **4** in `ui_preview`'s `improvements` |

### Two fixture repairs, both describing a source no server can produce

- **`_band_fixture()`'s forage and hunt rows state a `kit_id`.** `LaborAssignment.kitId` is always a
  real roster id on a source row, so a fixture omitting it left the take picker resolving through its
  FALLBACK on every frame in this file. Each row states its own job's DEFAULT, so **no frame moved**;
  what it buys is that "the picker names the row's kit" is a claim about the row.
- **No fixture states a per-site keeping kit.** The resolver is `resolve_worked_sources`, a
  MEMBERSHIP SET carrying no kit at all — it answers only *does one of the viewer's bands work this
  source*, which gates a build scratch — and a site's keeping tools follow from its own rung and are
  read off the cohort's `pool_toe` (`docs/plan_pool_toe.md` §4). The wire has no
  `upkeep_kit_id` / `upkeep_kit_named`, so a fixture stating them would describe a row no server
  sends.

**`_assert_unstated_upkeep_kit_falls_through` is PNG-LESS and DRIVEN because no fixture here can
render its state.** The wire states `""` only for a source no band works, and every kept source in
this harness is one its band works — so the BUILDER is called directly with the model the wire would
produce. Three claims, the third being what stops the first two passing on a picker that merely
defaults: it is lit, its face names the derivation, and the entry it lit wears the `(default)` mark.

## Every `⌃` opens a track with a rung on it — the run-wide claim, and its liveness half

**The defect it pins is a DEAD BUTTON, which no PNG can show.** A completed Field drew its standing
glyph *and* a `⌃` offering to build a Field; the press reached `_open_rung_track`, `has_track`
answered false over a source at the top of its branch, and the handler returned in silence — an
enabled `Button` with `MOUSE_FILTER_STOP`, so the click did not even fall through to the inspector.
The frame is a perfectly ordinary board.

`_guard_frame_rung_offers` runs from `_save`, beside `_guard_frame_herd_fields` and for the same
reason: a slot that would open nothing fails against the state it drew in. For every slot whose
`WORK_ROW_BUILD_KIND_META` is `OFFER` it re-asks `RungLadder.track` + `has_track` **through the
slot's own model** (`WORK_ROW_MODEL_META`, set beside the build-kind meta), which is the same pair of
calls `_open_rung_track` makes on that model. It presses nothing: a press would float a popup into
the next state's frame, and this file's state order is load-bearing.

**THE FIXTURE THAT WOULD HAVE PINNED THE BUG WAS NOT WRITTEN, DELIBERATELY.** The trigger was a
published meter one `f32` ULP short of the published standing, and the sim can no longer emit it — so
a hand-stamped two-marks snapshot would assert an impossible state. The claim is the *relation* the
fix rests on instead, over the fixtures the run already walks.

**The liveness half is part of the claim.** `_assert_rung_offers_open_tracks` FAILS when the count of
tracks actually opened is zero, because "no row ever contradicted it" passes on a board that never
offers anything, and it prints all four counts either way — currently `68 offer slots over 162
frames, 68 tracks opened, 0 empty`.

### The falsification

| Restored defect | Failures |
|---|---|
| `RungGates.rung_has_room` forced to `true`, so the offer test admits a rung the track has banked | **13** — twelve per-frame failures naming the row and the rung it stands on (all `corral`, `animal:pen` being the top of the animal branch, so a corralled herd is where the empty track lives) plus the run-wide verdict, `12 of 80 rendered ⌃ offer(s) open a destination track with no rung on it`. The offer count rising from 68 to 80 is itself the tell |

## The scout launch sheet's kit picker (`chapters/band_expedition.gd`, the ranging-kit arc)

Three frames — `expedition_kit_ranging` / `_short` / `_none` — appended LAST in the chapter's frame
walk, plus eleven claims. **The three frames are the three things the gear line has to be able to
say**: fully outfitted, short of outfits, and bare-handed on both webs. One frame would pass on a
builder that printed one clause and never reached the others.

- **The picker's CONTENTS are the claim no frame can carry.** A scouting party is never told a kit
  cannot be used, so the block asserts both `expedition` kits are listed AND that NONE is greyed —
  the per-quarry withholding the hunt sheets do must not fire here, and a greyed row is invisible in a
  thumbnail with the popup shut.
- **The gear line is asserted for BOTH webs on the SAME line.** `hint.contains(GATHER_EQUIPPED)` is
  the load-bearing one: a hunt-only line renders a perfectly ordinary hint.
- **THE SIGHT CLAUSE IS ASSERTED AS A PAIR ACROSS TWO FRAMES, which is the only shape that can catch
  it.** `expedition_kit_ranging` must read the EQUIPPED radius and `expedition_kit_none` the bare one
  — and the second claim carries a NEGATIVE half (`not … contains` the equipped clause), because a
  builder that printed one radius whatever is picked satisfies either half alone. The expectation is
  composed through `_expedition_sight_clause`, off `HudComposeVocab.KIT_EXPEDITION_SIGHT_FORMAT` and
  its decimals, so a copy edit moves the claim rather than breaking it.
- **The command claim is a PAIR and PNG-less** — a tail is not a picture. The null pick must emit
  ` kit none` and the DEFAULT pick must emit no tail at all: a builder that always appended satisfies
  the first alone, one that never did satisfies the second. It is driven through the REAL path (the
  Scout sheet on the band's drawer, its send arming the pick, the click on the tile committing through
  `send_expedition_to`) so it covers the whole carry rather than a hand-built dictionary.

**Three harness traps this block walked into, all previously recorded elsewhere in this file and all
met again here:**

- ⛔ **A LAMBDA CAPTURES A LOCAL BY VALUE.** The command witness assigned to a `String` and reported
  that nothing was ever emitted. It is an `Array` box, the container every chapter witness uses.
- ⛔ **INJECTING THE PANEL DOES NOT RENDER THE SELECTION INTO IT.** The dock came up on whatever
  `panel_band()` the walk had left behind — the reference band with 13 of 16 hands assigned — so the
  party stepper capped at 3 and every claim was about the wrong band while looking ordinary. The block
  calls `render_band` explicitly.
- ⛔ **`shortfall_line` IS SILENT ON A BAND THAT STATES NO GEAR LEDGER**, and silence is also what a
  fully-covered party produces. The bare `BandFx.band_fixture()` states no `kit_item_conditions`, so
  the short state photographed a covered party; the block stages `BandFx.with_equipped_kit`, and the
  band's SCARCEST ranging item against a party of nine is what makes the shortfall sentence reachable.

**THE SHORTFALL ARITHMETIC MOVED WHEN THE KIT GAINED ITS FOURTH ITEM, and it moved for a reason that
is not a bug.** `wayfinding` joined `ranging` once the party's observation radius became kit-aware,
and `shortfall_line` counts COMPLETE OUTFITS — the `min` over the kit's whole item list. The harness
band holds 2 sets of wayfinding gear (`BandFx.KIT_SCOUT_HEADCOUNT`) against 4 baskets, so the
wayfinding gear is now the binding item: the covered party is 2 rather than 4, and the short frame
reads `2 of 9 Ranging kits available` where it read `4 of 9`.

**`BandFx.kit_roster_fixture()` gained the `ranging` entry and `none` gained the `expedition` job.**
The ranging kit lists that job ALONE and appears in no hunt, forage, scout or warrior picker
in either harness. It equips exactly ONE axis to a value the roster does not already carry —
`expedition_sight_range`, which no other entry lifts, and which is the point: a sight clause reading
the same for this kit and for `none` would present the fourth item as decoration. Every other axis it
equips is one the roster already reaches, and no reader outside the `expedition` job's own gear line
consults the sight axis — **no frame rendered before it existed changes.**

**`command_guard` drives `send_expedition` with a NON-DEFAULT kit** (`BandFx.KIT_ID_NONE` against
`KIT_DEFAULT_EXPEDITION`), and the verb joined `KIT_BEARING_KINDS`; `xtask/src/command_guard.rs`'s
`kit_token` gained the `SendExpedition` arm, that verb having left the `NotKitBearing` list. Without
both halves the drive would prove only that a line PARSES.

## `band_foreign_beside_own` — the two band tiers in ONE frame (`chapters/band_expedition.gd`)

**One frame and seven `PASS`, appended LAST in the chapter's `run()`** — after the dock is released
and the reference band handed back, so no frame before it moves. `EXPECTED_CHECKPOINTS` 115 → **127**,
RE-MEASURED by raising the const to an impossible number and reading `reached 127` back: the declared
115 was already six under the chapter's real count, so a delta applied to it would have set a floor
the chapter could fall through.

**`_foreign_band_fixture` IS THE CHANGE, and the state it used to stage is one no server can send.**
It published a `⛺` and a `Nomadic band` tooltip; a foreign band's row is an allow-list of six fields
now (`band-readouts.md` → "A FOREIGN BAND'S ROW IS SIX FIELDS"), so the stage went, `activity` went,
and `name` / `band_id` came in. `band_foreign` therefore reads differently in the same frame it
always had — the shape of a fixture that stopped describing the wire.

**THE PAIR IS THE CLAIM.** `band_foreign` renders a LONE rival and is green whether the client draws
one honestly or has stopped drawing bands at all; the new state puts an owned band on the same visible
hex, so the roster carries the redacted row's neutral dot, empty mark column and silent activity slot
beside a full one. Seven claims, and three of them exist only to stop the other four passing
vacuously:

| claim | why it is there |
|---|---|
| the roster lists BOTH bands | the precondition — a drawer saying nothing about a rival is also what a roster that dropped the rival produces |
| the drawer states its `Position` | the one row a redacted cohort can honestly fill |
| no `Food` row, no `Morale` row | their producers read fields a rival's row leaves at DEFAULT; a zeroed `Food 0 (∞)` in healthy green is the client claiming a larder it cannot see |
| the allocation host is NOT visible | no band order is reachable on somebody else's people |
| our own band on that hex still reads Food and Morale, and still offers `Move` | the PAIRED POSITIVE — without it every absence above passes on a drawer that has stopped producing rows at all, the one failure that looks exactly like the fix working |

⛔ **THE ORDERS CLAIM ASKS THE HOST'S VISIBILITY, NOT THE BUTTON'S ABSENCE FROM THE TREE.**
`_render_occupant_drawer` HIDES `%AllocationPanel` for a foreign band rather than emptying it, so the
previous state's `Move` button is still parented under it and a `find_button_by_text` walk finds one
on every frame in the chapter — measured, the first cut of this state failed on exactly that.

> ### ⛔ A UNIT HOLDING A TILE THAT HOLDS THAT UNIT IS A CYCLE, and it reads as a state that did not change
>
> `Hud.show_unit_selection` takes a `duplicate(true)` of the cohort, so a fixture whose `tile_info.units`
> contains the selected band itself makes Godot print `Max recursion reached`, ABORT the copy and render
> the PREVIOUS selection — a perfectly ordinary frame, one state stale. It cost a run. The rows in the
> tile's `units` list are stripped of their own `tile_info` (`_roster_row`), which is the shape
> `MapView` already has: `tile_info` is stamped onto the payload handed out, never onto the rows inside
> it.

## One pick armed at a time, and a hidden sheet does not stay live

Three PNG-less guards, each judged on what ONE targeting click emits and what the banner says:

- **`_assert_verb_pick_replaces_move`** — Move armed through `TargetingController.begin_move_band`
  under an open Scout sheet (the action bar's Move closes the sheet first, so only the entry point can
  put the two side by side), then the sheet's real Send: the banner reads SCOUT, and one click emits one
  `send_expedition` and no `move_band`.
- **`_assert_move_replaces_verb_pick`** — the Scout pick armed, then `begin_move_band`: the banner reads
  MOVE, the sheet's send is drawn un-armed, and one click emits one `move_band` and no scout. The
  optimistic move it records is dropped again (`drop_pending_move`).
- **`_assert_occupant_change_closes_the_verb`** — the Trade sheet open (a second band pushed so there is
  a hex to highlight), the selection cycled to the band's own hex's LAND, then to a HERD on it: each
  time the verb is cleared, the highlight is gone, and `Main.escape_claimant` no longer answers
  `ESC_VERB_FORM`.

`_assert_dock_chart_carries_the_kit` and `_assert_kit_reprices_the_source` are PNG-less arithmetic on
`floor_chart_model`, which the herd sheet draws. There is no hunt verb (`band-city-panel.md` → "THERE IS
NO HUNT VERB").

## The Trade tab's states live in `tools/band_panel_trade_tab.gd` (issue #731)

**A file of its own, run LAST** (`await TRADE_TAB_STATES.new().run(self)` just before
`_assert_pending_assign_rollback`), so the tab's fixtures do not grow this harness and no earlier
frame moves. It is a `RefCounted` handed the harness node (`h`) — the `ui_preview` chapter shape —
and it hands the panel back at the preview canvas, on the Work page, with the reference band.

Its fixture is a five-camp network (one relay, one open-ground link) built off `h._band_fixture()`,
its crossings off `BandFx.transfer_crossing` — the shared decoder-shaped row both harnesses stage.
Three turns: the **busy** one (four goods, one foreign import, one export, plus a `party_home` and a
`dowry_out` the tab must not show), the **fold** one (six imports) and the **busiest** one (eight
goods, fifteen shipments), which is the longest the tab gets. The tab is ONE sanctioned scroll of three
sections now (waiting on an answer, this turn, history) and has no SHORT tier, so a row a list opens
from is scrolled into view first (`_reveal`) and `trade_tab_short` asserts the full page inside a scroll that overflows. The claims a frame cannot make: which causes reached the tab,
the badge rule (the dealings badge, so none with nothing waiting), the three sections in order, the
relay's first hop and the page's one scroll.
The frames are listed in
`band-city-panel.md` → "The Trade tab".

## `band_panel_workings_overstaffed` measures the GEARED cap (issue #663)

`_assert_a_working_flags_the_crew_that_outgrew_it` stages its cut-back pair with a room of `11` over
a bare `2.2` per cutter, so the bare quotient is five, and publishes the sim's geared
`useful_cutters` on the band's two `extract` rows below it (`WORKINGS_WORN_USEFUL`: wood 3, stone 2).
Five cutters on the wood sit BETWEEN the two ceilings, so a roster row still dividing the room by the
bare rate says nothing where the published cap says `overstaffed`. **That premise is asserted, not
trusted**, against a chapter-local bare quotient (`_worn_workings_bare_cap`) — a fixture where the two
ceilings agreed could not say which one the row read. The stone crew sits exactly on its own published
cap and must carry nothing, the pair's negative half.

## `band_panel_scroll_carry.gd` - a scrolled list survives a turn without a flash

A satellite of `band_panel_preview`, appended after every other state so no frame moves. PNG-less, and
about what the player SEES rather than the variable (`band-city-panel.md` -> "One page, one scroll"). The list
has two scrolls (`PageScroll`, and the Work page's `WorkScroll`). For the Work page, the Band page, the Parties
list, the Peoples roster and the Trade page: scroll partway down, push the SAME roster through
`update_band_alerts` (what a turn does), and for each of the first three drawn frames require the same row y,
the same offset and byte-identical pixels. **Preconditions** keep it honest: a real scroll range and a real
offset, else it would pass on an unscrolled page.

**`_drawn_frame` forces its own draw and never awaits `RenderingServer.frame_post_draw`.** macOS posts no draws
for a window that is fully covered (a game running full screen is enough), so that await hung the run there
until the watchdog ended it, on an unchanged tree. It waits on a zero-second timer, which fires after the
frame's processing and deferred layout but before the next `process_frame`; waiting on `process_frame`
instead would let a one-frame-late correction land first and hide the flash.

**The page-change half** (`_page_change`, through the real cycler): the page is scrolled on one band, then
other subjects are visited, and each must start at offset 0, with a destination range that exceeds the offset
left behind, or a carried offset could not show.

**Tribe scout card** (`_assert_tribe_scout_card` in `band_panel_preview.gd`, frame
`band_panel_scout_tribe`): a band in a tribe reads the tribe's range as a read-only `+N tiles · set by the
tribe` (no stepper), says `Tribe range` on the card and names the tribe in the value's hover; its kit picker
still sends `assign_labor ... scout` at the tribe's range. The `tribe_scout` stepper is the tribe page's
(`tribe-panel.md`, asserted in `chapters/tribe_panel.gd`).

## `band_panel_family_limit.gd` - the breeding ceiling's frames (issue #691)

A satellite of `band_panel_preview` in its own file (the `band_panel_trade_tab.gd` shape), appended
after the Trade tab so no earlier frame moves. It stages the world constants (`LineageWorld`) and the
faction names, then renders the FACTION page's Family limit row in each reading (`family_limit_room`,
`_near` with a fading member and the popover open, `_at` kin, `_lost_touch` with a band in its own
group, `_peoples` with another faction fading, `_lifted` row absent), one Band-tab frame
(`family_limit_band_tab`: no row, `Births stopped`, the breakdown's fourth row) and the split sheet
twice (`family_limit_split`, `family_limit_split_free`). PNG-less claims pin the split arithmetic.
**The faction page is entered once through the real cycler and re-entered only when off it** (a second
`CYCLE_PREV` leaves for the last band), and each Band-tab state selects its band on its own hex first:
a popover click re-renders the hosts off the selection.

## `command_guard`'s DIPLOMACY drives (issue #233)

Seventeen commands in one `_drive_diplomacy` (run last; `EXPECTED_KINDS`: `answer_dealing` 7,
`set_accept_own_gifts` 2, `propose_trade`, `propose_treaty`, `send_envoy`, `end_treaty` 1 each,
`set_hospitality` 2, and a second `send_expedition` and `send_trade_expedition`). They replaced a throwaway
test that fed the same lines to `parse_command_line` once. Every drive presses the control a player presses
(a dealing's own `Accept` / `Refuse` / `Counter`, the sheets' commit buttons, the Peoples strip's links, the
gift checkbox, the confirm dialogs) and **states what the line must say just before it presses**
(`_expect`, merged into the emitted entry), because a line that merely parses proves nothing here.

- **Seven answers**: a refusal, a bare accept, an offer's accept with a return drawn from the larder, a
  trade counter (both legs), a treaty counter that keeps the proposal's terms and adds a bundle, and a
  REPLY taken (`Take it`, a bare `accept`) and walked home from (`Reject it`, a bare `refuse`). The
  proposals and replies are pressed on the Trade tab, the treaty proposal on the Peoples tab, and the gift
  setting on the Trade tab.
- **The Rust half checks what the parse recovered** (`faction_addressed_failures`,
  `diplomacy_field_failures`): the dealing id and the kind of answer (`accept` / `refuse` / `counter` /
  `counter_terms`), the people an end or a hospitality line names, its state, the gift setting, a treaty's
  road rights, hospitality and bundle COUNT, an offer's flag, a scout's strangers order and pack, and the
  destination of a proposal, treaty proposal or envoy. **`BandHandle::FactionAddressed`** is keyed on the
  parsed variant (like `PlaceAddressed`), so a band-addressed command cannot be opted out by being
  relabelled, and **a drive that stated no expectation is itself a failure**: a comparison against nothing
  passes everything.
- **The destination is the exact substitution this gate exists for**: the fixture's destination band has an
  entity (`DESTINATION_ENTITY`) that differs from its `BandId` (`DESTINATION_ID`) on purpose, and a line
  carrying the entity parses perfectly and addresses a band that does not exist.
- **The hospitality drive covers both directions and the breach**: toward a people the player had turned away
  (one press, no question) and against the treaty that holds them welcome (a confirm, then the line).
- **Sabotage-verified**: ending the treaty with `other + 1` and proposing to the sending band instead of the
  destination fail exactly those two lines, each naming what was sent against what was composed; unit tests
  (`a_destination_entity_in_place_of_its_band_id_is_a_failure`,
  `a_faction_addressed_line_is_compared_with_the_composed_answer`) pin both comparisons without launching
  Godot. The gate reads **70 commands** on this tree.

## The one People bar's frames (issue #878)

`band_panel_people_idle` (the reference band, 3 idle: the amber card under the People block) and
`band_panel_people_no_idle` (every hand spent: no card, no Idle chip) are a PAIR, and
`_assert_people_bar_is_one_bar` makes the shared claims on both and on the need/homeward states:
the four chips sum to `size`, the Idle chip is `HudBandLaborState.people_idle`, working is
`working_age − idle`, the card exists exactly when idle > 0, and the working chip's tooltip names every
non-zero part of `working_breakdown`. `_assert_faction_idle_card` (on `band_panel_faction`, two bands both
idle) and `_assert_faction_work_idle_labels` (on `band_panel_faction_work`: an idle label per band row,
`N working` in each summary, no bar) cover the faction page; `_assert_idle_card_reason_list` drives the
most-idle-first, capped-at-three `+N more` list over constructed bands. The orb's idle alert is asserted
equal to `people_idle` in `_assert_idle_attention_nets_the_muster`.

## The Scouting range card (#875)

`band_panel_preview._assert_scouting_range_card` runs in the `band_panel_role_kits` state: the title and
`+N tiles` value, the two tooltips, the stepper's command lines (`scout 4` / `scout 2` off a range of 3),
the greyed `+` at `scouting_range_max` and `-` at 0, the three status lines verbatim (the short one amber)
and the pending overlay (range overlaid, crew left at the wire's). The frames `band_panel_scout_none`,
`band_panel_scout_reached` and `band_panel_scout_short` render the card in each state. The fixtures'
scout row carries `scouting_range` / `scouting_reach` / `kitted_staffed` / `bare_staffed` and the cohort
`scouting_range_max`. `command_guard`'s role sweep still drives `scout` as one number on
the shared grammar.

## `command_guard`'s BAND-IMPROVEMENT drives (issue #711)

The drying rack's two command forms are driven through the real `Main` builders, one per band-kind
branch in `BAND_BRANCHES` (today `camp_stores`):

- **`assign_labor <f> <b> band <branch> <n>`** through `Hud._emit_assign_labor` with
  `HudConst.LABOR_KIND_BAND` and workers 0, which is the line the rack's Build button emits. It is the
  twelfth targeted `assign_labor` drive (`ASSIGN_LABOR_GRAMMAR_DRIVES` 12, `ASSIGN_LABOR_EXPECTED` 16).
- **`unqueue <f> <band_id> branch=<id>`** through `BandPanelController._emit_band_improvement_unqueue`,
  a Stop button. It is the fifth `unqueue` form (`EXPECTED_KINDS` `unqueue` 5). The line
  names its band, so `xtask`'s `band_handle` already resolves it and needed no change.

`branch=` is the only `branch=` address the client emits: `work_priority` and `stop_labor` have no
control that names a band improvement, so neither is driven in that form.

## `band_panel_militia_loss.gd` - what a camp fight cost (issue #975)

A satellite of `band_panel_preview`, appended after the family-limit states. One fixture, the Rushford fight of turn 2 (setting 10,
8 can answer, 6 militia fell, 1 wounded back in 3 turns, the camp's whole loss 7). It asserts by text: the Militia card's loss line with and
without `took their place`, the amber `10 set · 8 can answer` and its non-zero causes, the PEOPLE line, the orb's detail (battle reason ahead of
low morale) and that the orb's Jump and the card's link each open the battle panel through `reopen`; after the turn changes, no line and no PEOPLE row, the
card's tooltip carries `Last fight: ...` and the orb falls back to low morale. Frames: `band_panel_militia_loss_short`, `band_panel_militia_loss_folded`.
The orb's shrink is read against the previous snapshot, so the harness hands `build_band_attention` an entry smaller than any pushed size.
