---
paths:
  - "clients/godot_thin_client/src/scripts/ui/{LivingLandLayer,LivingLandMarks}.gd"
  - "clients/godot_thin_client/native/src/living_land/**"
  - "clients/godot_thin_client/native/src/bridge/living_land.rs"
  - "clients/godot_thin_client/assets/living_land/**"
  - "clients/godot_thin_client/tools/living_land_preview.gd"
  - "scripts/living_land/**"
---

# The living land

What a hex holds is drawn into the hex: plants, animals, trees, rock, fields, pens and camps, with people
at work and carrying goods home. It is the default look of the map. An icon is drawn only for what the
land does not draw.

## Key scripts

| Script | Purpose |
|--------|---------|
| `ui/LivingLandLayer.gd` | The node behind `MapView`: hands the native engine the facts, draws its two buffers, answers the marker renderers |
| `ui/LivingLandMarks.gd` | What `MapView` writes on top: the labels (worker counts, names) |
| `native/src/bridge/living_land.rs` | `LivingLandEngine`, the GDExtension class: rows in, packed MultiMesh buffers out |
| `native/src/living_land/facts.rs` | Snapshot facts to one `HexInput` per hex: what may be shown where |
| `native/src/living_land/compose.rs` | One hex's facts to a still scene: ground patches, props, who works there. Holds the species tables |
| `native/src/living_land/world.rs` | The whole map: diffs scenes between turns, fades, zoom, sorting, the frame's instances |
| `native/src/living_land/party.rs` · `figure.rs` | Travelling parties as people (`Parties`, one hex at a time, the fade at both ends), and the walker code they share with `traffic.rs` |
| `native/src/living_land/{herd,motion,traffic,lanes}.rs` | Animals that walk, turn and graze; people hauling along their lanes |
| `native/src/living_land/wonders.rs` | What moves about a natural wonder, and how far back it is drawn |
| `native/src/living_land/{atlas,draw}.rs` | The packed art's index, and one sprite to one instance |
| `assets/living_land/*.gdshader` | One shader per buffer: `ground` lays patches flat, `sprite` picks the cell and sways it |
| `tools/living_land_preview.gd` | The board of every state, with checks; `LIVING_SNAP` renders an exported map and prints its cost |
| `scripts/living_land/build_atlas.py` | The sheets and walk loops in `scripts/living_land/source/` to `atlas.webp`, `ground.webp`, `atlas.json`. `cut_walks.py` adds a new clip's loops to `source/` |

## What is shown where

- **Wild plants** show where a food site is marked, or where someone gathers, on ground in sight.
- **Your own fields and pens, and wood and stone,** stay on remembered ground, in the mist's tint.
- **Herds, camps and another people's fields** show only in sight.
- **Another people's field or pen** gets a thin edge in their colour. `foreign_land` names the hexes and
  `BandOverlayRenderer._note_foreign_land` adds them to the one people-outline set, so a hex wears one edge per
  people (`warn-off.md` -> "The map outline").
- **A pen** is one meadow with one fence round its whole footprint, across the map's seam too.
- **A camp** is drawn for every band in sight. Below `BAND_NAME_PILL_MIN_RADIUS` the bands on a hex keep
  their token, because a few huts cannot be found at that size.
- **Bands that share a hex** have a small camp each: a few houses round a place, up to `MOST_CAMPS`, with a fire there only for a Nomadic band or a Camp, and a
  `+N` on the front name for the rest. The selected band's camp stands in front (else the first in the
  snapshot), so a band past the cap is drawn once it is selected. `camp_places` in `compose.rs` is the one
  list of those places (where a fire stands), and `LivingLandLayer.shared_camps` hands it to `BandMarkerRenderer`, which
  hangs each band's own name and marks there. The front name is at its camp's foot and the others are over
  their roofs, so no name covers the camp in front. No camp makes way for animals: they take
  `YARD_AMONG_CAMPS`. Changing which camp is in front does not bring its houses up again (`Placed::born`).
