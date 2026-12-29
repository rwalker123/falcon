---
paths:
  - "clients/godot_thin_client/src/scripts/ui/{BandMarkerRenderer,SecondaryMarkerRenderer}.gd"
  - "clients/godot_thin_client/src/scripts/ui/{IconSprites,FoodIcons,SiteSprites,StageSprites}.gd"
  - "clients/godot_thin_client/src/scripts/ui/{UnitSymbolRenderer,UnitSymbolStyle,NatoSymbolStyle,UnitSymbolIcons,CampStoryRenderer,MusterRenderer,PlatedMark}.gd"
---

<!-- Extracted verbatim from lines 1553-1605 of clients/godot_thin_client/CLAUDE.md at blob 20553fb8f9b193b80338a8c06765d511b81b601e
     (the PRE-SPLIT original — read it with `git cat-file blob 20553fb8f9b193b80338a8c06765d511b81b601e`;
     clients/godot_thin_client/CLAUDE.md itself is now the hub, where the routing table lives).
     Regenerate with scripts/split_claude_md.sh -->

# Map markers (MapView hex-icon stack UX)

**An icon stands only for what the living land does not draw.** With that layer on, which is the default, a
source with a living anchor takes no slot, and a band alone on its hex draws no token
(`living-land.md` → "One question decides icon or land"). Everything below describes the icons themselves:
what is left over with the layer on, and the whole map with it off.

Co-located hex markers no longer overlap at the hex center. Markers split into two
classes by their source array (not a predicate): **PRIMARY** = player bands, drawn by
`MapView._draw_primary_bands` over the `units`/`populations` array; **SECONDARY** = herds /
food sites / wondrous sites / **worked workings**, placed by `MapView._compute_secondary_slots`. (Tuning consts
are grouped near the top of `MapView.gd`, after the FoW/height consts.)

- **PRIMARY — player bands** own the **center spotlight** as an offset card-stack
  (`_draw_primary_bands`/`_draw_band_stack`/`_draw_band_token`). Each band's token is its
  **settlement stage**, which the sim resolves from `settlement_stage_config.json`: the **bundled
  sprite** for its `settlement_stage_id` where we have art (`StageSprites` — see its row above; the
  sprite is tried BEFORE the empty-glyph placeholder branch, which returns early), else the opaque
  `settlement_stage_icon` emoji (⛺ nomadic / 🛖 camp / 🏘️ village). Either way at
  `BAND_STAGE_GLYPH_SIZE_FACTOR` via the shared drop-shadow helpers (`_draw_marker_sprite` /
  `_draw_marker_glyph`), **no faction ring or disc**. Ownership is carried by a **nameplate under the token**, drawn for the
  **active (primary) card only**, which takes **one of two forms by zoom** — the **band NAME PILL**
  at/above `BAND_NAME_PILL_MIN_RADIUS` (24.0), the **faction-colored bar** between that and
  `ICON_MIN_DETAIL_RADIUS` (16.0), and nothing below (see "The nameplate is two shapes" below).
  When `settlement_stage_icon` is empty
  (pre-stage / missing snapshot — rare) the token draws a small **neutral non-circular** fallback
  marker (gray square, `BAND_FALLBACK_MARKER_*`) instead of the glyph, never a disc. The stage
  label (`settlement_stage_label`) surfaces as the Occupants roster row's hover tooltip.
  Multiple bands on one hex fan up-right: up to `BAND_STACK_MAX_CARDS` (3) cards,
  back cards **darkened** (glyph multiplied by `BAND_STACK_BEHIND_TINT` so they recede/shadow),
  the **active** band (the one whose `entity == selected_unit_id`, else the first) drawn
  full-brightness on top. The active band reads by brightness alone — there is **no per-token
  selection ring** (the hex selection outline marks the tile); `BAND_STACK_BEHIND_TINT` is the
  single lever for the recede effect (RGB<1 darkens, alpha<1 fades — swap between the two there).
  Beyond 3, a `×N` count pill folded onto the **right end of whichever nameplate is drawn**
  (nameplate-with-count) — one anchoring rule, fed the `Rect2` the bar or the pill returns.
  Food-days dot + the travel arrow draw on the active card only.
  This stack is what a shared hex shows far out, or with the living land off. Closer in each band has its own
  camp, name, food dot and arrow (`_draw_shared_camps`; `living-land.md` → "What is shown where").
- **SECONDARY — herds / food sites (and a WORKED patch off a gathering site, #979) / wondrous sites / worked WORKINGS** ring the hex in **fixed edge
  slots**
  (`SECONDARY_SLOT_OFFSETS`, near the hex corners), computed once per frame in
  `_compute_secondary_slots` by category priority **sacred → wonder → food → herd → working → store** (an army claims no slot) (sequential fill,
  so icons never jump frame-to-frame). Cap `SECONDARY_VISIBLE_CAP` (3) visible icons; extras
  collapse into a `+N` overflow chip (`_draw_secondary_overflow`). Glyphs drop the old dark
  backing disc for a 1px drop shadow (`_draw_marker_glyph`). Herd migration arrow is thinner
  and only drawn on the hovered/selected herd tile. The `×N`/`+N` pills share `_draw_count_pill`.
  The **working** category is the fourth and last — see "A WORKING gets a marker only where a crew is
  on it" below.
- **Units claim no slot.** A unit's deck stands at the hex centre at every zoom (see the deck bullet below), so a herd, food
  site or working keeps its slot (the urn keeps slot 0); `UnitSymbolRenderer.prepare()` builds the frame's specs and takes no
  part in `compute_slots`.
- **Selected + hovered hex outline** (`_draw_tile_selection_highlight`, reusing `_outline_hex`):
  a solid white hex outline on `selected_tile`, a faint one on `_hovered_tile` (skipped when
  hover == selection) — this replaces the old selection-as-marker-ring feel.
- **Select-then-cycle** (`handle_hex_click` + `cycle_index`): re-clicking the current
  `selected_tile` with >1 band advances `cycle_index` (mod band count) so the stack surfaces the
  next band on top; a fresh tile resets to the top band. `select_occupant` (roster click) syncs
  `cycle_index` to the picked band's stack position via `_cycle_index_for_unit`.
- **Zoom LOD**: below `ICON_MIN_DETAIL_RADIUS` (far zoom, tiny hexes) secondary icons + all
  count/overflow chips are suppressed; only primary tokens and unit decks or symbols draw.

Verify visual changes via `tools/map_preview.gd` (`scripts/preview.sh res://tools/map_preview.tscn`
→ `ui_preview_out/map_band_stack.png` / `map_mixed_hex.png` / `map_far_zoom.png` /
`map_stage_glyphs.png` (the ⛺→🛖→🏘️ progression + empty-stage neutral non-circular fallback marker) /
`map_band_names.png` / `map_band_names_overlap.png` / `map_band_names_gate.png` /
`map_band_names_below_gate.png` + the existing labor-highlight states).


## A WORKING gets a marker only where a CREW IS ON IT — bare ground gets nothing (issue #650)

Ray's decision, and it is the whole feature: *"If it is being worked, we can show the marker and it
being worked. If it is not being worked, many/most tiles have rock, so it would dirty up the map."*
With the scrub-wood rows deleted nearly every land tile still holds stone, so a mark on unworked
ground would be a mark on the whole map saying nothing is happening. **There is no large-deposit
variant** — that was named as a fallback if worked-only turned out to be too little, not as a
request.

**IT IS A FOURTH SECONDARY CATEGORY, APPENDED LAST, AND THE EXISTING THREE DO NOT MOVE.** Sequential
fill is what stops icons jumping frame-to-frame, so a new category earns the END of `wonder → food →
herd` rather than a place inside it (sacred site is the one category placed FIRST — see "Sacred site"
below); on the rare hex already carrying three secondaries the working
falls into the `+N` chip, which reports it as `⚒` through the roll-up the chip already carries. A
worked working is **not promoted** past a herd for the same reason a ready source is not — see
"A ready source is deliberately NOT promoted into a visible slot" in the slot-lookup section.

**THE MARKER'S PRESENCE IS THE "AND IT BEING WORKED" — AND IT WEARS THE FULL MARK SET ON TOP OF
IT.** A worked working takes the ring, the tile outline and the band link a worked
patch and a hunted herd take, through the same routines, in its own quarried slate
(`BandOverlayRenderer.EXTRACT_WORKED_COLOR`); the whole grammar is
`overlay-channels.md` → "A WORKED WORKING WEARS EVERY PART A HUNTED HERD WEARS", including the
autopsy on the first cut, which shipped the `⚒N` plate alone. What the visible cap hides the `+N`
chip reports; what far zoom hides is hidden on purpose — the tile outline is the fallback in both
cases, exactly as it is for the two food webs.

**THE MARK IS THE MATERIAL, NEVER THE RUNG'S VERB** — bundled art (`WorkingsSprites.for_material`:
cut logs, squared blocks) with the emoji behind it (`FoodIcons.MATERIAL_ICONS`: `wood` → 🪵,
`stone` → 🪨), one face through `SecondaryMarkerRenderer.face_for_material`. This is `BADGE_READY_CHEVRON`'s collision one layer out — 🌲 is both
*"Coppice"* and *"this is a wood"*, ⛏ both *"Quarry"* and *"this is a rock face"* — and a marker
answers WHAT IS HERE, so a verb glyph on one would say the opposite of the truth on any working that
is standing rather than climbing. What comes out of the ground has no second reading. **An unmarked
material wears no symbol and therefore takes no slot**, the module-less land row's rule, enforced by
the one `_working_renders` predicate both the slot pass and the draw guard ask (`_wonder_renders`'
contract — a source given a slot it then declines to draw leaves a hole in the ring and pushes a real
marker into the chip).

