---
paths:
  - "clients/godot_thin_client/src/scripts/ui/hud/{TribeRoster,TribePage,TribePicker,hud_tribe_vocab}.gd"
  - "clients/godot_thin_client/tools/ui_preview/chapters/tribe_panel.gd"
  - "clients/godot_thin_client/tools/ui_preview/chapters/city_panel.gd"
  - "clients/godot_thin_client/tools/ui_preview/chapters/settlement_progress.gd"
---

# The tribe on screen (#863)

`docs/plan_labor_at_scale.md` → "The tribe on screen" is the design. This file states how the client holds it.
A tribe is a formed group of the player's own bands; its identity is `tribe_id` (0 = none), carried on every
member's cohort dict with `tribe_member_bands` (band ids, parallel to `tribe_member_names`), `tribe_levy_ceiling`
(0 not in a tribe, 1 none, 2 low, 3 normal, 4 high), `tribe_works` and `tribe_proposal`. A labor row carries
`for_tribe` and, on the Scout row, `scouting_stretch`. `tribe_name` already ends in "tribe".

## The subject walk

- The Band panel's ◀ ▶ walks `[faction page] + one entry per top-level subject` (`TribeRoster.subjects`): a band in no
  tribe is its own entry, a tribe is ONE entry at its first member band's place in player-band order.
- **While a member band's own panel is up ("drilled in") the walk is that tribe's members only**, and the count reads
  n/N of them. Drilled-in means the panel shows one band that carries a `tribe_id` and is not on an aggregate page.
- A band clicked on the map is always that band's own panel; the map never opens the tribe page.
- The tribe page is `BandPanelController._tribe_page_id`, the faction page's twin: a fact about what the panel shows,
  re-resolved by `tribe_id` each snapshot, with `panel_band()` left alone. A tribe that dissolves under the page falls
  back to its first former member's band panel (`_tribe_former_members`). Every gate that greys for the faction page
  asks `_is_aggregate_page()`; `is_faction_page()` answers it too, so a passive redraw cannot steal the page.
- The tribe page and the faction page move no camera.

## Drill-in

A member's panel is titled `Greyfen band` and is otherwise its ordinary panel plus a breadcrumb above the
title, `‹ Reedwater tribe`
(`BandCityPanel.set_breadcrumb`, `breadcrumb_activated`), which renders the tribe page. A member's
Scouting range is read-only there, `+N tiles · set by the tribe`; the stepper lives on the tribe page and reaches
`tribe_scout_requested` through `_emit_tribe_scout`, addressed by the first member. A labor row with `for_tribe` wears a
`for the tribe` mark beside its name on every Band panel (`_add_for_tribe_mark`, in the four row builders).

## The tribe page (`TribePage`)

