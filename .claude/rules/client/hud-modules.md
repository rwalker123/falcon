---
paths:
  - "clients/godot_thin_client/src/scripts/Hud.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/**"
---

<!-- Extracted verbatim from lines 169-170;173-175;183-184;187-190;222-225 of clients/godot_thin_client/CLAUDE.md at blob 20553fb8f9b193b80338a8c06765d511b81b601e
     (the PRE-SPLIT original — read it with `git cat-file blob 20553fb8f9b193b80338a8c06765d511b81b601e`;
     clients/godot_thin_client/CLAUDE.md itself is now the hub, where the routing table lives).
     Regenerate with scripts/split_claude_md.sh -->

<!-- HAND-EDITED SINCE EXTRACTION: the "rules that keep it safe" + "the process" sections
     below were moved down out of the client hub (they only bind when you are inside
     ui/hud/, which is exactly what this file's paths: gate on). A re-run of
     split_claude_md.sh without re-pinning the blob would drop them. -->

# Hud.gd and the ui/hud module reference

The hub carries the module TAXONOMY — which kind a new piece of code is, and the rule that
`HudLayer` is none of them. This file carries what you need once you are actually extracting.

## The rules that keep it safe

Each was learned the hard way — see `docs/plan_hud_decomposition.md`.

- **Reflective / harness-reached methods stay as thin `HudLayer` delegators.** `Main.gd` reaches
  `HudLayer` by `has_method` / `has_signal`, and a failed probe **fails SILENTLY** (no error — the
  wiring simply never happens). So a controller emits its OWN signals and `HudLayer` RELAYS them, and a
  `has_method`-probed name is never moved off `HudLayer` (it keeps a thin delegator). The same applies
  to the `ui_preview` / `band_panel_preview` harnesses, which poke some `HudLayer` privates by DIRECT
  field access — those hard-error on a move (budget for the repoints).
- **Watch the hidden member straddle.** A bare `bool` / `int` / `Dictionary` written by one cluster and
  read by another is invisible to a call-graph scan and silently welds the two. **Before splitting a
  cluster, grep for shared MEMBERS, not just shared functions** — this bit the arc four times
  (`_grid_wrap_horizontal`, the three tint scalars, `_food_flow_present`, `_band_zone_tier`).
- **"An injection you still have to hold is relocated, not eliminated."** Moving a helper out while
  keeping the Callable to reach it has not reduced coupling. The real win is a controller holding a
  typed collaborator ref (`TargetingController` collapsed BandPanelController 6→3), or calling an
  all-`static` layer directly (FactionReadouts is now injection-free).
- **A `const` moves iff EVERY reader moved — but dependency DIRECTION outranks that rule.** A leaf
  (`HudStyle`, a vocab module) must NEVER be made to depend on `HudLayer`; a stray reader becomes a
  **downward alias** instead. And `const` initializers evaluate at class load, so a cross-class
  const-ref **cycle fails to load the WHOLE client** — keep vocab leaves acyclic (`HudConst` reads
  nothing) and honor the co-location constraints noted on the vocab-module row.
- **Extract shared layers BEFORE controllers.** A controller pulled out over a still-inline shared
  layer needs a dozen Callable injections to reach it; extracting the all-`static` layer first drops
  that surface dramatically (this took `DrawerComposeController` from 36 injections to 3).
- **A `RefCounted` can't `add_child` or `get_tree()`** — pass the HUD `CanvasLayer` as a host `Node`
  and parent / `await` through it (the `TurnOrbController` fork-panel pattern). **Reparenting a `%Name`
  node clears `unique_name_in_owner`** — pass scene nodes by reference, never reparent them.

**The process when a cluster genuinely needs extracting:** MEASURE first (grep the surface — functions
AND members AND every reflective/harness seam), verify each "X-only" claim's REACHABILITY (not just its
presence — a dead branch is not a dependency), then extract behaviour-neutral with `ui_preview` /
`band_panel_preview` / `marker_field_guard` as the safety net. The same discipline applies to the other
big client files that were decomposed the same way (the native `lib.rs` module map; `Inspector.gd` →
per-tab panels).

## AN OPTIMISTIC WRITE NEEDS A ROLLBACK, AND THE SEND'S OUTCOME IS ONLY KNOWN IN `Main`

