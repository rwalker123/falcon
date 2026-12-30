---
paths:
  - "clients/godot_thin_client/src/scripts/ui/hud/{AttentionController,TurnOrbController,hud_attention_vocab}.gd"
  - "clients/godot_thin_client/src/scripts/ui/TurnOrb.gd"
---

<!-- Extracted verbatim from lines 176-177;201-201;3193-3290 of clients/godot_thin_client/CLAUDE.md at blob 20553fb8f9b193b80338a8c06765d511b81b601e
     (the PRE-SPLIT original — read it with `git cat-file blob 20553fb8f9b193b80338a8c06765d511b81b601e`;
     clients/godot_thin_client/CLAUDE.md itself is now the hub, where the routing table lives).
     Regenerate with scripts/split_claude_md.sh -->

# The turn orb and the attention model

## Key scripts

| Script | Purpose |
|--------|---------|
| `ui/hud/TurnOrbController.gd` | `RefCounted` controller (HUD decomposition Phase 1b, `docs/plan_hud_decomposition.md`) owning the **turn-orb / attention / fork** cluster — the orb wiring, the narrative-fork panel (The Telling), and the attention-registry ASSEMBLY (`_push_attention` folds the band/expedition half + the snapshot-driven `_pending_fork_attention` fork producer into ONE `TurnOrb.set_attention`; the fork row `blocking`s the orb's `Advance ▸` — the client-side end-turn gate). Hud holds it as `_turnorb`, constructed in `_ready` AFTER `_telling` + `_command_feed` (it needs both), handed `turn_orb` + the HUD CanvasLayer (`self`, the host it `add_child`s the fork panel into, since a RefCounted can't). Owns `_pending_forks` / `_stance_axes` / `_band_attention` / `_auto_opened_forks` / `_fork_panel` (all moved off HudLayer). Keeps thin reflective delegators for the five methods Main reaches by reflection (`update_pending_forks`/`update_stance_axes`/`update_voice_medium`/`has_pending_fork`/`note_unanswered_fork`). **Emits its OWN signals; HudLayer RELAYS each** (the controller never emits a HudLayer signal): `answer_fork_requested` → `HudLayer.answer_fork_requested`, `advance_requested` → `next_turn_requested.emit(1)` (after `_telling.reveal_newest()`), `focus_requested(x,y)` → `AttentionController.on_turn_orb_focus`. **Two seams to band/labor live in `AttentionController`, not here:** `HudLayer.update_band_alerts` builds the band half via `AttentionController.build_band_attention` and feeds it here through `set_band_attention(attention)` (the write half of `_band_attention`; the two internal callers push directly), and the orb's "Jump →" band routing (`AttentionController.on_turn_orb_focus` → `_awaiting_expedition_at` / `_starving_pen_at` / `BandPanelController.focus_labor_source`) lives on that controller, reached through the relayed `focus_requested`. `set_turn` forwards to the orb so `update_overlay`'s fan-out no longer touches the node directly. `note_unanswered_fork` routes straight through `_command_feed.note`. Behaviour identical to the old inlined turn-orb code |
| `ui/hud/AttentionController.gd` | `RefCounted` controller (HUD decomposition, `docs/plan_hud_decomposition.md`) owning the OTHER half of the turn-orb attention model from `TurnOrbController` — **PRODUCING the band/expedition attention rows and ROUTING their "Jump →"** (the orb WIDGET, the fork producer and the registry ASSEMBLY/fold stay on `TurnOrbController`). Hud holds it as `_attention`, constructed in `_ready` AFTER `_bandpanel` (its expedition/pen jumps reuse the panel's own focus paths). **`build_band_attention(player_bands, player_expeditions)`** builds the five producers — the three inline band ones (1 starving / 2 losing-population / 3 idle-workers), 5 `_starving_pen_attention`, then 4 `_awaiting_orders_attention` — in the exact append order the old `update_band_alerts` loop produced; `HudLayer.update_band_alerts` hands the result to `_turnorb.set_band_attention(...)`. **THE ATTENTION BUILD MUST RUN BEFORE INGEST:** Producer 2 reads `_band_labor.prev_band_sizes()`, which `ingest_snapshot_bands` OVERWRITES for next turn, so `update_band_alerts` was restructured into a PURE roster-split loop → `build_band_attention` → ingest (a read-before-write — build before ingest, or every band silently stops reporting decline). `build_band_attention` deliberately does NOT ingest — that stays on `HudLayer`. `band_number == i + 1` (the resident band's positional counter, matching the band-picker + panel header). Jump routing (`on_turn_orb_focus` → `_awaiting_expedition_at` / `BandPanelController.select_expedition`, else `_starving_pen_at` / `BandPanelController.focus_labor_source`, else the fallback) lives here now, wired to `_turnorb.focus_requested`. **THE INJECTION SURFACE IS ONE CALLABLE** — `_herd_label_for_id` (stays on HudLayer, reads three collaborators, reached through a typed adapter since `Callable.call` returns `Variant`); `HudBandLaborState.labor_assignments_of` is a public `static func` reached as a class-name static (the `DetailFormat` idiom — no injection). **It emits its OWN `alert_focus_requested`, RELAYED by HudLayer** (the `TurnOrbController` pattern; a second relayer into that one signal alongside `_bandpanel`'s is fine — Main connects to it once). Collaborators: `_band_labor` + `_bandpanel`. Behaviour identical to the old inlined producers |
| `ui/TurnOrb.gd` / `ui/TurnOrb.tscn` | The bottom-right **turn orb** (replaces the old "Advance Turn" button): calm cyan pulse when the attention registry is empty, else a severity-tinted count badge + a reasons popover (see "Turn orb & attention model"). **THE TURN NUMBER IS ON THE FACE** — the `Turn N` caption that used to sit to the orb's LEFT is gone (and `CLUSTER_WIDTH` fell from 260 to `ORB_DIAMETER + EDGE_MARGIN_RIGHT` = 116 with it, which is what stops the orb reading off-centre in a dock-row rail; the count badge is drawn INSIDE `_orb_area`, so nothing overhangs and no extra width is needed for it — the right inset stays IN the width because the cluster is the right-flush `BottomBar` child and `_layout`'s own right offset would otherwise squeeze the orb by 16px). **The word `TURN` sits ABOVE it, CURVED along the face's own circle** (`TURN_WORD`, uppercase to match this HUD's eyebrow vocabulary — `WORK` / `PARTIES` / `AT THE FIRE`), wearing the current accent at `TURN_WORD_ALPHA` so it inherits the calm-cyan / severity tint while staying subordinate: the number is the information, the word is only its label. **Four things about it are load-bearing.** (1) **IT DRAWS IN ITS OWN OVERLAY, A `Control` CHILD OF `_face`** — never in `_on_orb_area_draw`: `_face` is a child of `_orb_area`, so every draw command `_orb_area` issues (the pulse, the base ring, the count badge) renders BEHIND the face's stylebox, and the word drawn there would be invisible under the filled face. The overlay is `PRESET_FULL_RECT` + `MOUSE_FILTER_IGNORE` with `draw.connect(_on_turn_word_draw)`, reusing the exact `draw.connect` idiom already in the file — no new script, nothing relocated. (2) **Curved text is not a `Label`** — it is per-glyph `draw_char` with a per-glyph rotation (the "hand-draw it rather than fight a font" idiom `MagnifierButton` establishes), and **every advance comes from the FONT** (`get_char_size`), never an assumed uniform width, or the letters space unevenly and the word looks drunk. `turn_word_metrics()` is the ONE place that arithmetic lives (advances → `arc_length = Σ advances + TURN_WORD_TRACKING × (n−1)` → `arc_angle = arc_length / radius`, radius = `FACE_DIAMETER × 0.5 × TURN_WORD_ARC_FRACTION`), read by BOTH the draw and the ui_preview guard so the guard cannot measure something the renderer does not. Canvas +y is DOWN, so the apex is `-PI/2`, the run starts at `-PI/2 − total/2` (centred on the apex, measured: midpoint −89.2°), and each glyph is placed at `centre + radius·(cos a, sin a)` with `draw_set_transform(pos, a + PI/2)` — baseline tangent to the arc, glyph upright relative to it. (3) **`draw_set_transform_matrix(Transform2D.IDENTITY)` AT THE END IS MANDATORY** — a transform left set corrupts every subsequent draw call on that canvas item. (4) **The word draws iff there IS a number to label** (`_show_turn_word`, now `_anim_phase == ANIM_NONE`): the number never leaves the face, so the one case with nothing to label is the resolve animation, which scatters it onto the orbit ring — hovering does NOT hide it. Deliberately ONE named branch, so a later "TURN ‣‣" verb phrase is a one-line flip. The overlay `queue_redraw()`s from **both** `_refresh_face_text` (hover + registry change) and `_style_face` (accent change) — a stale word beside a re-tinted number is the likeliest bug here. **Tuned by rendering, and `TURN_WORD_FONT_SIZE` (11) is the TOP of the usable range**: at 10px the run is legible but thin at a 1:1 raster; at 11px the run spans 84° of the circle, its ink reaches 31 of the face's 37px radius (≈4px clear of the 2px border) and sits **8px above a 30px number's cap line, 11px above a 4-digit 23px one**. ui_preview asserts the ARITHMETIC (drawn pixels cannot be asserted): `arc_angle < TURN_WORD_MAX_ARC_ANGLE` (a third of the circle — a word wrapping past that is a font/tracking bug, deliberately NOT clamped, since silently squeezing a broken layout hides the fault) and `radius + ascent ≤ FACE_DIAMETER × 0.5` (34.9 of 37 at 11px, so ~2px of headroom — a bump needs the frames re-read), plus the two VISIBILITY invariants, which is where the old "hides on the glyph swap" assertion went: hovering does NOT hide the word, and the word IS hidden while the number is scattered (driven through the real gate — a face click — then settled back). **Its type size is MEASURED, never tabled** (`_turn_font_size`): step down from `TURN_FONT_SIZE_MAX` (30) until `font.get_string_size(...).x` fits `FACE_DIAMETER * TURN_TEXT_WIDTH_FRACTION`, floored at `TURN_FONT_SIZE_MIN` (13) — a per-digit-count table drifts the moment the theme font changes, and one fixed size either clips turn 1200 or wastes the face on turn 1. Measured: 1 / 47 / 999 all sit at 30px, **1200 steps down to 23px** and fits at 53 of 53. `_style_face`'s `font_color = accent` is untouched, so the number carries the same calm-cyan / severity tint the glyph did. **THE NUMBER NEVER LEAVES THE FACE, AND THE HINT BELOW IT FOLLOWS THE CLICK SEMANTICS** (`_refresh_face_text`) — `_on_face_pressed` BRANCHES on the registry, so the face must not promise what a click will not do; but the number is the information the orb exists to show, and swapping it away to say so was the wrong trade. The affordance is a small glyph BELOW the number instead, drawn in its own `_face_hint` overlay and appearing on hover: registry **EMPTY** → `HINT_GLYPH_ADVANCE` (`▸▸`), tooltip names the turn it advances TO; registry **NON-EMPTY** → `HINT_GLYPH_REVIEW` (`▴`) — an UP-caret, because the reasons popover opens ABOVE the orb, and deliberately NOT the advance pair, which would promise an advance the click does not perform — tooltip names the count and "click to review"; **RESOLVING** → no hint at all, the face is not clickable. **Both glyphs are geometric-shapes triangles, and that is a RENDERING decision, not a style one**: the old face-filling affordance was `‣‣` (U+2023, the triangular BULLET) at 26px, which it could afford with the whole face to itself — a bullet's ink is only ~0.2em, so at hint size it rasterizes to two featureless blobs (rendered, seen, replaced by U+25B8, the glyph `ADVANCE_LABEL` already wears). **Tuned by rendering**: at `HINT_FONT_SIZE` 22 with `HINT_BASELINE_FRACTION` 0.89 the hint's ink sits **5.1px below a 30px number's baseline and 6.9px clear of the 2px border**, an even split of the 17.9px band; at a 4-digit 23px number the gap above opens to 8.1px and the border clearance is unchanged, because the hint is positioned off the FACE, not off the number. Re-evaluated from `set_turn`, the hover handlers, **`_recompute`** and every animation transition, so entries arriving while the pointer rests on the face cannot strand a hint. Verified by ui_preview `turn_orb_turn_4digit` (the four-probe fit assertion **plus the curved word's three**, judged for clearance at TRUE size on that frame — the widest number is the tightest case) with `turn_orb_fork_blocks`' click-semantics assertion unchanged, and by `band_panel_dockrow_bottom` (the orb as it actually reads in the dock row's rail, at 1:1). Re-emits `focus_requested` (jump) / `advance_requested` so Main's advance/jump wiring is unchanged; palette from `HudStyle`, all geometry/severity/kind as named constants ; the attention contract also carries an optional **`blocking: bool`** (default false) — the **end-turn GATE**: while any entry sets it the popover's `Advance ▸` is `disabled` and wears the reason. A **non-locating** row (`x < 0`) now emits **`panel_requested(kind)`** instead of a jump, so the orb never learns what a fork is |
- **Band alerts → the turn orb** (`Hud.gd` `update_band_alerts`, dispatched from `Main.gd` on the
  snapshot `populations`): the standalone left-dock **Alerts panel was removed** and its alerts folded
  into the turn-orb attention model (see next bullet). `update_band_alerts` is now a **PURE roster-split
  loop → `AttentionController.build_band_attention` → ingest**: it splits the player faction into
  bands/expeditions, then the controller PRODUCES the orb's `attention` array, then `_band_labor` ingests.
  **The build must precede the ingest** — Producer 2 (losing-population) reads `prev_band_sizes()`, which
  `ingest_snapshot_bands` overwrites, so a read-before-write ordering is load-bearing (the whole reason the
  loop was restructured). The producers + their Jump routing live in `AttentionController`, NOT here (see
  its Key Scripts row). NOTE: cohorts carry no top-level band label in the snapshot — names fall back to a
  positional "Band N"; a server-side band-label field would make names authoritative.
