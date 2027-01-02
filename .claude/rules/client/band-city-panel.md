---
paths:
  - "clients/godot_thin_client/src/scripts/ui/{BandCityPanel,BandFoodStatus,PenStatus}.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/BandPanelController.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/hud_storage_vocab.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/{WorkStrip,RungCardController}.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/{WorkListReads,WorkListModel,WorkListView,WorkListController,WorkTrouble}.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/{PlacesModel,PlacesJobs,hud_work_list_vocab,hud_places_vocab}.gd"
  - "clients/godot_thin_client/src/scripts/ui/list/*.gd"
  - "clients/godot_thin_client/tools/ui_preview/chapters/{work_list,work_page,list_frame,list_walk}.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/DisclosureTriangle.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/{TradeZoneController,TradeLedger,TradeHoverCard,FactionMark,RungLinkIcon,hud_trade_vocab}.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/{DealingsRoster,PeoplesDiplomacy,hud_dealings_vocab}.gd"
  - "clients/godot_thin_client/tools/ui_preview/chapters/{dealings,treaties}.gd"
  - "clients/godot_thin_client/tools/band_panel_preview.gd"
  - "clients/godot_thin_client/tools/band_panel_trade_tab.gd"
---

<!-- Extracted verbatim from lines 182-182;192-192;194-194;3475-3912 of clients/godot_thin_client/CLAUDE.md at blob 20553fb8f9b193b80338a8c06765d511b81b601e
     (the PRE-SPLIT original — read it with `git cat-file blob 20553fb8f9b193b80338a8c06765d511b81b601e`;
     clients/godot_thin_client/CLAUDE.md itself is now the hub, where the routing table lives).
     Regenerate with scripts/split_claude_md.sh -->

# The Band/City panel: the list

**The list is fixed on the left, full height, over the map, on the glass** (`ScreenLayout.LIST`). It does not
dock or collapse and the map keeps nothing back for it. It is the frame of every page about the people (a
band, a ward, a tribe, a city, the faction): the page names, what the subject belongs to and its free hands,
`‹ name ›`, the open page, and `Production` · `Knowledge` at the foot. A window narrower than the layout's
threshold takes the narrow list (`ScreenLayout.LIST_NARROW_*`). A big view stands over it and it is hidden
until that view goes. `BandCityPanel.gd` places what it is given and reads no snapshot.

## Key scripts

