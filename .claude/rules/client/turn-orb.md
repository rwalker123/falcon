---
paths:
  - "clients/godot_thin_client/src/scripts/ui/hud/{AttentionController,TurnOrbController,TurnController,NeedsController,NeedsReads,NeedsModel,Need,NeedParts,NeedPanel,NeedsView}.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/{hud_attention_vocab,hud_needs_vocab}.gd"
  - "clients/godot_thin_client/src/ui/TurnOrb.{gd,tscn}"
---

# The turn orb and "Needs you"

## Key scripts

| Script | Purpose |
|--------|---------|
| `ui/TurnOrb.gd` | **Draws only**: the painted ring of hearth stones (`assets/turn/ring_lit` / `ring_cold`) with `Turn N` and one word, the words for the need on show, and `‹ 1 of 6 ›`. Signals presses |
| `ui/hud/TurnController.gd` | What a press on the orb does, and so its word |
| `ui/hud/NeedsController.gd` | Shows the needs: beside the orb, one in the bottom panel (`NeedPanel`), and the big view (`NeedsView`). Holds the need on show by its key and sends each press on |
| `ui/hud/NeedsReads.gd` · `NeedsModel.gd` · `Need.gd` | The producers' rows read into typed `Need`s (the one place that reads a row Dictionary); the order and the folding; the type, with `Need.Offer` for a proposal |
| `ui/hud/NeedPanel.gd` · `NeedsView.gd` · `NeedParts.gd` · `hud_needs_vocab.gd` | The two surfaces, their shared parts, the words and groups |
| `ui/hud/TurnOrbController.gd` | The narrative-fork panel and the ASSEMBLY of the producers' rows (`_push_attention` → `NeedsController.set_rows(rows, answered)`). Emits its own signals; `HudLayer` relays them |
| `ui/hud/AttentionController.gd` | The band and expedition producers, and routing a row's press to its place |

## The orb

The press does what the one word says (`TurnController`):

| Word | When | The press |
|---|---|---|
| `Answer` | a need blocks the turn | opens it |
| `Fight` | ending the turn starts a battle at a camp | shows that battle's card; one press a fight, once a turn |
| `Look` | a NEW danger | shows the first; once it is drawn every danger counts as seen |
| `Outfit` | an opening kit window is open and not looked at this turn | opens it |
| `End turn` | otherwise | ends the turn, closing the panel and the view |
| `Waiting` | until the next turn's number re-forms | nothing |

- **Offers and warnings never stop the turn**; only a blocking need, each fight, a new danger and an unopened
  kit take a press first, in that order.
- **A danger is new by its sightings** (its key: kind plus the band, hex, herd or subject it is about; a folded
  need has one per member). A sighting counts only once drawn in front of the player, and is forgotten after a
  whole turn without it, so gone and back is new.
- **Presses are ignored for `PRESS_PAUSE_SEC`** after the word or what it does changes (a snapshot, an answer, a
  pending order), so a double press cannot end a turn. Playing alone, no state ignores presses for longer than
  `RESOLVE_TIMEOUT_SEC`.
- **A turn never answered frees the orb after `RESOLVE_TIMEOUT_SEC`** when playing alone. With other seats
  played it says `Waiting for the others` and does not send again.
- **A turn order refused or never sent** frees the orb at once and says `Your turn was not sent`. Anything
  held back (a resting focus, a held stepper, a typed count) is sent ahead of the order (`flush`).
- **Embers** follow the state (lit, cold while waiting, red for danger); the word says it too.
- **The number breaks apart, circles and re-forms** while a turn resolves. The re-form is entered only from the
  ring (an answer during the scatter is held), the animation takes a clamped step so a hitch cannot skip it,
  and `advance_animation` is public so a harness with frozen time can step it.
- **Three forms** (`TurnOrb.Form`): full; compact while another bottom panel is up (the line one line
  above the disc, with a short form per kind when the sentence would not clear the panel); bare disc
  under a stage screen. Compact puts the arrows away, except in the small layout, where they flank
  the need line and the corner stays compact beside the need's own panel too. On an ultrawide the arrows stand
  in the need's panel.
- No press on the orb, a need's panel, `Needs you`, All events or All wards reaches the map.

## Beside the orb and in the bottom panel

The arrows step the open needs; the first press shows the one already named in the bottom panel. The line does
the same, and `‹ 1 of 6 ›` opens the view. The need on show is held by key: when it goes, the one in its place
shows, never the first again. The panel shows the sentence and as many things as fit: each band with its chief's
proposal, `Approve` and `Not now`, or a trouble and the one link that helps.