**AND BECAUSE SOMETHING NAMES THE MATERIAL, THE RATE BESIDE IT DOES NOT.** Ray, on a live frame
holding a worked rock and a worked log: *"remove the wood and stone text, it is obvious from the icon
what it is."* A working's rate reads `+0.40 ♻`, the shape the forage rate beside it already had.

**THE CONDITION MOVED FROM THE HEX'S MARKER TO THE ROW'S ICON** (issue #650): the rate is the work bar's chip
now, and the row model draws the material's mark itself, through the same
`SecondaryMarkerRenderer.face_for_material` the marker goes through. So the test is *does this row
render a face at all* rather than `secondary_slot_of(key) >= 0` — which is why the noun stays only
for a material this client has no mark for, and no longer comes back at far zoom or behind the `+N`
chip. It is still a statement the CALLER makes about its OWN surface, never a fact about the rows: the two
food webs answer `BandOverlayRenderer.MARKER_NAMES_NO_MATERIAL` unconditionally, a deer's icon saying
nothing about `hide`.

> ⛔ **THE FOOD ARMS ANSWERED WITH THE WRONG BOOLEAN'S CONSTANT, AND IT INVERTED THEM.**
> `SourceForecast.MATERIAL_NAMED` answers *does this rate WRITE the noun*; the argument here answers
> *does the MARK already say it, so the rate need not*. They are opposites, and the food arms were
> handed `MATERIAL_NAMED` — `true` — under a comment stating that the food webs never drop the noun,
> which is exactly what it made them do: a hunt paying only `hide` printed a bare `+0.22`, naming that
> account nowhere at all. `MARKER_NAMES_NO_MATERIAL` exists so the two food arms state the answer in
> the argument's own vocabulary rather than borrowing a `true` from a different question.

**THE KEY IS THE `(tile, material)` PAIR** (`working_key`, `MapView.secondary_working_key`), the same
identity `HudBandLaborState.extract_assignment_of` and the tile card's rows use: a hex cutting timber
AND quarrying rock is TWO markers, and a tile-only key would collapse them. Within one hex the
working keys are **sorted** before they are appended — the crew walk yields them in the snapshot's
BAND order, so two bands cutting the same hex's two materials would swap corners the moment those
bands reordered.

**THE COMPUTATION ORDER IS INVERTED FROM THE OTHER THREE CATEGORIES, which is why the worked set is a
PUSHED INPUT here** (`set_worked_workings`, fed from `MapView._draw`). A herd's marker exists because
the herd exists, so the slot pass reads `_view.herds` for itself; a working's exists because somebody
is WORKING it, which is a fact about the bands' labor rows — `BandOverlayRenderer`'s territory. So
`compute_worked_workings()` runs BEFORE `compute_slots()` and its answer is threaded across, the
mirror image of the `hidden_source_state` hand-off in the other direction, and by the same rule:
threaded, never held, so neither renderer depends on the other.

Frames: `map_working_worked` / `map_working_pair` / `map_working_overflow` / `map_working_farzoom`,
plus the three parity states — `map_working_unselected` (the ring and the plate with nothing
selected), `map_working_beside_herd` (**the side-by-side**: a worked working and a hunted herd in one
picture, each hex probed for its own web's mark colour and for the absence of the other's) and
`map_working_pair_marked` (two complete sets on one hex, their anchors asserted a ring's diameter
apart). `harness-map-probes.md` records those probes and the sabotage runs behind the bare-ground and
LOD claims.


## The slot lookup is public, and the overflow chip reports what it hides

The worked-source marks (`.claude/rules/client/overlay-channels.md`) dock to a source's OWN marker
rather than its hex, so the slot system's answers are public: **`slot_of(key)`** (`0..cap-1`, or `-1`
for overflowed/LOD-suppressed), **`slot_center`**, **`overflow_at(tile)`**, and the two key builders
**`food_key` / `herd_key`** — so a mark and the marker it rides can never disagree about a source's
identity. `BandOverlayRenderer` reaches all of them through `MapView` pass-throughs
(`secondary_slot_of` / `secondary_slot_center` / `secondary_food_key` / `secondary_herd_key`), the
same convention as `_hex_center` / `_herd_by_id` — **no renderer holds another**.

**THE `+N` CHIP CARRIES WHAT IT HIDES.** Three visible slots is the right budget — six badges on a hex
is not a map — but a cap that drops state SILENTLY reads as "nothing here", which is exactly the
failure the worked-source marks exist to fix at a different scale. So the chip appends the hidden
sources' rolled-up state, severity-ordered and at most two marks wide: `⚠` trouble, `⌃` a rung on
offer, `⚒` merely worked (`_hidden_marks`, fed by `set_hidden_source_state` which `MapView._draw`
threads across from the mark pass). The marks are the badges' own vocabulary, so the chip needs no
legend.

**Reaching a hidden source is NOT the chip's job** — re-clicking the hex cycles the whole occupant
stack, land included (`map-renderers.md` → Select-then-cycle). The marks SIGNAL; the cycle REACHES.

**A ready source is deliberately NOT promoted into a visible slot.** Slot fill is sequential precisely
so icons never jump between frames; reordering on a state change would make a herd swap corners the
turn a knowledge track completes. Frame: `map_overflow_worked`.

## A PEOPLE'S COLOUR IS GENERATED, not listed

`MapView.faction_color(faction, fallback)` is the one lookup — a band token, a name pill and an order
path all go through it, so "which colour is this people" has a single answer for a roster of any
size. It replaced a six-entry `faction_colors` dictionary, which was correct while a world held one
people and wrong the moment the New Game screen began offering rivals: the ceiling is 6 on a
Standard map and 17 on a Huge one (`.claude/rules/client/new-game-setup.md`), and everyone past the
third rendered in `BAND_FACTION_FALLBACK_COLOR` — one tint for every rival on the map.

- **Ids 0, 1 and 2 are frozen literals.** Every game in progress and every committed preview frame is
  drawn in that blue / orange / green, so the generated run starts after them and never redefines
  one. The three legacy faction NAMES resolve to the same three, because the wire field is read raw
  and either spelling may still arrive in it.
- **The rest turn by the GOLDEN ANGLE**, at the mean saturation and value of the seeded three, so a
  fourth people belongs to the same set rather than arriving from another palette. Successive ids
  land ~0.29 of a turn apart — a player compares NEIGHBOURS, and this is the arrangement that keeps
  every prefix of the sequence spread out rather than only the full roster.
- **`BAND_FACTION_FALLBACK_COLOR` still exists and is still right**, for an ABSENT faction — the
  `fallback` is a parameter because a band and an order path disagree about what "no faction" should
  look like. A real id can no longer reach it.

`map_preview`'s `map_faction_palette` state renders a dozen peoples' pills in one frame, and asserts
over the whole 0..27 range beside it: the three seeded colours unchanged, no id sharing a colour, no
id falling through to the unknown tint, and a floor on the hue gap between neighbours.

## The nameplate is TWO SHAPES, and the pill REPLACES the bar rather than writing on it

A band's map token names itself: `_draw_band_name_pill` puts the band's own name — "Ashfell",
"Shepherd's Fold", or "Ashfell (Scout)" for a party — on the same dark rounded plate as the
`×N`/`+N` badges, anchored where the faction bar sits and returning the same `Rect2` so the over-cap
chip's anchoring code never learns which shape it got. The name is read straight off the marker's
`id`, which `MapView`'s marker loop stamps from `HudFormat.band_name`, so the map, the Occupants
drawer and the turn orb's rows always say the same thing about the same band. **Nothing here derives
or invents a name**; a band without one gets no pill.

