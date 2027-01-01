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


# The selection: what is picked on a hex

**A selection is read on the bottom panel and its big view** (`land-panel.md`). The left card
(`%TilePanel`) holds only a station, the answer to a dealing, a treaty or a warning to leave, and shows only
while one stands (`LandPanelController`; `close_form` is its `✕` and Esc). Scout, Trade and Split stand in the
big view (`land-panel.md`, "The party forms"). Its look is `DetailCardLook`.

The card can also draw the subject's lines as text in `%TileDetail` / `%OccupantDetail`, but only under
`Hud.set_detail_card_open(true)`, which nothing in the game calls: about twenty ui_preview chapters read the
lines there. The player reads the same lines on the panel and its big view.

## Who is picked

`SelectionCardController` holds the hex's roster (bands, herds, armies, battles, the land) and the picked
subject in `HudSelectionState`. The names are on the panel's heading line; a press goes through
`choose_name`. `_selected_subject` says which KIND is picked; `_selected_unit` / `_selected_herd` stay
authoritative for WHICH.

- **The auto-pick is first roster unit → the hex's single army → first herd → the land**, and it fires
  only where the player has not already chosen on THIS hex (`_resolve_auto_selected_subject`).
  `HudSelectionState.choice_tile` is what tells a fresh hex from a decided one: choosing the land clears
  both occupant dicts, so without it the per-snapshot `reapply_selection("tile", …)` steals the selection
  back to the first band.
- **Choosing the land emits `roster_occupant_selected("land", …)`**, and MapView's `"land"` branch clears
  `selected_unit_id` / `selected_herd_id` while leaving `selected_tile`. Without the clear,
  `refresh_selection_payload` keeps answering `kind: "unit"` and restores the band, which makes the land
  unselectable on an occupied hex. Guarded by ui_preview `tile_panel_land_sticky`.
- **The map click reaches the land too.** Select-then-cycle ends on the land stop, which MapView
  announces as `land_selected` → `Main` → `Hud.show_land_selection` → `select_land_subject`. Both ways of
  choosing the land record the choice tile through that one method.
- **Clicking a hex with no band or herd deselects the occupant and keeps the tile selected**
  (`MapView._handle_entity_selection`). Guarded by ui_preview `tile_panel_deselect_keeps_tile`.
- A pick is relayed on `roster_occupant_selected` so the map ring follows; a change of subject emits
  `subject_changed` and `HudLayer` re-renders.

**THE IS-THIS-MINE TEST IS ONE STATIC ON `HudConst`, AND IT FAILS CLOSED.**
`HudConst.is_player_unit(unit)` is a `class_name` static every host calls directly. A row with no
`faction` key is NOT the player's; defaulting it to the player would exempt an unattributed row from
every foreign-disclosure gate.

**THE FAUNA ID IS A DATABASE KEY AND IS NEVER RENDERED** (`game_fowl_27`). It stays data: every
`assign_labor` / `tame` address uses it, and `SourceForecast.herd_display_name` /
`_herd_label_for_id` reach for it only when species and label are both missing. A raiding party's quarry
can be in no live array (herd telemetry is fog-gated, a detached party is not a vision source), so the
party carries `expeditionTargetSpecies` on the wire and `_herd_label_for_id` consults
`HudBandLaborState.expedition_target_label` last.

## The hands on a site count everyone

`SelectionCardController.forage_site_crew` (the hex's foragers across every player band, pending-aware,
plus the site's builders off the LIVE patch lookup, falling back to the tile's
`patch_builders_staffed`) and `herd_site_crew` are the figures the panel prints, with
`forage_site_words` / `herd_site_words` for the split (`1 harvesting · 4 building`). Both sum across
EVERY player band (`_forage_workers_on_tile`, `_hunt_workers_on_herd`): the figure is what the faction
has on that source, whichever band is selected. See `labor-ui.md` →
"ONE CREW FIGURE FOR A SITE".

## The lines the big view reads

