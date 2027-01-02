# Godot Thin Client

<!-- HUB BANNER — source of truth: scripts/hub_banner_client.md, emitted into
     clients/godot_thin_client/CLAUDE.md right after the H1 by scripts/split_claude_md.sh.
     Edit the source file; an edit made only in the hub is reverted by the next
     re-run. Verify the two agree with: scripts/split_claude_md.sh --check -->

> ## ⛔ THIS IS A HUB FILE — rationale does NOT go here
>
> Before adding a paragraph, section, callout, or per-script row **anywhere in this file**, ask:
> **is this true of *all* Godot-client work?**
>
> - **No** — it explains one panel, one overlay, one shader, one HUD module, one script's job →
>   it belongs in the **rule file that owns the arc** (`.claude/rules/client/*.md`, routing table
>   below), and a new script's row goes in that rule's `## Key scripts` table. That is also what
>   keeps two concurrent worktrees off the same file.
> - **Yes** — a build/verify command, a socket/endpoint contract, a genuinely client-wide
>   invariant, or a **new row in the routing table** → here.
>
> This file loads into **every session in this repo**; a rule file loads only when you touch the
> code it describes, so a hub paragraph is paid for by every session forever. **If the owning
> rule's `paths:` already cover the code you changed, a hub copy is pure duplication** — the reader
> who could break the invariant loads the rule anyway. Root `CLAUDE.md` → "The hub files are not
> where rationale goes" has the long form.

Inspector and visualization client for the Shadow-Scale simulation. Renders the map, streams snapshots, and exposes the tabbed inspector.

## Quick Reference

```bash
# Build native extension
cargo xtask godot-build

# Build terrain texture atlas (if out of date)
scripts/build_terrain_textures.sh

# Run client (auto-builds textures if needed)
scripts/run_stack.sh --client-only

# Regenerate FlatBuffers bindings
cargo build -p shadow_scale_flatbuffers && cargo xtask godot-build

# Gate the FlatBuffers -> Dictionary decode path (run after ANY snapshot-field change)
cargo xtask decode-guard

# Rebuild the global class registry (run after RENAMING or MOVING a `class_name`d script)
godot --headless --path clients/godot_thin_client --import
```