**THE PILL REPLACES THE BAR — it is not text drawn on it**, and that is the correction to the
original plan for this bar ("intentionally sized as the substrate for a name label later"). The bar
is sized off the TOKEN radius (`BAND_BANNER_WIDTH_FACTOR` 2.4 × a token that is itself 0.34 × the hex
radius), which at a hex radius of 40 is about **33×7 px** — a strip that holds no legible text at any
font size, and one that would have to grow with zoom to hold a fixed-size label anyway. So above
`BAND_NAME_PILL_MIN_RADIUS` (24.0) the pill draws INSTEAD of the bar, and below it the bar draws
unchanged; the two never appear together, because two nameplate shapes in one frame read as two
kinds of band.

**FIXED SCREEN SIZE, FOR FREE.** `MapView` zooms by recomputing hex geometry from `radius` rather
than by a canvas transform, so a constant `BAND_NAME_PILL_FONT_SIZE` already IS constant screen
pixels — the same property the `×N`/`+N` badges have always relied on. Nothing counter-scales. The
only thing zoom moves is the anchor, which follows the token radius so the pill stays off the glyph;
`BAND_NAME_PILL_GAP` on top of it is a fixed pixel count, because a gap that scaled with the token
would drift the label away from its glyph at high zoom.

**THE GATE IS ABOUT CLUTTER, NOT LEGIBILITY — the opposite of `BAND_LETHAL_MARK_MIN_RADIUS`.** The ⚠
is gated because a pictogram stops resolving as a triangle when it gets small. A fixed-size pill
never gets small: it is exactly as readable at radius 12 as at radius 80. What changes is how much
MAP a ~100 px label covers — at the gate radius a 15-character name already spans about 2.5 hexes,
and below it the map becomes a wall of labels. The bar is the small-footprint answer to the same
ownership question, which is why the gate hands over to it rather than to nothing.

### The overlap cull, and why the SELECTED band places first

Fixed-size labels do not shrink out of each other's way, so neighbouring pills collide well before
the gate stops them. `BandMarkerRenderer` therefore reserves label rects in a **pre-pass**
(`_reserve_name_pills`) before anything is drawn: a rect that intersects one already placed is
**skipped entirely** — no pill, and no fall back to the scaled bar. The token, its card stack, its ⚠
and its food dot all still draw, so the band is never hidden; only its name is.

- **The pre-pass exists because the two orders differ.** Labels are placed with the tile holding
  `selected_unit_id` FIRST — a cull must never eat the label of the band the player is working —
  while TOKENS keep snapshot order so no glyph changes what it stacks over. Resolving placement up
  front leaves the draw pass byte-for-byte what it was.
- **Everything after the selected tile keeps snapshot order**, for the reason the secondary slots
  fill sequentially: placement has to give the same answer frame to frame, or labels flicker on and
  off as the array shuffles.
- **Both halves of the state are rebuilt every pass.** A rect surviving a frame would cull a label
  that has nothing to collide with.
- **A plate's half-extent is ONE expression, `MapView.pill_half_extent`.** The round ends sit
  outside the padded text, so a plate inks `half_h` FURTHER on each side than
  its body. A measurement that forgets the caps under-reserves ~10 px per side at
  `BAND_NAME_PILL_FONT_SIZE` 11 — enough for two labels the cull has just cleared to visibly overlap,
  which is the one thing the cull exists to prevent. `count_pill_reach` and `_name_plate_half` are
  both that single function now, rather than two formulas for one shape that have to agree.
- **The reservation is TWO rects, because the footprint and the chip anchor are different
  questions.** `_name_pill_rects` measures once and returns both. The **FOOTPRINT** is everything the
  label inks — the plate's caps included, plus BOTH halves of the over-cap `×N` chip — and it is what
  `_label_rects` holds and the cull intersects. The **ANCHOR** ends where the chip's CENTRE goes, and
  it is what the draw pass is handed, so `_draw_band_stack`'s one-line chip anchor never learns which
  nameplate shape it got. One rect could not be both: `count_pill_reach` is a HALF-width, so a rect
  that reserves the whole chip ends a chip-radius past where the chip should be centred.
- **The chip anchors past the plate's BODY edge, not its inked edge**, so the chip's round left cap
  nests into the plate's round right cap and `Thornhollow ×4` reads as one nameplate; anchoring past
  the ink stands it a full cap clear and it reads as a separate badge. On a bar carrying no text the
  anchor was harmless wherever it landed — on a pill it is what keeps the chip off the name's last
  letters. The bar needs no allowance at all, which is why all of this lives on the pill rather than
  in the anchoring code.
- **THE FOOTPRINT IS ALSO READ AS AN OFFSET** (issue #650). `name_pill_offset(tile)` hands back the same
  FOOTPRINT rect **relative to the token centre it was measured from**. Relative rather than absolute
  because the two renderers resolve the band's wrapped copy by different routes (`_hex_center_wrapped`
  here, `_band_effective_col` there) and an offset cannot disagree about WHICH copy is meant. It is the
  measured rect and never a second formula — the ⛔ two bullets up. The work overlay's token ring is sized
  on the token's own rim, inside the footprint this rect extends below.

Foreign bands take the pill exactly as your own do — the fog rule already means a foreign band you
cannot see is not drawn at all, so it needs no rule of its own. **Expeditions get no pill**, the same
`is_expedition` guard that has always kept the bar off them: a party's faction reads off its hollow
flag-disc ring.

> #### ⛔ THE BAR IS INVISIBLE TO AN EXACT-COLOUR PROBE, AND THE TOKEN WILL ANSWER FOR IT
>
> `map_band_names_below_gate` asserts the pill's ABSENCE, which is only worth asserting because the
> BAR is visibly present in the same frame — the `map-preview` rule the ⚠'s LOD probe was rebuilt
> around. Two things make that presence hard to measure, and the first cut of this probe got the
> second one wrong.
>
> The bar cannot be found by matching its faction colour: just under the gate it is ~19×4 px and the
> frame is resampled on its way to the framebuffer, so measured on that frame the closest pixel was
> **0.26** away from the flat faction colour while bare terrain reached **0.40**. The discriminating
> property is REDNESS again (`FACTION_BAR_INK_RED_MARGIN`).
>
> **But a redness probe centred on the hex measures the TOKEN, not the bar.** `village.png` peaks at
> **0.490** redness across **7908** pixels — its roofs — and `camp.png` at 0.310, so a box containing
> the glyph passes with `_draw_band_banner` deleted: the same "passed with the feature removed"
> failure the ⚠'s callout above was written about, reproduced one section later by reusing its box.
> The probe is a WINDOW BELOW THE GLYPH now (`_frame_inks_red_below_hex`,
> `NAME_PILL_BAR_PROBE_TOP`/`BOTTOM`/`HALF_W` — 0.36–0.85 hex radii down, ±0.6 wide) and the gate
> fixtures build with `STAGE_NOMADIC`, whose sprite has **zero** pixels over the margin.
> `_frame_inks_red_near_hex` keeps the ⚠'s box, which must contain the token; both share
> `_frame_inks_red_in_box`.
>
> **The margin is 0.12, measured in the window it is used in**: the bar peaks there at **0.180** and
> bare terrain under a bannerless token at **0.063**. The 0.24 it replaced was above the bar's
> arithmetic CEILING — faction 1 is `Color(0.95, 0.62, 0.2)`, so 0.33 at full strength and strictly
> less after blending. **A threshold a feature cannot reach is the arithmetic saying the calibration
> was taken off something else**, and it is the cheapest check available on a probe like this.
>
> The cull's own claim is STRUCTURAL, not pixel-based — `MapView.band_label_tiles()` reports which
> tiles placed a label, because a culled label leaves no ink and "dropped" is otherwise
> indistinguishable from "drawn somewhere I did not probe". The crowded fixture puts the selected
> band SECOND in snapshot order, so a renderer with no priority rule keeps the wrong label and fails.
> It also carries an **END-CAP band**, sitting in the ~21 px window between a "Shepherd's Fold"
> plate's body (98.0 px) and its inked width (119.4 px), so a cull that measures bodies rather than
> whole plates fails on that band and only that band.

## An expedition's disc wears its MISSION's mark, and there are four of them

The disc is the icon view. Where the living land draws a trade party or an envoy as people
(`living-land.md`), no disc is drawn for it.