`SubjectDrawerController.about_lines` is the line producer behind the big view of what is picked
(`AboutData` → `JobModelAbout`, `land-panel.md`): `_tile_terrain_lines` for the land,
`DetailFormat.herd_summary_lines` for a herd, `BandDetailLines.unit_summary_lines` for a party or another
people's band. A band of ours has none: its page is the band panel's.

- **`_tile_terrain_lines` emits rows and no fog-of-war sentence.** Each unseen state's one sentence is
  `AboutData._ground_rows`'. An unexplored hex produces no rows.
- Sight, Habitability, Climate, Tags and Site come from
  `SelectionCardController.chip_descriptors`, and the biome is the picked name, so the line producer does
  not repeat them.
- **Climate is also the lethal-temperature warning** (`band-readouts.md`): one descriptor carries the
  band, the temperature and, where `TileSurvivability` says the sim is killing there, the death rate on
  its hover. A descriptor is skipped when its field is absent, so a rehydrated tile never shows an
  invented rating.
- **A detail row never restates the identity** (name, size, staffing), and a herd states no `Position`;
  its `Next waypoint` is a different fact and stays.

## Key scripts

| Script | Purpose |
|--------|---------|
| `ui/hud/SelectionCardController.gd` | What is picked on a hex: roster assembly, the auto-pick, the presses on a name, the site crew figures and the facts about the hex the bottom panel reads. It holds the SAME `HudSelectionState` / `HudBandLaborState` instances as `HudLayer`, by reference. `HudLayer._render_selection_panel` stays the orchestrator: it calls `render`, then the drawer's `render_subject_drawer`, then asks the panel to refresh |
| `ui/hud/SubjectDrawerController.gd` | The left card's render: it seats a picked player band as the band panel's subject, mounts the pending verb's form (`_mount_verb_form`, over `BandPanelController.build_verb_form`), caps the card's height (`fit_subject_drawer`), and hosts the line producers `about_lines` answers with. The nodes it writes stay `@onready` on `HudLayer` and are passed in (a `%Name` node loses `unique_name_in_owner` if reparented), and its fit awaits a frame through the injected HUD node |
| `ui/hud/DetailCardLook.gd` | The left card's look: the glass pane behind it, the heading with the `✕`, `LookStyle` theme and type, and `recolor` / `recolor_hex`, which re-ink markup written with `HudStyle` colours |
| `ui/hud/MeterBarArt.gd` | All-static builder of the ONE meter bar: a cached rounded-track runtime image with solid fill stretches, shown through `[img]` |

## The verb form

- The verbs are the bottom panel's and the Band panel's action bar's, built from
  `HudComposeVocab.BAND_VERBS`, with the `enabled` predicate `BandPanelController.verb_enabled` and the
  dispatch `dispatch_verb`, so the two surfaces cannot offer different verbs or gate one differently.
- **A pending verb's form mounts only for the band it is FOR** (`_verb_form_matches`): another band on
  the hex, the land or a herd never show it. `render_subject_drawer` detaches the previous form FIRST,
  synchronously (`BandPanelController.detach_verb_form`), because it may hold a focused cargo field whose
  `focus_exited` must land inside the teardown window.
- **Scout, Trade and Split are drawn by `BandFormController` in the big view**, over the same pending verb; the
  card mounts the others.
- **The form's target is a map click that selects nothing** (`targeting.md`), so the form is still pending
  while the player picks.
- **The Band panel's subject stays on the sender** while a verb is pending for it
  (`BandPanelController.holds_panel_subject`).
- **The form drops when the selection leaves its hex**: `HudLayer`'s `show_tile_selection` /
  `show_unit_selection` / `show_herd_selection` / `clear_selection` call
  `BandPanelController.note_selection_tile`. The per-snapshot `reapply_selection` does not.

## A DISABLED CONTROL SAYS WHY

**Every greyed control's hover names the reason it is greyed, in plain words, and what to do** —
`No free workers — take someone off a work row to scout.` A greyed face whose hover only names the
control reads as a bug. One clause per failed condition, each on its own line, all of them leading
the hover with the control's ordinary tooltip after (`HudWidgets.disabled_tooltip`; the separator is
`HudWorkVocab.DISABLED_REASON_SEPARATOR`). An enabled control keeps its ordinary tooltip unchanged.