**RENAMING A `class_name`d SCRIPT NEEDS THAT IMPORT, and the error blames the wrong thing.**
`.godot/global_script_class_cache.cfg` maps every global class name to its path and only the import
pass rewrites it, so until you re-import the engine still believes the OLD name and every reference
to the new one fails with `Parse Error: Could not find type "NewName" in the current scope` — which
reads as "the rename did not apply" when the file is in fact correct. The same cache is why a fresh
checkout or WORKTREE needs one import before any scene runs at all (`.godot/` is a build artifact no
worktree starts with; `cargo xtask decode-guard` does it for you, judging it by the file it writes
rather than by the exit code, since Godot 4.7's headless import crashes on shutdown here).

**Sockets** (defaults — the client resolves each as env var → ports file → this constant):
- Snapshot stream: `127.0.0.1:41002` (FlatBuffers via `SimulationConfig::snapshot_flat_bind`)
- Command socket: `127.0.0.1:41001` (Protobuf `CommandEnvelope`)
- Log stream: `127.0.0.1:41003` (length-prefixed JSON tracing frames)

**THE STREAM PORT IS `snapshot_flat`, NOT `snapshot`.** `snapshot` is the legacy JSON snapshot socket;
the client consumes the **FlatBuffers** one. Reading the wrong key yields a client that connects to a
live socket and then **silently never renders** — no error, no frames — which is the easiest thing to
get wrong here and the hardest to diagnose.

The discovery precedence, the handshake-file path derivation and key contract, and
`ServerPortsFile.gd`'s degrade-silently design are one spec shared with the server —
`.claude/rules/core_sim/ports.md`, which loads on `ServerPortsFile.gd`, `Main.gd`/`LogsPanel.gd`
and the server's `port_alloc.rs`.

---

## HUD Module Architecture — keeping `Hud.gd` decomposed

`Hud.gd` (`class_name HudLayer`) was a **~9,850-line god-file**; it is now a **~1,400-line
coordinator** across 21 modules (`docs/plan_hud_decomposition.md`). It stays small only if new code
lands in the module that matches its KIND. **Before adding anything to `HudLayer`, ask which of these
it is — `HudLayer` itself is none of them:**

- **State models** (`RefCounted`, pure DATA, no nodes) — `HudSelectionState`, `HudBandLaborState`,
  `ComposeState`. A field read by two+ clusters goes on a model, **not** as a `HudLayer` member.
- **All-`static`, stateless shared layers** — `SourceForecast`, `HudWidgets`, `HudFormat`,
  `DetailFormat`. New shared math/format/widget code goes here, with state threaded in as
  PARAMETERS (never a `_hud` back-ref).
- **Vocab modules** (`class_name`d, zero vars — `const` leaves apart from a few stateless
  `static func`s, e.g. `HudConst.is_player_unit`, whose bodies are evaluated on CALL so the leaf
  stays cycle-safe) — `HudConst` +
  `Hud{Work,Compose,Flora,Expedition,Attention,Selection,Disclosure}Vocab`. **A new label / glyph /
  threshold goes in the matching vocab module — NEVER as a fresh `const` on `HudLayer`.** That block
  WAS the merge-conflict surface the whole arc removed; regrowing it re-creates the problem.
- **Controllers** (`RefCounted`) — one interactive cluster each, owning its nodes + per-cluster state
  + render/build/dispatch (13 of them, listed in the rule). A new interactive feature EXTENDS the
  owning controller or is a NEW controller — it does **not** land inline on `HudLayer`.
- **`HudLayer` = the coordinator ONLY** — `_ready` wiring, the reflective entry points `Main` calls,
  thin delegators, signal relays. **A cluster of feature methods accreting on `HudLayer` IS the smell
  — extract it.**

The six invariants that make an extraction safe (silent `has_method` probes, the hidden member
straddle, relocated-vs-eliminated injections, `const` direction and load cycles, shared-layers-first,
`RefCounted` node limits) and the measure-then-extract process are in
`.claude/rules/client/hud-modules.md`, which loads on `Hud.gd` and `ui/hud/**` — i.e. exactly when
you are in a position to break them. The Inspector has the parallel "Tab-panel extraction pattern"
below; this is the HUD's.

---

## Key Scripts Reference

| Script | Purpose |
|--------|---------|
| `Main.gd` | Scene orchestration, streaming toggle. On boot sends the `new_game <preset> <w> <h> <seed> <profile> [<archetype>=<count> ...]` command — a count token is appended per archetype only when the New Game screen offered a choice, and **an omitted archetype gets the unattended count (none), not the screen's pre-selection** (`.claude/rules/client/new-game-setup.md`) — or `load_game <slot>` when the handoff armed one (`.claude/rules/client/save-load-menu.md`) — built from the `GameLaunch` autoload handoff, or a dev default, since the server now boots idle and only generates a world on `new_game`. Owns the `$PauseLayer` ESC overlay: ESC opens/closes the pause `MenuShell`, but yields to MapView's targeting-cancel when `hud.is_targeting_active()` |
| `ui/MenuShell.gd` (`ui/MenuShell.tscn`) | The ONE shared menu surface (DRY) for BOTH the landing screen and the ESC pause menu; `mode` ("landing"\|"pause") re-filters a single registry-driven nav and re-lays-out (full-bleed vs centered card over a scrim). Built in code, styled through `HudStyle`. New Game pane = preset picker (earthlike / polar_contrast) + map-size picker (from `MapSizes.OPTIONS`, Standard default) + **one people-count row per start archetype** (Rivals, Minor peoples), over the injected `FactionCapacity` seam (`.claude/rules/client/new-game-setup.md`) + seed field. The landing opens on NO pane (rail over the painting; `pane_changed` reports the open pane, `PANE_NONE` = none); pause opens on Resume. Functional items emit `new_game_requested`/`resume_requested`/`abandon_requested`/`exit_requested`/`apply_theme_requested`; Map Selection/Load/Save render inert placeholder panes. **The Options pane is live**: an "Interface scale" slider, a **Theme picker** over the HUD palettes with its caption and "Apply now" button (`.claude/rules/client/sprites-widgets.md`), a "Fog of war" toggle row (`_make_toggle_row`), "Map pan speed" + "Zoom speed" sliders, "Music volume" and "Environment volume" sliders, and a "Narration" toggle + "Narration volume" slider, all persisting immediately via `ClientSettings`, plus an enabled "Restore defaults". It opens in BOTH landing and pause modes, so it works pre-run and in-run. For the Options rows' boundary rules see `.claude/rules/client/fog-of-war.md` and `.claude/rules/client/interface-scale.md` |
| `ui/LandingScreen.gd` (`ui/LandingScreen.tscn`) | The boot main-scene (`project.godot` run/main_scene): a MenuShell in landing mode over the branding painting (`assets/branding/splash_background.jpg`; past 2:1 the outpainted `splash_background_ultrawide.jpg`, anchored right), a left-edge veil and the Tsiolkovsky quote bottom-right (hidden while a pane is open; the dark ground is the fallback underneath). `new_game_requested` stashes params in `GameLaunch.pending_new_game` and swaps to `Main.tscn`; `exit_requested` quits. Polls `WorldStatusPoll` to attach to a world started under it (`.claude/rules/core_sim/world-handoff.md`) |
| `MapSizes.gd` | Canonical 5-entry map-size list (`OPTIONS` + `DEFAULT_KEY`), shared by `MapPanel` and `MenuShell` (DRY) |
| `GameLaunch.gd` (autoload) | Cross-scene handoff: `pending_new_game` dict — or `pending_load_slot`, which wins (`.claude/rules/client/save-load-menu.md`), or `pending_scenario_path`, which wins over both, or `pending_attach_epoch`, which wins over all three (`.claude/rules/core_sim/world-handoff.md`) — set by LandingScreen, consumed + cleared by `Main._build_world_request`, which also records what it RESOLVED to `active_new_game` / `active_load_slot`, so a scene reload rebuilds the same world instead of the dev default. Also owns `apply_theme_now()`, the in-process rebuild behind the Options pane's "Apply now" (`.claude/rules/client/sprites-widgets.md`) |
| `ClientSettings.gd` (autoload) | The first general client-settings store — a `ConfigFile` wrapper over `user://client_settings.cfg` (`[map]` section) modelled on `BandCityPanel`'s `_load_prefs`/`_save_prefs`. Holds `pan_speed_multiplier` / `zoom_speed_multiplier` (defaults 1.0, each clamped to [0.25, 3.0]) — the BASE unit speeds stay as consts in `MapView`, these SCALE them — `fog_of_war_enabled` (default `true`; the rules governing that key are in `.claude/rules/client/fog-of-war.md`), and `ui_scale` + `theme` in its own `[ui]` section (`ui_scale` default 1.0, clamped to [0.75, 1.50], see `.claude/rules/client/interface-scale.md`; `theme` is the HUD palette id, installed from `_ready` via `HudPalette.apply`; its setter PERSISTS ONLY — see `.claude/rules/client/sprites-widgets.md`, which does not load on this file), a `[narration]` section (`narration_enabled` default `true`, `narration_volume` linear 0..1 default 0.8 — read live by the narrator, `.claude/rules/client/narrator.md`), a `[music]` section (`music_volume`, `.claude/rules/client/music.md`), a `[sound]` section (`environment_volume`, `.claude/rules/client/environment-sound.md`), a `[battle]` section (`replay_speed`, the battle panel's replay speed: 1, 2, 4 or 0 for Max, validated against `HudCampStoryVocab.REPLAY_SPEEDS`, default 1), plus a `[map_toggles]` section of per-key bools for the minimap's MAP LAYERS toggles (`is_map_toggle_on` falls back to the `ui/overlay/MapToggles.gd` registry default; see `.claude/rules/client/overlay-channels.md`). Setters clamp → `_save` → emit `changed`; `restore_defaults` resets every key and clears `[map_toggles]`; `config_path_override` (static) isolates the file for tests. **No `class_name`** (it would clash with the autoload name). Read LIVE by `MapView` (keyboard + trackpad pan, and the CONTINUOUS zoom paths — wheel/pinch/Q·E); written by the Options pane |