| Script | Purpose |
|--------|---------|
| `ui/hud/BandPanelController.gd` | `RefCounted` owner of the panel's render path: the page builders, the cycler and snapshot refresh (`render_band` / `render_faction` / `render_tribe` / `render_city` / `refresh_snapshot`), the band verbs and their sheets, the jumps into the Work page (`show_work_tab(band, wanted)`, `list_subject`), and the panel's hidden-state safety. The panel handle is private (`has_panel()`). Every signal it emits is relayed by `HudLayer`, and `set_band_city_panel` / `cycle_panel_band` / `focus_panel_band` must stay callable on the HUD node: `Main` probes them with `has_method` and a failed probe is silent. `HudConst.is_player_unit` is the one is-this-mine test and it fails closed |
| `ui/BandCityPanel.gd` / `.tscn` | The list's frame: places itself from `ScreenLayout`, declares pages (`set_zone_layout`) and fills them (`set_zones`, which takes ownership and frees the previous ones), carries the scroll offset and the open page (`user://band_city_dock.cfg`, with the Work sort) |
| `ui/list/ListHeader.gd` · `ListPageNames.gd` · `ListFoot.gd` · `ListScroll.gd` | The frame's parts: the two header lines with `Rename`, the page names (what a page waits on is its name's hover; real danger turns the name red), the foot, and a page taller than its room (wheel or drag, no bar, a fade at a cut edge) |
| `ui/hud/WorkListReads.gd` · `WorkTrouble.gd` · `WorkListModel.gd` · `WorkListView.gd` · `WorkListController.gd` · `hud_work_list_vocab.gd` | The Work page: numbers, the big heading's rules, typed rows, drawing, presses. See "The work list" |
| `ui/hud/PlacesModel.gd` · `PlacesJobs.gd` · `hud_places_vocab.gd` | The panels a Work row opens that are not one place's job: places of a kind, bands, works, free places, roads, a band improvement not yet built. `JobController` hosts them |
| `ui/hud/FlowColumns.gd` | A column-flow `Container` the page builders share |
| `ui/hud/DisclosureTriangle.gd` | A fold control's drawn mark (`▼` open, `▶` folded) |
| `ui/hud/FactionRollup.gd` | All-`static`, stateless builder of the faction page's `Faction` and `Parties` pages. It re-derives nothing: every total is a sum over the per-band readouts |
| `ui/hud/WardsReads.gd` · `WardsModel.gd` · `WardsView.gd` · `WardsController.gd` · `hud_wards_vocab.gd` · `ListingView.gd` | All wards / All bands. See "All wards" |
| `ui/RenameField.gd` | A name typed in place: Enter sends, a press outside keeps nothing |
| `ui/hud/ConnectionsRoster.gd` | **All-`static`** builder of the band page's **Peoples tab** and its wide-shell section under Parties (issue #549), the in-place `refill`, the tab badge, and the ONE subject-naming rule (`subject_label`) the trade shipment picker shares. See "The Peoples tab" |
| `ui/hud/hud_connections_vocab.gd` | `HudConnectionsVocab` — the roster's head, its three tie states and their words, the parked line, the empty line, and the node names of the tab, its rows box and its sanctioned scroll (`LIST_NAME`). A leaf: reads nothing |
| `ui/hud/PeoplesDiplomacy.gd` | **All-`static`** builder of the Peoples tab's **diplomacy block** (early diplomacy C2, issue #233): one block per other people the wire names (goodwill words, the treaty in force, `Propose a treaty` / `End treaty` / the hospitality toggle), the hospitality-state rule (`hospitality_state`) and the change signature the in-place refill diffs on. It emits nothing: the three actions are Callables the controller hands in. See "The Peoples tab's diplomacy block" |
| `ui/hud/DealingsRoster.gd` | **All-`static`** builder of the Trade page's FIRST SECTION, `Waiting on an answer` (early diplomacy, issue #233): the head, the standing gift setting, every trade row (offers, proposals, counters and REPLIES), the in-place `refill`, the Trade badge and the one ordering; and of the Peoples tab's block of TREATY PROPOSALS (`build_treaty_block`, `treaty_badge`). It emits nothing: the answers are Callables the controller hands in. See "The Trade page" and "Waiting on an answer" |
| `ui/hud/TradeHistoryRoster.gd` | **All-`static`** builder of the Trade page's THIRD SECTION, `History` (early diplomacy, issue #233): one two-line row per `trade_history` record newest first, the outcome word and its ink, the same-people seat swap (`view_of`), the in-place `refill`. See "The history" |
| `ui/hud/hud_dealings_vocab.gd` | `HudDealingsVocab`, a **leaf**: the wire's tokens (`offer` / `proposal` / `counter` / `reply` / `treaty_proposal`, `road` / `envoy`, `gift` / `offer`, `keep` / `give` / `offer`, the nine trade-record outcomes), every word of the waiting section, the history, the answer sheet, the trade sheet's modes, the scout sheet's pack, the faction toggle and the orb row, and the pure text builders over a decoded goods list or a treaty's terms (`goods_text`, `terms_text`, `turns_left_text`, the leg helpers). Nothing here decides what the sim owns |
| `ui/hud/TradeZoneController.gd` | `RefCounted` controller for the band page's **Trade page** (issue #731, merged with the retired Dealings tab) — builds the tab (its sections — waiting on an answer, on the road where a shipment is out, this turn, history) and the wide shell's section, authors the `This turn` content in full (there is no SHORT tier), owns the list popover and the hover card. See "The Trade page" |
| `ui/hud/TradeLedger.gd` | **All-`static`** arithmetic for the Trade page and the Food/Fodder popovers: which crossings are trade, one good's net across its ratings, shipments grouped by party, the network's camps and relays, one good across the network |
| `ui/hud/TradeHoverCard.gd` | The Trade page's hover card: a row's rating piles or a shipment's cargo, placed beside the row and never under the list |
| `ui/hud/FactionMark.gd` | **The one faction mark** — a flag glyph in `MapView.faction_color`, on every counterparty; the slot a faction's flag (#647) fills |
| `ui/hud/CrewSplitMarks.gd` | One small square per worker THE SIM STAFFED, **drawn** (a custom-draw `Control`, not glyphs): how a staffed crew divides into keepers, hands holding a whole kit and bare hands (`keepers_staffed` / `kitted_staffed` / `bare_staffed`) — see "THE CREW BAR" below. Mounted under the crew number of a job and of the compose sheets |
| `ui/hud/WorkStrip.gd` | All-`static` model of a source's rung mark, ladder step, floor, warnings and crew (`model_from_row`), read by the source's job so a row and its job state one crew and one warning |
| `ui/hud/RungCardController.gd` | A job's rung presses: a next rung, its crop, a pen's next ring, a working's next step, a tile branch's work (band or `tribe_work`) and the unqueue. It draws nothing; the job and `BandPanelController` share it (`_rung`) |
| `ui/hud/LeaderPortrait.gd` | The leader block's 48px portrait square on the Band page (#859): draws one of eight faces from the leader's level's set (`leader_`, `city_leader_`, `nation_leader_` `01..08.png`) picked by FNV-1a of the leader's name (`portrait_path`), falling back to `leader_placeholder.png`, else a faction-coloured head-and-shoulders silhouette; `empty` dims it, `council` adds the group badge. See "THE BAND PAGE SHOWS WHO LEADS THE BAND" |
| `ui/hud/RungLinkIcon.gd` | A supply link's rung as a glyph (path dotted, trail dashed, dirt road solid pigment, paved road double; open ground a faint dot) |
| `ui/hud/hud_trade_vocab.gd` | `HudTradeVocab` — the crossing codes (direction / link / cause), the tab's thresholds, words and sizes |
| `ui/PenStatus.gd` | Single source of truth for **"is this pen's herd starving?"** — `FULLY_FED` / `FED_EPSILON` + `fed_fraction(herd)` / `is_starving(fed)`, reading `HerdTelemetryState.penFedFraction` (`< 1` ⇒ the pen's own pasture plus the fodder carried in did not cover its demand, so the herd is SHRINKING every turn — it is never a bill the keeper failed to pay, human food not being animal feed). Plus `herd_is_starving(herd)` for a caller holding only the herd dict. The ONE test all three surfaces ask — the herd drawer's **`Fed:`** row (`DetailFormat.pen_feed_value`, which carries the mark, the fed share, the pasture/fodder split and the shortfall; the CORRAL row states the rung alone, see `herd-readouts.md`), the map's distress badge (`MapView._draw_herd`) and the turn orb's `starving_pen` producer — so they can never disagree about which pen is dying |

## The work list

The Work page of a band, a tribe, a city and the faction is one list: **one row per kind of work, one row per
leader's order**, a big heading naming the worst trouble, and a panel opening beside it. It holds no
state the sim does not publish, and it sends no command: a press opens the panel that does.

- **A press on a row keeps the list on its page**, closes any held question as `Not now` and any work screen
  as by ✕ (`StageController`), and closes a job left open over another subject. **Esc lets go of both** a job
  opened from the list and the hex picked under it (`JobController.is_from_list`).
- **One figure for one thing:** food turns are rounded only by `BandFoodStatus.whole_turns`, and one
  count of hands (the leader's and the player's) is said everywhere.
- **Four layers.** `WorkListReads` gathers numbers (`read_band`, summed over a list of bands), `WorkListModel`
  words them into typed rows, `WorkListView` draws them and `WorkListController` binds the view to the panel's
  work host and turns a press into `JobController` / `PlacesJobs` calls. The subject is
  `BandPanelController.list_subject()` (`{key, bands, group, noun, faction}`).
- **The heading is the first rule that holds, over any band of the page** (`WorkTrouble.Rule`): food out, low
  morale, a place about to be lost, food running down, output below full, a short order, places short of hands
  or kit, a build with nobody on it, many hands free, else calm. The first three are danger (red). On a page of
  several bands it says how many have it, draws one cell a band and names the worst.
- **Warnings are ordered by `WorkListReads.Warn`**: a row shows the lowest value among its places and every one
  is in its hover. Red is only for a place being lost and for animals starving (`is_danger_warning`). A row
  never repeats what the heading already says.
- **Sections, in order**: kinds of work (farms, gathering, pens, herds, hunts, wood, stone, fodder, other
  materials; Food has its own row when it is neither the heading nor an order), `The leaders' orders` (a face
  per leader; a released order drops back among the work rows), the small stores line, then what is built
  (stores and monuments with their `Build` offers, roads, and on the faction page one `Building` row).
- **A press**: one work opens its own job; several open the list of places; an order opens its job; on a group
  page a count opens the bands (or the crews on one work). A work the tribe keeps has one job for all of them.
  The heading leads to what it counts. Free hands open the places in reach that nobody works.
- **Row order holds for one opening of the page** (`WorkListModel.Opening`): a snapshot moves no row and a new
  one joins its section's end. The list pages rather than scrolls; the row in trouble is pulled onto page one
  (`trouble_first`) and a group head is repeated where its group runs on.
- **The map**: a pointed row rings its places, else lights its kind, and an open places panel keeps its places
  ringed (`places_lit`, `pointed`).
- **The places panel and its big view** sort by trouble, yield or name (the saved `work_sort`), step through
  the places with `‹ ›`, and the band's own big view ends with why output is low and `Unassign all`, which
  clears gathering and hunting.
- **Roads** are one row; their panel states the roadwork hands and `Share ‹ Even / Best first ›`, which sends
  `upkeep_mode <faction> <band> spread|priority` (`Even` is `spread`). A road being built is withdrawn there.
- **Harness**: `ui_preview` chapters `work_list` (model, view, every warning kind) and `work_page` (every press
  and the command it sends).

## The band's Peoples page is read-only once there is a tribe

`ConnectionsRoster` takes the diplomacy mode from the `diplomacy` bundle (`_peoples_diplomacy`):
`MODE_READ_ONLY` with a tribe (no waiting answers, no strip, no places row), `MODE_NO_TRIBE` without (the
band's own answers and the strip without `Propose a treaty`). The tab's hot badge counts waiting answers only
while there is no tribe. The tribe and city pages own the rest (`tribe-panel.md` -> "The Peoples tab").

## One page, one scroll

Apart from Work, which pages, a page is one `ListScroll` holding the zone's blocks in a column: nothing inside
it scrolls. `set_zones` carries the scroll offset across a rebuild of the same page and `set_page_key` zeroes
it for a new subject, so cycling to another band starts at the top. `BandCityPanel._exit_tree` frees any zone
that has no parent, since the next `set_zones` that would free it never comes.

## The header and who the panel is about

- **The header** is two lines (`ListHeader`): what the subject belongs to (a way to it) or what page this is,
  and the free hands out of all hands; then `‹ name ›` with its place in the walk and, for a tribe or city,
  `Rename`. The settlement stage and the band's position are on the name's hover. The name and the hands lead
  to the band's hex; the aggregate pages are on no hex, so theirs lead nowhere. The rename field sends on Enter
  and takes Esc in its `gui_input`, so it never reaches `Main.escape_claimant`; a re-render of the same page
  keeps what was typed. The position resolver (`_panel_position_label`) reads `current_x` / `current_y` and
  falls back to `pos`, because the snapshot's cohort and the map marker spell position differently.

**THE BAND PAGE SHOWS WHO LEADS THE BAND, AND HOW FAR IT IS FROM HAVING ONE** (#859). The leader is its **own block at the head of the
Band page's zone** (`BandPanelController._build_leader_block`): the FIRST block of the flat stack and of
the authored split's left column, above the vitals, built only where `build_band_zone` builds vitals
(the no-dock host does not carry it). It is an `HBoxContainer` named `BandLeaderBlock`
(`HudWorkVocab.BAND_LEADER_BLOCK_META`): a `LeaderPortrait` square on the left, text on the right
(`BandLeaderText`, autowrap, so nothing clips at the list's width). The Work page carries none of
it. The wire gives
`leader_name`, `leader_kind` (0 none / 1 chief / 2 elder council), `leadership_threshold` (the price of the band's next leader),
`leadership_practice` and its five parts `leadership_from_builds` / `_splits` / `_herd` / `_stages` / `_tribe`
(3 per finished Cultivate, Farm, Tame or Corral, 3 per player-ordered split credited to both
bands, 1 per hex walked following a herd, 5 the first time a settlement stage is reached; the bank
keeps filling after a leader exists, toward the next). **A band of the player's own with a leader
draws `LeaderBlock` and the NEXT LEADER row instead of this text** (`leaders.md`); what follows is
the block for a band with none, or a foreign one. With a leader that block's text is `Chief Orrin` or
`Elders' council — Orrin speaks` in primary ink (`HudFormat.band_leader_phrase`) and the portrait is
filled; a council's portrait also wears a small group badge (a disc with three dots) in its
bottom-right corner. **A leader's reach (#870)** is a second line in the same text label
(`HudFormat.band_leader_reach`, from `leader_reach` / `leader_load` / `orders_carried_out`; absent when
`leader_reach` is 0): dim `Runs all 32 people well` within reach, amber (`HudStyle.WARN`) `Runs 150 of
170 people well` over it, the hover saying what a chief (or `The council`) runs well and, over reach
only, `— N% now`. With none the portrait is an EMPTY slot (dimmed frame and a faint silhouette) and
the text is `Chief` / a compact glyph bar then `7 / 10` (practice floored and capped at the
threshold, whole numbers): one `▰` per point, in order builds / splits / herd / stages (green / blue /
amber / cyan, `HudFormat.chief_source_colors`, as `[color]` runs), then `▱` for the remainder
(`HudFormat.chief_bar_bbcode`), so the bar is as wide as the threshold and is text, not a sized
control. `HudFormat.band_chief_progress` answers `{}` for a band with a leader or a threshold of 0
(foreign cohort), and a band with neither gets NO block; the faction page has no band to ask. The
block's hover is the headline "A band gains a leader once it does enough work that needs an organiser."
and one line of per-source points. There is no `no chief yet` text.
**`LeaderPortrait` is the portrait square** (48px logical). A named leader draws one of eight painted
faces from the set for the level they lead (`ERA_EARLY` / `ERA_CITY` / `ERA_NATION`, one path format each
in `PORTRAIT_PATH_FORMATS`: `leader_%02d.png`, `city_leader_%02d.png`, `nation_leader_%02d.png` under
`res://assets/portraits/`). `LeaderPortrait.portrait_path(name, era)` is the ONE place the path is
computed: `LeaderPortrait.name_slot` (FNV-1a 32-bit over the name's UTF-8 bytes, mod `PORTRAIT_COUNT`),
plus one. `name_slot` is the ONE name-to-face hash; the war-leader faces call it too
(`InitialsDisc.portrait_index`). Never `String.hash()`, which is not stable across Godot versions, so a leader's
slot is stable and only the set changes. `era_for_band(band)` gives the city set when the band is a
ward (`city_id != HudTribeVocab.NO_CITY`, the test `band_leader_phrase` uses), mayor and aldermen alike,
else the early set (bands and tribes). The nation set is on disk and wired, but nothing selects it until
nations exist (#858). A council draws its speaker's face (`leader_name`) under the badge. Fallback chain:
the era's face, the early set's face for the same name, `leader_placeholder.png`
(`PORTRAIT_TEXTURE_PATH`), the drawn silhouette; an empty slot draws the placeholder dimmed. It loads
through `IconSprites.texture_for`, never a bare
`load` in `_draw`: a
texture only a `_draw` local holds is freed before the canvas renders, and the square draws solid
white (it did, in the first art drop). Without
it, it draws a head-and-shoulders silhouette (circle head, half-ellipse shoulders) in the band's
faction map colour (`MapView.faction_color`, as `FactionMark` does) on a `GROUND_2` ground with a thin
`LINE` frame; `empty` drops the silhouette to `EMPTY_ALPHA` and the frame to `EMPTY_FRAME_ALPHA`.
The art's generation prompt and post-processing steps are in `assets/portraits/portrait_prompts.txt`.
Harness frames `leader_partial`, `leader_empty`, `leader_chief`, `leader_council` in `band_expedition`.
The event feed's `leader_emerged` is Notable in
`hud_event_vocab.gd`; its `name=` is a hidden key and `EventWords` drops the
continuation words of any hidden value (`name=Orrin II`).

## The map marker is a copy of the cohort

**THE MARKER IS A STRUCTURAL COPY OF THE COHORT — `entry.duplicate()` plus declared stamps.** It was
a hand-listed literal naming 56 of the cohort's keys, and it leaked THREE times: `hunt_mode`, then
`working_age`/`idle_workers`, then the Minimal TOE's six, which made a band's **`Kit` row disappear**
when you clicked its map icon (`DetailFormat.band_states_kit` is a bare `has()` on the spears key)
and took the ⚠ zero-effective-attack warning silently with it. Every leak had one shape — the decoder
grew a field, the panel read it, nobody remembered the list — and **enumerating what to KEEP cannot
be made safe by care, while enumerating what to ADD can**, the addition being the thing being
written. Measured at the changeover, the list was already missing 13 more keys off a live cohort,
four of them read by the panel at the time (`fodder_store` and three since retired
from the wire) — leaks four through seven, unreported and waiting.
- **The copy is SHALLOW, and that is the correct depth.** `duplicate(true)` would re-allocate
  `labor_assignments` / `stores` / `harvest` / `scout` per band per frame, the per-turn cost
  `turn-profiling.md` spent a pass removing. Those four sub-trees are re-stamped with their own deep
  copies exactly as before, so nested aliasing is unchanged and `snapshot_alias_guard`'s "MapView
  must not write into the decoder's cached world" is untouched — every stamp lands in the copy's own
  top level.
- **It PRESERVES ABSENCE, which is why `band_states_kit` and `hunt_gate_model` keep their `has()`
  tests unchanged.** `duplicate()` reproduces the cohort's key set exactly: present stays present,
  absent stays absent. It was the hand list that destroyed absence semantics, by dropping keys the
  cohort had. Neither test may become a `> 0` — `0` durability means DRY and must render in DANGER
  ink, and a defaulted `attack 0` would refuse every hunt in the game.
- **No coercions ride the copy.** The literal wrapped every field in `int()`/`float()`/`String()`,
  which is where the age-bracket narrowing bug lived; a duplicate carries the decoder's own types.
  The surviving coercions are on the STAMPS, and they defend against a hand-built FIXTURE rather than
  the decoder: `pos` from the resolved `current_x`/`current_y` ints, and `dest_x`/`dest_y`/
  `travel_task_kind` out of the `harvest`/`scout` sub-dicts.
- **A new map-only stamp goes in `marker_field_guard.MARKER_STAMPED_KEYS`**, which asserts the
  partition `marker.keys() == entry.keys() ∪ stamps − omissions` in both directions. Nothing has to
  be remembered for a new *decoder* field: it is covered the day it exists.

## The band page's food outlook, and which band is acting

- **Arrival schedule — WHEN the steady food actually lands** (the discrete twin of the steady
  `realized_yield` headline). The sim streams `LaborAssignment.arrivalSchedule:[float]` (index i = food
  delivered i+1 turns from now, length = `arrivals_horizon_turns` = 20, `0.0` = nothing that turn, EMPTY =
  "not projected" — never a famine), decoded in `native/src/lib.rs` beside `realized_yield` as
  `arrival_schedule` (a `PackedFloat32Array`; The decoder's reader coerces a fixture Array/absent to
  packed). One client surface, presentation over sim numbers — no yield/ecology is re-derived:
  - **Merged FOOD OUTLOOK chart** (`ui/hud/FoodOutlookChart.gd`, a `_draw` Control) — its own **section
    block** (`_build_food_outlook_block`, appended right after the summary block, headed `FOOD OUTLOOK`;
    BBCode can't host a drawn chart, so it is NOT a summary line). Composed CLIENT-SIDE: start from the
    band's larder (`stores.provisions`), walk `food += Σ arrival_schedule[i] over the band's assignments
    − food_consumption`, clamped at 0, over the 20-turn horizon (drain held flat) — the walk the sim's
    `larder_runway_turns` makes, so the empty marker lands on the turn `turnsOfFood` names. Goods a
    band is sent arrive as stock (`logistics.md`), so they are in the larder, not a rate. **The pens' feed is
    not a term** — a pen eats its fenced pasture and its keeper's hay, never the larder — and raids stay
    out for the reason they always did: an episodic past loss is not a steady drain.
    Draws a `SIGNAL` filled area + line, a `HEALTHY` dot on each haul turn, a faint `LINE_SOFT` baseline,
    and a dashed `DANGER` vertical labelled `hungry ~turn N` where the walk first hits 0. Same player +
    real-food-flow gate as the Food breakdown, plus at least one non-empty schedule; a
    `custom_minimum_size` (≤ `SECTION_COLUMN_WIDTH`) lets the wide-column packer measure it.
- **Live.** `BandPanelController.refresh_snapshot()` hides the panel when there are no player bands, else
  re-resolves the panel band by entity (falling back to the first) and re-renders. Selecting a herd or an empty
  tile leaves it alone. `cycle_panel_band(delta)` walks the pages and recenters the map on a band.
- **`_panel_band` is the ACTING band, not just the displayed one.** Because it survives a
  selection change and the faction page and is re-resolved every snapshot, it is the middle rung
  of `Hud._resolve_assign_band` — so a job opened on a herd or a tile staffs the band
  the panel is showing rather than the first one in the roster. Callers must **re-resolve it by
  entity** (`HudBandLaborState.player_band_by_entity`) rather than read `panel_band()` directly:
  `set_panel_band` stores `unit.duplicate(true)`, a render-time copy, and the idle-worker count on
  it is what the compose steppers cap against. The rationale and its guards are in `labor-ui.md`
  → "What a job keeps between renders".
- **Bands vs expeditions.** `update_band_alerts` splits the player faction into
  `_player_bands` (resident bands — NOT `is_expedition`) and `_player_expeditions`
  (detached scout/hunt parties). The cycler + band-picker read `_player_bands`
  only, so a band + 2 expeditions reads **1/1**, not 1/3. Expeditions surface
  instead as an **Active expeditions** section on their home band (see below).

## The faction page, and the other subjects

**A subject declares its pages** as an ordered list of `{key, label}` (`set_zone_layout`) and fills them
(`set_zones`); the open page survives a change of subject.

| subject | pages (layout const) |
|---|---|
| band | Band · Work · Parties · Stores · Trade · Peoples (`BAND_ZONE_LAYOUT`) |
| faction | Faction · Work · Parties · Military · Leaders (`FACTION_ZONE_LAYOUT`) |
| tribe / city | Tribe or City · Work · Military · Peoples (`TRIBE_ZONE_LAYOUT` / `CITY_ZONE_LAYOUT`) |

- **The Faction page** is the summed band readouts and the Hospitality toggle.
- **One naming rule for a member**: `TribeRoster.band_label` (`Millstone ward` for a ward).
- **The page is read-only except the Hospitality toggle**, a faction-wide policy no band page can host. It
  reads the snapshot every render, with no optimistic copy, and sends `set_hospitality <faction> open|closed`.
- **The header names the people** (`HudFormat.faction_page_title`, falling back to `Your people`), with the
  top-level units by kind under it (`faction_page_subtitle`).

### What a band's page does that the aggregates do not

- **CYCLING ONTO IT MOVES NO CAMERA**, and that is a documented exception to decision 2 of
  `docs/plan_band_city_dock.md` ("panel cycling recenters the map on the cycled settlement"). The
  faction has no tile; recentring on whichever band the player happened to leave would move the map
  for a page that says nothing about where it is. **Asserted as a PAIR with the walk back onto a
  band**, which must still recentre — a cycler that had stopped recentring entirely satisfies the
  first claim alone.

## All wards (and All bands)

The name at the list's head (`‹ Rushford ›`) emits `BandCityPanel.listing_requested`; the free-hands line
under it is what opens the places on the map. The view lists what the arrows step through: `All wards` for a
city, `All bands` for a tribe, and on the faction each city and tribe as a group over its members, then lone
bands. It is a `ListingView` big view (`WardsReads` / `WardsModel` / `WardsView` / `WardsController`).

- **One line a ward:** its stage's picture, its name (goes to its page and closes the view), the one thing
  that leads it (by `WorkTrouble`'s rules, so it agrees with the ward's own page), food (a small picture and
  turns), its work as small pictures with hands (the rows of its own page that have hands, most first), and a ward's focus as a quiet word (`nobody free to teach` / `nobody free for
  rites` beside it). Pointing at a line lights the ward on the map.
- **`Sort`:** `Needs most` (grouped under headings, among them `Losing places`, `Short of hands or
  kit` and `Nobody building`), `Hands free`, `Morale`, `Food`, `Working`, `People`;
  saved. By any other sort the line leads with that figure (by Food, the food column is then left empty). The order holds within a turn and
  is grouped afresh on a new one; the picked line stays picked.
- **The foot** shows what can be set for the picked line: `Focus` (city wards) and `Unassign all work`, whose
  confirm names the ward, its gathering and hunting hands and the places. A
  stepped focus shows at once and is sent once, after `FOCUS_REST_SECONDS` or on leaving the line or view.
- **`Rename`** (a tribe or city; a ward has no command) is also on the list's head. The field
  (`ui/RenameField.gd`) ends on any press outside it, keeping nothing.
- Picking anything else closes the view; a new world forgets its state.

## The Settling block's `From the dead` row (issue #701)

`FactionRollup._build_settling_block` carries a second row beneath the stage meter: how many of the
settle score's 100 points come from a band standing on its dead this turn (`belief_points`, pre-smoothing,
from the player's `sedentarization` entry, which `FactionReadouts.update_sedentarization` keeps whole).

- **`belief_points >= HudWorkVocab.FACTION_SETTLING_BELIEF_MIN` (0.5)** reads `From the dead  +N` with the
  rounded integer behind the ancestors urn, both in `HudStyle.BELIEF`. The mark is its own `Label`
  inserted ahead of the value (a plain `Label` renders no BBCode).
- **Below it** the row reads `0 — stand on your dead` in `INK_DIM`. It fits the zone without an ellipsis
  and says what to do next.
- **Both forms carry the same hover**, `FACTION_SETTLING_BELIEF_TOOLTIP_FORMAT` (`Camped by their dead: +N`), routed through `_stat_row`'s tip argument so it is set on both Labels
  of the row (a bare `Label.tooltip_text` is a silent no-op) and hoverable across it.
- **The stage row's hover itemizes the five inputs** (`FACTION_SETTLING_TOOLTIP_FORMAT`, built by
  `FactionRollup._settling_tooltip`): `Tamed herds and tended plants`, `Food to spare`, `Rich land`,
  `Population` and `From the dead`, each `+N` from the entry's `domestication_points`, `surplus_points`,
  `land_points`, `population_points` and `belief_points`. They are raw, pre-smoothing points on the
  0-100 scale that sum to the raw score, not shares of the smoothed `score`; a missing key reads 0.
  `_assert_settling_tooltips` asserts the stage tip lists every fixture value and the belief row carries
  its tip in both forms.
- **Frames:** `band_panel_faction` (the seeded `+24`, `TOPBAR_SEDENTARIZATION_BELIEF_POINTS`) and
  `band_panel_faction_settling_untied` (`_assert_faction_settling_belief`, which re-pushes the entry with
  `belief_points` 0 and asserts the zone still fits its box and its width).

## The Settling block's `Mobility` row (issue #800)

`FactionRollup._build_mobility_row` is the Settling block's last row, in the stage row's own form: a
`Mobility` key over the `HudFormat.meter_bar` meter and `N/100`. The score is the sim's per-faction
mobility (`docs/plan_roaming_bands.md` -> The mobility score), the roaming counterpart to the settling
score; `FactionReadouts.update_mobility` / `faction_mobility()` retain the player's row off the
snapshot's `mobility` key, `Main` calls `update_mobility` only when the key moved (a delta that omits it
leaves the held value), and `Hud.update_mobility` re-renders the faction page.

- **The hover itemizes the two inputs**, each with the points it gave this turn
  (`HudWorkVocab.FACTION_MOBILITY_TOOLTIP_FORMAT`): `Roaming skills (herd lore, travois, drives): +N` and
  `Walking with the herds: +N`, off `skills_points` / `distance_points`. Those are pre-smoothing, so the
  meter (the smoothed `score`) follows them rather than equalling their sum.
- **No mobility entry, no row** - never a `0/100` claiming a measurement that was not made.
- **It is a row, not a block with its own head.**
- **Frame / claim:** `band_panel_faction` carries the seeded row (`MOBILITY_SCORE` 38) and
  `_assert_faction_settling_belief` asserts it reads `38/100`.

## The DISCOVERIES rows' hover

`FactionRollup._build_discoveries_block` is one row per site KIND (keyed on `site_id`, first-seen order),
and each row carries a hover through `_stat_row`'s tip argument, so it is hoverable across the row.
`_discovery_tooltip` reads: a line for the kind's `category` (the first instance's, resolved from the
sites catalog at capture), then `Found at (x, y)` for each instance of that kind, in first-seen order,
on ONE line joined by ` · `. `HudWorkVocab.FACTION_DISCOVERY_CATEGORY_LINES` holds the category lines
(`settle_site`: `Fertile, sheltered ground — a good place to settle.`; `landmark`: `A landmark your
people have found.`); a category it has no line for contributes no category line and the hover is the
`Found at` line alone. `_assert_discovery_tooltips` asserts a two-instance kind names its category line
and both coordinates, a settle site its own line, and an unknown category no category line.

## The parties strip's lines

The parties inspector strip IS the detail panel for a launched party. Its lines are what `BandDetailLines.expedition_summary_lines` can light up at once: `Mission`, `Phase`
and `Provisions`, the last carrying the pack's materials.

**THE PACK'S MATERIALS RIDE THE `Provisions:` ROW RATHER THAN BECOMING A LINE OF THEIR OWN** (arc #527
follow-up). `PopulationCohortState.materialBatches` is resolved with no resident-band gate, so a party
in flight carries them the whole trip.

**ONE TERM PER BATCH, NEVER MERGED BY MATERIAL.** A batch is one pile of one material AT ONE RATING,
so two piles of `hide` at different readings are two terms; summing them rebuilds the retired trade
scalar out of the very vector that replaced it. `band_panel_worst_case_party` carries the two-pile case
and asserts that their SUM does not appear.

**THE STRIP'S LINES ARE PLAIN LABELS, SO EACH IS STRIPPED OF BBCODE** (`BandPanelController._plain_text`):
a tinted row reads in the one dim ink, and a Label would print a tag literally. The party ROW's tooltip
is stripped for the same reason. `band_panel_worst_case_party` asserts the strip carries no tag.

**`Position` IS IN THE PRODUCER AND CANNOT REACH THIS HOST.** It renders off `pos`, the MAP MARKER's
own stamp; the parties zone reads the raw cohort dicts `update_band_alerts` pushes, and the decoder
emits `current_x`/`current_y` and no `pos` at all. The row is live in the Occupants drawer, which is
reached through the marker.

**The frame that pins it is `band_panel_worst_case_party`** — which REPORTS its extent beside asserting
the fit, the `band_panel_vitals_worst_case` rule. It also asserts the strip really renders all its
lines (`WORST_CASE_DETAIL_LINES`): a strip that quietly stopped emitting one is SHORTER, so it fits, and
every assertion would go green on a state that had stopped measuring what it exists to measure.

## What a source's row and job say

- **The sim staffs every forage, hunt, extract, tile-improvement, band-improvement and Roadwork row** from the
  player's floor; the crew number is its answer and read-only. Scout, Warrior, the bench and a hunting-by-need
  row keep player-set counts. The wire's `max_workers`, `hold_crew`, `reach_crew`, `keepers_staffed`,
  `kitted_staffed`, `bare_staffed` and `useful_crew` reach the client only through
  `HudBandLaborState.STAFFED_KEYS`.
- **The Max is set on the job** (`At most − +`), and `Stop working here` sends `stop_labor`, never a count of
  zero (which is a Max of none). **A restate sends the Max, never the crew** (`_emit_work_assign` with
  `RESTATE_STANDING_COUNT`): restating `workers` would turn the sim's staffing into a Max the player never
  set. The pending overlay records the Max and keeps the settled crew until the recapture.
- **`⚠` is one mark whose hover is every warning line** its producer wrote (`warn_lines`): overdraw, short of
  hands (`_add_short_crew_warn`; `HudWorkVocab.crew_shortfall`), short of kit (`_work_row_kit_note`), can't
  make (`_add_cant_make_warns`), rot (`_work_row_rot_warn`), pen underfed and keeping short. The keeping note
  names the binding constraint, hands or tools (`HudWorkVocab.pool_toe_is_short`), and fires on the sim's
  published shortfall.
- **A build is worked by its own site's crew**; there is no build queue. `builders_staffed` picks `stalled`
  from `building`, and the hover is `DetailFormat.build_crew_tooltip`. Stopping it sends `unqueue`, which
  keeps the banked work. A multi-leg build names its destination and states the leg in flight
  (`RungGates.leg_in_progress`).
- **`standing_improvement`** (`SourceForecast`, the wire's `current_rung`) is the one answer to what a source
  stands on; it is an exact match, unlike `improvement_is_done`.
- **Priority** is set on the job and sends `work_priority <faction> <band> <x> <y> <level>` (or `<herd_id>`),
  with no optimistic overlay: the server re-captures after the command.
- **A working party** is the row's own: a source past the band's apron posts a caravan, `SourceForecast.
  party_readout` is the only reader of its keys and `party_is_posted` (`party_workers > 0`) the only gate.
  The keys are copied through the pending overlay, or a far posting would flash back to a local row.
- **Hunting by need** (`labor-ui.md`): a row with `move_with_herd` is admitted with no hands, and hands lent to
  a hunt or walking home move out of their home part in the working breakdown, never out of `working_age`.
- **A build another people owns names that people** (`RungQuotes.foreign_owner`), and its builder band is a
  link (`BandPanelController.jump_to_builder_band`).

## Hands walking home, and the fund mode

- **Hands walking home** (`homeward_*`) are inside `working_age` and netted out of idle, so the Band page's
  working tooltip names them `Walking home`; `HudWorkVocab.homeward_lines` adds the lines under the key, and a
  `WARN` line for food that will spoil on the way. A place's job states its own row's walkers
  (`JobModel.out_there`). All absent while nobody is walking.
- **The fund mode** (`Even` / `Best first`, wire `spread` / `priority`) is set on the roads panel. Both figures
  behind it are summed by `HudBandLaborState.upkeep_pool_state` from the wire's per-source fields.

### EVERY SITE VERB SPELLS ITS SOURCE ONE WAY — `Main.site_address`

`work_priority`, `unqueue` and a road's `abandon` all compose their source through the one static:

| source | spelled | payload carries |
|---|---|---|
| a herd | `<herd_id>` | `herd_id` |
| a working | `<x> <y> <material>` | `material` |
| a road build | `road <x> <y>` | `road: true` |
| a patch | `<x> <y>` | nothing else — the bare tile ALWAYS means the patch |

⛔ **A WORKING OR A ROAD SENT AS THE BARE TILE LANDS ON THE PATCH ON THAT HEX**, which is why the
emitters  state `material` and `road` on
every payload. `work_priority` passes `allow_road = false` and builds no line for a road.

## The totals carry a sibling

Fodder credits the band's `FODDER` store and never the larder, so a total states it beside food and never
folded into it: `larder_delta == income − consumption − food_spoiled − food_left_behind + received − sent`.
A new account is a new figure beside these.

## The Militia card replaced the Warrior card; the Scout card carries the one role kit

**Only the Scout card has a kit.** `BandPanelController.KIT_PICKER_ROLES` is the Scout alone,
`KitRoster.ROLE_AXES` names one axis (the Scout's vantage) and `KitRoster` carries no warrior job.

**A band has no soldiers, only its militia** (`BandPanelController._build_militia_card`, `MilitiaCard`). The
card is a count stepper (`militia_requested`, sent as `warrior_settings ... militia=<n>`, capped at the
band's `working_age`), the amber `⚠ N short of weapons` alert (opens the militia TOE grid, `militia_toe`), the
militia skill bar (`militia_skill_tier`), one line `N of <band>'s people serve as soldiers, levied by <gov>`
when `levied_soldiers > 0`, the live predator alert in place of the hint, and `War party…` for a band in no
tribe (`war_party_requested`, spelled `war_party <f> <band> <count> <target>`; the form has no food box, the server's optional `food=` stays unused). There is no
stance, front, break choice, army count or Order of battle link on it; the link lives on the tribe page's
guard line. Strings and tokens are `hud_battle_vocab.gd`.

**The Militia card** (#975, #974; `BandPanelController._build_militia_card`, `MilitiaCard`). The cohort's `has_last_battle` / `last_battle_*` / `militia_can_answer`
keys are read by `MilitiaCard`'s static readers. **"This turn" is ONE rule: `BattleController.holds(id)`** (a settled battle
until the turn changes, an ongoing one while it lasts); `HudLayer` hands it to `BandPanelController.set_battle_holds_provider`
and to `AttentionController.set_battle_hooks`. Top to bottom: a title row `Militia` with an round info badge (`MilitiaInfo`) whose tooltip is the description and, from the turn AFTER a fight, `Last fight (T5): 12 dead, 8 wounded.` (militia figures, zero parts dropped, `MilitiaCard.info_tooltip`); the stepper `- [number] +` whose number (`MilitiaCount`) is the setting ALONE, a digits-only `LineEdit` that commits on Enter or focus loss, clamped to the cap (`working_age`), and sends the same `militia_requested` as the buttons (a `LineEdit` holding focus is what `TextEntryFocus` reads, `keyboard-arbiter.md`); the answer bar (`MilitiaAnswerBar`: the share who can answer, then an amber hatched share who cannot, drawn with `Geometry2D.intersect_polygons`, no texture) with `N ready` in amber only when short, its tooltip `MilitiaCard.shortfall_tooltip` (only the non-zero causes among `wounded`, `unfit_to_fight`, `band_party_workers` and the Warrior row, `effective_role_workers`) or `All N can answer.`; and, only while the battle is held, the fight chip (`MilitiaFightChip`): a pill with a red crossed-swords glyph, `T5`, `12 dead`, `8 wounded` (amber) and `>` (zero parts dropped), tooltip `Fight at the gates, turn 5: 12 dead, 8 wounded (back in 3 turns). Open the battle.`. The press emits `BandPanelController.battle_requested(id)`, which `HudLayer` relays to
`BattleController.reopen`. `T<n>` is `HudBattleVocab.turn_stamp(last_battle_turn)`, the event feed's stamp (`TURN_STAMP_FORMAT`; the tick
is the turn); `back in N` = `last_battle_heal_turn` less the current turn. The skill row, `War party...` and the PEOPLE block are as before; the PEOPLE block gets an amber
`BattleLossRow` beside the wounds row while held: `-7 workers: fell at Rushford (T2)` from `last_battle_killed`, the band's whole count. Harness: `band_panel_militia_loss.gd` (a setting of 70 with 66 able to answer).

**The battle panel's per-group detail line** (`BattlePanel._build_detail_row`, node `Detail_<kind>`) sits
under each group's row: its skill tier word (`SkillWord_<kind>`, none on the pack), a thin tiredness bar
(`Tired_<kind>`, amber past `BATTLE_TIRED_WARN_SHARE`, the tooltip states the percent) and, on the army and
militia, the same two front choices as buttons (`Front_<kind>_<front>`). A front pick emits
`battle_order` carrying the group's CURRENT order plus `front=`, because the verb requires an order, as
the pursue mark does. The header carries amber `Surprised` (`surprised_defence`) and `Caught them unready`
(`surprised_attack`) tags. The decoded keys are `front_order`, `tiredness`, `skill`, `skill_tier` on a
group and the two `surprised_*` flags on a battle.

**The Scout card** is headed `Scouting range`: a `+N tiles` stepper and the kit picker beneath it. It
carries no gear line; the scouting detail rides the `+N tiles` tooltip, which does not quote the kit's
sight. A scout card at range `+0` states nothing below its controls. The job mark on the picker is
bundled art on the `OptionButton`'s own `icon` (`HudComposeVocab.KIT_JOB_MARKS`), shared with the roster
row and the mission button for the same job, and the face carries the kit's name alone.

- **Both cards draw to the height of the taller one.** The row's `HBoxContainer` stretches a child to
  the row height wherever the child asks to FILL its cross axis, and `SIZE_FILL` is `Control`'s default,
  which `PanelContainer` does not override. The flag is written out at the call site;
  `_assert_role_cards_are_level` compares the two cards' RENDERED heights behind a precondition that
  their content heights differ, and was sabotage-verified against `SIZE_SHRINK_BEGIN`.
- **The kit line follows the SELECTED kit.** `KitRoster.role_gear` resolves the tier from the selected
  kit against the band's own item condition, because the cohort's `scoutVantageRange` is quoted at the
  job's DEFAULT kit and would sit beside a `No kit` selection. The Kit row's popover states the same
  vantage in the same words (`DetailFormat.KIT_ROLE_SCOUT_VANTAGE_FORMAT`).
- **The pick emits on the press**: a card has no Send, so a
  pick that only moved client state would leave the sim running the kit the card had stopped naming. The
  command re-states the role's head count and moves only the kit token, which `Main._kit_token` omits at
  the job default. An unstaffed role emits nothing: the pick is held and rides the first `+`.
- **The selection lives on `BandPanelController._role_kit_ids`**, keyed `"<band entity>:<role>"` (zone
  state that survives a snapshot; `ComposeState` is for what a sheet is composing). It is keyed by band
  because the cycler walks bands, and seeded from the wire's resolved `LaborAssignment.kitId`.
- **Nothing is greyed**: `build_kit_row` asks `KitRoster.kit_offer` per entry as everywhere, and a
  band-wide role has no quarry a kit could fail to change.
- **Two card-shaped deviations from a field row**: no field key (the card is already
  headed, and the key would leave the control ~73px of a ~137px card), and `compact_chrome`
  (`HudWidgets.compact` at the work zone's row size, so the face does not clip to `Wayfinding ki`).
- **Frame and assertions:** `band_panel_role_kits` (both cards).
  `_assert_role_card_gear` asserts the Scout card carries a picker and no gear line;
  `_assert_role_kit_command_carries_the_pick` drives the picker's real `item_selected` wiring and reads
  `Main.format_assign_labor`'s line off the emitted payload, as a PAIR (the non-default pick carries
  `kit none`, the default pick no tail). `cargo xtask command-guard` parses
  `assign_labor 0 <band> scout 2 kit none` with the real server parser.

## ⛔ THERE IS NO HUNT VERB — a far herd is an ordinary hunt

`docs/plan_civilization_steps.md` §One work party. There is no hunting expedition: a herd past the
band's apron is composed on the herd's OWN sheet as an ordinary hunt whose crew posts a caravan (`labor-ui.md` → "A FAR SOURCE IS AN ORDINARY SHEET"), so a
second, detached way to hunt the same herd would be two answers to one question. The band verbs
(`HudComposeVocab.BAND_VERBS`) are Move · Scout · Trade · Split, and neither the herd drawer
nor the Band panel launches a hunting party.

## THE BAND VERBS — four orders, their sheets on the BAND's drawer (issue #529)

The band's orders are **Move ➜, Scout, Trade and Split ⌂**, described once in `HudComposeVocab.BAND_VERBS`
and offered on the bottom panel's band card. Hunting is not a verb: a herd is hunted from its own job.

- **One predicate, one dispatch.** `verb_enabled` (Scout and Trade need an idle worker, Split a pool that can
  fork, Move is always live) and `dispatch_verb`.
- **The sheet first, the target last.** Move arms the tile pick and the click is the order. Scout,
  Trade and Split open their sheet on the band's own hex — the band is selected there through the
  ordinary band-selection path (`_select_band_on_map`) and the pending verb is anchored on its tile
  (`ComposeState.open_verb`) — so the sheet renders in THAT band's drawer, under its verb row. The sheets
  keep their form builders in this controller (`build_verb_form`, over `_build_compose_sheet`): Scout is
  party + kit, Trade party + cargo + the mass meter, Split its workers stepper. Trade takes an OPTIONAL
  destination, pre-selected on the map (next bullet). The pick rules, banners, pre-selection and
  cancellation are `targeting.md` → "THE BAND VERBS' TARGET IS THE LAST STEP".
- **A Trade destination can be PRE-SELECTED on the map while the sheet is open.** The sheet registers
  `TargetingController.set_preselect` on every render, so the map highlights every band tied LIVE to
  this one for as long as the sheet is open. A click on a highlighted band sets the sheet's destination
  (`_set_trade_destination` → `_trade_destination`) and sends and selects nothing. The sheet then shows
  a read-only `To` row (`HudWidgets.build_read_only_field`) with a `✕` (`HudWidgets.FIELD_CLEAR_META`,
  `_build_field_clear_button`), and its Send COMMITS straight away through `_commit_trade`. The
  destination is re-resolved live every render, dropped when the tie parks, and reset with the verb.
- **Scout's send arms the pick; the click commits** (`_build_verb_send`). It is a toggle that arms
  `TargetingController.begin_verb_pick` with the sheet's values captured in a `commit` Callable
  (`send_expedition_to`). **Trade's send has no pick**: with no destination it is greyed with its reason
  ("ONE ROW PER GOOD"). The sheet stays open with its send drawn `armed`
  (`HudComposeVocab.VERB_SEND_ARMED_STYLE`), and re-arms on every render while armed, so an edit made
  while the pick is up is what the click sends. Split's button commits `split_band` itself. The labels
  stay `Send scouting party` / `Send shipment`.
- **The panel's subject stays on the sender** while a verb is pending for the panel band
  (`holds_panel_subject`). A targeting click never moves it either: it commits without selecting.
- **The sheet's lifetime.** A sheet's `✕`, a commit, a new verb pressed over it, a second Esc
  (`Main.escape_claimant`'s `ESC_VERB_FORM`) and a selection that leaves the band's hex
  (`note_selection_tile`) all close it; the FIRST Esc takes only the armed pick down
  (`verb_pick_cancelled` → `on_verb_pick_cancelled`, a re-render with the send un-armed).
  `render_band` / `render_faction` / `refresh_snapshot` reset the verb state when the panel band
  changes. The sheet is detached synchronously (`detach_verb_form`) before the drawer rebuilds, because
  a Trade sheet can hold a focused cargo field whose `focus_exited` must land inside
  `_trade_cargo_zones_rebuilding`.
- **The Trade sheet cannot be armed while the people knows no band to send to** (`known_bands(band_id)` empty;
  a parked tie and a band known only through a sibling both count). With none, it shows
  `COMPOSE_DESTINATION_NO_TIES` over a visible-and-disabled send; a pick armed for a manifest that
  becomes unsendable (no stores, empty, over cap) comes down with it (`_blocked_trade_send`).

### THE RECALL VERB FOLLOWS THE SIM, AND A CANCEL ASKS NOTHING

`core_sim::handle_recall_expedition` folds a party back **on the spot** when
`cancel_party_standing_in_camp` holds — it is an expedition, its `home_band_entity` resolves, it stands
on that band's own tile, and `pending_reveal` is empty. Anything else takes the ordinary `Returning`
walk home. So the single-recall path is TWO different orders, and the control has to say which:
recalling a party composed and launched in the same turn *"would just go away as if I never created
it"*, and offering it as **Recall** described a round trip that never happens.

- **ONE READING OF THE PREDICATE, in `HudBandLaborState.party_cancels_in_camp`.** All three surfaces —
  the parties-zone row `✕`, the parties inspector strip's link, the Occupants drawer's button — read it
  through `BandPanelController.recall_verb` / `recall_tooltip`, so the verb they show and the ceremony
  the press gets cannot disagree. It lives on the labor MODEL because it is a question about the
  snapshot (the party, and the home band it is already grouped under by `band_parties`), not about a
  panel.
- **THE FOUR TERMS ARE MATCHED EXACTLY**, in the sim's own order. A looser test — say *"the phase is
  hunting and it carries nothing"* — prints **Cancel** over a party that really does walk home, which is
  the same lie in the other direction. Co-location is EXACT and not comm range (the sim's `Returning`
  arm folds back within 2 tiles; doing that on a *recall* would teleport workers home rather than
  cancel an order that had not taken effect), and the pack is NOT a term — "nothing to deliver" is
  about the MAP, `pending_reveal` being the one thing an out-of-band fold-back cannot flush.
- **THE CANCEL BRANCH SKIPS `_confirm_destructive` ENTIRELY.** That dialog exists for an action that
  LOSES something: `Unassign all`, or a real recall abandoning a trip in progress. A
  party still in camp has spent no travel and abandoned no haul, and re-launching it is one press of
  the same verb — so a modal there is ceremony over a decision the player can simply re-make.
  **`Recall all parties (n)` keeps its single confirm and is otherwise untouched**: it acts over a
  MIXED set, and the prompt is the only place that whole scope is stated.
- **The GLYPH does not fork.** A `✕` removes the row on both branches; only the tooltip and the two
  worded controls change (`HudComposeVocab.PARTY_{RECALL,CANCEL}_VERB` / `_TOOLTIP`).
- **`pending_reveal_count` is a DECODER PROJECTION, not the wire field** — see
  `native-extension.md`. The client only ever asks whether a report is owed; the coordinates are a
  scout's accumulated reveals and would be hundreds of tiles per cohort per frame to answer a boolean.

**Judged as a PAIR, and neither half is a claim alone** — a rule that showed one verb everywhere would
satisfy either. `band_panel_preview`'s `_assert_row_recall_confirms` drives the REAL row builder and the
REAL `pressed` handler over three fixtures differing only in the terms under test: a field party
(Recall + dialog + no emit), a camped one (Cancel + emit + no dialog), and a camped one that still owes
a map report (Recall again — the case that separates the predicate from *"is it on the band's tile"*).
Sabotage results are in `harness-band-panel.md`.

### SPLIT IS A BAND VERB, AND IT IS NOT A MISSION (issue #511, `docs/plan_band_fission.md`)

`⌂ Split` sits among the band verbs because dividing people out of a band is an order to the band —
but it sends no party and picks no target. It opens the verb sheet on `COMPOSE_MISSION_SPLIT` in the
band's own drawer, and pressing its confirm emits **`split_band_requested`**
`{ faction, band_id, workers }`, which `Main.format_split_band` renders as the CLOSED three-token
`split_band <faction> <band> <workers>`. No party can settle: a scouting party is composed for
scouting, and no party surface carries a settle order.

**IT IS GATED ON WORKERS, NOT ON IDLE WORKERS**, unlike Scout and Trade. A split divides the
band; an assignment held by someone who leaves lapses with them, so a band whose every hand is busy
may still split. `_split_worker_pool` is the cohort's `working_age` straight off the dict, which is
the same quantity the sim bounds the command by (`available_workers`), so the stepper's ceiling and
the server's refusal cannot disagree. `BandPanelController.verb_enabled` holds both gates, so on zero
idle the two expedition verbs grey while `⌂ Split` stays live (`band_panel_no_idle`).

**THE SHEET IS THE STEPPER AND THE BUTTON, AND THE CONSEQUENCE RIDES THE `Workers` LABEL'S TOOLTIP,
BECAUSE THE INPUT IS ONE NUMBER.** The tooltip (`BandPanelController._split_tooltip`, plain text, one
fact per line) states the share it implies, what the new band would be (people, brackets, provisions,
families), the home band beside its now, the family limit and its warning where the people is under
one, and the after-note. It is routed through `HudWidgets.set_label_tooltip` (a Label tooltip is
otherwise a silent no-op) via the stepper row's `key_tooltip` parameter.
The people, the larder and the material all divide on that one share. **The verdict is not a line of
its own**: it hangs off the disabled button as a tooltip, for the height reason in "THE REFUSAL RIDES
THE DISABLED BUTTON'S TOOLTIP" below.

> #### ⛔ THE GEAR NO LONGER DOES, AND THE SHEET SAYS SO IN ONE SENTENCE
>
> *"The player picks one number and everything else divides on the share it implies, so there is
> nothing else to ask"* was the whole verb while a splinter's kit was a copy of the parent's. Since
> the per-band loadout arc a split **opens an outfitting window on the splinter**, standing at the
> proportional take it was just handed and revisable until the turn advances
> (`.claude/rules/client/starting-loadout.md`) — so the player picks a worker count *here* and a take
> *there*.
>
> The sheet keeps its single stepper: the take is not decided on it. What it gained is the third
> sentence of `SPLIT_BAND_AFTER_NOTE` — *"Outfit it before the turn ends."* — on a row the sheet was
> already spending, beside the two facts about where the new band appears. The card opens itself, so
> what a player cannot otherwise learn from this sheet is that the outfit is theirs to revise and
> that the turn is what ends it.

> #### BOTH HALVES ARE APPORTIONED IN **ONE** PASS
>
> `HudFormat.apportion_people_to` exists for this: the sheet apportions the new band's dependants and
> the parent's remainder in a single largest-remainder pass against `band people − chosen workers`.
> Running it separately over each half lets both round the same way and show **31 people leaving a
> band of 30**.
>
> **This is the ONE place the client rounds people, and it is its own arithmetic rather than a second
> opinion on the sim's.** The brackets arrive whole; 9 whole children divided by a 40% share the
> player chose is 3.6 children, and somebody has to decide. That is unlike the PEOPLE block, which
> stopped rounding entirely when the wire started carrying whole people. The chosen worker count is **pinned** to the integer the
> player picked and held out of the apportionment entirely, so the stepper can never disagree with
> the readout.
>
> **EVERY `now` IS THE TWO HALVES ADDED BACK UP**, never a second reading of the band. The first cut
> quoted `_split_worker_pool` on the Workers row's `now` side while its `after` side came out of the
> apportionment, and rendered `16 → 12` beside a new band of 5 — a band counted two ways,
> disagreeing by a person, which is the whole failure the apportionment exists to stop.

**THE FLOORS ARE THE SIM'S; ONLY THE SENTENCES ARE THE CLIENT'S.** `founding_min_workers` and
`founding_parent_min_workers` ride on every cohort, and `split_blocked_reason` composes
`SPLIT_BLOCKED_NEW_TOO_SMALL` / `SPLIT_BLOCKED_PARENT_TOO_SMALL` from them — **both when both hold**,
joined by `SPLIT_BLOCKED_SEPARATOR`, because fixing one otherwise just reveals the other. The client
holds no copy of the rule: a verdict cannot cross the wire when the sheet moves a stepper, since that
would be one field per possible composition. See `.claude/rules/core_sim/fission.md`.

**THE REFUSAL RIDES THE DISABLED BUTTON'S TOOLTIP; THE AFTER-NOTE IS THE LAST LINE OF THE `Workers`
TOOLTIP, ALWAYS.** A hint label under `Form the band` swapping its text between the refusal and the
after-note would change the sheet's height the moment the stepper crosses a floor, moving the controls
under the cursor that is still on the stepper; the sheet draws no label under the button at all.
`confirm.tooltip_text` carries `split_blocked_reason` (or `SPLIT_BAND_HINT` when legal), which is the
control the reason is about; the button is visible-and-disabled, never hidden. The after-note
(`SPLIT_BAND_AFTER_NOTE`) describes what the VERB does — where the band appears, that it moves like
any band, that the outfit closes with the turn — which is true whether or not the composition is
legal, so it is on the tooltip unconditionally.

**THE STEPPER'S KEY IS A PARAMETER** on `HudWidgets.build_party_stepper_row`, defaulting to the word
the expedition sheets want. This sheet passes `SPLIT_STEPPER_LABEL` (`Workers`): a sheet whose
whole claim is *this is not a party* must not label its one input `Party`.

### The KIT row rides the SCOUT sheet, on the `expedition` job

A scouting party resolves `KitRoster.JOB_EXPEDITION` (the spec, the gear line and the no-withholding
rule are in `labor-ui.md` → "The `expedition` job"), and three things are this sheet's own:

- **The row sits between the party stepper and the hint**, the placement every other sheet and role
  card takes: a kit describes the crew, so its row goes with the crew.
- **The selection is PER BAND, keyed through `_role_kit_key` (`"<band entity>:<role>"`)** with the job
  token as the role. The panel cycles bands, and a per-job key alone would carry a choice made for one
  band's party onto every other band's sheet.
- **THE KIT RIDES THE COMMIT.** The send captures it into the armed pick, and the click calls
  `TargetingController.send_expedition_to(band, workers, tile, kit_id, default_kit_id)`, which emits
  `send_expedition_requested` with the pair. `Main.format_send_expedition` appends the tail through
  `_kit_token`, which OMITS it at the job default — so a composition that never touched the picker
  sends no kit and the sim resolves its own default. `HudWidgets.SEND_EXPEDITION_CONFIRM_META` is the
  confirm's handle, the missions' sends being different signals with non-interchangeable
  payloads.

**THE TRADE SHEET QUOTES NO KIT AT ALL.** It mounts no picker, its payload carries
no `kit_id`, and `_kit_token` therefore emits nothing — so `send_trade_expedition` resolves the
`expedition` job's default sim-side, which is the kit a shipment now wants.

### Frames

`cargo xtask command-guard` composes a non-default kit on every grammar that takes one and parses every
line with the real server parser.

## A SHIPMENT IS THE TRADE VERB, AND IT SHARES NO FIELD WITH A HUNTING PARTY (arc #527, issue #517)

`BandPanelController._fill_trade_compose_sheet`. **`📦 Trade`** is a verb of its own rather than a mode
of a hunting party for the plainest reason available: there is no field the two have in common. A
shipment names another BAND, not a herd; it carries a manifest, not a floor; and its readout is a mass
meter, not a trip forecast. The sheet is **[To] → PARTY → CARGO → the mass meter → send**, on the
sender's own drawer; the destination is pre-selected on the map while the sheet is open, or, with none
set, the click the send arms.

**The launch grammar is its own** — `send_trade_expedition <faction> <band> <party_workers>
<destination_band_id> [food <amount>] [material <material_id> <amount>]... [kit <id>]` — whose tail
is a REPEATED manifest, so the HUD carries a **`send_trade_expedition_requested`** signal of its own
whose payload holds a cargo LIST. A grammar no
other party verb's payload could express gets its own signal, and `Main.format_send_trade_expedition`
is its own builder for the same reason.

### ONE ROW PER GOOD — the sheet is the approved prototype

The sheet follows the maintainer-approved prototype (`trade_sheet.html`), top to bottom:

```
TRADE · FROM FIRBROOK
Load a shipment                                  ✕
To       Rushford · 3 tiles NE                   ✕     (or `Pick a band on the map`, WARN)
Porters                                  [−] 1 [+]
1 of 2 free workers · each carries 6.0
Pack                                 0.0 of 6.0 carried
▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬ (WARN when full)
CARGO
  Food    77.7 held                  [−][ 0.0][+] All
  Hay     6.0 held · weighs 0.5 each [−][ 0.0][+] All
▸ Bone    8.5 held · 4 grades        [−][ 0.0][+] All
[ Send shipment ]
Pick a band on the map to trade with. Load something first.   (WARN, also the Send's hover)
```

- **One row per GOOD** (`_trade_cargo_goods`): Food, Hay, then each material in the order the band
  first lists it. A material the band holds none of has no row. The row's name is the material id
  capitalised; its second line is `<held> held`, `· N grades` when there is more than one, and
  `· weighs X each` only when one unit is not one unit of pack space.
- **The manifest underneath is unchanged — one amount per PILE.** `_trade_cargo_rows` and
  `_trade_manifest_lines` are untouched, so the command a loaded sheet sends is the one it always sent
  for the same cargo (`trade.gd`'s `_assert_the_command_is_unchanged`).
- **A good loads BEST GRADE FIRST.** Its piles are ordered by their readings' VALUES, axis by axis in
  declared order, highest first (`_trade_batch_sorts_before`) — the sim's numbers, no client table of
  grade words. A good's amount is dealt over its piles in that order (`_write_cargo`), so `+` and
  `All` take the best and `−` gives back the worst.
- **Grades are collapsed by default** behind a drawn `DisclosureTriangle`
  (`HudWidgets.CARGO_GRADES_TOGGLE_META`). An open good lists one line per grade, the whole axis text
  WRAPPING rather than eliding, each with its own `−` / amount / `+` and no `All`. A good of one grade
  draws a same-width spacer instead. Which goods are open (`_trade_open_goods`) resets with the verb.
- **The controls are light so the name gets the width**: `TRADE_CARGO_CONTROL_SEPARATION` and the
  narrow `TRADE_CARGO_FIELD_WIDTH` keep a good's name and second line whole in the tile card's column;
  `All` is an inline link (`CARGO_CONTROL_MAX` meta).
- **A full pack greys every `+` and `All`** with `TRADE_PACK_FULL_REASON`; a row already carrying all
  the band holds greys them with `TRADE_CARGO_ALL_LOADED_REASON` (`_cargo_add_blocked_reason`, off the
  same ceiling the control clamps to). The bar draws WARN once less room is left than half the tenth
  the sheet names amounts in (`TRADE_PACK_FULL_EPSILON`).
- **Fewer porters TRIM the load; they do not refuse it** (`_fit_manifest_to_pack`, every render): the
  goods give back from the last row up, each worst grade first, floored onto the tenth, until the pack
  holds it. The over-cap Send reason stays as a guard and is unreachable in play.
- **Porters** is the party stepper (`TRADE_PORTERS_LABEL`), its `+` greyed at the idle count with
  `TRADE_PORTERS_AT_MAX_REASON`; the line under it is `N of M free workers · each carries X`, X the
  sim's resolved `carry_per_worker`.
- **The Send waits for a destination and a load**, each a clause of its hover and of the WARN line
  under it (`TRADE_SEND_NEEDS_DESTINATION`, `TRADE_SEND_NEEDS_CARGO`). **There is no armed pick on this
  sheet**: the destination is set by a click on a ringed band while the sheet is open, and the Send
  commits to it. The sheet ends at the Send and that reason line; no closing hint follows it, a
  good's own `weighs X each` being where a carry weight is stated.
- **The `To` row is always drawn**: the picked band named as the cycler names it, then
  `N tiles <bearing>` to where the tie last saw it (`_trade_destination_where`, `compass_bearing`),
  with the REMEMBERED sighting and its `≈` walk on the value's hover; unpicked, `Pick a band on the
  map` in WARN with no `READ_ONLY_FIELD_META`.

> **What this supersedes in the sections below:** a manifest row per PILE with its rating on the face, the
> `Max` button and its two hints, the `Mass ▰▰▱` meter, and an over-cap manifest disabling the Send.
> The tie gate, the remembered-position keystone, the typed field's rules, the floors and the three
> mass terms below all stand.

### KNOWING WHERE A BAND IS BELONGS TO THE PEOPLE; THE TIE IS PER BAND

A shipment has one site: its subject is a band, reached on the map — pre-selected by a click while
the sheet is open. The click resolves any band the PEOPLE knows (`TargetingController.trade_destination_at`
over `HudBandLaborState.known_bands`, keyed on the durable `band_id`): an own band, a visible band, or one
any of the player's bands holds a connection row to — live or parked. Tie strength is per band and stays
the readout of the selected band's own row; it does not gate a send, and the sim aims the party at the
live tile if the band is visible, else the freshest sighting across all the player's bands.

- **A GHOST IS RINGED AND CLICKABLE LIKE A VISIBLE BAND.** A known band that is not in `populations`
  is drawn as a remembered (ghost) band at the freshest sighting, and that hex is unseen by definition,
  so the explicit highlight set (`AnnotationRenderer.highlighted_at` and the ring draw) is NOT fog-gated — only
  the herd glow is, because a herd the viewer cannot see would be a leak.
- **The `📦 Trade` verb is gated on IDLE WORKERS and never on the ties**; a people that knows no other band
  gets `COMPOSE_DESTINATION_NO_TIES` on the sheet over a visible-and-disabled send, since no click could
  be accepted.
- **The `To` row states a pre-selected destination** — named as the cycler names it
  (`_connection_subject_label`), the REMEMBERED sighting and the `≈` walk under it — with a `✕` that
  clears it. The tie is re-resolved live every render; one that parks drops the destination.

### THE DESTINATION IS REMEMBERED, NEVER SEEN — the arc's keystone, rendered

A connection can only ever grant `Discovered` (`.claude/rules/core_sim/connections.md`), so
`lastSeen{X,Y,Turn}` is where the subject WAS and nothing may render it as a live position. The `To`
row's hover states it through `_trade_destination_notes` — the sighting
and its turn in those words, and the walk
quoted from it wears a **`≈`** and the clause *"if they are still there"*. A remembered band behaves
exactly like a remembered herd, which every player has already been taught by a herd that moved.

**The walk is `SourceForecast.outbound_travel_turns`, this client's ONE definition of travel**, asked
about the remembered tile — not a second `distance ÷ move_rate` free to drift from the one the hunt
readout and the server's own launch feed use. It is omitted entirely when the band publishes no move
rate or either tile is unknown, rather than quoting a fabricated 0.

**A tie carries only ids, so the subject's NAME is resolved client-side** through
`HudBandLaborState.band_label_for_id` — the ONE band-naming join in this client, and the same one the
shipment's `Bound for` row and the parties-strip row use, so a band cannot be called three things on
three surfaces. A subject still in `player_bands` is named exactly as the cycler names it (the cohort's
own `name`, `HudFormat.band_name`); one the roster cannot resolve is named by where it was
(`Band near (44, 9)`). The raw `BandId` is a database key and never reaches a label.

### THE MANIFEST IS ONE ROW PER PILE, AND A MATERIAL ROW SHOWS ITS RATING

Each larder is one commodity and so one row — `Food` off the band's provisions and `Hay` off its
`fodder_store`; the materials are one row per BATCH, which is one
pile of one material AT ONE RATING — the shape the sim's own store keeps (`BTreeMap` of
`(material, rating band)`). **A mammoth hide and a hare pelt are both `hide`**, and a row that merged
them would offer a quantity of something the band does not hold. The row's face is
`hide · tough: excellent · supple: poor`, spelled with the Production overlay's own keys so one pile
reads the same wherever it is quoted.

- **The face ELLIPSES and the tooltip carries the whole rating.** A rating vector is verbose by
  nature and this row will not get wider, so the STRING is shortened —
  `OVERRUN_TRIM_ELLIPSIS`, never `clip_text`, which cut mid-word with no mark
  (`bone · dense: excellent · long: fa`) and read as a broken label rather than a shortened one. The
  hover text repeats the whole face beside what the band still holds, so nothing is unreachable.
  **AN AXIS IS NEVER DROPPED FROM THE DATA to make it fit**: the axes are the whole reason a hide and
  a pelt are different rows, so the underlying label always carries every one of them.
- **The `+` steps a whole unit and CLAMPS TO THE ROW'S CEILING**, so a 0.6 pile is reachable in one
  press rather than being unshippable for want of a fractional control.
- **…and the amount that press leaves is EXACT, so the emitted one is FLOORED, never rounded**
  (`Main.cargo_wire_amount`). The clamp puts the band's precise holding on the row — `137.456789` food
  — and `resolve_shipment` refuses on `held < amount`, so a tenth of a unit of legibility on the
  command line is a refused shipment: *"the band holds 137.46 provisions, not 137.50"*, on the very
  press this sheet teaches. Rounding can also carry the manifest's mass over the cap the meter above
  just said it was under. **Two grids bind, and above ~8 units the coarser one is the WIRE's**: the
  line is text, so the server parses it back through an `f32` before quantising to `Scalar`, and an
  amount floored onto the fixed-point grid alone still reconstructs above the pile about 40% of the
  time. The FEED NOTE keeps one decimal — it is prose for a person, and it is not what the server
  reads. `cargo xtask command-guard` drives a fractional pile end to end and compares what the real
  parser reconstructs against the pile in ticks.
- **The state is remembered per BATCH KEY** (`material id | rating bands`), so a snapshot that moves a
  pile's size cannot silently move the player's choice onto a different pile.
- **The command emits one `material <id> <amount>` line per ROW**, in the order the sheet lists them.
  The parser keeps each line separately, so two piles of hide leave as two lines. **Only the
  COMMODITY lines are summed, each on its own account** — `food` and `fodder` each name one
  commodity, and the two totals are floored SEPARATELY (`Main.cargo_wire_amount`) because the server
  checks each token against a different store.
  An amount both the 32-bit parse and the ×10^6 hold exactly is sent as typed; only an inexact one is backed
  off and floored.

#### THE ROW IS `Hay  [−] [ 6.0 ] [+] [Max]` — FOUR CONTROLS, THREE OF THEM ADDITIVE (issue #620)

The steppers alone were the whole control, and at `COMPOSE_CARGO_STEP` (1.0) **a 6-worker party's
full hay load is 72 presses** and a food load 36. They are good at the nudge and hopeless at the
load, so the row gained a typed `LineEdit` between them and a `Max` button after them. Nothing was
taken away: `−`/`+` still step a whole unit, and all four controls share one ceiling.

⛔ **A `LineEdit`, NEVER A `SpinBox`, AND NEVER A CUSTOM KEY-EATING CONTROL.** `TextEntryFocus`
holds the client's ONE definition of *"the player is typing"* — `node is LineEdit or node is
TextEdit` — and `KeyboardArbiter` reads it to decide whether the POLLED keyboard reads may act at
all (`keyboard-arbiter.md`). A `SpinBox` wraps its field in a `Control` that predicate does not
match, and a bespoke widget matches nothing: either one leaves WASD panning the map and the
single-letter panel toggles firing **on the keystrokes meant for the number**. `Esc` is consumed at
the field (`KeyboardArbiter.is_escape_key`, never a raw keycode compare — `hotkey-guard` refuses
one), so abandoning a half-typed amount does not also open the pause menu.

**THE EFFECTIVE MAX FOR A ROW IS BOTH CAPS AT ONCE** (`_trade_row_max`):

```text
row_max = min(what the band HOLDS,
              (carry_cap − the mass of every OTHER row) ÷ this row's carry weight)
carry_cap    = party_workers × carryPerWorker
carry weight = 1.0 food · carryFodderWeight hay · the material's catalogue carryWeight
```

⛔ **OTHER rows, never all of them.** A row's own current amount counted against its own headroom
makes `Max` unable to reach the cap at all — press it and the row grows by nothing, because the
space it already occupies reads as spoken for. The other-rows term goes through
`_trade_manifest_mass`, so the headroom offered and the cap the send is refused at come from one
expression. A band publishing no carry number (cap 0, the meter's "unknown ceiling") or a row whose
carry weight is 0 has no second cap, so the held one stands alone.

**ALL THREE WRITING CONTROLS CLAMP TO `row_max`, and `+` GREYS OUT ON IT.** `amount >= row_max`,
never `amount >= held`: a band holding 84 food against a full pack has nothing more this shipment can
take, and a live `+` there offers a press that the meter directly below it refuses. Reaching an
over-cap manifest is still possible and still taught — **by shrinking the PARTY under a load already
composed**, which is where the cap actually moves in play — rather than by a control walking past its
own ceiling.

**Only the PACK term of `row_max` is floored onto the tenth; the PILE term stays exact.** The
asymmetry carries two things at once. An unfloored pack term lands the manifest on the cap to within
a float ulp, which the meter's own `mass > cap` test can read as OVER — the send disabling on a load
the client itself just composed. And an exact pile term is what leaves the band's precise holding on
the row when a `+` runs the pile out (`137.456789`), the amount `Main.cargo_wire_amount` exists to
floor; flooring it here would retire that path and make the command-guard fixture below vacuous.

**EVERY VALUE, TYPED OR FROM `Max`, IS FLOORED TO `COMPOSE_CARGO_AMOUNT_DECIMALS` (one) — never
rounded.** Two reasons, and the second is the load-bearing one:
1. the field and the payload then always agree, instead of a row reading `6.0` while `6.04998` goes
   on the wire (the readouts render `HudCraftingVocab.BATCH_AMOUNT_FORMAT`, the same one decimal);
2. **flooring can never push a manifest over a cap and rounding can.** Leaving ≤0.1 units behind is
   invisible; exceeding the cap is a server refusal the player did not cause.

**ON COMMIT — `text_submitted` (Enter) AND `focus_exited` (leaving) — EVERY REFUSAL PUTS THE LAST
COMMITTED VALUE BACK. It does not zero.** A player who selects all, deletes and clicks away has not
asked to unload the wagon, and a composed manifest destroyed by a stray keystroke is far worse than
a row that ignored one. **Zeroing a row stays an explicit act: type `0`.**

| Reading | What the row does |
|---|---|
| empty, or no float in it | reverts to what the row was showing |
| `NaN` / `inf` | reverts — neither names a quantity |
| negative | clamps to `0` (which is what "take it all off" means) |
| above `row_max` | clamps to `row_max`, **and the field's text snaps to it on the spot** so the player sees the clamp rather than wondering why the meter disagrees with what they typed |
| `Esc` | reverts and releases focus, the event consumed |

**`Max` DISABLES WITH ITS REASON**, the "visible and disabled with its reason" convention this zone
uses everywhere: `COMPOSE_CARGO_MAX_AT_CAP_HINT` when the row already sits at `row_max`,
`COMPOSE_CARGO_MAX_NO_ROOM_HINT` when `row_max <= 0` (no headroom, or the band holds nothing). A
disabled button that says which cap stopped it beats an enabled one that answers a press with
nothing — and the AT-CAP state is also the only reading that catches a `row_max` built from the
headroom alone, since `_set_cargo_amount`'s own clamp still lands that row on the pile.

**ONE WRITE PATH.** Typing, `−`/`+` and `Max` all land through `_set_cargo_amount`, so the mass
meter, the manifest lines and the Send button's enabled state move together. A second spelling of
"the row changed" is how a meter comes to disagree with the payload it is metering.

#### A STEPPER FLUSHES THE FIELD, RESOLVES LIVE, AND TAKES NO FOCUS

Reported as *"when I manually enter a value, then use the +/− keys, it ignores what I just entered."*
Three separate faults stacked on that one press, and each is load-bearing on its own:

1. **The buttons took focus.** A focusable `Button` grabs the keyboard on MOUSE-DOWN, which fires the
   field's `focus_exited`, which commits, which rebuilds the sheet — freeing the very button the
   click is still inside, so the mouse-up never becomes a `pressed`. The typed amount landed and the
   STEP silently did not. The three row buttons are `FOCUS_NONE`, so the field keeps the keyboard
   across the whole gesture and the press always arrives.
2. **The callbacks captured their row's state at BUILD time.** `_step_cargo_amount` /
   `_max_cargo_amount` capture the row KEY and nothing else: the amount and the ceiling are both
   re-read at press time, because both move while the sheet stands — the amount when the player
   types, the ceiling whenever any OTHER row does, since `row_max` is measured over their mass.
3. **Nothing committed the pending text.** With the buttons unfocusable, a press is the only thing
   left that can, so `_step_cargo_amount` flushes first — through `_commit_cargo_field`, never a
   second parse. The flush is **row-agnostic**: a pending amount in the Food field changes the
   headroom the Hay row's `Max` is about to compute, so only the one focused field can be pending and
   it is flushed whichever row it belongs to.

⛔ **A TEARDOWN THAT DETACHES WITH `remove_child` FIRES `focus_exited` SYNCHRONOUSLY INSIDE THE
REBUILD — and the engine cannot tell you that is what happened.** Measured during teardown, the dying
field answers `is_inside_tree() == true` and `is_queued_for_deletion() == false`, exactly as a live
one does; guards on either are inert. So the controller says so itself, with
`_trade_cargo_zones_rebuilding` set around both detaching calls: `detach_verb_form` (the sheet leaving
the drawer's host, which `render_subject_drawer` runs first on every redraw) and the panel's
`set_zones` (`BandCityPanel._free_zones`).
Without it, two failures ride together: the dying field re-commits its OWN stale text over the value
the press just wrote, and the commit's `rerender()` re-enters `set_zones` mid-`remove_child`, which
Godot refuses outright (*"Parent node is busy adding/removing children"*), leaving the zone tree
half-built. The same marker covers a SNAPSHOT rebuild, where the focus key must survive or a turn
landing mid-word takes the keyboard off the player.

**A WRITE THAT CHANGES NOTHING REBUILDS NOTHING** — `_set_cargo_amount` compares before it stores.
Re-rendering an unchanged manifest was never worth anything, and it is one fewer teardown for the
above to be right about.

**THE FIELD'S FOCUS SURVIVES THE REBUILD.** The sheet is rebuilt wholesale on every snapshot, so
without carrying the focused row's key, its text and its caret (`_trade_cargo_focus_*`, restored on
`tree_entered` because a `Control` cannot hold focus before it is in the tree), a turn landing
mid-word frees the field under the player's hands: the keystrokes so far are gone and the keyboard
is silently back on the map. A field freed by a rebuild emits `focus_exited` too, which is why the
release only forgets the key when the node is still standing — and why the commit guards against
re-entering itself (`_trade_cargo_committing`).

**The row's controls are found BY META, never positionally.** `HudWidgets.CARGO_ROW_KEY_META` on the
`HBoxContainer` and `CARGO_CONTROL_META` (`minus` / `field` / `plus` / `max`) on each control. Both
harnesses used to walk the row — the `+` was "the last child" — and that walk found `Max` and pressed
it believing it was the `+` the moment the fourth control landed.

**Frames:** `trade_cargo_typed` (an amount typed and taken), `trade_cargo_typed_invalid` (both
malformed readings reverting), `trade_cargo_typed_held` (clamped by the PILE, the pack still roomy),
`trade_cargo_typed_cap` (clamped by the PACK on a `7.35` ceiling, so flooring and rounding differ),
`trade_cargo_max` (`Max` filling the row to `11.2`, the pack exactly full, and the two dead `Max`
states side by side), `trade_cargo_typed_then_stepped` (a value typed, then `+` with a REAL pointer
gesture and no Enter in between — `20.0` becomes `21.0`, and the field keeps the caret) and
`trade_cargo_step_clamped` (a press that would overrun lands ON the ceiling, the pack exactly full,
every `+` in the sheet greyed while every `−` stays live).

**Every rule above is sabotage-verified one at a time**, each failing a DISTINCT assertion: dropping
the held cap, the pack cap, the other-rows exclusion, the floor, the revert, the field's
focusability, the flush, the live resolution, the stepper clamp, the teardown marker, and the
buttons' `FOCUS_NONE`.

#### HAY IS THE THIRD ACCOUNT, AND WHICH ACCOUNT A ROW IS, IS ITS `id`

Issue #590. A shipment carries food, hay and materials, and **hay and bread never convert** — they
land in two different larders at the destination, so a herd can never eat its keepers' bread. The
sheet therefore lists them as two rows, the command spells them as two tokens (`food <amt>` /
`fodder <amt>`), and **nothing on screen totals them**: a figure covering both accounts is the
retired trade-goods axis under a new name. The one place the three accounts meet is the mass meter
below, and they meet there as PACK SPACE rather than as a quantity of anything.

⛔ **`is_material` DOES NOT SAY WHICH STORE A ROW DRAWS FROM, and it has not since hay joined.** It
answers *batch or larder*, and there are now two larders — so every commodity fork keys off the row
instead: the SHEET tells them apart by `TRADE_FOOD_ROW_KEY` / `TRADE_FODDER_ROW_KEY`
(`_set_cargo_amount`, `_trade_manifest_mass`) and the COMMAND FORMATTER by the manifest line's `id`
(`HudConst.STORE_ITEM_PROVISIONS` / `HudConst.CARGO_ITEM_FODDER`, in
`Main.format_send_trade_expedition`). A plain `else` at any of those four sites pours a hay press
into the food token, silently, against a larder that does not hold it. The row set is HAND-LISTED
rather than derived from the wire, so adding a fourth account means sweeping all four again.

`cargo xtask command-guard` is what holds this: its fixture band carries an ~84-unit hay pile beside
its ~21-unit food one, and the Rust half compares each emitted token against the pile it names BY
NAME — so a `fodder` amount checked against the food pile fails there rather than in play.

**The drive loads the two piles by DIFFERENT controls, and the split is what keeps the gate honest**
(issue #620). The hay row goes through `Max`, one press, which is what a player reaches for on a pile
that size and what took `CARGO_LOAD_MAX_PRESSES` back from 128 to 32. The food and hide rows stay on
the `+` loop, because that is the only path that leaves the band's EXACT holding on the row —
`21.050001`, a value `%.1f` rounds UP past the pile and the fixed-point floor alone still
reconstructs above. Driving every row with `Max` would leave this gate comparing whole tenths against
whole tenths, which any rounding survives. The constant remains a TOOLING bound on the drive, never a
statement about the step.

### THE MASS METER IS A COURTESY; THE SERVER'S REFUSAL REMAINS THE AUTHORITY

```text
mass = Σ food rows
     + carryFodderWeight   × Σ fodder rows
     + Σ (material row amount × that material's catalogue carryWeight)
cap  = party_workers × carryPerWorker
```

Every term is a per-cohort number the sim publishes, so a tuning change moves the meter and the
refusal together. **None is a literal here** — a raid's pack is a different number, and a client
composing a trade cap out of it would be one config edit from quoting a cap `send_trade_expedition`
refuses.

**THE TWO KINDS ARE NOT THE SAME, AND THE CARRY ONE IS WHY THIS SHEET MAY HOLD THE EXPRESSION AT
ALL** (issue #626). The carry weights are config levers echoed verbatim: what a unit of hay or hide
costs in pack space is a property of the GOODS. `carryPerWorker` is not a lever — it
is the sim's RESOLVED answer to *"what does one worker on this shipment carry"*, with whatever carry
depends on already applied. So the client's whole share of the rule is the multiplication by the
party, and a carrier-side model — a cart kit's stat, a tech factor, a road grade — changes the
published number with nothing on this sheet to edit. A client that owned the carry FORMULA instead
would render a cap the sim does not enforce the day carry stopped being head-count alone, and
nothing would fail: the meter would just lie.

**THREE TERMS, AND THE HAY ONE FAILS IN THE DANGEROUS DIRECTION.** A meter missing the fodder term
UNDER-prices every manifest with a bale in it: it reads lighter than the sim will weigh it, so the
send button goes live on a load the server then refuses — the exact failure the material lever
shipped to prevent, one account over. `carryFodderWeight` is FINITE AND >= 0 rather
than positive; `0` legitimately means "hay is weightless".

**The mass expression itself lives in ONE place, `DetailFormat.shipment_mass`**, because the in-flight
`Carrying:` row prices the same pack (`band-readouts.md` → "A trade party states WHO IT IS FOR"). This
sheet's `_trade_manifest_mass` only splits its mixed row list into the three accounts that expression
takes. Two copies of a formula are two answers about one pack, and the row's copy had already drifted:
it divided the cargo's FOOD by the mass cap. The meter exists so the player never meets that refusal; an over-cap
or empty manifest disables the send with its reason, which is the "visible and disabled with its
reason" convention this zone uses everywhere.

**The party stepper's ceiling is the band's IDLE WORKERS and nothing else**, the rule every launch
sheet follows. What bounds a shipment is the meter, not a head count.

**Frames** (`ui_preview`'s `chapters/trade.gd`): `trade_verb_row` (the verb row, and the frame that
proves the `📦` mark DRAWS — a mark missing from this client's fallback font renders as an invisible
gap that no assertion catches), `trade_sheet` (the sheet on the sender's drawer, no destination on it),
`trade_cargo_loaded`, `trade_hover_destination` (the send armed and the pointer over the tied band:
`TRADE Ashfell → Brackwater · Last seen … · ≈5 turns out …`), `trade_sheet_destination` (the band
pre-selected: the `To` row, its sighting, its `✕`), `trade_cargo_hay` (the hay row loaded
beside the food and hide ones, the meter carrying its 0.5-weighted mass), and `trade_cargo_over_cap`.

## The Peoples tab (issue #549)

The band page's fifth zone, `peoples` (`BandCityPanel.ZONE_PEOPLES`, labelled
`HudWorkVocab.ZONE_TAB_PEOPLES`): the ties THIS band holds
(`HudBandLaborState.connections_for_band(<its band_id>)`). A connection is per observer band, so the
zone is declared on band pages only (`BAND_ZONE_LAYOUT`); the faction page has none.

- **A page of its own**, like Trade.
- **The tab** (`ConnectionsRoster.build_tab`, through `BandPanelController.build_peoples_zone`): the
  head, then EVERY tie as a plain list of rows (`HudConnectionsVocab.LIST_NAME` names the box). No row cap
  and no `+N more`, and no scroll of its own: the tab's rows are part of the page, which scrolls as one.
  The rows sit in a right gutter the Trade list popover's width wide, so a row's state word never touches
  the page's scrollbar.
- **The wide section** (`ConnectionsRoster.build_section`): the same head and rows, flowed into the Parties
  zone's columns after Trade's section.
- **The badge**: the treaty proposals waiting on this band's answer (hot) while any wait, else
  `ConnectionsRoster.badge_text` — how many ties the band holds, parked ones included; no badge at none.
  Pushed with the other tab badges in `_push_zone_badges` (`_push_peoples_badge`).
- **Treaty proposals awaiting an answer** head the rows (and the wide section), under `Waiting on an
  answer`, only where one is pending. See "The treaty proposals, on the Peoples tab".
- **Head**: `PEOPLES WE KNOW` and the tie count. No ties: the head alone and one line, *This band
  has met no other people yet.*
- **A row is two lines.** Line 1: the subject's name · strength as a whole percent · the state word.
  Line 2: the remembered sighting, `HudComposeVocab.COMPOSE_DESTINATION_REMEMBERED_FORMAT` — the
  shipment picker's own sentence — or `HudConnectionsVocab.IN_SIGHT_FORMAT` (`In sight at (x, y)`)
  when `last_seen_turn` is the turn that just resolved (`ConnectionsRoster.remembered_line(tie, turn)`,
  which the picker's destination notes call too, so the two surfaces agree). Both lines are single-line labels that ellipsise, so a row cannot
  wrap to a third. The row's hover is the whole name, then the first-met and last-contact turns.
- **THE FRAME'S TURN IS ONE AHEAD OF EVERY CONTACT STAMP.** `advance_connections` stamps contact with the
  tick of the turn being resolved (Visibility stage); `advance_tick` increments it in the Snapshot stage
  before the frame is captured, so `snapshot["turn"]` / `current_turn()` is one past the turn whose
  contact the frame carries. "This turn" therefore means the turn that just RESOLVED:
  `HudConnectionsVocab.resolved_turn(frame_turn)` (`RESOLVED_TURN_LAG`), with `age_of(stamp, frame_turn)`
  its floored-at-0 age. Every reader goes through it — `tie_state`, `remembered_line`, the stationed
  hover's news age, the heart's "last seen N turns ago" and the map's remembered-ghost `news_age`.
  Comparing the raw frame turn to a stamp read `fading` over a band in sight (the % rose every turn,
  the word never said growing).
- **The three states** (`ConnectionsRoster.tie_state`): `growing` (HEALTHY) when
  `last_contact_turn` is the resolved turn; `fading` (INK_DIM) when there was no contact and strength
  is above `HudConst.TIE_STRENGTH_NONE`; `parked` (WARN) at that strength.
- **A parked tie is shown.** Its second line is amber and says what to do and where:
  `No tie — meet them again. Last seen at (x, y), turn N.` A parked tie with no recorded tile reads
  `No tie — meet them again.` The full sighting sentence is on that line's hover.
- **Order**: live ties by strength, strongest first; then parked ties by `last_contact_turn`, most
  recent first; ties on either key by `subject_band_id`.
- **The name** (`ConnectionsRoster.subject_label`, also the shipment picker's): the player's own
  roster label (`band_label_for_id`); else the tie's `subject_name`, the name it answered to when
  last seen; else `Band near (x, y)`. A raw id never reaches a label.
- **Refresh**: `Hud.update_connections` calls `BandPanelController.refresh_connections`, which
  re-fills the live tab or section in place on the same frame (`ConnectionsRoster.refill`: the head
  and the rows, so the tab's scroll keeps its node and offset) and re-pushes the Peoples badge. The
  controller keeps the content's handle, its band and what it was built from (the current turn and
  that band's ties); an unchanged pair does nothing. A frame that also moves populations re-renders
  every zone through `update_band_alerts` as before.
- **The drawer's flat no-dock host carries it too**: it has no tabs, so after the Parties zone it
  mounts `BandPanelController.build_flat_sections` — Trade's section, then the roster section — in
  the drawer's own scrolling flow (the Parties list's scroll is a few rows tall there). The roster is
  tracked like the dock's, so a connections-only frame re-fills it.

Frames: `ui_preview`'s `connections_roster` (thirty ties on the Peoples page —
growing, fading named by its remembered `subject_name`, fading named by its tile, and a parked tie
at the foot), `connections_roster_scrolled`, `connections_roster_ties_only`,
`connections_roster_empty`, `connections_roster_drawer` and `connections_roster_drawer_scrolled`
(the no-dock drawer), in `chapters/trade.gd`.

### STATION PEOPLE — the roster's link, and the sheet it opens (issue #774)

A band posts some of its people at any band its people knows (a parked tie, or a tie held only by a sibling, still counts; sim half:
`.claude/rules/core_sim/expeditions.md` → "A stationed party"). The client half is four small pieces,
none of them a new panel.

- **The link.** Line 2 of every roster row carries `Station people` at its right end
  (`ConnectionsRoster._build_station_link`), so a row stays two lines and the remembered-sighting
  sentence ellipsises first. It is ALWAYS drawn, and the TIE does not gate it: it greys only for people
  already posted or walking there (`Stationed`) and for no free workers. **Hospitality is the server's to
  refuse and the client does not gate on it**: a tie carries no faction on its subject, and
  `FactionPolicyState` publishes only the viewer's OWN `hospitality`, so a host that turns them away
  surfaces as the server's refusal in the feed. One post per host per band is the client's offer
  (`HudBandLaborState.station_party_for_host`, outbound or stationed); no server rule backs it.
- **The `Trade` link beside it** (`ConnectionsRoster._build_trade_link`), on the same rows, wearing the
  Trade band verb's own mark (`HudSprites.for_mark` of the `BAND_VERBS` entry, the verb's glyph where the art
  fails to load) and the word `Trade`. A press (`BandPanelController._on_trade_link_pressed`) opens the
  band's Trade sheet through `dispatch_verb`, then hands the row's band to the sheet through the
  pre-selection `choose` seam a map click uses (`TargetingController.choose_preselected`), so the `To` row and
  its `✕` are the sheet's own. It rides the `diplomacy` bundle (`HudConnectionsVocab.TRADE_PRESS_KEY`) rather
  than a fifth parameter on every builder. Greyed only with the verb's no-idle-workers sentence. Guarded by
  `ui_preview`'s `station` chapter with a real pointer click on the link.
- **BANDS KNOWN ONLY THROUGH A SIBLING HAVE A ROW TOO** (`HudBandLaborState.known_through_siblings`,
  `ConnectionsRoster._build_known_row`): a band this one holds no row to, another of the player's bands does,
  and which is not one of the player's own. Line 1 is its name and the word `known`; line 2 reads
  `Known through <sibling> · last seen at (x, y), turn N` (`HudConnectionsVocab.KNOWN_THROUGH_FORMAT`), the
  sibling being the observer of the freshest sighting, with both links enabled. These rows count in the head
  and the badge. The selected band's OWN tie readout (strength, state word, `No tie — meet them again`) is
  unchanged on its own rows: it is that band's tie, still meaningful.
- **The row while posted.** `stationed` (HEALTHY) replaces growing / fading once the party has
  ARRIVED (phase `stationed`) — a party still walking leaves the tie's own word, since saying
  `stationed` over a tie that is still fading would be untrue. A post no longer tops its tie up live: the
  tie rises when a runner's report reaches home, so a far post's tie can fade for the runner's walk after
  arrival; the word says where the people are, and its hover says `Their news keeps the tie strong.` The hover adds
  `N of your people are stationed with them · news about K turns old`, K = `age_of(last_seen_turn,
  current turn)`. `ConnectionsRoster.tie_state` stays pure; the override is `_build_row`'s.
- **The sheet** is a verb sheet of its own mission (`HudComposeVocab.COMPOSE_MISSION_STATION`) that is
  NOT on the action bar: only the link opens it (`BandPanelController._on_station_link_pressed`, the
  `dispatch_verb` machinery with the host fixed in `_station_host`, cleared with the rest of the verb
  state). Built by `_fill_station_compose_sheet`: `With <host> · N tiles <bearing>` (the shipment's
  `To` row sentence and remembered-sighting hover), a `People` stepper capped at the free workers,
  `N of M free workers · fed from <band>'s food`, and one explanation line. The lag in it is
  `SourceForecast.station_news_delay_turns`, an estimate of the sim's `station_report_delay` (the sim
  walks a path by travel time; the client has no path query): from the wrapped hex distance between
  where the tie last saw the host and this band's live tile, `0` within the band's `comm_range_tiles`
  (the line then reads `Their news reaches you the same turn.`), else
  `ceil((distance - comm_range_tiles) / band_move_tiles_per_turn)`, worded `about N turns late`. It
  reads `a walk` where the band publishes no pace.
  No kit row: the server defaults it, so `format_station_expedition` sends none.
- **The order** rides its own `station_expedition_requested` signal (`BandPanelController` →
  `HudLayer` → `Main._on_hud_station_expedition`), the `send_trade_expedition_requested` precedent, and
  `Main.format_station_expedition` is its own builder: `station_expedition <f> <band> <workers>
  <host>`.
- **The Parties row** reads `Stationed with <host>` / `Going to stay with <host>` / `Coming home from
  <host>` (`HudFormat.panel_expedition_summary`, `HudExpeditionVocab.STATION_ROW_*`), marked with
  `hud/station.png` (`HudFormat.expedition_mission_mark("station")`; the `⚓` of
  `PANEL_EXPEDITION_STATION_GLYPH` is only the fallback, and `expedition_mission_glyph` does not hand
  it the scout flag). The party's strip names its `Host` and states NO `Provisions` / `Carried` row
  (`BandDetailLines._station_summary_lines`): the home band feeds it, and its `turns_of_food` of 999
  would print a runway for a larder it does not have. **The host's name goes through
  `HudBandLaborState.host_label_for_id`** — the roster's label, else the name the tie remembers, else
  `Band near (x, y)` — and that is now the label every party row uses, shipments included.

Frames: `station_peoples`, `station_parties`, `station_party_detail`, `station_sheet`,
`station_sheet_people` and `station_event_dock`, in `chapters/station.gd` (`harness-ui-preview.md`).

## The Trade tab (issue #731, merged with the Dealings tab)

The band page's fourth zone, and the ONE place trade is read: what waits on this band's answer, what
crossed its store with SOMEBODY ELSE this turn (by the link it crossed), and the history of what was
settled. **"Trade" and "Dealings" were two words for one thing**, so the Dealings tab is gone
(`BandCityPanel.ZONE_DEALINGS`, its tab, its wide-shell section and its `ZONE_KEYS` entry were deleted)
and a band declares FIVE zones: band, work, parties, trade, peoples. The Trade spec is
`docs/band_trade_tab_ux_proposal.html` (layout C; §08 is the decision list); the dealings half is
`docs/plan_early_diplomacy.md` §7. `TradeZoneController` builds it; `BandPanelController` hands it the
band, the box and the answers.

### The sections, in the page's one scroll

Each sits under a small section head (`HudWidgets.zone_head`), in this order:

1. **Waiting on an answer** (`DealingsRoster.build_section`) — the standing gift setting, then every
   TRADE dealing (offer, proposal, counter, reply), incoming first. When nothing waits the head stays
   and one quiet line says `Nothing waiting`. **Treaty proposals are not here**: they wait on the Peoples
   tab. See "Waiting on an answer".
2. **On the road** (`DealingsRoster.build_road_section`) — **only when there is one**: this band's trade
   parties that no dealing row stands for (`HudBandLaborState.band_road_parties`). One two-line row each:
   `→ Moorfolk · Heading out` (`↩ … · Coming home`; a shipment standing in a camp with no dealing behind it
   reads `Waiting on an answer`), then `Carrying 5.0 food · 2.0 hay` with `Jump to party` and `Recall`
   (`Cancel` where the sim folds it back on the spot) at the line's right end. The links are the Parties
   row's own actions, handed in by `BandPanelController._dealing_actions`.
   **A party standing in a camp on a pending dealing is shown once, by that dealing's row**
   (`party_for_dealing`: the dealing's `party_band` is the party's cohort `band_id`, so two parties camped
   on one pair each answer for their own dealing), and the row
   carries the same two links: at the right end of an outgoing row's second line, after `Take it` /
   `Reject it` on a reply. `refill_lists` rebuilds the section in place, since a frame that moves only
   the dealings moves a party between a dealing row and a road row.
3. **This turn** — the tab's original content (below): `⇄ Local exchange`, `⇄ Trade
   route`.
4. **History** (`TradeHistoryRoster.build_section`) — every record `trade_history_for_band` returns,
   newest first, no cap and no `+N more`; `No trades yet` when empty. See "The history".

**The tab has no scroll of its own**: the four
sections are blocks of the page, and two of them are unbounded lists, so a long history continues down the
page's one scroll. A frame that moves only `dealings` or `trade_history` refills the two lists in place
(`TradeZoneController.refill_lists`, reached through `refresh_dealings()`). **The badge is the old
Dealings badge rule over trade dealings**: how many wait on this band's answer (hot) and otherwise how
many it waits on, nothing at none; this turn's shipment count no longer badges the tab.

### A page of its own

Trade and Peoples are each a page of a band's list. The drawer's flat no-dock host has no pages, so it mounts
both sections after its Parties blocks (`build_flat_sections`).

### `This turn`: the FULL tier, always

`⇄ Local exchange` (one line per good that MOVED, its net summed across its own
ratings and never across goods), then `⇄ Trade route` (`▲ Imports` / `▼ Exports`, one line per
shipment, no date).

**THERE IS NO SHORT TIER.** It existed because the zone could not scroll: the full tier was built, its
combined minimum height measured against the zone's room, and a busy turn fell
to one row per arm. The page scrolls, so the measurement, the tier choice, the post-layout re-check
(`_schedule_trade_refill`, `_trade_room`, `_trade_live_room`) and `TradeZoneController.refill` were
deleted with it, along with the list popover's `local` and `route_both` kinds that only the SHORT tier's
arm rows opened.

**The tab shows only what is actually moving.** A good whose net is under
`HudTradeVocab.EVEN_FLOOR` has no row and is not counted (`TradeLedger.moving_goods`), so no good row on
the tab reads `even`. A section with nothing in it is not drawn, heading included — Local exchange with
no moving good, Trade route with no shipment, an Imports or Exports sub-head with no shipment that way.
A turn with neither (including one whose local crossings all net even) is the empty turn
(`TradeLedger.has_trade` is false): *"Nothing came in or went out this turn."* alone The camps list
scoped to a good is the roster, not the tab: it still lists every camp, the even ones included, with its
`sat even` count.

### What counts as trade

`TradeLedger.is_trade` (`HudTradeVocab.TRADE_CAUSES`): the Local arm is `LOCAL_CAUSES` — `delivered`,
plus the retired `pooled` an old save may still carry — and the Route arm is `shipment_in` /
`shipment_out` / `shipment_returned`. `party_home`, `party_provisions`, `dowry_in` and `dowry_out`
never reach the tab.

**A RETURN UNDOES ITS EXPORT** (`TradeLedger.net_shipment_crossings`, the one place it is netted). A
`shipment_returned` (wire code 7, Route/In) is a trade party's undelivered cargo folding home; it names
the destination and carries the same `party_id` as the `shipment_out` it came from. It is taken off
that party's export in the same window, good by good and rating by rating: a cancel in camp nets the
export to nothing, so the shipment has no row and counts toward neither the badge nor "N shipments"; a
partial return leaves the remainder on the export row; a return with no export in the window (it left
on an earlier turn) lists under Imports as its own row, `↩ Bitterbrook ⚑ (returned) ····· 1.5 hide`,
counted as a shipment. Frames: `trade_tab_shipment_cancelled`, `trade_tab_shipment_returned`. A shipment is the crossings one party carried in one direction (`party_id`, falling back to
the counterparty), cargo summed per good; a direction past `SHIPMENT_FOLD_TRIGGER` (4) shows the
`SHIPMENT_FOLD_KEEP` (3) largest and a `N more shipments` row.

### The list popover and the hover card

**Nothing expands in place.** A good's row and a fold row open ONE list popover — the Band tab's disclosure idiom (`DisclosureController._open_popover`): a
`PopupPanel` parented on the HUD, in `HudStyle.card_stylebox()`, so it is a window and changes no
zone's height. It carries its own `ScrollContainer`, which is a window's and not the tab's.

**It hangs from the row that opened it.** The drawn card takes the Trade page's left edge and width, its top
`POPOVER_GAP` under the row's bottom —
when the whole list fits in the room from there to the bottom of the visible screen. When it does
not, it opens on whichever side of the row has **more room** (above, for a row low on the list), capped to that room and scrolling inside itself past it. Every figure is measured off the
live rects at each placement, and placed again a frame later once the rows have laid out. A
`PopupPanel` draws its card inset from its window by the panel's shadow, so the window is grown by
those insets and every rect the controller reports (`list_rect`) is the drawn card's.

⛔ **ONE UNIT: THE MAIN WINDOW'S CANVAS.** An embedded popup's `position` / `size`, its content's
minimum sizes, `get_global_rect()` and `get_visible_rect()` are all canvas units. The placement once
took the anchor through `get_screen_transform()` and the room through the viewport's screen transform,
which differ by the stretch — the interface scale times the window's ratio to the 1920×1080 base — so
content and room were compared in two units.

**THE HEIGHT IS BUILT FROM MINIMUM SIZES ONLY**, never a laid-out size read back: the content is the
card stylebox, the head and summary, and the rows' minimum; the scroll viewport's own
`custom_minimum_size` is set to the rows' share of the placed height. That makes the popup's natural
size the placed size, so the `PopupPanel`'s wrap to its content minimum — which fires whenever a row
relabels — cannot shrink the card to its head. A read-back of the popup's and the scroll's laid-out
heights was the previous measure, and it answered from whatever layout was last on screen.

The rows sit in a right gutter one scrollbar wide, reserved whether or not the list scrolls, so the
bar never covers the value column. Every count on the tab is a `[one, many]` pair read through
`HudTradeVocab.count_text` (`1 camp moved it`, `1 rating`, `1 tile`).

**Dismissal is the popup's own**: a click away or ESC, as for the disclosure popover, which is on no
`Main.escape_claimant` entry either. A click on the map closes it by itself. The row that opened it closes it (a press on the same
frame the popup hid, for the same list, is that close); another Trade row in the zone swaps the
content and re-anchors under itself. A popover hidden this frame re-opens a frame later, because the main
window regaining focus from the click that hid it would otherwise hide the re-opened one. A snapshot
re-mounts the open list against the fresh band and re-anchors it under the rebuilt row; a band switch,
the faction page, the page leaving the screen and the panel hiding close it. **If the row it hangs from
is gone after a re-render** — its good now nets even, its direction emptied —
the list closes rather than re-anchoring elsewhere (`trade_tab_list_anchor_gone`).

The camps list: this band first, its direct links (rung as icon + word, link distance, rung facts off
the published road slice of `ladder_rungs`), then the relay camps — `via <first hop>` on the shortest chain
(BFS over every member's own `pooling_links`, the supply links' wire name, ties on the hop's link
distance then name) and the plain hex distance. Scoped to a good: each camp's net of it off its own
Local crossings (`LOCAL_CAUSES`), this band
first, movers by `|net|`, then the even ones. There is no loss row: a delivery's sent equals its
received, so the column sums to zero.

The hover card (`TradeHoverCard`) is a plain `PanelContainer` on its own layer rather
than a Godot tooltip, because a tooltip cannot be told which side to take: it sits beside the row. A
row inside the open popover takes the popover's sides instead — the popover is a window drawn over
that layer, so a card overlapping it would sit under it. Rects cross between the two windows through
screen space. A good's card lists its rating piles with their signed amounts; a
shipment's lists its cargo pile by pile.

### The faction mark

`FactionMark.make(faction, own_faction)` is the one mark every counterparty wears, ours and theirs: a
flag glyph filled with `MapView.faction_color` (static, so a surface with no map asks the map's own
question). It hovers to the faction's name and *your people* / *another people*. It is the slot a
faction's flag (#647) replaces.

### Frames

`tools/band_panel_trade_tab.gd`, run last by `band_panel_preview`, drives the Trade page: its three
sections, every list and hover card, the empty and one-armed turns, and every list again at `ui_scale` 1.35.
Every list frame asserts the popover is adjacent to its anchor row and that a list which fits its room is
drawn at full content height with nothing to scroll.
`trade_tab_camps_bone` asserts a
count of one reads singular. The merged tab's own frames are `ui_preview`'s `dealings_tab`,
`dealings_reply`, `dealings_history`, `dealings_tab_empty` and `dealings_peoples_treaty`.

## The faction page's Family limit row (issue #691)

`FactionRollup._family_limit_lines`, directly after Growth. No schema field: it is derived from the
player's own RESIDENT bands (parties excluded), `HudLineageVocab.faction_groups`.

- **Groups.** Bands are grouped by their `breeding_members` band-id set. The MAIN group is the one
  with the highest `breeding_population` (ties to the lowest band id); every other group is out of
  touch. Bands with no projected reading are not grouped.
- **Hidden entirely** when the main group's `breeding_ceiling == 0` (the latch is per faction) or it
  has no projected reading.
- **Value** `{breeding_population} / {breeding_ceiling}` of the main group, amber (value via
  `Context.family_limit_amber`, key via the caret) while its `fertility_ceiling < 1`. When bands sit in
  other groups, the key wears the page's own `_alert_mark` — the amber warn mark with count `N` =
  bands outside the main group (see `band-readouts.md` → "THE VITALS ROWS CARRY MARKS, NOT
  SENTENCES").
- **Nothing sits under the row**: the popover carries every sentence the row would repeat.
- **Popover** (`BREAKDOWN_KIND_FAMILY_LIMIT`, `register_faction`): the main group's member rows and
  other-faction rows (names by `FactionMark.faction_name`, READY blue; ` · fading` amber), then, if
  any group is out of touch, a faint `OUT OF TOUCH` label and one row per group (its band names
  joined `, ` against its own `population / ceiling` in amber), then, when the main group's ceiling
  equals `lineage_free_breeding_at`, the faint `STAY_IN_TOUCH_FORMAT` line, then the faint
  `CONTACT_NOTE`. Rows ride behind control-character sentinels (`HudLineageVocab.ROW_MARK` /
  `FAINT_MARK`) that `DetailFormat.detail_bbcode` renders through `HudLineageVocab.line_bbcode`.
- **Frames:** `family_limit_room` / `_near` / `_at` / `_lost_touch` / `_peoples` / `_lifted`.

## The split sheet's families and family-limit lines (issue #691)

`BandPanelController._split_tooltip` states the founding lines each half would hold, from the SAME
`share` as `N% of the band goes with them` (asked workers over the band's working-age):
`taken = clamp(round_half_up(lines x share), 1, lines - 1)` (`HudLineageVocab.split_taken`), a
one-line band taking 1 and keeping its 1. Both ride the `Workers` label's tooltip; the sheet draws no
rows.

- A `{taken} families` clause on the new-band line and `families {lines} -> {lines - taken}` on the
  home-band line, whenever the band publishes `founding_lines`.
- **Only while the people is under a limit** (`breeding_ceiling != 0`, projected reading, both world
  constants known): a `Family limit: {ceiling}, shared while linked - {new_limit} - home
  {home_limit} if it loses touch` line, where `new_limit = min(taken x K, free)` and
  `home_limit = min((union - taken) x K, free)` over the members' plus the other peoples' lines; a
  one-line band prices at `floor(K/2)` and `(union - 1) x K + floor(K/2)`. One `◆` warning line
  follows: home first (`breeding_population - new band people >= home_limit`), else the new band.
  Strings are in `hud_compose_vocab.gd` (`SPLIT_TIP_*`, `SPLIT_LIMIT_*`), arithmetic in
  `hud_lineage_vocab.gd`.
- **Frames:** `family_limit_split`, `family_limit_split_free`; the harness reads the `Workers` label's
  tooltip and asserts the sheet's visible labels carry none of those strings.

## Waiting on an answer, the reply and the history (issue #233, `docs/plan_early_diplomacy.md` §7)

**There is no Dealings tab** — it merged into the Trade tab (see "The Trade tab"). What it listed is
split by KIND: a trade dealing waits in the Trade tab's first section; a treaty proposal waits in a
block of the same head on the Peoples tab (below). Both are built by `DealingsRoster` from
`HudBandLaborState.dealings_for_band(<band_id>)` (sender, receiver or the party's shipper).

- **The data is held, never derived**: `HudBandLaborState` keeps `dealings`, `trade_history`, `goodwill`
  and `treaties` (`set_dealings` / `set_trade_history` / `set_goodwill` / `set_treaties`, whole-section
  replaces, cleared by `reset_diplomacy` at a world boundary). A turns-left, a kind, a leg and which
  side is shipper are the sim's; the client restates none of them.
- **A row is two lines of copy** and, where it is addressed to this band, an action strip.
  *Incoming* (the band is the receiver): `← Brackfolk · Brackwater ……… 1 turn left` (the window in
  `WARN` amber beside the number it explains: **`1` means answer this turn or silence refuses it**),
  then what it says, then `Accept · Refuse · Counter`. *Outgoing*: `→ Brackfolk · Brackwater` with what
  was sent clipped at the right end, then `Waiting for their answer · 1 turn left`, no actions.
  **Incoming sorts first, ids ascending** (the sim's ids are monotonic, so the order is a pure function
  of the rows).
- **Who** is the other people's published name (`FactionMark.faction_name`) and the other band through
  the roster's own naming rule (`HudBandLaborState.host_label_for_id`: the roster, else the name a tie
  remembers, else where it was last seen); a raw id never reaches a label.
- **What** is per account and per material with its readings, **never summed** (food and hay are two
  larders, and two piles of one material at two ratings are two goods): `12.0 food · 4.0 hide (tough:
  fair, supple: good)`. A proposal or counter is stated from the SHIPPER's point of view on the wire,
  so the row reads it from the viewing band's seat (`You send X · you get Y` when the band is the
  shipper, `They send X · they want Y from you` / `… · you send back Y` when it is the consignee). A
  treaty proposal reads its terms in words (`Road rights · Hospitality · Agreed trade: 5.0 flint for
  10.0 food`) and says an envoy brought it on its hover.
- **A GIFT** (an offer-kind dealing whose `terms` is `gift`, `DealingsRoster.is_gift`) reads `They send
  <cargo> as a gift` (`You gave <cargo>` on the band's own, waiting one) and is accepted BARE, through the
  reply's own path: no return sheet opens and `Accept` sends `answer_dealing <f> <id> accept`. Refuse is
  unchanged. An offer keeps the accept-with-return sheet.
- **An offer is accepted or refused, never countered** (it names nothing: the receiver names the return
  in its accept). A proposal, counter and treaty proposal have all three.
- **THE REPLY** (`DealingState.kind == "reply"`) is the other half of an accepted offer: when the
  receiver names a return, nothing moves — a reply goes back to the ORIGINAL sender, who takes it or
  walks home. On the wire the roles swap: `senderBand` is the band that NAMED the return and
  `receiverBand` the original sender, the one who answers; `goodsSent` is the sender's cargo and
  `goodsAsked` the named return. The row keeps `direction_of`'s rule (the receiver answers), so:
  - *incoming*: `<band> would give back <return> for your <cargo>`, the turns-left text, and exactly
    two buttons, **`Take it`** (sends `answer_dealing <f> <id> accept` with NO return list) and
    **`Reject it`** (sends `refuse`). No counter and no return sheet: `_on_dealing_accept_pressed` sends
    at once for every kind but an offer. The receipts differ (`You agreed to the trade.` / `You said no. Your
    people are bringing the goods home.`, selected by the `reply` flag `_emit_dealing_answer` stamps on the payload);
  - *outgoing* (the band that named the return): `Waiting for <band> to say yes to your
    <return>`, with its turns left on line 1, no action.
- **The tab badge** is how many TRADE items wait on this band's answer (hot) and otherwise how many it
  waits on, nothing at none (`DealingsRoster.badge`).

### The treaty proposals, on the Peoples tab

A treaty proposal is not a trade, so it waits where the treaties are shown. `ConnectionsRoster._fill_rows`
puts `DealingsRoster.build_treaty_block` FIRST in the tab's rows (and in its wide-shell section), under
the same `Waiting on an answer` head, **only when one is pending** — same rows, same Accept / Refuse /
Counter, the counter sheet unchanged. The handles ride `_peoples_diplomacy()["dealing_actions"]`. The
Peoples badge counts the proposals awaiting this band's answer (hot) in place of the tie count while
any wait, and is the tie count again otherwise (`_push_peoples_badge`); `refresh_dealings()` re-fills the
Peoples block too, since its source includes the treaty rows. An orb row for a treaty proposal brings
the Peoples tab forward (`focus_dealings`).

### The history

`TradeHistoryRoster` words `HudBandLaborState.trade_history_for_band(band_id)` — rows whose `own_band` is
the band, plus same-people rows (`other_faction` the viewer's own) whose `other_band` is the band, newest
first. **One record per people per trade, from that people's point of view**, so the row reads it from
the band's seat: line 1 `Turn 12 · Ashfell · Brackwater · Traded` (the counterparty through the
dealings rows' own `who_text_for`; the outcome word in its own ink — HEALTHY where goods moved, DANGER
for declined / refused / failed, faint for lapsed / withdrawn); line 2 `gave 5.0 food · got 2.0 hide`,
an empty side left out. **Where nothing moved** (declined, refused, expired, withdrawn, failed) it reads
what was proposed: `offered 5.0 food for 2.0 hide`, `offered 5.0 food`, or `asked for 2.0 hide`. A
same-people shipment writes ONE record (`ownBand` the sender's band), so its receiving band reads it
swapped (`view_of`): what left is what came here, and gift given reads gift received. Both lines are
single-line labels that ellipsise, with the whole of both on the hover.

### The answer sheet

A verb sheet of its own mission (`HudDealingsVocab.COMPOSE_MISSION_DEALING`), **not a band verb**, the
station sheet's shape: opened by the row's own button (`_open_dealing_sheet`), in the receiving band's own
drawer, closed with the verb. It reads the dealing LIVE by id, so a dealing answered or lapsed since the
sheet opened closes it (`refresh_dealings`).

- **Accept on an offer** opens it: `They offer …`, the SHIPMENT'S OWN cargo picker over this band's
  holdings titled `What you send back`, bounded by the waiting party's carry (`partyWorkers` times the
  cohort's `carry_per_worker`: `_send_expedition_count` is set to the dealing's party and the picker's
  cap reads it), and `The party can carry N home`. **An empty return is allowed and the button reads
  `Accept as a gift`**; with a return it reads `Accept`. Accept on a proposal, counter or treaty proposal
  and Refuse on anything send at once, with no sheet.
- **Counter on a proposal or counter** shows both legs prefilled from the dealing: the leg THIS band
  holds is the picker, the other leg is **named, not drawn** (`_mount_leg_editor`: `−` / amount / `+` /
  `✕` per good and `Add a good`, with no ceiling because the other people's holdings are theirs). `give` on
  the wire is the shipper's leg whoever speaks, so `_answering_as_shipper` decides which leg is which.
- **Counter on a treaty proposal** is one tick per proposed term (road rights, hospitality, each
  bundle), plus the **agreed-trade editor** the treaty sheet uses (`_mount_bundle_editor`) for bundles of
  its own: kept published bundles first, then the added ones, in one `answer_dealing ... counter ...`.
  An added bundle that carries nothing greys the send.

### The trade sheet's three modes, and the scout sheet's pack

- **Gift / Offer / Propose a trade** (`_build_trade_mode_row`, state `_trade_mode`, default gift). Gift
  and offer ride `send_trade_expedition` (`offer` is the last word; a gift spells nothing, so a shipment
  that never touched the toggle is byte-identical to before). **Propose is offered only where the sim
  published a standing link between this band and the picked destination** (`treaties.standing_links`,
  read through `HudBandLaborState.standing_link_between`): greyed with its reason otherwise, and dropped
  back to a gift if the published row disappears (`_settle_trade_mode`). The link is never computed here.
  Propose mode splits the sheet into `You give` (the shipment's own picker) and `You ask for` (the leg
  editor) and sends `propose_trade`. The send is greyed until the ask names something; the give side may
  be empty (a request), and goods for nothing are Gift's.
- **The scout sheet** gains an optional pack (the shipment's own picker, `Pack for strangers`) and the
  strangers order Keep / Give / Offer (`_build_strangers_row`, default keep). Give and offer with an empty
  pack are refused on the sheet with their reason. `TargetingController.send_expedition_to` carries both on
  the payload; `Main.format_send_expedition` spells `strangers <order>` (keep is unspelled) and `pack`
  last.
- **One manifest builder spells every goods list**: `Main.cargo_manifest(rows)` answers `{tail, note}` and
  is shared by `send_trade_expedition`, the scout's pack, an offer's return and both legs of a counter or
  proposal, so one flooring rule (`cargo_wire_amount`) covers them all.

### The commands

One signal for the diplomacy verbs: `BandPanelController.diplomacy_command_requested` → `HudLayer`
→ `Main._on_hud_diplomacy_command` → `Main.format_diplomacy_command`, dispatching on
`payload["command"]` (`answer_dealing`, `propose_trade`, `set_accept_own_gifts`, `propose_treaty`,
`send_envoy`, `end_treaty`, `set_hospitality` toward one people). No optimistic write: the item leaves the
next `dealings` section. `command_guard` drives every one of them through the real parser
(`harness-band-panel.md`).

### The gift setting (the top of the Waiting section)

`Accept gifts from our own people`, a checkbox off `faction_policies[].accept_own_gifts` (default on) as the
**first row under the `Waiting on an answer` head** (`DealingsRoster._build_gift_row`, emitting through
`BandPanelController._emit_accept_own_gifts`). It is a setting of the whole people; its hover says
only what turning it on does, and it lives on the page it governs, which the list and the no-dock drawer both
have.
The state is the snapshot's on every render; `update_faction_policies` re-fills the tab in place so a
refused command puts the box back. The row is absent until a policy row has been published (never a
guessed default).

### The Trade tab's two new causes

`TransferCause::ExchangeOut` / `ExchangeIn` (wire 9 / 10) are on the Route arm, so `HudTradeVocab` names
them (`CAUSE_EXCHANGE_OUT` / `_IN`) and adds both to `TRADE_CAUSES` and `SHIPMENT_CAUSES`: the Food
popover accounts for the WHOLE Route arm, and a cause left out would stop its ledger closing and drop a
return that really crossed. `TradeLedger` keeps an exchange's half as its own group (it nets against
nothing: the return is a different good going the other way, not an undo) and stamps its cause, and a
Trade tab row wears a faint `(traded away)` / `(traded for)` from `HudTradeVocab.CAUSE_LABELS`.

## The Peoples tab's diplomacy block, the treaty sheet and the hospitality toggle (C2, issue #233)

**Goodwill, treaties and hospitality ride the Peoples tab** (`ConnectionsRoster` hosts `PeoplesDiplomacy`'s
block ABOVE the ties list, in the same scroll: it is bounded by the number of peoples, so it needs no tab of
its own, and the ties list under its `Bands we know` label stays the unbounded one).

**A people's word (#1062) is a third line of the block**, between the regard line and the treaty line:
`Their word: trusted` and `Our word: doubted` as two half-width columns, in the treaty line's small font, clipped. Direction
is the trap: the `own` goodwill row's `word_total` is THEIR word to us, the `known` row's is OUR word to them.
The words are cut from the published `word_doubted_below` / `word_trusted_above`; a missing row or cut gives no
cell and no cells no line. The word reasons are small, so `reason_lines`'s sibling `word_reason_lines` carries
its own epsilon (0.005) and a two-decimal format.

- **Who is listed** is `HudBandLaborState.known_peoples`: every faction named by a goodwill row (either
  direction), a treaty, a standing link or a dealing, plus the policy's hospitality overrides and the foreign
  bands in sight; ascending by faction id. A people the wire never mentioned is not a row.
- **Line 1** is the people's published name then `They: friendly · We: wary`: what THEY think of us (the
  last report) and what WE think of them (live). Each is a word cut from the PUBLISHED cuts
  (`goodwill.cuts`: below `wary_below` wary, above `friendly_above` friendly), so the client restates no
  threshold. **A people with no row has no word, never a default neutral.** Wary is amber beside the
  sentence it explains. The hover gives the sentence (theirs names the turn it was heard: `They felt
  friendly toward us on turn N.`) and the non-zero
  components in words, signed, strongest first (`+0.8 gifts`, `-0.4 a broken treaty`, `+0.2 a road
  between us`); numbers never stand on the row.
- **Line 2** is the two words (above); a people with no published word has no such line.
- **Line 3** is the treaty in force in words (`Road rights · Hospitality · Agreed trade: 2.0 flint for
  5.0 food`) with `In force since turn N` on its hover, or `No treaty`. Then the strip.
- **The strip**: `Propose a treaty` · `End treaty` (only where a treaty stands; it confirms, and the prompt
  says they will like you less and trust your word much less) · the hospitality toggle (`Welcome` / `Turned away`).
  **The hospitality state is the sim's, never guessed**: a hospitality term of a treaty in force wins,
  else the people's override row, else the general `hospitality` (`PeoplesDiplomacy.hospitality_state`;
  the hover says which of the three is speaking). **Turning away a people whose treaty holds
  hospitality ends that treaty**, so it confirms with the same warning (`Turning %s away ends
  your treaty.…`, button `Turn them away`); every other flip fires on the press. Sent
  `set_hospitality <f> open|closed <other>`.
- **The treaty sheet** (`HudDealingsVocab.COMPOSE_MISSION_TREATY`, not a band verb, the answer
  sheet's shape) opens in the drawer of the band whose Peoples tab it was pressed from: tick road rights /
  hospitality, add **agreed-trade bundles** (`_mount_bundle_editor`: what a shipment carries, what the
  receiver pays back, both named and neither drawn, since a treaty binds both peoples and moves no goods
  until a shipment is made), then send it. Who sends, where it goes and how many walk are never asked (see `warn-off.md`): the send is
`Propose treaty` by road and by envoy alike, an envoy being a party of one, and its hover says who goes. **A bundle must carry something** (the sim
  refuses an empty carried-side, which any cargo would cover); one that does not greys the send with the
  reason in amber beside it. **Over the road** (`propose_treaty <f> <band> <dest_band> ...`) when a
  published standing link joins this band to a band of theirs (`treaties.standing_links`, never computed
  here); otherwise **by an envoy** (`send_envoy <f> <band> 1 <dest_band>
  ...`): the destination the known band of theirs nearest the sender, drawn from the bands of theirs the
  client can name (`known_bands_of_people`: foreign bands in sight, standing-link ends, dealing parties,
  then the bands a LIVE tie remembers, filed under their people by the tie's `subject_faction` -- clock 1,
  0 is a real people; a parked tie is refused by the sim and left out; a people met only through such a
  tie is a Peoples row via `remembered_factions`), greyed with its reason where none is known. The sending band is `_sender_for_people`'s answer when the sheet
  opens on a tribe's page, else the band whose page the sheet was opened from.
- **An envoy's row** in the Parties zone is `Brackwater · Road rights · Hospitality` (its destination and
  the terms it carries, from the cohort's `envoy_terms`), one line clipped by the row, with the whole
  proposal on its hover, under the `✉` mark (mission `envoy`: no bundled art, the glyph branch).

## A city's page and a ward's header (#865)

The panel's subject can be a city: `BandPanelController._city_page_id` is the tribe page's twin (`render_city`, the
`TribePage` in city mode, `CITY_ZONE_LAYOUT` naming the first tab `City`, then `Work` and `Military`). A ward's own panel titles itself
`<name> ward` (`TribeRoster.band_label` in `render_band`'s `set_header`), its breadcrumb reads `‹ Reedwater › Greyfen
ward` and returns to the city page, and the leader block words the head by `HudFormat.band_leader_phrase`
(`Alderman` / `Ward council`, the seat's `Mayor` / `City assembly`). A band with a join clock states
`Can join <city> — joins in N turns unless it moves` in the tribe block of its Band page. The rationale and the wire
are in `tribe-panel.md` -> "A city on screen".

## The Stores page

| Script | Role |
|---|---|
| `ui/hud/hud_stores_vocab.gd` · `StoreRowView.gd` · `BandStoresView.gd` | The STORES zone (`ZONE_STORES`, the band's `Stores` page, its short count on the page name's hover). `HudStoresVocab` = wire keys, words, sizes and readers over `store_rows`; `StoreRowView` = one custom-drawn 30px row (the good's art, name, stock fill, goal line, hands tick, `have / goal` with a trend arrow, moved chip, status); a leader band's row has a draggable goal handle (arrows, Shift x5) sending `band_goal` on release; `BandStoresView.build_zone` composes head + groups (SHORT first). A row with `making` units (a neighbour's bench making them, `maker_band`) reads `short 3 · 2 being made` where the status cell holds it, else `2 being made` in the moved slot (widened to fit) when the bare status still fits, else on the tooltip alone (`Ashfell is making 2 for this band.`, maker named by `HudFormat.band_name_for_id` via the `band_name` callback); `committed` adds `N more needed to finish what is lined up.` to the tooltip. **QUEUED MOVES** (#1079): a row carries the viewer's own `coming` / `leaving`. A fully covered short row leaves the SHORT group, reads `1 coming` as its status in the healthy ink and draws a faint bar (`HudStoresVocab.is_covered`); a partly covered one stays short with `short 2` as its status; a good the band neither holds nor wants but which is coming arrives as a row of only `good`, `group`, `runout` -1 and `coming` (status 0) and draws as a normal `3 coming` row (`is_drawn` counts `coming` / `leaving`). `HudStoresVocab.queued_text` fills the moved slot with `1 coming` (healthy) on a receiver that is still short or otherwise not covered, or `1 leaving` (dim) on a giver; it outranks last turn's `+1` chip and the making count for that slot, both of which stay on the tooltip with a `... arrives / goes when the turn ends.` sentence, and the slot widens to fit so it reads at every dock width. The summary, the group count, the tab badge and the head ink all read `still_short`, so a covered row is never drawn in an alarm colour; `give_at`, `free_stock` and the Supply sheet's caps, spare and need figures net `leaving` / `coming` in `HudStoresVocab` / `SupplyPlan`, so a reopened sheet does not offer the same goods again. Harness: `ui_preview/chapters/logistics.gd` (`_queued_cases`: `stores_queued_receiver_*` in `logistics.gd`'s cases, `stores_queued_giver_*`, `supply_orb_queued`, `supply_sheet_reopened`), `logistics_make_for.gd`. |

### The Stores row, as drawn (#1079)

- The wire's name for the larder is `provisions` (group `food`); the client says "food" everywhere the
  player reads (`HudStoresVocab.good_label`), and the verbs send `provisions` unchanged.
  `GOOD_FOOD` is that wire name, so `is_turns_good`, the orb's "goes hungry next turn" and the moved
  chip all match the rows. Preview fixtures use the wire's name, never the player's.
- There is no legend and no forecast mark. A head holds STORES, the summary and, on a chiefless band
  with something to spare, `Send…`, all on one line. The summary leaves out a part that is zero
  (`2 short · 6 below goal · 9 kept up`); `all 17 kept up` only when nothing is short, below goal
  or filling. Below goal counts drawn rows only and never a covered row. A **filling** row
  (`HudStoresVocab.is_filling`: status below goal, not covered, `trend > 0`) is neither below goal
  nor kept up: it reads `filling` in `INK_DIM`, the summary leaves it out, and when only filling rows
  remain the summary says `N filling`.
- **`helps growth` (status 7, `STATUS_HELPS_GROWTH`)** is fodder only a tamed, unpenned herd wants: quiet ink, in its
  own group, left out of the badge, the head's counts (`BandStoresView` passes `drawn - helps_growth_count`) and the orb;
  the tooltip adds the `use` a turn rounded up. A press goes where a kept-up row's does.
- **Nothing left reads `out`, a turn count reads `1 turn`.** `HudStoresVocab.is_out` (stock under 1, or a runout
  rounding to 0, on food and fodder) gives `is out of fodder` on the orb, `Coppermere · out of food` on an ask,
  `none left` on the sheet head and a row tooltip; `turns_phrase` makes every `runs out in N` / `lasts N` say `1 turn`.
- **An ordered shortage says so.** `HudStoresVocab.with_orders` stamps each row (`ordered`, `ordered_wait`,
  `order_blocked`) from `HudCraftingVocab.bench_owed`, the one reading of the band's own bench that the
  orb shares. A short or below-goal row with units on order reads `short 5 · 3 ordered` through
  `status_with_making`, the figure being `short_before_bench` less `coming` (`shown_short`, the tooltip
  too), since the wire's `short` already nets what the bench finishes; a neighbour's `being made` wins the column and the tooltip carries both
  (`2 ordered at the bench · waiting: <the order's neutral reason>`). The badge and summary counts are
  unchanged. It applies to chief and chiefless bands alike (a chief's own row says `coming` only when
  moves cover it, so nothing clashes).
- **A press on a row goes where `SupplyController.row_outcome` says**, first match: short ->
  Supply sheet (whether or not anyone can give); below goal (not filling) and the chief holds an
  order for the good -> that order's job (`BandOrdersController.open_sheet`; the larder's order
  kind is `food`, `HudStoresVocab.order_kind_of_good`; a released order still opens); below goal
  and a kit the band can make -> the Production overlay (`craft_requested`); a band in reach can
  give (`SupplyPlan.has_giver`) -> Supply sheet; else nothing. The panel's `leads` callback tells
  `StoreRowView` which: a row that leads nowhere draws no `›` (the column keeps its width), takes
  the arrow cursor and ignores click and Enter; the goal handle, keys and tooltip are unchanged.
  The order opens as a job in the bottom panel, whose Hands column wears the order's state line
  (`JobModelKind.state`: `HudOrdersVocab.state_of` judged against the Stores goal, its `tip` on
  hover), so the click names what holds the order up (`Falling — 12 hands short of keeping up`).
  A released order has no line.
- **A dim button on the Supply sheet has its one reason beside it** (`Nobody has <good> to spare`, `Nothing
  picked yet`). The sheet says `wards` where every other camp is a ward.
- **The Supply sheet on a good that is not short** (reached through the last rule): the opened
  good stays picked in supply mode while other goods are short, and is listed after the short ones
  reading `below goal` / `filling`. `HudStoresVocab.wanted_of` is the one "how much" (still short;
  else `ceil(goal - stock) - coming`, floored at 0) for the head (`%s is %d %s below its goal`), the
  planned bar, `SupplyPlan.fill_supply` and `is_covered`. At or above goal the head is the plain
  `is not short of` line in `INK`. `Fill <good>` greyed with nothing wanted says `%s needs no %s.`;
  `Fill every need` plans the short goods only (`SupplyPlan.left_goods`; the left list is
  `listed_goods`). Send mode is unchanged.
- A small triangle after the figure points up or down when the forecast stands `TREND_MIN_UNITS`
  off the stock. A leader band's kit row reads `have / goal` like every leader row; a chiefless
  band has no goals and its kit rows read `have / hands` (`hands` is the units its workers need).
- Hover is by position (`_get_tooltip`): the goal handle says its goal in the row's words, a kit
  row's hands tick says what the workers need, the rest of the bar the row's sentence. Both marks
  answer `MARK_HIT_SLOP` either side. The cursor follows the pointer (`get_cursor_shape` is not
  overridable from script).
- Every column is one width for the whole tab, measured once over all drawn rows
  (`StoreRowView.measure`) and handed to each row: the name (the widest title, held between
  `NAME_WIDTH_MIN` and `NAME_WIDTH_MAX`, which fits every item and material name in the config), the
  figure with its arrow, the moved slot (the widest chip or queued word, and zero, its gap with it,
  when no row shows one) and the status (the widest, as it would read joined with what is being
  made). The bar is what the columns leave of the row width, between `BAR_MIN_WIDTH` and
  `BAR_WIDTH`, so every row has the same bar x and width and two bars compare. Where room runs out
  the bar gives; the name, figures and status never do. While a handle is held nothing moves: the
  `keep ...` words start at the status column, else the moved column's left edge, else flush to the
  row's right edge (the `›` is not drawn then), and are never cut.
- A good's mark is `ProductionWidgets.icon_for`, the one good-id lookup shared with the bench:
  `provisions` is the HUD food mark, `fodder` the crop-role art, items and materials `hud/<id>`,
  plant goods their `FloraSprites` art. A good with none draws a faint dot.

The Peoples row's name line ends with two `RegardFace`s, theirs then ours, in every mode; they replace the
old goodwill and word cells. What they draw and say is in `warn-off.md` "Asks and answers".

## Goods left in the open, and the storehouse (#1077, piece 1)

What the player reads. Piece 2 (fetching from a store, the tribe store sheet) is the section below.

- **The Stores tab splits a good into what is under a roof and what is in the open.** A material or kit row
  with `open > 0` draws its stock bar in two tones: the part under a roof in `INK_DIM`, the open part (the
  last `open` units of the stock) in `HudStoresVocab.open_tone()`, the warning amber at `OPEN_TONE_STRENGTH` over
  the bar's ground, so a full roster before Storage is learned is not bright amber. The safe part is `INK_DIM`
  even where the short colour would otherwise fill the bar, or the open tone would be hidden. The hover over the bar is
  `HudStoresVocab.split_tip` (`4 in the storehouse · 6 in the open, wearing out`, the zero half dropped).
  Food never splits (`has_open` is false for the food group).
- **A row's right-hand cells are a number then an icon, never words** (`HudStoresVocab.row_cells`, the one reading
  that measure, draw, hover and the harness all use; `StoreRowView.cells()` / `cell_rects()`): `{slot, text, icon, ink,
  tip}`, slot `near` / `moved` / `status`. `in_stores > 0` is `+10` and the storehouse mark (`near`); spare and unused are
  the count and `symbols/give`; below goal is the amber flag alone and filling the dim flag; kept up is the dim check;
  short is the count and `symbols/warn` in the status ink, hungry the count and `hud/starving`; lasts is the turns and the
  hourglass (`⧗`, drawn by the bundled Noto Sans Math face); helps growth is `hud/follow`; coming / leaving is `+N` / `−N`
  and `hud/march`; being made and ordered are `+N` and `symbols/craft`, a second pair beside the status; last turn's chip
  is `+N` and the dim march mark with the band's name on its hover. An `icon` key is `hud:<mark>` (coloured, untinted),
  `symbol:<key>` (white art, tinted with the ink) or `glyph:<char>` (`StoreCellIcons`). Each cell's hover is its own
  sentence with the number in it and the row's hover covers the rest. `status_text` and friends stay the WORDS for the
  hovers and the Supply sheet; `keep 15 turns · 75 food` while a handle is held stays words. The columns are measured
  from the cells, so the bar takes the room up to `BAR_WIDTH`.
- **The trend arrow is coloured** (`HudStoresVocab.trend_color`, read by `StoreRowView._draw_trend` and the harness): up `HEALTHY`;
  down `DANGER` when the stock as printed is at or below the row's mark (`trend_mark`: its goal, or a kit's hands), grey while above
  it; on a row with no mark, down is `DANGER` only for short, hungry or `lasts N turns`. Its hover (`trend_tip`) is by position, like
  the cells: `Rising`, `Falling`, `Falling, but still above its goal`.
- **The heads wear icons** (`HudWidgets.zone_head(..., title_icon, readout_control)`): STORES the storehouse mark, FOOD
  AND FODDER `hud/food`, MATERIALS `hud/timber`, KIT `hud/equipment`, SHORT `symbols/warn` in the group's ink. The STORES
  summary is pairs (`HudStoresVocab.summary_cells`): short, below goal (amber flag), kept up (dim check), or a dim
  flag for filling; all kept up is the one check.
- **The rain cloud is a cell on the row of each good wearing out** (`SLOT_WEARING`, the first column after the figures, before
  `near`; `HudStoresVocab.is_wearing`: weather took some this turn AND some of the stock lies in the open, never food). It reads
  the whole units in the open and `symbols/rain` in the bar's open colour (`open_tone()`), hover `12 in the open, wearing
  out`. `StoreRowView.COL_WEARING` is `0` wide when no row has one. Where the fullest row no longer fits, the bar gives up the
  width, down to `BAR_MIN_WIDTH`. There is no head line of words above the goods. `is_wearing` is the one predicate the cloud and
  `wearing_goods` (the band's wearing rows) both read.
- **`Build` sits in the STORES head** between the summary and `Send...` (`BandStoresView._build_button`, storehouse mark and word,
  meta `WEARING_BUILD_META`; its hover opens `Build a storehouse`). It is
  offered when something is wearing out, the `goods_stores` `storage_saves` row is published, its lesson is known and no build is
  declared (`HudStoresVocab.offers_storehouse`). The sim sends that row only while the band has no storehouse of
  its own on its tile, and sends `tile_kept: true` on it always (it means the rung is a tile improvement, not
  that one stands), so `tile_kept` is never read for this offer. It arms
  `TargetingController.begin_verb_pick` with mission `storehouse`; the click opens the store's job for the
  `goods_stores` branch after `HudTileVocab.site_refusal`. The target dictionary carries the tile's own info
  under `PICK_TILE_INFO_KEY`.
- **Transfer lines.** `SupplyController.moved_this_turn` also reads causes 13 and 14 (into a store, from a
  store): `Put in a storehouse` / `From a storehouse`, named by `BandPanelController._store_kind_at` from the
  `tile_improvements` row at the crossing's `store_x`/`store_y`, else `store`. Into-store lowers the good's
  net, from-store raises it.
- **A goods store on the work list and its job.** A goods store reads `62 / 200 stored` (weight, not food); one with
  `turns_until_lost >= 0` reads `Falls in, 14 turns left` in `WARN` instead (`HudWorkVocab.falls_in_text`).
  The job lists the goods, most held first.
  `store_out_of_reach` now says other bands in reach may use the store and that it falls in if nobody keeps
  it.
- **The tile card** shows any store of the viewer's own people: `Owner` (band, tribe name or `Nobody's`),
  `Holds`, the room used, `Open to any of your bands in reach` (`Open to the tribe's bands in reach` for a
  tribe's store) and `⚠ Falls in, N turns left`. A store with goods that nobody keeps always carries the
  countdown, and then the list's row reads `Falls in, N turns left` too; `out of reach` stays on a store that is
  still kept.
  The wire publishes contents, owner and the fall-in clock only for the viewer's own people (capacity
  alone is fog-based), so `SubjectDrawerController._own_store_at` treats a store as ours only when one of
  those is present; another people's store stays as it was.
- **The long-move banner** (`TargetingController.move_hover_parts`) has up to two parts: `Goes into stores:
  40 food, 6 gear` and `Left behind: 120 food, 3 gear`, each only when non-empty; the second is `WARN`.
  The wire carries totals only (`long_move_stores_*`, `long_move_leaves_*`), so the words are `gear` and
  `materials`, not named goods.
- **Words.** `weather` as a flow source reads `Left in the open` (`hud_production_vocab.gd`). The storage
  spoilage card stays about food: `best_save_row` skips goods rows, and the goods row's `goods_saved` says what
  a storehouse would stop wearing out (`HudStorageVocab.goods_saves_text`). The storehouse mark is
  `HudSprites` `storehouse` and the `goods_stores:storehouse` entry of `HudTileVocab.RUNG_MARKS`.

## Fetching from a store and the tribe store sheet (#1077, piece 2)

- **Stores are givers on the Supply sheet.** `SupplyPlan.store_entries` lists the band's `open_stores`
  (`[{x, y, branch}]`, nearest first, exactly what `supply_move ... store` accepts) ahead of the neighbour
  bands, each named `Storage pit · 3 hexes` / `Storehouse · 2 hexes`. A store's contents are not on
  `open_stores`; they come from the tile improvement row (`stored_goods`, `stored_food`, `store_goals`,
  `has_owner_tribe`) through `SupplyController.set_store_reader` (`Hud._open_store_info`).
- **A store focus lists everything the store holds** (whole units, most held first), a good the band has never
  held included. `SupplyPlan.with_store_rows` gives such a good an empty reading (`HudStoresVocab.empty_row`: stock 0,
  not short, no goal; group food for the larder and fodder, material for a catalogue material, else kit), and
  `SupplySheet._subject()` returns that augmented band while the sheet has a store focus, so `unit_weight`, the head
  and the stepper caps read it like any row. `Fetch` shows whenever an open store holds one whole unit of anything.
  With the picked good not wanted (nothing short, not below goal) the head reads `The storehouse holds 8 spears`, the
  left figure is the store's held count (head `THE STORE HOLDS`), the planned bar fills toward what the store holds,
  the neighbours are not listed, `Fill every need` is absent when nothing on the list is short, and the picked good's
  fill button reads `Take all` (`SupplyPlan.take_all`: all the store holds that the pack has room for). A short good
  keeps the neighbours and both fill buttons.
- **The receiver carries the fetch.** The most a stepper takes is the least of what the store holds, what
  `fetch_room` carries at the good's weight, and whole units. `fetch_room` is a carry weight, so the pack room
  is shared across every store and good in the sheet (`SupplyPlan.room_left`, `unit_weight`). When the limit
  binds the row reads `Your band can carry N more this turn`, and `Your band is carrying all it can this turn`
  at zero. Fill every need takes stores first, nearest first,
  then neighbours (the sim's order). A band with no neighbour in reach but an open store still opens the sheet.
- **Good weights.** Food 1, fodder `carry_fodder_weight`, a material its catalogue `carry_weight`
  (`MaterialCarry.weight_of`), a kit the world `item_carry_weight` (`MaterialCarry.item_weight`, set from
  `StartingLoadoutController.set_campaign_loadout`).
- **Command.** `supply_move <f> store <x> <y> <branch> <to_band> <good> <amount>`; the receiver is the band
  that carries it. The good for food is `provisions`; the player reads `Food`. The sim's refusals return through
  the existing supply text path. `Main.format_supply_command` owns both new lines.
- **Tile card.** A store that stands or is being built is ONE line keyed by its own name, `Storehouse: 50 / 200 ›` (`40%` while it
  is built; the worker mark kept, the falling-in `⚠` kept; `JobReadsTile.store_card_row`, which `tile_branch_models`
  folds into the row's key and value), on one line at the card's normal width up to `400 / 400 ⚠`. With no store the row stays under
  the branch's name (`Goods stores: No store`). Pressing it opens the store's job. The owner, what it holds, who may use it, `Fetch` and the goals are on the job, not the card
  (`SubjectDrawerController._append_tile_branch_rows` writes the `›` from `JobReadsTile.has_store_page`). Another
  people's store keeps its published line and is not read as standing (`HudStorageVocab.page_kind`: a store branch with no capacity and
  nothing queued is `PAGE_NONE`).
- **The store's job** holds everything else about a store and the first build on a bare hex:
  `land-panel.md` → "A store's job".
- **Gaps on the wire.** A tribe proposal's text carries no goods reason, so only its label (`Storehouse · <tribe>`) and mark are client-owned.