`BandMarkerRenderer._draw_expedition_body`: ⚑ scout · 🏹 hunt · **📦 trade** (arc #527).
One mission, one glyph, on all three surfaces it appears on — the map marker, the parties-strip row
(`HudFormat.PANEL_EXPEDITION_*_GLYPH`) and the band verb that launches it
(`HudComposeVocab.BAND_VERBS`) — so a party's mark means the same thing at every scale.

**A STATIONED PARTY IS THE FIFTH, AND ITS ART IS `expeditions/station.png`** (issue #774):
`MapView.EXPEDITION_STATION_MISSION` / `EXPEDITION_STATION_GLYPH` (⚓) key the lookup, and
`ExpeditionSprites.for_mission("station")` resolves the PNG; the glyph is the fallback on a null load.
`_draw_expedition_body` keys the art lookup on the mission — an unrecognised mission otherwise falls to
the scout FLAG and sprite. `map_preview`'s `map_expedition_art` frame stages one beside the scout
and trade parties, and asserts the station art resolves and differs from the scout's.

**A STATIONED PARTY ON ITS HOST'S TILE IS A BADGE, NOT A DISC.** `MapView.station_badges()` is the one predicate:
a player party with mission `station`, phase `stationed` and `expedition_destination_band` = a host whose DRAWN token
(the live band marker if seen, else the remembered ghost) stands on the party's own tile. `draw_primary_bands`
leaves such parties out of the tile's draw group (neither a back card nor counted in `×N`) and the host's token
wears the anchor badge instead (`_draw_station_badge`): a light disc with the station art (⚓ fallback) ON the
token's upper-left shoulder, like a notification badge on an app icon. Its centre sits `BAND_STATION_BADGE_OFFSET_FACTOR`
of the way to the stage glyph box's corner (so it overlaps the glyph at every zoom and stays ~1 token radius from the token's
centre), which is well inside the corner secondary slots: it adorns the BAND, never the hex corner a food-site icon
owns. The rim is the party's faction colour (`BAND_STATION_BADGE_RIM_WIDTH`), the disc and art are token-relative
(`BAND_STATION_BADGE_DISC_FACTOR` / `_SIZE_FACTOR`), gated on `ICON_MIN_DETAIL_RADIUS`, full alpha even on a ghost.
The party stays in `units`, so the select-then-cycle ring and Occupants still list it. A party on a different tile from
its host's drawn token (a stale ghost) is not badged and draws its own disc. `BandMarkerRenderer.station_badge_tiles()` / `station_badge_geometry()` report where the badge drew
(`harness-map-probes.md` → `map_station_badge`).

**THE MAP MARKER DRAWS ART, THE GLYPH IS ITS FALLBACK.** Scout, trade, station and envoy resolve bundled PNGs
through `ExpeditionSprites.for_mission` (`assets/icons/expeditions/` — the footprints, the cloth
bundle and the rolled hide, the band verb's `hud/` subjects redrawn in the map-marker house style),
drawn by `MapView._draw_marker_sprite` centred in the same dark disc and faction ring, in a box of
`EXPEDITION_SPRITE_SIZE_FACTOR` × the marker's diameter. The keyed PNGs carry their own padding, so
that box sits a little inside the ring where the glyph factor would overrun it. **Hunt has no art**
(the expedition hunt is being retired): it answers `null` and keeps its 🏹 through the glyph path,
as would any mission whose art failed to load. The party's mission-to-art key follows the glyph's
own default, so a party on none of the named missions reads as a scout on both faces. An envoy read as
a scout this way until it took its own branch and art (`MapView.EXPEDITION_ENVOY_*`).

**The phase decorations draw over whichever face the marker wears** (`_draw_expedition_phase_marks`),
and they stay gated on `is_hunt`. The green pip means *"carrying a haul HOME"*; and a trade party's goods are going the OTHER way, so it
therefore takes none of the hunt decorations. The awaiting-orders pulse is not a hunt decoration and
rings every mission that is waiting on the player's ORDERS (`HudFormat.awaits_orders`): a shipment or envoy parked in a camp waits on an answer, needs no command, and draws no ring (the pulse's animation clock follows the same test).

## The LETHAL-GROUND mark — a ⚠ on a band standing where the sim is killing people (issue #614)

**It is a STATE, not an event**, and that is what makes it cheap to get right: true while the band is
on that hex, gone the turn it moves off. No edge to gate, and none of the *"has it camped or is it
passing through?"* judgement an event would have needed — the question that killed an earlier
event-shaped proposal for the same problem.

`TileSurvivability.is_lethal` is the test, off the temperature `MapView` already decoded — one
authority behind the tile chip's ⚠, the temperature overlay's hatch and this mark. A hex with no
reading draws nothing: unknown is not deadly.

**UP-LEFT, AND THE QUADRANT IS THE WHOLE PLACEMENT DECISION.** Three marks already hang off a band
token and each owns a direction — the food-runway dot up-RIGHT (`BAND_FOOD_DOT_OFFSET_FACTOR`), the
nameplate BELOW (`_draw_band_banner` / `_draw_band_name_pill`), the over-cap count pill on the banner's right
end or bottom-right (`BAND_COUNT_BADGE_OFFSET`). Up-left is the one free corner. (The travel arrow
points wherever the destination is and can reserve nothing; it is a thin line and reads through a
glyph.)

**THE MARK IS BUNDLED ART, TINTED.** `_draw_band_lethal_mark` draws `SymbolSprites` `warn` (one white tone) through `_draw_marker_sprite` tinted `HudStyle.DANGER`, falling back to the ⚠ glyph when the art is absent. The overflow chip's `+N ⚠` (`MapView._draw_count_pill`) and a source badge's hazard suffix (`BandOverlayRenderer._draw_source_badge`, when the rung art draws) take the same art tinted `HudStyle.WARN` / the rung colour; the glyph stays in the string the harness reads. See `sprites-widgets.md` → "The symbols family".

### Two things the FIRST cut got wrong, and both needed a render to find

- **The offset must know the GLYPH's size, not just the token's.** It started as a fixed multiple of
  the token radius, which is fine at a huge zoom and puts the ⚠ straight on top of the tent the
  moment the glyph is drawn at a legible size. It is now pushed out along the diagonal by
  `token_radius + size × BAND_LETHAL_MARK_CLEARANCE_FACTOR`, so the glyph's BOX clears the token at
  every zoom.
- **The mark has its OWN detail gate, above `ICON_MIN_DETAIL_RADIUS`.** It first shared the banner's
  gate (16.0) with a 9 px floor under the glyph — and at that radius the ⚠ is not a warning triangle,
  it is a smudge indistinguishable from terrain. A dot or a nameplate survives being tiny; a
  pictogram does not. `BAND_LETHAL_MARK_MIN_RADIUS` (28.0) is where the glyph, which scales to
  `radius × 0.51`, reaches the ~14 px at which the triangle and its bar resolve. **There is no size
  FLOOR any more:** a floor draws an illegible mark rather than none, and has to fight the offset to
  stay off the token. Below the gate the TEMPERATURE OVERLAY's hatch is the map-scale answer to the
  same question.

> #### ⛔ THE HARNESS PROBE THAT PASSED WITH THE FEATURE DELETED
>
> The first `map_preview` assertion for this asserted the mark's ABSENCE at a far zoom **and passed
> with the LOD gate removed** — at that size the glyph is drawn and invisible either way. An absence
> is only worth asserting where a PRESENCE would have been visible, so the two LOD states now fit
> just either side of the gate (~29 and ~26.7) and the premise assertions state the measured radius.
>
> The colour probe was wrong too. `draw_string` antialiases, so a small ⚠ never reaches its own ink:
> measured, the closest pixel to `HudStyle.DANGER` inside the marked token's box was **0.192** away
> while bare khaki terrain was **0.235** — no threshold separates those. The discriminating property
> is REDNESS (`r − max(g, b)`), which measures ~100/255 on the glyph and ~18/255 on the terrain, so
> `_frame_marks_warning_near_hex` asks that instead and its margin sits clear of both.

## Key scripts

| Script | Purpose |
|--------|---------|
| `ui/MusterRenderer.gd` | The muster points as hex outlines just inside the hex edge in the player's colour (a second inner line on the default); a hover name via `names_at`. Fed by `MapView.set_muster_marks` |
| `ui/PlatedMark.gd` | The one plated size mark (camp home-guard row and unit symbol marks): `plate_rect`, `draw_above`, `draw_shield`, `fill_pill`; a translucent dark plate with no border, hugging its text |
| `ui/UnitSymbolRenderer.gd` | The map's unit symbols: `build_specs` (the pure model the harness asserts on), `draw_units` (grouping by hex, the battle ring, the deck or a lone symbol; one pass after the secondaries), `draw_symbol` (one symbol, also the legend's path). Holds only the `UnitSymbolStyle` interface |
| `ui/UnitSymbolStyle.gd`, `ui/NatoSymbolStyle.gd` | The symbol style interface (frame by affiliation, function icon, level mark, modifiers) and its one implementation, NATO / APP-6 |
| `ui/UnitSymbolIcons.gd` | The data-driven function-icon and modifier tables, procedural drawers |
| `ui/CommandRangeRenderer.gd` | A headquarters' command range as hex outlines: solid rim for full help, dashed where help ends, amber on its units outside full help. Fed by `MapView.set_command_range`. No icon or badge on a hex |
| `ui/ExpeditionSprites.gd` | Bundled art for the expedition map marker, keyed by mission id (`HudExpeditionVocab.EXPEDITION_MISSION_*`). `for_mission(mission) -> Texture2D`, `null` for hunt or an unknown mission, which is the renderer's cue to draw the glyph. The family's row is in `sprites-widgets.md` |