<!-- HUB ROUTING BLURB — source of truth: scripts/hub_blurb_client.md, appended into
     clients/godot_thin_client/CLAUDE.md by scripts/split_claude_md.sh. Edit the source file; an
     edit made only in the hub is reverted by the next re-run.
     Verify the two agree with: scripts/split_claude_md.sh --check -->

## Where the rest of this document lives

This file is the **hub**: build/verify commands, the `Hud.gd` decomposition
invariant, the boot/menu/settings scripts, scene structure and data flow,
theming, the build overlay and hotkeys — the things true of *all* client work.
Everything else lives in `.claude/rules/client/`, scoped with `paths:`
frontmatter so a file loads only when you touch the code it describes.

**The Key Scripts Reference table went with them.** It was 169KB — 31% of this
file — and a per-script index is exactly the thing that should arrive with the
script. Most rule files below carry a `## Key scripts` table holding the rows
for the scripts it covers. The boot/menu/settings rows stay above. **The
`harness-*.md` files deliberately have none** — a table cell is one physical line
and so one atomic merge unit, and letting those cells grow is what made the old
`test-harnesses.md` conflict in 11 of 16 merges; each script there gets its own
wrapped `##` section instead. Follow the shape the file already uses.

| Rule file | Covers | Loads when you touch |
|---|---|---|
| `hud-modules.md` | `Hud.gd` + every `ui/hud/` module and vocabulary leaf | `Hud.gd`, `ui/hud/**` |
| `labor-ui.md` | Labor allocation, what a job reads and sends, source forecasts, arrivals | `JobReads*.gd`, `JobOrders.gd`, `ComposeState.gd`, `SourceForecast.gd` |
| `selection-card.md` | What is picked on a hex, the lines the big view reads, the left card's verb form | `SelectionCardController.gd`, `SubjectDrawerController.gd` |
| `band-readouts.md` | Demographics, food, morale, wellbeing, habitability, climate | `BandDetailLines.gd`, `FactionReadouts.gd`, `BandFoodStatus.gd` |
| `herd-readouts.md` | Fog gate, herd ecology, husbandry, corral, the pen | `PenStatus.gd`, `FaunaPanel.gd` |
| `land-readouts.md` | Forage, "what grows here", the crop picker, pasture, the meters | `hud_flora_vocab.gd`, `FoodIcons.gd` |
| `turn-orb.md` | The turn orb, `Needs you` and the attention model | `AttentionController.gd`, `TurnOrbController.gd`, `Turn*.gd`, `Need*.gd` |
| `targeting.md` | Move-band and the band verbs' map picks (scout tile) | `TargetingController.gd` |
| `band-city-panel.md` | The Band/City panel: the list fixed on the left, its pages and header, the work list and the panels its rows open, All wards | `BandCityPanel.gd`, `BandPanelController.gd`, `WorkList*.gd`, `Places*.gd`, `Wards*.gd` |
| `event-dock.md` | The event rows and All events: importance rungs, channels, the pinned alert, `seq` de-dup | `EventDockPanel.gd`, `hud/EventLog*.gd`, `hud_event_vocab.gd` |
| `production-overlay.md` | The Production overlay: the one menu a map channel brings, one switch and the launchers that ask for it, the bench verbs, and the rule that the sim resolves the refusal | `ui/production/**`, `hud_production_vocab.gd`, `hud_crafting_vocab.gd` |
| `knowledge-panel.md` | The knowledge screen: what your people know, the derived "nothing is using it", and the action-bar launcher | `KnowledgePanel.gd`, `KnowledgeRoster.gd`, `hud_knowledge_vocab.gd` |
| `starting-loadout.md` | The per-band outfitting picker: the grant that mints, the take that moves gear off the home band, and the window the SIM closes | `StartingLoadoutPanel.gd`, `StartingLoadoutController.gd`, `hud_loadout_vocab.gd` |
| `land-panel.md` | The new look: the screen layout owner, the glass, the Alegreya type and widgets, the paintings | `ScreenLayout.gd`, `LookStyle.gd`, `GlassLayer.gd`, `hud_painting_vocab.gd`, `assets/paintings/**` |
| `panel-framework.md` | Docked `PanelCard`s, `DockScrollFit`, `AutoSizingPanel` | `PanelCard.gd`, `PanelDock.gd` |
| `terrain-blend-shader.md` | The per-pixel biome-blend shader: blend, shore, canopy, peaks, rivers, roads | `*.gdshader`, `TerrainRenderer.gd` |
| `terrain-textures.md` | Atlas assets, `terrain_config.json`, loading, the 2D pipeline | `TerrainTextureManager.gd` |
| `map-renderers.md` | `MapView`'s renderer decomposition, the small map and the map view | `MapView.gd`, `Minimap*.gd`, `ui/map_view/`, `*Renderer.gd` |
| `fog-of-war.md` | Fog of war is server-owned: preference → command → snapshot → render | `MapView.gd`, `Main.gd`, `MenuShell.gd`, `ClientSettings.gd` |
| `interface-scale.md` | The Options interface-scale slider: the UI scales, the map counter-scales to hold still | `ui_scaler.gd`, `ClientSettings.gd`, `MenuShell.gd`, `MapView.gd` |
| `keyboard-arbiter.md` | Who owns the keyboard: the registry of every gameplay key, the three-owner arbiter, exact matching, and the focus release it depends on | `KeyboardArbiter.gd`, `TextEntryFocus.gd`, `MapView.gd`, `Main.gd`, `MenuShell.gd` |
| `map-markers.md` | The layered hex-icon stack UX | `BandMarkerRenderer.gd`, `SecondaryMarkerRenderer.gd` |
| `living-land.md` | What a hex holds drawn into the hex instead of as icons: plants, animals, wood, stone, fields, pens and camps, and the one question that decides icon or land | `LivingLandLayer.gd`, `LivingLandMarks.gd`, `native/src/living_land/**`, `assets/living_land/**` |
| `roads.md` | The roads in the ground: the rung ladder painted INTO the terrain composite, the land's road rows and the road's job, the `roadwork` pool | `hud_route_vocab.gd`, `terrain_blend.gdshader`, `TerrainRenderer.gd`, `dict/routes.rs` |
| `extraction-workings.md` | The workings on the ground: the land's per-material rows, a working's job, the deposit ladder, the Wood and Stone rows of the work list | `hud_deposit_vocab.gd`, `dict/deposits.rs`, `ui_preview/chapters/workings.gd` |
| `band-orders.md` | The chief's standing orders: the orders on the work list, what an order runs, the stone / wood / Food / Fodder jobs' doors, who works a hunt or gather row, and the `band_order` command | `BandOrdersController.gd`, `BandOrdersSheets.gd`, `hud_orders_vocab.gd` |
| `tribe-panel.md` | The tribe on screen: the tribe in place of its bands in the switcher and pickers, drill-in to a member, the tribe page's levy and scouting, its shared works, and the tribe leader's proposal row | `TribeRoster.gd`, `TribePage.gd`, `TribePicker.gd`, `hud_tribe_vocab.gd` |
| `warn-off.md` | Warning another people off a source: the section and its model, the Shared sites screen and the map's places view, the people's names on the panel heading, the Tell them to leave and Pay to stay sheets, the answers, soldiers sent at a source, the break-your-word gate, hostility | `WarnOffState.gd`, `WarnOffPlaces.gd`, `WarnPlacesPanel.gd`, `PlacesLayer.gd`, `WarnOffController.gd`, `hud_warn_vocab.gd`, `chapters/warn_off.gd` |
| `leaders.md` | The leader screens: the leader block and NEXT LEADER bar, the picker and assign panel with their fill strip, the faction page's Leaders tab, and the `assign_leader` command | `LeaderController.gd`, `LeaderRules.gd`, `LeaderSheet.gd`, `hud_leader_vocab.gd` |
| `overlay-channels.md` | Selected-band/herd overlays, annotations, worked-source marks | `BandOverlayRenderer.gd`, `AnnotationRenderer.gd` |
| `save-load-menu.md` | The save/load menu: the query-worker seam, the panes and their four list states, the load handoff, the config-drift notice | `SaveSlots.gd`, `ConfigDriftNotice.gd`, `MenuShell.gd`, `LandingScreen.gd` |
| `command-transport.md` | One seated command connection: the seat claim, the token the SNAPSHOT stream greets with, which verbs stay off it, reconnect, and End Turn as a submission | `CommandClient.gd`, `SeatClaim.gd`, `SnapshotStream.gd`, `SnapshotLoader.gd`, `bridge/command_link.rs`, `Main.gd` |
| `new-game-setup.md` | The New Game pane's per-archetype people counts (Rivals, Minor peoples): the capacity ask, the omitted count that means "you decide", and the shared query-id allocator | `FactionCapacity.gd`, `MenuShell.gd`, `LandingScreen.gd`, `Main.gd` |
| `manuals-viewer.md` | The in-game Manuals pane: the player manual that ships vs the dev-only design doc and `docs/`, one section at a time, Markdown to BBCode, and the rule that a player-visible change updates `manual/` | `MarkdownBBCode.gd`, `ManualsPane.gd`, `ManualLibrary.gd`, `manual/**` |
| `playtest-report.md` | The debug-only in-game playtest report: F1 freeze + red-pen markup, the thread folder format shared with the watching Claude session, the chat panel and its poll | `devtools/**`, `playtest_report_probe.gd` |
| `inspector-panels.md` | Every `ui/inspector/` panel | `Inspector.gd`, `ui/inspector/**` |
| `workbench.md` | The designer surface replacing the Inspector: shell, page registry, config tuning | `ui/workbench/**`, `tools/workbench_*` |
| `telling-panel.md` | The written Telling (hide, cave wall, scroll) and the narrative fork | `TellingPanel.gd`, `NarrativeForkPanel.gd` |
| `music.md` | The music: which piece plays when, the fade across a scene swap, the volume and the dip under the narrator, and the scripts and public-domain recordings the pieces are made from | `MusicPlayer.gd`, `MusicPiece.gd`, `LandingScreen.gd`, `assets/music/**`, `scripts/music/**` |
| `environment-sound.md` | The sounds of the selected hex and of the Production screen: the ground, people, work, animals and crafts, how zoom and fog apply, the mix, and the scripts and public-domain recordings they are cut from | `EnvironmentSound.gd`, `EnvironmentSoundTable.gd`, `MapView.sound_subject`, `assets/sound/**`, `scripts/sound/**` |
| `narrator.md` | The spoken narrator — Kokoro voice per medium, what is spoken when, the pronunciation lexicon, harness inertness | `NarratorController.gd`, `hud_narrator_vocab.gd`, `native/src/narrator/**`, `fetch_narrator_model.sh` |
| `sprites-widgets.md` | Sprites, icons, `HudStyle`, small widgets | `*Sprites.gd`, `HudStyle.gd`, `IconSprites.gd` |
| `test-harnesses.md` | The shared harness contract: the exit-status verdict, the quiet window, the hang guard | `tools/**` |
| `harness-ui-preview.md` | The HUD PNG walk, its chapters, its frame/`PASS` tally | `ui_preview.gd`, `ui_preview/**` |
| `harness-band-panel.md` | The Band/City panel walk, the recall arc, and `command_guard`'s shared kit roster | `band_panel_preview.gd`, `command_guard.gd` |
| `harness-map-probes.md` | `map_preview` marker states, `blend_probe` edge blending | `map_preview.gd`, `blend_probe.gd` |
| `harness-menu-workbench.md` | `MenuShell`, the workbench, the shell budget gate | `menu_preview.gd`, `workbench_*.gd` |
| `harness-headless-guards.md` | The `--headless` decode/field/alias guards | `decode_guard.gd` + the five other `tools/*_guard.gd`/`.tscn` pairs it lists (NOT `command_guard.gd` — that is `harness-band-panel.md`) |
| `harness-live-seat.md` | `live_seat_probe` — the ONE test harness that needs a running server: the seated link, one faction-bearing command, one turn | `live_seat_probe.gd`, `live_seat_probe.tscn` |
| `harness-site-shots.md` | `site_shots` — retakes the website's two game screenshots from a live server | `site_shots.gd`, `site_shots.tscn`, `scripts/site/refresh_shots.sh` |
| `harness-look.md` | `look_preview` and `look_shots` — the new look over a real map, without and with a live server | `look_preview.gd`, `look_shots.gd`, `scripts/look_shots.sh` |
| `turn-profiling.md` | Where an applied snapshot's time goes (the client costs ~10× the sim), the `TurnProfile` contract and its flag | `TurnProfile.gd`, `Main.gd`, `SnapshotLoader.gd`, `MapView.gd`, `bridge/decoder.rs` |
| `native-extension.md` | The GDExtension module map | `native/src/**` |
| `scripting-capability.md` | The scripting capability model | `src/scripts/scripting/**` |
| `../core_sim/ports.md` | Endpoint discovery, the ports handshake file (the server owns this contract) | `ServerPortsFile.gd`, `Main.gd`, `LogsPanel.gd` |
| `../core_sim/world-handoff.md` | Which world a frame belongs to: the reveal gate, retry-until-answered, resetting per-world caches (spans both halves) | `Main.gd`, `Hud.gd`, `MapView.gd`, `FactionReadouts.gd`, `TellingPanel.gd` |

