---
paths:
  - "clients/godot_thin_client/src/scripts/ui/hud/{LeaderStatBars,LeaderDetails}.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/{LeaderController,LeaderRules,LeaderSheet,LeaderBlock,LeaderTab,hud_leader_vocab,ArmyLeadership,ArmyLeaderCards,ArmyMapController}.gd"
  - "clients/godot_thin_client/native/src/dict/leaders.rs"
  - "clients/godot_thin_client/tools/ui_preview/chapters/leaders.gd"
---

# The leader screens (#956)

The sim's half is `.claude/rules/core_sim/leadership.md`. The client reads the `leaders` section (the
player's own people, the whole list re-sent when it changes) and the cohort's `leader_id`,
`leaders_earned`, `leader_banks` / `tribe_leader_banks`, `leader_help`, `tribe_leader_*` and
`tribe_leadership_*` keys, and sends one command,
`assign_leader <faction> <leader> band=<id>|tribe=<id> [fill=<leader>]`
(`Main.format_leader_command`). There is no optimistic write: the sheet closes and the next snapshot
says where everyone is.

## Army leaders and headquarters

**The client computes no range, reach or percent.** Unit rows carry them (`command_range`,
`command_medium`, `help_percent`, `helpers[]`, `hq_*`), and a pair or a hex not on a row is asked with
the `command_range` query through `LeaderController.range_view` (keyed by unit, leader, hex and a
revision bumped whenever the rows move). Hex distance is the one geometry done here.

- **Commands**: `assign_leader … unit=<id>|pool`, and `unit_headquarters <f> <unit>
  at=<x>,<y>|band=<id>|with=<unit>`.
- **Places**: every unit but the root and a war party is `u:<unit_id>`. Units are listed under EVERY
  ARMY, not in the government tree.
- **Field rule** (`ArmyLeadership.is_fixed`): a walking or fighting unit, or a marching one that has a
  leader or nobody marching on its hex, cannot be chosen for.
