---
paths:
  - "clients/godot_thin_client/src/scripts/ui/hud/{LeaderController,LeaderRules,LeaderSheet,LeaderBlock,LeaderTab,hud_leader_vocab}.gd"
  - "clients/godot_thin_client/native/src/dict/leaders.rs"
  - "clients/godot_thin_client/tools/ui_preview/chapters/leaders.gd"
---

# The leader screens (#956)

The sim's half is `.claude/rules/core_sim/leadership.md`. The client reads the `leaders` section (the
player's own people, the whole list re-sent when it changes) and the cohort's `leader_id`,
`leaders_earned` and `tribe_leader_*` / `tribe_leadership_*` keys, and sends one command,
`assign_leader <faction> <leader> band=<id>|tribe=<id> [fill=<leader>]`
(`Main.format_leader_command`). There is no optimistic write: the sheet closes and the next snapshot
says where everyone is.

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
  (`band-city-panel.md`). The NEXT LEADER bar is a proportional bar, since the price grows past what
  one glyph per point can fit.
- **The sheet** (`LeaderSheet`) is one Control in the compose layer, like the Supply sheet: a scrim
  that stops the pointer, a card capped to the window, Esc through `Main.escape_claimant`. Its chrome
  is built once per open so the search field keeps focus. The picker opens scrolled to the
  leader it has chosen, a frame after its rows are laid out. The assign panel's tree builds a branch's
  rows only while it is open.
- **The Leaders tab** (`LeaderTab`, `ZONE_LEADERS`) sits past the faction layout's tab threshold, so
  it does not move the width at which that page tabs. A rebuild hands the search field's focus and
  caret to the new field.
- **Turn orb**: `leader_needed` rows come from the snapshot (`LeaderController.needed_rows`), so they
  survive a load and never block Advance. `leader_risen` rows come from the `leader_rose` event
  under `AttentionController`'s one-turn window, and only while that leader is still in the pool.
- **Event dock**: `leader_rose` and `leader_posted` are Notable. A detail carrying `leader=` is not
  printed; a refused assignment carries no token and keeps its sentence.

## Key scripts

| Script | Purpose |
|---|---|
| `ui/hud/LeaderController.gd` | Owns the leader rows, the sheet, the orb rows and the command |
| `ui/hud/LeaderRules.gd` | Pure rules: places, at home, ordering, groups, fill choices |
| `ui/hud/LeaderSheet.gd` | The picker and the assign panel |
| `ui/hud/LeaderBlock.gd` | The leader block and the NEXT LEADER bar |
| `ui/hud/LeaderTab.gd` | The faction page's Leaders tab |
| `ui/hud/hud_leader_vocab.gd` | Wire keys, on-screen words, sizes, node metas |

## Gates

`ui_preview`'s `leaders` chapter (including 110 places with 174 leaders, and the sheets at
3840x1050) and `command_guard`'s `_drive_assign_leader` (the band, tribe and fill forms).