Four zones, `Tribe`, `Work`, `Military` and `Peoples` (`CITY_ZONE_LAYOUT` names the first `City`; Peoples is "The
Peoples tab" below); `MILITARY_ZONE` is
`ZONE_SPEC_BEYOND_THRESHOLD`, so it is a column of its own on a wide dock and does not move the width at which the
page tabs. The Tribe zone: the totalled People bar; the Food vital (stock and net summed; turns are
summed stock over the summed `food_need`, since a tribe has no sim runway); the tribe's one scouting range (stepper
clamped to `scouting_range_max`) with one line under it, either `N scouts out, all +T tiles watched` (every member's side
watched; N is the sum of the Scout rows' `workers`, which already counts heads lent to another member's side, so lent
heads are never added again; the tooltip names the cover, `Rushford is covering part of Duskmere's side`, from the
rows' `scouts_lent` and `scouts_borrowed`, joined `A and B` / `A, B and C`) or, amber, the first member whose side is
still short (`Not enough scouts: Greyfen's side sees only +1 of +2 tiles`, or `... Greyfen's side is unwatched` at reach
0; `scouting_reach` already includes what was lent to that member). Members with `scouting_stretch` 0 have no side and
are ignored. `scouting_stretch` is a fraction (the member's share of the edge), read as a float: an `int()` of it read
every share below 1 as 0 and the line counted no scouts. A member's own Scout card states the tribe's range in tiles,
not a head count, so lent heads do not change it. No morale, growth or other per-band vital on the page.

The Work zone: a Bands section, then Shared works.

- A band line: a `DisclosureTriangle` fold, the underlined name (drills in), `N jobs · N for the tribe · N idle` (zero
  parts dropped; standing roles are not jobs; "for the tribe" is a ROW count), and the crew number over a three-way bar
  (at home / for the tribe / idle). The number is the band's own People-bar total (`people_split`: working + idle), so
  builders and the bench are in it. *For the tribe* = workers on `for_tribe` rows + the builders on those rows' declared
  builds (read off the source by the board's own keys, once per source) + this band's builders on a road at a `route`
  shared work, capped at `builders_of`; *at home* is working less that; *idle* the split's. The bar's tooltip carries the
  same sentence. Fold state is
  `_tribe_open_folds["<tribe_id>:<band_id>"]`.
- **Both zones' scrolls fill their zone host and declare no height** (`_build_tribe_zone_scroll`): a measured minimum
  goes stale while the header settles and pushes the list's bottom past the panel. Asserted on the left, right and bottom
  docks with every member opened.
- **Both tribe zones keep the band page's inset, and nothing in the Work zone may ask for more width than the zone.**
  The inset is the card's: the zone host sits 12px inside each edge of a card that is exactly the strip the dock
  reserves (440 on a vertical dock). The header's second line (`3 bands · gathering place (13, 11)`, a city's `4 wards`)
  rides the position slot, which trims with an ellipsis and carries its whole text on a tooltip; an unclipped label
  there once set the header row's minimum past the card's width. The second line names no leader: the leader block is
  directly below it. The Work zone's scroll has horizontal scrolling off, so it
  reports its content's minimum width as its own; content wider than the zone makes the scroll wider than its zone host
  and the host clips the right edge, while the card keeps its width. A band line's name is a button that shrinks to its
  text, so an unclipped sim-minted name was such a width: `TribePage.clipped_name` cuts it at `BAND_NAME_MAX_CHARS` with
  an ellipsis and the full name stays on the button's tooltip. Asserted in `tribe_panel`: on the left and right docks the
  tribe page's zone host has the band page's left and right inset and its card the band page's width (`_assert_same_inset`,
  both tabs); with every member opened, a chief's orders opened, a long herd name and a name longer than the dock, the
  stack's minimum width and the scroll's width are within the zone host's width (the check is against the zone host,
  never the card). The same claims are made on the real Rushford / Millstone / Duskmere bands of a playtest export
  (`tools/ui_preview/fixture_rushford_tribe.json`): opened, every order fold opened, the workless members opened, folded
  again after scrolling to the bottom (no scrollbar, offset 0). The widest content is 308 of the 420px zone.
- **The Work content is shared with the faction page at every level**: `TribePage.faction_mode` draws the top-level list
  (one box per city, tribe and lone band, head `WORK`, a flag glyph per box), and an opened city or tribe there is THIS
  page's own Work content, built by `BandPanelController._group_work_page` (the one wiring `_render_group_page` also uses)
  with `nested_kind` set so its folds key on `fc<city>:<band>` / `ft<tribe>:<band>`, see `band-city-panel.md` -> "THE PAGE
  IS READ-ONLY". The box grid's column count is taken from the widest name (`_bands_min_width`), so a name never clips
  while the zone has room.
- An opened line is `_build_tribe_band_rows(band)`: the Work zone's own producers (`_work_section_items`) and row
  builders, so a row cannot differ from the band's own page. Rows open the source's sheet as they do there; the work
  inspector is not mounted on the tribe page.