**A headquarters** (#956) wears `MODIFIER_HEADQUARTERS` and counts its own people (`hq_people` over
`hq_want`). One standing in a camp is part of the camp's symbol; anywhere else it draws and stacks like
a unit. Another people's (`kind` headquarters) draws the same way and can be attacked. The size marks
are the NATO row `• ••• I II X XX XXX XXXX` for levels 0..7 (`HudArmyVocab.LEVEL_MARKS`).

## MIGRATION MODE'S TWO MARKS — a 👣 on the band and a dashed ring on the herd (`docs/plan_roaming_bands.md`, #797)

Both are STATES of the confirmed hunt row's `move_with_herd` flag, read off the `labor_assignments`
each unit marker already carries; neither is edge-gated, and the band's own next step needs nothing
new (its travel line covers it).

- **The badge** (`BandMarkerRenderer._draw_band_follow_badge`): drawn on the active band when
  `MapView.unit_follows_herd` — ANY hunt row with the flag. It sits at the token's upper-right, on the
  food dot's diagonal but PAST it (`BAND_FOLLOW_BADGE_OFFSET_FACTOR`), and is gated on
  `ICON_MIN_DETAIL_RADIUS` like the nameplate. It draws the `HudSprites` `follow` hoofprint, which is
  pale, on a DARK disc (`PANEL_SOLID`) with an `INK` rim. **The 👣 glyph fallback keeps the LIGHT disc
  (`HudStyle.INK`) with a `PANEL_SOLID` rim, and that was measured**: the footprints are a dark
  colour-font glyph that ignores the tint, so on a `PANEL_SOLID` disc they vanished on the first render.
- **The ring and the arrow** (`SecondaryMarkerRenderer`): `MapView.followed_herd_ids()` — player bands
  only — is pushed each frame (`set_followed_herds`, the `set_hidden_source_state` pattern). A followed
  herd gets a thin dashed `SIGNAL` ring (`_draw_follow_ring`, `HERD_FOLLOW_RING_*`, drawn UNDER the
  glyph like the distress ring) and its orange migration arrow is drawn ALWAYS while followed, where
  it was drawn only on the hovered or selected herd. This supersedes the older "herds get no per-marker
  ring" note: that rule was about a selection ring diverging from the hex outline, and this ring is a
  standing state, not a selection.
- Frame and claims: `map_follow_herd` (`harness-map-probes.md`).

## HERD LORE'S SEASONAL-GROUND MARK — a hollow diamond at the herd's next grounds (#799)

A herd row carries `next_ground_x/y` (FlatBuffers `nextGroundX/Y`, `-1` = none) only when the viewer
knows Herd Lore and the herd is migratory. `SecondaryMarkerRenderer.draw_herd` draws a small hollow
`SIGNAL` diamond with a centre dot at that tile (`_draw_ground_mark`, `HERD_GROUND_*` in `MapView`),
distinct from the orange next-step arrow and the dashed follow ring. While the herd is followed, or
either end is hovered or selected, a dotted tether runs from the herd to it (`_draw_ground_tether`).

**A drawn mark always has its row on the hex card.** `draw_herd` records each mark it draws
(`herds_bound_for`), and `MapView.hover_info` puts those herds in the hover payload, so the card shows
the herd's name over `goes here next`. That holds on ground never seen, which otherwise has no card:
there the card is headed `Unexplored` and says nothing about the land.

**The ground tile is deliberately NOT fog-checked.** The server publishes it unfogged, so the marker
never gates on `_is_tile_visible` of the ground — only the herd's own tile (already required by
`draw_herd`). Colours are `static var`s filled in `apply_palette` (a `const` cannot read `HudStyle`).
Frames: `map_herd_lore_ground`, `map_herd_lore_ground_unfollowed`, `map_herd_lore_ground_hovered`
(`map_preview`).

## REMEMBERED BANDS — a tied people you cannot currently see keeps a ghost on the map

The Peoples tab lists a band at "Last seen at (x, y), turn N"; the map used to show nothing there.
`MapView.remembered_bands()` is the one rule (the draw and the hover tooltip both read it): one row per
**subject band** in the viewer's `connections` ties (`MapView.set_connections`, pushed by `Main` beside
`update_connections`) that has **no band marker drawn this frame** (`units`, fog-gated by
`_unit_hidden_by_fog` — a foreign band on a fogged tile counts as not drawn, so its ghost shows). Of
several ties to one subject — across every observer, each one a band of the viewer's people — the **freshest `last_seen_turn`** places it, equal turns going to the lower observer id (`HudBandLaborState.is_fresher_sighting`), so the ghost sits where the Trade ring and the sim's aim are. **A host the viewer has people
stationed with is drawn like any other**: its dimmed ghost token and name pill always draw. Our party stationed
ON the ghost's tile is badged onto it (see the expedition-disc section); a party on a different tile from the ghost
draws its own disc. Any other live marker sharing a ghost's hex stacks with it like any two tokens.
**The ghost fades by the AGE OF THE NEWS, never by tie
strength**: `news_age` = `HudConnectionsVocab.age_of(last_seen_turn, _current_turn)` (`MapView.set_current_turn`,
pushed by `Main` from the snapshot `turn`, which runs one ahead of every contact stamp — see
`band-city-panel.md` → the Peoples tab — so a band seen in the turn that just resolved is age 0), floored at 0, and
`BandMarkerRenderer.draw_remembered_bands` draws the nomadic stage sprite (`REMEMBERED_STAGE_ID` — the
real stage is unknown) desaturated (`REMEMBERED_GREY_AMOUNT`, a cached `ImageTexture` per stage) at
`lerp(REMEMBERED_MAX_ALPHA 0.7, REMEMBERED_MIN_ALPHA 0.25, clamp(news_age / REMEMBERED_FADE_TURNS, 0, 1))`
(`REMEMBERED_FADE_TURNS` = 30, the playtest lever; a plain `MapView` const because the client has no
display-tuning surface). Strength is how well you know them, not how fresh the news is, so it does not
touch the marker. Called right after `draw_primary_bands`, in the live `_draw`, so above the fog tint
(a terrain tint); no decorations. **A ghost names itself, in the live nameplate family, dimmed**: at/above
`BAND_NAME_PILL_MIN_RADIUS` the same NAME PILL (same font, anchor and `_name_pill_rects` footprint),
between that and `ICON_MIN_DETAIL_RADIUS` the scaled bar, nothing below — each at the ghost's own `news_age`
alpha (the ghost pill is one rounded `StyleBoxFlat`, because `_draw_pill_plate`'s rect-plus-circles overlap
would double up at alpha < 1). The text is `ConnectionsRoster.subject_label` (a raw BandId never shows), read
against the HUD's roster state that `Main` hands the map (`MapView.set_label_roster`); the border is
`MapView.faction_color(subject_faction)`, neutral when the tie carries none. **Live pills are reserved first**;
a ghost pill whose footprint hits any placed rect (live or ghost) is skipped outright, ghosts placing newest
`last_seen_turn` first then lowest `subject_band_id` (`BandMarkerRenderer.ghost_label_rects()` reports the
placed ones by subject band id). MAX stays under 1 so a ghost never reads "live"; MIN
stays above 0 so old news still shows faintly — the ghost leaves only when the edge drops off the wire.
`_tile_info_at` stamps `remembered_bands` (the tie rows on that hex); `Hud.show_tooltip` adds
`ConnectionsRoster.remembered_hover_line` (`HudConnectionsVocab.REMEMBERED_HOVER_FORMAT`, name via
`subject_label`): `Goosefen — last seen turn 21, may have moved`. Not clickable. Frame:
`map_remembered_bands.png` (`harness-map-probes.md`).

## The step a source holds is on its marker (issue #175)

A worked-source marker wears a small disc on its ring, **upper-left**, carrying the glyph of the step the
source HOLDS: a Tended patch, a Farm, a tamed herd, a Pen, a Ranch, a deposit's raised rung. Wild or
root ground wears none. The ring's other occupants are the crew plate below (`⚒N`, with the `⌃` can-climb
mark and the under-way rung's glyph), the build arc on the ring itself from twelve o'clock, and a herd's danger
dot at upper-right, which is why upper-left is where the disc goes.

