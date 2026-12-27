---
paths:
  - "clients/godot_thin_client/src/scripts/ui/hud/{LeaderController,LeaderRules,LeaderSheet,LeaderBlock,LeaderTab,hud_leader_vocab,ArmyLeadership,ArmyLeaderCards,ArmyMapController}.gd"
  - "clients/godot_thin_client/native/src/dict/leaders.rs"
  - "clients/godot_thin_client/tools/ui_preview/chapters/leaders.gd"
---

# The leader screens (#956)

The sim's half is `.claude/rules/core_sim/leadership.md`. The client reads the `leaders` section (the
player's own people, the whole list re-sent when it changes) and the cohort's `leader_id`,
`leaders_earned`, `military_practice` / `military_threshold` and `tribe_leader_*` /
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
- **Buttons on a row**: only `Choose…`, on an empty post or a stand-in. A held post's portrait and
  words are one button (`LeaderBlock.door`, `Open <name>`) that opens the leader's details; `Replace…`
  and `Send to the pool` live there.
- **The fill strip** of a unit post defaults to **Nobody yet** (no `fill=`); a band post always fills.
- **The sheet** has five modes: details, pick, assign, auto-fill (one `assign_leader` per pair), and
  where a headquarters stands (station rows ask `command_range` only while on screen).
- **The map card** (`ArmyMapController`) is the unit's header and Unit groups, with no tabs. It draws
  the selected headquarters' range and arms **Move…**, a verb pick with its own banner title; the
  hover asks once the pointer rests on a hex and shows the walk (`turns_away`), the units in range
  and any enemy near.
- **Enemy near a headquarters** (`hq_enemy_near`, `hq_enemy_distance`): a dim line while its own
  soldiers or camp guard it, amber when `hq_exposed`.
- **A band's fill** (`LeaderRules.by_organising`) is in the sim's order: the most experience earned
  outside fighting first, so Military Leaders come last.

## Leader details

The sheet's details mode (`LeaderDetails`) is what every held post opens: the unit panel and map
card, the Band / tribe / city block and a Leaders tab row's portrait and name. It shows the
portrait and experience (a line per kind for a leader with both), what they lead, where they were
earned, and a unit leader's own figure off the wire. Its buttons are what the post allows: a pool
leader `Assign…`, a post `Replace…`, a unit post also `Send to the pool`; a unit that cannot be
changed now shows the reason where the missing buttons would be.

## The Unit tab's groups

The detail column is the unit's name, then three tabs: **Unit**, **Orders**, **Equipment**
(`HudArmyVocab.TABS`). The name and the tabs stand above the scroll (`OrderOfBattleView`'s
`DetailHead`), so neither leaves the screen; the `⋯` menu opens inside the scroll, because its length
follows the legal parents. The scroll returns to the top when the tab, the menu or a chooser changes.

- **The view opens on Unit**, and picking another unit keeps the open tab, so orders can be compared
  across units.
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
- **Tooltips** sit on the block and on each row button. A tooltip is looked up from the hovered
  control upward and stops at a `MOUSE_FILTER_STOP` one, so anything drawn inside a block (a `Panel`
  defaults to STOP) is set to IGNORE.

## Next leader, by kind

`LeaderBlock.build_kinds` draws one row per leader kind from a list: the Band tab has Civic (keyed by
source) then Military, the tribe and city pages Civic alone. A kind priced 0 draws no row, which is
how a band that has earned nothing toward a Military Leader shows none. A band with no leader draws
its Military row under its own progress block, without the head. A soldier unit counts one kind, so
`build_bank` puts `NEXT MILITARY LEADER` and the figure on one line.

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
city) or above it (the tribe or city this band is in). The sim defines no such test; it is the
client's own.

## Titles

`chief`, `alderman`, `paramount chief`, `Mayor`; the council forms are `elders' council speaker`,
`ward council speaker`, `council of chiefs speaker` and `city assembly speaker`. The seat ward's
leader, named by `city_mayor_name`, is titled Mayor.

## The fill strip

It shows when the chosen leader holds a band post other than the target. It offers the pool, plus the
target's settled holder (who is in the pool once displaced), best first, and sends `fill=` for the
chosen one. **Someone new** appears only when that list is empty, because the sim always fills from a
non-empty pool: the command cannot ask for a new leader while anyone is free.

## The surfaces

- **Block and bar** (`LeaderBlock`): the Band tab, the tribe page, the city page. A band with no
  leader, and a foreign band, keep `BandPanelController._build_leader_block`'s own block
  (`band-city-panel.md`). The NEXT LEADER bars are proportional, since the price grows past what
  one glyph per point can fit.
- **The sheet** (`LeaderSheet`) is one Control in the compose layer, like the Supply sheet: a scrim
  that stops the pointer, a card capped to the window, Esc through `Main.escape_claimant`. Its chrome
  is built once per open so the search field keeps focus. The picker opens scrolled to the
  leader it has chosen, a frame after its rows are laid out. Its head wears the holder's portrait when
  its second line names one ("X leads now"), never a stand-in's. The assign panel's tree builds a
  branch's rows only while it is open.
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
| `ui/hud/LeaderSheet.gd` | The sheet: details, the picker and the assign panel |
| `ui/hud/LeaderBlock.gd` | The leader block, the door to a leader and the NEXT LEADER bars |
| `ui/hud/LeaderTab.gd` | The faction page's Leaders tab |
| `ui/hud/hud_leader_vocab.gd` | Wire keys, on-screen words, sizes, node metas |

## Gates

`ui_preview`'s `leaders` chapter (including 110 places with 174 leaders, and the sheets at
3840x1050) and `command_guard`'s `_drive_assign_leader` (band, tribe, unit, pool and fill forms) and its
`unit_headquarters` forms.
