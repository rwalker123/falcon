---
paths:
  - "clients/godot_thin_client/src/scripts/ui/{BandMarkerRenderer,SecondaryMarkerRenderer}.gd"
  - "clients/godot_thin_client/src/scripts/ui/{IconSprites,FoodIcons,SiteSprites,StageSprites}.gd"
  - "clients/godot_thin_client/src/scripts/ui/{UnitSymbolRenderer,UnitSymbolStyle,NatoSymbolStyle,UnitSymbolIcons,CampStoryRenderer}.gd"
---

<!-- Extracted verbatim from lines 1553-1605 of clients/godot_thin_client/CLAUDE.md at blob 20553fb8f9b193b80338a8c06765d511b81b601e
     (the PRE-SPLIT original — read it with `git cat-file blob 20553fb8f9b193b80338a8c06765d511b81b601e`;
     clients/godot_thin_client/CLAUDE.md itself is now the hub, where the routing table lives).
     Regenerate with scripts/split_claude_md.sh -->

# Map markers (MapView hex-icon stack UX)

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
- **SECONDARY — herds / food sites / wondrous sites / worked WORKINGS** ring the hex in **fixed edge
  slots**
  (`SECONDARY_SLOT_OFFSETS`, near the hex corners), computed once per frame in
  `_compute_secondary_slots` by category priority **sacred → wonder → food → herd → working** (an army claims no slot) (sequential fill,
  so icons never jump frame-to-frame). Cap `SECONDARY_VISIBLE_CAP` (3) visible icons; extras
  collapse into a `+N` overflow chip (`_draw_secondary_overflow`). Glyphs drop the old dark
  backing disc for a 1px drop shadow (`_draw_marker_glyph`). Herd migration arrow is thinner
  and only drawn on the hovered/selected herd tile. The `×N`/`+N` pills share `_draw_count_pill`.
- **A unit symbol's fan is NOT in that slot system.** `UnitSymbolRenderer.fan_anchor_for` answers the hex centre at every
  zoom, so the fan stands where the band token stands and a herd, food site or working keeps its slot (the urn keeps
  slot 0). `prepare()` builds the frame's specs and takes no part in `compute_slots`. `MapView._draw` paints the unit
  symbols after `draw_scout_markers`; the heading arrows are drawn from the symbol's position and follow it, the battle ring
  stays on the hex centre (`CampStoryRenderer` holds no unit anchor).
  Workbench lever: the Workbench manifest tunes sim config only.
- **States.** Engaged: a pulsing ring on the hex (`0.5 + 0.5 sin` midpoint idiom, so a frozen harness clock
  draws it deterministically). Out of supply: an amber dot (marching or arrived units only). Several units on a
  hex fan like the band stack with `×N` past three, anchored at the hex centre where the band token draws. Only the front
  card prints a caption.
- **At every zoom the stack is at the centre and the selection decides what is on top.** `MapView._draw` calls
  `draw_units(…, true)` BEFORE `draw_primary_bands` for the hexes where `band_on_top` is true (`selected_unit_id` is a band
  standing on that hex), so that token covers the stack, and `draw_units(…, false)` after the secondaries for every other
  hex, so the units cover the token by default. **A camp's captions are not part of the token**: `BandMarkerRenderer` draws
  the token and its decorations in `draw_primary_bands`, and the home-guard row, the name pill or banner and the `×N` chip
  (`StackPhase.CAPTIONS`) either at once, or, on a hex where `unit_stack_over_band` is true, in `draw_deferred_captions`
  after the second unit pass, so the camp stays named and its guard readable over the unit that covers its tent. **The unit's
  size plate clears the home-guard row**: a hex whose camp wears a row hands its front cards `SPEC_MARK_CEILING`
  (`BandMarkerRenderer.home_guard_row_rect` top less `MARK_ROW_GAP`), so the plate rides above the row and the two never
  overlap. Within a fan, `fan_front_first` puts the people named by
  `selected_army_key` ("own" / "other:<faction>") first when `selected_tile` is that hex; otherwise the order stands. The
  renderer reads both from `MapView` and holds no copy, so a re-click redraws the order. Probes: `MapView.unit_fan_anchor`,
  `unit_fan_order`, `unit_fans_beneath_bands`, `unit_front_mark_rect`, `deferred_caption_tiles`.
- **Heading arrow.** An own unit points at its target (the chased army's tile, else the target band's, else
  home for a returning unit); an enemy points the way it came from. Headings come from tile differences.