- **The reason comes from the gate that greys the control, never from a second test.** The band verbs
  ask `BandPanelController.verb_block_reasons`, and `verb_enabled` is that list being empty;
  `verb_tooltip` composes the hover for both the bottom panel's verbs and the Band panel's action bar. The
  queue arrows and cargo steppers take a `blocked_reason` whose emptiness IS the enabled state.
- **The panel's action bar carries a live hover.** `BandCityPanel.register_action` takes an optional
  `live_tooltip` Callable re-asked wherever `enabled` is (`refresh_actions`), because the reason moves
  with the band the predicate reads. It changes text only, never geometry.
- **The shared stepper explains both buttons.** `HudWidgets.add_stepper_controls` hovers a greyed `−`
  with `STEPPER_MINUS_AT_ZERO_REASON` on its own and a greyed `+` with the caller's
  `plus_blocked_reason`; `build_party_stepper_row` defaults that to `PARTY_AT_MAX_REASON` and the Split
  form passes `SPLIT_AT_MAX_REASON`. A caller that greys a `+` without a reason leaves it silent.
- **Godot shows a tooltip on a disabled `Button`** — the face still takes the pointer. `ui_preview`'s
  tile-panel chapter (`_assert_greyed_verbs_say_why`) hovers a greyed Scout through the real input
  pass and reads the engine's tooltip popup back. That hover has to run the clock: the harness
  freezes `Engine.time_scale`, and the viewport's tooltip delay is a scaled timer that never fires at
  `0`.

## ⛔ THE DRAWER FIT MEASURES AFTER THE FRAME'S SORT, NEVER BEFORE IT

A rebuild of the Split form can leave a band of empty space
under its last line. **The mechanism:** an OS click lands in the frame's INPUT step, so the form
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
- Every form the left card holds mounts in this one drawer (`_mount_verb_form`), so the one fit covers them
  all.


## ONE ROW PER LIVE METER, AND THE TURNS LEAD IT (issue #545)

`docs/plan_unit_costed_work.md` §11 put a rung's SIZE on the source's rows — a rung declares a fixed size in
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

**Both webs, identically, through ONE composer** — `DetailFormat.rung_row_value`, which the
land's `Cultivation` / `Field` rows and a herd's `Husbandry` / `Corral` rows all render
through, so a rung's state cannot be worded one way on a patch and another on a herd. The plant side
reads `Cultivation ≈50 turns (0%)` / `🌾 Tended 100%` / `🌾 Tended 92% ⚠`.