`Hud._emit_assign_labor` records the pending entry BEFORE the command is emitted — which is right, the
card must answer the stepper on the frame it was pressed — and nothing rolled it back when the send
FAILED. Reported from play: an `assign_labor 0 1 scout 3 kit wayfinding` that never reached the
server (`Inspector.gd`'s `err != OK` transport branch) left the Scout card showing three scouts the
sim had never heard of until the next turn's `reconcile_pending` quietly took them away. One screen,
two answers, and the wrong one was the one with the number on it.

- **`Main._send_runtime_command` / `_send_formatted_command` ANSWER whether the line went.** They
  warned and returned nothing; every caller that wrote something on the strength of that call must now
  roll that write back on `false`, and the rest may ignore it exactly as before. `false` covers a
  builder that DECLINED and a transport that refused — the same fact to a caller holding an overlay.
- **The rollback is reached by a `has_method` PROBE, like every other HUD call from `Main`**
  (`drop_pending_assign` / `drop_pending_move`, through `_hud_invoke`). That probe fails SILENTLY, so
  both are thin `HudLayer` delegators and stay ones; the DROP itself lives on `HudBandLaborState`
  beside `record_pending_assign` / `reconcile_pending`, where the overlay's data lives.
- **THE PAYLOAD CARRIES THE ROLLBACK HANDLE, and it is not a command token.** Every reader of the
  overlay looks a band up by the CLIENT-LOCAL `entity`, never by the durable `band_id` the command
  names, so the emitted payload carries `pending_entity` — read by no `format_*` builder and handed
  straight back to the drop. `TargetingController`'s `move_band_requested` payload carries the same
  key for the same reason.
- **IT DROPS THAT ENTRY AND NOTHING ELSE.** A rollback that emptied the whole overlay satisfies "the
  bad entry is gone" and is a WORSE bug — it discards the player's other un-acknowledged edits on the
  same band. `pending_key` is the identity; the entity's record is pruned only once it is genuinely
  empty, so a band with a pending MOVE keeps it.
- **`_after_pending_change()` RUNS ON THE ROLLBACK TOO** — the same re-render and MapView push the
  write got. Without it the card keeps the number it has just stopped believing.
- **NO RETRY, NO RECONNECT, NO QUEUE OF UNSENT COMMANDS.** A resend without the player's knowledge is
  worse than a dropped one.

**Asserted PNG-LESS in `band_panel_preview._assert_pending_assign_rollback`** — a card showing three
scouts is a perfectly ordinary card, and the whole defect is that the number is fiction. It drives
the REAL emitter (so the payload under test is the one `Main` receives), asserts the `has_method`
names `Main` probes for, then drops one entry and requires an unrelated pending edit on the SAME band
to SURVIVE. The survivor is half the claim.

## One band, one name — the sim owns it, and nothing counts rows

Issue #615. Every `PopulationCohortState` carries a `name`, minted sim-side at founding and unique
within a faction; the decoder puts it on the cohort dict under `name`. **`HudFormat.band_name(entry)`
is the client's single rule for turning a cohort into words**, and every surface that prints a band —
the cycler, the band picker, the Band/City header, the faction page's drill-downs, the turn orb's
attention rows, the map markers, the event dock's `band=` substitution — resolves through it.

**What it replaced was two different counting rules, and they disagreed in play.**
`HudFormat.band_display_name(_entry, index)` returned `"Band %d" % index` over the roster
`update_band_alerts` had already stripped expeditions out of; `MapView._rebuild_unit_markers` kept its
own counter over the RAW `populations` array, parties included, plus a dedup loop that bumped the
counter on a collision. One live expedition therefore shifted every later band by one **on the map
only** — the player read `Band 5` off the map and the Assign Hunters picker called that same band
`Band 4`. Worse and never hit in play: any band death silently renamed every band after it, on every
surface at once.

Three consequences worth stating, because each is a thing a future change can quietly undo:

- **A PARTY IS ITS BAND'S PEOPLE, TAGGED WITH ITS MISSION.** A detached party publishes its home
  band's name verbatim while carrying its own `band_id`, so `band_name` renders it `Ashfell (Scout)` —
  `HudExpeditionVocab.PARTY_SHORT_LABELS` supplies the one-word forms, and an unknown mission degrades
  to the bare name rather than to `Ashfell ()`. **The suffix is composed INSIDE `band_name`**, never at
  a call site: a caller appending its own mission word would be a second naming rule, which is the
  thing this function exists to make impossible.
- **`HudBandLaborState.band_label_for_id` searches parties as well as bands.** A party carries its own
  `band_id`, so an event about one found nothing on a bands-only search and rendered nameless. `""` is
  still the answer for a band the roster does not hold at all — a real answer callers act on
  (`another people` on a road's keeper row, `Band near (44, 9)` on a tie's subject), and never a
  fabricated label.
- **`Band #<id>` is a FIXTURE TELL, not a fallback that ships.** `band_name` falls back to
  `BAND_ID_FALLBACK_NAME_FORMAT` on an empty `name`, which a real snapshot never produces. It is the
  durable id, not a row number, so it stays put when another band dies. Seeing it on a preview frame
  means a fixture cohort reached the HUD without passing through `BandFx.with_band_id`, which stamps a
  name for exactly this reason.

The sim's own `Band <id>` spelling in an event label (`HudEventVocab.SIM_BAND_LABEL_FORMAT`) is NOT a
fourth counting rule and stays: a label is composed sim-side with no roster in reach, so it spells the
durable id out and the client swaps its own name in at a digit boundary. See `event-dock.md`.

## Key scripts

| Script | Purpose |
|--------|---------|
| `Hud.gd` | HUD layer. **The right-dock legend card is GONE** — `TerrainLegendPanel`, `LegendController`, `update_overlay_legend` / `toggle_legend` / `_on_legend_sort_pressed`, the `LEGEND_SORT_FIELD_*` aliases, the `legend_suppressed` preference and the `L` binding all went with it: the map's legend rides the minimap picker's own popover now, keyed to whichever channel is painted (`overlay-channels.md`). `MapView._build_terrain_legend` survives as that popover's answer for the bare map — the biome key, which is not the same table as `terrain_tags`. **The left-dock COMMAND FEED and its controller are GONE** (issue #272 — see `event-dock.md`): `ingest_command_events` now feeds the Telling alone, `reset_command_feed`/`toggle_command_feed`/`_note_command_feed` are deleted, and the client-side notes that used to land in the feed leave on a new **`system_note_requested(label, detail)`** signal (`note_system_event`), which `Main` relays to the event dock's System channel. Also: the left card (`TilePanel`), which holds only an open verb's form in the height-capped `%SubjectScroll`/`%SubjectBody` (`%AllocationPanel`). **Player-band detail is the dockable `BandCityPanel`'s** (`BandPanelController.render_band`) — see "Band/City dockable panel". Turn readout (the standalone band Alerts panel was folded into the turn-orb attention model — see "Turn orb & attention model"). **The cross-cluster selection + labor state is extracted into two `RefCounted` models (Phase 0, `docs/plan_hud_decomposition.md`), held as `_selection` / `_band_labor`**: `HudSelectionState` owns the selection triplet (`tile_info()`/`unit()`/`herd()`), the lit-row kind `subject()`, the roster, and the sticky-selection guard `choice_tile()`; `HudBandLaborState` owns the snapshot-captured `player_band()` / `player_bands()` (the full player-faction list backing the band-picker + the panel cycler) / `player_expeditions()` / `panel_band()` / `world_herds()`, the grid scalars (width/height **and** the horizontal-wrap flag — `wrap_horizontal()`, which moved off `HudLayer` in Phase 2c-2b so every wrap-aware hex distance reads the pair from one place), the turn, the losing-population diff, the forage-patch / food-module lookups, and the optimistic `pending_labor()` overlay (incl. `effective_worker_map` / `effective_idle`). A THIRD model, `ComposeState` (Phase 2c-1), is held as `_compose` and owns the forage/hunt/party compose state + a pending band verb. All three live in-file as `HudLayer` members; every former `_selected_*` / `_player_*` / `_pending_*` / `_forage_assign_*` / `_hunt_assign_*` / `_send_party_*` field is now an accessor/mutator call. (`_selected_food_module` / `_selected_food_is_hunt` were DELETED in 2c-1 — 7 writes, zero readers, since Phase 2a/2b took the readers and `SelectionCardController` re-derives `tile_info.get("food_module")` locally.) Roster selection emits `roster_occupant_selected`; labor edits emit `assign_labor_requested` / `move_band_requested` / `cancel_order_requested` (clear-all). **The shared forecast/estimate MATH has left this file** for `ui/hud/SourceForecast.gd` (all-`static`, stateless) — every yield readout, pre-commit forecast, worker cap and raid verdict is now a `SourceForecast.*` call, and the forecast vocabulary constants it owns are re-exported here as a labelled block of `const X = SourceForecast.X` aliases. **The shared WIDGET FACTORY and the FORMAT/vocabulary helpers have left too** — `ui/hud/HudWidgets.gd` and `ui/hud/HudFormat.gd` (both all-`static`, same idiom), so ~104 call sites here are now `HudWidgets.*` / `HudFormat.*`. The node-building that reads state or emits lives in the controllers. What is left on `HudLayer` is the one-line `_hex_distance_wrapped` pass-through (the band-panel band/work/parties zone BUILDERS left into `ui/hud/BandPanelController.gd` — Phase 2d, and the drawer RENDER DISPATCH left into `ui/hud/SubjectDrawerController.gd` — Phase 2c-3) (the three stylebox factories finally went to `HudStyle`, whose remit they always were, and the zone CHROME + the stacked composition bar to `HudWidgets` — see the `BandPanelController` shared-layer pass) that supplies the grid pair (from `_band_labor.grid_width()` / `wrap_horizontal()` now — the wrap flag moved onto the labor model). **The shared DETAIL-RENDER layer has left too** — `ui/hud/DetailFormat.gd` (all-`static`) plus its node-owning half `ui/hud/DisclosureController.gd` (held as `_disclosures`): the BBCode renderer, its key→tint registry, the ~20 detail label / `*_value_hex` leaves, the pure band food arithmetic, and the whole Food/Morale disclosure + popover cluster. **Three `HudLayer` members went with it and did not come back** — `_selected_band_food_turns` / `_selected_band_morale` / `_selected_band_output` were per-render OUT-PARAMETERS of the formatter, so they became fields on a `DetailFormat.Context` each host constructs LOCALLY and threads through its line producer; the four reset sites collapsed to two local constructions (`_build_vitals_label` and the drawer's occupant context) and two deletions (`_render_selection_panel` / `_render_band_into_panel`, whose resets were only ever protecting a member that no longer exists). **The band/party DETAIL-LINE PRODUCERS have since left too**, in a three-way split: the ones that turned out PURE became `DetailFormat` statics once their one reach-out was threaded in as a parameter (`herd_summary_lines` and the expedition row tooltip `expedition_row_tooltip`, which takes the already-resolved `target_herd`); the genuinely STATEFUL remainder went to `ui/hud/BandDetailLines.gd` (held as `_banddetail`); and `_format_stockpile_label` became `HudFormat.stockpile_label`, which also DELETED `FactionReadouts`' `_format_stockpile_label_fn` injection (both that helper and its two readers are since retired — see the `FactionReadouts` row). `_food_flow_present` went with them (it is a private handshake between two producers, both of which moved). What STAYS here of that family is `_herd_label_for_id` — the one genuine injection, since it reads `_selectioncard` AND `_selection` AND `_band_labor` (the LAND drawer's terrain-line producer `_tile_terrain_lines` left with the render dispatch into `SubjectDrawerController` — Phase 2c-3). `_meter_bar` moved to `HudFormat.meter_bar` (the pure format layer) and `_labor_assignments_of` consolidated onto `HudBandLaborState.labor_assignments_of` (a public static, merging the byte-identical copy that already lived there), so their readers call them as `HudFormat.X` / `HudBandLaborState.X` with no HudLayer method or Callable injection |
| `ui/hud/HudSelectionState.gd` | `RefCounted` state model (HUD decomposition Phase 0) — "what the player is looking at": the selection triplet (`tile_info`/`unit`/`herd`), the lit-row `subject` (`SUBJECT_LAND`/`UNIT`/`HERD`, aliased back onto `HudLayer`), the assembled roster, and the sticky-selection `choice_tile`. Encapsulated mutators (`select_tile`/`set_tile_info`/`select_unit`/`select_herd`/`select_land`/`set_subject`/`set_roster`/`note_choice_tile`/`clear`) each emit `changed(reason)` — emitted in Phase 0, consumed by nothing yet (Phase 2). Pure DATA, no node refs; accessors return by reference (matches the HUD's in-place-mutation) |
| `ui/hud/PanelTabs.gd` | All-`static` builder of the one page tab and its row (see "Page tabs") |
| `ui/hud/HudTeardown.gd` | All-`static` release of the HUD's `RefCounted` controllers and models, run from `HudLayer._notification(NOTIFICATION_PREDELETE)` (#1142). The controllers hold each other in loops (typed sibling members, stored Callables, lambdas, which keep their `RefCounted` `self` alive), so without it 18 of them and their scripts were reported leaked at every exit. It walks every `RefCounted` with a `res://src/` script reachable from `HudLayer`'s members (through Arrays, Dictionaries and a Callable's target), drops each one's outgoing signal connections, and empties every member: Object to `null`, Callable to `Callable()`, an Array or Dictionary SWAPPED for an empty one of the same type, never cleared in place, since the container may be shared with a holder that outlives the HUD. **It is reflective on purpose**: a hand-written `release()` per controller goes stale the first time a field is added, and the leak comes back silently. A new controller needs no teardown code of its own. Nodes and Resources are never touched. Measured with `tools/mem_probe.gd` (`test-harnesses.md`) |
| `ui/hud/FactionReadouts.gd` | `RefCounted` **MODEL** (HUD decomposition Phase 1a, `docs/plan_hud_decomposition.md`) owning the player faction's per-faction snapshot readouts — its sedentarization, its discovered Wondrous Sites and its intensification-ladder knowledge. **IT OWNS NO NODES — a pure MODEL, and it was `TopBarReadouts` until it stopped being one.** It rendered eight Labels in the HUD's top-right block (the Sedentarization meter, the `Pop …` demographics line, the discovered-sites strip, the `⚒ Your people know:` strip, plus `Turn N` and the `Units · Logistics · Sentiment` metrics line), and **issue #450 retired that whole block** — `TurnBlock`, `TopBar` and all eight Labels are deleted from `HudLayer.tscn` — because the Band/City dock's FACTION PAGE says the same things better: the PEOPLE bar for the demographics, the KNOWLEDGE zone for the other three, the turn orb's own face for `Turn N`. It was renamed in the same PR rather than left describing where the data used to be drawn. **What survives is the INGEST, and that is why it is still a cluster**: all three wire fields are per-faction ARRAYS, and this is the ONE place they are filtered to `PLAYER_FACTION_ID` and retained, so the faction page reads one answer through `faction_tracks` / **`faction_sedentarization`** / **`faction_discovered_sites`** rather than walking the arrays again and getting a second opinion about whose faction is being reported. **The DEMOGRAPHICS path is gone outright, ingest and all** — the PEOPLE bar sums the BANDS' own whole brackets, so a per-faction total would be a second source of truth for the head count; `Hud.update_demographics` and `Main`'s dispatch went with it and the wire section has no client reader. `render_overlay` went too: its turn readout is the orb's and its metrics line is retired, so `HudLayer.update_overlay` keeps only `_band_labor.set_turn` + `_turnorb.set_turn` (its `metrics` parameter is unread and stays, because `Main._hud_invoke` reaches the method BY NAME and a failed probe fails silently). The strip-only display constants went with the labels — `METER_BAR_CELLS` (the wider Sedentarization meter), `DISCOVERIES_GLYPH` / `DISCOVERIES_UNKNOWN_GLYPH` / `DISCOVERIES_STRIP_SEPARATION`, `KNOWLEDGE_STRIP_PREFIX` / `KNOWLEDGE_STRIP_TRACKS_PER_LINE` / `KNOWLEDGE_KNOWN_BADGE` / `INTENSIFICATION_SEGMENT_SEP` — as did `_rebuild_discoveries_strip` and its two node factories, `_knowledge_meter_text` and `_sedentarization_color`. `KNOWLEDGE_METER_CELLS` stayed: `FactionRollup` reads it, so the page and the ingest cannot disagree about what half-learned looks like. The sedentarization entry carries no stage (#176). **The left-dock Stockpiles card LEFT this cluster** (issue #381): it was retired for the band dock's Trade row, which was purely BAND-scoped (a per-turn rate, no faction stock) and has itself since been retired with the account (arc #527), so **no HUD cluster reads `faction_inventory` any more** and `HudLayer.update_stockpiles` is gone with it — `MapPanel.apply_update` is the snapshot key's remaining consumer. **It also ingests the player's MOBILITY entry (issue #800, `update_mobility` / `faction_mobility`, replaced wholesale when the snapshot's `mobility` key arrives and cleared per world), rendered as the faction page's Settling `Mobility` row.** Hud holds it as `_topbar` and keeps thin reflective delegators (`update_sedentarization`/`update_discoveries`/`update_intensification`, reached by `Main._hud_invoke`). Holds PURE data and no nodes; owns `_intensification_knowledge` (moved off HudLayer; `_stockpile_totals` went with the retired card, and `_knowledge_announced` with the retired unlock note). Its `faction_knowledge()` is PUBLIC because HudLayer's policy-gate reasons (`_forage_policy_gates` / `_hunt_policy_gates`) read this cluster's knowledge back. **IT TAKES NO INJECTION AT ALL NOW, and `FactionReadouts.new()` takes no argument.** Its last one was `_note_sink`, where the one-shot knowledge-unlock nudge went — a `CommandFeedController` reference originally, then `HudLayer.note_system_event` (the event dock's System channel) once that feed was retired. The turn orb's freshly-learned row supersedes that nudge (`docs/plan_knowledge_screen.md` §5), so the cluster is pure ingest again; `KNOWLEDGE_UNLOCK_NOTES` stays because `KnowledgeRoster` reads it for the knowledge screen's detail pane (see `band-readouts.md`). `TurnOrbController` (the unanswered-fork receipt) still holds that Callable, for the reason it is a Callable: the panel belongs to `Main` and neither it nor the HUD owns it. `TargetingController` holds none: a pick's refusal is a hint at the cursor (`targeting.md`).** Otherwise every shared-but-PURE helper it used to inject or duplicate is all-`static` and called directly: **`HudFormat.meter_bar`** (the retired Sedentarization + knowledge strips, and `FactionRollup`'s two meters now; was the last injected Callable, `_meter_bar_fn` — dropped when `_meter_bar` moved to `HudFormat`, which the herd-drawer danger bars already wanted), `HudFormat.progress_percent` (was a second injected Callable), `HudWidgets.set_label_tooltip` (was a verbatim private COPY, deleted) (`HudFormat.stockpile_label` was the third injected Callable, `_format_stockpile_label_fn`; it is **deleted** — the Stockpiles card and the band drawer's accessible-stock rows were its only two readers and both are retired). Its ingest is behaviour-identical to the old inlined top-bar code; only the rendering is gone. |
| `ui/hud/FactionNames.gd` | **All-`static` STORE of every faction's sim-minted name** — the campaign section's `faction_names` (`[{faction, name}]`, world-visible), ingested by `Main` (`update`) and cleared per world by `Main._reset_per_world_state` (`reset`). Static rather than a `HudLayer` model because its readers span owners: the event dock (a `Main`-owned CanvasLayer), `FactionMark` (a static helper) and the faction page header. **`FactionMark.faction_name` is the ONE resolver over it** (fallback `Faction N` only for a missing row); the faction page title reads `name_of` directly so it can fall back to `Your people` instead. See `event-dock.md` and `band-city-panel.md` → "THE HEADER NAMES THE PEOPLE" |
| `ui/hud/LineageWorld.gd` · `hud_lineage_vocab.gd` | **The breeding ceiling's client half** (issue #691, `band-readouts.md` -> "The fourth growth factor and the Family limit row" and `band-city-panel.md` -> "The faction page's Family limit row"). `LineageWorld` is an all-`static` STORE of the campaign section's two world constants (`lineage_people_per_line`, `lineage_free_breeding_at`; 0 = unchanged), written by `Main`, cleared per world. `HudLineageVocab` is the vocab module for the faction page's Family limit row, its popover and the split sheet's FAMILY LIMIT block: the keys, the strings, the line-shape sentinels `DetailFormat.detail_bbcode` renders, and the pure static readings (`limit_stated`, `faction_groups`, `faction_popover_lines`, `split_taken`, `split_limits`, `split_warning`) - static funcs evaluated on call, so the leaf stays cycle-safe |
| `ui/hud/DockScrollFit.gd` | Shared sizing for a dock card whose content grows without bound (**the left card's drawer**, which calls the split-out `fit_height(scroll, content_height, …)` because its body is a VBox of live controls rather than a RichTextLabel — `fit(scroll, label, …)` is now written in terms of it, so the height math exists once — the Telling panel grows to fit its own bounded page capped at `PAGE_MAX_HEIGHT` now and no longer uses this): grow to fit the label, capped by the room left in the dock's `ScrollContainer` beneath it, so the card scrolls INTERNALLY rather than dragging the fixed panels through the dock scroll. **"Room left" excludes what the cards BELOW it need** (`_height_reserved_below`, summed over *visible* following siblings): a growing card used to always be the LAST in its dock so the distinction never arose, but the retired command feed sat ABOVE the fixed cards in its dock and claiming everything beneath it pushed them clean out of the visible dock. **The rule outlived the card that taught it** — the feed is gone (the event dock replaced it), so nothing in the tree currently exercises `_height_reserved_below`, and the next growing card placed anywhere but last would need it again. Only visible siblings count, so the both-hidden default is unchanged and toggling one on simply hands the room back. **Deliberately not `AutoSizingPanel`** — that one sizes a FREE-FLOATING control against the viewport (`global_position` + anchors + `offset_bottom`, as NarrativeForkPanel and the Inspector do), and a card inside the dock's VBoxContainer has neither: the container overwrites its size every layout pass and the ceiling that matters is the DOCK's remaining height. `PanelCard` + this helper is the container-side equivalent |
| `ui/hud/WorkList*.gd` · `WorkTrouble.gd` · `Places*.gd` · `ui/list/*.gd` | The list on the left and the panels its rows open: `band-city-panel.md` |
| `ui/hud/HudWidgets.gd` | **All-`static`, stateless** shared WIDGET FACTORY (HUD decomposition, the `DrawerComposeController` precursor) — every reusable Control the HUD builds out of raw Godot nodes + this project's chrome vocabulary, lifted verbatim out of `Hud.gd`. The stepper family (`build_row_note_label` / `build_status_part` / **`add_stepper_controls`** and `build_party_stepper_row`) · the zone chrome (`zone_head` / `build_section_menu` / **`make_zone_column`** / **`make_zone_block`** / **`clear_children`**) · the stacked **`build_composition_bar`** + **`build_composition_key`** (one proportional-bar primitive, two questions: PEOPLE and WORKFORCE) · the readout box and dashed rule (`build_readout_box` / `build_improvement_deal` / `build_dashed_rule`, the last drawn with the THIN-LINE primitive) · the label leaves (`alloc_section_label` / `alloc_hint_label` / `build_inline_link`) · the FIELD-ROW pair **`build_field_key`** + **`build_option_picker`** (one family: a key column `COMPOSE_FIELD_KEY_WIDTH` wide, then the picker; `fill_menu_popup` serves the `⋯` menus) · **`build_marker_icon`** — the species/site MARK on a text row, bundled art where the client has it and the `FoodIcons` emoji where it does not (issue #439). It exists because **Unicode ships ONE deer**: `HERD_SPECIES` maps `deer`/`elk`/`reindeer`/`caribou`/`gazelle` all to 🦌, so work rows, the herd chooser and the roster could not tell four distinct roster species apart long after `FaunaSprites` had split the MAP marker. One builder for THREE surfaces — the work row, the inspector strip and the roster rows — so those cannot drift from each other or from the map. **Return a `Control`, not a `TextureRect`** — the `null` branch is a glyph `Label` and stays load-bearing at full art coverage (an unknown species, `HERD_DEFAULT`, and a band standing on a settlement stage defined past the bundled three, which is not a species at all). **A `TextureRect` rather than `[img]` BBCode, and the host widget is what decides that**: `CropRoleSprites` uses `[img]` because its host genuinely IS a `RichTextLabel`, while every host here is a `Label` in an `HBoxContainer` — the precedent is `StageSprites` + `BandCityPanel.set_header`, which swaps a `TextureRect` in for a glyph `Label`. Do NOT convert a row to `RichTextLabel` to get art into it. **The sprite is drawn UNTINTED and nothing may set `modulate` on what it returns**, the map markers’ own rule: a full-colour animal carries no state, so state rides GEOMETRY beside it (the work row’s severity stripe, the roster row’s ecology dot, the marks column). **THE GLYPH BRANCH IS THE OPPOSITE CASE, and the trailing `glyph_color` is how a host says so.** Splitting the mark out of its host's label is what dropped the colour it used to inherit from that label's text (`"%s %s" % [glyph, name]`), and a bare `Label` plus this client's absent `Theme` renders at Godot's STOCK near-white — so a `◈` on an `INK_DIM` roster row read brighter than its own name and stopped dimming with it. `null` (the default) means "set no override", which is what every stock-coloured host — a work row's mark, a job's — had before the parameter existed and still wants; a host whose text is STATE-TINTED passes the same colour it gives that text. **The untinted rule and this one do not conflict**: art carries no state and a glyph is text, so the branches take opposite treatment by design. Callers size it from their own vocab module (`HudWorkVocab.WORK_ROW_ICON_WIDTH`/`WORK_ROW_FONT_SIZE`). · and the MUTATORS, which fix up a Control someone else made: **`compact`** (squeezes type and stylebox chrome in place), **`trim_button_padding`** (the chrome half of `compact`) and `set_label_tooltip` (a `Label` defaults to `MOUSE_FILTER_IGNORE`, so a bare `tooltip_text` is a SILENT no-op — route every Label tooltip through here). **WHY ITS OWN FILE:** several clusters call these, and a shared stateless layer beats injecting a `Callable` per factory. **STATELESS IS THE INVARIANT** — any HUD state it needs is threaded in as a PARAMETER. Consts stay on `HudLayer` and are read back as `HudLayer.X` (the `SelectionCardController`/`FactionReadouts` pattern); it calls `HudFormat.*` freely, never the reverse. **A factory that emits a signal or reads controller state lives in that controller**, and styleboxes are `HudStyle`'s. |
| `ui/hud/HudFormat.gd` | **All-`static`, stateless** shared FORMAT / VOCABULARY layer (HUD decomposition) — the pure `String`/`int` helpers deciding how the HUD SAYS a thing, with no Control in sight: the status chain `status_label` → `status_tooltip_line` → `join_tooltip_lines` (plus `expedition_phase_label`, which `status_label` defers to for a PHASE so the phase words are typed once), the row glyph affixes (`source_icon_prefix` / `row_glyph_suffix`), **`plant_crew_label`** (the plant web's crew noun — `Harvesters` at every rung since `docs/plan_standing_upkeep.md` §4.9 item 12c, which retired the `Foragers`/`Tenders` fork because the second word was already the Agriculture pool's; it stays a FUNCTION so the word keeps one seam, and it lives here rather than in `SourceForecast` because that layer references no `Hud*Vocab` module by invariant. The rule it implements is in `labor-ui.md` → "The plant web's crew is `Harvesters`, and it HARVESTS"), the two vocabulary absorptions from the drawer extraction (`food_module_label` + its `FOOD_MODULE_LABELS` table, and the band-naming rule — `band_display_name` then, **`band_name`** now, see "One band, one name" above), the **expedition ROW vocabulary** from the `BandPanelController` shared-layer pass (`expedition_phase_key` → `expedition_phase_suffix` → `panel_expedition_summary`, the last taking `herd_label_for_id` as a **Callable PARAMETER** rather than reaching for the roster/selection/herd-list state a stateless layer must not hold), the **largest-remainder `apportion_people_to(parts, target)`** (the split sheet's own arithmetic — whole people divided by a share the player chose; its `round(sum)` twin `apportion_people` is GONE, retired with the fractional age brackets the PEOPLE bar used to round for itself) with `dependency_per_hundred` / `dependency_tooltip`, `progress_percent` (0..1 → whole percent, **clamped** — the one meaningful difference from the two open-coded `int(round(x * PROGRESS_PERCENT_SCALE))` sites left in the extend-pen pair), and **`meter_bar(score, cells)`** (the block-glyph `▰▱` bar; landed here from `HudLayer._meter_bar` since THREE clusters read it — the Sedentarization + knowledge strips via `FactionReadouts`, the herd-drawer danger bars via `DetailFormat` — and it touches no member, so it drops `FactionReadouts`' last Callable injection). **WHY SEPARATE FROM `HudWidgets`:** `FactionReadouts` needs `progress_percent` and nothing else, so the words live where a cluster can depend on them without importing a builder of Controls it never builds. The word TABLES (`STATUS_LABELS` / `STATUS_HINTS` / `EXPEDITION_PHASE_LABELS`) stay on `HudLayer`, read back as `HudLayer.X` |
| `ui/hud/MaterialCarry.gd` | The ONE client home for what a material weighs on a carrier's back (#1074): a `static var` table filled from the crafting catalogue's `carry_weight` (`Hud.update_crafting_catalogues`), with `weight_of(id)` (an id the catalogue lacks is a `push_error`, never a silent 0), `load_of({id: units})` and `lightest_positive()`. The outfit picker's carry bar, the trade sheet's mass meter and the in-flight `Carrying:` row all sum through it; the flat per-cohort `carry_material_weight` is retired |
| `ui/hud/DetailFormat.gd` | **All-`static`, stateless** shared DETAIL-RENDER layer (HUD decomposition, the `BandPanelController` precursor) — everything that turns a list of `"Key: value"` detail LINES into the BBCode the HUD's detail surfaces show. Three families: **the renderer** `detail_bbcode` (+ the private `_split_kv` and the per-row key→tint registry `_value_hex`, which every detail surface in the game consults — the land rows' Sight/Habitability/Ecology cases sit beside the band's Food/Morale/Growth ones) · **the ~20 label / `*_value_hex` leaves** those tints and the line producers share (`ecology_phase_label` / `ecology_value_hex`, `append_danger_component_lines` + its `_danger_*` privates, `graze_range_label`, the four rungs' `*_built_label` / `*_value_hex` pairs over the shared `rung_row_value` / `rung_value_hex` fork (issue #545 — `herders_label` / `herders_value_hex` went with the `Keepers:` row), `field_*`, `flora_composition_text`, `corral_*`, `sight_is_live` / `sight_value_hex`, `expedition_mission_label`, `morale_cause_label`, `food_turns_text`, `morale_is_concerning`) · and **the pure band-dict food arithmetic** (`band_net_food` / `band_food_income` / `band_has_food_flow` / `sum_realized_yield` / `food_is_concerning` / `breakdown_key` / `food_breakdown_row` / **`band_provisions`** / **`merged_arrival_schedule`**) — beside which sits the SHIPMENT arithmetic (`shipment_mass` / `shipment_cargo_material_load` / `shipment_cargo_mass`, arc #527), here for the identical reason one account further out: the Trade form's mass meter and the in-flight `Carrying:` row price the same pack, and two copies of `food + fodder_carry_weight × fodder + Σ (material × its catalogue carry_weight)` are two answers about it — which is exactly how that row came to divide the cargo's FOOD by the MASS cap. It lives here because the Food summary row, its breakdown AND the Band panel's FOOD OUTLOOK chart all read it — the last two are that chart's own two inputs (the larder it starts from, and every source's `arrival_schedule` summed slot-by-slot), pure band-dict arithmetic like the rest. **THE KEY DESIGN MOVE — the smuggled tint context is gone.** `detail_bbcode` used to read four `HudLayer` members (`_selected_band_food_turns` / `_selected_band_morale` / `_selected_band_output` / `_disclosure_state`) that were pure per-render OUT-PARAMETERS: written by the line producers, reset by four different hosts, read only here. They are now ONE explicit value parameter, the `DetailFormat.Context` RefCounted (`food_turns` / `morale` / `fertility` / `disclosures` — the `output` scalar has since gone with the row it tinted, productivity now reading on the Band panel's WORK zone head, which is `Label`s rather than BBCode and needs no context; `fertility` arrived with the Growth row), constructed LOCALLY by whichever host is about to render, filled by the producer it passes it to, and handed straight to the renderer — so a stale context is structurally impossible and the reset ORDER stopped mattering. The three scalars left `HudLayer` entirely. The other impurity, the Attack/Defense bars' roster reference, is likewise **threaded in** (`world_herds`), the treatment `SourceForecast` gave the grid-wrap pair. **STATELESS IS THE INVARIANT** — no node, no `_hud`, no snapshot cache. The two shared helpers it calls are class-name statics for exactly this reason (`HudFormat.meter_bar` for the danger bars, `HudBandLaborState.labor_assignments_of` for the Gathered/Hunted sums); everything else it needs is a param. **It also owns the PURE line producers** — the ones that held no HUD state once their single reach-out was threaded in as a parameter: **`herd_summary_lines(herd, world_herds, unstaffed_build)`** (the whole herd drawer — size/biomass/range/overgrazing/ecology/danger/husbandry/herders/corral/pen/position; its impurities are the `world_herds` roster the Attack/Defense bars normalize against and `unstaffed_build`, the rung this faction has DECLARED on the herd and put nobody on, which is what makes the Husbandry / Corral row render at a meter of zero instead of vanishing — `selection-card.md` → "A build DECLARED with nobody on it is a fourth state". The `assigned_herders` parameter it replaced went with the per-source keeper count in `docs/plan_standing_upkeep.md` §2.5) and the **expedition row tooltip** `expedition_row_tooltip(exp, phase)`. The STATEFUL half of that family is `BandDetailLines` — see its row. **CONSTS follow one rule: a const lives here iff EVERY reader moved here** — so the `DANGER_*` family, `FULLY_HERDED` + `HERDERS_SHED_HOVER_FORMAT` (the `HERDERS_STAFFED/UNDER` pair and `KEEPERS_ROW` are retired), the build-verb labels + `CORRAL_PROGRESS_COMPLETE`, the `PEN_FOOTPRINT_*` / `PEN_FEED_*` rows and `pen_feed_value` / `pen_feed_value_hex` (`PEN_STARVING_LABEL` and the `PEN_FEED_SPLIT_*` segments are retired with the two-term split; the older `PEN_FEED_ROW` COST row, its `pen_feed_*` leaves and `band_pen_feed` went with the pen's food bill — `PEN_FEED_ROW` is the `Fed:` row's key now, and a pen never bills the food larder, see `herd-readouts.md`), `HERD_SIZE_ROW` / `HERD_RANGE_ROW` / `HUSBANDRY_*_HINT` / `OVERGRAZE_EPSILON` / `OVERGRAZING_WARNING`, `EXPEDITION_ROW_FOCUS_HINT`, the **recovery-guidance pair** (now spelled structurally, `RECOVERY_GUIDANCE_PREFIX := RECOVERY_GUIDANCE_GLYPH + …`, which `recovery_guidance_text` builds every line from, so the "the text begins with the glyph" invariant the tint registry depends on cannot drift), the ▸/▾ carets and the larder-runway pair (`FOOD_RUNWAY_UNIT` / `FOOD_UNLIMITED_GLYPH`) came; every const still shared with `HudLayer` code (the `Food`/`Morale` row keys, `MORALE_BREAKDOWN_INDENT` + the sign glyphs, `MORALE_CAUSE_*`, `MORALE_TREND_EPSILON`, `STORE_ITEM_PROVISIONS`, `FOOD_FLOW_MIN`, `CORRAL_GLYPH`, the `FOOD_LABEL_*` table, `BREAKDOWN_TOGGLE_META_PREFIX`) stayed and is read back as `HudLayer.X`, the `HudWidgets`/`HudFormat` convention. It deliberately does NOT own the popover those carets open — see the next row |
| `ui/hud/DisclosureController.gd` | `RefCounted` controller (HUD decomposition) owning the **detail-row disclosure cluster** — the NODE half of the detail-render layer: the per-render caret state (`state()` → `DetailFormat.Context.disclosures`), the stashed breakdown payloads, the shared breakdown `PopupPanel`, and the `meta_clicked` dispatch. **The cut with `DetailFormat` is along NODE OWNERSHIP, not "formatter vs popover"** — the two are bidirectionally coupled (the formatter emits the `[url]` meta only this file parses; the popover renders THROUGH the formatter), so what separates them is that this half must `add_child` a Window, which a static module cannot and a `RefCounted` cannot either. Hence `setup(popover_host: Node, refresh_hosts: Callable)`: the HUD CanvasLayer is the host (the `TurnOrbController` pattern), and `refresh_hosts` collapses the old `BandPanelController.render_band` + `_render_subject_drawer` pair into **ONE injected Callable** — the single inbound re-render edge, since WHICH hosts can show a caret is `HudLayer`'s knowledge. Surface: `setup` · `wire_label(label)` (the `meta_clicked` bind — the Band panel's per-render vitals label, binding ITSELF as the popover's anchor) · `state()` · `clear_rows()` · `register(row_label, kind, band, lines)` · `food_breakdown_lines(band)` · **`kit_breakdown_lines(band)`** (every item the band carries — the three consumable kits plus the expanded roster's handling gear, wayfinding gear and clubs — each beside the role IT sets, and each row UNCONDITIONAL so an unstaffed Scout or Warrior still shows what its gear does; see `band-readouts.md` → "The band's KIT". The pairing is the readout: rendering one carry tier on the other kit's row is the defect that split exists to prevent, and quoting the vantage or the warrior's attack against the cohort's `kit_id` — which answers for the HUNT job alone — is the same defect one roster wider). Hud holds it as `_disclosures`, constructed in `_ready` after `_drawercompose`. **The breakdown opens in a POPOVER, never inline, and that is a correctness rule** — inline growth of the vitals label happened AFTER the Band panel had picked its zone height tier, and the `clip_contents` zone hosts then sliced the WORKFORCE row and ate both role cards |
| `ui/hud/hud_const.gd` · `hud_disclosure_vocab.gd` · `hud_attention_vocab.gd` · `hud_selection_vocab.gd` · `hud_expedition_vocab.gd` · `hud_work_vocab.gd` · `hud_compose_vocab.gd` · `hud_flora_vocab.gd` · `hud_event_vocab.gd` · `hud_route_vocab.gd` · `hud_deposit_vocab.gd` | **Topic VOCABULARY modules** — `class_name`d, ALL-`const` / zero-func / zero-var leaves that hold the HUD's word tables, glyphs, formats and thresholds. The old `HudLayer` const block was decomposed into these to stop it being a merge-conflict surface (every feature adding a label/glyph touched `HudLayer`). Behaviour-neutral: values unchanged, only their home + every reader's reference. **The old `read back as HudLayer.X` idiom is gone** — a moved const now reads `HudConst.PLAYER_FACTION_ID`, `HudWorkVocab.WORK_ROW_HEIGHT`, `HudComposeVocab.LOCAL_HUNT_POLICY_HINTS`, `HudExpeditionVocab.EXPEDITION_PHASE_LABELS`, `HudAttentionVocab.ATTENTION_KIND_STARVING`, `HudDisclosureVocab.BREAKDOWN_TOGGLE_META_PREFIX`, `HudFloraVocab.GATE_REASON_*` (or `DetailFormat.CORRAL_GLYPH` / `FOOD_LABEL_*` / `MORALE_*`, absorbed there). **`HudConst` reads nothing** (cycle-safe leaf) and carries the ONE non-const member of the set — `is_player_unit(unit)`, the client's single "is this row mine" predicate, a `static func` whose body is evaluated on CALL rather than at class load, so the leaf stays cycle-safe; it replaced six identical private `_is_player_unit` copies and FAILS CLOSED, a row with no `faction` key defaulting to `NO_FACTION_ID` rather than to the player; three co-location constraints keep the split acyclic — `FOOD_LABEL_*` ship with `CORRAL_GLYPH` in `DetailFormat`; `STATUS_LABELS`/`STATUS_HINTS` ship with `EXPEDITION_PHASE_*` in `HudExpeditionVocab`; `HudFloraVocab.FLORA_CROP_ROW_FONT_SIZE` is a DOWNWARD alias of `HudWorkVocab.WORK_ROW_FONT_SIZE`. Config/build/legend/travel consts and the `LEGEND_SORT_FIELD_*` aliases STAY on `HudLayer` (read only by its own `_ready`/config code). **`hud_event_vocab.gd` (`HudEventVocab`) is the newest of them** and the one whose reader is NOT the HUD: it holds the event dock's importance model (rungs, channels, glyphs, the detail floor) and is read by `ui/EventDockPanel.gd`, a CanvasLayer `Main` owns. It lives here anyway because it is a vocabulary leaf and this is where vocabulary leaves live — see `event-dock.md`.. **`hud_route_vocab.gd` (`HudRouteVocab`) carries static FUNCS beside its consts**, the `hud_work_vocab.gd` shape: the road readout's row composers live with the words they compose, and every cross-module reference in it is inside a function rather than a `const`, so the leaf stays cycle-safe. Its arc is `roads.md`. **`hud_deposit_vocab.gd` (`HudDepositVocab`) is that same shape one branch over** — static funcs beside its consts, holding the wood-and-stone producers' whole vocabulary (the crew nouns, the deposit rows' `Key: value` composers, the rung catalog's accessors, the gate records and their hovers, `floor_mark`). Its arc is `extraction-workings.md`. |
| `ui/hud/hud_battle_vocab.gd` (`HudBattleVocab`) | The battles vocabulary leaf: the wire keys for the cohort battle fields and `battles`, the militia count keys, the order / group tokens, and the formats and messages `Main.format_warrior_settings` (`warrior_settings <f> <b> [defence=] [militia=<n>] [pursue=]`) and `Main.format_battle_order` (`battle_order <f> <b> army\|militia hold\|regroup\|retreat [pursue=]`) build from. Both verbs are driven by `command_guard` through the real server parser. The Warrior has no kit: `KitRoster` carries no warrior job and `update_kit_roster` takes five job defaults |
| `ui/hud/BattleCard.gd` · `BattlePanel.gd` | Free-floating `AutoSizingPanel` cards (the battle panel; the order of battle is NOT one: it is a work screen on the panel stage, `HudStageVocab.ID_ARMY`, see "The order of battle is a stage work screen" below) sharing `BattleCard`'s chrome: title row, close `✕`, one scrolling body, on an OPAQUE ground (`PANEL_SOLID`; the translucent card fill lets the surface behind show through the text). **The battle panel is a STAGE surface** (`panel-framework.md` → the stage): `BattleController.setup` takes the `StageController`, which hands the card its region as `room_bounds` (the room between the docks, below the strip) and centres it there; it sets `centre_vertically`, and a card is never wider than the stage. The battle panel is a parkable stage QUESTION, so a battle that starts while the stage is busy waits as a turn-orb row. **`BattlePanel` IS THE ONE SURFACE OF A FIGHT** (see "One battle panel" below): the replay, the verdict, the cost, and, only while the fight is unsettled, one row per group that holds a position and started with someone (army, militia, the pack) with a standing bar, the `broken` mark, a pursuit switch on the army and the order buttons (the militia has no Retreat; the pack is never orderable; `Hold` lit when current). **A UNIT GROUP NEVER DRAWS A ROW** (any battle, a camp's or in the open; no `Row_unit_*`, `Order_unit_*`, `Pursue_unit_*`, `Front_unit_*`) and neither does a group whose `start` is 0 (#972); ONE link button `OobLink` (`Order of battle →`, `HudStyle.apply_link_button`) sits OUTSIDE the live rows, so it is in the panel from the first frame, **settled or live**, and a settled battle still builds no group rows or group orders (its own victory orders are the `VictoryBlock`, see "Unit battles and victory orders"). `BattleController._oob_unit` resolves its target (`PAYLOAD_OOB_UNIT`): the viewer's first unit group in the fight, else (his own camp, an army group that started with someone) the first Squad standing at the camp (`ArmyTree.squads_of_band`, the soldiers the battle fielded), else none: a militia-only fight and an onlooker's get no link. It emits `order_of_battle_requested(unit_id)`, which `BattleController` relays and `Hud` hands to `OrderOfBattleController.open_view`. A settled battle builds no rows at all. Node names the harnesses read: `FieldBox` (`You` / `Them` with `SideName`, `SideMix` (the attackers' mix ends "· strength N", their groups' wire `strength` summed, `HudCampStoryVocab.side_mix`), `Stand`, `Of`, `Flash`, `Bar`, `Dead`, `Wounded`, `Broke`; `Round`), `VerdictOverlay` (`VerdictWhy`, `VerdictCost`), `Log`, `Transport` (`Restart`, `PlayPause`, `Skip`, `Timeline`, `RoundMarks`, `Speed_<n>`), `CostMorale`, `Row_<kind>` (`army` / `militia` / `pack`), `Bar_<kind>`, `Mark_broken`, `Pursue_<kind>`, `Order_<kind>_<order>`, `OobLink`, `OutcomeLine` (settled) / `OngoingLine` (unsettled), `Close`. The bar's tick is drawn from each group's live `break_point` (the loss share at which it breaks, decoded from `BattleGroupState.breakPoint`; the tick sits at `1 - break_point` of the bar). **A BATTLE IN THE OPEN** (`BattleState.siteKind` `field`, decoded as `site_kind` / `field_x` / `field_y`; camp 0, Unit groups only): the panel is titled `BATTLE IN THE OPEN` (no camp name is ever composed for camp 0), my group is the one whose unit id is in my army section (named from it; ordered in the order of battle) and theirs is read-only, named for the attacker (`attacker_unit` / `attacker_name`) or `Their force` (the wire names no defender), and the settled outcome is told from MY side: `camp_taken` is "the attacking side prevailed" (the attacker is `attacker_unit`, else the lowest unit id), so it reads `You won the field` or `You lost the field`, `spared` reads `Both sides broke`, and "camp taken / held" never appears; **the word "camp" is absent from every field-battle surface**, so a `spared` verdict's WHY reads `Both sides broke.` (`WHY_SPARED_FIELD`), not the camp wording (`WHY_SPARED`). An order names the ordered unit's own band (`ArmyTree.band_of`), since the verb needs a band that exists (the order of battle's `BattleOrders` block sends it through `BattleController.order_group`, the same builders). The event dock words a field row's `field=<x>,<y>` as `In the open (x, y)` and hides `units=`. `HudSprites` gained the `broken` and `pursue` marks |
| `ui/hud/BattleController.gd` | `RefCounted` controller (`hud.battles()`) owning the battle surfaces: one `BattlePanel` per battle, each its own stage question `battle:<id>` (`HudStageVocab.battle_surface`), so battles that settle together queue one panel each and a busy stage parks a battle as a turn-orb row. `update_battles(rows)` keeps every battle by id and asks the player when a battle is new or carries NEW rounds (a `<id>:<rounds>` key), so a multi-turn fight replays each turn's rounds in the same panel; it hands the panel `replay` (this key not played yet), and the camp's morale move (`set_morale_provider`, answered by `CampStoryController.morale_move`). **A settled battle is sent for ONE frame only, except a settled camp battle, which stays on the wire while its camp is occupied (see "A camp battle kept on the wire" below); the controller keeps its last state through the end of the turn it settled in** and `set_turn` drops it when the next turn resolves unless an own occupation row names its camp (a battle still being fought stays every turn); an unsettled battle that vanishes is dropped. `_closed` records the key the player closed at, so the same state is not asked again. **The way back:** `reopen(id)` (never replays) is what the turn orb's row and a click on the battlefield mark call, and `battle_rows_changed` posts a row (`reopen: true`, kind `answered_camp:battle`) for every battle seen this turn that is neither on the stage nor waiting; `Hud` routes `TurnOrbController.answer_change_requested` for the `battle` surface to `reopen` and `show_tile_selection` / `show_unit_selection` / `show_herd_selection` call `_reopen_battle_at` (the ONE map-click path; `reapply_selection` never reaches it). Emits `battle_order_requested` and `battle_panel_closed`, relayed by `HudLayer`; `Main` connects `battle_order_requested` behind `has_signal`, and `battle_panel_closed` has no in-game listener (only `tools/band_panel_preview.gd` asserts it). `battle_panel()` / `is_battle_open()` / `close_battle_panel(id = last)` speak of the last panel presented; `panel_for(id)` names one. **A battle whose `attacker_kind` is `pack` (any wild-animal species, never keyed on a name) is held but never asked**, like an onlooker's: its mark, hex click and orb row reach it, no "N waiting" badge, no panel by itself. It reads as the animals, named from the wire's `attacker_animal`/`attacker_animals` (`HudCampStoryVocab.pack_label`, fallback `attacker_name`): "GREY WOLVES AT THE CAMP" title, "Grey wolves at Rushford" stage title, "GREY WOLVES DRIVEN OFF" headline, "Your 8 militia faced 6 grey wolves. The grey wolves fled.", "Grey wolves: 2 dead", "The grey wolves flee." in the replay. A people's attack reads as before. |
| `ui/hud/CampAftermathController.gd` · `CampAftermathPanel.gd` · `hud_aftermath_vocab.gd` | The after-the-battle stage question (see "After the battle (#1052)"): the controller reads the camp outcome events and keeps one panel per outcome, the panel (a `BattleCard`) draws the headline and the goods, the vocab leaf parses the `took=` / `burned=` tokens into the model and the dock row's summary |
| `ui/hud/ArmyStation.gd` | **Where a guard's units stand** (#983, `docs/prototypes/guard_stations/`). All-`static` queries over the `army` section's station keys (`station_band` valid when `has_station`, `walking_to` / `walk_turns_left`; a container leaves all three 0, so every answer folds its soldier-holding leaves, `ArmyTree.squads_under`) and `army.station_walks`. Band id 0 is a real band, so "walking" is read off `walk_turns_left > 0`, never a band value. `where_of` is the tribe page's guard line and the detail column's row (`at <band>`, `→ <band>`, `<n> bands`); a chart box draws NO place name, only `mark_of` (`{kind, tip}`): an amber → (`walking`, `Walking to <band> · <turns>`) ONLY on a unit that itself walks (never propagated to its parents), else the garrison palisade (`Garrisoned at <band>` / `<n> bands`; the player's word is GARRISON, the wire's is station, the AWAY bands) when a leaf under it is stationed, not walking, at a band other than its OWN `home_band` (the camp that raised it; only Squads carry one, the root and a Guard have none, so a container asks its leaves) else nothing (`PlaceMark` after the name, the tip also on the chart's tooltip); `walking_line` the detail column's amber line; `chooser_rows` / `bare_lines` the Garrison chooser's rows (member bands of the unit's guard's tribe, wards for a city guard; soldiers standing there exclude the units being moved; `already` greys a band every leaf stands at or walks to; picking the band a walker set out from cancels the walk) and its `<band> keeps only its <m> militia.` lines. The band model is `OrderOfBattleController._slices_now` (`label` via `TribeRoster.band_label`, `militia`, `tribe_id`, `is_ward`). **Station, not home, answers "who is at this band"**: `ArmyTree.stands_at(unit, band)` (`has_station`, `station_band == band`, `walk_turns_left <= 0`) backs `squads_of_band` and `home_guard` / `home_guard_units`, so the map's shield, the camp story's odds and workers (`CampStoryController._home_warriors`) and gates sally, attack mode's pre-tick and the tribe page's "guard away" test all count the units standing at the camp whatever their home band, and none while a unit walks. `ArmyTree.band_of` stays the HOME band (levy stepper, `BattleController` order naming). |
| `ui/hud/ArmyMapController.gd` | Held by `OrderOfBattleController`: the unit card on the map (the detail column, sized to the stage region), the headquarters **Move…** pick and the command range model (`command_range_changed`, relayed to `MapView.set_command_range`). Leader screens, blocks and rules in `leaders.md` |
| `ui/hud/MusterController.gd` | The muster cluster `OrderOfBattleController` holds as `_muster`: points, walks, the picker's choice, the manager's state. Emits `changed`, `command_requested` and `map_changed` |
| `ui/hud/MusterBook.gd` | All-`static` answers over `muster_points` and `muster_walks`, the `muster_*` command spelling (`command_of`) and the `muster=<x>,<y>` token |
| `ui/hud/MusterManager.gd` | The Muster points popover (a point row is ☆, name and a `⋯` menu with Rename and Delete, no ✕; a name field ends in a primary ✓ and a ✕ that cancels the edit; a new point's hex rides a dim line under it) and the send picker (`MusterManager.picker`) |
| `ui/hud/hud_muster_vocab.gd` | Vocab leaf: keys, verbs, words and sizes of muster points |
| `ui/hud/ArmyStationChooser.gd` | The **Garrison** chooser that replaces the detail column the way "Who marches?" does (`chooser` mode `station`, `{unit, band}`; Esc / `ChooserCancel` put it away): radio rows `StationBand_<id>` (a flat button laid over a `StationRowBox_<id>` panel, which takes its height from its text), `StationBare`, `StationGo` (`Pick a band` until picked, then `Station <unit> at <band>`). Confirm sends `unit_station <faction> <unit> <band>` (`HudArmyVocab.VERB_STATION`, `Main.format_unit_order`, which tests the `band_id` key's presence because band 0 is real). `Hud.update_station_walks` is reached by name from `Main` on the `station_walks` snapshot key. Harness: `ui_preview/chapters/guard_stations.gd`; the tribe page's Guard / Defence lines are asserted in `chapters/tribe_panel.gd`. |
| `ui/hud/MilitiaCard.gd` | All-`static` militia surfaces: the band panel's **Militia card** body helpers (`levied_text`, `build_toe_grid`), the `⚠ N short of weapons` equipment popover (`open_equipment`) and the **War party…** form (`open_war_party(host, band, on_pick)`, a band in no tribe: a count, a food field and a pick button; the target is a map click through `BandPanelController._arm_war_party_pick`, `begin_verb_pick` mission `raid`, resolved against `known_foreign_bands()`; sends `war_party <f> <band> <count> <target_band>|unit=<enemy_unit> [food=<n>]` via `war_party_requested`; a click on a sighted army in sight sends the `unit=` form). **The form's count is capped at `war_party_cap(band)` = `min(militia, war_party_max)`**, opens on it, and says `N can go` beside it; at 0 Start is disabled and one line says `No one can go: all workers are busy or already soldiers`. `MilitiaCard` also holds the readers and wording for the last fight's loss line, the `N set · M can answer` shortfall and its tooltip (#975; see `band-city-panel.md`). `BattleController.holds(id)` is the one "this turn" test they and the orb's battle reason share. The card itself is built by `BandPanelController._build_militia_card`; `TribePage` mounts a stepper + alert row per member band and the guard line beside the levy ceiling |

---


## Unit battles and victory orders (#850)

- `HudArmyVocab` carries `engaged` / `awaiting_victory` (`in_battle`, `awaits_victory`, `can_recall`),
  the four victory orders (raid, raze, conquer, withdraw; default line "Raids by itself if you give no
  order.") and the readout consts. **The four orders are chosen on the battle result panel**, not the unit
  card: `BattlePanel._build_victory_block` (`VictoryBlock` > `VictoryOrders` > `Victory_<order>` + `VictoryDefault`
  with `HudCampStoryVocab.decides_text`) shows under the verdict of a settled battle while the viewer's own
  `army.occupations` row (`faction` = the player, `band` = the battle's camp; `HudCampStoryVocab.own_occupation_at`)
  exists, and sends `{verb: victory, unit, order}` through `BattleController.victory_order_requested` (`HudLayer`
  stamps the faction and relays it to `unit_order_requested`, i.e. `unit_victory`). `BattleController.update_occupations`
  holds a settled battle past its turn while an own row names its camp (mark, reopen, panel) and re-renders an open
  panel when the row comes or goes. `UnitDetailView._build_victory_block` is one line, `Waiting on your choice`, and an
  `Open battle ▸` link (`battle_requested(unit_id)` relayed by the view/controller to `HudLayer`, which reopens
  `BattleController.battle_id_of_unit`). Recall shows only for marching/arrived units. The orb's row for a war party
  waiting on its order is `AttentionController._victory_order_attention` (one per own occupation, `<camp>: choose what
  to do`; an attack-mission party gets no generic awaiting row), and its Jump reopens the battle through the
  `_battle_reopen` seam. Battles of other peoples (`onlooker`) are marks, hex clicks and tile-card entries only: they
  are never `battle_rows_changed` rows. `ArmyTree.children_of` includes war parties, so a people with no guard still
  shows what it has out under the root (the tree's empty-state line is for a faction with no unit besides the root).
- **The last-battle troop bar (`TroopStatusBar` and its status line) is not forever** (the sim never clears `last_battle`).
  `HudArmyVocab.shows_troops(unit, current_turn)`: shown while the unit is in a battle, while it is away on the trip that
  fought it (any status but home AND `last_battle_turn >= left_home_turn`; `left_home_turn` is the snapshot's turn the
  current trip began, 0 if it never left, kept once home, so a later march has a newer value and does not bring the
  bar back, and it holds after a reload), and through the turn the result lands on; gone once the unit is home and that turn is past.
  `last_battle_turn` is the sim TICK the battle resolved on and the snapshot carrying the result is turn `tick + 1`
  (`advance_tick` runs before the snapshot; `CampAftermathController` reads the same events as `tick = turn - 1`), so
  it shows while `current_turn <= last_battle_turn + TROOP_RESULT_TURNS_AFTER` (1). `ArmyLayout.compute` takes the turn
  too, so a chart with no box showing a bar goes back to the plain box height. The in-battle morale readout is unchanged.
  Harness: `chapters/army_fill_bar.gd` (`_last_battle_bar`).
- `UnitBattleReadout.build(unit, current_turn)` is the morale bar and `Tired N%` shown on chart boxes and the
  selected-unit header only while `HudArmyVocab.is_fighting`: in a battle that has not just ended (`battle_just_ended`)
  and not broken; the `Near breaking` chip has the same gate. **A unit that broke is "Broken" everywhere**, never
  "Routed": the header repeats the box's own line (`DETAIL_BATTLE_LINE_NAME`, `HudCampStoryVocab.troop_status`). The levy
  refills a guard the turn it bleeds, so the soldiers row adds `N replaced from the bands` (`HudCampStoryVocab.replaced`,
  only for a unit back at its full want). While a battle goes on (`battle_goes_on`) the line gives its dead
  so far with no turn (`2 fallen`): `last_battle_turn` still names the battle before it. The troop line says when in words
  (`HudCampStoryVocab.when_phrase`: this turn / last turn / on turn N) from `HudBandLaborState.current_turn()`. A Squad's count in the detail column reads `<standing> of <want>` only while it is SHORT (want above standing), else the count alone (the chart box draws the fill bar instead); −/+ move the want, held optimistically by the controller (`_pending_wants`) until a snapshot carries it. Between a − press and the frame where the extras go back to work the want is below the standing, so a `N of M` there read `5 of 4`; the − / + sit at the row's right end behind an expanding spacer, so no width change in the count or strength moves them under the pointer. The troop bar is the last battle alone: its length is `strength_last_battle` (what the unit fielded), split into survived (`strength − fallen`, less the wounded), fallen and wounded, so neither a want change nor a refill redraws it.
- `SoldierFillBar` (all-`static`, `ui/hud/`) is the chart box's soldier count (#1052): a thin continuous bar measured
  against `max(soldiers_want, warriors)`, so it never overflows and a Ten and a Hundred read alike. Left to right it is
  the fit soldiers (`warriors - wounded`, the troop bar's `VOICE_INK`), the wounded (`WARN` amber) and an outline for the
  places still to fill; no number is drawn. Its tooltip is `<warriors> of <want> soldiers.` plus the levy sentence while
  warriors < want (`6 of 6 soldiers.` when full). Containers get it from their aggregated `warriors` / `soldiers_want`. A
  unit wanting nothing and holding nothing draws none. **An empty unit** (`is_empty_unit`: a bar to draw, nobody fit)
  wears the `WARN` border (`BOX_BORDER_EMPTY`, yielding to a pick or send tick) and a dimmed symbol
  (`EMPTY_SYMBOL_ALPHA`), and the detail column's Soldiers group puts the same bar where the readiness gauge was. The
  last-battle troop bar is unchanged and sits under the fill bar on a unit that fought.
  `ArmyTree.can_attack` needs a FIT soldier (`SoldierFillBar.fit_of > 0`), matching the server's `attack_walks`; in attack
  mode a box holding soldiers that are all wounded dims with `ArmySendPick.refusal_of` = `All wounded`
  (`SEND_ALL_WOUNDED_TIP`), so the camp threat's send-out answer never offers it. Harness: `chapters/army_fill_bar.gd`.
- `BattlePanel` knows ownership: `BattleController.update_army` hands it the player's unit ids; my camp
  makes army/militia mine, a unit group is mine iff its id is in my army. Unit groups are keyed
  `unit_<id>` in the panel and sent as `group="unit"` + `unit_id`
  (`battle_order <f> <camp> unit=<id> ...`). Enemy groups get no orders and a read-only pursue mark;
  the title is "BATTLE AT <CAMP>" only for unit-attacker battles. The wire carries no group-level owner,
  so ownership is inferred client-side. **A unit group draws no row in the panel any more**: its Hold / Regroup /
  Retreat, front pick and pursue switch live in the order of battle (next bullet), and the panel carries one
  `OobLink`. Army, militia and pack rows are as before.
- **The order of battle's `BattleOrders` block.** When the selected unit is `HudArmyVocab.in_battle` and
  `BattleController.battle_group_of_unit(id)` (`{id, group}`, live battles only; reached through
  `OrderOfBattleController.set_battle_group_provider`) finds its `unit_<id>` group, `UnitDetailView` puts an
  "In this battle" block first on the Orders tab: ONLY a Hold / Regroup / Retreat switch (`Order_<order>`), in the OOB's
  own `_switch_block` style, disabled once the group is broken or has nobody standing. **There is one set of Front line
  and If they break switches, the unit's standing ones.** While the unit has a live group their lit half reads the
  GROUP's front / pursue, and a press sends BOTH `unit_orders` (as always) and the battle order
  (`battle_order_requested(battle_id, group_key, {pursue|front})`): the battle group copies the unit's orders only when
  it joins, so the standing order and the live group are both kept in step. A broken or downed group gets the standing
  order only (the switch stays enabled); a unit in no fight sends `unit_orders` alone. Presses leave through
  `ArmyDetailColumn` / `OrderOfBattleView` / the controller, and `Hud` routes them to `BattleController.order_group`,
  which calls the panel's own `_on_order_requested` / `_on_pursue_requested` / `_on_front_requested`, so the
  `battle_order` payload is the one the panel's buttons sent. The standing switches' `unit_orders` payloads are as before.
  `Hud.update_battles` re-renders the open view so the lit states follow the snapshot. Harness:
  `chapters/war_orders.gd`.

## A camp battle kept on the wire (#850)

The sim publishes a settled `camp_taken` battle byte-identical (same id, rounds, outcome) on every frame while the
viewer's `army.occupations` row for that camp stands (up to `victory_order_wait_turns`), and drops it the frame after
the occupation resolves. The battle panel's victory block is the only place the occupier gives the order, so it must
stay reachable after a client restart or a save load.

- **Asked once.** The `<id>:<rounds>` key does not change, so `BattleController._take` only refreshes the held battle
  (and re-renders an open panel); it never re-asks, replays or reopens a panel the player closed. `_asked`
  (`{key, turn}` per id) outlives `_forget` for the one drop that can precede a re-send, the turn change in
  `set_turn`, so a battle dropped there and re-sent unchanged is held again as already asked and keeps its first
  `_seen_turn`. Every other forget (`update_battles`, `update_occupations`, a world reset) clears it, so a new battle
  with a reused id is asked.
- **A fresh client** (no history) takes the battle as new on its first frame: held, asked once (the panel opens with
  the victory block), its mark and tile-card row present. Later frames add nothing; the orb's way back is the
  occupation's `<camp>: choose what to do` row, whose Jump calls `reopen` (`camp_battle_place` locates the battle).
- **No duplicate orb rows.** The `reopen` battle row is posted only for a battle seen THIS turn (`_seen_turn`), so a kept
  battle has one on its first turn and none on later turns; the occupation row is the one row after that.
- **Leaving.** When the occupation row and the battle leave the wire, `update_occupations` forgets the held battle and
  its panel, mark and rows go.
- Harness: `chapters/victory_choice.gd` (`_kept_on_the_wire`: three consecutive frames, a fresh controller, and both
  leaving).

## Sighted armies and `unit_attack` (#850, "Sighting is a decision")

- **Wire.** `ArmySection.sighted` decodes to the snapshot key `sighted_armies`
  (`[{unit, faction, unit_name, people_name, x, y, size_low, size_high, certainty, first_seen_turn, ...}]`, no `size`: the
  true count is never on the wire, see `selection-card.md` -> "A sighting is a scouting report"; a whole-section replace on both the
  snapshot and delta paths; absent on a delta means unchanged) and `UnitState.targetUnit` to `target_unit`
  (the chased army, 0 for a band). `Main` hands the section to `Hud.update_sighted_armies` and the event dock.
- **One verb.** `Main.format_unit_order` spells `HudArmyVocab.VERB_ATTACK` as `unit_attack <f> <unit>
  <enemy_unit>`; it declines without an enemy. The sim judges every refusal against the sighted set it holds now.
- **Three entry points, one verb.** The event dock's `Attack`, the panel's and the big view's open the
  order of battle in ATTACK MODE (`OrderOfBattleController.open_attack(enemy, near_unit, near_band)`), aimed at that
  army; the full view's `March on…` send mode (below) takes a click on a sighted army (`unit_attack` per ticked leaf), a
  band or a site (`unit_march`).
- **Send modes (attack, help, march, recall) are multi-select, and the pick set is theirs alone.** `_attack` (`{enemy}`), `_help`,
  `_march` (`{source, target_band, label}`; an empty `source` is March on…, a named one is Send soldiers… at a site: mode
  `MODE_SITE`) and `_recall` are exclusive and each is `{}` (recall: false) when off; `_send_picks` (`{leaf id: true}`) exists only while one is on and is emptied
  by `leave_send` (✕, Esc, view close, a mode switch, the army leaving sight). **The set holds LEAVES** (soldier-holding
  level-0 units); a parent's tick is derived from them, and `_selected` only focuses the detail column, never decides what
  is sent. `ArmySendPick` (all-`static`) answers which leaves a box can pick (`pickable_leaves`: attack = `ArmyTree.can_attack`;
  help = `ArmyStation.can_reach` and not already at the camp; march and site = `ArmySendPick.can_march` (at home, a fit soldier); recall = `HudArmyVocab.is_away`), the tri-state (`state_of`), the toggle, the tally, the box
  badge and the bar's figures (`bar_of`). The chart reads the mode off the model (`attack`, `help`, `send_picks`,
  `attack_walks`) and the tick square is `ArmyBox.SendTick`, built only in a mode: an empty square, a filled check, or a
  dash for a half-ticked parent; a box with nothing that can go is dimmed, carries no square and says why in its tooltip.
  A click anywhere on a box that can go emits `send_toggled` (one render: tick and focus), any other box only focuses.
  The send bar (`OrderOfBattleView._render_send_bar`, pinned under the top bar, absent outside a mode) holds the mode and
  target (`Attack · <army>` with its dim count, or `Call for help · <camp>`), the tally (`N soldiers`, and `vs <their
  count>` in attack; `Pick units on the chart` while empty), the arrival line, the one filled action button and ✕.
- **Arrival times.** Attack reads the snapshot's `attack_walks` (`[{unit, enemy_unit, turns}]`, an estimate), held by the
  controller like `station_walks` (`Main` -> `Hud.update_attack_walks` -> `update_attack_walks`) and never computed on the
  client: a box's neutral badge is its slowest eligible leaf's turns; the bar says `Arrive in N turns`, or amber
  `Arrive over A–B turns` when the picks differ, its tooltip naming the unit that arrives first. Help keeps its before/after
  colours through `ArmyStation.help_arrivals` / `range_text`. Attack sends one `unit_attack` per ticked leaf and leaves the
  mode; help sends one `unit_station` per ticked leaf and CLOSES the view, as its ✕ and Esc do without sending: the view
  was opened only to pick who goes, and the card and the orb's answered row keep the link for sending more.
- **No way through.** The server sends no walk row (`attack_walks`, `station_walks`, `muster_walks`) for a unit with
  no way to the place. Such a choice is off and wears `HudArmyVocab.NO_WAY_TEXT`: the box cannot be ticked, the
  Station... row is greyed, and a muster point a picked unit cannot reach stops the send. An attack row is read as
  missing only while the target is in sight, and a muster row only for a unit `ArmyTree.can_attack` passes, since the
  server times no others.
- **A walk to a threatened camp reads as answering its call.** The detail column's amber line is `Answering <camp>'s
  call · N turns` when `ArmyStation.threatened_camps` (a sighted army closing on the camp or at its gates) holds the
  walk's destination, else `Walking to <camp> · N turns`. It is derived, never remembered, so it survives a reload.
  **Turn back** beside it sends each walker a `unit_station` at the band it set out from, which the sim takes as
  cancelling the walk.
- **A unit's order is said once, at the head of the Orders tab** (`UnitDetailView._build_away_block`). `StatusLine` is
  `HudArmyVocab.status_line`: `Marching on <the army / the site / the camp> →` from the turn the order is given
  (`going_line`, assembling and mustering included), whether it came from March on… or Attack, so the words never say
  attack or chase. It is a link while the player knows the place (`OrderOfBattleController._target_tile_of`: the army's
  last sighting, the source, the camp), which closes the view and shows the hex; else a label. `OrderFacts` under it is
  what it waits on (`order_wait`: `Sets out next turn`, `Mustering · 2 of 3 in`) and its food, in `WARN` once it is out
  of supply. Whose fighting orders it follows stands under it, over the Stance (`OrdersSourceRow`: the leader's face and
  name, with `FollowParent`). The Unit tab's Location group says where the unit is (`leaders.md`). After a send, a sent unit is the one selected, on
  its Orders tab (`_select_sent`).
- Harness: `ui_preview/chapters/sighting.gd`; the command strings are asserted by equality.

## Muster points (#987)

- A muster point is a named hex kept on the people's list; the server owns it (`battles.md` -> "Muster points"). The
  client holds the snapshot's `muster_points` and `muster_walks` in `MusterController`, reached through
  `Main` -> `Hud.update_muster_points` / `update_muster_walks` -> `OrderOfBattleController`.
- **The picker is attack, march and site mode's, never help or recall's.** It starts on the default point
  (`preselect_default`, called as a mode opens) and choosing a point changes no tick. With a point chosen the send bar
  reads `All at <point> in N turns` (N = the slowest ticked unit's `muster_walks` row, `ArmySendPick._muster_arrival`),
  which replaces the stagger warning.
- **The order carries the hex.** `payload_for` adds `muster=<hex>`; `Main.format_unit_order` spells it for
  `unit_attack` and `unit_march`, and delegates the four `muster_*` verbs to `MusterBook.command_of`.
- **The manager list** is a popover under the top bar's button. `+ New on the map` arms the ONE verb pick under the
  `muster` mission (`HudMusterVocab.PICK_MISSION`), the click keeps the hex and opens a name field prefilled
  `Muster N`, and Enter sends `muster_add`. A point started from the send picker closes the list on save and the picker lands on it once the snapshot carries it. The view steps aside while that pick is armed.
- **On the map** a point is a hex outline (`MusterRenderer`), shown while the order of battle is open or any own unit
  has `has_muster`; the top-bar button is the icon-only `muster` mark. A box's arrival badge shows its turns to the chosen point
  (attack, march and site modes; `ArmySendPick.muster_badge` / `march_badge`). Its name rides the hover card as a `Muster · <name>` tag. A unit's `mustering` status reads
  `Mustering · <in> of <of> in` on its chart box and in the detail column.
- Harness: `ui_preview/chapters/attack_mode.gd` (picker, arrival line, order lines, no bleed, manager) and
  `map_preview` `_muster_marks_state`.

## Units on a hex: where the pieces live (#850)

`ArmyTree` owns the pure helpers (`units_on_tile`, `focus_target`, `turns_ago`, `compass_word`);
`hud_army_vocab.gd` the card's strings; `OrderOfBattleController` answers `units_at` and `show_unit`;
`SelectionCardController` renders the rows and emits `army_unit_requested`; `SubjectDrawerController` emits
`army_attack_requested`; `Hud` only wires the two signals and the units provider.

## Camp under attack (#850)

The camp-under-attack story is one controller and two card scripts plus the one battle panel; the strings and pure rules are a vocab leaf.

| Script | Purpose |
|--------|---------|
| `ui/hud/hud_camp_story_vocab.gd` (`HudCampStoryVocab`) | Vocab leaf plus pure `static func`s: the real wire keys (`soldiers_want`, `fallen_last_battle`, `toward_band`, `hexes_away`, `occupations`, `round_log`), every string and size, and the rules (`odds` (Strength: `camp_strength` / `guard_strength` against the enemy force's range), `hold_sub`, `sally_title`, `choices_offered`, `force_phrase`, `closing_armies`, `gates_armies`, `camp_near`, `verdict`, `losses`, `loss_words`, `cost_line`, `replay_frames`, `frame_log`, `troop_*`). **Every camp-battle line shows only what the band has** (#972): Hold, the odds line and the verdict's `WHY_FACED_FORMAT` drop soldiers a band cannot have and give the militia as a number (`Up to 6 militia stand.`, `Your 10 militia faced 10.`), and no line says `Squad`, since the force may be any level. `closing_armies(sighted, ignored, fought)` is a pure static: an army whose `toward_band` is a camp it is recorded as having fought at is dropped A scout party that follows an army reads **Recon** on screen; plain tile scouting stays Scout |
| `ui/hud/CampStoryController.gd` | `RefCounted` held by `Hud.gd` as `_camp_story` (`hud.camp_story()`), set up with the stage. Ingests sighted armies, units, battles, occupations; owns the session choices and the ANSWERS. It no longer plays or shows a battle: it keeps the battlefield marks (`battle_at(tile)` names the battle whose mark is on a hex) and the camp's morale across the turn (`morale_move`). The warning and At the gates cards are stage questions (`ID_CAMP_WARNING`, `ID_CAMP_GATES`): they wait behind a busy stage as orb rows. An answered card leaves the stage for an answered orb row (`answers_changed`), `change_answer` reopens it with the answer outlined, and a changed answer first CANCELS the previous one's order: Send the Squad out is undone by `unit_recall` on the Squads sent, Send recon by `recall_expedition` on the party following that army (`recall_expedition_requested`), They mean no harm by un-ignoring, Hold sends nothing, and Move the band by `cancel_move_requested` (the armed pick) plus `cancel_travel_requested` (relayed onto `cancel_order_requested` with the `travel` scope, `cancel_order <faction> <band> travel`). Answers are keyed PER SUBJECT (the warning's army unit id, the gates' band id), so answering one army never erases another's, each has its own answered orb row, and `change_answer(surface, subject)` reopens the card for THAT army or camp (`_reopened` maps the surface to the subject; the card otherwise shows the nearest army with no answer). Cancelling a Move answer emits `cancel_travel_requested` only when the band holds a pending move (the pick completed), and `Hud` drops that optimistic move with it; an uncompleted pick only comes down. **The gates' answers, `_reopened`, `_sallied` and the gates picks (`_choices`) are cleared on a turn change** (the battle settles them); **a WARNING's answer stands for its army until the situation changes** (`_prune_answers` -> `_warning_answer_spent`, which also lifts the army's `_ignored` / `_scouted` entry so it is asked again): the army leaves the sighted list, reaches the gates, stops closing (`HudCampStoryVocab.is_closing`, the `closing_armies` rule without the waved-off filter), or, for Send recon, no player expedition follows it any more (`expedition_follow_unit`; judged only from `note_bands`, once the turn is past the answer's own, since the party first shows in the next roster). Everything is cleared on a world reset. **The gates card is pick, then Confirm** (#973): a click on an answer box only SELECTS it (`choice_selected` -> `_on_choice_selected` holds the pick per camp and re-renders, so the odds bar follows; nothing is preselected on a fresh card, and `Change ▸` preselects the answer on record), and `Confirm` (`choice_confirmed` -> `_on_choice`, which sends and undoes exactly as before; confirming the answer on record just settles it) leaves for the answered orb row. **Call for help** (#982) is a LINK on both threat cards, not an answer except with Hold selected (see "Hold and Call for help"; `CampThreatCard.help_requested` -> `_on_help_requested`, shown when the player has a unit, `M_HELP_OFFERED`): it answers nothing, leaves the card and Confirm as they were, and emits `help_requested({band_id, camp, army, turns})` for the card showing (the gates card's camp at 0 turns, the warning's army's `turns_to_reach`), which `Hud` hands to `OrderOfBattleController.open_help`. Units are picked in the order of battle, never on the card; the card lists none. Hold's line counts the soldiers standing at the camp by station (`ArmyTree.camp_soldiers` over `squads_of_band`, which is `stands_at`), the same soldiers the battle fields. Harness frames `camp_warning_help_link`, `camp_gates_help_link`, `camp_gates_help_oob`. The send-out answer is offered only when `_home_squads` (`squads_of_band` + `can_attack` + not away) is non-empty and is titled with the unit's own name (`sally_title`); the `Your force →` link emits `own_force_requested(unit_id)` (the camp's first unit), which `Hud` relays onto `OrderOfBattleController.open_view`. The card's ✕ (`not_now_requested` -> `_on_not_now`) calls the stage's `not_now` for the surface showing, the same path as the strip's `‹ Not now`. **An unanswered gates question holds End Turn** like the Telling fork's: `unanswered_gates_changed` (one row per camp with an army at its gates and no answer) -> `TurnOrbController.set_gates_attention`, a `blocking` critical `waiting:camp_gates` row per camp each row carries its camp as its panel subject, and `Open ▸` reaches `TurnOrbController.gates_focus_requested(band_id)` -> `CampStoryController.focus_gates(band_id)`, which sets `_reopened[ID_CAMP_GATES]` to that camp and brings the one gates surface forward (the stage keeps ONE gates id; the subject rides in the controller, as for Change). A card REOPENED over an answer on record that is sent back unanswered (✕ or the strip's Not now) is withdrawn by the stage's `parker` (`_on_parked`), so the answered row is its only row; parking does not answer it, and the generic waiting row skips the gates id so there is one row. The warning does not block. `open_gates_at(x, y)` (called from `Hud.show_tile_selection` / `show_unit_selection` / `show_army_selection`) brings that camp's gates card forward (`change_answer` for an answered one) when the clicked tile is the camp under threat or the army at its gates. `_fought` records, from `update_battles`, each enemy army unit (`attacker_unit`) that fought a camp battle and the camp band (`battle.camp`), and is cleared on a world reset only. Its other signals: `warrior_settings_requested`, `unit_order_requested`, `send_expedition_requested` with `follow_unit`, move targeting, `end_turn_caption_changed` (`Hud` turns it into `TurnOrbController.set_battle_caption`) |
| `ui/hud/CampThreatCard.gd` | The warning (`MODE_WARNING`) and the gates (`MODE_GATES`) card: what we saw / don't know, the odds bar (it compares Strength: ours is the band's `camp_strength` (Hold) or `guard_strength` (a sally, the home Squads without the militia; Move the band away reads "no fight"), theirs the enemy force's summed range solid to low and striped to high, or a `?` with the not-enough-to-judge tooltip when a unit of it is unread; `HudCampStoryVocab.odds`), the three buttons or four answer cards (node names `Title`, `Headline`, `OddsBar`, `ReadyMilitia`, `Scouts`, `MeanNoHarm`, `Choice_<id>`, `SeeArmyLink` — *See their army ›*, shown when the model's `M_ARMY_UNIT` is set, `CallForHelp` — *Call for help →* (*Call for help ✓* when `M_HELP_ANSWERED`), a link when `M_HELP_OFFERED`, `OwnForce`, `NotNow`, `Confirm`; the gates grid is pick, then Confirm) |
| `ui/hud/ReadinessBlock.gd` | The order of battle's Readiness block: the 10-step gauge, the Fresh / Worn / Battered word, reason chips and amber warning chips; all-`static`. `ArmyTree` owns the pure helpers for a force on one hex (`force_members`, `force_strength`, `force_leader`, `force_target`, `force_rows`, `force_title`) |
| `ui/hud/OccupiedBanner.gd` | All-`static` `build_banner(occupation, turn)`: the red OCCUPIED banner the band panel mounts first in its flank |
| `ui/hud/TroopStatusBar.gd` | The order-of-battle unit bar, the unit's LAST BATTLE: its length is `strength_last_battle` (what the unit fielded going into it), split into survived (`strength − fallen`, less the wounded), amber wounded (`UnitState.wounded`, warriors still on the row who do not fight) and fallen; the break-point tick, the broken cross, the status line. A refill or a want change does not redraw it |
| `ui/CampStoryRenderer.gd` | The map marks (see `map-markers.md`) |

The occupied banner needs `Hud.update_occupations` (`army.occupations`, a whole-section replace, dispatched by `Main`). `follow_unit` rides `send_expedition` as `follow <enemy_unit>` after the kit token (`Main.format_send_expedition`); the sim refuses it unless that army is in sight.

### After the battle (#1052)

**A camp battle's `camp_taken` is not the camp's end.** The victor's order (raid, raze, conquer, withdraw; an
unanswered occupation raids by default) decides it a turn or two later, so the battle panel's verdict says what
the battle decided and no more (`HudCampStoryVocab.verdict` / `onlooker_verdict`): my camp `<CAMP>'S DEFENCE
BROKE` with `They hold the camp and will raid, burn or take it.`; a camp my unit attacked `YOU TOOK <CAMP>` with
`Choose what to do with it.` (or, when 0 faced the attacker, `Nobody stood to fight.`); an onlooker `<CAMP>'S DEFENCE BROKE`. A pack's `camp_taken` and a field battle keep
their own wording. The map's mark state `fallen` is internal; no player-facing text says it.

**The outcome opens its own stage question.** `CampAftermathController` (`hud.aftermath()`, `RefCounted`,
`HudLayer` holds it as `_aftermath`) reads `ingest_command_events`, keeps the viewer's own row of each
`camp_raided` / `camp_razed` / `camp_conquered` / `camp_withdrawn` pair (the row whose `faction` is the player's, filed
by the turn that just resolved: tick = turn - 1), de-duplicates on kind, camp and tick, and asks it as `aftermath:<id>`
(`HudStageVocab.aftermath_surface`): it takes the stage when free and waits as a turn-orb row when busy. Closing leaves a
reopen row (`answered_camp_kind(ID_AFTERMATH)`, merged with the battle rows in `Hud` before `set_battle_rows`); `set_turn`
drops every outcome and its row the next turn. Onlookers are never sent the rows, so they get nothing.
`CampAftermathPanel` (a `BattleCard`) draws `HudAftermathVocab.model`: a headline with the people as its subject
(the dock's label), a line under it where no list can speak (conquest: `The band and all it holds answer to
them/you now.`, a moves-nothing conquest being the whole band changing hands; a withdrawal, or a raid or raze that found
nothing: `They left with nothing.` / `Your soldiers left with nothing.`), a pinned totals line per group (`Carried off ·
550 goods, 48 kinds`, `Burned · 120 goods, 9 kinds`; captives count as goods; `1 good` / `1 kind`), then ONE goods area
holding each group's `GridContainer` of `GRID_COLUMNS` (3) cells (icon, ellipsis-clipped name, right-aligned count; the
sentence on hover, `Spear: 4 carried off.`). The goods group is `Carried off` on both sides (the word "taken" appears
nowhere); a raze adds `Burned`. Order: captives, food, then every other good by count descending, ties by name. **The
goods area's height is capped at `GOODS_MAX_LINES` (8) cell-lines and scrolls inside itself, so the card's height is
bounded by the cap, never by the haul**; the width is the card's. Names come from the kit roster
(`_loadout.item_display_names()` via `set_item_names`), else the id's underscores read as words
(`HudLoadoutVocab.material_label`); icons are `HudSprites` marks (`workers` for captives, `food`, the id's own mark when
art exists, else `kit_fallback`). Harness: `chapters/camp_aftermath.gd`.

**An army that got away is an outcome of the same panel.** `army_got_away` (one row per unit of the viewer's that was
after it, from `war.rs`) opens it with no goods: titled with the army's name, `They fell back. No fight.` (`They are
gone. No fight.` when something else ended the army) over what the units do next (`<unit> is heading home.`, `Your N
units are heading home.`, `<unit> goes on to <camp>.`). `HudAftermathVocab.escape_model` builds it; the controller keys
it on the enemy unit and the turn, so a second unit after the same army joins the open panel. A row with `fought=1`
opens nothing, since that battle had its own panel, and stays a dock row. Names cross in `enemy_name=` / `unit_name=`
with their spaces as underscores.

### One battle panel (#974)

One fight puts up ONE surface, `BattlePanel`, and every figure in it is one count.

- **One count.** `HudCampStoryVocab.losses(battle, camp_mine, my_units)` is the only place a battle's losses are read: `{yours_dead, yours_wounded, theirs_dead, theirs_wounded}`, each group ledger (`killed`, `wounded`) rounded ONCE to a whole number, plus the battle's `hidden_killed` / `hidden_wounded` (the camp's non-combatants, cumulative, 0 in the open) on the CAMP's side. The replay's per-round losses (`replay_frames`) are DELTAS of the same cumulative ledgers (the round log's group `killed` / `wounded` plus that round's `hidden_*`), never of what is standing, over the sim's WHOLE-battle `round_log` (baseline always `zero_losses()`); so the rounds sum to the cost. Dead and wounded are never summed (`loss_words`). The feed (`EventDockPanel.battle_detail_phrase`, `killed= wounded= theirs_killed= theirs_wounded=`, whole people from the receiving people's side) words THIS TURN's losses: the round tokens are the turn's totals, while `losses()` is the battle's total, so the two agree for a fight that settles in one turn and the feed row is the turn's share of one carried over several.
- **The panel is its full size from the first frame** (`BattlePanel`): nothing is added later and nothing re-centres (the harness asserts the node count and the size never change across a replay). Top to bottom: the title row (surprise tags ride it), the fixed-height field box (`FieldBox`: each side's name and mix `40 army · 70 militia` with zero parts dropped, a big STANDING number, `of N standing`, a flashing `−12` for the round's losses (hidden at 0), a split bar (standing in the side's colour, wounded `WARN`, dead dark red) and `N dead · M wounded` / `line broke`, the sides mirrored; ROUND and `of N` between), the round log line (fixed height), the transport (icon-only restart, play/pause and skip, an `HSlider` timeline marked `R1 R2 ...` with the current round lit, speeds `1x 2x 4x Max`), a reserved morale slot (shown only once played and only when morale moved), and last, only while the fight is unsettled, the live rows. **The verdict is an overlay ON the field box** (`VerdictOverlay`: the word, `4 militia faced 10.`, `Yours: X dead, Y wounded · Theirs: ...`), faded in when the clock reaches the end and shown at once by skip. There are no per-person figures and no `holding N%`.
- **A narrow room re-forms the field box (#1185).** Below `HudCampStoryVocab.FIELD_NARROW_BELOW_ROOM` (720) the
  normal box cannot hold two sides abreast at hundreds a side. `BattlePanel.is_narrow()` is chosen by the room's
  width, never by content; `refit()` rebuilds the body when the room crosses it and carries the clock, play state and
  verdict across. In that form the mix sits under the name, `Of` reads `of N`, the title trims, the verdict wraps with
  its two costs stacked, and the `Words` row wraps with "line broke" last on both sides. **Its height is constant
  too**: two lines of words are reserved from the first frame (`FIELD_NARROW_WORDS_HEIGHT`), so a line that breaks in
  the last round moves nothing. Harness: `chapters/stage_fit.gd` (`_narrow_battles`, the `huge_battle` fixture).
- **The replay is a pure function of TIME** (`HudCampStoryVocab.replay_at(frames, before, t)`; `replay_frames` stays the source of the per-round deltas and now carries `you_before` / `them_before`). A round lasts `REPLAY_ROUND_SECONDS` (2.4 s at 1x); its losses count up in whole people from `REPLAY_LAND_START` to `REPLAY_LAND_END` of it, so at every round boundary and at the end the numbers equal the round log's cumulative ledgers and `losses()`. Max has no limit and advances ONE ROUND PER FRAME (N rounds is N frames). The chosen speed is `ClientSettings.battle_replay_speed` (`[battle] replay_speed`). Dragging the timeline sets the time and pauses; skip and a click on the field go to the end. `reopen(id)` shows the end state and never replays; a re-render of the same `<id>:<rounds>` key resumes (`_anim_key`). The bar's whole is `max(start, standing + dead + wounded)`, because the camp's non-combatant dead are not in the group starts. No raw engine figure is drawn and every count is whole.
- **The timeline is the WHOLE fight (#1047).** The sim's `round_log` holds EVERY round since the battle began, oldest
  first, each row carrying `turn` (the tick it was fought, the clock `started_turn` is on) beside the cumulative
  `round`; the client keeps no history record (a client record is lost on a reload or reconnect). Groups are only ever
  appended, so an early row can carry fewer groups than a later one. `replay_frames` stamps each frame `turn` (battle
  relative: `turn - started_turn + 1`, floored at 1), `turn_round` and `turn_rounds`; within a turn `you_before` is the
  previous frame's end, but at the first frame of a turn after the first it is `mini(start, now + lost)`, since a
  reinforcement can join between turns. **Each frame's `you_start` / `them_start` sums only the groups its row carries**
  (the first `row_groups.size()` of the battle's, split by side), so dragging back to turn 1 never counts a later
  joiner in "of N" or in the bar's whole. **A new turn plays only its own rounds:** `_settle_replay_state` starts the
  clock at `latest_turn_start()` (the first frame of the latest turn), and restart (or play on a finished replay)
  returns there; the slider still spans `0.._total`, so dragging back reaches earlier turns, and a reopen (no replay)
  sits at `_total` over the whole timeline. The field box's middle column shows `turn_round` over `of turn_rounds`
  and reads `TURN n · ROUND` once the fight has more than one turn (`ROUND` for one). `RoundMarks` takes
  `{turn, turn_round}` per frame, labels each tick `R<turn_round>`, labels a turn's first mark `T<n> · R1` and draws
  a 2px `INK_DIM` divider at every turn boundary after the first. Every tick and divider is drawn; labels are placed
  GREEDILY by priority (`RoundMarks.place_labels`, a pure static function): the lit mark (always labelled, nudged in
  from the right edge), then each turn's first mark left to right, then the stride-thinned round labels. A label is
  skipped when its measured width plus `TRANSPORT_MARK_LABEL_GAP` would overlap one already placed or run past the
  edge, so a 20-turn fight of one round a turn thins its turn labels instead of piling them. **The marks and the labels
  are two bands**: every tick and divider is drawn in the top `TRANSPORT_MARK_TICK_HEIGHT` of the control and the labels
  sit on its baseline below, so no line crosses a label's text (a label-against-label test alone passed while the ticks
  cut `T1 · R1` in two). Restart's tooltip reads
  "Replay this turn" (it returns to `latest_turn_start()`).
- **The stage and the way back.** A panel is a parkable question per battle; closing it leaves an orb row for the rest of the turn (`Open ▸`, `TurnOrb`'s answered row with `reopen`), and a click on the battlefield mark reopens it, verdict showing, never replaying. **ONE LIST: the held battles.** `BattleController.battle_marks()` (`[{id, tile, state}]`, `state` from `mark_state`: an onlooker's -> `watching`, ongoing -> `fighting`, a settled one the player held (or was spared) -> `held`, else `fallen`; a field battle's tile is `field_x/y`, an onlooker camp battle's is the wired `camp_x/y` (`has_camp_faction`), the viewer's own camp's is its band's) is read by the map's mark (`CampStoryController.set_battlefield_provider`; it keeps no record), the ring (`MapView._battles_on_tile`, `OCCUPANT_KIND_BATTLE`, between armies and herds; `battle_selected` -> `Hud.show_battle_selection` -> `reopen`) and the panel's "Battle this turn" names (`HudSelectionState.SUBJECT_BATTLE`; the left card draws nothing of its own). A settled battle is held through the turn it settled in. **ONLOOKER** (`BattleController._view`: no own camp, unit group or attacker): held, marked, in the orb, but never asked of the stage; its panel builds no controls (`BattlePanel._controls`), is titled by both peoples (`FactionMark.faction_name(camp_faction)`, the attacker's people; the wire `camp_name` stands in for an unknown band) and its cost lines read "<People>: N dead, M wounded". The "you" slot of the one count is the camp's side. The decoder carries `camp_faction`, `has_camp_faction`, `camp_name`, `camp_x`, `camp_y` on every battle: set for EVERY camp battle, the viewer's own included (false / `""` / 0,0 only off a field battle), so an unmet people's camp still has a tile. It is not an onlooker test; `_view` decides that. Harness: `chapters/battle_marks.gd` and the `tile_panel` ring walk (the guard maps the `battle` row kind to its occupant kind). Harness: `chapters/camp_story.gd` (`_replays`: the sums, the fixed size, the round boundaries, the transport and the kept speed, the 110-against-150 `large_battle`, the controls, the way back) with `camp_story_fixtures.gd` (`battle`, `at_round`, `later_turn`; the one-round fight is the Rushford case, yours 7 dead and 1 wounded, theirs 4 and 1).

### The warning says when recon was scattered (#1049)

A warning answered with recon asks again once the party is gone; when an army caught it, the card opens with *Your recon
party was scattered.* (`M_NEWS`, node `News`). `CampStoryController.ingest_events` reads the `battle_ended` row's `recon=1
scattered=1 followed=<army>` tokens and keys the news on the FOLLOWED army, since another one (`unit=`) may have caught
the party. The row arrives after the roster that spent the answer, so it re-renders the card; the next answer about that
army spends it. It is also dropped once that army is not closing, after `RECON_NEWS_GRACE_TURNS`: an army that stops to
scatter the party does not close that turn.

### Hold and Call for help (#1049)

- **At the gates with Hold selected, *Call for help →* is a full button beside Confirm and confirms Hold too**
  (`CampThreatCard._build_help_link`, `CampStoryController._on_help_requested`). In every other state it is the link
  that answers nothing. The help request is emitted BEFORE Hold is recorded: the order of battle is then already on
  the stage when the card leaves, so the next waiting question does not take an empty one.
- **The answered row in the turn orb keeps the link** for `HELP_ANSWERS`, ticked while a unit walks to that camp. The
  rows are re-emitted on every `refresh()` so the tick follows the units; `TurnOrbController.set_camp_answered` drops
  an unchanged list. `call_for_help(surface_id, subject)` resolves THAT row's army and camp, never the card's.
- Harness: `chapters/camp_story.gd` (`_hold_and_help`, `_help_from_warning_row`), frames `camp_gates_hold_help`,
  `camp_orb_hold_help`.

## The `assembling` status (#969)

`HudArmyVocab.STATUS_ASSEMBLING` is a unit's (and a sighted army's) first turn in its own camp. An own unit reads
its order (`Marching on <target>`; `Assembling in camp` when the wire names no target) with `Sets out next turn` under
it, and `Assembling` as its chart tag (`status_tag`); it stays "away" (so it is drawn) but has no
target, so no heading arrow, and `ArmyTree.can_attack` still offers it (the server retargets an assembling unit in
place). A sighted army that is assembling reads `<People> are raising an army at <camp>` (`raising_line`): the camp is
`camp_name` on the army, which `Hud.sighted_with_camps` fills from the band the player knows at its tile (else the
hex is named); `Main` hands the dock the same annotated list, and `UnitSymbolRenderer` draws no heading for it.
Harness: `chapters/war_party_pick.gd`.

## Leaders in the order of battle (#956)

The detail column is the unit's header (symbol, name, `<size> · <units above>`, `⋯`, the battle
line), then the Unit / Orders / Equipment tabs, both above the scroll. Unit holds the Leadership,
Soldiers and Location groups (`ArmyLeaderCards`; the tabs' rules, the order and what each group
holds are in `leaders.md`). A box carries a second line (`ArmyLeadership.box_look`) and, under a
selected headquarters, an in-range tint or an amber edge. The problem stepper walks
`ArmyReport.problems`: short and unsupplied Squads (Equipment), then leader problems (Unit).

## The order of battle is a stage work screen

- **`OrderOfBattleView` is a `StageController` WORK SCREEN** (`HudStageVocab.ID_ARMY`, title `Order of battle`), no longer a
  full-screen modal on its own layer (`ARMY_VIEW_LAYER_INDEX` and its `CanvasLayer` are gone, and so is the scrim).
  `OrderOfBattleController.open_view` (B, the Military tab, the battle panel's `Order of battle →` link, `Your force →`,
  Call for help, attack mode, the problem lines) calls `show_work`; `close()` is `if stage.is_open(ID): stage.close(ID);
  return` and the stage re-enters it as the closer, which frees the view and its slot. The view is NOT a container: it
  takes the region's rect in `refit()` (`room_bounds`) and is `MOUSE_FILTER_IGNORE`, so only the card takes clicks and the
  map, docks and orb stay live around it. Opened from a question (the battle panel) it leaves that battle as a tab and
  Back returns to it.
- **Never wider than the stage**: the card is `min(room - 2 * VIEW_STAGE_MARGIN, VIEW_MAX_WIDTH)`; the chart yields, the
  detail column keeps `DETAIL_COLUMN_WIDTH`, and the top bar's figures sit in a sideways `ScrollContainer` (`TopBarScroll`)
  while the problem stepper, the command squares and Close stay fixed beside it, so Close is always on screen.
  In the 590px narrow stage the chart is a ~130px strip you pan; the harness asserts the card
  inside the region (`stage_narrow.gd`, frame `stage_narrow_oob`).
- **B** closes a showing view, brings a held-but-hidden one forward, and opens a closed one. **Esc** is the view's own inner
  steps first (`has_escape_step`: a rename, a chooser, the muster list, a send mode; `Main.escape_claimant`'s
  `ESC_ORDER_OF_BATTLE`, claimed only while the view is showing), then the stage's Back like every surface; `escape()`
  closes the view only from help mode. A map pick (march, muster, war party) hides the whole stage through `set_suspended`; the view keeps no
  step-aside of its own and is back as it was. Harness: `chapters/order_of_battle.gd` (`_on_the_stage`), `war_orders.gd`
  (battle -> link -> Back), frames `oob_on_stage`, `stage_narrow_oob`.

## Order of battle: icon top bar, tabs, switches (#1040)

- **The top bar's March / Recall / Close are icon-only squares** (`HudArmyVocab.TOPBAR_BUTTON_SIZE`). The mark is the
  button's `icon` (`HudSprites` ids `march` / `recall`), tinted to the variant's text ink through
  `HudStyle.tint_button_icon` (the marks are one flat pale tone, made to be tinted), so the NAME rides the tooltip
  (`ROOT_TOOLTIP_FORMAT` filled with `ROOT_MARCH_TEXT` / `ROOT_RECALL_TEXT`: `March on… — <note>`). Close shows the `✕` glyph, not an
  icon, and the old `Esc` hint label is gone (the tooltip says `Esc or B`). A hairline separates Recall from Close. The icon is `TOPBAR_ICON_SIZE` (28) in a
  38px square, and `TOPBAR_ICON_PADDING` trims the button's own stylebox margin to fit it: with the stock margins
  `expand_icon` shrank the mark to ~16px, where the recall horn did not read.
- **The learned-size figure wears that size's NATO symbol** (`ArmySymbol.make_for_level`, the same draw path as a chart
  box) at its left: decoration, `MOUSE_FILTER_IGNORE`; the wrapper's tooltip names it, the figure's own cap-sentence
  tooltip still wins over the figure.
- **The unit's status is in the Location group**, not on the soldiers row or the readiness line: a
  status like `Marching · out of supply` beside a big strength figure overflows the 380px column.
  It wraps, and is shown only where the place line does not already say it
  (`ArmyLeaderCards._place_lines`). The node keeps `STATUS_NAME`; the place is `STATION_AT_NAME`.
- **A switch half is a flat Button holding a centred HBox (mark + `Text` label)** (`HudStyle.fill_icon_label`),
  not `Button.icon`: an icon pins to the button's edge while its text centres, so the pair drifts apart in a wide half.
  The button's own `text` is empty; read the label off its `Text` child.
- **The detail tabs are the page tabs** ("Page tabs" below). Unit wears `hud/warrior.png`, Orders `symbols/flag.png`
  (the `orders_tab` entry in `HudSprites`, which carries the full path rather than a second resolver), Equipment
  `hud/equipment.png`. A unit short of gear wears a hot `!` badge on Equipment.
- **Front line and If they break are two-part SWITCHES, not a flow row.** Equal-width halves in an HBox (separation 0)
  inside a rounded 1px LINE frame, the lit half the `primary` variant, the other flat and transparent. An HBox of
  `SIZE_EXPAND_FILL` halves cannot wrap (an `HFlowContainer` did, putting "Wear them down" on a second line), and
  "Wear them down" fits half the content width. `UnitDetailView._flow_row` is deleted. The harness asserts both halves
  of each switch share one global y inside the detail column (`order_of_battle.gd`, `_assert_icon_layout`).
- **The stance slider is a split bar**: `HudStyle.apply_split_slider` fills the part left of the handle in INFO (defence)
  and the unfilled track in DANGER (attack), with the `defend` / `strike_hard` marks at its ends and the readout on the key's
  line. It is still the defence share 0..1, sent on `drag_ended`.
- **The order of battle draws a unit symbol's size mark BARE; the map keeps the pill.** Every `ArmySymbol` (chart boxes, Army
  tab rows, the top bar's learned-size figure) sets `UnitSymbolRenderer.SPEC_PLATED` false, so `draw_symbol` writes the
  mark (`BARE_MARK_FONT_SIZE`) as plain `HudStyle.INK` text just above the frame, textbook NATO. On the dark panel the
  frame's own near-black outline ink would vanish, so the bare mark takes the panel ink instead. The plate (`PlatedMark`) exists
  for legibility over terrain (#984); the map's lone unit, deck and camp guard row never set the key (default plated).
  `ArmySymbol` carries `SYMBOL_BARE_MARK_ROOM` extra height above the frame and `BOX_HEIGHT` grew to match, so the mark sits
  inside the chart box rather than straddling its border.
  The map's plate is the opposite choice, for the same reason: see `map-markers.md` ("The plated mark is ONE helper").

## Page tabs

`ui/hud/PanelTabs.gd` draws every page-tab row: the Band/City panel's narrow tab bar (band, city, tribe and faction
pages), the unit panel's Unit / Orders / Equipment, and Production's goods, good page and What to make
rows (`ProductionWidgets.tab` / `tab_row`). A tab is its icon over its word (no icon, word only), centred, every tab an
equal share of the row. The open one wears `PANEL_SOLID`, a `LINE` border on three sides with rounded top corners
and a `SIGNAL` accent along its top, and has no line under it; a closed one wears `GROUND`, a `LINE_SOFT` border,
`INK_DIM` word, its icon at `CLOSED_ICON_ALPHA` (icons are multi-tone art and are never tinted) and the row's rule
beneath it, and brightens on hover. Margins are the same in both states. A count badge lies over the icon's
top-right corner in a plain `Control`, so it adds nothing to the tab's minimum width. The press is consumed and
`on_press` deferred, because it rebuilds the row. The open state is read off `PanelTabs.OPEN_META`; the word is the
`Text` node, the icon `Mark`, the badge `Badge`. The knowledge screen's side list, the stage strip and the event
dock are not page tabs.

## A vocab tooltip is short lines, one fact each (#175, #978)

A Godot tooltip does not wrap, so every `*TOOLTIP*` constant in a `hud_*_vocab.gd` leaf is short
lines joined with `\n`, one fact a line, never one long sentence. `tools/tooltip_line_guard.tscn`
fails any line over 80 characters (`harness-headless-guards.md`). A call site that joins a vocab
tooltip onto other hover text starts it on a new line (`BandDetailLines._beliefs_hover`'s
break-away warning), so the split is not undone by a space.