- **Away from camp** (`ArmyLeadership.is_off_camp`, the sim's `check_move`): the unit's hex, a
  headquarters' own, is no camp of the player's resident bands. Only a leader of a unit on that hex
  (`beside`) can take it: with nobody there it offers no change and Auto-fill passes it by. Its leader
  cannot be moved anywhere else, the pool included.
- **A leader who cannot leave their unit** (`LeaderSheet._leader_stuck`: fighting, walking, marching
  or away from camp) is greyed with the reason on every target, band, tribe and city included, but a
  unit on their own hex.
- **Buttons on a row**: only `Choose…`, on an empty post or a stand-in. A held post's portrait and
  words are one button (`LeaderBlock.door`, `Open <name>`) that opens the leader's details; `Replace…`
  and `Send to the pool` live there.
- **The fill strip** of a unit post defaults to **Nobody yet** (no `fill=`); a band post always fills.
- **The sheet** has five modes: details, pick, assign, auto-fill (one `assign_leader` per pair), and
  where a headquarters stands (station rows ask `command_range` only while on screen).
- **The map card** (`ArmyMapController`) is the unit's header and Unit groups, with no tabs. It draws
  the selected headquarters' range and arms **Move…**, a verb pick with its own banner title; the
  hover asks once the pointer rests on a hex and shows the walk (`turns_away`), the units in range
  and any enemy near; on `no_way` it shows `HudArmyVocab.NO_WAY_TEXT` alone.
- **Show on the map** (`OrderOfBattleController.locate_requested`) sends the map to the unit's hex, a
  headquarters' own, and lights the player's army row there in place of the band a fresh hex opens
  on. The card keeps the unit asked for, though the row is named after the unit above everyone on the
  hex. Choosing a unit below on the map card does the same.
- **Enemy near a headquarters** (`hq_enemy_near`, `hq_enemy_distance`): a dim line while its own
  soldiers or camp guard it, amber when `hq_exposed`.
- **A band's fill** (`LeaderRules.by_organising`) is in the sim's order: the most Civic experience,
  then the most in all.

## Statistics and the units a headquarters handles

Which statistics there are is configuration. The `leaders` section carries `statistics: [{id, name,
description}]` (decoded to `leader_statistics`, sent to the HUD ahead of the rows) and each leader row
`statistics: [{id, fill}]`. **No GDScript or native code names a statistic, counts them or words one.**
Only fixtures of shipped values do.

- **The bars** (`LeaderStatBars.build`, every screen's): a name and a fill bar per statistic in wire
  order, no figure, the wire's description on hover, three to a column. A leader with no rows draws
  nothing.
- **Where**: the leader details' head, under the experience grid; a unit's picker, on every candidate
  row and the `LEADING NOW` row, before the last column (which is one width there, so bars line up);
  the assign panel's head. A band's, tribe's or city's picker draws none. A unit's picker is wider
  than `SHEET_WIDTH` by the measured width of the bars.
- **UNITS BELOW** under a headquarters with a leader reads `hq_units` of `hq_units_limit`, in
  `HudStyle.WARN` when over. With no leader it counts the units. The client compares the two and
  computes neither.
- **The picker's footer** for a headquarters adds `Handles N units.` from the `command_range` answer's
  `units_limit`, which is 0 for a soldier unit.
- **A headquarters' candidates** (picker, fill strip, Auto-fill) are ordered by the row's `army.units`,
  then `army.range_hexes`, then the military order (`LeaderRules.unit_order`). A soldier unit keeps the
  military order.

## Leader details

The sheet's details mode (`LeaderDetails`) is what every held post opens: the unit panel and map
card, the Band / tribe / city block and a Leaders tab row's portrait and name. It shows the
portrait, the leader's title, their experience, what they lead, where they were earned, and a unit
leader's own figure off the wire. Its buttons are what the post allows: a pool
leader `Assign…`, a post `Replace…`, a unit post also `Send to the pool`; a unit that cannot be
changed now shows the reason where the missing buttons would be.

**Experience** is a three-column grid, a line per kind with points (`experience_by_kind`), the
leader's own kind first: kind, points, what it gives where they lead (`LeaderDetails.gives`):

- **Band post**: Religious / Engineer / Education read that band's `leader_help.from_band_leader`.
- **Tribe or city post**: the same kinds read `from_tribe_leader` on the post's first member band.
- **Civic** (the word is `Reach`): the leader row's `help`, or `help_at_home` at home.
- **Pool**: `help_at_home`, said `at home`.
- **Unit post**: nothing; the unit's battle figure has its own line. Military gives no work figure.
- An acting tribe leader holds their band post, so reads it.

## What a leader gives a band

The Band tab's block adds one line under the reach line from `leader_help`, in wire order
(`Belief +10% · Crafting +31%`; religious is `Belief`, engineer `Crafting`, education `Teaching`).
Whole percents, and a kind that rounds to 0 is left out. Its hover adds, for a kind both the band's
and the tribe's leader give to, whose it is (`Crafting +31%: Sela 25%, Hale 6%`). A band with no
leader draws no such line.

## The Unit tab's groups

The detail column is the unit's name, then three tabs: **Unit**, **Orders**, **Equipment**
(`HudArmyVocab.TABS`). The name and the tabs stand above the scroll (`OrderOfBattleView`'s
`DetailHead`), so neither leaves the screen; the `⋯` menu opens inside the scroll, because its length
follows the legal parents. The scroll returns to the top when the tab, the menu or a chooser changes.

- **The view opens on Unit**, and picking another unit keeps the open tab, so orders can be compared
  across units.
- **`+ New <size>` selects the unit it makes** (`OrderOfBattleController._settle_pending_new`): the
  first new id under the pressed parent is selected on its Unit tab when a snapshot brings it. A
  selection made in between, or closing the view, drops the wait.
- **The problem stepper picks the tab that shows the problem**: Equipment for a short or unsupplied
  Squad, Unit for a leader problem.
- **A battle's `Order of battle →` link opens on Orders** (`OrderOfBattleController.open_orders`),
  where Hold, Regroup and Retreat are.

Orders opens with whose orders the unit goes by (`ArmyLeadership.orders_giver`): the face and name of
the leader of the unit they are set on, or that unit's symbol and name with no leader. Orders on the
people's box are given by the guard's leader.

Unit has one framed group per question, each under a small-cap title, in this order:

- **LEADERSHIP**: the leader row and its note, a soldier unit's help in battle or a headquarters'
  command range, the units below with `Auto-fill leaders…` under them (it covers them all; beside
  `Choose…` it reads as a second way to pick this unit's own leader), and a soldier unit's next
  Military Leader.
- **SOLDIERS**: the count and stepper (no `soldiers` word, the title says it), the empty unit's fill
  bar, readiness, the levy note and the count at headquarters.
- **LOCATION**: the place in words, the headquarters' danger, a walk with `Turn back`, then Move,
  Garrison and the map / order of battle swap as icon buttons in one row, each named by its hover. **Each fact is said once in the
  column**: a unit that is itself out reads where it is bound and the food it carries
  (`UnitDetailView.supply_row`), which the Orders tab then leaves out (`placed`); its status shows
  only for how many Squads are out; and `N people at this headquarters` shows only when it differs
  from the Soldiers group's count, which includes the headquarters below.

The map's card is the same three, without the tabs. The root and a war party have no leader's post, so
their soldiers and status stand untitled.

## The detail column's leader reads

- **Help in battle** (a soldier unit): the label and percent share a
  title line. A helper row is the unit's symbol, two lines and its percent, with no bar: your own
  reads name over `Leads this <level>`; another unit's reads `name · N hexes away` (with
  `, out of range`, in the warning colour) over `Leads <unit>`. The row selects that unit.
- **The range mark** (`ArmyBox.RangeMark`, left of the portrait on a chart box): three signal bars on
  every unit with a leader above it, headquarters included. All lit = every leader above gives all
  their help where it stands, some lit = only some do, amber outlines = none does
  (`ArmyLeadership.range_state`, the same test as the out-of-range problem). A headquarters' `helpers`
  rows are the leaders above it at percent 0. The box's tooltip has a line per leader above.
- **Command range** (a led headquarters): title line, medium, split bar and key.
- **A led headquarters with no people helps nobody** (`ArmyLeadership.is_empty_hq`), and every reach
  under it reads `out` on the wire. It is said as that, never as distance: one problem on the
  headquarters (`Nobody at headquarters`), its box, a line in place of the split bar, `, nobody there`
  on a helper row, no range on the map, and no out-of-range problem on the Squads under it alone.
- **Tooltips** sit on the block and on each row button. A tooltip is looked up from the hovered
  control upward and stops at a `MOUSE_FILTER_STOP` one, so anything drawn inside a block (a `Panel`
  defaults to STOP) is set to IGNORE.

## Next leader, by kind

The Band, tribe and city pages draw `NEXT LEADER` over ONE row (`LeaderBlock.build_kinds`): a cell
per bank row on the wire, in wire order, each the kind's `HudSprites` mark over a fill bar. Cells are
one size, evenly spaced from the left, and wrap if the panel is too narrow. The row has no words or
figures.

- **The hover** (the whole cell) is the kind, `N of M`, and what earns it. Religious on a city or one
  of its wards also names the Belief focus.
- **Civic's fill on a band** is split by source colour, and its hover lists the sources
  (`builds 3 · splits 3`). Every other fill is one colour per kind.
- **A band with no leader** keeps its own progress block, which is its Civic bar, and draws the row
  under it for the other kinds, with no head and no Civic cell.
- **A foreign band** carries no banks, so it draws no row.
- **A soldier unit** counts one kind, so `build_bank` puts `NEXT MILITARY LEADER` and the figure on
  one line over its bar.

## Kinds

Civic, Military, Religious, Engineer, Education (`HudLeaderVocab.SPECIALTY_CHIPS`). The sim's
`leader_rose` label carries `a` or `an` before the title; the event dock strips either. **Where they
would help most** (`LeaderRules.help_most`) and the difference on a band's, tribe's or city's row of
the assign panel weigh a Military Leader by all their experience and anyone else by experience in
their own kind (`LeaderRules.counted_experience`); the row reads `+40 Engineer`.

## A stand-in is an empty post

While `tribe_leader_acting`, the tribe or city is drawn with nobody in it, and the one wording for who
fills it is `takes over in N turns` (`HudLeaderVocab.takes_over`). The leader block draws the empty
frame, `No tribe leader` / `No city leader` and `Choose…`; the assign panel's row reads `No leader`
with no experience difference and is listed under NEEDS A LEADER for everyone, the stand-in included;
the picker's subtitle and the orb row say the same. The stand-in's own rows carry only the band or
ward title they hold: `HudFormat.is_seat_ward` is false for the whole city, and a band's tribe line
states no title or reach for them.

## Names on these screens

A post is named with its kind (`Fen band`, `Greyfen ward`, `Reedwater tribe`, `Reedwater City`): a
band or ward place's `name` is `TribeRoster.qualified_band_name`, and a leader's home is written by
`LeaderRules.home_label`.

## Order within a frame

`Main` sends `update_leaders` ahead of the populations and the command events, which both read the
leader rows.

## Places

`LeaderRules.build_places` turns the player's cohorts into the posts: `b:<band_id>` and
`t:<tribe_id>`. A city is its tribe's post (the Mayor holds it), so the command says `tribe=` for
both. A lone band that is a city's ward with no tribe has no government post.

**At home** is the sim's home against the post: the place itself, below it (a band of this tribe or
city) or above it (the tribe or city this band is in). Outside the army, a leader earned in a unit
is at home with the tribe its guard serves and that tribe's bands. The sim's own test
(`leader_work::at_home`) decides the work bonus; the client's picks which published figure orders the
picker and which Civic figure the details read, and writes `at home`.

## Life stages and old age

A leader row carries `stage`: `young_adult`, `middle_aged` or `old`. The client shows the stage's word
(`HudLeaderVocab.STAGE_WORDS`) and no age, number of years or turns.

- **Where the stage shows**: the details' title line, the picker's rows and fill chips (a chip's third
  line), the assign panel's head and holders, and the Leaders tab. `LeaderSheet.stage_line` builds them
  all: only the words after the stage give way for room, and `Old` alone is in the warning ink. On the
  Leaders tab it sits beside the name, because the line under it already ellipsizes.
- **The leader block** (band, tribe, city, unit) says nothing of the stage until it is Old. Then it
  adds `Old` in amber, and its door's hover leads with `Old, and could die any turn.` / `Choose who
  follows them.`
- **Turn orb**, for the one turn of the line, info, never blocking: `leader_old` for a leader with a
  post (`Choose…` opens the picker on it; a unit is shown first), and `leader_died` with `post=band`
  and `cause=age` or `cause=sudden` (`Replace…` opens the picker on the band; the successor is
  `next_name=`, and the dead one's name runs from `name=` to `cause=` or `post=`). A tribe's and a
  unit's empty post have their own rows, and a pool leader has none.
- **Event dock**: rungs are `event-dock.md`'s. `leader_old` and a death of old age or a sudden one
  carry `Show` (`leader_place_link_requested` -> `HudLayer.show_leader_place`): the place led, or a
  living pool leader's row on the Leaders tab. A dead leader is never named to open.
- **A death under an open sheet**: details and assign close; the picker stays and chooses again.

## Titles

`chief`, `alderman`, `paramount chief`, `Mayor`; the council forms are `elders' council speaker`,
`ward council speaker`, `council of chiefs speaker` and `city assembly speaker`. The seat ward's
leader, named by `city_mayor_name`, is titled Mayor.

## The picker

- **LEADING NOW** is the settled holder's row, above the scrolling list and outside its filter chips,
  their counts and its search. It is not a button. It shows experience at a unit too, where the
  candidates show their difference. A `MarginContainer` follows the list's width, so its columns stay
  on the list's with the scrollbar shown or not. A stand-in has no such row and stays a row to pick.
- **The head** is the title, plus a line only for a stand-in (`takes over in N turns`), a unit with no
  leader, or a unit in the field or away from camp.
- **The footer** says who goes to the pool once somebody is chosen: the settled holder, unless they
  take the post left behind (`_pooled_line`, units too).
- **Sections**: in the pool, then its own bands / wards / units, then elsewhere, for every kind of
  post. In the field a unit has only `MARCHING WITH THEM`, and away from camp only `WITH THEM`. Each head is the faction Work tab's
  (`FactionWorkView.section_head`), and the whole line folds it. The first section opens; the
  rest show their count. A filter or a search opens every section with a match; clearing it leaves
  the chosen leader's open too. `_open_sections` is set when a section is first drawn and
  then only by a press, so a choice or a snapshot never folds one under the pointer.
- **Order in each group** (band, tribe, city): what the leader would give there, the sim's
  `help_at_home` when at home and `help` otherwise for their own kind, ties by experience. A Military
  Leader gives none, so comes last. A unit's picker is military first, then experience.
- **It opens one of two ways, for every kind of post**: a led post shows `LEADING NOW`, an empty one
  (a stand-in's included) does not. Both open at the top with nobody chosen, `Pick a leader.`, a
  disabled button and no fill strip. A chosen leader who dies or takes the post leaves nobody chosen.

## The fill strip

It shows when the chosen leader holds a band post other than the target. It offers the pool, plus the
target's settled holder (who is in the pool once displaced), best first, and sends `fill=` for the
chosen one. **Someone new** appears only when that list is empty, because the sim always fills from a
non-empty pool: the command cannot ask for a new leader while anyone is free.

## The surfaces

- **Block and bar** (`LeaderBlock`): the Band tab, the tribe page, the city page. A band with no
  leader, and a foreign band, keep `BandPanelController._build_leader_block`'s own block
  (`band-city-panel.md`). The NEXT LEADER fills are proportional, since the price grows past what
  one glyph per point can fit.
- **The sheet** (`LeaderSheet`) is one Control in the compose layer, like the Supply sheet: a scrim
  that stops the pointer, a card capped to the window, Esc through `Main.escape_claimant`. Its chrome
  is built once per open so the search field keeps focus. The assign panel's tree builds a branch's
  rows only while it is open.
- **The Leaders tab** (`LeaderTab`, `ZONE_LEADERS`) sits past the faction layout's tab threshold, so
  it does not move the width at which that page tabs. A rebuild hands the search field's focus and
  caret to the new field.
- **Turn orb**: `leader_needed` rows come from the snapshot (`LeaderController.needed_rows`), so they
  survive a load and never block Advance. **A unit that lost its leader has a row on the turn it is
  lost, then only while a Military Leader is free and the post can be filled** (`_lost_on` holds the
  turn first seen, so a load says it once again); in between, its box, its column and the problem
  stepper still say it. `leader_risen` rows come from the `leader_rose` event
  under `AttentionController`'s one-turn window, and only while that leader is still in the pool.
- **Event dock**: `leader_rose` and `leader_posted` are Notable. A detail carrying `leader=` is not
  printed; a refused assignment carries no token and keeps its sentence.

## Key scripts

| Script | Purpose |
|---|---|
| `ui/hud/ArmyLeadership.gd` | Pure reads of the army rows: posts, the field rule, the problems, empty posts |
| `ui/hud/ArmyLeaderCards.gd` | The Leadership and Location groups of the detail column |
| `ui/hud/ArmyMapController.gd` | The army unit card on the map, the headquarters move pick, the range model |
| `ui/hud/LeaderController.gd` | Owns the leader rows, the sheet, the orb rows and the command |
| `ui/hud/LeaderRules.gd` | Pure rules: places, at home, ordering, groups, fill choices |
| `ui/hud/LeaderDetails.gd` | The details mode's head, lines and allowed actions (pure builders) |
| `ui/hud/LeaderStatBars.gd` | A leader's statistic bars, and the bar the experience column shares |
| `ui/hud/LeaderSheet.gd` | The sheet: details, the picker and the assign panel |
| `ui/hud/LeaderBlock.gd` | The leader block, its help line, the door to a leader and the NEXT LEADER row |
| `ui/hud/LeaderTab.gd` | The faction page's Leaders tab |
| `ui/hud/hud_leader_vocab.gd` | Wire keys, on-screen words, sizes, node metas |

## Gates

`ui_preview`'s `leaders` chapter (including 110 places with 174 leaders, and the sheets at
3840x1050) and `command_guard`'s `_drive_assign_leader` (band, tribe, unit, pool and fill forms) and its
`unit_headquarters` forms.