**Cross-reference convention.** A quoted phrase like `see "Map markers"` names a
*section heading*, not a file. Resolve it with
`grep -rn '^#* Map markers' .claude/rules/client/`. Directional words
("below"/"above") are only reliable *within* one file.

**Adding to these docs.** Per-arc rationale goes in the rule file that owns the
arc, and a new script's row in that rule's `## Key scripts` table where one
exists — or, where the file uses per-script sections instead, a section matching
them. A new arc gets a **row above**, not a section here. See the hub banner at
the top of this file for the test.

## Architecture

### Scene Structure
- `Main.tscn` - Root `Node2D` scene with a `Camera2D`, the `MapView` map layer, and `CanvasLayer`s for HUD/inspector/Band-City panel
- The client is **2D-only**; an experimental 3D relief view was permanently removed (see `docs/architecture.md` → "Removed: 3D Relief Rendering")
- Toggle: `I` hides/shows inspector, `V` shows/hides
  Victory. The Victory card ships **hidden** (persisted to `user://narrative.cfg` `[hud_panels]`), so
  by default the right dock is empty, hidden and takes no width. **The right dock's `L` Terrain Types legend is
  retired** — the map's key stands in the map view and on the small map
  (`.claude/rules/client/overlay-channels.md`)

### Data Flow
```
Server (FlatBuffers) -> SnapshotStream.gd -> parsed snapshot
                                          -> MapView (terrain/overlays)
                                          -> Inspector (panels)
                                          -> Hud (legend, selection)
```