## Needs you

Groups in order: `Before the turn can end`, `In danger`, `When you like`, then `Answered` (`You chose …`,
`Change`, and the ways back to a battle or a card put away). Nothing is capped; it pages.

- **Danger** is `DANGER_KINDS`, and a supply row of critical severity. Said in red.
- **News is not a need** (`NEWS_KINDS`: a finished build's crew, a gathering, a leader emerged or risen or grown
  old, knowledge learned). All events tells them (`event-dock.md`).
- **Like folds with like.** All free hands are one line (`N hands free in M bands`, or `N hands free, <band>`),
  with the chiefs' proposals inside grouped by verb and rung, never by sentence; two or more bands low on morale
  are one; asks for goods that last over `LATER_ASK_TURNS` are one (`N bands will want goods later`).
- **An answer is remembered by who asks, the band, and the thing offered** (`Offer.sent_key`).
  **`Approve all`** sends at most one approval a band a press, none that is advice or a city join, and none into a place promised to another people:
  that one stays listed with `Promised to the …` and its own `Approve`.
- `Needs you`, All wards and All events close one another; the map view only puts them aside, and they come back
  when it closes. It is a `ListingView`-style big view held under `HOLDER`; `ScreenLayoutController.listing_open()` is true and the detail card is not drawn.

- **An offer says where its place is** from the band (`2 hexes NE`), never coordinates; pressing that shows it
  on the map.

## What a need's press does

A press first puts a stage screen and the map view aside (`make_way`). Putting down a question reopened with
`Change` from `Needs you` returns there. Where a card fills the window, the panel's place is taken by the view.

| Need | Press |
|---|---|
| blocking question, card put off, kit, dealing, ask, leader, store | opens its panel or card (`ATTENTION_KINDS_WITH_A_PANEL`, `waiting:<surface>`) |
| a located trouble | goes to the hex, with its kind and subject (`AttentionController.on_turn_orb_focus`) |
| a place in somebody's list (under-kept, lost, a herd kept or hunted) | that place's job, with the band that holds it selected (`_go_as_owner`); with no owner found, the place itself |
| a store falling with no owner | the same, as the first band that can take from it |
| a band named inside a folded need | jumps to the band |
| an answered one | reopens the card with the answer outlined |

