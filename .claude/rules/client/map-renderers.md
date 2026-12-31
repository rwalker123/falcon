---
paths:
  - "clients/godot_thin_client/src/scripts/MapView.gd"
  - "clients/godot_thin_client/src/scripts/CachedMapRenderer.gd"
  - "clients/godot_thin_client/src/scripts/ui/{MinimapController,MinimapPanel}.gd"
  - "clients/godot_thin_client/src/scripts/ui/{BandMarkerRenderer,SecondaryMarkerRenderer,AnnotationRenderer,ExchangeNetworkRenderer}.gd"
  - "clients/godot_thin_client/src/scripts/ui/HexCard.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/{HexCardRows,hud_hex_card_vocab}.gd"
  - "clients/godot_thin_client/src/scripts/ui/{WorkBar,WorkTrailsLayer,WorkOverlayModel,WorkTradeModel}.gd"
---

<!-- Extracted verbatim from lines 145-151;337-395 of clients/godot_thin_client/CLAUDE.md at blob 20553fb8f9b193b80338a8c06765d511b81b601e
     (the PRE-SPLIT original — read it with `git cat-file blob 20553fb8f9b193b80338a8c06765d511b81b601e`;
     clients/godot_thin_client/CLAUDE.md itself is now the hub, where the routing table lives).
     Regenerate with scripts/split_claude_md.sh -->

# MapView renderers and the 2D minimap

## Key scripts