- **A garrisoned unit is not drawn** (`HudArmyVocab.is_garrisoned`), whatever its kind, in battle or not. A unit
  draws only out of garrison (marching, arrived, engaged, returning); a Squad sent out draws like any unit.
  Today the only garrison is a unit's band camp (status `home`); a city or barracks garrison is the same rule.
- **The home guard is a plated row ABOVE its band's token** (`BandMarkerRenderer._draw_home_guard_badge`): a small
  shield filled with the readiness of the own units at home on that camp (`ArmyTree.home_guard`: leaf units with that home
  band and status `home`; one standing no soldiers still counts while it WANTS some, so an emptied guard draws a CRITICAL shield, and a unit with neither wanted nor standing is no guard. `units_on_tile` keeps its own `warriors > 0` rule, so the tile panel does not list an emptied guard), no faction rim, then the size mark of the unit holding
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
  mark above every unit symbol (own and sighted). The plate is the band name pill's: `MapView.MARKER_BADGE_BG` fill,
  `MARKER_BADGE_FG` text at `MARKER_BADGE_FONT_SIZE`, `BAND_NAME_PILL_PAD_X` padding and `BAND_NAME_PILL_BORDER_WIDTH`,
  with a faint `HudStyle.INK_FAINT` border instead of the faction colour. Its width hugs the content (the shield, when
  there is one, plus the mark). A unit's mark draws from mid zoom up, as before (not at far zoom, so it matches the camp
  row), clear of the out-of-supply dot. Every strength bar has a `UnitSymbolRenderer.BAR_OUTLINE_WIDTH` dark outline
  (`BAR_OUTLINE_INK`) so a full bar reads on any terrain.
- **One symbol per army and per recon party.** Our own marching and recon parties (`is_scout_party`) are not also
  drawn by `BandMarkerRenderer`. A foreign army or recon party never reaches it at all: the sim publishes it only as a
  sighted army, with no band row (`factions.md` -> the redacted row), so a foreign band token on a sighted army's hex is a
  real camp and is drawn. At most one symbol is drawn per hex (the top unit,
  `x N` fan above the tent when a band token holds the hex), and a unit's caption is dropped on a band-token hex so it
  never meets the name pill.
- **Look.** Solid saturated people-colour fill, outline widths scaled with zoom (`OUTLINE_*` consts), a 1.5:1 friend
  frame (`NatoSymbolStyle.FRAME_ASPECT`).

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

`CampStoryRenderer` (owned by `MapView`, drawn after the unit symbols) draws from the story controller's `map_story()` pushed through `Hud.camp_story_map_changed` to `Main` to `MapView.set_camp_story`: a **dashed reach ring** (`REACH_RING_HEXES`) round a camp an army closes on with an arrow from the army, the occupier's **flag** over an occupied camp, and a **battlefield mark** that fades over `BATTLEFIELD_MARK_TURNS`. The story is replaced whole.

**Scout parties are NATO symbols too.** `UnitSymbolRenderer.build_specs` takes the viewer's own scouting expeditions (an expedition on none of the named missions; an `attack` march party is never one — `HudExpeditionVocab.is_army_march_party` is the one predicate, shared with `MapView._units_on_tile` and `BandMarkerRenderer.draw_primary_bands`, so a march party draws neither a recon symbol nor a band token, only its army's symbol) as `KIND_SCOUTS` specs: the `reconnaissance` icon, the APP-6 team mark `Ø` in the level slot (`LEVEL_TEAM`), a heading arrow to the army it follows (`expedition_follow_unit`), caption `Recon` when following and `Scout` otherwise. Another people's sighted scouts (sighted `kind` = `scouts`) are a diamond in their colour captioned `their recon`; a scouts entry never raises a camp warning. `kind` (`SightedArmyState.kind`, "army" or "scouts"; a scouts entry has `levelWord` "recon", status "following" and a synthetic unit key near 2^62 + band id) and `expedition_follow_unit` (`PopulationCohortState.expeditionFollowUnit`, the followed army's key in the same key space as `SightedArmyState.unit`) are decoded by `dict/battles.rs` / `dict/population.rs`. A scouts entry is targetable like an army (`OrderOfBattleController._targetable`) and its picker option and card read hands, not warriors. A following own party reads "Recon (following <army>)" in `DetailFormat.party_mission_label`, naming the army through `HudBandLaborState.sighted_army_name`.