- Shared works: one row per `tribe_works` entry: branch label and `(x, y)`; the target rung (or the standing one when
  `target_rung` is empty); the workers on it, `N of M workers` where `M` is what the work wants now (`TribePage.work_wants`: the build's
  `builders_cap` while it builds, else `upkeep_workers_needed`, as the tile card reads them) and a bare `N workers` where
  the wire has no such figure. The work is the tribe's, so the row never says whom it is handed to; its hover lists each
  band that sends workers, `Greyfen 3` per line (`TribePage.senders_of`, read off each member's own `for_tribe` labor
  row on the work's tile - a `roadwork` row for a `route` work, a `tile` row on the branch otherwise); a `✕ Stop`.
- The Guard box (#983) says where the guard STANDS and never lists units: `<N> soldiers[ in <k> units]` with `at <band>` /
  `at <n> bands` (wards for a city) from `ArmyStation.where_of`, a unit away reading its status line in amber as before,
  and an amber `GuardWalking` line (`<k> unit(s) walking to a new garrison`). Each Defence box counts the soldiers STANDING
  in the camp (the cohort's `stationed_soldiers`, whatever their home band), and when none stand there but a unit walks to
  it, amber `<unit> on the way · N turns` replaces `no soldiers`. Stationing itself is done only in the order of battle.

**The Military zone** (`TribePage.build_military_zone`) holds the Guard box, then the Defence boxes. Its box grid
takes its width from `military_zone_width`. The Guard box carries the levy ceiling, a four-way option picker, and
names the tribe's guard **whenever the guard unit exists** (`ArmyTree.guard_unit`), never on its soldier count: the
sim gives every tribe a guard each turn and removes it only with the tribe, so a guard at 0 soldiers (new, or wiped
out) is the normal case the box must serve. It reads `N soldiers`, or `N of M soldiers` while the guard wants more
than stand (`ArmyTree.guard_want`), plus `Order of battle →`, which opens the full view on
`ArmyTree.guard_open_target` (the guard's one Squad, so its soldier stepper is in front of the player). No guard unit
(a sub-turn gap) leaves the Levy picker alone in the box. A Defence box's `⚠ N short of weapons` alert is behind the
tab, so the Military tab wears a hot badge counting the camps that show it (`camps_short_of_weapons`); every other
page clears it.

## The Peoples tab (#844)

The tribe and city pages declare a last zone, `ZONE_PEOPLES` (not narrow-only: a tab after Military on a side
dock, the last column, of `ZONE_PARTY_WIDTH` on a wide dock). `BandPanelController.build_group_peoples_zone`
fills it: what waits on our answer for every band of the people (`DealingsRoster.build_group_treaty_block`,
the same rows as a band's), then `PeoplesDiplomacy` in `MODE_FULL`. It is about the whole people, so every
tribe's and city's page shows the same. The badge is the number waiting (hot), else nothing. A frame that
moves its source (`_group_peoples_source_of`) re-renders the page from `refresh_connections`. The block is
whole on a side dock and flow blocks on a wide one (`_mount_group_block`). Rationale for who may demand and
where: `warn-off.md` -> "Who may warn off, and where".

## The `Band:` picker (tile card)

`DrawerComposeController._build_band_picker(…, tribe)` takes a tribe context only from the two cards that start a shared
work: the road ladder card and the tile build sheet. The hunt, forage and deposit sheets pass none and stay a flat list of
bands. With a tribe present `TribePicker.build_row` lists the tribe in place of its members; the fold is the
pulldown's LAST ENTRY (`HudTribeVocab.PICKER_FOLD_SHOW_ENTRY` / `_HIDE_ENTRY`, the same words the Production strip's
pulldown reads), not a triangle beside it. Picking it flips the fold and re-renders the card without reopening the list (as Production does);
the closed face keeps naming the current pick. Opened, the fold lists the members indented beneath. The fold
(`_tribe_picker_open`) starts closed each time a card opens.

- **Default:** the tribe, unless the Band panel is drilled into a member of it. Tile sheet: that member becomes the
  default band; a band that already crews the tile branch also keeps its own row. Road card: the nearest band's tribe,
  unless the road has a keeper in the roster or the panel is drilled into a member of that tribe (old nearest default).
- A tribe pick is addressed by the first member (`TribeRoster.address_band`) for gear, hands and strip reads.
- **Commands, tribe picked:** a road grade or pave sends `tribe_work <f> <b> route <x> <y> <rung>` with the catalog's
  rung id (`route:dirt_road` / `route:paved_road`, off `route_rungs()` by verb, `HudTribeVocab.ROAD_VERB_RUNGS` as the
  fallback); a tile rung sends `tribe_work <f> <b> <branch> <x> <y> <rung_key>` (`RungCardController.open_tile_track`'s
  `tribe` argument, `rung_key_of_verb`); the build sheet's button sends `tribe_work <f> <b> <branch> <x> <y> <first rung>` (the rung named, since a work with no rung only places the branch's root), or
  `tribe_work <f> <b> stop <branch> <x> <y>` while the tribe holds that work. The rung card's stop-building link, opened
  for a tribe, sends that same stop (`COMMAND_STOP`): a `tribe_work` line with no rung reads to the sim as "keep the
  target", so a rung-less line would leave the build running. No crew stepper is drawn on the sheet, for a tribe or a band.
- A member picked: the old commands (`build …`, `assign_labor`).
- Every tribe command leaves through `tribe_command_requested` (`{action, faction, band_id, …}`), relayed by `Hud` and
  spelled by `Main.format_tribe_command`; `tribe_levy <f> <b> none|low|normal|high` and the tribe page's Stop share it.

## "Toward <stage>" (`settlement_progress`)

Every own band row carries `settlement_progress`: its settlement's NEXT stage (the tribe's if the band is in one, else
the lone band's) and what that stage asks; a `*_need` of 0 means it does not ask that criterion, `stage_id == ""` means
nothing to show (top stage, a standing city's ward, a foreign band). `TribePage.build_settlement_block` draws it once:
a header (`StageSprites` art, else the stage emoji, then `Toward City`) and one row per asked criterion, each a head
line (label, `have / need`, `✓` when met) over a thin `ProgressBar`. People reads `people_linked / people_need`
(only linked bands count toward a city) with a quiet `N more in bands not linked yet` while `people_linked < people`.
Store has no bar unless building: met is the name with `✓`, building a bar at `store_build_fraction` labelled
`Granary · building`, otherwise `Needs a granary` in WARN plus `(has Storage pit)` when `store_have_label` is set. Food
and belief are plain bars. A met row is HEALTHY with a full bar. The tribe page reads the address band's block, at the
top of the Tribe zone; the band page shows it for a band whose `tribe_name` is empty (a member's own page leaves it to
the tribe's). Handles and words are `HudTribeVocab.SETTLEMENT_*`.

## Production overlay

`ProductionScope.entries` lists the tribe in place of its members with the same fold (`TribePicker.entries`). A picked
tribe scopes the overlay to it and its detail panel shows the benches list, whose tribe lines are
`ProductionBenchListView._tribe_lines`. ◀ ▶ walk the top-level entries, and a selected member's walk is its tribe's
members. The header ⚒ pressed on the tribe page launches the overlay on the tribe's scope (`HudTribeVocab.OPEN_TRIBE_KEY`).

## The orb row

`AttentionController.tribe_proposal_attention` raises ONE row per `tribe_id` whose first member carries a
`tribe_proposal` with a non-empty key, locating at its `tile_x, tile_y`. The sim publishes `title`, `purpose` and `text` on it
(`Storehouse` / `For Duskmere's goods` / `Build it at (17, 11)?`; a road reads `Road` / `From Pinewold to Greyfen` / `Build it?`); no
key has a fallback. The row's label is `<title> · <tribe name>` for every kind (`HudTribeVocab.ORB_LABEL_FORMAT`), its detail the
`purpose`, and the block's sentence the `text` as published, with no tribe name in front. Approve's tooltip is `Work starts at once.`
and the dock line on approving is `The tribe will build it.` (`HudTribeVocab.ORB_APPROVED_MESSAGE`). The block carries the tribe flag; `TurnOrb._on_proposal_pressed` passes it through `proposal_action_requested` and
`Main.format_chief_proposal` answers it `tribe_proposal <f> <b> approve|defer <key>`, never `approve_proposal`.

## A city on screen (#865, `docs/plan_city_from_tribe.md` §9)

A city is a layer over a tribe's bands, and the client shows it INSTEAD of the tribe: the city's bands ARE its tribe.
Every own band of a city is a **ward** and carries `city_id` (0 = not a ward), `city_name`, `city_ward_bands` /
`city_ward_names` (parallel, sim order), `city_mayor_name` / `city_mayor_kind` (1 mayor, 2 city assembly),
`city_stage_*`, `city_failing_turns` / `city_grace_turns`, `city_short_of` (bits 1 people, 2 granary, 4 food, 8 belief)
and `ward_focus` (0 none, 1 food, 2 crafts, 3 learning, 4 belief). A band that is not a ward carries the join clock
(`city_join_turns`, `city_join_offer`, `city_join_target(_name)`, `city_join_turns_left`). Every key is a const in
`HudTribeVocab` (`KEY_CITY_*`, `KEY_WARD_FOCUS`), and so is every word (`CITY_*`, `WARD_*`, `MAYOR_*`, `ALDERMAN_*`,
`JOIN_*`).

- **Switcher.** `TribeRoster.subjects` gives a city ONE `kind: "city"` entry named by `city_name`, carrying the city's
  `tribe_id` and its wards in `city_ward_bands` order (`TribeRoster.wards`); a tribe entry lists only its non-ward
  members, so a tribe never shows twice. `is_member` stays `tribe_id != 0`, because the Mayor is the tribe's leader and
  the leader's proposal row (`tribe_proposal_attention`) still keys on the tribe.
- **The city page is `BandPanelController._city_page_id`**, the tribe page's twin keyed by `city_id` (a lone chiefed
  band is a city with no tribe behind it, so the key cannot be `tribe_id`). `render_city` and `render_tribe` share
  `_render_group_page`; `render_tribe` of a tribe whose bands are wards renders the city, so a caller holding a
  `tribe_id` (the tile card's shared-works landing) lands on the right page. Every gate asks `_is_aggregate_page()`.
- **`TribePage` in city mode** (`city_mode`): the header is `<name> City` over `3 wards`
  (`HudFormat.city_subtitle`); the Tribe zone opens with ONE amber line while `city_failing_turns > 0`, `Failing: short of a
  granary · 14 turns left` (`TribePage.failing_text`: the `city_short_of` bits named in the row's own order and joined
  `A, B and C`; turns left = grace less failed, never below 1); the Work zone's Bands section is the **Wards** list: each
  line is the band line (fold, underlined `<name> ward` link that drills in, sub line, crew bar) plus a
  `Focus [None|Food|Crafts|Learning|Belief]` picker whose pick leaves through `tribe_command_requested` as
  `{action: city_focus, focus: <token>}` addressed by THAT ward, spelled `city_focus <f> <band> <token>` by
  `Main.format_tribe_command`. A ward on Learning or Belief with no idle workers wears the amber
  warning mark beside the picker (`WARD_FOCUS_NOBODY_TIPS`): only idle workers teach or hold rites.
  Fold keys are `c<city_id>:<band_id>`. Works, levy and scouting are the tribe's, unchanged.
- **Drilled in.** A ward's panel is titled `Greyfen ward` (`TribeRoster.qualified_band_name`), with the breadcrumb
  `‹ Reedwater City` (which renders the city page), and the drilled walk is the city's wards.
  `HudFormat.band_leader_phrase` words a ward's head by §6: `Alderman Orrin` / `Ward council — Orrin speaks`, and for the
  seat ward (`HudFormat.is_seat_ward`: its `leader_name` equals `city_mayor_name`, and the city's post is not merely
  stood in for) `Mayor Tamsin` / `City assembly — Tamsin speaks`.
- **`Band:` picker.** A city is the tribe-kind entry `Reedwater City` with its wards indented as `Greyfen ward`, picked
  and addressed exactly as the tribe is (the city's tribe id); a city with no tribe lists its ward as a plain band. The
  fold's tooltips say `city's wards`. The Production overlay walks a city as its tribe (`subject_index_of_tribe` matches a
  city entry by its tribe id).
- **Names.** `city_name` is bare and every screen writes `TribeRoster.city_title` (`Reedwater City`); `tribe_name` already
  ends in `tribe`. `tribe_rename <f> <first member band> <bare name>` comes from the header pencil
  (`band-city-panel.md`), bare name prefilled and capped at `HudTribeVocab.RENAME_MAX_LENGTH`.
- **The join offer** is the orb row `Greyfen can join Reedwater City` (`AttentionController.city_join_attention`, one per
  band whose `city_join_offer` is set, locating the band) with ONE button, **Join now** — no Not now, since moving the
  band is the only way to say no — and the line `joins in N turns unless it moves` (`HudFormat.join_clock_text`).
  The block carries `ORB_JOIN_FLAG`; `Main.format_chief_proposal` answers it `city_join <f> <b>`, never a proposal answer.
  A band that is not a ward and has a clock running also states `Can join Reedwater — joins in 4 turns unless it moves`
  as a warn line in the Band tab's tribe block (`HudFormat.city_join_line`).
- **Inside a city nothing says "tribe".** The city and its tribe are the same bands, so every phrase a ward can show has
  a city twin that REPLACES the tribe's (all `HudTribeVocab.CITY_*` / `HudWorkVocab.SCOUT_CITY_*` /
  `HudCraftingVocab.*CITY*` constants, chosen by `TribeRoster.is_ward`): the Band tab's tribe line reads
  `City: Reedwater · 3 wards` (hover: names, then `Led by Mayor Tamsin` / the assembly), the scout card
  `+N tiles · set by the city` / `City range`, a levied row `for the city`, the sub line and crew tooltip
  `N for the city`, the People legend `3 wards`, and the Production overlay's marks and tribe lines `for the city`.
- **Events** `city_fell` (Alert), `ward_joined` and `ward_left` (Notable) are rungs in `hud_event_vocab.gd`; the labels
  are the sim's.

## Key scripts

| Script | Purpose |
|--------|---------|
| `ui/hud/hud_tribe_vocab.gd` | `HudTribeVocab` — the wire keys, levy levels, command actions, every on-screen word and size the tribe surfaces use |
| `ui/hud/TribeRoster.gd` | All-`static`: who is in a tribe or a city's wards, the switcher's subjects, member order, the gathering place, the three-way crew split |
| `ui/hud/TribePage.gd` | Builds the tribe page's zones from a `RefCounted` of collaborators and Callables; emits nothing itself; owns the fold button |
| `ui/hud/TribePicker.gd` | All-`static`: the tribe-in-place-of-members entry list and the `Band:` row, its fold the pulldown's last entry |
| `tools/ui_preview/fixture_rushford_tribe.json` | Three real player bands from a playtest export (Rushford's 17 jobs and four orders, Millstone, Duskmere) with the herds and patches they work, read by the chapter's Rushford walk |
| `tools/ui_preview/chapters/tribe_panel.gd` | The chapter: switcher count, tribe page, drill-in, both pickers' command lines, Crafting, the orb row |
| `tools/ui_preview/chapters/settlement_progress.gd` | The `Toward <stage>` chapter: a tribe toward a city (people short with a linked note, granary building / needed / met, food short, belief met), a lone band toward a village, empty `stage_id` drawing nothing; rows found by `SETTLEMENT_*_META` |
| `tools/ui_preview/chapters/city_panel.gd` | The city chapter: the switcher collapse, the city page healthy and failing, the focus commands, a drilled ward (Alderman) and the seat (Mayor), the picker, the join clock and the orb offer |

## Shared works: the Open button (#1077)

`TribePage._build_work_row` adds `Open` before `Stop` on a works row that has a store page (`work_page`, `on_open_page` wired in
`BandPanelController._group_work_page`): a store of ours that stands, is being built or is falling in, and a finished monument; a
road row is unchanged. `Open` opens the same page the tile card's line opens (`band-city-panel.md`, "Fetching from a store"), and
`Stop` wears the page's hover (what is lost when nobody looks after it).

## Shared works: a press on the row only goes to its hex; `Open` opens

A press on a works row outside its buttons ONLY goes to the hex (centre and select, so its tile card shows:
`focus_labor_source`) through `TribePage.on_go_to_work`, wired in `BandPanelController._group_work_page` (so the tribe, city and
faction pages all do it). It opens nothing, and an open store page stays as it is. The row's hover is `Go to this tile.`
(`HudTribeVocab.WORK_ROW_TIP`). **`Open` is the only thing that opens**: a work with a store page wears `Open` for the page
(`on_open_page`, on the stage); any other non-road work wears `Open` for its crew sheet (`on_open_work`, meta
`tribe_work_open_sheet`), which goes to the hex and emits `tribe_work_sheet_requested`, relayed by `Hud` to
`DrawerComposeController.open_tribe_tile_sheet`. That opens the store page where something stands or is being built, else the tile
build sheet with the tribe pinned (`_tile_tribe_pin`), so `Band:` reads the tribe and not the member band that crews the work (which
`_seed_tile_tribe` would otherwise pick). A road has neither button. The row's labels ignore the mouse, so the press reaches the row;
Open and Stop stop their own press.

A work that is a store names the thing, `Storehouse (13, 12)` or `Storage pit (x, y)`, with its state under it
(`62 / 200 stored`, `building, 30%`) from `_tribe_store_lines`; any other work keeps the branch name and rung line.