- **A place the band's leader or the elders run** offers no hands: its link reads `To the herd` / `To the
  patch` (road, building, material) instead of `Send hands`, and its line adds who runs it (`_leader_runs`).
- **`Send hands`** opens the job with the `At most` stepper (`JobController.show_hands`).
- **Asks nobody can cover** fold into one need, last in `When you like`: `N wards are short of goods nobody can
  spare` (`bands` unless all are wards, as in the goods-later line). Each entry has `Stores` (that band's
  page) and `Not now`.
- **A page of the view never ends on a heading**: a heading moves with what stands under it to its first offer.

## The producers

Each half of the HUD that finds something says it as one row `{kind, severity, label, detail, x, y}`, plus
`blocking`, `panel_subject` (which subject within a panel), `owner`, `mark`, `tip` and a proposal block. A row
with `x < 0` has no place. `x >= 0` or a kind with a panel gets a link (`Open` unless the row names its word).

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
    (`_starving_pen_at` → `BandPanelController.focus_labor_source`, the Band panel's Hunt-row path), so the panel that
    explains the alert actually opens. **On the double-report question:** a pen only goes unfed when
    the keeper's larder came up short, so the same empty larder usually also trips `starving`
    (critical) on that band. They are **not one alert twice** — one cause, two different losses (the
    people are dying / the herd is dying), two subjects, two jumps, two remedies — but only **one gets
    to shout**: the band's row stays critical, this one rides below at WARN. 
  - The detail line is terse.
  - **`place_lost`** (warn) — every place `WorkTrouble.lost_places` names (the read the work list, All wards and
    the city page use), except one an under-kept or falling-store line already names. It jumps to its place on
    the band's Work page.
  - **`store_falling`** (warn; `AttentionController._falling_store_attention`) - a store of our own people (`own_people`, owner or
    nobody) that holds something of its own (`SupplyPlan.held_goods`: goods merely sheltered do not count) and is falling in THIS turn
    (`turns_until_lost` >= 0; a queued repair nobody works is still falling). Its `store_life_left` (the sim's share 0..1 of the store's
    whole life across every rung it falls through, -1 when not falling, empty or foreign; never `build_fraction`, which runs down once per
    rung) is 0 or above and at or under `STORE_FALLING_MAX_LIFE_LEFT` (0.5). Someone can still save it: some own band lists it in
    `open_stores`, or the row's `store_in_reach` is true (its owner is in reach, which `open_stores` never lists). One row per store, soonest
    lost first; never `blocking`. Label `<Storage pit / Granary /
    Storehouse> falling in`, detail `200 food inside · lost in 11 turns` (one good: `15 hide inside`; several: `N goods inside`, the list most
    first as the row's hover, `tip`); the countdown starts at 1 (the store is lost when the coming turn resolves), read `lost next turn`. The row's `mark` is the store's own art. Jump is `focus_labor_source`. Pinned by
    `logistics_fetch.gd` `_falling_store_rows`, 
  - **`under_kept_rung` / `under_kept_herd`** (warn) — an improved source whose **own crew is not
    keeping it**, on the neglect clock. A site's crew keeps it before it collects
    (`docs/plan_site_crews.md`), so the remedy is that source's work-row stepper; the need is what FINDS the source, a band's rows being spread across the paged list.
    **The urgency rides the detail TEXT, not a card row** — a persistent countdown on the land's rows
    would be a permanent readout of a condition that is usually irrelevant. Detail names the crew, the
    bill and the clock: `Crew short 1 work — sheds in 3 turns` / `Crew short 1.5 work — lapses in 2
    turns` (`HudAttentionVocab.ATTENTION_UNDER_KEPT_DETAIL_FORMAT`). It named the Husbandry or
    Agriculture POOL until those pools retired.

    **Both ask `SourceForecast.is_under_kept`, the herd rows' own gate**, which reads the sim's published
    `upkeepShortfall`. A built patch nobody harvests but the pool keeps raises nothing.
  - **BOTH read the wire's countdown; neither computes one.** `neglectGraceRemaining` is
    `(grace + 1) − neglect`, so **`0` means the penalty is biting NOW** and `N > 0` means it bites in
    N more unworked turns. **`hasNeglectGrace == false` means nothing is at risk** — a wild patch, a
    wild herd — and that bool is the whole reason the zero is safe to publish: without it, "nothing to
    lose" and "losing it this turn" would both read `0`. **A source with the bool false renders no
    countdown at all.** Rows sort biting-now above still-counting-down.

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
    leaves the row non-locating (`x < 0`). It is capped at `ATTENTION_HANDOFF_MAX_ROWS`. The feed line rides the Notable rung (`hud_event_vocab.gd`).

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
    **Non-locating**: the event names its source in words and carries no coordinates. Capped at
    `ATTENTION_HANDOFF_MAX_ROWS` with an overflow row.

  - **`leader_emerged`** (**info**, locating, `_leader_emerged_attention`, event half) — a band gained a chief or an
    elders' council this turn. **Source: the command stream**, the `crew_handoff` pattern exactly: the
    sim's `leader_emerged` event (`core_sim/src/leadership.rs`, `kind=<chief|elder_council> name=<Name>`
    on the detail, the band on the event's own `band` field) is ingested by
    `AttentionController.ingest_command_events`, windowed on the event's own `tick` == `turn - RESOLUTION_TICK_LAG` (`advance_leadership` runs in turn resolution and stamps the pre-advance tick) and
    de-duplicated on `seq` (0 admitted), so a full snapshot's re-shipped ring adds no row. Own-faction
    events only. One row per band, found in the roster `_band_labor` holds when the event half is pushed (part of `event_attention()`, after the gathering rows). Label `"<Band> has a chief"` /
    `"<Band> has an elders' council"`; detail `"Chief <Name> — see the Band tab"` /
    `"<Name> speaks for them — Band tab"` . When the event names no leader the band's cohort `leader_kind` / `leader_name`
    supply them. **Jump → the band's current tile** (plain recenter). A load produces no event for an
    existing leader, so no row after a load. 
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
    ascending. **Jump → the herd** (`_alerted_herd_at` → `BandPanelController.focus_labor_source`,
    so the herd is the picked thing). (Negative controls: a
    stressed herd nobody of ours hunts, a healthy hunted herd and a corralled herd raise no row).

  The fourth (`_awaiting_orders_attention`) runs over the **EXPEDITIONS** split out of that loop:
  - **`awaiting_orders`** (warn) — an expedition in `ExpeditionPhase::Awaiting`: parked at its
    objective, burning provisions, doing nothing until the player acts. Structurally the same class
    as idle workers (a demand on the player, an efficiency loss, not a crisis) — hence WARN, and
    hence it belongs on the orb rather than only on a band panel you happen to have open. **One row
    per party, not one aggregate** (each is a separate decision with its own destination; idle
    workers genuinely IS one aggregate): label = the phase words from `EXPEDITION_PHASE_LABELS`
    ("Awaiting orders"), detail = `"<mission> · <objective>"` (mission from
    `EXPEDITION_MISSION_LABELS`; objective = the party's tile).  **Its Jump reuses the Band
    panel's expedition-row path**: `AttentionController.on_turn_orb_focus` resolves an awaiting expedition
    standing on the jumped-to tile (`_awaiting_expedition_at`) and routes through
    `BandPanelController.select_expedition` (recenter + pin that exact expedition, which the bottom panel then shows),
    falling back to the plain `alert_focus_requested` recenter for the band-located producers.

  A snapshot-driven producer:
  - **`decision`** (critical, **`blocking`**, non-locating): one row per unanswered narrative fork. It is the
    **client-side end-turn gate**; the server never blocks turn resolution and auto-expires an unanswered fork
    to its defer branch. **The gate covers the orb only**: `Inspector._send_turn` (the dev toolbar and
    autoplay) is not gated, since a hard gate would deadlock autoplay, but
    `Inspector.set_turn_advance_observer` → `Hud.note_unanswered_fork()` posts a receipt.

`loadout_kit_short` is the outfitting producer's second kind: a non-locating `warn` row, shown only while a
band's window is open and a committed assignment's `kit_toe` is short; it opens that band's picker like
`opening_loadout`'s (`starting-loadout.md`).

The army's leader rows (`leader_unit_lost`, `leader_unit_none`, `leader_hq_exposed`) and the leader words are
`leaders.md`.

## The KNOWLEDGE producer — a third half of the registry, and its own ordering rule

`docs/plan_knowledge_screen.md` §5. **`knowledge_learned`** — ONE ROW PER TRACK COMPLETED THIS TURN,
non-locating, `info`. It is news, so All events tells it with a `Knowledge` link. Label `"<Discovery> learned"`, over the node's own player-facing name, so one
format covers the ladder tracks and the craft fan alike. It supersedes
`FactionReadouts._announce_knowledge_unlock`, the one-shot System-channel note, which is retired —
see `band-readouts.md`.

> ### ⛔ THE UNSPENT BACKLOG IS NOT A NEED
>
> `Needs you` is for events and losses in progress; an unspent discovery is a standing condition, and a need
> that never goes away teaches the player to stop looking. The action bar's PIP carries it
> (`band-city-panel.md`). `turn_orb.gd` asserts the absence.

### THE ORDERING TRAP, AND THE MECHANISM CHOSEN AGAINST IT

**`build_band_attention` runs at `Hud.update_band_alerts` step 2; `_knowledge.refresh_snapshot()` —
which rolls the turn diff producer 1 reads — runs THIRTY LINES LATER.** A knowledge producer built
beside the band ones therefore reads the PREVIOUS turn's diff and names the wrong discovery, in a row
that renders entirely plausibly. It happens to come out right today only because `Main` dispatches
`update_intensification` before `update_band_alerts` and that section rolls the diff too — a
coincidence of which sections a delta carries, not a guarantee. This is the recorded defect one field
over: the attention producers running before `ingest_snapshot_bands`, so every improved patch alarmed
as unworked on the first snapshot after a load.

**The mechanism is its own half plus a single seam, not an ordering comment.**
`TurnOrbController` caches `_knowledge_attention` beside `_band_attention` and `_push_attention`
folds every half into one `set_rows` replace. `HudLayer._refresh_knowledge_readouts` is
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

## The first frame of a loaded world raises fewer rows, and that is correct

A player who saves with 4 attention rows and loads into 2 has not lost anything. The producers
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
`DECLINE_REASON_LETHAL_COLD` / `_LETHAL_HEAT` keep the tile chip's words (`lethal cold`), so the need and the hex name one fact.
The `turn_orb` chapter asserts each cause and each non-cause (old age, scout, envoy, party, morale).

## The dealings half of the registry (early diplomacy, issue #233)

**A pending item addressed to the player is an attention row**, because the answer window is ONE turn and
a need is what reaches the player on the turn it opens.
`AttentionController.build_dealing_attention` makes one row per RECEIVING band
(`HudDealingsVocab.ATTENTION_KIND_DEALING`): `A people is waiting for your answer` (or `N peoples are waiting for
your answer` when several wait on that band), detail `<their people> · <band>`, `warn`, **not `blocking`**
(silence is the sim's refusal, and the need's job is to say what walking away costs, not to hold the turn).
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

## The chief's build proposal rides the idle-workers row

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
carries `advice: true` plus the wire's `feedable` and `mouths`; `NeedsReads` composes the two lines from those
two counts (`LAND_ADVICE_HEADLINE_FORMAT`: "Our land can't feed us all — it feeds about F of our N.", then the
muted `LAND_ADVICE_SUGGESTION`: "Split the band or move camp.") and the need draws **Not now only, no Approve**. Not now sends the existing
`defer_proposal <faction> <band> land_shortfall` (the row's own `build_key`). `refresh_idle_rows` leaves the row
alone. Harness: `turn_orb.gd::_land_shortfall_state` (`chief_land_warning` beside an offer,
`chief_land_warning_alone`); both Not now keys and the single Approve are asserted.

- **`NeedsController` sends the press** as the payload `{action, band_id, faction, build_key}`
  (`Need.Offer`); it does not read what a proposal means. It never blocks the turn.
- **The relay is `NeedsController.proposal_requested` -> `HudLayer.chief_proposal_requested`
  -> `Main.format_chief_proposal`**, which builds `approve_proposal <faction> <band>` (the band's durable
  `band_id`) and `defer_proposal <faction> <band> <build_key>` (the sim's token, `rung` or `rung@x,y`, passed
  through untouched; a defer with no key builds nothing).
- **Harness:** `ui_preview` frames `chief_proposal_rung0`, `_rung1`, `_rung2` and `_keep_raise`
  (`chapters/turn_orb.gd`), with the two commands and the no-proposal case asserted; `command_guard` drives
  both verbs through the proposal signal (`approve_proposal` / `defer_proposal` in `EXPECTED_KINDS`), and
  `xtask`'s `band_handle` resolves their band.

## The city join offer (#865)

`AttentionController.city_join_attention` raises one row per own band that is not a ward and carries
`city_join_offer`: `<band> can join <city>`, detail `Joins the city`, locating the band, riding the proposal block
(`ATTENTION_PROPOSAL`) with `HudTribeVocab.ORB_JOIN_FLAG`. The need offers one **Join now** button, no `Not now`
(the sim has no refusal verb: the only way to say no is to move the band). The press reports `action: join`, and
`Main.format_chief_proposal` spells it `city_join <faction> <band>`. Frame `city_orb_join_offer` (`chapters/city_panel.gd`).

## Questions and cards

A pending question (the fork; `CampStoryController` for the camp cards) takes the stage when it is empty and
otherwise WAITS, as a need and a count in the strip's `N waiting for you` pill. A camp warning and At the gates
raise `waiting:<surface id>` rows (`HudAttentionVocab.waiting_kind`). An unanswered fork or At-the-gates question
blocks the turn; a waiting camp warning does not. An answered one stays under `Answered` until the turn changes;
the sim keeps an answered fork in `pending_forks` with `answered_choice` until the turn resolves, and a changed
answer sends `answer_fork` again. The camp story's *Call for help →* is that row's extra link
(`HudCampStoryVocab.HELP_ANSWERS`). While a camp has an army at its gates the orb reads `Fight`
(`TurnOrbController.set_battle_caption`), and its line says which camp.

| `ui/hud/SupplyPlan.gd` · `SupplySheet.gd` · `SupplyController.gd` | Logistics L1 supply UI (#1075). `SupplyPlan` = static planning (reach, caps, closest-first fills, totals). `SupplySheet` = the modal 620x556 sheet (needs left, givers with steppers right, Fill good / Fill every need / Move), hosted in the HUD compose layer. `SupplyController` = sends `supply_move/fill/not_now` and `band_goal` via `command_requested` (-> `Hud.supply_command_requested` -> `Main.format_supply_command`), and builds the orb's `supply_short` (chiefless short band, "Supply ›") and `supply_ask` (chief's open ask: Not now / Supply... / Give from X) attention rows. The chiefless `supply_short` row offers **Craft ›** when `HudCraftingVocab.can_make` (the sim's `available` craft offer for a short good) and **Supply ›** when `SupplyPlan.has_giver` (the sheet's own in-reach, cap > 0 test); one, both (Craft ghost, Supply primary) or neither can show. Craft emits `craft_requested`, which `Hud` relays to `ProductionController.launch(band, false)` (open, never toggle). With neither button the detail carries the sim's `make_reason` for the worst good (` · Needs Bone-working`), never a negative sentence. Counted phrases ("Short 2 spears", "asks for 1 spear", the sheet head) read the item's `singular_name` / `plural_name` (`StartingLoadoutController.item_count_names` -> `SupplyController.set_item_count_names`, via `HudStoresVocab.count_label` / `many_label`); un-counted mentions ("is short of spears") use the plural; materials, food and fodder keep their mass-noun word. A good whose store row has `committed > 0` (materials lined-up orders and builds still draw) reads `<band> is short of <good>` on the `supply_short` row and `<band> · short of <good>` on the `supply_ask` line, never `runs out in N turns`, because `runout` counts the per-turn use alone; the hungry title keeps precedence on both. **A QUEUED MOVE IS NETTED, NOT WAITED FOR** (#1079): the server queues `supply_move` / `supply_fill` until the turn resolves and publishes the figures as the store row's `coming` / `leaving` (the viewer's own bands only, 0 once resolved; `short`, `status`, `give_*` and the asks stay gross on the wire). `HudStoresVocab.still_short(row)` = `max(short - coming, 0)` is the ONE figure every reader of `short` takes, `is_covered` marks a short or hungry row the queue fully brings (so a `coming`-only row, which carries the schema's default status 0 = hungry, never reads as hungry), `give_at` / `free_stock` net `leaving`, and `live_asks` nets `coming` from a chief's `want` (covered: no row; partial: the smaller count, which the Give button offers). A band whose short goods are all covered has no orb row; a partly covered good reads `Short 2 bone`; severity follows `is_hungry`, which a covered row fails. **THE SEND PATH AND ITS WORDS**: `SupplyController.send_*` adds the band and good NAMES it resolves (`from_name`, `to_name`, `band_name`, `good_name`) to the payload; `Main.format_supply_command` returns `{line, message}` for all four verbs, the message from `HudStoresVocab.supply_message` (`Moving 1 bone from Rushford to Nightbrook`, `Filling Nightbrook's bone` / `Filling Nightbrook's needs`, `Told Ashfell not now: spears`, `Ashfell's goal for spears is now 12`, `... is now 15 turns` for food and fodder); a payload without names still sends with the fallback words. `Main._send_formatted_command` indexes BOTH keys, so a builder missing one is a script error and nothing is sent (the verbs shipped that way from #1075): `command_guard._record` fails any non-empty builder result missing `line` or `message`, the four verbs are recorded for the Rust parser half (`expected_to_band` on a move), and the logistics preview chapter sends each through a `Main` stood up without its scene and a stub inspector (`tools/ui_preview/stub_inspector.gd`) to assert line and message. |