- **A drying rack or a granary** is drawn only once it is built, never as camp scenery. The rack comes from
  the band's `band_improvements` (`camp_stores:drying_rack`) and moves with its camp. The granary comes from
  `tile_improvements` (`food_stores:granary`), so it stands on its hex with or without a camp, and stays in
  the mist. Another people's band publishes no improvements, so their camp never shows a rack. Neither makes
  way for animals, so their spots in `compose.rs` keep clear of `YARD`.
- **A storage pit and a storehouse** are drawn the same way, from `tile_improvements`: standing, they are
  `storage_pit` and `storehouse`; going up, `pit_dug`, `storehouse_frame` and (a granary rising on a
  finished pit) `granary_frame`. `StoreKind::of_row` (`facts.rs`) reads one row: while a build is on, the
  rung it names (or, when a tribe's levy raises it and the destination is not named yet, the branch's
  first rung); otherwise the rung held. A build counts as on when the row is `is_queued` or its
  `build_fraction` is above 0. The destination is the viewer's own (it is fogged for another people), so
  only your own going-up stores show a frame. A granary going up replaces the pit it stands on: the hex
  draws the frame alone. The food branch has one rung
  on a hex at a time, and the pit (flat) and the granary (tall) each have spots of their own;
  the storehouse is the goods branch, so it can share the hex. Spots are `store_spot` (`compose.rs`, the
  `Spots` tables): **a store with the hex to itself is its subject** (near the middle, 0.75 to 0.85 of
  a hex; two share the middle at 0.65 each), and **among buildings it is 0.45 (tents), 0.42
  (village, town and city, which share one set of spots: the pit and granary back left, the storehouse back
  right) or 0.4 (shared camps), and stands where
  no building, camp name or food dot covers more than a quarter of its picture**. A store takes the place of any small house
  within `STORE_TAKES_HOUSE` of it (a nomadic camp's stores stand in front, so it keeps both tents). A store going up lies on worn ground
  (`FRAME_GROUND`) at the same size as the finished one. The test
  `no_store_is_hidden_by_a_building_a_name_or_a_food_dot` holds the quarter for every camp size, shared
  camps, sacred places and every food store (the name is judged at a 40 px hex, the pill being a fixed
  pixel size), and `a_storehouse_stands_clear_of_everything_and_of_the_other_store_branch` holds the
  spacing. A store going up shows its meter: `stores()` rows carry `progress` (the row's `build_fraction`) and
  `stalled`, drawn as a `NN%` plate at its mark (the store's foot, so the plate hangs under the building,
  clear of the camp's name and the band's food dot) with the build edge
  (`SecondaryMarkerRenderer._draw_store_plate`); main's source badge does not hang on a store, which is a tile
  improvement and not a worked source. A store falling in keeps its finished picture: a row with `slipped` (`TileImprovementState.slipped`, the one `repair::is_slipped` test) and no queue is never a going-up store (its meter reads above 0 and its held rung may already read the root), `StoreKind::of_falling` draws the pit or storehouse, and the hover card and Work row say `Falls in, N turns left` when `turns_until_lost >= 0`, not `built`. An EMPTY falling store has `turns_until_lost` -1 but `slipped` true: it is told from one going up, reads its normal `0 / N stored` line in WARN and never `% built` (`HudWorkVocab.is_falling`).
- **A store never stands behind a deposit.** On a hex with stone or wood drawn on it, `place_stores`
  (`compose.rs`) chooses each store's spot instead of fixing it: the table's spot first, then a short list
  of candidates (back, front, edge, sides) at 0.5, 0.42 and 0.34. It takes the first where the deposit's
  rock, trees and logs cover no more than a tenth of the picture and the store hides nobody at work, else
  the one covered least. A camp's houses, name, food dot and fire (a village has none) count for the candidates and not for the
  table's spot, so a camp's store stays where it was tuned unless a deposit is in its way. The choice is made
  on the hex composed twice, with nobody on the deposit and untouched (every tree stands) and with a full
  crew (where the people stand), so a store never moves with the crew or with what is left; laying a crew's
  worn ground draws from a stream of its own (`worn_apart`) for the same reason. Tests:
  `no_store_stands_behind_a_deposit` (every wood and stone rung and tier, with and without hands, fresh and
  worked down, in every camp size, against every store state, over eight hexes' jitter) and
  `a_store_stays_where_it_is_whatever_the_crew_and_what_is_left`. Herds are left out of both.
- **Every store has a mark** (`MarkKind::Store`, key `store:<x>,<y>:<branch>` from
  `SecondaryMarkerRenderer.store_key`), named `Storage pit`, `Granary` or `Storehouse`, so where the land
  draws it the icon takes no slot. `LivingLandEngine.stores()` lists them from the same facts for the
  icons.
- **A karst cavern mouth and a sinkhole** (`HexInput.mouth`, from the terrain ids in `facts.rs`) show one
  opening on every known hex, in the mist too, and none with a wonder. Alone it is the hex's subject; in company
  it takes a back corner (`mouth_spot`). The cave is the hex's rock: untouched stone draws nothing and hangs its
  mark on it. A sinkhole leaves the rock as on any ground, and nobody and nothing stands on it (`off_the_pit`;
  a pen's fence runs on). Either way wood keeps to its corner and no store stands behind the opening.
- **Water** takes no ground patch.
- **A sacred place** of the player's is a cairn with offerings, and **a raised monument** (anyone's, from
  `tile_improvements` at rung `belief:monument`) is the carved standing stone. A monument stands for the
  sacred place it is raised at, so a hex draws one of the two, under the one `belief_key`. Both stay in the
  mist. A village or town has a standing stone only where one was raised.
- **A wonder** the player has found (`discovered_sites`) is a gold-tipped peak or a terraced spring under a
  giant tree, and stays in the mist. `Wonder::PAINTED` lists the ones with art by `site_id`; any other keeps
  its icon. How it is drawn is below.
- **A travelling party** (a trade party or an envoy; not a scout, an army or a stationed party) is
  one to three people walking its hex along the way to the next, coloured by a ground mark in its people's
  colour: one person up to a party of one, two to five, three from six (a strength, never a head count).
  `Parties` in `party.rs`. They are drawn from `PARTY_FROM` (the radius the name pill appears at, so the disc and the
  people never both show), only on dry ground the player can see, and three to a hex at most (a fourth keeps
  its disc). A party standing still stands in front of a camp, or walks over it. On a hex drawn as a deck it still
  walks and is not a card (`BandMarkerRenderer.camp_on_tile` skips it): a deck shows one camp at most. The same figure code as the road
  haulers (`figure.rs`).
- **Rocky country is left bare.** A deposit of `ROCKY` capacity or more comes from ground that is rock from
  edge to edge (badlands, plateau, mountain), where a rock on every hex only repeats the terrain. With nobody
  on it, one hex in `OUTCROP_EVERY` shows a low outcrop, a `Hero` so it holds at the zoom the map is played
  at. A crew brings out the whole face, and a quarry is always drawn. Hills and softer ground keep their
  boulders, because stone there is news.

Everyone at work stands in the open. `open_ground` runs last in `compose`: what grows over a person is taken
away, and the one plant that stands for the rest moves to the nearest clear spot. Rock and buildings stay, so
hunters come at the herd from the side without rock.

On a hex with a camp, **nobody at work is hidden by a building, the camp's name or its food dot**. Every person
(`Builder::work`, `dig`, `chop`, and a hunter's `Act::Hunt`) goes through `Builder::spot`: the spot the job
wants if no more than `WORKER_HIDDEN_AT_MOST` of them is covered, else the first of `WORKER_SPOTS` (on the
side of the hex they wanted) that is clear, else the least covered. `Builder.cover` holds what can cover:
the camp's houses with their feet (a house hides only whoever stands behind it), the name and the dot (the
name judged at a 40 px hex), and the people already placed. Stores are left out, because `place_stores`
chooses round the people. Shared camps keep no cover, so their people stand where the job puts them.
`nobody_at_work_is_hidden_by_a_building_a_name_or_a_food_dot` holds the quarter for every camp size, every
wood and stone rung with hands, stores or none, over eight hexes' jitter, and
`nobody_gathering_or_hunting_in_a_camp_is_hidden_either` does the same for plants and hunters.

**A village, a town and a city** share one pattern (`VILLAGE`, `TOWN`, `CITY`): the big building at the back
left, a small house at the front of either side, each on a `YARD` spot (a herd takes the house it stands on),
and the back right corner open for the stone's outcrop and its digger. A bigger settlement is bigger in the
size and style of its buildings, not in their number: longhouse and huts, townhouse and houses, `cityhall`
(the biggest building on any camp, about a third larger than the townhouse looks; its tower may reach past the
hex's top edge no further than the old city's back row did) with `cityhouse` and `cityhouse2`. The big
building (`LARGE`) never gives way to a store, a yard or the people's spots; only a small house (`HOUSES`) does.
Only Nomadic and Camp keep the open fire, alone or among others. A shared village, town or city has no fire and
smokes from `CHIMNEYS` at its own scale (the plume is a share of the building's size); its place is still where
its name and marks hang. A shared city is `FEW_CITY` (hall and two houses at that scale).

**Smoke** leaves a building where it is painted to: `CHIMNEYS` holds, per building, how far right of its middle
and how far up from its foot (shares of its painted size; the foot is 0.95 down the picture) and the plume's
size. The longhouse has a roof opening (a village has no fire pit), the townhouse and the two city houses have
chimneys, the hall has none, so a town smokes too. `smoke()` in `world.rs` is a
grey that darkens at its foot and pales as it rises, so it reads on grass and thatch. The right-hand city
house stands at x 0.62 so its plume drifts past the stone worker and not over them.

A crew is drawn as a strength (light, steady, full), never as a head count. The number is a label.

## A wonder is larger than its hex

- **Behind everything near it.** Its draw order is `wonders::DEPTH`, the back of its own hex, so people, herds
  and houses on that hex and the hexes either side stand in front. It covers part of what stands in the two
  hexes behind.
- **Size.** Alone it stands in the middle of its hex (`*_ALONE`); in company its foot is at the back
  (`*_BEHIND`) and nothing grows or is built on it (`covers`). `Rank::Wonder` takes a small share of the
  growth heroes get as you zoom out, because it is already the tallest thing on the map. `PAST_BOTTOM` in
  `world.rs` must cover its height, or it pops in at the bottom of the screen.
- **When company comes or goes** it glides to its other place over `GLIDE` seconds and stays the same prop.
  The painting and its movement read one position, `wonder_stands`.
- **A pen's back fence** passes behind it.
- **Birds** circle the basin's tree. A bird on the back half of its circle passes behind the tree while it
  overlaps the crown (`CROWN_HALF` plus half a wingspan, read off the painting) and sorts just behind the
  wonder; everywhere else, the front half and the back half's ends beside the crown, it sorts at
  `BIRDS_ORDER`, past every row of the map, so it is drawn over the people, houses, herds and trees of the
  hexes about it. The change falls where the bird does not touch the tree, so none pops. Names, pills and
  dots are other nodes above all of it.
- **Ground.** Snow or flowers cover its hex and reach out over each neighbour in `HexInput.dry_sides`, never
  onto water or land the player has not seen. They lie under every other patch (`Decal.under`), so a
  neighbour's field stays whole, and `covered` marks those neighbours so roads are drawn again on top.
- **Movement** is in `native/src/living_land/wonders.rs`, one `Act::Wonder` per wonder: clouds, blown snow and
  the sun on the summit; falling water, mist, glints, fireflies and birds. Every place in it is a share of the
  painting, so new art needs those numbers read off again. It shows only in sight, and holds still with the
  rest of the map.
- **Art.** Each is one whole picture in `source/sheets/`, packed at `WONDER_CELL` in the atlas's third grid
  (cells numbered from `WONDER_BASE`), because an ordinary cell is too small for it. `snow` and `bloom` are
  made by `build_atlas.py`, with no source picture.

## Labels: the count always finds a place

**N** steps through worker counts (how the game opens), counts with names, and neither. They are two map
layers, `living_counts` and `living_names`, and `MapToggles.next_labels` is the step.

`LivingLandMarks` places worked land first. A label whose spot is taken looks up and down its own hex; when
there is no room it drops the name, and only then does a count leave the hex. A name with no count is left out
when its spot is taken. A source whose badge is up has its count there, so its label is the name alone, clear
of the badge (`BADGE_ROOM`). The badge is the count labels' own pill, at their text size. The selected band's sources have no badge, so their labels carry the count.

## One question decides icon or land

`LivingLandLayer.anchor_of(key)` answers where the land draws a source, in hex radii from the centre, or
`NO_ANCHOR`. The keys are the secondary markers' own. `SecondaryMarkerRenderer` gives no slot to a source
with an anchor, and `BandOverlayRenderer` hangs that source's badge on the anchor. So a source is never
drawn twice and never lost, and a fourth herd on a hex keeps its icon by falling through.

On drawn land a badge appears only for what the picture cannot say: a step ready, a build under way, a
stalled build, a pen's size tier.
A build's progress is the badge's own edge, filling green from the middle of its top clockwise over a faint
whole edge (`pill_edge`), since there is no ring round an icon to carry it. A stalled build's is red. The
badge moves off a band's name (`LivingLandMarks.badge_spot`: under it, or over it when that is off the hex),
and goes away with the worker counts when **N** turns them off.

A mark takes its icon off the map, so what it names must be visible at every zoom an icon was. `Builder::mark`
makes the biggest prop of its section a `Hero` when the section has none; `Minor` props fade out far away.
Below `ICON_MIN_DETAIL_RADIUS`, `MapView.living_anchor` answers `NO_ANCHOR`, so nothing hangs on the land there.

`LivingLandLayer.draws_party(tile, entity)` is the same question for a travelling party: `BandMarkerRenderer`
draws no disc for it (only the awaiting-orders pulse), at or above `BAND_NAME_PILL_MIN_RADIUS` and with the layer on.
Below it, or with the layer off, the disc is back.

A camp stays on the ground when an army stands on its hex, and the deck still lists it as a card: the cards
say who is there.

The land is part of the terrain art. A colour channel, terrain textures off, or the **Living land** layer
switched off all bring every icon back.

## Drawing

Two `MultiMesh`es with a roads quad between them: ground patches, then roads, then figures. A field covers
the road the terrain shader painted, so the same shader compiled with `ROADS_ONLY` draws the roads again on
covered hexes only.

The layer moves on its own `_process` and never asks `MapView` to redraw. `sync` runs inside
`MapView._draw`, before any marker is placed, so the anchors are this frame's.

Buffers are padded to a power of two, so a `MultiMesh` is not reallocated each frame.

With **Movement** off the clock stands still, so anything timed would never finish. `World::come_to_rest`
puts everything new in place at once, and the zoom fades snap.

`MapView.reset_world_state` resets the layer, so nothing walks in from the last world.

`_stale` is the one rebuild flag. Anything the picture is made from calls `refresh`.

## Adding a species

A new plant needs a row in `PLANTS` and a cell in the atlas; a new animal needs `BEASTS`, a cell and a walk
clip. `every_plant_and_animal_in_the_game_is_painted` reads `core_sim`'s own config and fails until it has
one. The prompts are in `assets/living_land/living_land_prompts.txt`. The atlas index is compiled into the
extension, so run `cargo xtask godot-build` and re-import after `build_atlas.py`.

## See also

- `map-markers.md`: the icons, their slots and the band tokens
- `overlay-channels.md`: badges, worked rings and the map-layer switches
- `roads.md`: the road pass