- **It is read from data.** `BandOverlayRenderer.held_step_mark(source)` takes the highest reached quote
  (`RungQuotes.held`) and answers its verb's glyph (`FoodIcons.for_policy`, which falls back to the generic
  mark for a verb the table does not know) and its catalog label; a Pen at a size tier answers the tier's mark
  from `HudSelectionVocab.HELD_TIER_MARKS` (falling back to the rung's own) and the tier's label. A deposit
  working carries a rung key instead of quotes, so `held_working_mark` resolves it through `MapView.ladder_rung_catalog`
  and gives its branch's first rung no mark. A step the config adds is drawn with no client edit.
- **The disc draws the verb's bundled art where there is one** (`HudSprites.for_policy`, through `MapView._draw_marker_sprite`, sized `HELD_MARK_ART_FACTOR` of the disc's diameter), carried on the entry as `held_verb`; the glyph is the fallback, and a tier mark (the Pen's `★`) draws `SymbolSprites` `star` art tinted `HudStyle.INK`.
- **It rides the badge entry** (`held_glyph`, `held_label`), queued by `_queue_source_badge` and drawn in
  `flush_yield_labels` after the plate, so it exists only where the marker drew. A remembered hex draws no
  worked marker and therefore no mark; its rung is already redacted.
- **The map marker has no hover of its own** (a hover is the tile's, which already names the held step), so
  the label is carried on the entry for any surface that wants it.
- **Harness.** `map_preview` frames `map_held_tended_building_farm` (a Tended patch with a live Farm build:
  mark and arc together), `map_held_farm`, `map_held_pen`, `map_held_ranch`, and `_close` twins at the zoom the player
  works at, with assertions off the queued entries.


**THE STAGE A BAND WEARS IS ITS TRIBE'S (#176).** `HudFormat.settlement_stage_view(unit)` returns
`{id, icon, label}`: the tribe's `tribe_settlement_stage_*` (label suffixed with the member count from
`tribe_member_names`, `Village · 3 bands`) when the band is in a tribe, else its own
`settlement_stage_*`. The map token, the selection card's roster row and the Band panel header all read
it, so one band wears one mark everywhere.

## A WORKED PATCH OFF A GATHERING SITE wears the food marker (#979)

Seed Selection / Worked Land lets a band cultivate or farm fertile ground that carries no food module.
Such a patch is a `forage_patches` row plus a `forage` labor row, and `food_sites` (food modules) never
lists it, so it used to get no slot, no ring, no `⚒N` plate and no held-step disc, and the source
list's leader line ended at the bare hex centre.

- **The rule.** A tile one of the PLAYER's bands works with a `forage` row (`workers > 0`) and that
  has no entry in `food_site_lookup` gets a food marker. `BandOverlayRenderer.compute_worked_offsite_patches`
  resolves the sorted tile list; `MapView._draw` threads it in through
  `SecondaryMarkerRenderer.set_worked_offsite_patches` ahead of `compute_slots` (threaded, never held,
  like the workings hand-off), and `draw_worked_offsite_patches` draws it after the `food_sites` loop.
- **It rides the FOOD category under the same `food_key(x, y)`**, right after the gathering sites, so
  every consumer (`slot_of`, the worked ring, the badge, the held-step disc, the overflow roll-up)
  works unchanged and the category order stays sacred -> wonder -> food -> herd -> working.
- **The face is the generic forage face** (`face_for_food_site({})`), because that is what
  `compute_source_rows` already gives such a tile's row icon: the marker and its source-list row stay
  one face.
- **Worked only.** An unworked patch (even a built Farm) and a foreign band's patch stay unmarked (no marker; a hex another people works still wears that people's tile outline, see `overlay-channels.md`).
  Nothing is held across frames, so the world reset needs no entry. Harness: `map_offsite_farm_worked`.

## Wonders

`SecondaryMarkerRenderer.wonder_key(x, y, site_id)` carries the tile because one map holds several of the
same wonder; keyed by `site_id` alone they would share one slot and one anchor. Where the living land draws
the wonder the icon gets no slot (`living-land.md`).

## Sacred site holds slot 0