## The supply row's extra goods

A supply row lists its further goods as `{texture, tip}` entries under `supply.goods`: the good's art from
`ProductionWidgets.icon_for` (null where it has none) and its name as the hover.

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

- Stores reads the same stamp (`band-city-panel.md`); the Stores badge and the summary stay on the raw
  `short` rows.

## The storehouse offer (#1077, piece 2)

A chief's `spoiling` offer whose `build_key` is `goods_stores:storehouse@x,y` is the kind `storehouse_offer`
(`HudAttentionVocab.is_storehouse_key`): label `<band> goods wearing out`, detail `Chief proposes a storehouse`,
the `storehouse` mark, and the sim's sentence beneath. A tribe leader's proposal
keyed `storage:goods_stores:storehouse@x,y` reads `Storehouse · <tribe>`. Neither uses food words.

## The warn-off rows (#844)

A lone demand, stay offer or peace waiting for an answer is named by kind in
`AttentionController._dealing_attention_label`. A source held against us is a critical, locating
`source_held_against_us` row from `build_dealing_attention`, one per held tile source. The arc is
`warn-off.md`.

An ask another people puts to us is not a `dealing_answer` row: `DealingAskController.attention_rows()` supplies
`ask_answer` rows (blocking, non-locating), and
`Open` on one brings that ask's card forward through `TurnOrbController.ask_focus_requested`. The way is in
`warn-off.md` "Asks and answers".