- **Turn orb & attention model** (`ui/TurnOrb.gd` + `ui/TurnOrb.tscn`, last `BottomBar` child;
  `docs/plan_hud_nav_turn_orb.md`): the bottom-right orb replaces the "Advance Turn" button and
  is a **generic attention hub**. Readiness = the attention registry is **empty** → a calm cyan
  `SIGNAL` pulse ("nothing needs you"); any entries → the pulse stops and a **count badge** tinted
  by the highest severity shows. **The orb face always advances the turn** (`_on_face_pressed`): with
  an **empty** registry the click emits `advance_requested` directly (no popover — an empty popover has
  nothing to review, and once mis-stretched to full height it pushed its own `Advance ▸` footer
  off-screen, trapping the player); with **entries** it toggles a **reasons popover** (built at
  runtime, `HudStyle.card_stylebox()`) — one row per entry (severity stripe + kind icon + label +
  detail + right-aligned `Jump →`), highest-severity first, plus an `Advance ▸` footer. **The popover's
  catcher and popover live in the HUD's popover layer** (`HudLayer.popover_layer()`, handed to the orb as
  `popover_host_provider`), the top-most container above the stage and the docked chrome, so a stage card never
  covers or takes its clicks; harness queries for popover content search that layer, not the orb. The orb
  knows nothing about producers; it renders a list of generic **Attention** dicts:
  `{kind, severity ("ready"|"info"|"warn"|"critical" → READY/SIGNAL/WARN/DANGER), label, detail, x, y}`
  — **`ready` is the BOTTOM rung and it means SATISFIED**, a standing requirement the player has
  finished meeting (the opening loadout's is the first; `.claude/rules/client/starting-loadout.md`).
  It loses the orb's accent to every other rung, so a real warning anywhere still owns the face, and
  it paints the orb only when it is the highest entry present. ⛔ **Its arrival is why every entry in
  `SEVERITY_RANK` is now >= 1 and the scan seeds at a named `RANK_NONE`**: `_highest_severity_color`
  replaces only on a STRICTLY greater rank, so a rank-0 severity could never paint the orb whatever
  colour it mapped to — the ladder was shifted up rather than the new rung taking that 0. The seed
  change also means an UNKNOWN severity now paints in the fallback ink instead of leaving the orb on a
  colour no entry asked for. Where
  `x < 0` = non-locating (renders `Open ▸`, a no-op stub for now), and a non-locating row may carry
  one more optional field — **`panel_subject`, WHICH SUBJECT WITHIN THAT PANEL** (`HudAttentionVocab.
  ATTENTION_PANEL_SUBJECT`). `panel_requested` used to say only which KIND was pressed, which is all a
  producer whose panel has ONE subject needs; the outfitting picker has a window per BAND, so a row
  pressed without its own subject opened whichever band the card happened to be showing — a button
  that goes somewhere else, invisibly, because two rows of one kind read alike. **The orb carries the
  value and never reads it** (`TurnOrb.PANEL_SUBJECT_NONE` for the producers that name none);
  `TurnOrbController` is what interprets it, so a future multi-subject panel needs no orb change.
  Kind→icon (in `TurnOrb.gd`):
  since issue #249 the PICTOGRAPHIC kinds draw bundled art (`starving`, `idle_workers` and
  `crew_handoff` — the last two share ONE file, both rows being about the HANDS; see
  `KIND_ICON_SPRITE` below), and what stays in `KIND_ICON` is the SYMBOLIC set plus the art's own
  fallbacks: `losing_population`→▼ (a falling TREND arrow, the glyph this client already spells a
  falling value with — it was 📉, a symbolic arrow wearing an emoji codepoint that drew in its own
  colours where every neighbour takes the row's severity tint), `awaiting_orders`→▮▮ (read from
  `FoodIcons.STATUS_ICONS` — the same glyph the Band panel's awaiting row wears), `decision`→?,
  unknown→●. **`starving_pen` is the one PICTOGRAPHIC glyph left in this column** — it borrows
  `FoodIcons.POLICY_ICONS[POLICY_CORRAL]` (🐄), which is the animal ladder's rung-3 mark and cannot
  move until that four-mark ladder does (`assets/icons/icon_prompts.txt` → THE #249 GAP LIST).
  Row labels **clip** and `POPOVER_WIDTH` is sized to the widest producer row: a row's inner HBox is
  anchored to its Button (not a container child), so an over-wide label used to spill its `Jump →`
  outside the card instead of widening it. Wiring stays stable via Hud
  relays: a row's jump → `focus_requested` → `alert_focus_requested` → `MapView.focus_on_tile`
  (the same centering the retired Alerts panel used); the footer → `advance_requested` →
  `next_turn_requested(1)`; `update_overlay` pushes the turn number via `set_turn`. The **four live
  producers** (all in `AttentionController.build_band_attention`, each pushed with the tile
  `current_x`/`current_y` so Jump locates it) — the folded-in Alerts panel, plus the expedition one. The
  first three run in one loop over the player faction's BANDS:
  - **`starving`** (critical) — `BandFoodStatus.is_critical(turns)` **or the band came short of its meal this turn** (`food_shortfall > 0`, `DetailFormat.band_is_starving`); label `"<band> starving"`. On a shortfall the detail names it — `"short 0.40 food — more hands on food"` (`HudAttentionVocab.STARVING_SHORTFALL_DETAIL_FORMAT`) — else `_food_turns_text(turns)`. ⛔ **The shortfall arm is the hand-to-mouth fix**: the sim eats `min(need, larder)` BEFORE the turn's take lands, so a band whose income beats its need on average goes hungry every turn with a runway nowhere near the critical line, and the runway test alone never fired for it. `ui_preview`'s `turn_orb_hand_to_mouth` pins it against a fed twin on the same runway.
  - **`losing_population`** (warn) — the band shrank vs the previous snapshot (`_prev_band_sizes`) AND something this turn killed or
    drove out its people; label `"<band> losing population"`, detail = `_decline_reason(band)`. A shrink with no such cause raises NO row
    (old age, a scout, envoy, party or levy sent out, a split he ordered, low morale: morale kills nobody), and a row never has an empty
    detail. The drop is remembered in `_shrunk` for the turn it was seen, so later builds (the faction page's) still see it after ingest.
    The causes, in order: a **fight** (below), **cold** / **heat** / **hunger** from the turn's `died` events' `cause=` (never inferred from
    the larder or the hex; `age` never counts; hunger is skipped when a starving row already stands for the band), **hunters killed** (a
    `hunt_danger` event, whose `species=` names it: `killed hunting red deer`), **`last_emigrated > 0`** (`people leaving`). A
    `band_broke_away` event names the band that LEFT, never the band it left, so it gives a reason to nobody. `AttentionController.ingest_command_events` gathers them under the same tick and `seq` filters as
    the other event rows. **The events ride the frame after the populations**, so `HudLayer.ingest_command_events` rebuilds the losing rows
    on the orb through `refresh_losing_rows`. A `hunt_danger` event carries `band=` like `died`, and only that band is named; one with no band counts for nobody.
    **A fight is the first reason asked** (#975): when the band's `has_last_battle` is true, `BattleController.holds(last_battle_id)` is true,
    the fight is of the turn just resolved (`last_battle_turn >= turn - RESOLUTION_TICK_LAG`) and `last_battle_killed > 0`, the detail is `HudAttentionVocab.DECLINE_REASON_BATTLE_FORMAT` (`7 of Rushford's people fell (T2)`, the band's whole loss, worded apart from the Militia card's militia-only `6 fell at the gates`). The
    row's Jump (`on_turn_orb_focus`) opens the battle panel through the `reopen` callable `HudLayer` hands `AttentionController.set_battle_hooks` (the
    tile of such a row is remembered in `_battle_jumps` each pass); when `reopen` answers false it recentres as any row does.
  - **`idle_workers`** (warn) — `idle_workers > 0`; label `"N idle workers"`, detail = band name. Supersedes the old `activity == idle` alert (a worker count is more actionable). The count is `HudBandLaborState.people_idle(band)` — the SAME pending-aware number the People bar's idle segment and the idle card show (`band-city-panel.md`), which nets out the idle hands the next hunting-by-need muster takes; a band whose idle hands all go out hunting raises no row. `band_panel_preview`'s `_assert_idle_attention_nets_the_muster` pins the pair. **Two orderings keep the orb and the bar on one answer:** `update_band_alerts` runs `_reconcile_pending()` BEFORE it builds attention, so a snapshot's orb never counts the previous turn's overlay; and `_after_pending_change` re-runs only the idle rows (`AttentionController.refresh_idle_rows`) so a stepper press moves the orb on the same frame — a full rebuild there would drop every losing-population row, `prev_band_sizes` being already overwritten. `_assert_orb_idle_follows_pending` pins both.

  - **`starving_pen`** (warn, `_starving_pen_attention`) — a pen this band keeps whose feed it could
    not pay: the herd is **shrinking every turn** and a 25-turn investment is draining away (it
    recovers if fed, so the player must hear about it *while it is reversible*). Label `"<Species> pen
    starving"`, detail `"40% fed — the herd is shrinking"`, icon = the corral 🐄 (`FoodIcons.POLICY_ICONS`).
    **Found via the band's own Corral labor assignments, never a scan of `herds`** — a herd carries no
    owner field client-side, so scanning would alarm on a RIVAL's pen. Its **Jump routes to the HERD**
    (`_starving_pen_at` → `BandPanelController.focus_labor_source`, the Band panel's Hunt-row path), so the drawer that
    explains the alert actually opens. **On the double-report question:** a pen only goes unfed when
    the keeper's larder came up short, so the same empty larder usually also trips `starving`
    (critical) on that band. They are **not one alert twice** — one cause, two different losses (the
    people are dying / the herd is dying), two subjects, two jumps, two remedies — but only **one gets
    to shout**: the band's row stays critical, this one rides below at WARN. ui_preview
    `turn_orb_starving_pen` renders exactly that pair.
  - The detail line is deliberately terse: orb rows **clip at `POPOVER_WIDTH`**, and appending the
    keeper's name ("· Band 1") pushed this row past it (rendered, seen cut, shortened).
  - **`store_falling`** (warn; `AttentionController._falling_store_attention`) - a store of our own people (`own_people`, owner or
    nobody) that holds something of its own (`SupplyPlan.held_goods`: goods merely sheltered do not count) and is falling in THIS turn
    (`turns_until_lost` >= 0; a queued repair nobody works is still falling). Its `store_life_left` (the sim's share 0..1 of the store's
    whole life across every rung it falls through, -1 when not falling, empty or foreign; never `build_fraction`, which runs down once per
    rung) is 0 or above and at or under `STORE_FALLING_MAX_LIFE_LEFT` (0.5). Someone can still save it: some own band lists it in
    `open_stores`, or the row's `store_in_reach` is true (its owner is in reach, which `open_stores` never lists). One row per store, soonest
    lost first, capped at `STORE_FALLING_MAX_ROWS` with a `+N more falling in` overflow row; never `blocking`. Label `<Storage pit / Granary /
    Storehouse> falling in`, detail `200 food inside · lost in 11 turns` (one good: `15 hide inside`; several: `N goods inside`, the list most
    first as the row's hover, `tip`); the countdown starts at 1 (the store is lost when the coming turn resolves), read `lost next turn`. The
    row's `mark` is the store's own art (`TurnOrb` prefers `entry.mark` over the kind's). Jump is `focus_labor_source`. Pinned by
    `logistics_fetch.gd` `_falling_store_rows`, frame `orb_stores_falling_in`.
  - **`under_kept_rung` / `under_kept_herd`** (warn) — an improved source whose **own crew is not
    keeping it**, on the neglect clock. A site's crew keeps it before it collects
    (`docs/plan_site_crews.md`), so the remedy is that source's work-row stepper; the orb is what
    FINDS the source, a band's rows being spread across a scrolling Work tab.
    **The urgency rides the detail TEXT, not a card row** — a persistent countdown on the tile card
    would be a permanent readout of a condition that is usually irrelevant. Detail names the crew, the
    bill and the clock: `Crew short 1 work — sheds in 3 turns` / `Crew short 1.5 work — lapses in 2
    turns` (`HudAttentionVocab.ATTENTION_UNDER_KEPT_DETAIL_FORMAT`). It named the Husbandry or
    Agriculture POOL until those pools retired.

    > #### ⛔ RETIRED — `unworked_rung` / `under_crewed_herd`, AND THE CREW COUNT THEY COMPARED
    >
    > They asked *"is anybody WORKING this source"* — the plant one gated on
    > `forage_effort_at(...).workers > 0`, the animal one compared `hunt_effort_on(...).workers`
    > against `herders_needed` and rendered `"2 of 4 keepers — sheds in 3 turns"`. **Both sides of that
    > comparison are wrong under a pooled model**: the left is a TAKE crew, and keeping has been a
    > band-level pool since `docs/plan_standing_upkeep.md` §2.5, so there are no per-source keepers to
    > count. `SourceForecast` already recorded the identical shape as retired one surface over — the
    > orb kept it and substituted the hunt crew, which is worse, because a hunting party is normally
    > smaller than a keeper demand and so it fired on **every managed herd**.
    >
    > **Reported from play**: a herd with 6 keepers supplying 9.0 against a demand of 8.27 —
    > `upkeepShortfall == 0`, fully covered — with the orb crying under-crewed while the herd card
    > correctly stayed silent. One screen, two answers, and the wrong one was the one that found the
    > player.
    >
    > **Both producers now call `SourceForecast.is_under_kept`, the herd card's own gate**, which reads
    > the sim's published `upkeepShortfall` — the same number the decay and the shed act on. One
    > function, both surfaces. The roster threading below went with the crew reads.
    >
    > **What this deliberately stops raising**: a built patch nobody harvests but the pool keeps. There
    > is no mechanism by which that decays, so there was nothing to warn about. What it newly raises is
    > a harvested-but-underpaid source, which is the thing that actually loses the rung.
  - **BOTH read the wire's countdown; neither computes one.** `neglectGraceRemaining` is
    `(grace + 1) − neglect`, so **`0` means the penalty is biting NOW** and `N > 0` means it bites in
    N more unworked turns. **`hasNeglectGrace == false` means nothing is at risk** — a wild patch, a
    wild herd — and that bool is the whole reason the zero is safe to publish: without it, "nothing to
    lose" and "losing it this turn" would both read `0`. **A source with the bool false renders no
    countdown at all.** Rows sort biting-now above still-counting-down.
    ui_preview `turn_orb_unworked_rung`.

  ### RETIRED — a producer that asks "is this source WORKED?" must be handed THIS snapshot's roster

  > **The problem this solved is gone because the question is gone.** Neither producer asks whether a
  > source is worked any more — both read the sim's own published `upkeepShortfall`, which is a fact
  > about the SOURCE and needs no roster, no crew fold and no snapshot ordering. `_under_kept_rung_at`
  > takes no `bands` argument. **The reasoning below is kept because it still governs any producer
  > that folds crews before the ingest**, and because the build-before-ingest ordering it describes is
  > unchanged.

  `_unworked_rung_attention(player_bands)` and `_under_crewed_herd_attention(band, player_bands)` took
  the incoming roster and thread it into `HudBandLaborState.forage_effort_at(x, y, bands)` /
  `hunt_effort_on(herd_id, bands)`, whose `bands` parameter means "fold the crews over THIS list";
  empty (every other caller) means the ingested one. **That is forced by the build-before-ingest
  ordering above** — the producers run before `ingest_snapshot_bands`, so `current_player_bands()` is
  still LAST turn's, and a crew the client has not ingested yet reads as absent: every improved patch
  the player is working alarms as unworked, and an under-crewed row quotes last turn's keeper count
  (`0 of 4` for a band being seen for the first time, i.e. on the first snapshot after a load). The
  JUMP routing deliberately keeps the default — `on_turn_orb_focus` runs on a click, long after the
  ingest, where the ingested roster IS the current one. Both halves are pinned by ui_preview's
  `turn_orb_unworked_rung`, whose fixture carries a WORKED patch as a negative control precisely so a
  roster read that sees no crews fails the row COUNT.

  - **`gathering_held`** (**info**, LOCATING, `AttentionController._gathering_attention`, #698) —
    two peoples' bands met this turn. Raised by `ingest_command_events` keyed on the event KIND alone
    (never parsing the detail), under the same own-`tick` and `seq` filters as `crew_handoff` (a row's `tick` is the turn just RESOLVED, `turn - RESOLUTION_TICK_LAG`: the sim stamps resolution events before `advance_tick` runs, so the event for turn N rides the frame for N + 1 and says `tick == N`; both producers matched nothing live while this filtered on `tick == turn`, and the harness fixtures stamp the server's `turn - 1` for that reason); the row's
    label is the event's label ("A gathering") and its detail the sim's own sentence, verbatim. **The row
    locates the band it MET**: the event's top-level `band` key (the decoder's per-event band id,
    `AttentionController.EVENT_BAND_KEY`) names the OTHER band, and `_met_band_tile` resolves it when the
    event half is pushed (never cached from an earlier frame), in this order: the player's own roster
    (a same-people gathering), the foreign bands in sight this frame (`HudBandLaborState.band_entry_for_id`
    covers both), then the connections section's remembered `last_seen_x`/`last_seen_y` for that
    `subject_band_id`. The row carries that tile like the idle-workers row, so it wears `Jump →` and
    routes through the same `on_turn_orb_focus` recentre. An unresolved band or an event carrying no band
    leaves the row non-locating (`x < 0`). It has no `Open ▸` (not on `ATTENTION_KINDS_WITH_A_PANEL`), wears the `gathering` campfire sprite (the `workers` figure digging says "work"; `⇄` is the text fallback in `KIND_ICON`), and is
    capped at `ATTENTION_HANDOFF_MAX_ROWS`. The feed line rides the Notable rung (`hud_event_vocab.gd`).

  - **The leader rows** (`leader_needed`, warn, from the snapshot: `Reedwater City needs a leader`,
    `Tamsin takes over in 5 turns`, `Choose…`; `leader_risen`, info, in the event half) and a row's
    own action word (`ATTENTION_ACTION_TEXT`): `leaders.md`.
    The army's (`leader_unit_lost`, `leader_unit_none`, `leader_hq_exposed`, warn, never blocking) come
    from the army rows: `Choose…` while somebody can take the post, else `Show`; `Move…` on an exposed
    headquarters. A risen Military Leader's row reads `Assign…`. Every leader kind is listed in
    `HudLeaderVocab.ORB_KINDS`, which is what routes its press.

  - **THE EVENT-DERIVED ROWS (`crew_handoff`, `gathering_held`, `leader_emerged`) ARE THEIR OWN HALF OF THE REGISTRY.**
    `AttentionController.event_attention()` returns the hand-off rows, the gathering rows, then the leader-emerged rows (read from `_band_labor.player_bands()` at push time);
    `HudLayer.ingest_command_events` pushes them with `TurnOrbController.set_event_attention` the moment
    it has ingested the events, and `_push_attention` folds that half in right after the band half.
    They are deliberately NOT part of `build_band_attention`: `Main._apply_snapshot` runs
    `update_band_alerts` BEFORE `ingest_command_events`, so a band build could only carry the previous
    frame's events — a row would land a turn late, and on the opening frame never. As their own half
    they land the frame they arrive, whatever order `Main` runs its sections in. The harness drives
    that real order (populations, then events, one frame) in `chapters/turn_orb.gd`.

  - **`crew_handoff`** (**info**, NON-locating, `_crew_handoff_attention`) — a build finished this turn
    and its crew MOVED: onto the finished rung's keeping if that rung declares an upkeep, back to the
    idle pool if it does not (`docs/plan_standing_upkeep.md` §2.3). **It is an attention row because of
    WHEN it has to be read**: the sim announces it on the feed, which is a log, and the whole point of
    the hand-off is that the player can re-task those hands *before ending the turn*.
    **INFO, not warn** — nothing is wrong; a build finished, which is the good news, and the row hands
    back a decision rather than reporting a loss. It sorts below every real problem.
    **The label is the SIM's own sentence, verbatim** (*"3 of your cultivate crew stay on (31, 18) to
    keep it"*): the sim knows which rung finished, how many hands moved and where they went, and a
    second phrasing here would drift from the feed's. The detail is the client's own *what to do about
    it* clause, forked on `status=carried_to_upkeep` vs `status=freed`.
    **It is fed by the COMMAND STREAM, not the roster** — `Hud.ingest_command_events` also hands the
    array to `AttentionController.ingest_command_events(events, turn)`, which keeps the matching rows
    until the turn changes. Held rather than read live because `Main` dispatches `command_events` and
    `populations` separately and the attention array is rebuilt from the populations pass: a producer
    reading the event array directly would answer empty on every frame but one, and the rows would
    flicker away mid-turn — exactly when the player is deciding what to do with those hands.
    **THE FRAME IS NOT THE FILTER — THE EVENT'S OWN `tick` IS, and `seq` is the other half.** This
    producer is a WINDOW on one turn, and it went in reading every row on whatever array the frame
    brought. `command_events` is per-frame HISTORY whose SHAPE varies by frame kind, so that had two
    concrete failure modes: a **full snapshot** — the initial connect, or the resync answer to a
    dropped delta — carries the whole `command_events_retention_turns` ring, which re-dated twenty
    turns of hand-offs to now and flooded the orb; and a **mid-tick recapture delta** re-ships every
    row since the turn baseline, announcing this turn's hand-offs twice. So a row joins the window
    only if its own `tick` is the turn just RESOLVED (`turn - RESOLUTION_TICK_LAG`), and only if its `seq` has not been taken
    for that turn (`0` being the unsequenced sentinel, admitted rather than dropped — the tick filter
    already bounds the set). **The two filters answer different questions** — WHICH TURN, and SEEN
    ALREADY — and neither substitutes for the other. `Main`'s dispatch comment said re-ingesting a
    ring was harmless because *"both consumers accumulate and de-duplicate"*; this was a **third**
    consumer that did neither, and that comment now names all three and what each does instead.
    **Non-locating AND affordance-less**, which is a third state beside `Jump →` and `Open ▸`. The
    event names its source in words and carries no coordinates, so a jump would be a guess; and a
    turn may finish several builds, so there is no ONE panel the row could open either. It therefore
    wears **no label at all** — `HudAttentionVocab.ATTENTION_KINDS_WITH_A_PANEL` is the allowlist
    `TurnOrb` renders `Open ▸` from, and `crew_handoff` is deliberately not on it. An `Open ▸` that
    does nothing when pressed is a promise the row cannot keep; the detail says where those hands
    are in words instead (*"they are idle — the band's work board has them"*). Capped at
    `ATTENTION_HANDOFF_MAX_ROWS` with an overflow row, for the off-screen-popover reason.

  - **`leader_emerged`** (**info**, locating, `_leader_emerged_attention`, event half) — a band gained a chief or an
    elders' council this turn. **Source: the command stream**, the `crew_handoff` pattern exactly: the
    sim's `leader_emerged` event (`core_sim/src/leadership.rs`, `kind=<chief|elder_council> name=<Name>`
    on the detail, the band on the event's own `band` field) is ingested by
    `AttentionController.ingest_command_events`, windowed on the event's own `tick` == `turn - RESOLUTION_TICK_LAG` (`advance_leadership` runs in turn resolution and stamps the pre-advance tick) and
    de-duplicated on `seq` (0 admitted), so a full snapshot's re-shipped ring adds no row. Own-faction
    events only. One row per band, found in the roster `_band_labor` holds when the event half is pushed (part of `event_attention()`, after the gathering rows). Label `"<Band> has a chief"` /
    `"<Band> has an elders' council"`; detail `"Chief <Name> — see the Band tab"` /
    `"<Name> speaks for them — Band tab"` (the council's is shorter because orb rows clip at
    `POPOVER_WIDTH`). When the event names no leader the band's cohort `leader_kind` / `leader_name`
    supply them. **Jump → the band's current tile** (plain recenter). A load produces no event for an
    existing leader, so no row after a load. Icon `★`. ui_preview `turn_orb_leader_emerged`.
  - **`herd_thinning`** (**warn**, locating, `_herd_thinning_attention`) — a herd the player's bands
    hunt has dropped into the `stressed` (below its stressed fraction of carrying capacity) or
    `collapsing` (below the Allee point: it keeps declining even if hunting stops) `ecology_phase` —
    the warning arrives BEFORE the point of no return, where the Telling's own herd beat fires only at
    collapsing. **Found through the bands' own Hunt assignments** (`_hunted_herds_of`, over THIS
    snapshot's roster; never a scan of `herds`), de-duplicated across bands, corralled herds skipped
    (they are `starving_pen`'s). A STANDING condition: the row stays while the herd is in either band
    and goes when it recovers. Label `"<Species> herd thinning"` / `"<Species> herd collapsing"`;
    detail `"down to N% — ease the hunt"` / `"down to N% — dying out even if left alone"`, N =
    `round(biomass / carrying_capacity × 100)` off the herd dict. Sorted collapsing first, then N
    ascending; capped at `ATTENTION_HERD_THINNING_MAX_ROWS` with a `"+N more herds thinning"`
    overflow row. **Jump → the herd** (`_alerted_herd_at` → `BandPanelController.focus_labor_source`,
    so the hunt row/drawer opens). Icon `▽`. ui_preview `turn_orb_herd_thinning` (negative controls: a
    stressed herd nobody of ours hunts, a healthy hunted herd and a corralled herd raise no row).

  The fourth (`_awaiting_orders_attention`) runs over the **EXPEDITIONS** split out of that loop:
  - **`awaiting_orders`** (warn) — an expedition in `ExpeditionPhase::Awaiting`: parked at its
    objective, burning provisions, doing nothing until the player acts. Structurally the same class
    as idle workers (a demand on the player, an efficiency loss, not a crisis) — hence WARN, and
    hence it belongs on the orb rather than only on a band panel you happen to have open. **One row
    per party, not one aggregate** (each is a separate decision with its own destination; idle
    workers genuinely IS one aggregate): label = the phase words from `EXPEDITION_PHASE_LABELS`
    ("Awaiting orders"), detail = `"<mission> · <objective>"` (mission from
    `EXPEDITION_MISSION_LABELS`; objective = the party's tile). Capped at `ATTENTION_AWAITING_MAX_ROWS` — the popover is positioned ABOVE the orb, so an
    unbounded list would climb off-screen and take the `Advance ▸` footer with it — with the remainder
    folded into one `"+N more awaiting orders"` row that jumps to the first party past the cap (so
    even the aggregate row is actionable, not a dead `Open ▸` stub). **Its Jump reuses the Band
    panel's expedition-row path**: `AttentionController.on_turn_orb_focus` resolves an awaiting expedition
    standing on the jumped-to tile (`_awaiting_expedition_at`) and routes through
    `BandPanelController.select_expedition` (recenter + pin that exact expedition so its drawer opens),
    falling back to the plain `alert_focus_requested` recenter for the band-located producers.

  A sixth producer is snapshot-driven rather than band-derived:
  - **`decision`** (critical, **`blocking`**, NON-locating) — a pending narrative fork (The Telling).
    One row per fork, label `"A question awaits an answer"`, detail = the fork's narration truncated
    to the row width (the orb clips; the full telling is the panel's job). It is the **client-side
    end-turn gate**: the server never blocks turn resolution and auto-expires an unanswered fork to
    its defer branch. Because `set_attention` is a **full replace**, it folds into
    `update_band_alerts` via `_push_attention()` (which concatenates the cached `_band_attention`
    with `_pending_fork_attention()`) — a second `set_attention` call would wipe every band row, and
    re-invoking `update_band_alerts` would consume `_prev_band_sizes` and eat the losing-population
    alert. **Gating covers the ORB ONLY**: `Inspector._send_turn` (the dev toolbar + autoplay) is
    deliberately NOT gated — autoplay disables itself on a failed advance, so a hard gate there would
    deadlock the dev loop — but it is not silent either: `Inspector.set_turn_advance_observer` →
    `Main._on_inspector_turn_advanced` → `Hud.note_unanswered_fork()` posts a command-feed receipt.

  The orb severity-sorts (critical floats up), so a starving band tops the popover. Future producers
  (`war` / `decision`) are stubs the model already fits — one producer each, **no orb changes** (the
  awaiting one needed only a kind→icon entry). ui_preview: `turn_orb_fork_blocks` (**the gate's own frame + behavioural assertion**: with a blocking fork seeded a face click must NOT emit `advance_requested`, and the popover's Advance must be `disabled` — the inverse of `turn_orb_clear_click_advances`) / `narrative_fork_panel` + `narrative_fork_panel_warm` (the panel on the REAL authored `soft_drift.long_chase` copy, both registers) / `telling_panel_oral` + `telling_panel_written` (the Telling panel on six REAL authored beats from `beat_definitions.json`, incl. the catalog's longest line `cold_open.bone_ground` so wrapping is exercised — the pair is the medium maturation, same copy, only title + accent age) / **`telling_and_feed`** (**the frame that proves the split**: the Telling panel holding six beats while the command feed still shows four fully-legible receipts — before PR-C two beats pushed every receipt off; the old `narrative_feed` state, which tested prose-vs-receipt styling *inside* the feed, was retired with the behaviour it tested) / `turn_orb_attention` (the three band
  producers) / **`turn_orb_turn_4digit`** (the turn number ON the orb face and the MEASURED type fit — it walks
  turns 1 / 47 / 999 / 1200 and asserts, for each, that the face's string IS the number, that the chosen size
  sits inside `[TURN_FONT_SIZE_MIN, TURN_FONT_SIZE_MAX]`, and that it actually fits
  `FACE_DIAMETER * TURN_TEXT_WIDTH_FRACTION`; the 4-digit turn is the case a fixed size would clip. It is
  ALSO the **curved `TURN` word's** frame — `_assert_turn_word_clears` rides it, asserting the run's arc
  angle stays under `TURN_WORD_MAX_ARC_ANGLE`, that `radius + ascent` stays inside the face, and that the
  word hides while the face shows the advance glyph; the CLEARANCE between word and number is judged by
  eye here, at true size, against the widest number) / `turn_orb_awaiting_orders` (awaiting rows + idle workers coexisting, incl. the cap's
  overflow row) / **`turn_orb_resolving`** + **`turn_orb_hint_advance` / `turn_orb_hint_review` / `turn_orb_hint_4digit`** (the resolving gate and the hover hint — see "The resolving gate" below).

`loadout_kit_short` is the outfitting producer's second kind: non-locating `warn` row, `⚑` glyph, shown
only while a band's window is open and a committed assignment's `kit_toe` is short; its `Open ▸` reaches
that band's picker like `opening_loadout`'s (`starting-loadout.md`).

## The KNOWLEDGE producer — a third half of the registry, and its own ordering rule

`docs/plan_knowledge_screen.md` §5. **`knowledge_learned`** — ONE ROW PER TRACK COMPLETED THIS TURN,
non-locating, `info`, opening the knowledge screen on its `New this turn` filter
(`knowledge-panel.md`). Label `"<Discovery> learned"`, over the node's own player-facing name, so one
format covers the ladder tracks and the craft fan alike. It supersedes
`FactionReadouts._announce_knowledge_unlock`, the one-shot System-channel note, which is retired —
see `band-readouts.md`.

It wears `Open ▸`, so it needs an entry in `ATTENTION_KINDS_WITH_A_PANEL` **and** a branch in
`TurnOrbController._on_turn_orb_panel_requested` — one decision made twice. A kind on the list with
no branch renders an affordance that does nothing, which is the state `crew_handoff` avoids by being
on neither.

### Its icon is BUNDLED ART, and it is the one row face that is UNTINTED

`KIND_ICON_SPRITE` is a second table beside `KIND_ICON` — kind → mark id, resolved through
`HudSprites` — and it holds FOUR entries over three files: `knowledge_learned`→`cairn` (#581), then
`starving`→`starving` and `idle_workers`/`crew_handoff`→`workers` (#249). **The last two share one
file deliberately**: `KIND_ICON` already spelled both 🛠 because both rows are about the HANDS — one
says nobody is using them, the other that they have moved to another job — and the art follows the
MEANING rather than the emoji it replaced. A kind listed there builds a `TextureRect`
in the row where every other kind builds a `Label`, EXACTLY ONE of which is ever constructed (the
sprite/label pair `BandCityPanel._apply_stage_visual` uses for its stage tokens); a kind absent from
it, or one whose art fails to load, takes the Label path unchanged. Deliberately a SECOND table rather
than a widening of `KIND_ICON`: `_kind_icon` answers in Strings and its callers want a glyph, so
folding a texture lookup into it would change that contract for the sprited kinds' sake.

**THIS COLUMN RENDERS AT 30px (`ROW_ICON_SIZE`), which is the largest thing `hud/` draws and is what
its art must be judged at.** Most of that family is judged at 13px, where PIECE COUNT costs more than
any single piece's size; here there is room for the interior, and `workers.png` was picked on a
fingertip profile that would not have survived a row mark. Do not carry a 13px verdict onto this
surface, or the reverse (`assets/icons/icon_prompts.txt` → `workers.png`).

**The `TextureRect` gets NO `modulate` and no `icon_*_color`, where the Label gets `font_color =
color`.** A glyph has no colours of its own, so the severity accent is the only thing that can carry
it; this art does — it is authored pale bone/cream in two flat tones, and on the dark panel the FILL
is what carries the silhouette, so repainting it to a severity accent would flatten the two tones into
one and destroy the stacked read at 30px. Nothing is lost: the severity is already stated by the
stripe immediately to the icon's left. `turn_orb_knowledge.png` is the frame — the tapered tower with
its stone divisions still visible, uncropped in `ROW_ICON_SIZE`.

> ### ⛔ THE UNSPENT BACKLOG IS NOT A SECOND PRODUCER, AND THAT IS A DECISION RATHER THAN AN OMISSION
>
> §5 asked for one — an aggregate `"N discoveries unspent"` row — and it was built, rendered and then
> cut before the arc landed. **THE ORB IS FOR EVENTS AND LOSSES IN PROGRESS; AN UNSPENT DISCOVERY IS
> A STANDING CONDITION.** Its row therefore never went away, and the orb never returned to the calm
> all-clear pulse — measured, it moved 400 of the harness's frames simply by adding one to the count
> badge on every frame that draws the orb. A permanently-lit attention hub teaches the player to stop
> looking at it, which costs more than the nudge is worth.
>
> **The nudge already has a home §1 gave it**: the action bar's PIP, mounted on all three of the
> Band/City panel's layouts including the collapsed rail, derived fresh and cleared by USING the
> knowledge. The row was the same standing fact on a second surface — and on the one surface whose
> whole value is being quiet when nothing needs you.
>
> The player has also already been told: the discovery was announced by the row above, the turn it
> landed.
>
> **`turn_orb.gd` asserts the ABSENCE against a faction sitting on four unspent discoveries** — an
> exact row count plus the all-clear on the following turn — so re-adding the row in any wording
> fails a test rather than quietly relighting the orb.

### THE ORDERING TRAP, AND THE MECHANISM CHOSEN AGAINST IT

**`build_band_attention` runs at `Hud.update_band_alerts` step 2; `_knowledge.refresh_snapshot()` —
which rolls the turn diff producer 1 reads — runs THIRTY LINES LATER.** A knowledge producer built
beside the band ones therefore reads the PREVIOUS turn's diff and names the wrong discovery, in a row
that renders entirely plausibly. It happens to come out right today only because `Main` dispatches
`update_intensification` before `update_band_alerts` and that section rolls the diff too — a
coincidence of which sections a delta carries, not a guarantee. This is the recorded defect one field
over: the attention producers running before `ingest_snapshot_bands`, so every improved patch alarmed
as unworked on the first snapshot after a load.

**The mechanism is a THIRD REGISTRY HALF plus a single seam, not an ordering comment.**
`TurnOrbController` caches `_knowledge_attention` beside `_band_attention` and `_push_attention`
folds three arrays into the one `set_attention` replace. `HudLayer._refresh_knowledge_readouts` is
what fills it on a snapshot: it rolls the diff and pushes the pip and the row on three adjacent
lines, and every seam that used to call `refresh_snapshot` + `_push_knowledge_pip` calls it instead.
(The world boundary pushes it once more, over a diff `KnowledgePanelController.reset_world_state`
has just dropped — nothing to roll there, and the point is to clear the old world's row.)
So the ordering cannot be broken by a reorder somewhere else, and the knowledge row is also correct
on a delta carrying knowledge but no populations — which never reaches `update_band_alerts` at all.

`AttentionController.knowledge_attention` is a **`static func` taking the flattened roster**
(`KnowledgePanelController.nodes`) and no collaborator, which is what puts it outside the hazard:
every other producer there is a method because it reads the band/labor model, and this one can only
be run against the list handed to it.

### Verification — `tools/ui_preview/chapters/turn_orb.gd`

**The chapter clears the faction's tracks for its band states and puts back what it inherited.** The
knowledge producer is faction-wide and rides this same registry, and the walk's earlier chapters push
tracks without always advancing the turn — so the screen's diff has not rolled since whichever of them
last did, and **the first turn tick in this chapter rolls everything they taught in between onto one
orb**. Measured: a `Cultivation learned` row riding State 6, which makes the ALL-CLEAR states not clear
and adds a fifth row to the under-kept block's negative-control COUNT. Both restores are load-bearing
in the other direction too — `compose_rungs` runs three chapters later and gates its hunt-compose
frames on that knowledge, so leaving the tracks cleared moved four of its frames into judging a crew
stepper under knowledge nobody meant to change.

**The block stages FOUR tracks finishing in one turn and leaves all four UNSPENT**, which is what
lets one staging carry both claims: the producer must emit four rows, one per track and each naming
its own, and the registry must hold those four and NO backlog row. Then the turn ticks with nothing
newly taught and the same four still unspent: the row goes quiet and the orb reads ALL-CLEAR, which
is the property the cut exists to buy. `turn_orb_knowledge` is the frame; every count, every label
and the affordance are ASSERTED, because all of them render fine when wrong.

**Its band half is emptied at the CACHE (`set_band_attention([])`), never by ingesting a calm band.**
`update_band_alerts` is not inert: `ingest_snapshot_bands` overwrites the walk's `player_band` /
`player_bands` / `prev_band_sizes`, which later chapters render against.

**AND IT HANDS BACK THE TURN, not just the tracks.** The block drives turns of its own, and
`docks_legend`'s `reserved_dock` puts the orb FACE in a frame — so a chapter that wandered off to
turn 611 and stayed there changes that number for a reason that has nothing to do with what it was
testing. The tracks go back at TWO different turns, because the screen's diff only rolls when the
turn moves: one push would roll the taught set out of the baseline and announce whatever the
inherited tracks hold that the taught set did not, landing a stray row on some later chapter's
frame; the second rolls the inherited set against itself and reports nothing.

**Three leaks, all of them shared walk state, none of them visible to the exit status** — the tracks,
the band roster and the turn. Each was found by pixel-diffing every frame against a run at `main` and
asking what had moved OUTSIDE the orb's own corner.

## The resolving gate

A turn takes a round trip to the server, and until this existed the orb said nothing about it: the
face stayed live, so **mashing it queued N advances while the server was still resolving turn 1**
(issue #376). The orb now gates itself and shows the work in progress.

**`_resolving` is THE ONE FLAG.** The click gate (`_on_face_pressed` returns immediately), the
Button's own `disabled` state, the ring's sweep arc, the hint's suppression, the footer's block
reason and the animation's liveness all read that single bool, so they cannot disagree. It is raised
by `_begin_resolving()` from **both** advance emitters — `_on_face_pressed`'s empty-registry branch
and `_on_advance_pressed` (the popover footer) — immediately after the `advance_requested` emit.

**The answer is "a `set_turn` with a DIFFERENT value."** `_resolve_from_turn` is captured at request
time and is what "different" is measured against; the client has no other signal that the command
was applied. `set_turn` starts the RE-FORM, and **the gate lifts when that re-form COMPLETES, not
when the snapshot lands** — one flag, one lifetime, one exit (`_finish_resolving`). A newer turn
arriving mid-re-form is absorbed rather than restarting the flight, because `_digits_text()` reads
`_turn` live.

**THE RE-FORM IS ONLY EVER ENTERED FROM THE RING**, and that is what makes its `k` honest. The
re-form starts at `k = 1.0` (`1.0 - _ease_in_out(0)`) — fully out on the orbit — so entering it from
a scatter still in flight teleports the glyphs the rest of the way, and that fired on **every healthy
turn**: measured live, the server answers **0–57 ms** after the click, i.e. two or three frames into
the 0.30 s scatter, at `k ≈ 0.35`. So an answer arriving mid-scatter is HELD on `_resolve_answered`
and the scatter's own completion branch routes to `ANIM_REFORM` instead of `ANIM_ORBIT`. Structural,
not a patched start-`k`: there is no state from which the re-form can begin anywhere but the ring, so
no start-`k` bookkeeping exists to get wrong. The flag is cleared at both ends of the lifetime
(`_begin_resolving` / `_finish_resolving`). **A consequence worth stating: the break-apart is always
seen in full** — an acknowledgement too brief to perceive is not an acknowledgement — and on a fast
turn that spends the whole of `RESOLVE_SCATTER_SEC`, which is the lever for the trade.

**Two clocks, two deltas — `RESOLVE_MAX_STEP_SEC` (0.05).** The animation clocks (`_orbit_phase`,
`_anim_time`) take the **clamped** step, because a frame longer than that was a hitch, not motion: a
single 2 s frame — a world reveal, a full snapshot, the window losing focus — otherwise consumes the
entire 0.34 s re-form in one step and the digits jump to their resting places. Clamped, a hitch plays
as one step; at a genuine sustained 20 fps the clamp IS `delta` and nothing changes.
**`_resolve_elapsed` keeps the RAW delta** — it is a wall-clock safety net, and clamping it would push
the fail-open past the real 8 s in proportion to how badly the client was stalling, i.e. latest
exactly when it is needed most. `tools/ui_preview.gd` takes its step slice FROM this constant
(`TURN_ORB_ANIM_STEP_SEC`), or a harness stepping in bigger slices would silently under-advance and
capture the wrong phase.

**`RESOLVE_TIMEOUT_SEC` (8s) FAILS OPEN, and that is the point.** A rejected or dropped advance
(server down, command never applied) produces no new snapshot *ever*, and a permanently dead orb is
unrecoverable for the player. A measured turn round-trip is ~10ms of sim plus tens of ms of client
apply (`turn-profiling.md`), so 8s is ~100x the healthy cost and cannot fire on a real turn. The
timeout is **not a special case**: it calls the same `_begin_reform()` toward the UNCHANGED number,
i.e. "the answer was: nothing moved", so the number re-forms in place and the gate lifts through the
one exit. It accumulates only while AWAITING (scatter/orbit), never during the re-form.

**The animation is the issue's own wish — the number breaks apart, circles, and re-forms into the
next one.** Three overlay `Control` children of `_face` now exist for the same reason the curved word
does (everything `_orb_area` draws renders BEHIND the face's stylebox): `_turn_word`, `_face_hint`,
and `_face_digits`, which owns the flight. While any phase is active `_face.text = ""` and the
overlay draws the digits itself; the Button takes its string back at `_finish_resolving`. Phases are
`ANIM_SCATTER` (0.30s, ease-OUT onto the ring, size lerping down to `RESOLVE_DIGIT_FONT_SIZE`) →
`ANIM_ORBIT` (indefinite, `RESOLVE_ORBIT_PERIOD` per revolution, slots at `i·TAU/n`) → `ANIM_REFORM`
(0.34s, ease-in/out back in, size lerping up). **The re-form's flyers are built from the NEW string**,
which is what makes a digit-count change (9 → 10, 999 → 1000) need no old-to-new matching at all —
the slot count simply follows the string. **Resting positions are computed from the same font and the
same MEASURED size (`_turn_font_size`) the Button uses**, centring the run and putting the baseline
at the face's vertical centre offset by ascent/descent exactly as a centred Button does; verified on
`turn_orb_clear_click_advances` (the scatter at t=0), whose overlay-drawn `42` occupies the *same*
pixel bbox as the Button-drawn one in `turn_orb_clear` — if it did not, the hand-back would pop.
Glyphs stay UPRIGHT (no per-glyph rotation, unlike the word): the orbit carries the motion. No
`draw_set_transform*` is used in either new overlay, so there is none to clear.

**The ring drops the calm pulse while resolving** and draws a rotating sweep arc instead — the pulse
means "nothing needs you", which is exactly the wrong thing to say mid-turn. Both run off the SAME
`_orbit_phase`, so the arc and the glyphs read as one motion; `_begin_resolving` resets that phase so
the animation is a pure function of its own elapsed time (which is what makes the ui_preview frame
reproducible). The count badge is orthogonal and keeps drawing whenever the registry is non-empty.

**The footer's advance now has TWO reasons to be dead, and one channel for them.**
`_advance_block_label()` returns `""` while the advance is live, `ADVANCE_RESOLVING_LABEL`
("Resolving…") while `_resolving`, else `ADVANCE_BLOCKED_LABEL` when `has_blocking_entry()`;
`disabled` and the ghost-vs-primary treatment key off that string being non-empty, so a third reason
later is one branch and nothing else. Resolving wins over blocked — a turn already in flight is the
more immediate truth. `has_blocking_entry()` is unchanged.

**The face's `disabled` stylebox is not optional.** Four states were hand-styled and `disabled` was
not, so the default theme's disabled look would leak in the moment the gate raised; it is the
`normal` box with the border alpha cut to `FACE_DISABLED_BORDER_ALPHA` — which IS the "dimmed face".

**ui_preview guards it**, and the harness has to step the clock itself: `Engine.time_scale = 0`
means `_process` sees `delta == 0`, so the re-form would never finish on its own — the same hazard
`_flush_tweens` handles for the client's one Tween. `_settle_turn_orb_resolve(answer_turn)` pushes the
answer through `update_overlay` and steps the REAL `_advance_resolve_animation` by a fixed slice until
`is_resolving()` clears, with a cap that `push_error`s — so it doubles as proof the animation
terminates. States: **`turn_orb_clear_click_advances`** (the gate at t=0 — dimmed face, number still
at rest, sweep arc; plus the assertion the issue is actually about, that a SECOND `_on_face_pressed`
emits NO further `advance_requested`, and that the popover's Advance wears "Resolving…" disabled),
**`turn_orb_resolving`** (mid-orbit, the frame the flying digits and the sweep arc are judged on at
true size), and **`turn_orb_hint_advance` / `turn_orb_hint_review` / `turn_orb_hint_4digit`** (the two
hover hints, plus the widest number's clearance).

## The first frame of a loaded world raises fewer rows, and that is correct

A player who saves with 4 attention rows and loads into 2 has not lost anything. The orb's producers
split into two kinds, and only one kind can speak on the first frame of a world:

- **STANDING conditions**, read straight off the snapshot in front of them — starving (Producer 1),
  idle workers (3), awaiting orders (4), the starving pen (5) and the unkept plant/animal rungs
  (6, 7). These survive a load intact, because the frame that restores the world states them.
- **DIFFS and EVENTS**, which need a previous turn *this client process has actually seen* —
  losing-population (2), the crew hand-off (8), and the knowledge `learned` rows. A load reloads
  `Main.tscn`, so `HudBandLaborState`, `_handoffs` and the knowledge diff are all new and empty.

**Producer 2's guard is the shape to copy**: `prev_band_sizes().has(entity)` asks *"do I have a
previous observation of this band"* and says nothing when it does not. It does **not** compare
against `0` and announce a collapse, which is the tempting bug — a freshly loaded world genuinely has
no previous turn to compare against, and inventing one would report a population crash that never
happened. The row returns on the next tick, on a comparison that is real.

**So the missing rows are honest and no code should make them appear.** What was NOT honest is the
other direction: until the knowledge turn-diff was fixed
(`.claude/rules/client/knowledge-panel.md` → "A world that arrives already knowing things"), the tick
after a load *grew* three false `"<Track> learned"` rows for knowledge earned long before the save.
A count that changes across a load is expected; rows that appear out of nothing were the defect.

## "I knew people were dying, but I didn't know why" — and the row that had no reason

A band freezing to death once raised the losing-population row with an empty detail (issue #614), and a band whose one
elder died of old age raised it with a morale guess (playtest 016). Both came from inferring the reason from the larder, the
hex's temperature and morale. The row now reads the sim's own account of the turn (the `died` events' `cause=`, see the
producer above) and raises only when there is one, so there is no inference left: no temperature seam, no morale fallback.
`DECLINE_REASON_LETHAL_COLD` / `_LETHAL_HEAT` keep the tile chip's words (`lethal cold`), so the orb row and the hex name one fact.
The `turn_orb` chapter asserts each cause and each non-cause (old age, scout, envoy, party, morale).

## The dealings half of the registry (early diplomacy, issue #233)

**A pending item addressed to the player is an attention row**, because the answer window is ONE turn and
the orb is the only surface that reaches the player on the turn it opens.
`AttentionController.build_dealing_attention` makes one row per RECEIVING band
(`HudDealingsVocab.ATTENTION_KIND_DEALING`): `A people is waiting for your answer` (or `N peoples are waiting for
your answer` when several wait on that band), detail `<their people> · <band>`, `warn`, **not `blocking`**
(silence is the sim's refusal, and the orb's job is to say what walking away costs, not to hold the turn).
It is **non-locating** and carries its band as `ATTENTION_PANEL_SUBJECT`; the kind is on
`ATTENTION_KINDS_WITH_A_PANEL`, so it wears `Open ▸`. Capped at `ATTENTION_MAX_ROWS` (3) with an overflow
row, like the awaiting-orders rows. **Those rows are scoped by `HudFormat.awaits_orders`**: a trade party or envoy parked in a camp waits on someone else's answer and raises none (a reply addressed to us is its own row, through the dealing).

- **Its own half** (`TurnOrbController._dealing_attention`, `set_dealing_attention`, guarded like the
  knowledge and loadout halves): the `dealings` section moves on a command as often as on a turn, so the
  row is rebuilt by `HudLayer.update_dealings`, not with the band alerts (a row that waited for a
  `populations` frame could arrive after the offer lapsed). `reset_world_state` empties it.
- **The press** reaches `TurnOrbController._on_turn_orb_panel_requested`, which emits
  `dealings_focus_requested(band_id)`; `HudLayer` relays it to `BandPanelController.focus_dealings`, which
  brings that band's page forward on the tab the answer waits on: the Trade tab for a trade item, the Peoples tab for
  a treaty proposal (the Parties flank on a wide shell, where both sit under the parties list).

## The chief's build proposal rides the idle-workers entry

A band with a chief and idle hands carries `chief_proposals` on its cohort dict (0 or 1 rows; the sim's
`text` is the whole sentence, with its idle count, escalation wording, reason and keep-raise clause already
resolved). `AttentionController._idle_workers_row` copies `{text, build_key, escalation}` plus the band's
`band_id` and `faction` onto the idle-workers entry as `HudAttentionVocab.ATTENTION_PROPOSAL`; nothing on the
client composes or rewords the sentence. With no proposal the entry is exactly the old one.

**A proposal raised by falling food (`trigger == "food_falling"`) has no idle hands to ride**, so
`AttentionController._food_falling_row` gives it its own `food_falling` entry (warn; label `"<band> food falling"`,
detail names the chief's proposal; the same proposal block rides under it). When the client's pending-aware idle
count is above zero the idle row carries the proposal and the falling row is not built, so one proposal is never on
two rows; `refresh_idle_rows` swaps between the two. `turn_orb.gd::_food_falling_state` renders it.

**A proposal raised by low yield (`trigger == "low_yield"`) is new ground for a band with no idle hands** (the chief
proposes an off-site Cultivate because people on the food rows work for almost nothing).
`AttentionController._low_yield_row` gives it a `low_yield` entry (warn, the idle row's rung; label
`"<band> hands wasted"`, detail `"Chief proposes new ground"`; the `workers` icon, since the row is about the
hands; located at the band's tile; the same proposal block rides under it, so Approve / Not now relay unchanged).
Precedence is idle row, then the falling row, then this one, so one proposal is never on two rows;
`refresh_idle_rows` covers all four kinds. `turn_orb.gd::_low_yield_state` renders it (`chief_proposal_low_yield`).

**A proposal raised by spoiling (`trigger == "spoiling"`) is a storage build** (drying rack, pit, granary) for a led band
with no idle hand, food not falling and no low-yield hands: the sim's lowest-precedence trigger.
`AttentionController._spoiling_row` gives it a `spoiling` entry (warn; label `"<band> food spoiling"`, detail
`"Chief proposes storage"`; the `storage_pit` hud mark, glyph `🏺`; the same proposal block rides under it). It is
built only when the idle, falling and low-yield rows are all empty, and `_is_idle_or_falling_row` lists it so a pending
edit can swap it. `turn_orb.gd::_spoiling_state` renders it (`chief_proposal_spoiling`).

**The chief's land warning (`trigger == "land_shortfall"`) is ADVICE, not an offer, and rides an entry of its own.**
The sim publishes it as a SECOND `chief_proposals` row behind any build offer, so `_proposal_block_of` reads
the first row that is NOT the warning (a build offer is never displaced by it) and
`AttentionController._land_shortfall_row` reads the warning row, independent of the idle / falling / low-yield / spoiling
chain (`land_shortfall` kind, warn, `"<band> land is short"` / `"Chief's advice"`, located at the band). Its block
carries `advice: true` plus the wire's `feedable` and `mouths`; the orb composes the two lines itself from those
two counts (`LAND_ADVICE_HEADLINE_FORMAT`: "Our land can't feed us all — it feeds about F of our N.", then the
muted `LAND_ADVICE_SUGGESTION`: "Split the band or move camp.", both at `ADVICE_FONT_SIZE` so they stay two
lines in the popover) and draws **Not now only, no Approve**. Not now sends the existing
`defer_proposal <faction> <band> land_shortfall` (the row's own `build_key`). `refresh_idle_rows` leaves the row
alone. Harness: `turn_orb.gd::_land_shortfall_state` (`chief_land_warning` beside an offer,
`chief_land_warning_alone`); both Not now keys and the single Approve are asserted.

- **The orb draws it under the entry's row** (`TurnOrb._reason_block` / `_proposal_block`): the sentence, then
  `Not now` and `Approve`. The orb stays producer-agnostic: it reports a press as
  `proposal_action_requested({action, band_id, faction, build_key})` and does not read what a proposal means.
- **Amber is the escalation-2 rung** (`PROPOSAL_ESCALATION_WASTED`): the sentence takes `HudStyle.WARN` and the
  block a faint `WARN` wash. Rungs 0 and 1 read in the plain ink. It is a block inside the popover row, never a
  pop-up, and it carries no `blocking` flag, so it never holds End Turn.
- **The relay is orb -> `TurnOrbController.proposal_action_requested` -> `HudLayer.chief_proposal_requested`
  -> `Main.format_chief_proposal`**, which builds `approve_proposal <faction> <band>` (the band's durable
  `band_id`) and `defer_proposal <faction> <band> <build_key>` (the sim's token, `rung` or `rung@x,y`, passed
  through untouched; a defer with no key builds nothing).
- **Harness:** `ui_preview` frames `chief_proposal_rung0`, `_rung1`, `_rung2` and `_keep_raise`
  (`chapters/turn_orb.gd`), with the two commands and the no-proposal case asserted; `command_guard` drives
  both verbs through the orb's signal (`approve_proposal` / `defer_proposal` in `EXPECTED_KINDS`), and
  `xtask`'s `band_handle` resolves their band.

## The city join offer (#865)

`AttentionController.city_join_attention` raises one row per own band that is not a ward and carries
`city_join_offer`: `<band> can join <city>`, detail `Joins the city`, locating the band, riding the proposal block
(`ATTENTION_PROPOSAL`) with `HudTribeVocab.ORB_JOIN_FLAG`. `TurnOrb._proposal_block` draws the join shape: the line
`joins in N turns unless it moves` and ONE **Join now** button, no Not now (the sim has no refusal verb: the only way to
say no is to move the band). The press reports `action: join`, and `Main.format_chief_proposal` spells it
`city_join <faction> <band>`. Frame `city_orb_join_offer` (`chapters/city_panel.gd`).

## Questions wait on the stage; answered ones stay as a row

A pending question (`TurnOrbController` asks the stage for the fork; `CampStoryController` for the camp cards) takes the stage when it is empty and otherwise WAITS: an orb row and a count in the strip's `N waiting for you` pill. The fork keeps its `decision` row; the camp warning and At the gates raise generic `waiting:<surface id>` rows (`HudAttentionVocab.waiting_kind`), whose `Open` button brings the surface forward. An unanswered fork still blocks End Turn, and so does an unanswered At-the-gates question (one blocking `waiting:camp_gates` row per camp with an army at its gates, from `set_gates_attention`, on the stage or parked; the generic waiting row skips that id); a waiting camp WARNING does not. There is no held-fork chip, no `set_card_up` and no advance interceptor: End Turn is the orb's ordinary advance.

**An answered row** is a green check, the title, `You chose: <answer>` and `Change ▸`. It has no section heading, is not counted in the badge, does not block, and is cleared when the turn changes. `TurnOrb.set_answered(rows)` draws it and `answer_change_requested(kind, subject)` is its button. Two kinds: `answered_decision` (the fork, from a pending fork whose wire key `answered_choice` is not empty; answering no longer removes the fork, the sim keeps it until the turn resolves) and `answered_camp:<surface id>` (`TurnOrbController.set_camp_answered`, fed by `CampStoryController.answers_changed`). `Change` reopens the card on the stage with the answer on record outlined (`HudStyle.outline_button`); a changed fork answer sends `answer_fork` again.

**An answered row can carry one link of its own, drawn under it** (`_answered_block`, node `AnsweredLink`): the row's
`ANSWERED_LINK_TEXT` / `ANSWERED_LINK_TOOLTIP` keys, pressed as `answer_link_requested(kind, subject)`. It sits below
the row, not in it, because the row's texts clip and a second action beside `Change ▸` would cut them. Its one user is
the camp story's *Call for help →* (`HudCampStoryVocab.HELP_ANSWERS`: Hold, Send out, recon), relayed as
`TurnOrbController.answer_help_requested(surface_id, subject)` to `CampStoryController.call_for_help`.

## The battle caption (#850)

While a camp has an army at its gates the orb carries a caption chip, `End turn · battle at <camp>` (`TurnOrbController.set_battle_caption`, fed by `CampStoryController.end_turn_caption_changed`). The orb is not a text button, so the caption is a chip beside it: to the orb disc's LEFT, vertically centred on it, `HudCampStoryVocab.CHIP_ORB_GAP` clear of it (the popover opens ABOVE the disc, so that side is free). `TurnOrbController._place_battle_caption` reads the live rect from `TurnOrb.orb_rect()` and re-runs on the orb's resize, the viewport's `size_changed` and the chip's own resize, so it follows a window or interface-scale change; there is no screen-corner constant (a fixed bottom offset once floated it mid-screen on a wide window). What a battle cost is on its battle panel, the one battle surface.
| `ui/hud/SupplyPlan.gd` · `SupplySheet.gd` · `SupplyController.gd` | Logistics L1 supply UI (#1075). `SupplyPlan` = static planning (reach, caps, closest-first fills, totals). `SupplySheet` = the modal 620x556 sheet (needs left, givers with steppers right, Fill good / Fill every need / Move), hosted in the HUD compose layer. `SupplyController` = sends `supply_move/fill/not_now` and `band_goal` via `command_requested` (-> `Hud.supply_command_requested` -> `Main.format_supply_command`), and builds the orb's `supply_short` (chiefless short band, "Supply ›") and `supply_ask` (chief's open ask: Not now / Supply... / Give from X) attention rows. The chiefless `supply_short` row offers **Craft ›** when `HudCraftingVocab.can_make` (the sim's `available` craft offer for a short good) and **Supply ›** when `SupplyPlan.has_giver` (the sheet's own in-reach, cap > 0 test); one, both (Craft ghost, Supply primary) or neither can show. Craft emits `craft_requested`, which `Hud` relays to `ProductionController.launch(band, false)` (open, never toggle). With neither button the detail carries the sim's `make_reason` for the worst good (` · Needs Bone-working`), never a negative sentence. Counted phrases ("Short 2 spears", "asks for 1 spear", the sheet head) read the item's `singular_name` / `plural_name` (`StartingLoadoutController.item_count_names` -> `SupplyController.set_item_count_names`, via `HudStoresVocab.count_label` / `many_label`); un-counted mentions ("is short of spears") use the plural; materials, food and fodder keep their mass-noun word. A good whose store row has `committed > 0` (materials lined-up orders and builds still draw) reads `<band> is short of <good>` on the `supply_short` row and `<band> · short of <good>` on the `supply_ask` line, never `runs out in N turns`, because `runout` counts the per-turn use alone; the hungry title keeps precedence on both. **A QUEUED MOVE IS NETTED, NOT WAITED FOR** (#1079): the server queues `supply_move` / `supply_fill` until the turn resolves and publishes the figures as the store row's `coming` / `leaving` (the viewer's own bands only, 0 once resolved; `short`, `status`, `give_*` and the asks stay gross on the wire). `HudStoresVocab.still_short(row)` = `max(short - coming, 0)` is the ONE figure every reader of `short` takes, `is_covered` marks a short or hungry row the queue fully brings (so a `coming`-only row, which carries the schema's default status 0 = hungry, never reads as hungry), `give_at` / `free_stock` net `leaving`, and `live_asks` nets `coming` from a chief's `want` (covered: no row; partial: the smaller count, which the Give button offers). A band whose short goods are all covered has no orb row; a partly covered good reads `Short 2 bone`; severity follows `is_hungry`, which a covered row fails. **THE SEND PATH AND ITS WORDS**: `SupplyController.send_*` adds the band and good NAMES it resolves (`from_name`, `to_name`, `band_name`, `good_name`) to the payload; `Main.format_supply_command` returns `{line, message}` for all four verbs, the message from `HudStoresVocab.supply_message` (`Moving 1 bone from Rushford to Nightbrook`, `Filling Nightbrook's bone` / `Filling Nightbrook's needs`, `Told Ashfell not now: spears`, `Ashfell's goal for spears is now 12`, `... is now 15 turns` for food and fodder); a payload without names still sends with the fallback words. `Main._send_formatted_command` indexes BOTH keys, so a builder missing one is a script error and nothing is sent (the verbs shipped that way from #1075): `command_guard._record` fails any non-empty builder result missing `line` or `message`, the four verbs are recorded for the Rust parser half (`expected_to_band` on a move), and the logistics preview chapter sends each through a `Main` stood up without its scene and a stub inspector (`tools/ui_preview/stub_inspector.gd`) to assert line and message. |

## The supply row's extra goods

A supply row's block lists its further goods as `{texture, tip}` entries under `supply.goods`: the
good's art from `ProductionWidgets.icon_for` (null where it has none, drawn as a faint dot by
`HudWidgets.good_mark`) and the good's name as the hover. The orb draws them and knows nothing
about what a supply is.

## The `supply_short` row leaves out what is already ordered (#1079)

- `SupplyController.attention_rows` reads a chiefless band through `HudStoresVocab.with_orders`, so each
  row carries what the band's own bench owes of it (`HudCraftingVocab.bench_owed`: the `count - made` of
  every order whose recipe makes the good, less the units owed to other bands). The row's goods are
  the short ones with `uncovered_short` above 0 (`short_before_bench - coming - ordered - making`, and 0
  where the wire's `short` is 0); all covered means no
  row, partly covered means the rest (`Short 1 trap`). Food and fodder are never ordered, so they and
  `hungry` are unchanged.
- An order covers its units while it can go on, including while it waits for hands (`blocked_severity`
  neutral). An order that cannot (`danger`: short of a material or tool) covers nothing, the alert stays,
  and the detail appends that order's own `blocked_reason` in place of `make_reason`. The severity is
  read through `ProductionStates.block_of_order`; no sentence is matched. A part-stocked order
  (`short_to_finish`) is a forecast with no severity, so it covers its units.
- The wire's `short` is already net of what the bench finishes in the horizon, so subtracting the order
  from it counts those units twice; `StoreRowState.shortBeforeBench` (`short_before_bench`, never below
  `short`) is the figure the subtraction starts from.
- **The headline good is the one the buttons act on** (`SupplyController._headline`): hungry food first, else the
  first short good (`short_less`: urgency, runout, more people without, more units short) that can be made or given,
  else the first. Craft and Supply act on it when they can; when only another short good can be made (or given) the
  button names it (`Craft baskets ›`). The extra goods and `+N more` leave the headline out.
- **A chief's ask is netted the same way** (`SupplyController._uncovered_asks`, over `live_asks`): where
  the good has units on order the ask's `want` becomes `min(want, uncovered_short(row))`; an ask with
  nothing ordered keeps its `want`, so a covered ask has no row, a
  partly covered one reads the rest on its title, and `Give from` offers that rest. Food and fodder asks
  are unchanged. Only the prompt is quieter: the sheet, Stores and the server's asks between chiefs are
  not touched.
- **Which orders count** (`HudCraftingVocab.bench_owed`): an order's wire `purpose` must be `0` (own need:
  the player's orders and the chief's own-need ones; `1` a neighbour's request and `2` spare kit up to a
  goal cover nothing), and its `for_bands` / `for_tribe` units are subtracted. `by_chief` is not read.
- There is no standing-answer tickbox: the orb popover is its rows and the footer.
- Stores reads the same stamp (`band-city-panel.md`); the Stores badge and the summary stay on the raw
  `short` rows.

## The storehouse offer (#1077, piece 2)

A chief's `spoiling` offer whose `build_key` is `goods_stores:storehouse@x,y` is the kind `storehouse_offer`
(`HudAttentionVocab.is_storehouse_key`): label `<band> goods wearing out`, detail `Chief proposes a storehouse`,
the `storehouse` mark (`TurnOrb.KIND_ICON_SPRITE`), and the sim's sentence beneath. A tribe leader's proposal
keyed `storage:goods_stores:storehouse@x,y` reads `Storehouse · <tribe>`. Neither uses food words.

## The warn-off rows (#844)

A lone demand, stay offer or peace waiting for an answer is named by kind in
`AttentionController._dealing_attention_label`. A source held against us is a critical, locating
`source_held_against_us` row from `build_dealing_attention`, one per held tile source. The arc is
`warn-off.md`.

An ask another people puts to us is not a `dealing_answer` row: `DealingAskController.attention_rows()` supplies
`ask_answer` rows (blocking, non-locating, at most `HudAskVocab.ATTENTION_MAX_ROWS` plus one overflow row), and
`Open` on one brings that ask's card forward through `TurnOrbController.ask_focus_requested`. The way is in
`warn-off.md` "Asks and answers".
