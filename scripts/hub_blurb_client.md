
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