- **THE PERCENTAGE STAYS ON A BUILT RUNG, and it is not decoration.** A completed meter sits exactly
  at its own cost, so `92%` is a rung that has ALREADY begun eroding — the one number on those rows that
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
> blocked build call it — these rows and the Work row's tooltip, the date column having room for
> the headline alone.
>
> **THE `escapement` REASON CARRIES ITS DEPENDENCY AND ITS NUMBERS** (found in playtest: a Tame Wild
> Boar read `Blocked 3%` over *"Fewer animals here than you leave standing."* and the player could not
> tell why). The rung builds only while the crew is actually taking from the source, and the take room
> is `max(0, B - floor x K)`, so the sentence says both: `Builds only while you hunt it — 61 here, you
> leave 67 (50%) standing.` (plant: `…harvest it — 12 here, you leave 15 (50%) standing.`, from
> `BUILD_BLOCKED_ESCAPEMENT_*_FORMAT`). The figures are in the units the source's own stock row prints —
> a herd counts bodies (`Herd 61 / 133`), a patch is whole biomass — the middle one is
> `ceil(floor x ceiling)`, and the percent is the floor of the assignment working the source
> (`HudBandLaborState.working_floor_hunt` / `_forage`; the Work row passes its model's floor). They
> are composed in `DetailFormat.escapement_reason_numbers`, threaded through `build_blocked_lines`'
> `leave_floor`; a caller with no floor (or a source with no ceiling) gets the numberless
> `BUILD_BLOCKED_ESCAPEMENT_HERD` / `_PLANT` sentences, which keep the dependency. **The sentence is
> still ONE sentence.**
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
> staffing and a client guessing from a crew disagreed with the quote.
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
> **THE HOVER IS WHERE THE REMEDY LIVES**, the mark being two words:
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

`round()` is what let that Field print `100`: 0.9997586 rounds up, and the row then read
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
> **`buildTurnsRemaining` describes ONE rung — whichever `build_verb` names — and a source has two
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
> **No shortfall figure and no countdown appear on these rows.**
>
> `UPKEEP_RISK_ROW`, `UPKEEP_LOST_SOON_FORMAT`, `UPKEEP_LOST_NOW_FORMAT` and `at_risk_lines` are all
> retired. Two of those formats were the last player-facing uses of the word **rung**, which the
> player never sees anywhere else — they see Cultivate, Sow, Tame, Corral.
>
> - **THE COUNTDOWN SURVIVES ON THE WORK BOARD'S HOVER AND NOWHERE ELSE**, and the asymmetry is the
>   design rather than an oversight: the board is where staffing is decided *this turn*, so *how long
>   you have* is actionable there; on a source's own rows it is a number you cannot act on. **One producer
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
  source's own rows are therefore where that mark is interrogated**, and the words are the work row's,
  so the two surfaces cannot phrase one hazard differently.
  - **`under_kept_note_for_source` exists because the two kind vocabularies COLLIDE SILENTLY.**
    `SOURCE_KIND_HERD` is `"herd"` and `LABOR_KIND_HUNT` is `"hunt"`, so handing a source kind
    straight to the labor-keyed picker answers with the PLANT web's sentence on an animal source — a
    wrong answer that looks like a right one. It delegates rather than re-spelling the pair.
  - **A BLOCKED BUILD SUPPRESSES IT**, because `build_blocked_lines` is already saying it on the row
    the countdown is about; both would be one instruction twice on one card.
  - Asserted on `improvement_rung_slipped` and sabotage-verified by dropping the append — exactly
    that one claim fails.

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
**`tile_meter_rotting`** / **`tile_meter_blocked`**
(`chapters/improvements.gd`) carry the plant hazards as WORD-AND-TINT markup — ONE patch at ONE meter
value, with only the band's assignment and the published sentinel moving. `tile_meter_held` and
`tile_meter_never` are judged as a PAIR, since they are one step apart and the whole claim is that
they read differently; `tile_meter_blocked` carries its own PNG-less negative — the same `-4` with the
keeping PAID, which must render the hazard row and no remedy line at all.
`tile_two_meters_live` is the both-rows frame, and its third claim is the SILENCE: a patch whose
keeping is paid must carry no mark on either row, or the mark means nothing on the states that do.
`improvement_unstarted_standing_price` is the pre-commit quote (see `labor-ui.md`). `herd_corral`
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
  missing arm paints a quote `HudStyle.HEALTHY` off a number that does not exist. `-5` answers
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
| `build_countdown_value` / `build_completion_value` / `rung_row_value` | all delegate to it | unchanged — the source rows and the Work row's date column follow for free |
| `DetailFormat.build_turns_clause` | `<= BUILD_TURNS_NONE_TO_STATE` | unchanged — no clause, which is right |
| `rung_value_hex` | the one tint rule | unchanged — neutral by the needle test |
| `HudWidgets.improvement_pace_color` / `_stops` | read `build_pace` | unchanged — neutral once the arm exists |
| `SourceForecast.floor_climbing`, `husbandry_payoff_lines` | `> 0` guards | unchanged — every negative already excluded |
| `MapView` `patch_build_turns_remaining` | verbatim `int` copy | unchanged — the family must survive the copy as itself |
| `RungLadder` leg turns | a different wire field | out of scope — the sim's leg publisher has no `-5` arm |

### A build DECLARED with nobody on it is a fourth state, and it said nothing at all

The `-1` rule above is right and it left a hole. A source **whose build nobody has staffed** answers
`BUILD_TURNS_NO_ESTIMATE`, correctly — nobody has promised anything there — so every meter surface
rendered no line; and a rung row is gated on `progress > 0`, so at a meter of zero the source's
rows rendered **no row either**. Reported from play: declare a Cultivate with no builders
on the site's crew and everything reads as though work is under way — the quote saying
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

- **The land's rows** render the rung row, valued
  `DetailFormat.BUILD_UNSTARTED_VALUE` (`⚠ Not started — no builders assigned`) in WARN. Above zero
  the row is the wire's own verdict, and the **real build crew** chooses only the WORDING of
  `BUILD_METER_HOLDS`: a crew treading water, or a build parked on purpose. **It was a bool meaning
  *this rung is the one in flight*, which is a different question** — found by review, and it parts
  from the crew on a state this arc built a whole readout for: a completed Cultivate that later erodes
  below its retention bar carries no declared improvement (completion clears it), so the bool could
  answer *staffed* on a meter nobody is touching and the row wore the amber `⚠ ∞ turns` where the
  deliberate-hold `Held at 92%` belongs. `SourceForecast.build_crew_staffed` is the count both webs
  pass.
- **A herd's rows** take the rung as a parameter — `herd_summary_lines`' trailing
  `unstaffed_build`, and since §4.6a the `build_crew` beside it — because a pure producer over one herd
  dict cannot see the player's labor row. **On this web `HOLDS` always means parked**: no animal rung
  declares a `meter_decay`, so an animal meter never goes backwards and no crew can be treading water
  on one.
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
`building_rung` beside it on the land's rows — a fresh commit has no confirmed declaration yet, so this
reader answers nothing.

**The crew also chooses only the WORDING of a verdict the wire already computed** (`BUILD_METER_HOLDS`
is a crew treading water or a build parked on purpose), and that verdict was resolved against the
confirmed crew. Reading an optimistic crew there would classify last turn's number with next turn's
hands.

**Declaring with no hands free stays LEGAL, and stopping is `unqueue`.** Declaring costs nothing and
loses nothing while the build waits for hands;
`unqueue <faction> <source>` withdraws it. The bug this state was written for was that a
declaration was invisible, not that it was possible, so nothing here blocks a declaration.

## Army rows on the hex (#850, #984)

The panel's names carry **one army row per people** on the selected hex
(`ArmyTree.armies_on_tile`, reached through a provider `Hud` hands `SelectionCardController`, which holds neither the army nor
the order of
battle). Mine reads `<name>`: the lowest unit above all of my units there in the order-of-battle tree, or
`N units` when that is the people's box; the count is total soldiers, the hover states unit count, soldiers and the shared
status. Another people's reads `<people> army` with its sighted units' summed size, the hover stating unit count and in
sight / last seen N turns ago. Choosing mine lights `HudSelectionState.SUBJECT_ARMY` holding my row — its lines are `HudArmyVocab.own_card_lines` (Army, Soldiers, Units when more than one, Status when shared; no Attack) — and opens the order of battle on the row's unit (`army_unit_requested` →
`OrderOfBattleController.show_unit`), from the map ring stop and the panel row alike; rows are lit by `ArmyTree.occupant_key` match on both sides. `refresh_army` leaves an own army alone; `refresh_own_army` (called from `Hud.update_army`) re-selects it while my units remain on its hex and falls back to the land when none do. Choosing another people's lights `SUBJECT_ARMY` too: a read-only
sighting of that people's FIRST sighted unit, described below. An army takes no form, so the left card draws
nothing for it (`SubjectDrawerController._hide_drawer`).
**A SIGHTING IS A SCOUTING REPORT** (`docs/plan_battles.md` → "Decided: what a sighting tells (#971)"), read on the
panel (`LandPanelController._army_facts`: the Strength, Soldiers, State and How sure columns, and the heading's
Attack / Send recon / Recall recon) and in its big view (`AboutData`: People, Doing, Strength, Soldiers, Readiness and
their orders). The warning and At-the-gates cards' *See their army ›* link picks the same army
(`CampThreatCard.see_army_requested` → `CampStoryController.see_army_requested` → `Hud.show_sighted_army`, which asks
the map to select the army's hex, then `SelectionCardController.show_sighted_army`; the controller finds the sighted
entry first, so a unit gone from the list emits nothing). The wire has no `size`: the count is `size_low`..`size_high`,
shown by `HudArmyVocab.range_text`; numeric uses (odds, symbol peaks, the row's `warriors`) read `size_high`, and
`ArmyTree` rows carry `warriors_low` beside it.

- **Doing** is `HudArmyVocab.enemy_status` → `{tone, text, detail}`: raising / marching on a camp with turns away /
  marching with a heading / at a camp's gates / in battle / going home / last seen turn T · N turns ago.
- **Strength** is the `strength_low`–`strength_high` range, "our best guess" or "exact count". Ours
  (`CampStoryController.camp_view`, the band's `camp_strength`) is marked on the column only for OUR camp the army
  closes on or stands at the gates of. With no weapons read (`has_strength` false) it says "Not enough to judge", its
  hover "Get within N hexes to see their arms" (`HudArmyVocab.intel_weapons_tiles`, off `army_learning`).
- **Soldiers** carries the two commonest seen weapons (`HudArmyVocab.soldiers_line`); a recon entry reads `hands` and
  has neither Strength nor Readiness.
- **Readiness** is the word Fresh / Worn / Battered with "N wounded" and "Tired", and the turn it was read when that
  was not this turn; unread it is "Unknown" with how close to get.
- **Their orders** are the turns followed, then Stance, Front line and Pursuit, `unknown` until learned.
- **Recon** is `CampStoryController.send_recon` (the same `send_expedition ... follow` the warning card sends,
  recording the warning's answer only when the army is closing) or `recall_recon` when a party of ours follows it; no
  verbs for an army out of sight.

**A FORCE** is read instead of one unit when the hex holds two or more in-sight `kind` army sighted entries of one
faction (`ArmyTree.force_members` / `is_force`). `SelectionCardController._select_sighted` puts the members on the lit
army under `FORCE_MEMBERS_KEY`, and `refresh_army` keeps the force following each new sighted list. The title is the
leader every unit shares when EVERY unit is made out (`ArmyTree.force_title`), else `<people> army`. Strength is the sum
of the units' ranges, shown only when every unit has one; Readiness is the mean weighted by `strength_high` over the
units that have one, the wounded summed. The big view's **Units** rows are `ArmyTree.force_rows`: leaders over their
units, largest first, each made-out unit with its range and learned orders and a link that picks it alone
(`SelectionCardController.open_force_unit`); units not made out fold into one "Can't make them out" row. Attack and
Send recon act on the force's largest unit (`ArmyTree.force_target`: highest `strength_high` among those with a
Strength read, else highest `size_high`). Chapter: `ui_preview/chapters/enemy_army_card.gd`.

A hex with exactly one army row and no band selects it on arrival. A row click emits
`roster_occupant_selected("army", ArmyTree.occupant_key(row))`, which re-anchors the map's select-then-cycle on the army
and clears its band/herd ids, so the next snapshot's `refresh_selection_payload` cannot restore a stale band over the
pick. The map reaches the same rows through `army_selected` → `Hud.show_army_selection` → `apply_army_row` (the row
click's HUD half, no echo back); `reapply_selection("tile")` keeps a lit army on its own hex; `_resolve_auto_selected_subject`
leaves an army subject alone; the lit army follows each new `sighted_armies` list and falls back to the land when it
leaves it. A unit that is an army's march party is not a band, so it is never in Bands (`map-renderers.md`).

An **emptied home guard** (a garrisoned unit with `warriors` 0 and `soldiers_want` above 0, `ArmyTree.is_emptied_guard`) is still listed by `ArmyTree.units_on_tile`, so its hex shows an own army row reading the unit's name and a count of 0; a unit with 0 soldiers and 0 wanted, and a unit out in the field with none left, is not listed. The map draws it as a red shield (`map-markers.md`).