| Script | Purpose |
|--------|---------|
| `MapView.gd` | Terrain rendering, overlays, hex selection (select-then-cycle through a tile's whole SUBJECT ring — bands, armies, herds, then the land — see Select-then-cycle below), navigation (WASD/QE/mouse), tile picking, and the coordinator for the **layered hex-marker system** (see Map markers below). Three cohesive subsystems are composed out into owned renderer helpers, each holding a `_view: MapView` back-ref and driven from MapView's `_ready`/`_draw` (all shared geometry/glyph/pill/fog primitives + the marker source arrays + selection state stay on MapView): the **2D minimap** (`ui/MinimapController.gd`, `_minimap`), the **primary band markers** (`ui/BandMarkerRenderer.gd`, `_band_markers`), and the **secondary markers** (`ui/SecondaryMarkerRenderer.gd`, `_secondary_markers`). A FOURTH helper owns the terrain rasters: the **terrain textures + Approach-B blend shader** (`ui/TerrainRenderer.gd`, `_terrain`), a FIFTH the **selected-band / selected-herd overlays** (`ui/BandOverlayRenderer.gd`, `_band_overlays`), a SIXTH the **map annotations** (`ui/AnnotationRenderer.gd`, `_annotations`) — crisis annotations, the Terrain-tab highlight, order routes and command targeting — and a SEVENTH the **exchange network** (`ui/ExchangeNetworkRenderer.gd`, `_exchange_network`), the `trade_network` map layer. Still on MapView on the terrain side: the CPU base pass `_draw_terrain_direct` (the frame's base loop, which branches between the helper's textured hex and MapView's solid `_tile_color` fill) and the whole `_cache_*` SubViewport (it caches the non-shader base render and 9 of its 11 invalidation sites are non-terrain). Still on MapView: the one `_draw_*` overlay family NOT yet extracted — the tile selection/hover outline (see the Step-4 report for why it was left). MapView keeps thin same-named pass-throughs for the annotation family's two reflectively-reached seams (`set_targeting`, `set_terrain_highlight`) |
| `ui/MinimapController.gd` | Owns MapView's 2D minimap: the `MinimapPanel` instance, its terrain/FoW image (rebuilt only on grid/data/FoW change), the viewport-indicator overlay and click-to-pan. Holds a `_view: MapView` back-ref; behaviour is identical to the old inlined minimap code |
| `ui/BandMarkerRenderer.gd` | Owns MapView's PRIMARY player-band markers: the offset card-stack of settlement-stage tokens / expedition flag-discs, the faction nameplate banner (+ its reused StyleBoxFlat), the name PILL and its overlap cull, the food-days dot, the travel/task arrow, and the ×N over-cap count pill. `_view: MapView` back-ref; `draw_primary_bands()` called during MapView's `_draw`. `_name_pill_rects` measures a nameplate ONCE and three readers spend that measurement: the cull (`_label_rects`), the draw pass (`_label_grants`), and `name_pill_offset(tile)` — the same FOOTPRINT rect expressed relative to the token centre, which the name-pill probes read (`map-markers.md`). Pixel-identical to the old inlined code (verified via `map_preview` byte-diff) |
| `ui/SecondaryMarkerRenderer.gd` | Owns MapView's SECONDARY markers (herds / food sites / discovered sites / harvest+scout overlays) + the per-frame edge-slot assignment (`compute_slots`) and `+N` overflow chip. Owns only the per-frame slot maps; all draw commands + shared primitives + marker source arrays stay on MapView via the `_view` back-ref. Pixel-identical to the old inlined code (verified via `map_preview` byte-diff) |
| `ui/TerrainRenderer.gd` | Owns MapView's TERRAIN raster/shader subsystem: the Approach-B per-pixel biome-blend shader (the whole-map `TerrainBlendQuad` child + its `ShaderMaterial` + the seven per-hex splatmap textures it is fed — id / vis / elev / river-edge / river-channel / navigable-underlying / road), the blend-OFF per-hex texture cache, the blend-class + canopy/peak code maps, and the `T`-key texture toggle (MapView keeps thin `get_terrain_textures_enabled` / `enable_terrain_textures` pass-throughs for the Inspector/HUD; `CachedMapRenderer` reads the cache via `hex_texture_for`). **All nine tuning-const families live here** (`EDGE_BLEND_*` / `WATER_BLEND_*` / `SHORE_*` / `CANOPY_*` / `PEAK_*` / `RIVER_*` / `ROAD_*` / `BASE_DEFAULT_TEXTURE_SCALE`); `EDGE_BLEND_MIN_RADIUS` + `FOW_EXPLORED/VISIBLE_THRESHOLD` are `const X = MapView.Y` aliases, so each has exactly one definition. `_view: MapView` back-ref — every draw command plus the shared geometry/colour/visibility/river primitives stay on MapView. Pixel-identical to the old inlined code, **verified by byte-diff**: an extracted run matched a pre-extraction run on all 286 `map_preview` + `blend_probe` frames (the 4 `map_band_*` frames that vary run-to-run do so identically before and after — the `map_preview` window-maximize race, not this change) |
| `ui/BandOverlayRenderer.gd` | Owns MapView's SELECTED-BAND / SELECTED-HERD overlay family: the two range borders (`FORAGE`/`SCOUT_RANGE_OUTLINE*` — a caravan's only threshold is `band_work_range`, so there is no hunt ring) + worked-forage fills + hunted-herd rings/links, the dashed-amber optimistic PENDING overlay (`LABOR_PENDING_*`), the travel-destination line + reticle (`TRAVEL_DEST_*`), the selected herd's graze-range ring (`HERD_RANGE_*`), the corralled herd's pen footprint (`PEN_FOOTPRINT_*`), the deferred per-source BADGE batch (the `⚒N` plate, its rung glyph and the build ARC on the ring), and **THE SELECTED BAND'S SOURCE ROWS** — `compute_source_rows`, the one model behind the work overlay (outline arcs, attention marks, token ring, the work bar's chips; see the `WorkBar` / `WorkTrailsLayer` rows below), plus `draw_work_outlines` and the token ring. **Every one of those const families moved here** — each was measured to have no executable reference outside the family, so none needed a `const X = MapView.Y` alias (unlike `TerrainRenderer`); `ICON_MIN_DETAIL_RADIUS` is read as `_view.ICON_MIN_DETAIL_RADIUS`, the `SecondaryMarkerRenderer` idiom. `_view: MapView` back-ref — every draw command plus the shared geometry/hex/glyph/pill primitives (`_hex_center` / `_hex_points` / `_fill_hex` / `_outline_hex` / `_hex_distance` / `_band_effective_col` / `_wrapped_col_delta` / `_is_tile_visible` / `_herd_by_id` / `_draw_marker_glyph` / `_draw_reticle`) and the unit/herd/selection state stay on MapView. It owns only this family's own state: the pushed `_labor_pending` map, the per-frame `_deferred_source_badges` batch, and the per-frame row model (`_source_rows` / `_selected_band_center` / `_selected_band_tile` / `_source_total_text`). **FOUR entry points, and their ORDER in `_draw` is the contract**: `draw_band_work_highlights` / `draw_herd_range_highlights` / `draw_pen_footprint_highlight` first (over the tile tints, under the markers), then **`flush_yield_labels` LAST** — after markers, rings, links, pending overlays and targeting, because those layers used to paint over the plates. **THE BADGE LIFECYCLE IS WHOLLY INSIDE THIS FILE**: `draw_worked_source_marks` CLEARS the batch and queues one entry per worked source — the one place a source's BUILD state is resolved (`SourceForecast.build_is_stalled`) — and `flush_yield_labels` renders it WITHOUT draining, so this frame's entries stay readable after the frame (`badge_rung` is how `map_preview` asks a plate what it says). **THE NAME OUTLIVED THE LABELS ON PURPOSE**: the per-source RATE PILLS this batch was built for went to the work overlay in issue #650 and took `_deferred_yield_labels`, `_draw_yield_label`, `_queue_yield_label` and the `show_yields` far-zoom LOD gate with them — the work bar is screen-space and needs no zoom gate, so ROWS are built at every zoom — but `MapView` reaches this seam by name, so the name stays. ⛔ **Do not re-add a pill collision / lift / stagger pass**; nothing here places anything relative to anything else (`overlay-channels.md` has both cures and why the second one failed). **MapView's own selection/hover outline is drawn AFTER all three of those passes** (and still before the markers, so a token reads on top): each stamps a per-tile `_outline_hex` across its ENTIRE disk — the worked-forage one at the selection line's own 3.0 width — so an outline drawn ahead of them is erased on every tile inside a graze / prey-sense / pen disk (issue #405). The selection border is the topmost tile border; punching a hole in a disk instead would misstate the sim's range. `map_preview`'s `map_pasture_herd_range` / `map_predator_prey_sense` / `map_pasture_pen_footprint` states each select an OFF-ANCHOR tile inside the disk, which is what puts that collision in a frame. **`set_labor_pending` stays PUBLIC ON MAPVIEW as a thin same-named pass-through** (it stores here, MapView owns the `queue_redraw`) — `Main.gd` wires the HUD's `labor_pending_changed` signal to it BY NAME via `has_method`/`Callable`, and `tools/map_preview.gd` calls it on the MapView at 13 fixture sites, so that seam cannot move. The EXTRACTION out of MapView was verified by byte-diff: an extracted run matched a pre-extraction run on all 56 `map_preview` frames — 0 differing (the harness is a strict bit-identity reference since PR #310 pinned its canvas and froze `Engine.time_scale`), plus 205 of 230 `blend_probe` frames; the 25 that moved are the `BANK_*` state, which **varies run-to-run on a clean tree too** — `blend_probe` does NOT freeze time and BANK is its only state carrying a `TIME`-scrolled navigable-river channel |
| `ui/AnnotationRenderer.gd` | Owns MapView's ANNOTATION family — the overlays that say something *about* the map rather than drawing the world: the Crisis overlay's annotations, the Terrain tab's "highlight all tiles of this type" tool, the per-faction order ROUTES, and the command-TARGETING overlay (valid-target glow / reticle / hover-ETA plate). **All four const families live here** (`TERRAIN_HIGHLIGHT_*` / `CRISIS_*` / `ROUTE_*` / `TARGETING_*`), each measured to have no executable reference outside the family; the one exception is `CRISIS_COLOR`, which MapView's `OVERLAY_COLORS` table also reads, so it is a `const CRISIS_COLOR := MapView.CRISIS_COLOR` alias — one definition, two readers. **The fifth family, `TRADE_*`, went with the trade-link overlay** — `draw_trade_overlay`, the three trade-overlay fields, the three reflective seams and the `trade_links` ingest, all removed because the sim publishes no link network (`overlay-channels.md` → "RETIRED", `docs/plan_contact_and_logistics.md`); issue #232's route-network overlay is what replaces it. It owns this family's own state (`_terrain_highlight_id`, `_crisis_annotations`, `_routes`, `_targeting` + its pulse clock); every draw command plus the shared primitives (`_hex_center` / `_hex_points` / `_hex_center_wrapped` / `_unwrapped_path_points` / `_draw_label` / `_draw_reticle` / `_hex_distance` / `_wrapped_col_delta` / `_get_adjusted_viewport_size`) and the world state it reads (`units` / `herds` / `terrain_overlay` / `tile_lookup` / `faction_color` / `active_overlay_key` / `_hovered_tile`) stay on MapView via the `_view` back-ref. **The is-this-mine test is NOT one of them and no longer lives on MapView at all**: `HudConst.is_player_unit(unit)` is a `class_name` static this file calls directly, and it fails closed — a unit dict with no `faction` key is not the player's, because faction 0 is. **THE `ROAD_*` FAMILY THAT USED TO SIT BESIDE `ROUTE_*` IS GONE FROM THIS FILE, AND THE TWO WERE NEVER THE SAME THING** — `ROUTE_*` draws ORDER PATHS, coloured by faction, which vanish with the order; the ROADS IN THE GROUND (arc #532) are world objects coloured by rung, and they are now painted by `terrain_blend.gdshader`'s road pass off a per-hex `road_map` splatmap, because a road is infrastructure IN the ground rather than ink laid over it. `draw_road_network` / `_draw_road` / `_road_rung_opacity` / `_road_rung_width` / `_road_tile_known` and the `ROAD_OPACITY_*` / `ROAD_WIDTH_*` / `ROAD_AT_RISK_*` / `ROAD_TILE_RADIUS_FACTOR` consts went with it. **Do not re-add a road draw here, and do not rename `ROUTE_*` into road vocabulary**; the whole arc is `.claude/rules/client/roads.md`'s. **TWO PUBLIC SEAMS KEEP SAME-NAMED PASS-THROUGHS ON MAPVIEW** because both are reached REFLECTIVELY — a rename would not error, it would silently do nothing: `set_targeting` (Main.gd connects the HUD signal by name via `has_method`/`Callable`) and `set_terrain_highlight` (TerrainPanel.gd via `has_method`/`call`). The pass-throughs store here and MapView owns the `queue_redraw` (the `set_labor_pending` idiom); `set_terrain_highlight` returns a bool so its CONDITIONAL redraw survives the move. `_targeting_time` is advanced from MapView's `_process` via `advance_targeting_time`, still gated on `is_targeting_active()`. Pixel-identical to the old inlined code, **verified by byte-diff**: an extracted run matched a pre-extraction run on **all 60 `map_preview` frames and all 230 `blend_probe` frames — 0 differing** — and, crucially, four of those `map_preview` frames were **added first** (`map_trade_overlay` / `map_crisis_annotations` / `map_terrain_highlight` / `map_routes`), because before them this family had NO pixel coverage at all and the byte-diff would have proved nothing about it. `map_trade_overlay` has since gone with the overlay it covered; the other three stand |
| `ui/ExchangeNetworkRenderer.gd` | Owns the player's **exchange network** — the `trade_network` map layer (`MapToggles`, drawn only while `ClientSettings.is_map_toggle_on` says so), called from MapView's `_draw` just under the band markers. Replaced MapView's `_draw_supply_links` chain. Stateless: `collect_marks()` answers the frame's links / arrows / rings by BAND ID (what `map_preview` asserts on) and `draw_network` draws them. See "The exchange network" below |
| `ui/WorkBar.gd` | **The selected band's work bar** — a `Control` on its own `CanvasLayer` (`LAYER_INDEX` 100: above the map's `Node2D` at 0, below every docked HUD surface, 101 … 105), made and owned by `MapView` in `_ready`. Bottom-centre inside `MapView.unreserved_screen_rect()`, raised `BOTTOM_CLEARANCE` off the bottom edge for the build stamp; `place()` spends fixed chip widths so the rect is known the frame it is asked for. Left: the band's stage icon, name and total hands. One chip per kind of work (icon, hands, a staffed bar of hands against wanted, the main income per turn; build says `N builds`; craft, roads and scouting state no rate), then the eye. Chip hover / click and the eye are signals (`kind_hovered`, `kind_unhovered`, `kind_pressed`, `eye_held`) that `MapView` turns into the highlight, the pin and the hidden overlay. **It derives nothing**: every figure is `WorkOverlayModel.build_kinds`' and its width grows with the number of kinds, never of sites. See `overlay-channels.md` → "THE SELECTED BAND'S WORK OVERLAY" |
| `ui/WorkTradeModel.gd` | **The selected band's trade model** (all-static): local-exchange links to visible supply-link partners (`pooling_links`), per-good net and direction, trade parties' trails and cargo, the Trade chip's kind row and hover sentence, and the hex card's Trade rows. Derives no per-link amount. `WorkTrailsLayer` draws it; `HexCardRows._trade_rows` reads `card_rows` through the hover payload's `trade_rows` |
| `ui/WorkTrailsLayer.gd` | **The animated half of the work overlay** — a child `Node2D` of `MapView` with its own `_draw` and `_process`: the trails from each worked hex to the camp, the goods dots on them, the pulsing attention marks. `MapView._draw` pushes rows / camp / radius into `set_state` on each of its redraws; the layer requests redraws of itself only while a band is selected, the overlay is not hidden and there is a trail, and turns its own `_process` off otherwise, so `MapView._draw` never runs per frame for it. Draws above the markers (drawn after its parent) |
| `ui/WorkOverlayModel.gd` | All-`static` aggregation behind the ring and the bar: `build_kinds(band, rows)` (food, one kind per extract material, craft, build, roads, scouting, idle — a kind only where it has hands, warriors excluded), the row-key names, and the kind / account colour and icon lookups |
| `ui/hud/hud_work_trails_vocab.gd` | The overlay's copy: kind labels, the chip and tooltip formats, the attention mark's sentences, the eye's tooltip |
| `ui/HexCard.gd` | **The hex card** — the hover card that replaced the plain tooltip in every mode (`docs/plan_work_trails.md` §3). A `PanelContainer` made by `Hud` (`hex_card`), `MOUSE_FILTER_IGNORE`, filled by `show_model(model)` and placed by `place(hex_rect, viewport_size, avoid)`: right of the hovered hex, flipped left past the screen edge, clamped on screen and moved clear of the work bar's rect. **It measures again after its containers sort** (`place` queues one deferred re-measure, plus any later `minimum_size_changed`): the tag row is an `HFlowContainer`, which reports its height only after its first sort, and Godot grows a too-small Control only when its minimum CHANGES, so two same-height cards in a row left the second one a tag row short. The fill is `PANEL_SOLID` at `FILL_ALPHA` (0.82): the map shows through a little, and it stays more solid than the map's own labels (0.65) because it carries text. Header (terrain, dim coords), tag pills, then one row per thing: icon, name, right figure, thin bar, a second line (the state word in its colour, then the dim sub text). Text never wraps; the sub line ellipses and the model keeps it whole as `sub_full`. `text_dump()` is what harnesses read in place of the old tooltip's Label. Same trigger as before (`tile_hovered` → `Hud.show_tooltip`) and still hidden by `_suppress_tooltip_over_ui` |
| `ui/hud/HexCardRows.gd` | Stateless row producer, `build(info, band_labor) -> model`. Reads the fog-filtered hover info, so it shows only what the fog already leaves. **ONE ROW PER SOURCE**: a herd, the patch and each working that a band works take that source's work rows into their own row (`_claim` / `_apply_work`) — the name and icon stay the source's, the crew (`N of M <crew noun>`, summed over the bands on it) becomes the figure — and stays the figure while a build is in flight: staffed builders add `N builders` to the second line, counted once for the source (`builders_staffed` is the source's, repeated on every band's row), and only a row with no work crew at all (a pure build site) shows `N of M builders` as its figure and the staffing bar, the attention state the state, and the source's own figure (its stock) moves to the front of the second line, before its regrowth, a build's `<build> N% built` and the selected band's rates. A hunt row is matched to its herd by `WorkOverlayModel.ROW_KEY` (`SecondaryMarkerRenderer.herd_key`), so two herds of one species never swap crews; a forage row to the patch; an extract row by material. Only a work row whose source has no row of its own on the hex is drawn as a work row. **Every figure states its unit**: a herd is `128 head` (its display name via `SourceForecast.herd_display_name`, never the raw id), a working `40 stone left`, a work row `3 of 3 hunters` (the HUD's own crew nouns: hunters, harvesters, the branch's foresters or diggers, builders for a build), a forage patch NO figure (its bar and hover only), and **a patch row only on ground `DetailFormat.tile_is_workable` admits** — the TILE panel's own `No forage` test, so the card never calls a plant patch on a non-site hex `Forage`. **No state words**: an enclosed herd, a cultivated patch or a field wears its rung's icon (`HudSprites.for_policy`) right after the name; a wild one wears none. A renewing deposit below capacity shows its regrowth in the dim second line (`+5.2 a turn`, the sim's sampled curve at the current stock, else the logistic of the published rate); none at capacity or where it does not renew. Hover text rides each row as `tip` (the card takes no pointer, so #1031 draws it). **A work row's rates line shows only when that job's band IS the selected band**; a build row is named `Building <rung>` and says `N% built` either way. Band tags are the stage icon and the name alone. A remembered hex gets a `last seen` tag and land rows only. Every row carries an empty `action` dict for #1031  **STORES, A SACRED SITE AND A WONDER ARE ROWS TOO** (`_place_rows`, right after the band rows, before any source claims a work row): each store the map draws (`LivingLandLayer.store_places()`, in `info[INFO_STORES]`) with the store's own mark and name (`HudStorageVocab`), `N / M stored` and a fill bar read off its `tile_improvements` row (no figure and no bar where the sim publishes no contents, or on remembered ground), or `N% built` with progress as the bar when going up, taking that build's work row (crew included) into its own; the sacred site (`MapView.sacred_places()`, `Monument` where a `belief:monument` rung stands) and a wonder by `site_name`. Remembered ground names them without a figure, and an unexplored hex lists none. |
| `ui/hud/hud_hex_card_vocab.gd` | The card's copy and model keys: the row / tag / model key names, the three payload keys `MapView` adds to the hover info (`work_rows`, `hex_screen_rect`, `card_avoid_rect`), and the words |
## A marker's NAME comes from the sim, and `_rebuild_unit_markers` counts nothing

`marker["id"]` — what the Occupants drawer titles itself with and what the selection card's roster row
reads — is `HudFormat.band_name(entry)`, the client's one band-naming rule. It used to be a counter
this loop kept over the RAW `populations` array (parties included), plus a dedup loop that bumped the
counter on a collision, while `HudFormat` numbered the expedition-FILTERED roster; one live party was
enough to make the map and the Assign Hunters picker call one band two different things. Names are
unique within a faction by construction and a band's own party is told apart by the `(Scout)` suffix
`band_name` appends, so there is nothing left to count and no collision to dedup.

The `entry.get("label", "")` this replaced read a key the wire has never sent, so it always missed;
`nearest_unit_label` reads the stamped `id` for the same reason. The full rationale is in
`hud-modules.md` → "One band, one name".

## Select-then-cycle — one hex, one ring of SUBJECTS

Re-clicking the already-selected hex advances the selection through **everything the tile panel
lists**: every band, every army (one stop per PEOPLE on the hex), every herd, and the LAND.
`_selection_cycle_on_tile` **is** that ring — `_occupants_on_tile` (every `_units_on_tile` entry,
then every `_armies_on_tile` entry, then every `_herds_on_tile` entry, each tagged `{kind, data}` via
`OCCUPANT_KEY_*` / `OCCUPANT_KIND_*`) with `LAND_CYCLE_ENTRY` appended. So a hex with one animal
toggles herd ↔ land, a hex with only a sighted army toggles army ↔ land, a hex with one band, one
army and a herd runs band → army → herd → land → band, and no row of the panel is unreachable from
the map.

**An army is the fourth occupant kind (`OCCUPANT_KIND_ARMY`, equal to `HudSelectionState.SUBJECT_ARMY`), and
there is ONE per people on the hex.** `_armies_on_tile` returns deep copies of
`ArmyTree.armies_on_tile(army_units, sighted_armies, x, y)` — `units_on_tile` grouped: all my placed units there are one
row (named after their lowest common ancestor in the order of battle, or `N units` when that is the people's box), and
the sighted armies group by faction into one `<people> army` row with the summed size. The same static feeds the tile
panel, so membership is one rule with no fog gate of its own. An army's identity is `ArmyTree.occupant_key(row)`:
`"own"` or `"other:<faction>"`. MapView holds it as `selected_army_key`, mutually exclusive with `selected_unit_id` /
`selected_herd_id` (all three empty = the land). The army stop emits `army_selected(row)` → `Main` →
`Hud.show_army_selection` → `SelectionCardController.apply_army_row`, which does what a panel row click does: mine
lights `SUBJECT_ARMY` with a short own card (`HudArmyVocab.own_card_lines`: Army, Soldiers, Units when more than one, Status when shared; no Attack) and opens the order of battle on the row's unit; another people's lights the read-only card for its first
sighted unit. It does not echo `roster_occupant_selected` back; a panel row click emits it with the `army` kind so the
ring re-anchors. `ui_preview`'s `tile_panel` chapter walks every selectable `_subject_row_descriptors` kind through an
explicit table and fails on an unmapped kind.

**A march party is not a band.** A population row with `is_expedition` and `expedition_mission == "attack"` (the party
a Squad march or a militia war party becomes) is dropped at `_units_on_tile`, so the Bands roster, the ring and the
band hit test all agree; its soldiers are counted once, in the army row. The map draws no
band token or flag for it (`BandMarkerRenderer.draw_primary_bands` skips it); its unit symbol is the only mark, and clicking
that hex selects the army row (or land), not an expedition card.

**Order: bands, then armies, then herds, then LAND last.** Bands-first is the older half of the contract — a
band still wins the first click on a shared hex — and putting the land at the END is what keeps the
FIRST click on a fresh hex landing on the top occupant, which is also the HUD's own fresh-hex
precedence (`SelectionCardController._resolve_auto_selected_subject`: first unit → a lone army row →
first herd → land). Composing the occupant half out of the two existing helpers rather than re-matching
coordinates is what makes **both fog gates** (a foreign band under fog via `_unit_hidden_by_fog`, a
herd on an unseen hex via `_is_tile_visible`) hold here by construction — which is also why
`_occupants_on_tile` stays occupant-ONLY and the land joins one level up, in the function whose name
says "cycle": the land is not an occupant and is not fog-gated the same way.

**The land joins only when the hex has an occupant, so the EMPTY hex is untouched.** A bare hex
yields an EMPTY cycle, exactly as before, and the click falls through `_handle_entity_selection`'s
clear branch to `selection_cleared` → `Hud.clear_selection`. A one-member `[land]` cycle would have
retired that path; `ui_preview`'s `tile_panel_deselect_keeps_tile` guards it.

The ring is the cycle because a band-only cycle made herds unreachable. `_handle_entity_selection`
used to take `herds_here[0]`, and only when the hex held no units at all: a multi-herd hex always
opened on the same herd, and a herd sharing a hex with any band could not be selected from the map
at any number of clicks (issue #429).

### ⛔ A JUMP TO THE SELECTED HEX IS NOT A RE-CLICK

`focus_and_select_tile` — the target of `HudLayer.alert_focus_requested` — selects a hex "as if it
were clicked", and a click on the ALREADY-SELECTED hex advances the cycle. So it skips the click when
the hex is already `selected_tile` and only centres it. Every band verb reaches it:
`BandPanelController.dispatch_verb` → `_select_band_on_map` jumps to the band's own hex, which is the
hex the player selected to see the band at all. The cycle moved the selection to the LAND,
`note_selection_occupant` closed the verb the press had just opened, and Split, Scout and Trade
all did nothing. Guarded live by `live_seat_probe` (`harness-live-seat.md`), which reaches Split
through a hex click and a pushed press.

### ⛔ RETIRED — THE DOUBLE-CLICK QUICK-HUNT. INSPECTING MUST NOT MUTATE STATE

Double-clicking a herd on the map assigned the player band's **entire idle pool** to hunt it —
`MapView.herd_quick_hunt_requested` → `Main._on_map_herd_quick_hunt` → `Hud.quick_assign_hunters`,
*"a convenience that assigns the player band's idle workers to hunt this herd (Early-Game Labor slice
3b)"*. All four pieces are gone.

**It fired on the INSPECT gesture.** A double-click on a herd is how a player looks at one, and the
same gesture committed a labor order — no confirmation, no undo, no dialog. Reported from play by
Ray, who kept triggering it, assumed he had misclicked something, and only found it after the fact.

**And what it committed was unbounded.** It sent `idle_workers` and read no crew ceiling at all, so
it would put fifteen hunters on a herd whose `max_useful_workers` the compose sheet states as three
one line below — the very number the board's `+` gate and every stepper in the client are struck at.

**The click on the line above stays, and that is the whole fix**: `handle_hex_click` runs as it
always did, so a double-click is now two selecting clicks (the select-then-cycle ring above). Nothing
reads `InputEventMouseButton.double_click` in this file any more. **The compose sheet is the assign
path**, and was throughout — it has the stepper, the cap, the kit picker and a commit button.

**What survived, and why each is a separate call from removing the gesture:**

- **`_herd_at_point`** — the fog-gated pointer hit-test, now CALLER-LESS. It is the twin of
  `_unit_at_point` and its fog gate is one of the three `herd-readouts.md` records as load-bearing,
  so it is left standing with its doc corrected rather than deleted along with its one user.
- **`HudBandLaborState.improvement_for_hunt`** — written for this shortcut (issue #442: a quick-hunt
  had to keep the pen the band was already building), and NOT caller-less: the herd compose sheet
  seeds and re-seeds through it (`DrawerComposeController`'s `composed_improvement`).
- **`Hud._resolve_assign_band`** — unaffected; targeting, move-band and both compose paths resolve
  the acting band through it.
- **The untailed `assign_labor` wire line.** The quick-hunt was `command_guard`'s driver for the form
  that names no kit, and deleting it naively would have taken that parser coverage with it, silently.
  `_drive_assign_labor` emits the same line through `Hud._emit_assign_labor` at
  `KitRoster.NO_KIT_ID` instead — **not** through a compose sheet at the job default, which is the
  other route to an untailed line and which `_record` refuses outright as a fixture error (*"the
  token is legitimately omitted and the assertion could never fail"*). `cargo xtask command-guard`
  still parses both forms: `assign_labor 0 71204 hunt game_deer_07 0.5 2` and its
  `… kit none` twin.

### A map-driven LAND pick must reach the HUD as a DELIBERATE choice

The land stop needs a signal of its own, and this is the reason. `_handle_entity_selection`'s land
branch clears `selected_unit_id` / `selected_herd_id` and emits neither `unit_selected` nor
`herd_selected` — there is no occupant — so on its own the HUD would see the same two empty occupant
dicts a fresh hex shows it, and `_resolve_auto_selected_subject` would auto-pick the first band
straight back through `roster_occupant_selected` → `Main` → `select_occupant`. The land stop would be
invisible. **This is the inverse of the herd case**, where a non-empty occupant dict suppresses the
auto-pick with no help from anyone.

So the branch emits **`land_selected`**, MapView's fourth map→HUD selection signal, wired in
`Main.gd` beside `unit_selected` / `herd_selected` / `selection_cleared` and relayed to
`Hud.show_land_selection` — the third `show_*` entry point, twin of `show_unit_selection` /
`show_herd_selection`. It carries **no payload**: the `_emit_tile_selection` one call earlier in the
same click already handed the HUD this hex's `tile_info`, which is the whole of the land subject
(the guarantee `selection_cleared` leans on too). `show_land_selection` goes through
`SelectionCardController.select_land_subject` — the same `note_choice_tile` + `select_land` pair the
panel's land ROW click uses — which is the load-bearing part: the recorded choice tile is what tells
the auto-pick a decided hex from a fresh one, both on that render and on every later
`reapply_selection("tile", …)`. `ui_preview`'s `tile_panel_occupant_cycle` asserts the land stop
both at the click and after a `refresh_selection_payload` → `reapply_selection` round trip, and 4 of
its assertions fail when `show_land_selection` drops down to a bare `select_land()`.

**The advance is derived from the SELECTED SUBJECT'S IDENTITY, not from the stored index.**
`_selected_cycle_index` finds `selected_unit_id` / `selected_herd_id` in the ring and the click takes
the next entry, falling back to `cycle_index` only when nothing on the hex is selected. That keeps
the map click coherent with a panel roster-row click (pick Wildlife row 3 in the panel, re-click the
hex, get row 4) and survives the occupant array reordering between snapshots. **Neither id set means
the LAND is the selection** — it is the state `select_occupant("land")` and the land branch both
leave behind — and since the only caller sits inside `handle_hex_click`'s `== selected_tile` guard,
that state names the land stop of THIS hex. Answering the land's own index is what makes the next
click advance OFF the land to the first occupant instead of restarting from `cycle_index`.

**`cycle_index` is written by `_handle_entity_selection` from a PARAMETER, never read back out of
the member mid-click.** `handle_hex_click` computes the next index into a LOCAL, because the
`_emit_tile_selection` that runs between the computation and the selection re-enters
`select_occupant` synchronously — `tile_selected` → `Hud.show_tile_selection` →
`SelectionCardController.render` → the fresh-hex auto-pick → `roster_occupant_selected` → `Main` →
`MapView.select_occupant` — which rewrites `cycle_index` to the FIRST occupant. Reading the member
after that re-entrancy pins every re-click on the top of the stack; `ui_preview`'s
`tile_panel_occupant_cycle` fails on exactly that mutation.

**The click builds the ring ONCE and passes it down.** `handle_hex_click` calls
`_selection_cycle_on_tile` and hands the resulting array to `_handle_entity_selection` alongside the
index, so the index is applied to the very list it was computed against rather than to a rebuild
that merely happens to match, and each occupant is deep-copied once per click instead of twice.
Those copies are also why the selected entry's `data` becomes the emitted payload **uncopied**:
`_units_on_tile`/`_herds_on_tile` already handed back private deep copies, and the ring is a
click-local temporary, so stamping `tile_info` onto one mutates nothing the decoder holds (the
"never write into a held snapshot sub-tree" rule of `turn-profiling.md` is satisfied by that first
copy). `LAND_CYCLE_ENTRY` is the one entry that carries no data and is never stamped — a `const`
Dictionary, hence read-only, so it cannot be.

`cycle_index` remains the stored per-world state (cleared with the selection triplet — see
`../core_sim/world-handoff.md`), and `select_occupant` keeps it in sync for ALL THREE kinds through
`_occupant_cycle_index`, so a roster herd click leaves it pointing at that herd and a panel land-row
click at the land — from where the next map click continues to the top of the ring. The land's own
lookups follow from its having no id: `_occupant_home_tile` answers `selected_tile` (the land IS that
hex) and `_occupant_matches` tests the kind alone (a hex holds exactly one land).

**The HUD's sticky-choice guard does not undo a map-driven cycle**, and needs no `note_choice_tile`
from this path: `_resolve_auto_selected_subject` only runs while both occupant dicts are empty, and
the click's `herd_selected` → `Hud.show_herd_selection` → `select_herd` lands after the auto-pick,
so the following snapshot's `refresh_selection_payload` answers `"herd"` and `reapply_selection`
restates it.

## THE SELECTION OUTLINE WRAPS — a single tile named by its DATA column must be stamped on the
## copy the viewport is over

`selected_tile` and `_hovered_tile` hold **data** columns: `_point_to_offset` posmods the pick into
`[0, grid_width)`. The terrain loop draws a different space — `logical_x` runs past both ends of the
grid and resolves its data through `posmod`, so on a wrapping map the hex under the cursor is
routinely a COPY of its column, a whole map width from where that column's canonical position sits.
An outline drawn from the raw `_hex_center` therefore lands off-frame, and the two spaces agree only
while the viewport happens not to straddle the seam.

**The symptom is not "the outline is in the wrong place" — it is a click that appears not to
register.** Everything else about the selection worked: the tile panel filled in, the roster listed
the hex's occupants, the cycle advanced. Only the white box was missing, on exactly the tiles the
seam had pushed into a wrapped copy — so it read as a flaky hit-test rather than a draw, and the
tiles it happened to on moved with the camera.

So `_draw_tile_selection_highlight` uses **`_outline_hex_wrapped`** (`_hex_center_wrapped`, the
marker idiom) for both outlines. **`_outline_hex` stays, and is still the right call for the range
disks**: `BandOverlayRenderer` resolves the ANCHOR's effective column once (`_band_effective_col`)
and walks its neighbourhood as `eff_col + delta`, so those columns are already in the drawn space —
wrapping each one again would snap every tile back toward the viewport centre independently and tear
a seam-crossing disk into two halves. The rule is which space the column is already in: a data
column wraps, a resolved or logical one does not.

Guarded by `map_preview`'s PNG-less `_assert_selection_outline_wraps` — see
`harness-map-probes.md`, which also says why it reads PIXELS rather than re-asking
`_hex_center_wrapped` the question the draw asks it.

## A CONNECTED PATH IS UNWRAPPED INTO ONE FRAME — it does not wrap point by point

The rule above governs a SINGLE tile. A path — a herd's migration trail, an order route, a multi-hop
crisis annotation — is the other case the same seam produces, and neither of the two idioms on this
page is the answer to it.
`_hex_center` alone draws a herd that has just stepped over the seam as a segment between data
columns `15` and `0`: **one line the full width of the map, at nearly constant row**, over unexplored
ground, which is what it looks like on screen and why it reads as a terrain bug rather than an
overlay one. And `_hex_center_wrapped` per point is worse than useless here — it snaps every point
toward the viewport centre *independently*, tearing the path in half at exactly the seam it was
called to fix (the range-disk reasoning one section up, applied to a polyline).

**`_unwrapped_path_points(tiles, radius, origin)` is the third idiom, and connected geometry uses
it.** It resolves the LAST tile's effective column with `_band_effective_col` — the copy
`_hex_center_wrapped` puts a MARKER on, so a path's last tile lands where a marker on it would — then walks
backwards placing each earlier tile by `_wrapped_col_delta` off the frame already fixed. Every step
is then at most half a map width **by construction**, so a connected path needs none of the
`0.4 * last_map_size.x` skip the DISCONNECTED links carry (the exchange network, the migration arrow, the
band task arrow, the pending link): there is no artifact to skip. A path that genuinely circles the
world draws longer than one map width, which is the truth about it.

Its callers are the connected paths the client draws: `AnnotationRenderer._draw_route` and
`AnnotationRenderer.draw_crisis_annotations`' multi-hop branch. The defect was reported on a third
caller, the herd-trail breadcrumb, which is deleted (issue #215 — a herd's trail is now road rows,
`roads.md`); these two are the same defect in the same shape and were fixed with it rather than
because a frame showed them — the route half being latent (nothing publishes `orders`, so only
`map_routes`' fixture has ever fed it).

**Crisis annotations are the case that shows why the count picks the idiom.** That draw ingests a
path and then branches on its length, and the two branches want DIFFERENT helpers: a multi-hop
annotation is a path and takes this one, while a ONE-TILE annotation is a marker and takes
`_hex_center_wrapped` (the section above). Both were built from the raw `_hex_center`, and the
one-tile branch is the LIVE case — `core_sim/src/crisis.rs` publishes `vec![primary_coordinate()]`,
so every annotation a real map carries is one tile, and off the raw centre it draws a whole map width
off-frame. That is the "the overlay just isn't there" symptom, not a misplaced line, which is why it
survived beside a reported one.

**On a NON-wrapping map the walk is an identity**, and so is `_hex_center_wrapped`:
`_band_effective_col` returns the column and `_wrapped_col_delta` the raw difference, so every point
lands where `_hex_center` put it. Measured — the whole `map_preview` set came back **72/72
byte-identical** across the change, every wrapping fixture in it being one that none of these three
draws appears on. **Which is also the limit of what a frame proves here**: `map_crisis_annotations`
and `map_routes` are non-wrapping fixtures, so they show the refactor changed nothing and cannot show
the seam behaviour at all. The seam probe that had pixels behind it drove the herd-trail
breadcrumb and went with it, so no seam claim about this helper has pixels behind it.

## A SWIPE PANS OR ZOOMS BY A SETTING, AND OPTION DOES THE OTHER

macOS reports a Magic Mouse swipe and a two-finger trackpad swipe as the same `InputEventPanGesture`,
so the map cannot tell the devices apart, and a Magic Mouse has neither a wheel nor a pinch. What a
swipe does is therefore the player's choice: `ClientSettings.swipe_zooms` (`[map] swipe_zooms`, default
false = pan), picked in the Options pane's **Swipe** row. Option (`alt_pressed`) does whichever
one the setting did not choose, so both are always reachable. The one test is
`ClientSettings.swipe_zooms_now(gesture)`, and the order of battle's chart (`ArmyChart`) asks it too.

A zooming swipe reads only the vertical part, zooms at the cursor, follows the wheel's direction
(`delta.y` is negative where the wheel would report up) and is scaled by the zoom-speed slider.
`SWIPE_ZOOM_STEP` is per unit of gesture delta, and Godot multiplies macOS scroll points by 0.03 before
they arrive, so one unit is about 33 points of finger travel. `map_preview`'s `_assert_swipe` drives all
four combinations, and the `order_of_battle` chapter of `ui_preview` does the same for the chart.

## A POINTER-DRIVEN NAVIGATION INPUT IS DECLINED WHERE A CONTROL CLAIMS THE PIXEL

**The GUI pass stops a press for the map and stops a scroll for nobody.** Measured in Godot 4.7 by
pushing each event over a `MOUSE_FILTER_STOP` card through `Viewport.push_input`, with a sniffer on
the `_unhandled_input` chain:

| event | over a STOP control | over a PASS control | over open canvas |
|---|---|---|---|
| left press | **consumed** by the GUI pass | survives | survives |
| `InputEventPanGesture` | survives | survives | survives |
| `InputEventMagnifyGesture` | survives | survives | survives |
| wheel button | survives | survives | survives |

So a `STOP` card is a wall to a click and a window to a scroll, and `MapView._unhandled_input` acted
on all three of the survivors — which is why a two-finger scroll over the Production overlay
panned the map underneath it. **On macOS a trackpad or Magic Mouse scroll arrives as a PAN GESTURE,
not a wheel button**, which is why the reported symptom was a pan rather than a zoom.

**`MapView` therefore declines them itself, once, for every surface in the client.** This is not a
per-panel fix: the Telling panel, the compose sheet, the band dock and the Inspector all sit on the
same routing, so a guard written in a panel would be the same guard written five times and missed on
the sixth. `_is_pointer_navigation_input` names the three kinds; `_pointer_claimed_by_ui` decides.

**THE CLAIM TEST IS `MOUSE_FILTER_STOP`, WALKED UP THE ANCESTORS.** `STOP` is the contract this
client already states for presses — `band-city-panel.md`'s `PanelRoot` autopsy: every pixel a `STOP`
control claims is a pixel of dead map — and **a `PASS` control does not claim its pixel**, so it must
not block the map, several HUD containers being `PASS` over visually empty space. The walk is what
makes the leaf reading agree with Godot's own `Viewport::_gui_call_input`: `gui_get_hovered_control`
answers the INNERMOST pickable control, which inside a card is routinely a `PASS` row, and a
**`PASS` child of a `STOP` panel really does have its press eaten by that ancestor** (measured). A
leaf-only test would therefore declare most of a card's own surface unclaimed. The walk stops at the
first `STOP`, at a `top_level` node, or where the chain leaves `Control`s — which is what keeps a
full-screen `MOUSE_FILTER_IGNORE` root, `PanelRoot` being one, out of it entirely.

**`gui_get_hovered_control()` answers `null` over open map**, confirmed rather than assumed: it is
exactly the property `PanelRoot`'s retirement bought, and a full-screen catcher would make the whole
map dead to navigation rather than to clicks alone.

**THE MAP ONLY DECLINES; IT DOES NOT CONSUME.** The guard `return`s without `_mark_input_handled`, so
whatever the pointer is really over stays free to answer. That is what a live `ScrollContainer`
does — and it is also why the fix is not redundant with it: **a container only accepts a pan gesture
it can actually act on**, so the moment the ledger reaches its floor the gesture falls straight
through again. That is the state a player is in when they keep scrolling at the bottom of a list.

**Guarded by EFFECT, never off a `mouse_filter`** — the `band_panel_preview` idiom. The state is
`ui_preview`'s crafting chapter (`harness-ui-preview.md` → "A scroll over the card must not also
drive the map"): every claim is a pairing, since a one-sided one passes on a map that has stopped
answering gestures altogether.

## `_tile_info_at`'s forage-patch cross-ref is a WIRING, and it is guarded

The patch block in `_tile_info_at` copies the `forage_patches` row across key by key from an explicit
list, `patch_`-prefixing each one, and every forage compose sheet reads its source out of that
`tile_info` and nowhere else. **A key the decoder emits but this block omits is silently absent on the
plant web** — no error, no zero to notice — and it has shipped that way five times
(`perWorkerBiomass`/`regrowthSamples`, then `materialPerBiomass`/`perWorkerMaterial`, then a
per-site builders kit that crossed onto no `tile_info` for a release while the compose sheet read it
there and there only, so every forage build quoted no kit at all, and then the
material-half-of-upkeep arc's SEVEN at once — see `harness-headless-guards.md`). Adding a
`ForagePatchState` field is therefore **two edits here**: the copy line, and an entry in
`FOW_DISCOVERED_HIDDEN_KEYS` under the one rule the whole patch payload follows.

**`patch_current_rung` is the worked example of the fog half.** The wire's `currentRung` states the
rung a patch STANDS on (`plant:tended`, `plant:farm`) — which is exactly the ladder position
`patch_is_cultivated` / `patch_is_field` are redacted to hide, and the same reading
`patch_carrying_capacity` was added to that list to withhold. A cross-ref line without the redaction
entry re-opens that leak in one token, on a hex the player cannot currently see.

`tools/patch_crossref_guard.gd` enforces both as a partition over this block's own output, so an
omission fails at the wiring rather than in a panel. **Why the copy exists at all, and why no preview
frame can see it break, are one home over in `.claude/rules/client/labor-ui.md`** → "THE PATCH'S
FORECAST FIELDS REACH THE SHEET THROUGH `tile_info`"; do not restate them here.

## THE TEMPERATURE CHANNEL'S LETHAL PASS IS A DRAW PASS, NOT A `_tile_color` BRANCH (issue #614)

`_tile_color` hands back **one `Color` per hex**. Neither of the marks that say *this ground kills* is
expressible as a hex tint — a hatch is a set of lines inside the hex, a contour is one of its EDGES —
so `_draw_temperature_lethality` is a draw pass. Folding either into the fill would also put
lethality back into the COLOUR, which is the reading the channel's whole treatment exists to keep
apart from temperature (`overlay-channels.md` has the why).

**It lives in the live `_draw`, above the terrain block and ahead of every annotation.** That is
load-bearing: the base terrain reaches the screen by THREE paths — the blend shader's quad, the
cached `SubViewport`, and `_draw_terrain_direct` — so a pass written inside the direct path would
simply be absent on the other two. Drawn where it is, it sits over the fill and under the markers
whichever path painted the ground.

Both marks are geometry rules worth keeping:

- **The hatch is clipped to the hex's INSCRIBED CIRCLE, not to the hexagon.** Three parallel 45°
  chords, each a single square root; the incircle is contained in the hex so a chord can never spill
  into a neighbour, and at hex scale the two clips are indistinguishable. A polygon intersection here
  would buy nothing and cost per-hex work inside `_draw`.
- **The contour is drawn PER HEX, not traced as a path.** Each lethal hex draws its own edge `i`
  wherever the neighbour across it is not lethal, so interior edges are simply skipped and what
  remains is the boundary of the lethal region — no ordering, no joins, no path assembly. Edge `i`
  runs from corner `i` to corner `i+1` (`_hex_points`, corners at 30° + 60°·i), so its outward normal
  is at 60° + 60°·i; `TEMPERATURE_EDGE_NEIGHBORS` is the AXIAL step across each edge in that same
  order, and getting that table out of step is the one way this pass draws a plausible-looking wrong
  answer. An edge at the top or bottom of the world has no neighbour and IS drawn — the region ends
  there.

**The zoom gate is the hatch's alone.** Below `TEMPERATURE_HATCH_MIN_RADIUS` three chords inside a
hex collapse into a smear that reads as a solid tint — colour carrying lethality again — so the hatch
drops out and the CONTOUR carries the reading at map scale. Sibling of `ICON_MIN_DETAIL_RADIUS` and
set a little lower, a chord being cheaper to read than a glyph. `map_preview`'s far-zoom state asserts
its own premise (that the grid really does fit below the gate) before asserting the suppression, so a
fixture that stopped being big enough fails loudly instead of quietly proving nothing.

The pass walks the caller's visible col/row span — the one `_draw` already computed for the terrain —
so it costs the hexes on screen and not the grid, and wrapped columns arrive as logical columns
outside `[0, grid_width)` and are resolved to their data column exactly as `_draw_terrain_direct`
resolves them.

## `set_overlay_channel`'s FIRST line builds a DEFERRED channel — it is not a channel branch

`DEFERRED_OVERLAY_BUILDERS` is a `{key: builder method}` table and `_realize_deferred_overlay` is the
one thing that reads it. A channel in it is **not** synthesized during the snapshot ingest the way
`province` is; it is built the first time each frame that anything asks for it, and the per-turn
refresh falls out of the overlay picker re-asserting the painted channel on `overlay_channels_ingested`.

Two things to hold to if you touch that function. **The realize call has to stay ahead of the
`overlay_channels.has(key)` test**, which would otherwise refuse a channel this renderer has simply
not built yet. And it **names no channel on purpose** — `docs/plan_knowledge_screen.md` §6b forbids a
second `if key ==` in the render path, so a new deferred channel is a row in that table and nothing
else.

Why any of it is deferred (a `RungGates` pass per SOURCE, measured at ~331 ms for a full-size world's
worth) belongs to the channel that needed it: `.claude/rules/client/overlay-channels.md` →
`ready_for_improvement`. **Do not restate it here**; one home per fact.

## Fog of war

`_fow_enabled`, `set_fow_enabled` and every downstream fog gate live in `MapView`, but the
rule that governs them does **not** live here — fog of war is server-owned and the flow spans
`MapView` + `Main` + `MenuShell` + `ClientSettings`. See `.claude/rules/client/fog-of-war.md`,
which loads on all four. **Do not restate its invariants here**; one home per fact.

---

## The map is centred and limited by the clear rect

`MapView.set_clear_rect(clear, covers)` takes, in canvas units, the part of the screen nothing stands
over (`ScreenLayout.CLEAR`) and what covers the rest (the events rows, the bottom panel from its
painting's top, `PANEL_HIDES`; the mouse is still taken from the heading line down, and centring uses
`CLEAR`, whose foot is the heading line: the painting is only as wide as the panel). `Main.forward_screen_layout` is the one caller. It converts with the factor the map already
counter-scales by.

- **Centring uses it**: `focus_on_tile`, `H`/`C`, the cover fit and the zoom pivot. A map that can
  cover the screen still does, and a wrapping map still wraps in X. The reserved insets and the zoom
  floor are untouched.
- **The pan limits let any edge hex be brought into it**, and the minimap's frame shows it.
- **A change of rect never moves the map.** The on-screen origin is held, with slack in the pan
  limits where it now lies outside them; a pan, zoom or new world drops the slack.
- **The layout moves the map only by the glide, and once the player has moved the map only their own next
  pick or their own opening of the card may move it.** `glide_selection_into_view()`, on a player's own
  selection of a hex, acts only if a cover overlaps that hex once the layout has settled and moves the least
  distance that shows all of it. `centre_covered_selection()`, on the card opening, centres the hex; on a map
  moved since the pick, only if it is covered. `recentre_after_card()`, on the card closing, centres it only
  on a map not moved. `card_opened` / `card_closed` follow the player's own open state
  (`set_card_shown`'s `asked`), so a stage screen hiding the card emits neither. `focus_and_select_tile`
  arms the centring after its jump, since the press may open the card too (Split does) before the narrower
  layout has arrived. A glide runs over `GLIDE_SECONDS`, is cancelled by any pan or zoom, and lands at once
  while the clock is frozen. A pan, a zoom, a fit, the small map and a jump to a belief place all count as
  the player moving the map.
- **A window resize keeps the same world point in the middle of the clear rect** (`_on_window_resized`, put
  back once the new layout has arrived). It compares the viewport's pixels, so an Interface-scale change,
  which resizes the canvas alone, holds the map still. The middle is read from the last one seen at the old
  size (`_seen_centre`): the old clear rect, cut by the new viewport, is elsewhere. A picked hex the resize
  left covered or off the screen then glides in, but only if it was in view and uncovered before
  (`_seen_pick`), or was picked while the resize settled.
- **The corner counts as its solid part** (`_corner_solid_rect`). A cover standing in the clear rect, the
  corner or the painting, is passed by whichever side needs the shorter move.

## Minimap System

The 2D minimap lives in the HUD's corner, **bottom right** above the turn orb, in `NavCluster` (an
HBox in `Corner`, `HudLayer.tscn`, placed by the screen layout) — a `MinimapContainer` (the map thumbnail with its viewport indicator
rectangle) with a docked **zoom rail** to its right. `MapView._setup_2d_minimap` finds the
container via `Hud.get_minimap_container()`, so the container abstracts the move.

**It is corner-resident only while the Band/City panel is docked to a VERTICAL edge.** On a
HORIZONTAL dock (`SIDE_TOP`/`SIDE_BOTTOM`) the whole nav cluster — minimap, zoom rail and its
`NavBacking` — **relocates into a single chrome column at the TRAILING (right) end of that panel's
reserved row, sitting directly ABOVE the turn cluster**, so the chrome shares the row instead of
stacking against it (issue #324; see `ui/hud/DockRowController.gd`). The row's leading end gets no rail
at all — the band zone stays flush to the left edge, as on a vertical dock. Minimap-on-top for BOTH
horizontal edges, so the stack reads the same either way (and on a bottom dock the orb stays where it
already lives, bottom-right). It is at most `MinimapPanel.EMBEDDED_MAX_WIDTH` wide there. The reparenting is `NavBacking`'s, never `MinimapContainer`'s: the
container keeps its name and identity, so `Hud.get_minimap_container()` and the `MinimapController`
cache `MapView._setup_2d_minimap` takes stay valid across the move. A top dock leaves it in
the corner.

### Zoom rail — the on-screen map-zoom control
The rail (`ZoomRail` VBox) is `＋` (`MagnifierButton`, zoom in) / a live `1.0×` readout /
`－` (`MagnifierButton`, zoom out) / `▣` fit ("Fit map to view (C)"). It rides the **one**
map-zoom path: the buttons emit `Hud.map_zoom_step(±1)` / `map_zoom_fit` → `Main` →
`MapView.zoom_step()` / `fit_to_view()` (thin wrappers over `_apply_zoom`, pivoting on the
map center), and `MapView.zoom_changed(zoom_factor)` → `Hud.set_zoom_readout` renders the
readout (so it also reflects the wheel and `Q`/`E`). The old top-right **interface-scale**
widget (which drove `content_scale_factor` — it scaled the whole canvas uniformly, so map
icons never crossed the icon-LOD threshold) was **removed**; map zoom is now solely
`MapView._apply_zoom`. Interface scale returns later via an Options menu. See
`docs/plan_hud_nav_turn_orb.md`.

**The rail is a SNAPPED LADDER, and it is the one zoom path the speed slider does not touch.**
Rungs sit every `ZOOM_BUTTON_STEP` from `MIN_ZOOM_FACTOR`; a click moves to the ADJACENT rung and
clamps to `[MIN_ZOOM_FACTOR, MAX_ZOOM_FACTOR]`. It still expresses that move as a delta through
`_apply_zoom`, so "one map-zoom code path" is unchanged — this is the `set_zoom_factor` idiom, not a
second path. Two decisions:

- **Unscaled by `ClientSettings.zoom_speed_multiplier`.** That slider means *speed*, and speed
  belongs to the CONTINUOUS inputs — wheel, pinch, `Q`/`E` — which still read it. The rail is a
  DISCRETE, deliberate step, which is what `ZOOM_BUTTON_STEP`'s own comment says it is for. Scaling
  it made the ladder unpredictable and its offset depend on where you last were: at the slider's max
  (3.0) each click became 1.5, so the rail ran 1.0 → 2.5 → 4.0 → 5.5 → 7.0 with **no 6.0 or 6.5**,
  and from `Main.STARTUP_ZOOM_FACTOR` (2.0) it ran a different ladder again (2.0 → 3.5 → 5.0 → 6.5)
  — which is why it appeared to behave differently on the huge map. Same precedent as mouse-drag
  pan, which is deliberately 1:1.
- **Snapped, not accumulated.** The wheel and pinch use their own step and leave `zoom_factor`
  off-grid; without snapping the readout could never get back onto the ladder. From 3.27 a `+1` goes
  to 3.5 and a `-1` to 3.0 — the adjacent rung in the direction of travel — so one click always
  restores a round readout. `ZOOM_RUNG_EPSILON` (in RUNGS) absorbs the float drift `_apply_zoom`'s
  pivot math leaves, so a value a hair below a rung still counts as ON it and advances a whole rung
  instead of degenerating into a near-zero step.

`MAX_ZOOM_FACTOR` need not lie on the ladder; the clamp merely makes the topmost click a short one
(at today's 7.0 it does lie on it, exactly 12 rungs up). At either limit the delta is 0 and
`_apply_zoom`'s `is_zero_approx` early-out makes the click a clean no-op with no spurious
`zoom_changed`. **The ladder is guarded behaviourally, not by a picture** — `map_preview`'s
`_assert_zoom_ladder` (see `harness-map-probes.md`), because every rung renders as a plausible map and
the harness pins the speed slider anyway, so only an assertion can see a regression here.

The map view displays this minimap showing the full map with a viewport indicator rectangle.

### Component (`ui/MinimapPanel.gd`)
Reusable minimap UI component handling:
- CanvasLayer hierarchy setup (layer 102)
- Aspect ratio sizing from grid dimensions
- Click-to-pan with drag support
- Viewport indicator overlay with draw callbacks
- The **map-overlay picker docked on its TOP BORDER** (`ui/overlay/OverlayPicker.gd`, built by both
  setup paths; `MinimapController` hands it the MapView). Docked ON the border rather than floated
  beside the panel, so it costs the nav cluster no width and cannot be mistaken for a zoom control —
  see `overlay-channels.md` → "The picker is three modules on the MINIMAP's border"

**THE PICKER HANGS OFF `texture_rect`, and neither node above it would have worked.** `panel` is a
`PanelContainer` and, embedded, its own parent is the HUD's `MinimapContainer` `MarginContainer` —
both lay a second child out on top of the first, so the button would have covered the map. A
`TextureRect` is neither a container nor a clipper: its children sit where they are put, and the part
of the button reaching above its top edge is not cut off, which is what puts the button ON the border
instead of inside the map. It is added AFTER `viewport_indicator` so it draws over it.

### 2D Minimap (MapView.gd)
- Renders terrain at 1 pixel per hex as an `ImageTexture`
- Viewport indicator uses pointy-top hex coordinate math:
  - Screen corners → axial coords (q,r) → offset coords (col,row) → normalized [0,1]
- Click-to-pan converts normalized position → hex grid coords → pan_offset

### Configuration
Minimap sizing parameters live in `heightfield_config.json` (the file also holds fog-of-war appearance tunables; its 3D-relief sections were removed):
```json
"minimap": {
  "base_height": 220,
  "min_width": 140.0,
  "max_width": 520.0,
  "margin": 16.0
}
```

---

## Typing must not drive the game

Both of this node's keyboard readers ask `KeyboardArbiter` first: the POLLED pan/zoom in `_process`
(which never enters the event system, so a focused field does not starve it) and the RAW `C`/`H`/`T`
in `_unhandled_input` (which a focused `LineEdit` does not starve either — it consumes the keys it
USES and lets the rest fall through). The registry, the three-owner policy, exact matching and the
focus release they depend on are `.claude/rules/client/keyboard-arbiter.md`. **The targeting Escape
is the one deliberately unarbitrated key here** — `ESCAPE` acts under every owner.

## The exchange network — direction lives on the NODE, and only a shipment gets an arrow (issue #624)

`ExchangeNetworkRenderer` draws three marks for the player's own camps:

| mark | source | says |
|---|---|---|
| a gold glow per supply link | each band's `pooling_links` (the supply links' wire name), deduped (`a–b` = `b–a`) | these two are linked; two `HudStyle.TRADE` strokes — a wide faint halo under a thin brighter core — weighted by the link's rung: `OPEN_GROUND_RUNG` thin and dim, a kept-road rung thicker and brighter |
| a ring on the camp | its Local food crossings this turn (`HudTradeVocab.LOCAL_CAUSES`: `delivered`, plus the retired `pooled` an old save may carry), netted by `TradeLedger.cause_net` | `HudStyle.TRADE` = net giver, `HudStyle.READY` = net taker, none = under `HudTradeVocab.EVEN_FLOOR` |
| a dashed, cased arrow | this turn's shipment crossings via `TradeLedger.net_shipment_crossings`, deduped by `party_id` | a trade party carried goods sender → receiver |

**A LOCAL LINE IS UNDIRECTED.** It draws the supply link, which stands whether or not a delivery
crossed it this turn, so it has no direction of its own; each camp's OWN net is exact, which is why
direction is a ring on the node. A `delivered` crossing does name its counterparty, but the layer
draws no per-delivery arrow. A shipment names both ends (`counterparty_band_id` + the band's own id),
and it is the one mark that carries an arrow.

**Fog.** The network is player-only, like the chain it replaced (a supply link is single-faction). A
shipment's far end may be another people's camp, so every endpoint is looked up among the bands
`_unit_hidden_by_fog` lets through: no arrow runs to a camp the player cannot see. Returned cargo
with no export left to net against is not a trade leg and draws no arrow.

**The ring rides the tile's ACTIVE band** — the selected one if it is on the tile, else the first in
snapshot order — the same card `BandMarkerRenderer` draws full-bright, so the ring describes the
camp the stack shows.

**GOLD IS GOODS FLOWING OUT — one colour, `HudStyle.TRADE`, for the links and the giver ring.** The
links were first drawn in `SIGNAL`, and on loam, where `SIGNAL` is a pale blue, they read as RIVERS
in play. `TRADE` is a themed token authored as a warm gold in every palette (`HudPalette.THEMES`),
because the map already spends blue on rivers and brown on roads; the halo is what makes a link read
as light rather than as one more painted line. It is not `WARN` (sharing food is not a warning). The
taker ring is `READY`, blue or teal on all four themes, which is what keeps giver and taker apart —
not `SIGNAL`, which is cream on ember, orange on kiln and pale blue on loam.

**The selected band's links and arrows draw brighter** (`SELECTED_*_BOOST`, `ROUTE_SELECTED_OPACITY`).

**The wrap-artifact skip applies only on a wrapping map.** A non-wrapping map has no copies to
straddle, so a long segment there is real. The retired chain applied the skip regardless of wrap;
carried over unchanged, it dropped `map_preview`'s cross-map shipment arrow entirely.

## A faction's COLOUR is a function of its ID; its NAME is the sim's

`MapView.faction_color(faction, fallback)` is the one colour lookup, and it is keyed by the faction
**id** alone: `SEEDED_FACTION_COLORS` is an id-indexed list (0 cyan, 1 orange, 2 green, unchanged from
every committed frame), and ids past it take the golden-angle run. It accepts an int, a float or a
numeric string; anything else — including a faction NAME — answers the caller's `fallback`.

**`SEEDED_FACTION_NAMES` is deleted.** Factions carry sim-minted names now (the campaign section's
`faction_names`, ingested into `FactionNames` and read through `FactionMark.faction_name`), so a
client-side name→id table was a second, wrong answer to "what is this people called". A name is not an
id and never reaches the colour lookup. `map_preview._assert_seeded_faction_colors_are_unchanged` pins
all three halves: ids 0–2 keep their colours, `"1"` resolves to faction 1's, `"Obsidian"` falls back.

## THE HEX CARD'S PAYLOAD IS BUILT WHEN THE HOVERED HEX CHANGES, NEVER PER FRAME

`MapView._add_hex_card_payload` runs beside `_tile_info_at` / `_apply_visibility_to_info` in the
`tile_hovered` emit. It adds the work rows of every player band on the hex
(`BandOverlayRenderer.work_rows_on_tile`, the same `compute_source_rows` the overlay draws, each row tagged
with its band's name, whether it is selected, how many hexes it works and its settlement stage), the hex's rect in viewport
coordinates, and the work bar's rect while it is shown. A remembered hex gets no work rows.