The player's sacred-ground urn is the FIRST secondary category (`sacred → wonder → food → herd →
working → store`), so on its hex it always holds `SECONDARY_SLOT_OFFSETS[0]` (upper-left) and every other icon
shifts down one slot. It counts toward `SECONDARY_VISIBLE_CAP`, so a hex with the urn shows at most two
other icons before the `+N` chip. It used to be drawn at the hex centre, under the band tokens, and a
band standing on its own sacred site hid it.

- **The tile set is one function.** `BandOverlayRenderer.compute_belief_places()` returns the distinct
  `belief_anchor_x/y` tiles of the player's bands with `has_belief_anchor`; `MapView._draw` threads it into
  `SecondaryMarkerRenderer.set_belief_places` ahead of `compute_slots` (the `set_worked_workings` hand-off)
  and `draw_belief_places` reads the same function, so the reserved slot and the drawn urn cannot disagree.
  `belief_key(x, y)` is the slot key. There is no fog filter: the player's own sacred site draws whatever
  the visibility.
- **FAR-ZOOM EXCEPTION.** `compute_slots` returns early below `ICON_MIN_DETAIL_RADIUS` and assigns nothing,
  but the urn has always drawn at every zoom, so `draw_belief_places` draws it at the slot-0 offset directly
  instead of asking `slot_of` — the one marker that does not follow the slot lookup.
- **Size and look** are the secondary icon size (`MapView.secondary_icon_size`): a dark disc that diameter,
  a `HudStyle.BELIEF` ring, the `BeliefSprites` urn (the `⚱` glyph as fallback). It draws under the band
  tokens, where it no longer collides with them. The reach outlines and `show_belief_place` are unchanged.
- **The urn is the fallback.** Where the living land draws the place (`living-land.md`), `belief_key` has an
  anchor, so it takes no slot and no urn is drawn. The urn is back below `ICON_MIN_DETAIL_RADIUS`, on ground
  the player has never seen, and wherever the land is not drawn.

## UNIT SYMBOLS — NATO-style, drawn procedurally (`UnitSymbolRenderer`, #850)

Every unit of the army section that has warriors and a hex (`UnitState.x/y`; the army root has none) is a
symbol on the map, beside the band tokens; other peoples' armies come from `sighted_armies`. **The renderer
knows no look.** It holds a `UnitSymbolStyle` (`UnitSymbolRenderer.style`, `NatoSymbolStyle` today) answering the
frame for an affiliation, the function icon for a key, the level mark and the modifiers, so a second style is
another subclass and touches neither the renderer nor the hex-click code.

- **Frame.** A rectangle is my people's unit, a diamond another people's; the fill is that faction's colour
  (`MapView.faction_color`). Broken edges mean routed, dashed edges and a faded fill mean last seen.
- **LOD** by hex radius, the existing thresholds: far (below `ICON_MIN_DETAIL_RADIUS`) frame and strength bar
  only; mid adds the function icon, modifiers and level mark; near (`BAND_NAME_PILL_MIN_RADIUS`) adds the
  name, or "N turns ago" on a last-seen army. **No soldier count is drawn on the map**: every soldier mark states a SIZE
  (the level mark, `HudArmyVocab.LEVEL_MARKS`) and a READINESS colour; exact figures are in the tile panel, the drawer card and
  the order of battle. A deck's count badge counts its cards (units plus the camp).
- **Strength bar.** MY unit's bar is `warriors / soldiers_want` clamped to 0..1 (`ArmyTree.staffing_share`; a want of 0 is
  full), filled in the unit's Readiness tier colour (`ArmyTree.readiness_tier([unit])`: `HudStyle.HEALTHY` Fresh / `WARN` Worn /
  `DANGER` Battered). A SIGHTED army's bar
  is warriors against the most this client has seen it field (a per-unit peak kept in the renderer, cleared on world
  reset), in the neutral `HudStyle.INK_DIM`, because its Readiness is not stated here (`SPEC_READINESS` absent).
- **One Readiness rule** (`ArmyTree.readiness_tier(units)`, tiers and cuts in `HudArmyVocab`): the sim's `readiness` of each unit
  (the share of its Strength it could field today), weighted by the unit's `strength` (a unit that states none counts as 1), read as a
  tier at the cuts `army_learning` publishes (`readiness_fresh_at`, `readiness_worn_at`; `HudArmyVocab.apply_learning` holds them as
  statics, called from `HudLayer.update_army_learning`, so the client restates no cut). The staffing and kit shortfall is not part of it: it stays the order of battle's amber "short" problem
  lines (`ArmyReport.is_short`). The warning flags (Hungry, Near breaking) never move the tier.
- **States.** Engaged: a pulsing ring on the hex (`0.5 + 0.5 sin` midpoint idiom, so a frozen harness clock
  draws it deterministically). Out of supply: an amber dot inside the card's top-right (marching or arrived units only).
- **THE DECK: a hex that holds TWO OR MORE items (units plus its camp) is ONE deck of same-size cards, at every zoom**
  (`UnitSymbolRenderer._draw_deck`, `has_deck(tile)`). **A lone unit is NOT a card**: a hex with one unit and no camp draws that
  unit's plain symbol (`_draw_lone`: frame, readiness bar under it, size plate above, caption below; no card, shadow or badge) at
  `LONE_HALF_SHARE` 0.30 of the radius (a 0.60-radii-wide frame, the width of a card). A lone camp is its token and home-guard row
  as always. A deck and a lone symbol share ONE anchor, `anchor_of`: the hex centre dropped `DECK_DROP_SHARE` 0.10 of the radius
  (into the empty lower half; the corner secondaries and their work tags own the upper half). Heading arrows start at that anchor.
  - **The card.** A rounded rectangle (`CARD_WIDTH_SHARE` 0.60 x `CARD_HEIGHT_SHARE` 0.46 of the hex radius, corner 8% of the
    width) on `HudStyle.PANEL_SOLID`, bordered in the item's faction colour (2.5% of the width, floor 1.5 px) over a soft
    shadow (alpha 0.55). Every inner measure derives from the card: the own symbol is fitted inside it (the card's width less
    padding, its height fitted into what the readiness bar leaves), the sighted diamond fits by height, the camp is its stage art
    at 0.8 of the card height (`BandMarkerRenderer.draw_camp_art`). The readiness bar (own, readiness colour; sighted, neutral) is
    inside along the bottom at mid zoom and above; far zoom draws the frame alone.
  - **The stack.** Top card centred; each further card up and right by 16% of the width (`CARD_BACK_STEP_SHARE`; at 9% a 2-card deck read as a thick border), at most `DECK_MAX_BACK` (2) drawn,
    darkened to 0.72; the deck is shifted down-left by half the total offset so it stays centred.
  - **Every symbol a unit draws on a hex is a card of its deck**: own army units, sighted armies (any people, scouts included) and the viewer's own scout parties (`SPEC_KIND` `scouts`, drawn from `_scout_parties`) all come out of `build_specs` and are grouped per tile, so a hex never shows two free symbols; only a single spec with no camp is the plain symbol. Own scout parties follow the own army units in ring order. A scout party is a unit stop in the re-click ring (`_units_on_tile` lists it), so selecting it (`selected_unit_id` equal to the spec's `SPEC_ENTITY`) puts its card on top. The plate on a scout party's card is the team mark `Ø`.
  - **Order.** Ring order is the camp, my units, then the sighted ones. The top is the selected band's camp or scout party, else the first unit
    of the lit army row's people (`selected_army_key` when `selected_tile` is that hex), else the first unit; the cards behind
    follow in ring order from the top, wrapping (`deck_rotation`), so a re-click rotates the deck.
  - **Badge.** More than one card: a dark disc with a light rim and the bold card count on the FRONT card's bottom-left corner
    (the one corner no back card covers). `UnitSymbolRenderer.badge_diameter`: at detail zoom 0.30 of the card width, floor
    `BADGE_DIAMETER_MIN` 16 px; below `ICON_MIN_DETAIL_RADIUS` the same share floored at `BADGE_FAR_DIAMETER_MIN` 5 px and capped
    at the card's height, and the count is printed only from `BADGE_TEXT_MIN_DIAMETER` 11 px (a smaller disc is a plain dot).
    `deck_bottom_extent` adds the drop and half the badge so the name pill hangs clear of it.
  - **One plate** above the farthest card's top edge describes the TOP card (`PlatedMark`): a unit's size mark, a camp's
    home-guard shield and mark (none when the camp has no guard). No plate below `ICON_MIN_DETAIL_RADIUS`. The camp's own home-guard
    row is not drawn when the camp is in a deck.
  - **Names.** The camp's name pill (or the mid-zoom banner) hangs under the deck whatever is on top (`deck_drop` lowers its
    anchor to the deck's foot); with no camp the top unit's caption hangs under the deck at near zoom; back cards print none.
  - **Draw order.** `MapView._draw` calls `draw_primary_bands` (a deck hex draws no token there), the secondaries, then
    `draw_units` (the decks and lone symbols), then `BandMarkerRenderer.draw_deck_overlays`. **A camp in a deck wears its
    decorations on the deck, not at the old token spot**: the food dot is a pip on the TOP card's top-right corner, the 👣 follow
    badge beyond it on the same diagonal, the ⚠ out along the up-left diagonal from the top card's top-left corner, the anchor
    badge ON that top-left corner, the travel arrow from the deck's centre, the nameplate under the deck. A camp with no deck keeps
    every one where it was (`_draw_band_decorations`'s `deck` argument; `NO_OVERRIDE` means the token geometry). The battle ring
    stays on the hex centre. Probes: `MapView.unit_deck_info(tile)` (`count`, `back_cards`, `order`, `top`, `card_rects`, `badge`,
    `plate`, `plate_kind`), `lone_unit_info(tile)` (`center`, `half`, `plate`, `bar`, `caption`), `camp_food_dots()`, `tile_has_deck`,
    `camp_on_tile`. The name pill hangs under the deck inside the hex's lower band: its top corners are inside the outline and its
    bottom edge above the bottom vertex, but its lower end caps can poke past the slanted lower edges (the pill is a fixed screen
    size). **A FLANK slot's crew tag (`⚒N`) sits BESIDE its icon, outward**, vertically centred (`BandOverlayRenderer._draw_source_badge`, `BADGE_FLANK_MAX_Y`): under a flank icon it hung into the pill's band and touched it, and above it the upper slot's icon is in the way; outward puts the tag over the neighbouring hex's side, which is legible and clear of the deck and pill. Other slots keep the tag under the icon (the cap is 3 slots, so only the left flank can sit beside the pill).
- **Heading arrow.** An own unit points at its target (the chased army's tile, else the target band's, else
  home for a returning unit); an enemy points the way it came from. Headings come from tile differences.
- **A garrisoned unit is not drawn** (`HudArmyVocab.is_garrisoned`), whatever its kind, in battle or not. A unit
  draws only out of garrison (marching, arrived, engaged, returning); a Squad sent out draws like any unit.
  **A unit walking to a new station is the exception** (`walk_turns_left > 0`, `ArmyStation.is_walking`): it
  draws as a symbol at its x/y (the sim sends the tile it has reached) with its heading arrow toward the
  `walking_to` band's tile (`UnitSymbolRenderer._own_target_tile`), and its tile-card row reads "Walking to <band> ·
  N turns" (`ArmyTree.armies_on_tile`). On arrival it is garrisoned again and stops drawing.
  Today the only garrison is a unit's band camp (status `home`); a city or barracks garrison is the same rule.
- **The home guard is a plated row ABOVE its band's token** (`BandMarkerRenderer._draw_home_guard_badge`; only for a camp whose hex holds no unit: in a deck the deck's plate states it when the camp is on top): a small
  shield filled with the readiness of the own units standing at that camp (`ArmyTree.home_guard`: leaf units whose
  station is that band and which are not walking, `ArmyTree.stands_at`, whatever their home band; status `home`; one standing no soldiers still counts while it WANTS some, so an emptied guard (its Readiness 0) draws a Battered shield, and a unit with neither wanted nor standing is no guard. `units_on_tile` keeps it too (`ArmyTree.is_emptied_guard`), so the tile panel lists it as its name and 0), no faction rim, then the size mark of the unit holding
  everything at home there (`common_ancestor`, the Armies row's rule; one Ten is `•••`, a Hundred whose two Tens are home is
  `I`). The row is centred on the token with its bottom `BAND_HOME_GUARD_ROW_CLEAR_FACTOR` (1.25) token radii above the
  token's centre plus `BAND_HOME_GUARD_ROW_GAP`, which clears the food dot (upper right, top at 1.18 radii) and the anchor
  badge (upper left, within the token's box); the name pill is below the token and the secondary slots are at the hex's
  corners and flanks, so the row meets none of them. A band that follows a herd wears the 👣 badge far out on the upper-right
  diagonal, which a long `XXXXX` plate can reach. Below `ICON_MIN_DETAIL_RADIUS` there is no plate and no mark: only the
  rimless shield, so the colour fills it. There is no home symbol (`KIND_HOME`, `HOME_ANCHOR`, `HOME_SCALE` are gone): a unit
  sent out leaves the row and is a field symbol, a unit back home rejoins it, from status alone. Own bands only — another
  people's home-guard figures are not sent to the client. Not a selection stop (the tile panel's Armies row lists the
  unit). Probe: `MapView.home_guard_badges()` (`rect`, `mark`, `readiness`, `fill`, `has_plate`).
- **The plated mark is ONE helper, `PlatedMark`** (`ui/PlatedMark.gd`, `draw_above`), used by the camp row and by the size
  mark above every unit symbol (own and sighted). **It reads as PART OF THE ICON**: a translucent dark fill
  (`PlatedMark.FILL`, alpha 0.5, so terrain shows through), NO border, padding just big enough for the glyphs (`PAD_X`,
  `PAD_V`), rounded ends, `MARKER_BADGE_FG` text at `MARKER_BADGE_FONT_SIZE`. The band NAME pill keeps its own border and
  padding. The plate sits `UnitSymbolRenderer.PLATE_GAP` (1px) above the frame's top edge (and above the deck's farthest
  card); it is lifted clear of the out-of-supply dot on the frame's corner only when the symbol shows that dot AND the
  plate is wide enough to reach it (`mark_bottom`). Its width hugs the content (the shield, when there is one, plus the
  mark). A unit's mark draws from mid zoom up (not at far zoom, so it matches the camp row). Every strength bar has a `UnitSymbolRenderer.BAR_OUTLINE_WIDTH` dark outline
  (`BAR_OUTLINE_INK`) so a full bar reads on any terrain.
- **One symbol per army and per recon party.** Our own marching and recon parties (`is_scout_party`) are not also
  drawn by `BandMarkerRenderer`. A foreign army or recon party never reaches it at all: the sim publishes it only as a
  sighted army, with no band row (`factions.md` -> the redacted row), so a foreign band token on a sighted army's hex is a
  real camp and is drawn (as a card of the hex's deck).
- **Look.** Solid saturated people-colour fill, outline widths scaled with zoom (`OUTLINE_*` consts), a 1.5:1 friend
  frame (`NatoSymbolStyle.FRAME_ASPECT`).
  The outline is near-opaque `OUTLINE_INK`, drawn as one ring of mitre-cut pieces (`_draw_edges`), not lines: flat-ended lines left a notch on each
  corner's outside, and square-capped ones overlapped there, which shows as a darker square wherever the ink is not fully opaque. (A half-opacity outline was tried and
  dropped: its inner half over the fill read as a second, darker-blue border inside the black one.)

**The function-icon table** (`UnitSymbolIcons.FUNCTION_ICONS`) registers the full APP-6 / MIL-STD-2525 land
set, each key mapped to a procedural drawer; an unknown key draws infantry, never a blank frame. Today every
unit is foot (infantry); the rest are reserved: infantry — foot (clubs, spears); field_artillery — archers,
slingers, javelins, later catapults and cannon; cavalry — light riders, horse archers; armour — chariots,
heavy horse, elephants; anti_armour — pikes; reconnaissance — scouts; engineer — sappers, siege builders;
supply — baggage train; transportation — pack animals, carts; medical — healers; signal — runners, signal
fires; intelligence — spies. Registered for completeness: mechanized_infantry, armoured_cavalry,
self_propelled_artillery, rocket_artillery, mortar, air_defence, maintenance, military_police, cbrn,
aviation_rotary, aviation_fixed, missile, special_forces, electronic_warfare. **Modifiers** (`MODIFIERS`):
headquarters staff (drawn automatically on a unit with subordinates), airborne, amphibious (boats, marines),
mountain, motorized, wheeled, ski. Approximated rather than copied from the standard: rocket artillery,
mortar, maintenance, cbrn, aviation_fixed, missile, signal, transportation and ski. `unit_symbol_legend.png`
(`tools/unit_symbol_legend.gd`, rendered by `map_preview`) shows every icon and modifier in both frames.

## Camp-under-attack marks and scout symbols (#850)

`CampStoryRenderer` (owned by `MapView`, drawn after the unit symbols) draws from the story controller's `map_story()` pushed through `Hud.camp_story_map_changed` to `Main` to `MapView.set_camp_story`: an **amber outline** in the hex of a camp an army closes on (`threatened_camps`: once per camp, and not where the hex holds a battle, whose own mark speaks) with an arrow from the army, the occupier's **flag** over an occupied camp, and the **battlefield**: a battle is drawn INTO its hex (`draw_battlefields`, before the band tokens, labels and corner icons, so it takes no slot): two swords at +-45 degrees (blade, guard, grip, pommel, scaled with the hex radius), a double outline just inside the hex edge (outer `BATTLE_OUTER_WIDTH`, inner `BATTLE_INNER_WIDTH`, constant SCREEN width) and a faint wash. The `battlefields` entries are `{id, tile, state}` read from `BattleController.battle_marks()`, never a second record; one hex's loudest state wins (`BATTLE_STATE_PRECEDENCE`). **The state is the ink**: `fighting` `DANGER` and pulsing on the `MapView._symbol_time` clock (the map redraws on it only while some held battle fights, `has_fighting`), `held` `WARN` and still, `fallen` dark red over a darkened hex, `watching` (an onlooker's) grey and dashed. **Three zoom levels reuse the map's own thresholds** (`CampStoryRenderer.detail_for`): NEAR at `ICON_MIN_DETAIL_RADIUS` and above (swords faint, wash light), FAR below it (swords strong, wash stronger), REGION below `TEMPERATURE_HATCH_MIN_RADIUS` (no swords; the hex filled with the state colour, pulsing while fighting, a single outline). A mark lasts the turn the battle was on the wire (a settled one for one frame) and every turn an unsettled one fights. The story is replaced whole. Harness: `map_preview` `_camp_story_marks_state` (the three zooms and the detail level each reaches) and `chapters/battle_marks.gd` (the state per outcome).

**Scout parties are NATO symbols too.** `UnitSymbolRenderer.build_specs` takes the viewer's own scouting expeditions (an expedition on none of the named missions; an `attack` march party is never one — `HudExpeditionVocab.is_army_march_party` is the one predicate, shared with `MapView._units_on_tile` and `BandMarkerRenderer.draw_primary_bands`, so a march party draws neither a recon symbol nor a band token, only its army's symbol) as `KIND_SCOUTS` specs: the `reconnaissance` icon, the APP-6 team mark `Ø` in the level slot (`LEVEL_TEAM`), a heading arrow to the army it follows (`expedition_follow_unit`), caption `Recon` when following and `Scout` otherwise. Another people's sighted scouts (sighted `kind` = `scouts`) are a diamond in their colour captioned `their recon`; a scouts entry never raises a camp warning. `kind` (`SightedArmyState.kind`, "army" or "scouts"; a scouts entry has `levelWord` "recon", status "following" and a synthetic unit key near 2^62 + band id) and `expedition_follow_unit` (`PopulationCohortState.expeditionFollowUnit`, the followed army's key in the same key space as `SightedArmyState.unit`) are decoded by `dict/battles.rs` / `dict/population.rs`. A scouts entry is targetable like an army (`OrderOfBattleController._targetable`) and its picker option and card read hands, not warriors. A following own party reads "Recon (following <army>)" in `DetailFormat.party_mission_label`, naming the army through `HudBandLaborState.sighted_army_name`.

## Stores (storage pit, granary, storehouse)

**The store is the last secondary category**, so no icon that exists moves. Its key is
`store_key(x, y, branch)` (`store:<x>,<y>:<branch>`): the pit and the granary are rungs of one branch
(`food_stores`), the storehouse is `goods_stores`, so a hex holds at most one of each. The places come from
the living land's own facts (`LivingLandLayer.store_places`, pushed in by `MapView._draw` ahead of
`compute_slots`), so an icon and a picture cannot disagree. Sorted on the key within a hex; an explored hex
shows them (they stay in the mist); where the land draws the store it has an anchor and takes no slot.
The icon is the store's `hud` mark (`storage_pit`, `granary`, `storehouse`) at the secondary icon size; one
going up is dimmed (`STORE_GOING_ALPHA`) and ringed: the ring is the build meter (`progress`, the tile row's
`build_fraction`), filling clockwise from the top over a faint whole ring (a stalled one is a whole red ring), at the build edge's width and full strength over the dimmed icon, red when `stalled` (the row names a
`build_blocked_reason`, or is queued with no `builders_staffed`; a tribe's levy raising it is never red). Where the land draws the store, a going-up one carries a `NN%`
plate at its mark with the same edge (`BandOverlayRenderer.draw_build_edge`), put away with the other counts.
Stores count toward `SECONDARY_VISIBLE_CAP`; the `+N` chip rolls up worked sources only, so a hidden store adds no mark.