## Typography & Theming

**There is no typography system.** Set font sizes directly with
`add_theme_font_size_override`, as `TurnOrb.gd` does (`HINT_FONT_SIZE`, `BADGE_FONT_SIZE`) and
`NarrativeForkPanel.gd` does for its prose. `Typography.gd` is a **no-op shim** — styling
through it fails *silently* — and the autopsy is in `.claude/rules/client/sprites-widgets.md`.
What scales *all* text at once is the Options pane's **Interface scale**, which is a whole-UI
scale applied to the window, not a font system — see `.claude/rules/client/interface-scale.md`.

**The palette authority is `HudStyle.gd`**, and it is real: `SIGNAL`,
`SIGNAL_WASH`, `DANGER`, `WARN`, `HEALTHY`, `READY`, `TRADE`, `INK`, `INK_DIM`, `INK_FAINT`,
`GROUND`, `PANEL_SOLID`, `LINE_SOFT`, plus `card_stylebox()`, `banner_stylebox()`,
`empty_stylebox()`, `apply_button(btn, "primary"|"ghost")`. **No hardcoded hexes**
— the one surviving exception is documented at its call site.

---

## Build overlay

The `build  cli <x> · srv <y>` overlay at the foot of the map, past the left column (`Hud._refresh_build_overlay`), confirms the
running client+server builds at a glance. **The `cli` value is a git STAMP, not a hand-bumped
constant** — mirroring the server's `CORE_SIM_BUILD_ID` (`core_sim/build.rs`). GDScript has no
compile step, so `scripts/run_stack.sh` writes the stamp (`<commit-date>-<short-hash>`, plus
`-dirty` when the tree has uncommitted edits — e.g. `2026-07-20-6dd31f9-dirty`) to
`res://build_stamp.txt` in its client-build block; on any git failure it removes the file.
`src/scripts/ClientBuild.gd` (a static-func helper, no `class_name`, preloaded by `Hud` — same
pattern as `ServerPortsFile`) reads it and **fails silently to the fallback** when absent: a bare
`godot` / ui_preview launch writes no stamp, so it reads `Hud.CLIENT_BUILD` = **`"dev-unknown"`**
(matching the server's fallback). `build_stamp.txt` is gitignored (a per-launch artifact, like the
ports file). **Do NOT hand-bump `CLIENT_BUILD`** — the git stamp is the source of truth, so the
shown build can never go stale.

