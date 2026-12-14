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
- **Units claim no slot.** A unit's deck stands at the hex centre at every zoom (see the deck bullet below), so a herd, food
  site or working keeps its slot (the urn keeps slot 0); `UnitSymbolRenderer.prepare()` builds the frame's specs and takes no
  part in `compute_slots`.
  Workbench lever: the Workbench manifest tunes sim config only.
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
  - **Order.** Ring order is the camp, my units, then the sighted ones. The top is the selected band's camp, else the first unit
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
  Today the only garrison is a unit's band camp (status `home`); a city or barracks garrison is the same rule.
- **The home guard is a plated row ABOVE its band's token** (`BandMarkerRenderer._draw_home_guard_badge`; only for a camp whose hex holds no unit: in a deck the deck's plate states it when the camp is on top): a small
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
  real camp and is drawn (as a card of the hex's deck).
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