---

## Hotkeys

| Key | Action |
|-----|--------|
| `W/A/S/D` | Pan map |
| `Q/E` | Zoom |
| Mouse wheel | Zoom at cursor |
| Right/middle drag | Pan |
| `M` | Open/close the map view (refused while choosing a target) |
| `C` | Fit the view (closes the map view) |
| `H` | Toggle hex grid lines |
| `F` | Toggle fog of war (server-owned — see `.claude/rules/client/fog-of-war.md`) |
| `T` | Toggle terrain textures |
| `N` | Step the living land's labels: worker counts, counts and names, neither (see `.claude/rules/client/living-land.md`) |
| `O` | Toggle ocean motion (chop + shore pulse) — a look-dev aid |
| `I` | Hide/show inspector |
| `` ` `` | Hide/show the Workbench, the designer surface (**hidden by default**) — see `.claude/rules/client/workbench.md` |
| `V` | Show/hide the Victory panel (**hidden by default**, persisted) |
| `R` | Show/hide the **event dock** (the notification bar; **shown by default**, persisted) |
| `B` | Open/close the **order of battle** (a panel-stage work screen) (see `.claude/rules/client/hud-modules.md`) |
| `F1` | Playtest report: freeze frame, mark up, send to the Claude session and chat with it — debug builds only (see `.claude/rules/client/playtest-report.md`) |
| `Page Up` / `Page Down` | Turn the pages of an open big view |
| `Esc` | Cancel an armed Workbench tile pick, else close the Supply sheet, else close the leader sheet, else close the map view, else cancel targeting, else close a band verb's form, else put away what is open inside the order of battle (a rename, a chooser, the muster list, a send mode), else close the knowledge screen's open reading, else step Back on the panel stage (the tab to the left; on the leftmost, close a work screen or park a question), else close All wards, All events, `Needs you` or a need's panel, else close a job's big view, then the job, else the detail card, else close the hex's panel, else open/close the pause menu (`Main.escape_claimant`) |

**EVERY KEY ABOVE IS INERT WHILE SOMETHING ELSE OWNS THE KEYBOARD** — while a `LineEdit`/`TextEdit`
holds focus, or while the pause menu is open. `Esc` is the exception, since it is how the player gets
out. One registry declares every gameplay key and one pure arbiter decides who may act
(`src/scripts/KeyboardArbiter.gd`, gated by `cargo xtask hotkey-guard`); a new hotkey that is not a
row in it fails that gate. See `.claude/rules/client/keyboard-arbiter.md`.

**Swipe:** a trackpad or Magic Mouse swipe on the map or the order of battle pans, or zooms if Options → **Swipe** says
so; Option (Alt) held does the other (`.claude/rules/client/map-renderers.md`).

**Speed scaling:** WASD pan / Q·E zoom, the trackpad pan + pinch gestures, and mouse-wheel zoom are
all scaled by the Options menu's **Map pan speed** / **Zoom speed** sliders (`ClientSettings`,
read live in `MapView`). **Mouse-drag pan (right/middle drag) stays 1:1** — deliberately unscaled.

---

## See Also

- `README.md` - Setup and running instructions
- `docs/godot_inspector_plan.md` - Inspector migration progress
- `core_sim/CLAUDE.md` - Simulation engine (snapshot contracts, commands)
- `docs/architecture.md` - Cross-system data flow
