class_name BandPanelController
extends RefCounted

## The BAND/CITY PANEL (HUD decomposition Phase 2d, docs/plan_hud_decomposition.md): the dockable
## command center's whole render path. It owns the panel HANDLE, the three zone builders
## (`band` / `work` / `parties`) and everything under them, the panel's cycler + snapshot refresh, and
## the map-focus routing the panel's own rows use. `HudLayer` keeps the drawer dispatch that calls IN
## here (`_render_occupant_drawer`), the legacy flat `%AllocationPanel` host (`_build_allocation_panel`,
## which now just stacks this controller's three public zone builders), and the targeting machinery.
##
## Built on the LegendController / FactionReadouts / TurnOrbController / SelectionCardController /
## DrawerComposeController idiom: `HudLayer` holds one as `_bandpanel`, hands it the shared `RefCounted`
## state models BY REFERENCE (the SAME `HudBandLaborState` / `ComposeState` instances), keeps thin
## delegators for the three methods reached BY NAME (`set_band_city_panel` / `cycle_panel_band` /
## `focus_panel_band` — `Main._wire_band_city_panel` probes all three with `has_method`, and a failed
## probe fails SILENTLY), and RELAYS this controller's own five signals onto the `HudLayer` signals
## `Main` connects to. The controller never emits a `HudLayer` signal directly.
##
## THE PANEL HANDLE IS PRIVATE. Two non-moving `HudLayer` readers only ever asked "is a panel
## injected?" (`_refresh_disclosure_hosts` and `_render_occupant_drawer`, which forks the band detail
## into the dock when one is), so they ask `has_panel()` instead of holding the node.
##
## THE BOUNDARY BACK TO `HudLayer` IS TWO CALLABLES, each retained there for a reason the
## "an injection you still have to hold is relocated, not eliminated" test settles:
##   • `_emit_assign_labor` — owns the `assign_labor_requested` emit, the optimistic pending write and
##     `_after_pending_change()`. So `assign_labor` stays INDIRECT here, while the three commands with
##     no other emitter (`cancel_order` / `send_denial_raid` / `recall_expedition`) are signals.
##   • `_herd_label_for_id` — the herd vocabulary, also read by the targeting banner + command feed.
## The band verbs' map picks and the quarry eligibility rule are a typed `TargetingController`
## collaborator, never Callables into HudLayer.
##
## Everything else arrives as a collaborator: the two state models, the selection card (roster lookup +
## pinning, for the map-focus routing, and the one selection read the vitals rows need —
## `selected_terrain_label`), the disclosure cluster (`wire_label` for the vitals row), the BAND
## DETAIL-LINE producers (`BandDetailLines`, a typed ref — the three `*_fn` Callables it replaced,
## `_unit_summary_lines` / `_expedition_summary_lines` / `_expedition_row_tooltip`, are gone with their
## adapters; the tooltip is a static `DetailFormat` call now), and a HOST node — a `RefCounted` cannot
## `add_child`, and `_confirm_destructive` parents a `ConfirmationDialog` exactly as
## `TurnOrbController` parents its fork panel.
##
## The word tables, formats and thresholds live in the topic vocab modules (`HudConst` / the matching
## `Hud*Vocab`) and the shared `DetailFormat` layer, read as `Module.X` — so a phrase is still typed in
## exactly one place.

## The keyboard arbiter's EXACT-MATCH helpers, reached the way `MapView` and `MenuShell` reach them:
## it carries no `class_name` on purpose (`ClientBuild` / `ServerPortsFile` / `TextEntryFocus`
## pattern), so a caller `preload`s it as a collaborator rather than leaning on the global class
## cache. The one thing this controller asks it is `is_escape_key`, for the cargo field's revert.
const KeyboardArbiter := preload("res://src/scripts/KeyboardArbiter.gd")

# --- The controller's OWN signals (HudLayer connects + relays each; see the class header) ---
# Standing work was cleared for a whole scope — relayed to HudLayer.cancel_order_requested.
signal cancel_order_requested(band: Dictionary, scope: String)
# The band's KEEPING-POOL split was picked (`docs/plan_standing_upkeep.md` §2.5) — relayed to
# HudLayer.upkeep_mode_requested. Its own signal for `cancel_order_requested`'s reason: this
# controller is its only emitter. It is deliberately NOT routed through `_emit_assign_labor`, which
# staffs a role; this states a policy and carries no worker count at all.
signal upkeep_mode_requested(payload: Dictionary)
# A tribe member's scout stepper was pressed (#862): the range is the TRIBE's, so this states it for
# every member band - relayed to HudLayer.tribe_scout_requested and spelled by `Main.format_tribe_scout`
# as `tribe_scout <faction> <band> <range>`. `{ faction, band_id, range }`. NOT `assign_labor`, which
# the sim refuses a tribe member's range change on.
signal tribe_scout_requested(payload: Dictionary)
# A tribe-addressed command from the tribe's page (`tribe_work ... stop`, `tribe_levy`), relayed to
# HudLayer.tribe_command_requested and spelled by `Main.format_tribe_command`. `{action, faction, band_id, ...}`.
signal tribe_command_requested(payload: Dictionary)
# The faction page's HOSPITALITY toggle was pressed (issue #512) — relayed to
# HudLayer.hospitality_requested and formatted by `Main.format_hospitality`. `{ faction, open }`.
# `FactionRollup` is static and declares no signal, so the toggle reaches this through the Callable
# `render_faction` threads in, and this controller is the signal's only emitter.
signal hospitality_requested(payload: Dictionary)
# The tribe page's guard line was pressed: open the order of battle. Relayed to HudLayer's order-of-battle controller.
## The tribe page's guard link: the unit the order of battle opens on.
signal order_of_battle_requested(unit_id: int)
## A fight's link was pressed (the Militia card's loss line): open that battle's panel. `HudLayer` relays it to `BattleController.reopen`.
signal battle_requested(battle_id: int)
# The militia card's count stepper (`{ faction, band_id, militia }`, spelled by `Main.format_warrior_settings`) and its
# war party form (`{ verb: war_party, faction, band_id, warriors, target_band, food? }`, spelled by
# `Main.format_unit_order`): both relayed by HudLayer.
signal militia_requested(payload: Dictionary)
signal war_party_requested(payload: Dictionary)
# A DIPLOMACY verb (early diplomacy, issue #233): answering a dealing, proposing a trade over a standing
# link, the faction page's gift toggle -- relayed to HudLayer.diplomacy_command_requested and spelled by
# `Main.format_diplomacy_command`. `payload["command"]` names the verb. Its own signal for
# `hospitality_requested`'s reason: this controller is its only emitter, and the three verbs share no
# payload key with any labor verb.
signal diplomacy_command_requested(payload: Dictionary)
# The warn-off work panel's form (this controller built as the panel's form host, `become_warn_form_host`): its draft changed
# and it must be drawn again, or it was sent and the draft is cleared.
signal warn_form_changed
## The Peoples row or the waiting line asked for the "Shared sites" screen: the people, and a place `{}` or the dealing's.
signal warn_places_requested(people: int, source: Dictionary)
signal warn_form_sent
# A declared build was STOPPED — the work row's in-flight chip, relayed to HudLayer.unqueue_requested and formatted by `Main.format_unqueue`.
# `{ faction, x, y, herd_id, material, road }` — the site halves `Main.site_address` spells, so a
# working or a road is never withdrawn as the bare tile (which names the patch on that hex).
signal unqueue_requested(payload: Dictionary)

# A Work-tab row was clicked: open that source's compose sheet (issue #877). `Hud` relays it to the
# compose controller, which resolves the selected source and opens the right sheet.
signal source_sheet_requested(kind: String, x: int, y: int, herd_id: String, material: String)

# Another ring was declared around a pen (`docs/plan_standing_upkeep.md` §4.9 item 12c) — relayed to
# HudLayer.extend_pen_requested and formatted by `Main.format_extend_pen`, both unchanged.
#
# **THE COMMAND DID NOT MOVE; ITS ENTRY POINT DID.** It was emitted by `DrawerComposeController` from
# an `Extend pen` button on the tile card — the one build declared from somewhere other than the work
# tab — and it is emitted from the work row's standing-rung mark now.
#
# `{ faction, x, y }`, the pen's ANCHOR tile, which is the herd's own.
signal extend_pen_requested(payload: Dictionary)
# A worked row was given the player's own RANK (`docs/plan_standing_upkeep.md` §4.9 item 9b) — the
# inspector strip's `Priority` picker, relayed to HudLayer.work_priority_requested and formatted by
# `Main.format_work_priority`.
#
# **ITS OWN SIGNAL BECAUSE ITS OWN COMMAND AND ITS OWN SUBJECT.** `assign_labor` states a crew and a
# floor; this states neither, and re-routing it through `_emit_work_assign` would restate a worker
# count the player did not touch. `{ faction, band_id, x, y, herd_id, level }` — a BAND and a SOURCE,
# because the ordering it feeds is a band's own (the shedding walk partitions that band's rows, the
# pen-feed split serves that band's stores).
#
# It carries no `pending_entity`: the mark is captured LIVE off the allocation, so it arrives on this
# command's own recapture and there is no optimistic copy to roll back (§4.9 item 9a's rule).
signal work_priority_requested(payload: Dictionary)
## A staffed row was STOPPED (#871) - the inspector's `Unassign`. Relayed to HudLayer.stop_labor_requested
## and formatted by `Main.format_stop_labor`; payload `{ faction, band_id, x, y, herd_id, material,
## branch, roadwork }`. No optimistic copy: the next snapshot carries the row's absence.
signal stop_labor_requested(payload: Dictionary)
# A build was DECLARED from a work row's `⌃` (`docs/plan_standing_upkeep.md` §4.7a ①) — relayed to
# HudLayer.improvement_requested and formatted by `Main.format_improvement`, which is unchanged.
#
# **THE COMMAND HALF OF THE PAYLOAD IS `DrawerComposeController`'s WAS, KEY FOR KEY**
# ({ faction, improvement, kind, x, y, herd_id }) — that controller no longer declares at all, so this
# is the verb's ONE emitter, and the builder it feeds never had to change.
#
# **THE REMAINING KEYS ARE THE OPTIMISTIC OVERLAY'S, NOT COMMAND TOKENS** — `workers`, `floor`,
# `kit_id`, `move_with_herd` and `pending_entity`, read by no `format_*` builder. The relay records
# the declaration on the pending overlay so the Work row shows it on the frame the mark is pressed,
# and `pending_entity` is the client-local handle a FAILED send hands back to `drop_pending_assign`
# (`assign_labor`'s own rollback shape, `hud-modules.md` → "AN OPTIMISTIC WRITE NEEDS A ROLLBACK").
signal improvement_requested(payload: Dictionary)
# A herd past the band's apron is an ordinary hunt whose crew posts a caravan, composed on the herd's
# own sheet (`docs/plan_civilization_steps.md` §One work party); the parties zone has no Hunt verb.
# A DENIAL raid was dispatched — relayed to HudLayer.send_denial_raid_requested. **Its own signal**,
# because its command grammar is closed at four tokens
# (`send_denial_raid <faction> <band> <party_workers> <fauna_id>`) — a fifth is a hard parse error —
# so a payload that could carry a floor or a fill target would be a payload the parser rejects.
signal send_denial_raid_requested(payload: Dictionary)
# A SHIPMENT was loaded and sent to another band (arc #527) — relayed to
# HudLayer.send_trade_expedition_requested. **Its own signal for the same reason denial has one**:
# `send_trade_expedition`'s tail is a repeated `food <amount>` / `material <id> <amount>` manifest,
# so its payload carries a CARGO LIST that no other party verb's grammar could express.
signal send_trade_expedition_requested(payload: Dictionary)

## **A STATIONED PARTY** (issue #774) — relayed by HudLayer.station_expedition_requested. Its own signal for
## the shipment's reason: `station_expedition <f> <band> <workers> <host>` names a host band and
## nothing else, a grammar no other party verb's payload expresses.
signal station_expedition_requested(payload: Dictionary)
# A party was ordered home — relayed to HudLayer.recall_expedition_requested.
signal recall_expedition_requested(payload: Dictionary)
# A band was split in two where it stands (issue #511) — relayed to HudLayer.split_band_requested.
# **Its own signal, not a mode on the recall above**: a split makes a band where a recall dissolves a
# party, and their grammars are separate closed verbs.
signal split_band_requested(payload: Dictionary)
# A road on the Roadwork roster was dropped (arc #532) — relayed to HudLayer.abandon_requested, the
# SAME command path `DrawerComposeController.road_abandon_requested` already takes. The roster emits
# its own signal rather than reaching that controller, this panel's rule: controllers never talk to
# each other, and HudLayer is the one place the two emitters converge on `Main.format_abandon`.
signal road_abandon_requested(payload: Dictionary)
# Recenter + select a hex (a zone row / cycler jump) — relayed to HudLayer.alert_focus_requested.
signal alert_focus_requested(x: int, y: int)
# The Beliefs popover's `show ▸`: pan the map to a sacred-ground tile and shade the holder band's reach there.
# Relayed to HudLayer.belief_place_show_requested -> MapView.show_belief_place.
signal belief_place_show_requested(x: int, y: int, holder_entity: int)
# Pin an exact occupant on the map after that recenter — relayed to HudLayer.roster_occupant_selected.
signal roster_occupant_selected(kind: String, id: Variant)
# The header's `⚒` was pressed — open the Production overlay on this band. Relayed to HudLayer, which
# hands it to `ProductionController`; the two controllers never talk to each other directly.
signal production_requested(band: Dictionary)
## The header's `▲` was pressed — open the knowledge screen. **It carries no subject**, unlike the
## `⚒` beside it: knowledge is per-FACTION, so there is nothing for this relay to resolve.
signal knowledge_requested
## A band verb was dispatched (Move, Scout, Deny, Trade, Split) — its sheet or its pick is about to
## take the player's attention. Relayed to HudLayer, which puts the floating OUTFIT card away
## (`StartingLoadoutController.collapse_for_verb`) so it cannot cover the sheet; the two controllers
## never talk to each other directly.
signal band_verb_opened(mission: String)

# --- Collaborators handed in by HudLayer (the SAME instances it holds) ---
# `Callable(battle_id) -> bool`: whether that battle is still held (`BattleController.holds`), handed in by `HudLayer`. Unset = nothing is held.
var _battle_holds := Callable()
var _band_labor: HudBandLaborState = null
# The party compose's quarry + autofill one-shots live on the shared compose state.
var _compose: ComposeState = null
# Roster lookup + map pinning, for the band cycler / labor-source / party jump routing.
var _selectioncard: SelectionCardController = null
# Read for `wire_label` ONLY — the vitals row's Food/Morale carets.
var _disclosures: DisclosureController = null
# The band/party detail-line producers behind the vitals label + the parties inspector strip.
var _banddetail: BandDetailLines = null
# The HUD CanvasLayer, so this RefCounted has a node to parent the confirm dialog into and to reach
# the tree through.
var _host: Node = null

# --- The two retained HudLayer helpers, injected as Callables (see the class header) ---
# Each is reached through a typed adapter below rather than called raw: `Callable.call` returns
# `Variant`, which would push an untyped value into every consumer here.
var _emit_assign_labor_fn: Callable
var _herd_label_for_id_fn: Callable
# The command-targeting cluster. The send-expedition + quarry (begin/cancel/eligibility) verbs the
# parties zone drives now live here, not behind Callables into HudLayer.
var _targeting: TargetingController = null

# --- Owned state (moved off HudLayer) ---
# The dockable Band/City command center (docs/plan_band_city_dock.md §3), injected by Main through
# HudLayer's `set_band_city_panel` delegator. When present, a selected player band's detail renders
# into IT rather than the Occupants card, and the panel persists across selection changes showing the
# panel band. The panel band itself (re-resolved by entity each snapshot) lives on
# `_band_labor.panel_band()`. PRIVATE — outside readers ask `has_panel()`.
var _panel: BandCityPanel = null
# ---- Band/City zone state (persists across renders, so a filter/tab/page survives a snapshot) ----
## Which sources the work board shows, how it orders them, and which page is on screen.
## **THE DEFAULT SORT IS ONE THE PLAYER'S OWN EDIT CANNOT MOVE** (issue #460). Yield scales with
## workers, so a yield-sorted board re-ranked on every `+`/`−` press — `_repage_work_zone` re-sorts
## immediately, the row jumped out from under the pointer, and the next press landed on a different
## source. A name is a fact about the source, not about the edit in flight. `Sort by yield` is still
## one pick away in the `⋯` menu, and `set_panel` adopts the player's persisted choice over this.
var _work_sort: StringName = HudWorkVocab.WORK_SORT_NAME
## Which Work-tab sections the player has folded (`HudWorkVocab.WORK_SECTION_*` → true). Zone MODE,
## which is the player's, so it survives a band change — `_work_sort`'s reasoning.
var _collapsed_sections: Dictionary = {}
## The source key open in the work inspector ("" = none), and WHICH of its expansions is out.
## One row at a time — the dialog shows ONE source, and opening a second re-targets it.
##
## ⛔ **IT COSTS THE PAGE NOTHING** (`docs/plan_standing_upkeep.md` §4.9 item 12d): the inspector is a
## viewport-centred `WorkInspectorDialog`, so this key decides what a WINDOW shows and takes no room
## from the zone.
##
## ⛔ **AND IT IS THE ONLY STATE THE INSPECTOR HAS.** `_work_picker_open` sat beside it and is retired
## (`docs/plan_standing_upkeep.md` §4.9 item 12d, second pass) — the card draws POLICY, PRIORITY and
## KITS as SECTIONS, all three at once, so there is nothing left to remember about which one is
## showing. **The retired reasoning is quoted rather than deleted**: *"THE TWO PICKERS ARE MUTUALLY
## EXCLUSIVE, AND THIS IS WHAT MAKES THEM SO. The strip offers a floor picker and a priority picker
## one link apart; two bools would admit a fourth state — both open — that `_work_inspector_height`
## would have to reserve for, growing the tallest state for a combination no reading needs."* True of
## a strip that had to fit a 396px zone box and could afford exactly one expansion; the card competes
## with no zone, so the exclusion bought nothing and cost a defect class — a picker left open when the
## row changed.
var _work_open_key: String = ""
## The board model the work zone last resolved `_work_open_key` to, `{}` when none — written by the
## fill and read by `_sync_work_inspector_dialog` one step later.
##
## **IT EXISTS BECAUSE THE FILL HAS EARLY RETURNS AND GDScript HAS NO `defer`.** The dialog must be
## reconciled on EVERY path through the zone (an empty board, the expanded roster, the ordinary board),
## and re-deriving the model at the reconcile point would mean filtering and sorting the sources a
## second time — two derivations free to disagree about which row is open.
var _work_inspected: Dictionary = {}
## The inspector's own card, built on first use and reused (`docs/plan_standing_upkeep.md` §4.9 item
## 12d). **IT IS A WINDOW-LIKE SURFACE AND SO IS NOT ZONE STATE**, exactly as `_rung_track` is not: it
## holds a node that renders over the map and changes no zone's layout at all.
var _work_inspector_dialog: WorkInspectorDialog = null
## The party (expedition entity, as a string) whose parties-zone inspector strip is open ("" = none),
## the parties twin of `_work_open_key`. One at a time — clicking a row body toggles it.
var _party_open_key: String = ""
## **THE RUNG CARD** (`RungCardController`), shared with the compose sheet: the "Take it to…" card, the
## crop step, the ring card and a working's deposit track. It is a Window and so is not zone state; this
## controller opens it from a row's strip and relays its signals. Set by `Hud` (`set_rung_card`).
var _rung: RungCardController = null
## **THE KIT PICKED ON A BAND-WIDE ROLE CARD**, keyed `"<band entity>:<role>"` → roster id.
##
## **THE ROLE CARDS HAD NOWHERE TO KEEP PER-ROW STATE, and this is what was added rather than found.**
## The compose sheets keep theirs on `ComposeState` — the model for "what a SHEET is composing" — and
## a role card is not a sheet: it has no open/closed act to bracket the state, no source, and it
## commits on the press rather than at a Send. What it is instead is one more piece of ZONE state that
## survives a snapshot, which is this controller's own remit (`_work_filter`, `_work_open_key`,
## `_send_expedition_count`); a field ONE cluster reads is explicitly not a state model's (`hud-modules.md`).
##
## **KEYED BY BAND, because the cycler walks bands and a bare string would carry band A's pick onto
## band B's card.** Seeded from the WIRE — the role's own `LaborAssignment.kitId`, already resolved —
## so a fresh session shows what the sim is actually running, and the composed value only ever
## overrides it after the player has picked. Never cleared: an entry is a few bytes, and
## `KitRoster.resolve_selection` re-validates it against the live roster on every render, so a stale
## id from a rebuilt world falls back to the job default rather than naming a kit the command refuses.
var _role_kit_ids: Dictionary = {}
## The live work-zone column + its band, so `zones_resized` can RE-PAGE the board in place instead of
## re-rendering all three zones.
var _work_zone_host: VBoxContainer = null
var _work_zone_band: Dictionary = {}
var _army_zone_provider: Callable = Callable()
## The live "Peoples we know" content — the Peoples tab in the narrow shell, its section under Parties
## in the wide one — the band it lists, and what it was built from (the band's ties and the turn),
## kept so `refresh_connections` can re-fill it in place when the `connections` section moves on a
## frame that re-renders nothing else.
var _connections_block: Control = null
var _connections_block_band_id: int = HudConst.NO_BAND_ID
var _connections_block_source: Array = []
## What the tribe or city page's Peoples zone was built from (`_group_peoples_source_of`); `refresh_connections` redraws the page when it moves.
var _group_peoples_source: Array = []
## The live TRADE content -- the tab in the narrow shell, its section under Parties in the wide one -- the
## band it lists and what its two lists were built from, kept so `refresh_dealings` can re-fill them in
## place when `dealings` or `trade_history` moves on a frame that re-renders nothing else.
var _trade_block: Control = null
var _trade_block_band_id: int = HudConst.NO_BAND_ID
var _trade_block_source: Array = []
## --- THE DIPLOMACY SHEETS' COMPOSING STATE (early diplomacy, issue #233) ------------------------
## All of it belongs to ONE composing act and goes with the verb (`_reset_verb_state`).
## How the open shipment is sent: `gift` (the default), `offer`, or `propose` (a haggle over a standing
## link, offered only where the sim published one).
var _trade_mode: String = HudDealingsVocab.TRADE_MODE_GIFT
## What a PROPOSED trade asks for, `leg key -> amount` (`_leg_key_*`): the other people's holdings are
## not this band's, so this leg has no ceiling but the pack.
var _propose_ask: Dictionary = {}
## What a scouting party does with the first strangers it meets: keep, give or offer its pack.
var _strangers_order: String = HudDealingsVocab.STRANGERS_KEEP
## The dealing the open ANSWER sheet is about and how it answers it (`accept` / `counter`).
var _dealing_sheet_id: int = 0
var _dealing_sheet_mode: String = ""
## A counter's OTHER side -- the leg this band does not hold -- `leg key -> amount`; and a treaty
## counter's terms (`{road_rights, hospitality, keep: [bool per bundle]}`).
var _dealing_other_leg: Dictionary = {}
var _dealing_terms: Dictionary = {}
## **THE TREATY SHEET'S DRAFT** (C2): the people the proposal is for, the terms as ticked
## (`{road_rights, hospitality, bundles: [{give: leg, ask: leg}]}`, a leg being `key -> amount`). Reset with the verb.
var _treaty_people: int = HudConst.NO_FACTION_ID
var _treaty_draft: Dictionary = {}
## True only while a sheet opened from a tribe or city page puts its sending band on the map (`_seat_sheet_band`).
var _seating_sheet: bool = false
## **THE WARN-OFF SHEET'S DRAFT** (#844): which sheet (`HudWarnVocab.SHEET_*`), the source and people it is about,
## the sending band picked, the stay turns, and -- for an answer's counter -- the dealing being countered.
var _warn_sheet: String = ""
## True on the instance that serves the "Shared sites" panel's form: it has its own draft (goods, party count, band)
## so nothing it holds is shared with an open Trade, Treaty or Peace sheet, and a redraw is the panel's, not the dock's.
var _warn_form_host: bool = false
var _warn_source: Dictionary = {}
var _warn_people: int = HudConst.NO_FACTION_ID
var _warn_band: int = HudConst.NO_BAND_ID
var _warn_turns: int = 0
var _warn_dealing_id: int = 0
var _warn_source_words: String = ""
## A counter to a stay offer asks THEM to pay: the goods it names, `key -> amount` (a leg, as the treaty counter's other side is).
var _warn_their_leg: Dictionary = {}
## **THE PANEL'S SUBJECT IS THE FACTION PAGE, not a band** (issue #450). The pinned first entry of the
## cycler, and the one bit of state that decides which of `render_band` / `render_faction` every
## re-entry into this panel resolves to — `refresh_snapshot`, `rerender` and `_on_zones_resized`
## all route through it, so a snapshot tick can never drop the player back onto a band.
##
## It lives HERE rather than on `HudBandLaborState` because it is a fact about what this PANEL is
## showing, not about the world — the same test that keeps `_work_sort` on the controller. `_band_labor.panel_band()` is deliberately left ALONE while it is true, so cycling off
## the faction page returns to the band the player was on rather than to the roster's first.
var _panel_is_faction: bool = false
## Which row of the faction page's Work / Parties summaries is expanded, by the entity it is about
## (`FACTION_ROW_NONE` for none). One key for BOTH tabs: the narrow shell shows one zone at a time and
## the wide shell's two lists are about different things, so a row open in each cannot arise.
var _faction_open_row: int = FACTION_ROW_NONE
## **THE PANEL'S SUBJECT IS A TRIBE'S PAGE** (`tribe_id`; `HudTribeVocab.NO_TRIBE` for none) - the faction
## page's twin: a fact about what this PANEL shows, re-resolved against the roster every snapshot, with
## `panel_band()` left alone so leaving the page returns to the band the player was reading.
var _tribe_page_id: int = HudTribeVocab.NO_TRIBE
## **THE PANEL'S SUBJECT IS A CITY'S PAGE** (#865) - the tribe page's twin in city mode, keyed by `city_id`
## (`HudTribeVocab.NO_CITY` for none). A city's bands ARE its tribe, but a lone chiefed band can be a city with no
## tribe behind it, so the page is keyed by the city, never by `tribe_id`.
var _city_page_id: int = HudTribeVocab.NO_CITY
## The band ids of the tribe the page last showed, so a tribe that dissolves under the page falls back to
## its first former member's own panel.
var _tribe_former_members: Array[int] = []
## Open band lines on the tribe page: `"<tribe_id>:<band_id>" -> true` (`BandOrdersController._open_folds`' shape).
var _tribe_open_folds: Dictionary = {}
## **THE FACTION PAGE'S WORK ZONE STATE** (`FactionWorkView`): which view of the list is up (`HudFactionWorkVocab.MODE_*`), whether the
## NEEDS YOU and BUILDING NOW sections are folded, and the row a jump highlights (`"<band_id>|<source tail>"`, `""` for none).
## All of it is the player's, so it survives a snapshot; the highlight alone ends with a fold, a new jump or leaving the page.
var _faction_work_mode: StringName = HudFactionWorkVocab.MODE_BY_BAND
var _faction_needs_collapsed: bool = false
var _faction_building_collapsed: bool = false
var _faction_highlight_key: String = ""
## A jump asked for its target to be brought into view once the page it re-renders has laid out.
var _faction_reveal_pending: bool = false
## The band name `_build_site_crew_line` leads line two with while the By work list builds its rows (`""` = no tag).
var _site_row_band_tag: String = ""

## No row expanded. Not `AttentionController.OWNER_NONE` (-1), which the Parties zone keys a row on when
## a party's home band is unknown, so the two sentinels must differ or opening that row is indistinguishable
## from opening none.
## **THE FLOOR SLOT OF A DENIAL QUERY'S KEY, and it is a placeholder rather than an order.** A denial
## raid carries no floor — the mission is to push the herd past recovery and walk away, so there is
## nothing to leave standing — but `ForecastQuery.key_of` takes one, since the hunt question does. It
## is a constant so every denial ask for one (band, herd, kit, party) produces the SAME key; a varying
## value here would make each rebuild a fresh question with no answer.
const DENIAL_QUERY_FLOOR := 0.0
## A BBCode tag, for stripping a readout to the plain text a tooltip can show (`_plain_text`).
const BBCODE_TAG_PATTERN := "\\[/?[^\\]]*\\]"

const FACTION_ROW_NONE := -2
## The faction page is PINNED FIRST in the cycler, and costs the walk one entry. Pinned rather than
## merely present so its position cannot drift as bands are founded or lost — a page that moved would
## have to be hunted for, which is the opposite of what a standing overview is for.
const FACTION_CYCLER_INDEX := 0

const FACTION_CYCLER_ENTRIES := 1

## The page keys the panel keeps one scroll offset per (`BandCityPanel.set_page_key`): a band's page is its own, the faction's
## is one.
const BAND_PAGE_KEY_FORMAT := "band:%d"
const FACTION_PAGE_KEY := "faction"

## **THE TWO SUBJECTS' BODIES, each naming its own zones, its own tab words and its own column
## widths** (`BandCityPanel.set_zone_layout`). A band's page is three zones — who they are, what they
## are doing, who is out; the faction page is those three one scale up plus a fourth, KNOWLEDGE, and
## its first tab reads `Faction` because that is the scope its content is at.
##
## They live HERE rather than on the panel because the panel is a generic dockable shell: it owns the
## zone KEYS (they index a persisted tab and a badge table) and the geometry, and the subject owns
## everything that says what a zone IS. That is what replaced `set_tab_label`, a per-zone label
## override that existed solely to rename one tab on one page.
##
## Written as `const` literals keyed by `BandCityPanel.ZONE_SPEC_*` — the field-name consts are what
## keep a typo from passing silently, and a builder helper on the panel would be a cross-class static
## CALL inside a `const` initializer, which evaluates at class load and is a load-order dependency
## this file does not need.
##
## **EVERY ZONE DECLARES `ZONE_SPEC_FLOW`**: its builder returns a column of blocks, and the panel places them (a column-major
## flow on a bottom dock, one vertical stack on a side dock).
const BAND_ZONE_LAYOUT: Array[Dictionary] = [
    {BandCityPanel.ZONE_SPEC_KEY: BandCityPanel.ZONE_BAND,
        BandCityPanel.ZONE_SPEC_LABEL: HudWorkVocab.ZONE_TAB_BAND,
        BandCityPanel.ZONE_SPEC_MARK: HudWorkVocab.ZONE_MARK_BAND,
        BandCityPanel.ZONE_SPEC_WIDTH: BandCityPanel.ZONE_BAND_WIDTH, BandCityPanel.ZONE_SPEC_FLOW: true},
    {BandCityPanel.ZONE_SPEC_KEY: BandCityPanel.ZONE_WORK,
        BandCityPanel.ZONE_SPEC_LABEL: HudWorkVocab.ZONE_TAB_WORK,
        BandCityPanel.ZONE_SPEC_MARK: HudWorkVocab.ZONE_MARK_WORK,
        BandCityPanel.ZONE_SPEC_WIDTH: BandCityPanel.ZONE_WIDTH_EXPAND, BandCityPanel.ZONE_SPEC_FLOW: true},
    {BandCityPanel.ZONE_SPEC_KEY: BandCityPanel.ZONE_PARTIES,
        BandCityPanel.ZONE_SPEC_LABEL: HudWorkVocab.ZONE_TAB_PARTIES,
        BandCityPanel.ZONE_SPEC_MARK: HudWorkVocab.ZONE_MARK_PARTIES,
        BandCityPanel.ZONE_SPEC_WIDTH: BandCityPanel.ZONE_PARTY_WIDTH, BandCityPanel.ZONE_SPEC_FLOW: true},
    # **STORES** (Logistics L1, #1075): a flank of its own on a bottom dock (rows flow in 410px columns), a badged tab on a side dock.
    {BandCityPanel.ZONE_SPEC_KEY: BandCityPanel.ZONE_STORES,
        BandCityPanel.ZONE_SPEC_LABEL: HudStoresVocab.ZONE_TAB,
        BandCityPanel.ZONE_SPEC_MARK: HudStoresVocab.ZONE_MARK,
        BandCityPanel.ZONE_SPEC_WIDTH: BandCityPanel.ZONE_STORES_WIDTH, BandCityPanel.ZONE_SPEC_FLOW: true,
        BandCityPanel.ZONE_SPEC_BEYOND_THRESHOLD: true},
    # **TRADE IS NARROW-ONLY** (issue #731, option iii): a fourth tab on a side dock, and NO fourth
    # flank on a wide shell — its content rides under Parties there (`build_parties_zone`), so the
    # shell threshold stays the three flanks' 1190 rather than rising to 1569 and tabbing every laptop
    # bottom dock between the two. The width is declared for completeness and summed by nothing.
    {BandCityPanel.ZONE_SPEC_KEY: BandCityPanel.ZONE_TRADE,
        BandCityPanel.ZONE_SPEC_LABEL: HudWorkVocab.ZONE_TAB_TRADE,
        BandCityPanel.ZONE_SPEC_MARK: HudWorkVocab.ZONE_MARK_TRADE,
        BandCityPanel.ZONE_SPEC_WIDTH: BandCityPanel.ZONE_PARTY_WIDTH, BandCityPanel.ZONE_SPEC_FLOW: true,
        BandCityPanel.ZONE_SPEC_NARROW_ONLY: true},
    # **PEOPLES IS NARROW-ONLY TOO** (issue #549), for Trade's reason: a fifth tab on a side dock, and
    # on a wide shell a section under Parties after Trade's, so the threshold stays 1190.
    {BandCityPanel.ZONE_SPEC_KEY: BandCityPanel.ZONE_PEOPLES,
        BandCityPanel.ZONE_SPEC_LABEL: HudWorkVocab.ZONE_TAB_PEOPLES,
        BandCityPanel.ZONE_SPEC_MARK: HudWorkVocab.ZONE_MARK_PEOPLES,
        BandCityPanel.ZONE_SPEC_WIDTH: BandCityPanel.ZONE_PARTY_WIDTH, BandCityPanel.ZONE_SPEC_FLOW: true,
        BandCityPanel.ZONE_SPEC_NARROW_ONLY: true},
]

## **THE FACTION PAGE DECLARES THREE ZONES, THE SAME COUNT A BAND DOES.** It declared a fourth,
## `knowledge`, until the knowledge screen took the craft tracks off this panel entirely
## (`docs/plan_knowledge_screen.md` §4). What that zone held besides the tracks — SETTLING and
## DISCOVERIES — is neither earned by practice nor unlocks a verb, so neither followed them out; both
## are blocks of the `band` zone now, whose question ("who is this faction") is theirs.
##
## The shell threshold is a SUM over this list, so dropping a zone lowers the width at which the page
## tabs — from 1569 to the 1190 a band's three cost. That is the derivation working: a page with less
## to lay out needs less room to lay it out abreast.
const FACTION_ZONE_LAYOUT: Array[Dictionary] = [
    {BandCityPanel.ZONE_SPEC_KEY: BandCityPanel.ZONE_BAND,
        BandCityPanel.ZONE_SPEC_LABEL: HudWorkVocab.ZONE_TAB_FACTION,
        BandCityPanel.ZONE_SPEC_MARK: HudWorkVocab.ZONE_MARK_FACTION,
        BandCityPanel.ZONE_SPEC_WIDTH: BandCityPanel.ZONE_BAND_WIDTH, BandCityPanel.ZONE_SPEC_FLOW: true},
    {BandCityPanel.ZONE_SPEC_KEY: BandCityPanel.ZONE_WORK,
        BandCityPanel.ZONE_SPEC_LABEL: HudWorkVocab.ZONE_TAB_WORK,
        BandCityPanel.ZONE_SPEC_MARK: HudWorkVocab.ZONE_MARK_WORK,
        BandCityPanel.ZONE_SPEC_WIDTH: BandCityPanel.ZONE_WIDTH_EXPAND, BandCityPanel.ZONE_SPEC_FLOW: true},
    {BandCityPanel.ZONE_SPEC_KEY: BandCityPanel.ZONE_PARTIES,
        BandCityPanel.ZONE_SPEC_LABEL: HudWorkVocab.ZONE_TAB_PARTIES,
        BandCityPanel.ZONE_SPEC_MARK: HudWorkVocab.ZONE_MARK_PARTIES,
        BandCityPanel.ZONE_SPEC_WIDTH: BandCityPanel.ZONE_PARTY_WIDTH, BandCityPanel.ZONE_SPEC_FLOW: true},
    {BandCityPanel.ZONE_SPEC_KEY: BandCityPanel.ZONE_ARMY,
        BandCityPanel.ZONE_SPEC_LABEL: HudWorkVocab.ZONE_TAB_ARMY,
        BandCityPanel.ZONE_SPEC_MARK: HudWorkVocab.ZONE_MARK_ARMY,
        BandCityPanel.ZONE_SPEC_WIDTH: BandCityPanel.ZONE_ARMY_WIDTH, BandCityPanel.ZONE_SPEC_FLOW: true},
    # Beyond the tab threshold, so a fifth zone does not move the width at which this page tabs.
    {BandCityPanel.ZONE_SPEC_KEY: BandCityPanel.ZONE_LEADERS,
        BandCityPanel.ZONE_SPEC_LABEL: HudWorkVocab.ZONE_TAB_LEADERS,
        BandCityPanel.ZONE_SPEC_MARK: HudWorkVocab.ZONE_MARK_LEADERS,
        BandCityPanel.ZONE_SPEC_WIDTH: BandCityPanel.ZONE_PARTY_WIDTH, BandCityPanel.ZONE_SPEC_FLOW: true,
        BandCityPanel.ZONE_SPEC_BEYOND_THRESHOLD: true},
]
## --- THE SHIPMENT MANIFEST'S OWN HANDLES (arc #527, see `_fill_trade_compose_sheet`) -------------
## The food row's key in `_trade_cargo_rows`. It is a MANIFEST-ROW handle, not a store key: the food
## row's identity has to be distinguishable from every material batch key, and the batch keys are
## built out of a material id plus its ratings.
const TRADE_FOOD_ROW_KEY := "cargo:food"
## The HAY row's key, the food row's twin (issue #590). A SECOND commodity handle rather than a
## second use of the food one: the two accounts never convert, so the sheet remembers a loaded
## quantity of each and `_store_cargo_amount` tells them apart by exactly this key.
const TRADE_FODDER_ROW_KEY := "cargo:fodder"
## What joins a batch key's parts. `|` because neither a material id nor a rating band name contains
## one, so two different piles can never key to one string.
const TRADE_BATCH_KEY_SEPARATOR := "|"
## The mass meter, as `Label` meta — the stable handle a harness reads it by. Its face carries live
## numbers and a block-glyph bar, so a text search would find whichever Label happened to hold them.
const TRADE_MASS_METER_META := "trade_mass_meter"
## The pack bar, valued `true` while the pack is full (the bar draws WARN then).
const TRADE_PACK_BAR_META := "trade_pack_bar"
## The `To` row while no destination is picked (it carries no `READ_ONLY_FIELD_META`).
const TRADE_DESTINATION_UNSET_META := "trade_destination_unset"
## The Send's reason line under the greyed button.
const TRADE_SEND_REASON_META := "trade_send_reason"
## A GOOD's key on the cargo list — a material's piles grouped under one line. Food and hay goods are
## keyed by their one pile, so this prefix only ever names a material.
const TRADE_GOOD_KEY_PREFIX := "good:"
## Below this, a remainder is float residue from dealing exact pile amounts out, not an amount — far
## under the tenth this sheet names amounts in.
const CARGO_RESIDUE_EPSILON := 0.0001
## **THE PENDING BAND VERB'S SHEET IS NOT MOUNTED HERE** (issue #529). The verb itself — which one,
## for which band — lives on `ComposeState` (`verb_mission` / `verb_target` / …), because the Band
## panel's bar and the tile panel's drawer both press verbs and the sheet renders in the band's own
## drawer. What stays here is the sheet's BUILDERS and the per-field state they edit.
##
## The mounted sheet's wrapper, held so a rebuild can detach it synchronously inside the cargo-field
## teardown window (`detach_verb_form`).
var _verb_form_node: Control = null
## Re-renders the selection drawer, which is where the pending verb's sheet lives. Injected by
## `HudLayer` once the drawer controller exists (`set_drawer_rerender`); `rerender()` calls it while a
## verb is pending, so a stepper press on the sheet redraws the sheet.
var _rerender_drawer_fn: Callable
## The split's ONE input. Kept beside `_send_expedition_count` rather than reusing it: the two are
## bounded by different pools (a party comes out of IDLE workers, a split out of ALL of them), so
## sharing the field would clamp one of them against the other's ceiling.
var _split_workers: int = 1
## The Trade sheet's DESTINATION — the durable `band_id` of a tied band pre-selected on the map while
## the sheet is open, `HudConst.NO_BAND_ID` when none is. Optional: with none, the send arms the pick.
## Reset with the verb (`_reset_verb_state`).
var _trade_destination: int = HudConst.NO_BAND_ID
## The host band the open STATION sheet (issue #774) is for — fixed when the Peoples tab's
## `Station people` link opens it, unlike the shipment's destination, which is picked on the map.
var _station_host: int = HudConst.NO_BAND_ID
## --- THE SHIPMENT BEING LOADED (arc #527) ----------------------------------------------------
## The destination is picked on the map AFTER the sheet is filled in — the send arms that pick — so what
## is loaded is held here and captured when the pick is armed.
## How much FOOD the manifest carries. One number, because the larder is one commodity.
var _trade_food: float = 0.0
## How much HAY the manifest carries (issue #590) — the food twin, and a SEPARATE number for the
## reason the two are separate accounts: fodder feeds a herd and food feeds people, they never
## convert, and a single figure covering both would be the retired trade-goods scalar under a new
## name. Cleared with the rest of the manifest by `_clear_trade_manifest`.
var _trade_fodder: float = 0.0
## How much of each MATERIAL BATCH the manifest carries: `batch key -> amount`, where the key
## identifies a pile of one material AT ONE RATING (`_trade_batch_key`). Keyed per BATCH rather than
## per material because that is what the band actually holds — the sim's store is a `BTreeMap` of
## `(material, rating band)` — and because summing two hide piles into one row would rebuild the
## retired trade scalar out of the vector that replaced it.
## The manifest belongs to ONE composing act and never survives one: `_clear_trade_manifest` is
## reached by every teardown path (the ✕, a send, a mission button, a panel-band change), because a
## manifest left standing would offer the next band goods it does not hold.
var _trade_materials: Dictionary = {}
## The goods whose grades are open on the cargo list (good key → true). Collapsed by default, and
## reset with the composing act.
var _trade_open_goods: Dictionary = {}
## --- THE TYPED CARGO FIELD'S FOCUS, CARRIED ACROSS A REBUILD (issue #620) -----------------------
## Which cargo row's `LineEdit` holds the keyboard (`""` = none), and the text and caret it held when
## it was last touched. **The sheet is rebuilt wholesale on every snapshot**, so without these a turn
## landing mid-word frees the field under the player's hands: the keystrokes so far are gone and the
## keyboard is silently back on the map. Restored by `_build_cargo_row` onto the row with the same
## key, which is the only handle that survives the rebuild.
var _trade_cargo_focus_key: String = ""
var _trade_cargo_focus_text: String = ""
var _trade_cargo_focus_caret: int = 0
## Guard against a commit re-entering itself: `text_submitted` releases nothing, and the flush a
## stepper runs reaches the same parse, so the two must not both land.
var _trade_cargo_committing: bool = false
## ⛔ **THE PANEL IS SWAPPING ITS ZONES RIGHT NOW, so a cargo field's `focus_exited` is that teardown
## and NOT the player leaving the field.**
##
## `BandCityPanel._free_zones` detaches the old zones with `remove_child`, which drops the keyboard
## and fires `focus_exited` **synchronously, inside the rebuild** — and the engine offers no way to
## tell that apart from a genuine focus loss at signal time: measured during teardown, the field
## answers `is_inside_tree() == true` and `is_queued_for_deletion() == false`, exactly as a live one
## does. So the controller has to say so itself.
##
## Two real defects rode on getting this wrong, both of them on the reported "the steppers ignore
## what I typed" path: the dying field re-committed its OWN stale text over the value the press had
## just written, and the commit's `rerender()` re-entered `set_zones` while it was mid-`remove_child`
## — which Godot refuses outright (*"Parent node is busy adding/removing children"*), leaving the
## panel's zone tree half-built.
##
## It covers a SNAPSHOT rebuild too, which is the same teardown from a different cause: the focus key
## must survive it, or a turn landing mid-word takes the keyboard off the player.
var _trade_cargo_zones_rebuilding: bool = false
# Compose state for the send-expedition party stepper (workers to detach), preserved across the
# resident band's per-snapshot allocation-panel re-renders.
var _send_expedition_count: int = HudConst.WORKER_STEP

## **THE FORECAST QUERY SEAM**, injected by `HudLayer` after construction (`set_forecast_query`) —
## the same instance the herd drawer's sheets use, so every question the HUD asks shares one
## request-id sequence.
var _forecast_query: ForecastQuery = null

## **THE TRADE TAB'S OWN CONTROLLER** (issue #731) — it owns the zone's content, its list popover
## and its hover card; this controller asks it for the content and pushes the band. `_trade_wide` is
## which shell the last render authored it for: the content MOVES between shells (a zone of its own
## narrow, a section under Parties wide), so a flip is a re-render rather than a re-page.
var _trade: TradeZoneController = null
var _trade_wide: bool = false

## The Trade tab's controller, for the harness and for nothing that decides anything.
func trade_zone() -> TradeZoneController:
    return _trade

## **THE BAND ORDERS DOOR** (#860), injected by `HudLayer`: the sends, the row lookups and the order
## sheet request. `null` in a harness that builds no orders.
var _orders: BandOrdersController = null

func set_band_orders(orders: BandOrdersController) -> void:
    _orders = orders
    # A fold the player flips redraws the tab; the folds live on the controller.
    if _orders != null and not _orders.view_changed.is_connected(rerender):
        _orders.view_changed.connect(rerender)

func set_forecast_query(query: ForecastQuery) -> void:
    _forecast_query = query

## Hand over the shared rung card. Its commands leave through THIS controller's own signals, so `Hud`'s
## existing relays serve a rung picked from a row and one picked from a compose sheet alike.
func set_rung_card(card: RungCardController) -> void:
    _rung = card
    card.improvement_requested.connect(func(payload: Dictionary) -> void:
        improvement_requested.emit(payload))
    card.extend_pen_requested.connect(func(payload: Dictionary) -> void:
        extend_pen_requested.emit(payload))
    card.unqueue_requested.connect(func(payload: Dictionary) -> void:
        unqueue_requested.emit(payload))
    card.tribe_work_requested.connect(func(payload: Dictionary) -> void:
        tribe_command_requested.emit(payload))
    # The crop a plant rung commits rides the band's own forage row (`assign_labor`'s `species` token),
    # ahead of the declaration, so the overlay the declaration writes is the one the board reads.
    card.crop_chosen.connect(func(band: Dictionary, model: Dictionary, species: String) -> void:
        _emit_work_assign(band, model, RESTATE_STANDING_COUNT, RESTATE_STANDING_FLOOR, species))

func _init(band_labor: HudBandLaborState, compose: ComposeState,
        selectioncard: SelectionCardController, disclosures: DisclosureController,
        banddetail: BandDetailLines, host: Node,
        emit_assign_labor: Callable, herd_label_for_id: Callable,
        targeting: TargetingController, topbar: FactionReadouts) -> void:
    _topbar = topbar
    _band_labor = band_labor
    _compose = compose
    _selectioncard = selectioncard
    _disclosures = disclosures
    _banddetail = banddetail
    _host = host
    _emit_assign_labor_fn = emit_assign_labor
    _herd_label_for_id_fn = herd_label_for_id
    _targeting = targeting
    _trade = TradeZoneController.new(band_labor, host)
    _trade.set_topbar(topbar)

## `_topbar` is held for **the player faction's own three readouts and nothing else** — its knowledge
## `faction_tracks` (the rung-ready mark on a work row, the narrow reason `DrawerComposeController`
## holds it), and since the four-zone body its `faction_sedentarization` / `faction_discovered_sites`,
## which are the Knowledge zone's other two blocks. A typed collaborator rather than a Callable
## injection, per the extraction rules.
##
## **The set is bounded by what that cluster IS, not by a count.** It is the FACTION-scope readout
## cluster; a read of anything else — a label node, a per-band figure, the turn — is a different
## collaborator's and does not belong here.
var _topbar: FactionReadouts = null

## `_attention` is held for `build_band_attention` ONLY — the faction page's Work and Parties tabs
## group that array by owner. A typed collaborator, and read for nothing else: the alerts are the
## attention model's answer, and this controller must not grow a second opinion about them.
var _attention: AttentionController = null

## Injected by `HudLayer._ready`, once `_attention` exists there.
## The snapshot's `army.occupations`: the camps an enemy unit holds, whose band panel wears the OCCUPIED banner.
var _occupations: Array = []

func set_occupations(list: Variant) -> void:
    if list is Array:
        _occupations = list

func _occupation_of(band: Dictionary) -> Dictionary:
    for variant in _occupations:
        if int((variant as Dictionary).get(HudCampStoryVocab.OCCUPATION_BAND_KEY, 0)) == int(band.get("band_id", -1)):
            return variant
    return {}

func set_attention(attention: AttentionController) -> void:
    _attention = attention

## The player faction's {track: progress} row, threaded into every `RungGates` call.
func _player_knowledge() -> Dictionary:
    return _topbar.faction_tracks(HudConst.PLAYER_FACTION_ID) if _topbar != null else {}

## The player faction's sedentarization entry (`{score, …}`), for the band zone's SETTLING block.
## `{}` when the snapshot has not carried one — the block renders nothing rather than a zero.
func _faction_settling() -> Dictionary:
    return _topbar.faction_sedentarization() if _topbar != null else {}

## The player faction's mobility entry, for the Settling block's `Mobility` row. `{}` renders nothing.
func _faction_mobility() -> Dictionary:
    return _topbar.faction_mobility() if _topbar != null else {}

## The player faction's policy row (`{faction, hospitality}`), for the band zone's HOSPITALITY toggle.
## `{}` before the snapshot has carried one — the toggle renders nothing rather than a guessed default.
func _faction_policy() -> Dictionary:
    return _topbar.faction_policy() if _topbar != null else {}

## Emit the player's "accept gifts from our own people" pick (early diplomacy) -- the standing answer to a
## shipment from one of the player's other bands. Named by the player faction, like Hospitality.
func _emit_accept_own_gifts(accept: bool) -> void:
    diplomacy_command_requested.emit({
        "command": HudDealingsVocab.COMMAND_ACCEPT_OWN_GIFTS,
        "faction": HudConst.PLAYER_FACTION_ID,
        "accept": accept,
    })

## Emit the player's Hospitality pick. Named by the PLAYER faction, the only people this page speaks
## for; the checkbox's own state is the requested one.
func _emit_hospitality(open: bool) -> void:
    emit_signal("hospitality_requested", {
        "faction": HudConst.PLAYER_FACTION_ID,
        "open": open,
    })

## The player faction's discovered Wondrous Sites, for the band zone's DISCOVERIES block. The raw site
## array `FactionReadouts` filters to the player faction, so the two surfaces reading it cannot
## disagree about what has been found.
func _faction_discoveries() -> Array:
    return _topbar.faction_discovered_sites() if _topbar != null else []

func set_army_zone_provider(provider: Callable) -> void:
    _army_zone_provider = provider

## **THE ORDER OF BATTLE'S ZONE OF THE FACTION PAGE** (issues #968, #981): the faction page's `army` zone, a REPORT
## (three figures, a row per army, a line per army with a problem, the button into the full view). The report's own
## children are its blocks, in that order, and it owns no scroll: the page's one scroll carries it. A people with no
## army yet reads the zone's one line, which the panel renders itself.
func _faction_army_zone_column() -> Control:
    if not _army_zone_provider.is_valid():
        return HudWidgets.make_zone_column()
    var content: Control = _army_zone_provider.call()
    content.add_theme_constant_override("separation", HudWorkVocab.ZONE_BLOCK_SEPARATION)
    return content

## The FACTION page's band zone: every block of `FactionRollup.build_band_zone`, which are the zone's blocks as they stand.
func _faction_band_zone_column() -> VBoxContainer:
    return FactionRollup.build_band_zone(_band_labor, _disclosures, _faction_settling(),
        _faction_mobility(), _faction_discoveries(), _faction_policy(), _emit_hospitality)

# ---- Typed adapters over the two injected HudLayer helpers -------------------------------------

## Issue a labor assignment. Retained on HudLayer because it owns the `assign_labor_requested` emit,
## the optimistic pending-labor write and `_after_pending_change()`.
##
## `improvement` NEVER reaches the command (issue #442) — it is recorded on the OPTIMISTIC PENDING
## overlay alone. The adapter has to carry it anyway: the trailing default is `IMPROVEMENT_NONE`, so
## omitting the argument writes "building nothing" over whatever the source is actually building, and
## `effective_worker_map` then reads that "" back for the rest of the turn.
func _emit_assign_labor(band: Dictionary, kind: String, workers: int, x: int, y: int, herd_id: String,
        floor: float, species: String = "",
        improvement: String = SourceForecast.IMPROVEMENT_NONE,
        kit_id: String = KitRoster.NO_KIT_ID,
        take_species: PackedStringArray = PackedStringArray(),
        move_with_herd: bool = false) -> void:
    _emit_assign_labor_fn.call(band, kind, workers, x, y, herd_id, floor, species, improvement,
        kit_id, take_species, move_with_herd)

## A friendlier label for a herd id. Retained on HudLayer, which also feeds the targeting banner and
## the command feed from it.
func _herd_label_for_id(herd_id: String) -> String:
    return _herd_label_for_id_fn.call(herd_id)

# ---- The inbound seam: is a panel even injected? ------------------------------------------------

## Is the dockable panel present? The two non-moving HudLayer readers
## (`_refresh_disclosure_hosts`, `_render_occupant_drawer`) only ever asked this, so they ask it here
## rather than holding the node.
func has_panel() -> bool:
    return _panel != null

## The Band panel's CARD rect, READ-ONLY, or a zero rect while the panel is absent or hidden. The rect the
## chief's order sheet floats beside (`DrawerComposeController.open_order_sheet`): an order has no tile
## subject, so without it the sheet fell back to the viewport's top-left corner - over a left-docked panel.
func card_rect_if_shown() -> Rect2:
    if _panel == null or not _panel.visible:
        return Rect2()
    return _panel.card_rect()

## Push a registered ACTION's pip count through to the panel. A thin delegator because **the panel
## handle is private to this controller** — `HudLayer` holds no node — and because the pip's producer
## (`KnowledgePanelController.unspent_count`) is nothing this controller knows about. It is the
## `set_tab_badge` shape one seam out: the caller owns the NUMBER, the panel owns the DRAWING, and
## this owns the handle between them.
func set_action_pip(id: StringName, count: int) -> void:
    if _panel == null:
        return
    _panel.set_action_pip(id, count)

## **SHOW THE ACTING BAND'S WORK TAB** — the far end of the compose sheet's `Work tab` link
## (`docs/plan_standing_upkeep.md` §4.7a ①), relayed here by `HudLayer` because a compose sheet must
## not reach the dock itself.
##
## **THE BAND IS THE ACTING ONE**, i.e. whichever the sheet's `Band:` picker names — the band whose `⌃`
## will declare the job. Not the selected band and not whatever the panel happens to be showing.
##
## **IT ASSERTS THE BAND AS WELL AS THE TAB, and for one release it asserted only the tab.** Reported
## from play: with the panel on the FACTION page the link switched to the faction's Work tab — a
## rollup reading `Band 1 · 6 sources` — and not to the band's own board, where the `⌃` the sentence
## had just promised actually lives. The link delivered the player to a surface that cannot do the
## thing it said.
##
## **`entity`, NOT `band_id`, and that is the two-handles rule read correctly.** This is entirely
## client-side and builds no command, and `player_band_by_entity` is what every overlay reader keys
## on; `band_id` is reserved for the durable id a COMMAND names.
##
## **THE JUMP GOES THROUGH `jump_to_band_entity`**, the faction page's own drill-down path, whose note
## forbids exactly the second route this would otherwise be: *a popover row reaches a band the same
## way the cycler does (recenter, pin, render), rather than by a second path that could drift from
## it.* A third "make this band the subject" would be that drift.
##
## **THE GUARD IS *NOT ALREADY THIS BAND*, NOT *IS THE FACTION PAGE*.** The reported case is the
## faction page, but it is the special case: a panel cycled to a DIFFERENT band is the same defect and
## an `is_faction_page()` test would walk straight past it.
##
## **THE TAB IS SET AFTER THE JUMP, and the order is load-bearing.** `render_band` calls
## `set_zone_layout(BAND_ZONE_LAYOUT)`, so arriving from the four-zone faction page re-declares the
## zones; setting the tab first would have it overwritten by the render that follows.
##
## **AN UNKNOWN BAND STILL GETS THE TAB.** `jump_to_band_entity` no-ops on an entity it cannot
## resolve, and letting that swallow the whole interaction would leave a pressed link doing nothing
## visible at all — the tab switch is the half that is always right.
##
## **A NO-OP WITHOUT A PANEL, and harmless in the WIDE shell** — `set_active_tab` guards on the zone
## key and returns early when the tab is already current, and the wide shell shows every zone at once.
## Nothing here asks which shell is up: the panel owns that question and answers it once.
##
## **WHAT IT STILL DOES NOT DO IS FOCUS THE SOURCE'S ROW** on that board. The band is asserted now, so
## the row could be — it needs a public focus seam on the board keyed by the source, which is a
## different change from this one.
##
## `open_section` (optional) unfolds that Work section on arrival -- the vitals issue card's "<rack> · saves X"
## button lands on GROUNDWORK with the rack's row showing (`WORK_SECTION_GROUNDWORK`, folded by the player).
func show_work_tab(band_entity: int, open_section: StringName = &"") -> void:
    if _panel == null:
        return
    if band_entity >= 0 and (_is_aggregate_page() \
            or int(_band_labor.panel_band().get("entity", -1)) != band_entity):
        jump_to_band_entity(band_entity)
    _panel.set_active_tab(BandCityPanel.ZONE_WORK)
    if open_section != &"" and _collapsed_sections.has(open_section):
        _collapsed_sections.erase(open_section)
        _repage_work_zone()

## **A VITALS ISSUE CARD'S BUTTON** (#1008), relayed by `HudLayer` off `DisclosureController.issue_action_requested`
## for the band whose popover held the card. `knowledge` is `HudLayer`'s (the knowledge screen is its cluster).
func handle_issue_action(action: StringName, band_entity: int) -> void:
    var band := _band_labor.player_band_by_entity(band_entity)
    if band.is_empty():
        band = _band_labor.panel_band()
    match action:
        HudVitalsVocab.ACTION_WORK_TAB:
            show_work_tab(band_entity)
        HudVitalsVocab.ACTION_WORK_TAB_GROUNDWORK:
            show_work_tab(band_entity, HudWorkVocab.WORK_SECTION_GROUNDWORK)
        HudVitalsVocab.ACTION_MOVE:
            dispatch_verb(HudComposeVocab.VERB_MISSION_MOVE, band)
        HudVitalsVocab.ACTION_SPLIT:
            dispatch_verb(HudComposeVocab.COMPOSE_MISSION_SPLIT, band)

# ---- Shared section-block helpers -------------------------------------------
#
# Two blocks the band zone and the legacy flat host both build; they sat beside `_build_allocation_panel`
# before the split and travelled with the zone builders that are their only callers.

## "FOOD OUTLOOK" section block: the merged larder projection chart (`FoodOutlookChart`). Returns null
## — the block is omitted — for a non-player band, a band with no real food flow (same gate as the Food
## breakdown), or one whose sources carry no projected schedule. The block is its own section rather
## than a summary line because BBCode cannot host a drawn chart.
func _build_food_outlook_block(band: Dictionary) -> VBoxContainer:
    if not (HudConst.is_player_unit(band) and DetailFormat.band_has_food_flow(band)):
        return null
    var arrivals := DetailFormat.merged_arrival_schedule(band)
    if arrivals.is_empty():
        return null
    var block := _make_alloc_block()
    block.add_child(HudWidgets.alloc_section_label(HudWorkVocab.ALLOC_HEADER_FOOD_OUTLOOK))
    var chart := FoodOutlookChart.new()
    # Drain = the people's meals, held flat across the horizon (see the chart's header): the same
    # STEADY debit the Food breakdown itemizes, so the two readouts cannot disagree. **The pens' feed
    # is no longer a term** — a pen eats its fenced pasture and its keeper's hay, never the larder — and
    # raids stay out for the reason they always did: an episodic past loss is not a steady drain.
    chart.set_projection(
        DetailFormat.band_provisions(band), arrivals,
        DetailFormat.band_food_need(band), _band_labor.current_turn())
    # **A DRAWN CHART TAKES ITS HEIGHT FROM THE STRIP**, capped at its natural height and floored at the compact one, so the
    # block (head + chart) is never taller than the strip it flows in.
    var room := _zone_box().y - HudWorkVocab.ZONE_HEAD_HEIGHT - float(HudWorkVocab.ALLOC_BLOCK_SEPARATION)
    chart.custom_minimum_size.y = clampf(room, HudWorkVocab.FOOD_CHART_COMPACT_HEIGHT, chart.custom_minimum_size.y)
    block.add_child(chart)
    return block

## A fresh section-block VBox: the discrete, self-contained unit the Band/City panel arranges (a
## vertical stack when tall, a column-flow when wide). Rows are added into it exactly as they used to
## be added into the flat allocation container — only the parent node changes.
func _make_alloc_block() -> VBoxContainer:
    var block := VBoxContainer.new()
    block.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    block.add_theme_constant_override("separation", HudWorkVocab.ALLOC_BLOCK_SEPARATION)
    return block

## ============================================================================
## Band/City panel ZONES (docs/band_panel_ux_proposal.html §02/§05)
## ----------------------------------------------------------------------------
## The panel hosts three named zones at a FIXED size (see BandCityPanel): `band`
## (who they are + what they do), `work` (the sections of worked sources) and
## `parties`. Each builder below returns a bare VBox of blocks, and the legacy flat host
## (`_build_allocation_panel`, the no-dock ui_preview fallback) simply stacks the
## same three VBoxes — ONE set of builders, never a second layout.
##
## NO ZONE SCROLLS. Each builder returns a column of BLOCKS (rows are blocks, a list is never one block) and the panel places them
## along the dock's long axis: stacked in ONE vertical scroll on a side dock, flowed column-major across the strip in ONE
## horizontal scroll on a bottom dock. `BandCityPanel.zone_size` is the strip a flow column is laid out at.
## ============================================================================

## The interior box a zone's content may fill, in canvas px. The panel answers it from its FIXED
## geometry (`work_zone_size`), so it is a pure function of dock/collapse/window — never of content.
## The fallback keeps the no-dock ui_preview host laying out sensibly.
func _zone_box() -> Vector2:
    if _panel != null:
        var box: Vector2 = _panel.work_zone_size()
        if box.x > 0.0 and box.y > 0.0:
            return box
    return HudWorkVocab.ZONE_FALLBACK_SIZE

## Ask before a destructive bulk action. A `ConfirmationDialog` is a Window — like the section menu,
## it cannot disturb any zone's height. The body names what is SPARED, so "unassign all" never reads
## as "undo everything".
##
## **THIS IS THE PANEL'S ONE CONFIRM PATH** — the settle prompt, the recall prompt, `Unassign all`
## and `Recall all` — so `HudStyle.apply_dialog` lands HERE and all four wear the console's surface
## from one call. The `title` is still set although that treatment draws no title bar: it is the
## Window's NAME, which an unembedded (OS-window) dialog would show, and it costs nothing.
func _confirm_destructive(body: String, ok_text: String, on_confirm: Callable) -> void:
    var dialog := ConfirmationDialog.new()
    dialog.dialog_text = body
    dialog.ok_button_text = ok_text
    dialog.title = HudWorkVocab.CONFIRM_DIALOG_TITLE
    HudStyle.apply_dialog(dialog)
    dialog.confirmed.connect(func() -> void:
        on_confirm.call()
        dialog.queue_free())
    dialog.canceled.connect(func() -> void: dialog.queue_free())
    _host.add_child(dialog)
    dialog.popup_centered()

# ---- zone `band` ------------------------------------------------------------

## **THE BAND ZONE, AS BLOCKS.** Zone `band`: the occupied banner, the leader, the tribe line, the next stage, the vitals,
## the PEOPLE bar (+ its idle card), the food outlook and the roles. The returned column's top-level children ARE the
## blocks, in that order, and nothing is authored into columns: the bottom dock flows them column-major at the strip's
## height (`FlowColumns`) and the side dock stacks them in the page's one scroll. The zone owns no scroll.
## `with_vitals` is false for the legacy flat host, whose Occupants card already renders the very same
## Food/Morale/Position rows in its own `%OccupantDetail` drawer above this.
func build_band_zone(band: Dictionary, with_vitals: bool = true) -> VBoxContainer:
    var col := HudWidgets.make_zone_column()
    col.add_theme_constant_override("separation", HudWorkVocab.ZONE_BLOCK_SEPARATION)
    # THE OCCUPIED BANNER comes first: an enemy unit holds this camp and decides its fate on a clock.
    var occupation := _occupation_of(band)
    if not occupation.is_empty():
        col.add_child(OccupiedBanner.build_banner(occupation, _band_labor.current_turn()))
    # The leader block is first among the band's own blocks (#859).
    if with_vitals:
        for block in _leader_blocks(band):
            col.add_child(block)
        var tribe := _build_tribe_block(band)
        if tribe != null:
            col.add_child(tribe)
        # A band in no tribe shows its own next stage here; a tribe member's belongs to the tribe page.
        if String(band.get(HudTribeVocab.KEY_TRIBE_NAME, "")) == "":
            var toward := TribePage.build_settlement_block(band.get(HudTribeVocab.KEY_SETTLEMENT_PROGRESS, {}))
            if toward != null:
                col.add_child(toward)
        col.add_child(_build_vitals_label(band))
    var people := _build_people_block(band)
    if people != null:
        col.add_child(people)
    var outlook: Control = _build_food_outlook_block(band)
    if outlook != null:
        col.add_child(outlook)
    col.add_child(_build_roles_block(band))
    return col

## **REFRESH THE "PEOPLES WE KNOW" CONTENT** when the `connections` section moves
## (`HudLayer.update_connections`). A frame can change the ties and no population, and the band render
## rides `update_band_alerts` alone, so without this the roster would read a turn stale. Only the head
## and the rows are rebuilt (`ConnectionsRoster.refill`) — the tab's scroll keeps its node and its
## offset, and nothing else in the panel is touched — and the Peoples tab badge is re-pushed. A tie set
## unchanged for the shown band (same rows, same turn) does nothing at all.
func refresh_connections() -> void:
    if _panel != null and not _panel_is_faction and not _group_members().is_empty():
        if _group_peoples_source_of(_group_members()) != _group_peoples_source:
            rerender()
        return
    if _connections_block_band_id == HudConst.NO_BAND_ID:
        return
    var source := _connections_source(_connections_block_band_id)
    if source == _connections_block_source:
        return
    if not is_instance_valid(_connections_block) or _connections_block.is_queued_for_deletion():
        # On the bottom dock the section's rows are blocks of the page's flow (`HudWidgets.add_flow`), so there is no block to
        # refill: the page is redrawn (and keeps its one scroll offset). A frame that left the ties alone never gets here.
        if _panel != null and not _is_aggregate_page():
            rerender()
        return
    ConnectionsRoster.refill(_connections_block, _connections_block_band_id, _band_labor,
        _station_press(), _peoples_diplomacy())
    _connections_block_source = source
    _push_peoples_badge(_connections_block_band_id)

## **THE PEOPLES TAB'S BADGE**: the treaty proposals waiting on this band's answer (hot: the window is one
## turn), else how many ties the band holds, parked ones included; nothing at none.
func _push_peoples_badge(band_id: int) -> void:
    if _panel == null or _is_aggregate_page():
        return
    var treaty := DealingsRoster.treaty_badge(band_id, _band_labor)
    # With a tribe the answers wait on its page, not on one band's.
    if bool(treaty["hot"]) and not _band_labor.has_tribe():
        _panel.set_tab_badge(BandCityPanel.ZONE_PEOPLES, String(treaty["text"]), true)
        return
    _panel.set_tab_badge(BandCityPanel.ZONE_PEOPLES, ConnectionsRoster.badge_text(band_id, _band_labor), false)

## **REFRESH THE TRADE TAB'S TWO LISTS** when `dealings` or `trade_history` moves
## (`HudLayer.update_dealings` / `update_trade_history`). The sections move on a command (an answer
## recapture) as often as on a turn, so a frame can carry them and no population; only `Waiting on an
## answer` and `History` are rebuilt (`TradeZoneController.refill_lists`), the tab's scroll keeps its
## node and offset, and the Trade badge is re-pushed. **The Peoples tab's treaty proposals ride the same
## `dealings` section**, so its block is re-filled too (`refresh_connections`). An answer sheet open on
## a dealing that has since been answered or lapsed is closed -- its Accept would address an id the sim
## no longer holds.
func refresh_dealings() -> void:
    if _compose.has_verb() and _compose.verb_mission() == HudDealingsVocab.COMPOSE_MISSION_DEALING \
            and _band_labor.dealing_by_id(_dealing_sheet_id).is_empty():
        close_verb_form()
        return
    refresh_connections()
    if _trade_block_band_id == HudConst.NO_BAND_ID:
        return
    var source := _trade_source(_trade_block_band_id)
    if source == _trade_block_source:
        return
    if not is_instance_valid(_trade_block) or _trade_block.is_queued_for_deletion():
        if _panel != null and not _is_aggregate_page():
            rerender()
        return
    TradeZoneController.refill_lists(_trade_block, _trade_block_band_id, _band_labor, _dealing_actions(),
        _faction_policy())
    _trade_block_source = source
    _push_trade_badge(_trade_block_band_id)

## A frame that moves the published standing links re-renders the band page: the trade sheet offers
## its propose mode from those rows alone, so the mode must follow the sim's answer.
func refresh_standing_links() -> void:
    if _compose.has_verb() and _compose.verb_mission() == HudComposeVocab.COMPOSE_MISSION_TRADE:
        rerender()

## The Trade tab's badge: what waits on THIS band's answer (hot: the window is one turn), else how many
## trade items it waits on, and nothing at none.
func _push_trade_badge(band_id: int) -> void:
    if _panel == null or _is_aggregate_page():
        return
    var badge := DealingsRoster.badge(band_id, _band_labor)
    _panel.set_tab_badge(BandCityPanel.ZONE_TRADE, String(badge["text"]), bool(badge["hot"]))

func _track_trade_block(block: Control, band: Dictionary) -> void:
    var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
    _trade_block = block
    _trade_block_band_id = band_id
    _trade_block_source = _trade_source(band_id)

## What the Trade tab's two lists are built from: this band's trade rows, its history, the turn (the
## turns left ride the rows, the rows' ages the turn) and the standing gift setting.
func _trade_source(band_id: int) -> Array:
    return [DealingsRoster.trade_rows(band_id, _band_labor), DealingsRoster.road_parties(band_id, _band_labor),
        _band_labor.trade_history_for_band(band_id),
        _band_labor.current_turn(), bool(_faction_policy().get("accept_own_gifts", true))]

## **THE ORB'S "A PEOPLE AWAITS YOUR ANSWER" LANDS HERE**: bring `band_id`'s page forward on the tab the
## answer waits on -- the Trade tab for a trade item, the Peoples tab for a treaty proposal (on a wide
## shell both are sections under the Parties flank).
func focus_dealings(band_id: int) -> void:
    var band := _band_labor.player_band_by_band_id(band_id)
    if band.is_empty() or _panel == null:
        return
    var treaty_only := DealingsRoster.awaiting_count(band_id, _band_labor) == 0 \
        and DealingsRoster.treaty_awaiting_count(band_id, _band_labor) > 0
    # A treaty or warn-off answer waits on the page of the people's tribe or city; a band of a people with no tribe answers on
    # its own Peoples tab.
    if treaty_only and _band_labor.has_tribe():
        _show_group_page_of(band)
        _panel.set_active_tab(BandCityPanel.ZONE_PEOPLES)
        return
    if _is_aggregate_page() or int(_band_labor.panel_band().get("band_id", HudConst.NO_BAND_ID)) != band_id:
        jump_to_band_entity(int(band.get("entity", -1)))
    _panel.set_active_tab(BandCityPanel.ZONE_PARTIES if _panel.is_wide_shell() \
        else (BandCityPanel.ZONE_PEOPLES if treaty_only else BandCityPanel.ZONE_TRADE))

## Bring forward the page the answers for `band` wait on: its own city or tribe's, or -- for a lone band of a people that has a tribe --
## the nearest tribe's or city's, nearest by the hexes between the two bands.
func _show_group_page_of(band: Dictionary) -> void:
    var home := _group_page_owner(band)
    if home.is_empty():
        home = _nearest_grouped_band(band)
    if home.is_empty():
        return
    if TribeRoster.city_id_of(home) != HudTribeVocab.NO_CITY:
        render_city(TribeRoster.city_id_of(home))
    else:
        render_tribe(TribeRoster.tribe_id_of(home))

## The band itself when it is in a city or tribe, else `{}`.
func _group_page_owner(band: Dictionary) -> Dictionary:
    if TribeRoster.city_id_of(band) != HudTribeVocab.NO_CITY or TribeRoster.tribe_id_of(band) != HudTribeVocab.NO_TRIBE:
        return band
    return {}

## The nearest band of ours that is in a city or tribe to `band`, `{}` when there is none.
func _nearest_grouped_band(band: Dictionary) -> Dictionary:
    var best := {}
    var best_distance := -1
    var here := SourceForecast.band_tile(band)
    for other_variant in _band_labor.current_player_bands():
        var other: Dictionary = other_variant
        if _group_page_owner(other).is_empty():
            continue
        var there := SourceForecast.band_tile(other)
        var distance := SourceForecast.hex_distance_wrapped(here.x, here.y, there.x, there.y,
            _band_labor.grid_width(), _band_labor.wrap_horizontal())
        if best_distance < 0 or distance < best_distance:
            best = other
            best_distance = distance
    return best

## The Jump link of a trade party's row: the Parties inspector's own `select_expedition` press.
func _on_trade_party_jump(exp: Dictionary) -> void:
    select_expedition(int(exp.get("entity", -1)), int(exp.get("current_x", -1)),
        int(exp.get("current_y", -1)))

## The three answers the Dealings rows hand back, by `HudDealingsVocab.ANSWER_*`.
func _dealing_actions() -> Dictionary:
    return {
        # The party links a Trade-tab row offers for the trade party it stands for: the Parties row's own
        # Jump and Recall, reused rather than re-implemented.
        DealingsRoster.ACTION_PARTY_JUMP: Callable(self, "_on_trade_party_jump"),
        DealingsRoster.ACTION_PARTY_RECALL: Callable(self, "confirm_recall_expedition"),
        DealingsRoster.ACTION_PARTY_RECALL_VERB: Callable(self, "recall_verb"),
        DealingsRoster.ACTION_PARTY_RECALL_TIP: Callable(self, "recall_tooltip"),
        HudDealingsVocab.ANSWER_ACCEPT: Callable(self, "_on_dealing_accept_pressed"),
        HudDealingsVocab.ANSWER_REFUSE: Callable(self, "_on_dealing_refuse_pressed"),
        HudDealingsVocab.ANSWER_COUNTER: Callable(self, "_on_dealing_counter_pressed"),
        HudDealingsVocab.ANSWER_PLACES: Callable(self, "_on_dealing_places_pressed"),
        HudDealingsVocab.ACTION_ACCEPT_GIFTS: Callable(self, "_emit_accept_own_gifts"),
    }

## Record the roster content just built for `band`, so `refresh_connections` can re-fill it.
func _track_connections_block(block: Control, band: Dictionary) -> void:
    var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
    _connections_block = block
    _connections_block_band_id = band_id
    _connections_block_source = _connections_source(band_id)

## What the block for `band_id` is built from: its ties and the current turn, the turn deciding
## growing against fading.
func _connections_source(band_id: int) -> Array:
    return [_band_labor.current_turn(), _band_labor.connections_for_band(band_id),
        PeoplesDiplomacy.signature(_band_labor, _faction_policy()),
        DealingsRoster.treaty_rows(band_id, _band_labor)]


## **THE LEADER, THEN THE NEXT ONE** (#956): a band with a leader draws `LeaderController`'s block and NEXT LEADER
## row; a band with none (or a foreign one) keeps `_build_leader_block`'s own, plus the other kinds' row (none
## for a foreign band, which carries no banks).
func _leader_blocks(band: Dictionary) -> Array[Control]:
    var out: Array[Control] = []
    if _leaders != null:
        var lines: Array = []
        var tooltip := ""
        var reach := HudFormat.band_leader_reach(band)
        if not reach.is_empty():
            lines.append({"text": reach["line"], "color": HudStyle.WARN if bool(reach["over"]) else HudStyle.INK_DIM})
            tooltip = String(reach["tooltip"])
        out = _leaders.band_blocks(band, lines, tooltip)
    if out.is_empty():
        var block := _build_leader_block(band)
        if block != null:
            out.append(block)
        # A band with no leader still banks toward the other kinds, and a foreign band carries no banks.
        var military := LeaderBlock.build_kinds(LeaderBlock.band_kinds(band, false), "")
        if military != null:
            if block != null:
                FlowColumns.keep_with_next(block)
            out.append(military)
    else:
        FlowColumns.keep_with_next(out[0])
    return out

## **THE LEADER BLOCK** (#859): a `LeaderPortrait` square beside the chief line. A chief reads `Chief
## Orrin`, a council `Elders' council — Orrin speaks` (its portrait wearing the group badge); before a
## leader the portrait is an empty dimmed slot beside the five-source progress bar and its `7 / 10`,
## hovering to the per-source sentence. `null` for a band with neither a leader nor a threshold (a
## foreign cohort), so such a band gets no block at all.
func _build_leader_block(band: Dictionary) -> Control:
    var phrase := HudFormat.band_leader_phrase(band)
    var progress: Dictionary = {} if phrase != "" else HudFormat.band_chief_progress(band)
    if phrase == "" and progress.is_empty():
        return null
    var faction := int(band.get("faction", HudConst.PLAYER_FACTION_ID))
    var council := int(band.get("leader_kind", HudFormat.LEADER_KIND_NONE)) == HudFormat.LEADER_KIND_ELDER_COUNCIL
    var block := HBoxContainer.new()
    block.name = HudWorkVocab.BAND_LEADER_BLOCK_NAME
    block.set_meta(HudWorkVocab.BAND_LEADER_BLOCK_META, true)
    block.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    block.mouse_filter = Control.MOUSE_FILTER_PASS
    block.add_theme_constant_override("separation", HudWorkVocab.BAND_LEADER_BLOCK_SEPARATION)
    block.add_child(LeaderPortrait.make(faction, phrase == "", council,
        String(band.get("leader_name", "")), LeaderPortrait.era_for_band(band)))
    var text := RichTextLabel.new()
    text.name = HudWorkVocab.BAND_LEADER_TEXT_NAME
    text.bbcode_enabled = true
    text.fit_content = true
    text.scroll_active = false
    text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    text.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    text.mouse_filter = Control.MOUSE_FILTER_PASS
    if phrase != "":
        text.text = "[color=#%s]%s[/color]" % [HudStyle.INK.to_html(false), phrase]
        var reach := HudFormat.band_leader_reach(band)
        if not reach.is_empty():
            var reach_ink: Color = HudStyle.WARN if bool(reach["over"]) else HudStyle.INK_DIM
            text.text += "\n[color=#%s]%s[/color]" % [reach_ink.to_html(false), String(reach["line"])]
            block.tooltip_text = String(reach["tooltip"])
            text.tooltip_text = block.tooltip_text
    else:
        text.text = "[color=#%s]%s[/color] %s %s" % [HudStyle.INK_DIM.to_html(false),
            HudFormat.CHIEF_ROW_LABEL, HudFormat.chief_bar_bbcode(progress), String(progress.get("label", ""))]
        # Its tribe's leader helps a band that has no leader of its own.
        var help_line := LeaderBlock.help_line(band.get(HudLeaderVocab.KEY_LEADER_HELP, []))
        if help_line != "":
            text.text += "\n[color=#%s]%s[/color]" % [HudStyle.INK_DIM.to_html(false), help_line]
        block.tooltip_text = String(progress.get("tooltip", ""))
        text.tooltip_text = block.tooltip_text
    block.add_child(text)
    return block

## **THE TRIBE LINE** (#861), directly under the leader block: ONE line, `Tribe <split bar> with
## <partner> · <one short phrase>`, hovering to the rule and what is still missing; or one dim line when
## no band lives with this one. A band with no leader of its own still gets the block (a chiefless band
## has a tribe line too); `null` only when `HudFormat.band_tribe_progress` has nothing to draw (a foreign
## cohort carrying no tribe data). See `HudFormat.band_tribe_progress`.
func _build_tribe_block(band: Dictionary) -> Control:
    var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
    var others: Array = []
    for other in _band_labor.current_player_bands():
        if other is Dictionary and int(other.get("band_id", HudConst.NO_BAND_ID)) != band_id \
                and not bool(other.get("is_expedition", false)):
            others.append(other)
    var view := HudFormat.band_tribe_progress(band, others, _band_labor.connections())
    var join_line := HudFormat.city_join_line(band)
    if view.is_empty() and join_line == "":
        return null
    var block := VBoxContainer.new()
    block.name = HudWorkVocab.BAND_TRIBE_BLOCK_NAME
    block.set_meta(HudWorkVocab.BAND_TRIBE_BLOCK_META, true)
    block.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    block.mouse_filter = Control.MOUSE_FILTER_PASS
    if join_line != "":
        # **THE JOIN CLOCK** (#865): a band that is not a ward but could be one counts down to joining; the same
        # sentence the orb's offer carries. Moving the band is the only way to say no.
        var join := Label.new()
        join.text = join_line
        join.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        join.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        join.add_theme_color_override("font_color", HudStyle.WARN)
        join.set_meta(HudTribeVocab.JOIN_BAND_LINE_META, join_line)
        block.add_child(join)
        if view.is_empty():
            return block
    var line := RichTextLabel.new()
    line.name = HudWorkVocab.BAND_TRIBE_LINE_NAME
    line.set_meta(HudWorkVocab.BAND_TRIBE_LINE_META, true)
    line.bbcode_enabled = true
    line.fit_content = true
    line.scroll_active = false
    line.autowrap_mode = TextServer.AUTOWRAP_OFF
    line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    line.mouse_filter = Control.MOUSE_FILTER_STOP
    line.text = String(view.get("line", ""))
    line.tooltip_text = String(view.get("tooltip", ""))
    block.add_child(line)
    return block

## The vitals readout — Food, Fodder, Morale and Growth, of which Food / Morale / Growth carry the
## click-to-expand disclosures (Fodder is a plain row, and there is no Output row: productivity reads
## on the WORK zone's head). Which of the optional rows appear is the producer's
## call — see `BandDetailLines.unit_summary_lines` and the `compact` note below. A
## FRESH RichTextLabel each render, so its `meta_clicked` is wired here (bound to ITSELF as the
## popover's anchor). The tint context is likewise fresh per render: it is built here, filled by
## `BandDetailLines.unit_summary_lines` as it emits the rows, and handed straight to the formatter.
func _build_vitals_label(band: Dictionary) -> RichTextLabel:
    var detail_label := RichTextLabel.new()
    detail_label.bbcode_enabled = true
    detail_label.fit_content = true
    detail_label.scroll_active = false
    detail_label.autowrap_mode = TextServer.AUTOWRAP_WORD
    detail_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _disclosures.wire_label(detail_label)
    var ctx := DetailFormat.Context.new()
    # No Position row: the coordinates are IDENTITY and the panel HEADER states them
    # (`_panel_position_label`), so a vitals row would be a second telling — and one this zone pays
    # for in height. The drawer host keeps it (it has no header and renders foreign bands).
    var vitals_lines := _banddetail.unit_summary_lines(band, _selectioncard.selected_terrain_label(), ctx,
        false, {},
        _band_labor.terrain_rating_at(int(band.get("current_x", -1)), int(band.get("current_y", -1))))
    detail_label.set_meta(HudWorkVocab.BAND_VITALS_LABEL_META, true)
    detail_label.text = DetailFormat.detail_bbcode(vitals_lines, ctx)
    # **A ROW'S HOVER SHOWS OVER THAT ROW ALONE** (`DetailFormat.wire_row_hovers`).
    DetailFormat.wire_row_hovers(detail_label, ctx)
    return detail_label

## "PEOPLE" — who the band IS and what they are doing: ONE stacked bar, children | working | idle |
## elders, with its key and the dependency count. Returns null when the snapshot carries no age
## structure at all, so the block is OMITTED rather than rendered from a fabricated split.
##
## **`idle` IS `HudBandLaborState.people_idle`, `working` IS `working_age − idle`**, so the four
## segments sum to `size` and the bar, the idle card, the faction page and the orb's alert all read one
## number. The working segment's tooltip carries the breakdown the old Workforce bar drew. A party's
## members are not in `working_age` (the sim takes them out on launch), so they are a header clause.
func _build_people_block(band: Dictionary) -> VBoxContainer:
    # **THE WIRE CARRIES WHOLE PEOPLE, AND THIS PANEL RENDERS THEM.** The sim rounds the brackets ONCE
    # and publishes `children` + `working_age` + `elders == size`; nothing here re-decides a fraction.
    var children := int(band.get("children", 0))
    var elders := int(band.get("elders", 0))
    # The band's own head count is the header total — it IS the sum, by the sim's construction.
    var total := int(band.get("size", 0))
    if total <= 0:
        return null
    var split := _band_labor.people_split(band)
    var working := int(split["working"])
    var idle := int(split["idle"])
    var segments := HudWidgets.people_segments(children, working, idle, elders,
        _band_labor.working_breakdown(band), HudWorkVocab.IDLE_CARD_REASON_BAND)
    var away_workers := _band_labor.band_party_workers(band)
    var block := HudWidgets.make_zone_block()
    # The cohesion ceiling beside the head-count: amber once the band holds more than it can hold together.
    var ceiling := int(band.get("cohesion_ceiling", 0))
    var over_ceiling := ceiling > 0 and int(band.get("cohesion_headcount", 0)) > ceiling
    block.add_child(HudWidgets.zone_head(HudWorkVocab.ZONE_HEADER_PEOPLE,
        HudWidgets.people_head_readout(total, away_workers), null, HudStyle.INK_DIM,
        HudWorkVocab.PEOPLE_AWAY_TOOLTIP_FORMAT % away_workers if away_workers > 0 else "", "",
        HudWorkVocab.PEOPLE_HOLDS_FORMAT % ceiling if ceiling > 0 else "",
        HudStyle.WARN if over_ceiling else HudStyle.INK_DIM,
        HudWorkVocab.PEOPLE_HOLDS_TOOLTIP_FORMAT % ceiling if ceiling > 0 else ""))
    block.add_child(HudWidgets.build_composition_bar(segments))
    block.add_child(HudWidgets.build_composition_key(segments,
        _build_dependency_chip(children, int(band.get("working_age", 0)), elders)))
    var heart := _build_heart_rows(band)
    if heart != null:
        block.add_child(heart)
    var wounds := _build_wounds_row(band)
    if wounds != null:
        block.add_child(wounds)
    var battle_loss := _build_battle_loss_row(band)
    if battle_loss != null:
        block.add_child(battle_loss)
    if idle > 0:
        block.add_child(HudWidgets.build_idle_card(HudWorkVocab.IDLE_CARD_NUMBER_FORMAT % idle,
            HudWorkVocab.IDLE_CARD_REASON_BAND))
    return block

## **THE BAND'S STANDING TOWARD ITS PEOPLE'S HEART** (issue #284, `docs/plan_band_fission.md`
## §Independence) — at most two lines under the PEOPLE key, every figure the sim's own reading:
##   • in the heart, tie draining — `Bond ▰▰▰▱▱ · last seen N turns ago`, ink.
##   • cut off — `Out of touch · last seen N turns ago` (or `never seen`), WARN amber.
##   • cut off with grievance — a second amber line, `Drifting away — grievance X / Y`, the threshold
##     the sim's own `independence_grievance_threshold` echo.
## **Null for a lone heart** (`heart_bond >= HEART_BOND_FULL` and not cut off — nothing to watch) **and
## for a band with no reading** (not cut off and a zero bond: an unjudged band or a party publishes
## `false / 0 / -1`, a foreign redacted row `false / 0 / 0`; a heart member always holds a live tie, so
## the gate keys on the bond — drawing either as a zero Bond would claim a tie is gone).
func _build_heart_rows(band: Dictionary) -> VBoxContainer:
    var cut_off := bool(band.get("cut_off", false))
    var bond := float(band.get("heart_bond", 0.0))
    var last := int(band.get("heart_last_contact_turn", HudWorkVocab.HEART_NO_CONTACT))
    if not cut_off and (bond <= HudWorkVocab.HEART_BOND_NONE or bond >= HudWorkVocab.HEART_BOND_FULL):
        return null
    var threshold := float(band.get("independence_grievance_threshold", 0.0))
    var tooltip := HudWorkVocab.HEART_TOOLTIP_FORMAT % threshold
    var rows := VBoxContainer.new()
    rows.add_theme_constant_override("separation", 0)
    var seen := _heart_last_seen_text(last)
    if cut_off:
        rows.add_child(_heart_row_label(HudWorkVocab.HEART_OUT_OF_TOUCH_TEXT
            + HudWorkVocab.HEART_SEGMENT_SEPARATOR + seen, HudStyle.WARN, tooltip))
        var grievance := float(band.get("grievance", 0.0))
        if grievance > 0.0:
            rows.add_child(_heart_row_label(
                HudWorkVocab.HEART_DRIFTING_FORMAT % [grievance, threshold], HudStyle.WARN, tooltip))
    else:
        var meter := HudFormat.meter_bar(bond * HudWorkVocab.HEART_BOND_METER_SCALE,
            HudWorkVocab.HEART_BOND_METER_CELLS)
        rows.add_child(_heart_row_label(HudWorkVocab.HEART_BOND_FORMAT % meter
            + HudWorkVocab.HEART_SEGMENT_SEPARATOR + seen, HudStyle.INK_DIM, tooltip))
    return rows

## Whether the band's last camp battle is still this turn's: it has one and `BattleController` still holds it.
func _last_battle_held(band: Dictionary) -> bool:
    return MilitiaCard.has_last_battle(band) and _battle_holds.is_valid() \
        and bool(_battle_holds.call(MilitiaCard.last_battle_id(band)))

func set_battle_holds_provider(provider: Callable) -> void:
    _battle_holds = provider

## **THE CAMP'S LOSS IN WORK** (#975): ONE amber line under the PEOPLE key while the battle is held, the band's whole count of dead
## (the battle panel's "yours" cost line) -- fewer hands at work that turn. Null when nothing fell or the turn has moved on.
func _build_battle_loss_row(band: Dictionary) -> Label:
    var killed := MilitiaCard.last_battle_killed(band)
    if killed <= 0 or not _last_battle_held(band):
        return null
    var stamp := HudBattleVocab.turn_stamp(MilitiaCard.last_battle_turn(band))
    var band_name := HudFormat.band_name(band)
    var text := HudBattleVocab.PEOPLE_LOSS_ONE_FORMAT % [band_name, stamp] if killed == 1 \
        else HudBattleVocab.PEOPLE_LOSS_FORMAT % [killed, band_name, stamp]
    var row := _heart_row_label(text, HudStyle.WARN, HudBattleVocab.PEOPLE_LOSS_TOOLTIP)
    row.name = HudBattleVocab.PEOPLE_LOSS_NODE
    return row

## **THE BAND'S WOUNDED** (`docs/plan_battles.md`, "Scouts and wounds"): ONE amber line under the PEOPLE key, the
## wire's three counts with a short phrase each. Null when all three are 0 (nothing to say).
func _build_wounds_row(band: Dictionary) -> Label:
    var wounded := int(band.get(HudWorkVocab.BAND_WOUNDED_KEY, 0))
    var unfit := int(band.get(HudWorkVocab.BAND_UNFIT_KEY, 0))
    var unable := int(band.get(HudWorkVocab.BAND_UNABLE_KEY, 0))
    if wounded <= 0 and unfit <= 0 and unable <= 0:
        return null
    var row := _heart_row_label(HudWorkVocab.WOUNDS_ROW_FORMAT % [wounded, unfit, unable], HudStyle.WARN,
        HudWorkVocab.WOUNDS_ROW_TOOLTIP)
    row.name = HudWorkVocab.WOUNDS_ROW_NODE
    return row

## "last seen N turns ago" against the current turn, or `never seen` for `HEART_NO_CONTACT`.
func _heart_last_seen_text(last_contact_turn: int) -> String:
    if last_contact_turn == HudWorkVocab.HEART_NO_CONTACT:
        return HudWorkVocab.HEART_NEVER_SEEN_TEXT
    var ago := HudConnectionsVocab.age_of(last_contact_turn, _band_labor.current_turn())
    if ago <= 0:
        return HudWorkVocab.HEART_LAST_SEEN_NOW_TEXT
    if ago == HudWorkVocab.HEART_LAST_SEEN_SINGULAR:
        return HudWorkVocab.HEART_LAST_SEEN_ONE_TEXT
    return HudWorkVocab.HEART_LAST_SEEN_FORMAT % ago

## One heart line, at the PEOPLE key's type size, carrying the block's one-sentence tooltip.
func _heart_row_label(text: String, ink: Color, tooltip: String) -> Label:
    var label := Label.new()
    label.text = text
    label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    label.add_theme_font_size_override("font_size", HudWorkVocab.COMPOSITION_KEY_FONT_SIZE)
    label.add_theme_color_override("font_color", ink)
    HudWidgets.set_label_tooltip(label, tooltip)
    return label

## The dependency ratio chip: dependents (children + elders) per 100 working-age adults, WARN-tinted
## once the band carries more mouths than hands. Null when there is no working-age cohort to divide by.
func _build_dependency_chip(children: int, working: int, elders: int) -> Control:
    if working <= 0:
        return null
    var dependents := children + elders
    var per_hundred := HudFormat.dependency_per_hundred(dependents, working)
    var chip := Label.new()
    chip.text = HudWorkVocab.PEOPLE_DEPENDENCY_FORMAT % dependents
    chip.add_theme_font_size_override("font_size", HudWorkVocab.COMPOSITION_KEY_FONT_SIZE)
    chip.add_theme_color_override("font_color",
        HudStyle.WARN if per_hundred > HudWorkVocab.PEOPLE_DEPENDENCY_HEAVY else HudStyle.INK_FAINT)
    HudWidgets.set_label_tooltip(chip, HudFormat.dependency_tooltip(dependents, working))
    chip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    chip.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
    return chip

## The ROLES block: the homeward lines and the two standing-role CARDS (Scout, Militia). It is what the
## Workforce block kept when its bar and head moved into the one People bar. It has no head of its own.
##
## **THE ROLE CARDS ALWAYS CARRY THEIR DESCRIPTIONS.** A `compact_cards` flag used to drop the hint
## line to a tooltip in a short box, and it is gone rather than left unused: the page scrolls as one, so
## there is nothing to buy by deleting the one line that says what a standing role IS.
func _build_roles_block(band: Dictionary) -> VBoxContainer:
    var idle := _band_labor.effective_idle(band)
    var scout_eff := _band_labor.effective_role_workers(band, HudConst.LABOR_KIND_SCOUT)
    var block := HudWidgets.make_zone_block()
    # **WHO IS WALKING HOME, WITH WHAT, AND WHEN THEY ARE BACK** (#706) — the working segment's tooltip
    # counts them as `Walking home`. The spoil line wears the Food line's `Spoiled` amber.
    for line in HudWorkVocab.homeward_lines(band):
        block.add_child(_build_homeward_line(line, HudStyle.INK_DIM))
    var homeward_spoils := HudWorkVocab.homeward_spoils_line(band)
    if homeward_spoils != "":
        block.add_child(_build_homeward_line(homeward_spoils, HudStyle.WARN))
    # The FOUR standing roles as CARDS — a bordered card reads as "a standing role", not as one more
    # worked source in a list (the complaint the card treatment fixes).
    #
    # **TWO ROWS OF TWO, NOT ONE ROW OF FOUR.** A card's own controls (a stepper, and on the scouting
    # pair a kit picker) do not survive being quartered: at the narrow shell's 354px a four-abreast
    # row gives each card ~82px, which clips the kit face and the role name alike. The pairing is
    # the split the roles already have — the two EXPEDITIONARY roles above, the two KEEPING roles
    # below — so the second row reads as its own family rather than as an overflow of the first.
    # A role card's `+` gates on the hands the player can still ORDER, not on the idle count (sim-staffed
    # crews never block a player-set one — `HudBandLaborState.orderable_hands`).
    var orderable := _band_labor.orderable_hands(band)
    var scout_row := _build_role_card_row()
    # **THE SCOUT CARD STATES A RANGE** (#875): its line is the status of what the sim staffed for it, amber
    # while the reach falls short of the ask.
    var scout_status := HudWorkVocab.scouting_line(_band_labor.scouting_state(band))
    var scout_hint := String(scout_status["text"])
    if HudBandLaborState.in_tribe(band):
        var ward := TribeRoster.is_ward(band)
        var range_line := HudWorkVocab.SCOUT_CITY_LINE if ward else HudWorkVocab.SCOUT_TRIBE_LINE
        var range_line_format := HudWorkVocab.SCOUT_CITY_LINE_FORMAT if ward else HudWorkVocab.SCOUT_TRIBE_LINE_FORMAT
        scout_hint = range_line if scout_hint == "" else range_line_format % scout_hint
    scout_row.add_child(_build_role_card(band, HudWorkVocab.SCOUT_CARD_TITLE, scout_hint,
        HudConst.LABOR_KIND_SCOUT, scout_eff, orderable, false, bool(scout_status["short"])))
    scout_row.add_child(_build_militia_card(band))
    block.add_child(scout_row)
    return block

## One line of the WORKFORCE zone's homeward readout — the party line's quiet treatment (small type,
## ellipsis + hover), carrying its own text as `HOMEWARD_LINE_META` for the harness.
func _build_homeward_line(text: String, ink: Color) -> Label:
    var label := Label.new()
    label.text = text
    label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
    label.add_theme_color_override("font_color", ink)
    label.add_theme_font_size_override("font_size", HudWorkVocab.ALLOC_SECTION_FONT_SIZE)
    HudWidgets.set_label_tooltip(label, text)
    label.set_meta(HudWorkVocab.HOMEWARD_LINE_META, text)
    label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    return label

## One ROW of the role-card grid — the shared chrome, so the two rows cannot drift apart in spacing
## or in how they claim the zone's width.
func _build_role_card_row() -> HBoxContainer:
    var row := HBoxContainer.new()
    row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    row.add_theme_constant_override("separation", HudWorkVocab.ROLE_CARD_SEPARATION)
    return row

## **HOW THIS BAND SPLITS A KEEPING POOL IT CANNOT STRETCH** (`docs/plan_standing_upkeep.md` §2.5) —
## a two-way pick under the keeping cards, `spread` or `priority`, emitting `upkeep_mode`.
##
## **IT RENDERS ONLY WHERE THERE IS SOMETHING TO FUND**, i.e. where either web demands work this
## turn. A band holding nothing on either ladder has no split to choose, and offering the control
## there would read as a setting the player had forgotten to make.
##
## **BOTH MODES ARE ALWAYS PRESSABLE, INCLUDING THE ONE ALREADY ACTIVE.** The active mode is drawn
## `primary` and the other `ghost`, the work-board filter chip's treatment — a disabled active mode
## would leave the player unable to tell "this is selected" from "this is unavailable" on a control
## whose whole content is two words.
##
## **THE LINE BENEATH STATES THE POOL'S OWN ARITHMETIC, in both directions.** When the pools cover
## everything it says so; when they do not it names the shortfall against the demand, so the mode
## reads as an answer to a live question. Both figures are summed from the wire's per-source fields
## and neither is derived from the other (`upkeep_pool_state`).
func _build_upkeep_mode_row(band: Dictionary, road_pool: Dictionary) -> VBoxContainer:
    # **ONLY THE ROAD BILL IS SPLIT NOW** (`docs/plan_site_crews.md` §2.4). A patch, a herd and a
    # working are kept by their own crews, so the one pool whose hands are spread across several
    # holdings is `roadwork`, and the pick renders only where the band owes it anything.
    var demand := float(road_pool.get("demand", SourceForecast.NO_UPKEEP_DEMAND))
    if demand < SourceForecast.UPKEEP_WORK_MIN:
        return null
    var block := HudWidgets.make_zone_block()
    block.set_meta(UPKEEP_MODE_BLOCK_META, true)
    var mode := _band_labor.upkeep_fund_mode(band)
    # **THE ROW IS THE TWO BUTTONS AND NOTHING ELSE.** It was a `Short of keepers` head over the pair
    # over an arithmetic line; the head went first (a label over a control whose whole content is two
    # words), and the line went with the per-web marks — it SUMMED both webs, so it could not name the
    # one that was short, and its covered form announced that nothing was wrong in a noun no control in
    # the game uses. Each pool card carries its own shortfall now, on its own hover.
    #
    # **IT IS A QUIET LINE UNDER THE ROAD CREW ROW**, in that row's line-two indent and the quiet type,
    # so it reads as the pool's own setting rather than as a section-level control.
    var margin := MarginContainer.new()
    margin.add_theme_constant_override("margin_left", HudWorkVocab.WORK_ROW_ACCOUNTS_INDENT)
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", HudWorkVocab.ROLE_CARD_SEPARATION)
    row.alignment = BoxContainer.ALIGNMENT_BEGIN
    row.add_child(_build_upkeep_mode_button(band, HudConst.UPKEEP_FUND_MODE_SPREAD,
        HudWorkVocab.UPKEEP_MODE_SPREAD_LABEL, HudWorkVocab.UPKEEP_MODE_SPREAD_HINT, mode))
    row.add_child(_build_upkeep_mode_button(band, HudConst.UPKEEP_FUND_MODE_PRIORITY,
        HudWorkVocab.UPKEEP_MODE_PRIORITY_LABEL, HudWorkVocab.UPKEEP_MODE_PRIORITY_HINT, mode))
    margin.add_child(row)
    block.add_child(margin)
    block.custom_minimum_size = Vector2(0.0, HudWorkVocab.UPKEEP_MODE_ROW_HEIGHT)
    return block

## One mode's button. The press emits unconditionally — including on the active mode — because the
## command is idempotent and a press that silently did nothing is indistinguishable from a broken one.
func _build_upkeep_mode_button(band: Dictionary, mode: String, label: String, hint: String,
        active_mode: String) -> Button:
    var button := Button.new()
    button.text = label
    button.focus_mode = Control.FOCUS_NONE
    button.set_meta(UPKEEP_MODE_BUTTON_META, mode)
    # **CONTENT WIDTH, NOT HALF THE BLOCK.** The pair shares its row with the shortfall line now
    # (§4.7), so a button that expanded would take the width that line has to state a number in.
    button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
    HudStyle.apply_button(button, "primary" if mode == active_mode else "ghost")
    HudWidgets.compact(button, HudWorkVocab.ALLOC_SECTION_FONT_SIZE, HudWorkVocab.WORK_CHIP_PADDING_V)
    button.tooltip_text = hint
    button.pressed.connect(func() -> void: _emit_upkeep_mode(band, mode))
    return button

## The fund-mode block and its two buttons (value = the mode each sends) as `Control` metas — the
## harnesses assert this control by ABSENCE as well as by presence, a band with nothing to keep
## rendering no row at all. **`UPKEEP_MODE_NOTE_META` retired with the arithmetic line it tagged.**
const UPKEEP_MODE_BLOCK_META := "upkeep_mode_block"
const UPKEEP_MODE_BUTTON_META := "upkeep_mode_button"

## …and whether a POOL CARD is flying its `⚠`. The mark is a Label beside the title and the reasons are
## on a `tooltip_text`, neither of which a harness can assert without re-spelling the vocabulary; this is
## the card's own answer to *is anything wrong with this pool*, so the claim is made against what the
## builder DECIDED rather than against a substring of what it drew.
##
## **IT MEANS "THE `⚠` IS FLYING", WHICH IS A WORK SHORTFALL ALONE** (issue #716). A tool shortfall
## on a pool that covers its work flies the info mark instead and leaves this `false`; the tool reason
## is on its own meta (`HudWorkVocab.POOL_CARD_TOOL_SHORT_META`), whichever mark it rides under.
const POOL_CARD_SHORT_META := "pool_card_short"

## Emit the band's fund-mode pick. Its own signal rather than a Callable into HudLayer, for
## `cancel_order_requested`'s reason: this controller is its only emitter, and the band is named by
## its DURABLE `band_id` — never its ECS entity bits, which a rollback renumbers.
func _emit_upkeep_mode(band: Dictionary, mode: String) -> void:
    emit_signal("upkeep_mode_requested", {
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "band_id": int(band.get("band_id", HudConst.NO_BAND_ID)),
        "mode": mode,
    })

## Predators Phase 4 — the Warrior card's pack alert, from the sim's two per-cohort answers: `pack_closing`
## (a sighted pack has set off for THIS camp) and `packs_in_sight` (sighted packs within pursuit range of it).
## Returns the hint text, or "" when no pack is in sight. Nothing is derived client-side.
func _band_pack_alert_text(band: Dictionary, on_guard: int) -> String:
    if bool(band.get("pack_closing", false)):
        return HudWorkVocab.WARRIOR_PACK_CLOSING_FORMAT % on_guard
    var packs := int(band.get("packs_in_sight", 0))
    if packs <= 0:
        return ""
    if packs == 1:
        return HudWorkVocab.WARRIOR_PACKS_IN_SIGHT_ONE_FORMAT % on_guard
    return HudWorkVocab.WARRIOR_PACKS_IN_SIGHT_MANY_FORMAT % [packs, on_guard]

## One standing-role card, top to bottom: **name · the −/+ STEPPER · the KIT PICKER · its gear line ·
## the role's description.** Same `assign_labor` emit and same idle gating the role rows used to carry.
## `alert` (Predators Phase 3) tints the description crimson — the Warrior card wears it when a
## pack is in sight, so the live pack warning reads as danger, not routine
## guidance.
##
## **THE CONTROLS LEAD AND THE PROSE TRAILS.** A card is read every turn and acted on with two
## controls; the description is what a player reads ONCE, to learn what the role is. Putting the
## sentence between the title and the controls made the two cards' steppers sit at different heights
## (Scout's description wraps to three lines, Warrior's to two), so the pair read as ragged and the
## thing a player actually presses moved with the length of a string. Stepper first also puts both
## cards' steppers on one line as a side effect of the ordering rather than of any alignment code.
##
## **THE KIT ROW IS THE COMPOSE SHEETS' OWN CONTROL** (`KitRoster.build_kit_row`), mounted here for
## the reason it is mounted there: a kit describes the crew, so it sits with the crew and above every
## number it moves. Two differences, both forced by the card rather than chosen — it passes NO field
## key (the card is already headed `Scout`, and ~175px cannot spend 64 of them on a third word), and
## its hint is the band-wide role's own (`KitRoster.role_hint`), because the carry-axis wording under
## a compose sheet says nothing about a vantage.
##
## **THE GEAR LINE IS THE PICKER'S HELP TEXT, so nothing may come between them.** It states what the
## SELECTED kit buys (`2-tile sight per vantage · Wayfinding 100`) and changes when the picker
## changes; `build_kit_row` returns the pair as ONE block, which is what makes that adjacency
## structural rather than a convention this function has to remember.
##
## **THIS BUILDER IS THE WORKFORCE ZONE'S ALONE** (`docs/plan_standing_upkeep.md` §4.7): Scout and
## Warrior are the only two cards with a kit picker, a gear line and prose. A site's keeping and its
## build are staffed on the site's own row (`docs/plan_site_crews.md`, `docs/plan_labor_at_scale.md`),
## so no other standing role is built here.
func _build_role_card(band: Dictionary, role_name: String, hint: String, kind: String, effective: Dictionary, idle: int, alert: bool = false, hint_warn: bool = false) -> PanelContainer:
    # **THE COUNT THE CARD STEPS**: a head count, except on Scout where it is the range in tiles.
    var is_scout := kind == HudConst.LABOR_KIND_SCOUT
    var workers := int(effective.get("range", 0)) if is_scout else int(effective.get("workers", 0))
    var pending := bool(effective.get("pending", false))
    var card := PanelContainer.new()
    card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    # **BOTH CARDS DRAW TO THE HEIGHT OF THE TALLER ONE, and NOTHING WAS EVER SHRINKING THEM.** The
    # `HBoxContainer` above stretches a child to the row height wherever the child asks to FILL its
    # cross axis, and `SIZE_FILL` is `Control`'s own default, which `PanelContainer` does not override
    # (measured, not assumed) — so the card RECTS were level before this ordering and are level after.
    # What read as ragged was the CONTENT: with the description second, the Scout's three-line wrap
    # pushed its picker, gear line and stepper 17px below the Warrior's and left dead space under the
    # Warrior's stepper. **It is written down rather than inherited** because it is load-bearing here
    # and free everywhere else — the descriptions and the kit names both wrap, so the alternative is a
    # hardcoded minimum height that would be wrong the next time either string changes.
    # `band_panel_preview._assert_role_cards_are_level` is the guard, sabotage-verified against
    # `SIZE_SHRINK_BEGIN` (Warrior 176px against Scout's 193px).
    card.size_flags_vertical = Control.SIZE_FILL
    card.add_theme_stylebox_override("panel", HudStyle.role_card_stylebox())
    # The description also rides the tooltip, so a long or a newly-alerting one is readable on hover
    # whatever it wraps to.
    card.tooltip_text = hint
    var col := VBoxContainer.new()
    col.add_theme_constant_override("separation", HudWorkVocab.ROLE_CARD_SEPARATION)
    card.add_child(col)
    var title := Label.new()
    title.text = role_name
    title.add_theme_font_size_override("font_size", HudWorkVocab.ROLE_CARD_NAME_FONT_SIZE)
    title.add_theme_color_override("font_color", HudStyle.WARN if pending else HudStyle.INK)
    col.add_child(title)
    # **A ROLE WITH NO PICKER NAMES NO KIT, and that is not the same as naming the default.** A role
    # that mounts no picker has no default kit on the wire for its job — so a resolved id here would be
    # measured against the HUNT job's default, `_kit_token` would find them unequal and every
    # `assign_labor … <role> <n>` would carry a `kit` tail the player never chose. `NO_KIT_ID` omits the
    # token and leaves the sim to resolve its own default, which is the honest statement of what this
    # card knows.
    var kit_id := _role_kit_id(band, kind) if _role_states_a_kit(kind) else KitRoster.NO_KIT_ID
    var commanded_kit_id := _role_kit_id(band, kind) if _role_states_a_kit(kind) \
        else KitRoster.NO_KIT_ID
    var stepper := HBoxContainer.new()
    stepper.alignment = BoxContainer.ALIGNMENT_CENTER
    stepper.add_theme_constant_override("separation", HudWorkVocab.WORKER_STEPPER_SEPARATION)
    var range_value: Label = null
    if is_scout and HudBandLaborState.in_tribe(band):
        # **A MEMBER'S SCOUTING RANGE IS THE TRIBE'S AND IS READ-ONLY HERE** - it is stated on the tribe's page
        # (`TribePage`), whose stepper emits `tribe_scout_requested` through `_emit_tribe_scout`.
        range_value = Label.new()
        range_value.text = (HudTribeVocab.CITY_SCOUT_READONLY_FORMAT if TribeRoster.is_ward(band)
            else HudTribeVocab.SCOUT_READONLY_FORMAT) % workers
        range_value.add_theme_color_override("font_color", HudStyle.INK if workers > 0 else HudStyle.INK_FAINT)
        range_value.set_meta(HudTribeVocab.SCOUT_READONLY_META, workers)
        range_value.set_meta(HudWorkVocab.SCOUT_RANGE_VALUE_META, true)
        stepper.add_child(range_value)
    elif is_scout:
        range_value = HudWidgets.add_range_stepper(stepper, workers, HudBandLaborState.scouting_range_max(band),
            func(n: int) -> void:
                _emit_assign_labor(
                    band, kind, n, -1, -1, "", SourceForecast.DEFAULT_HARVEST_FLOOR,
                    "", SourceForecast.IMPROVEMENT_NONE, commanded_kit_id))
    else:
        HudWidgets.add_stepper_controls(stepper, workers, idle > 0,
        # A BAND-WIDE ROLE (scout / warrior) works no source, so it has no escapement floor to set.
        # The sim ignores the token on those branches; the default is the honest thing to send.
        # **THE KIT RIDES THE PRESS**: `_kit_token` omits it when it equals the job default, so a
        # player who never touched the picker emits the byte-identical line they always did.
        func(n: int) -> void: _emit_assign_labor(
            band, kind, n, -1, -1, "", SourceForecast.DEFAULT_HARVEST_FLOOR,
            "", SourceForecast.IMPROVEMENT_NONE, commanded_kit_id),
        false, {}, HudWorkVocab.STEPPER_NO_IDLE_REASON)
    col.add_child(stepper)
    # **ONLY SCOUT MOUNTS A KIT PICKER** (`KIT_PICKER_ROLES`). The keeping roles this
    # card used to carry are retired (`docs/plan_site_crews.md`): a site's keeping tools follow from
    # its own rung and are settled sim-side, so there is no per-band keeping kit to choose.
    if kind in KIT_PICKER_ROLES:
        var kit_row := KitRoster.build_kit_row(_band_labor.kits(), kind, kit_id,
            _band_labor.default_kit_id(kind), band,
            func(picked: String) -> void: _on_role_kit_picked(band, kind, picked, workers),
            {}, "", ROLE_CARD_KIT_KEY_TEXT, true, KitRoster.KIT_CREW_UNCOMPOSED, {}, not is_scout)
        if kit_row != null:
            col.add_child(kit_row)
        if is_scout:
            # **THE SCOUT CARD'S DETAIL RIDES THE `+N tiles` TOOLTIP.**
            var range_tip := HudWorkVocab.scouting_tooltip(
                _band_labor.scouting_state(band), int(band.get("watched_radius", 0)),
                int(band.get("predators_kept_off", 0)))
            if HudBandLaborState.in_tribe(band):
                var tip_head := HudWorkVocab.SCOUT_CITY_TOOLTIP_FORMAT % TribeRoster.city_title(String(band.get(HudTribeVocab.KEY_CITY_NAME, ""))) \
                    if TribeRoster.is_ward(band) \
                    else HudWorkVocab.SCOUT_TRIBE_TOOLTIP_FORMAT % String(band.get("tribe_name", ""))
                range_tip = tip_head + "\n" + range_tip
            HudWidgets.set_label_tooltip(range_value, range_tip)
    # A scout card at range +0 states nothing below its controls; every other card keeps its line.
    if hint != "" or not is_scout:
        var hint_label := HudWidgets.alloc_hint_label(hint)
        if alert:
            hint_label.add_theme_color_override("font_color", HudStyle.THREAT_ACCENT)
        elif hint_warn:
            hint_label.add_theme_color_override("font_color", HudStyle.WARN)
        hint_label.custom_minimum_size = Vector2(0.0, HudWorkVocab.ROLE_CARD_HINT_HEIGHT)
        col.add_child(hint_label)
    return card

## **THE MILITIA CARD** (`docs/plan_battles.md`, "Governments raise soldiers"): a band has no soldiers, only its militia.
## Title row (`Militia` and an ⓘ holding the description, and from the turn after a fight the last fight's losses) · the
## stepper, whose number is the setting ALONE and can be TYPED (Enter or leaving the field commits, clamped to the working-age
## cap; one `militia_requested` either way) · the answer bar (who can answer, then an amber hatched share who cannot, with
## `N ready` in amber only when short) · the FIGHT CHIP while the battle is held · the militia's skill · one line naming who
## levies soldiers from the band · `War party…` for a band in no tribe. The count is the band's own setting
## (`warrior_settings militia=<n>`); the cohort carries the answer back.
func _build_militia_card(band: Dictionary) -> PanelContainer:
    var card := PanelContainer.new()
    card.name = "MilitiaCard"
    card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    card.size_flags_vertical = Control.SIZE_FILL
    card.add_theme_stylebox_override("panel", HudStyle.role_card_stylebox())
    var held := _last_battle_held(band)
    var col := VBoxContainer.new()
    col.add_theme_constant_override("separation", HudWorkVocab.ROLE_CARD_SEPARATION)
    card.add_child(col)
    col.add_child(_build_militia_title_row(MilitiaCard.info_tooltip(band, held)))
    var count := MilitiaCard.militia_of(band)
    var cap := MilitiaCard.working_age_of(band)
    var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
    var faction := int(band.get("faction", HudConst.PLAYER_FACTION_ID))
    var set_militia := func(n: int) -> void:
        militia_requested.emit({"faction": faction, "band_id": band_id, "militia": clampi(n, 0, cap)})
    var stepper := HBoxContainer.new()
    stepper.name = "MilitiaStepper"
    stepper.alignment = BoxContainer.ALIGNMENT_CENTER
    stepper.add_theme_constant_override("separation", HudWorkVocab.WORKER_STEPPER_SEPARATION)
    var value_label := HudWidgets.add_stepper_controls(stepper, count, count < cap, set_militia, false, {},
        HudWorkVocab.STEPPER_NO_IDLE_REASON)
    var slot := value_label.get_index()
    stepper.remove_child(value_label)
    value_label.queue_free()
    var number := _build_militia_number(count, cap, set_militia)
    stepper.add_child(number)
    stepper.move_child(number, slot)
    col.add_child(stepper)
    col.add_child(_build_militia_answer(band))
    if held:
        col.add_child(_build_fight_chip(band))
    var short := MilitiaCard.short_of(band)
    if short > 0:
        var alert := Button.new()
        alert.name = "MilitiaShortAlert"
        alert.text = HudBattleVocab.MILITIA_SHORT_FORMAT % short
        alert.tooltip_text = HudBattleVocab.MILITIA_SHORT_TOOLTIP
        alert.focus_mode = Control.FOCUS_NONE
        alert.add_theme_font_size_override("font_size", HudWorkVocab.ALLOC_SECTION_FONT_SIZE)
        HudStyle.apply_link_button(alert, HudStyle.WARN)
        alert.pressed.connect(func() -> void: MilitiaCard.open_equipment(_host, band, _item_display_names))
        col.add_child(alert)
    col.add_child(_build_army_skill_row(String(band.get(HudBattleVocab.MILITIA_SKILL_TIER_KEY, HudBattleVocab.SKILL_RAW))))
    var levied := MilitiaCard.levied_text(band)
    if levied != "":
        var levied_label := HudWidgets.alloc_hint_label(levied)
        levied_label.name = "MilitiaLevied"
        col.add_child(levied_label)
    var pack_alert := _band_pack_alert_text(band, count)
    if pack_alert != "":
        var threat_label := HudWidgets.alloc_hint_label(pack_alert)
        # Closing is the Alert rung's crimson; a pack merely in sight is amber, the way its event row is.
        threat_label.add_theme_color_override("font_color",
            HudStyle.THREAT_ACCENT if bool(band.get("pack_closing", false)) else HudStyle.WARN)
        threat_label.custom_minimum_size = Vector2(0.0, HudWorkVocab.ROLE_CARD_HINT_HEIGHT)
        col.add_child(threat_label)
    if not HudBandLaborState.in_tribe(band):
        var party := Button.new()
        party.name = "WarPartyButton"
        party.text = HudBattleVocab.WAR_PARTY_BUTTON
        party.tooltip_text = HudBattleVocab.WAR_PARTY_TOOLTIP
        party.disabled = count <= 0
        party.focus_mode = Control.FOCUS_NONE
        HudStyle.apply_button(party, "ghost")
        # The Scouting card's kit picker's size: the shared compact stepper font and padding.
        HudWidgets.compact(party, HudWorkVocab.WORK_STEPPER_FONT_SIZE, HudWorkVocab.WORK_STEPPER_PADDING_V)
        party.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
        party.pressed.connect(func() -> void:
            MilitiaCard.open_war_party(_host, band,
                func(people: int) -> void: _arm_war_party_pick(band, people)))
        col.add_child(party)
    return card

## The title row: `Militia` and the round ⓘ whose tooltip is the card's description.
func _build_militia_title_row(info: String) -> Control:
    var row := HBoxContainer.new()
    row.name = "MilitiaTitleRow"
    var title := Label.new()
    title.text = HudBattleVocab.MILITIA_CARD_TITLE
    title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    title.add_theme_font_size_override("font_size", HudWorkVocab.ROLE_CARD_NAME_FONT_SIZE)
    title.add_theme_color_override("font_color", HudStyle.INK)
    row.add_child(title)
    var badge := PanelContainer.new()
    badge.name = HudBattleVocab.MILITIA_INFO_NODE
    badge.custom_minimum_size = Vector2(HudWorkVocab.MILITIA_INFO_SIZE, HudWorkVocab.MILITIA_INFO_SIZE)
    badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    badge.mouse_filter = Control.MOUSE_FILTER_STOP
    badge.tooltip_text = info
    var ring := StyleBoxFlat.new()
    ring.bg_color = Color(0.0, 0.0, 0.0, 0.0)
    ring.border_color = HudStyle.INK_FAINT
    ring.set_border_width_all(1)
    ring.set_corner_radius_all(int(HudWorkVocab.MILITIA_INFO_SIZE * 0.5))
    badge.add_theme_stylebox_override("panel", ring)
    var glyph := Label.new()
    glyph.text = HudBattleVocab.MILITIA_INFO_GLYPH
    glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
    glyph.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    glyph.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
    glyph.add_theme_font_size_override("font_size", HudWorkVocab.MILITIA_INFO_FONT_SIZE)
    glyph.add_theme_color_override("font_color", HudStyle.INK_DIM)
    badge.add_child(glyph)
    row.add_child(badge)
    return row

## **THE NUMBER IS A FIELD** (`MilitiaCount`): the setting alone, digits only, committed on Enter or on leaving it, clamped to
## `cap`, and sent through the same callable as the buttons. A `LineEdit` holding focus is what `TextEntryFocus` reads, so typing
## here never moves the map (`.claude/rules/client/keyboard-arbiter.md`).
func _build_militia_number(count: int, cap: int, send: Callable) -> LineEdit:
    var field := LineEdit.new()
    field.name = HudBattleVocab.MILITIA_COUNT_NODE
    field.text = str(count)
    field.alignment = HORIZONTAL_ALIGNMENT_CENTER
    field.custom_minimum_size = Vector2(HudWorkVocab.MILITIA_NUMBER_WIDTH, 0.0)
    field.max_length = HudWorkVocab.MILITIA_NUMBER_MAX_DIGITS
    field.select_all_on_focus = true
    # The Scouting stepper's value is a plain Label at the theme's size; this field wears the same size and ink (and, through
    # `apply_line_edit`, the buttons' own vertical padding) so the two stepper rows are one height.
    HudStyle.apply_line_edit(field)
    field.add_theme_color_override("font_color", HudStyle.INK if count > 0 else HudStyle.INK_FAINT)
    # The last value this field sent, so Enter (which commits, then releases focus, which commits again) sends once.
    var sent := [count]
    var commit := func() -> void:
        var typed := field.text.strip_edges()
        var value := clampi(int(typed) if typed.is_valid_int() else sent[0], 0, cap)
        field.text = str(value)
        if value != sent[0]:
            sent[0] = value
            send.call(value)
    field.text_changed.connect(func(text: String) -> void:
        var digits := ""
        for character in text:
            if character >= "0" and character <= "9":
                digits += character
        if digits != text:
            var caret := field.caret_column
            field.text = digits
            field.caret_column = mini(caret, digits.length()))
    field.text_submitted.connect(func(_text: String) -> void:
        commit.call()
        field.release_focus())
    field.focus_exited.connect(func() -> void: commit.call())
    return field

## The bar under the stepper (who can answer, then the amber hatched share who cannot), with `N ready` in amber only when short.
func _build_militia_answer(band: Dictionary) -> Control:
    var box := VBoxContainer.new()
    box.name = HudBattleVocab.MILITIA_ANSWER_BAR_NODE
    box.mouse_filter = Control.MOUSE_FILTER_STOP
    box.add_theme_constant_override("separation", HudWorkVocab.ROLE_CARD_SEPARATION)
    box.tooltip_text = MilitiaCard.answer_tooltip(band, _band_labor.band_party_workers(band),
        int(_band_labor.effective_role_workers(band, HudConst.LABOR_KIND_WARRIOR)["workers"]))
    var shares := MilitiaCard.answer_shares(band)
    var bar := MilitiaCard.AnswerBar.new()
    bar.ready_share = float(shares[0])
    bar.short_share = float(shares[1])
    bar.mouse_filter = Control.MOUSE_FILTER_PASS
    box.add_child(bar)
    if MilitiaCard.is_short_to_answer(band):
        var ready := Label.new()
        ready.name = HudBattleVocab.MILITIA_READY_NODE
        ready.text = HudBattleVocab.MILITIA_READY_FORMAT % MilitiaCard.can_answer_of(band)
        ready.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        ready.mouse_filter = Control.MOUSE_FILTER_IGNORE
        ready.add_theme_font_size_override("font_size", HudWorkVocab.ALLOC_SECTION_FONT_SIZE)
        ready.add_theme_color_override("font_color", HudStyle.WARN)
        box.add_child(ready)
    return box

## **THE FIGHT CHIP**, only while the battle is held: a pill link `⚔ T5 · 12 dead · 8 wounded · ›` (a part that is 0 dropped)
## that opens the battle panel; its tooltip is the whole sentence.
func _build_fight_chip(band: Dictionary) -> Control:
    var chip := Button.new()
    chip.name = HudBattleVocab.FIGHT_CHIP_NODE
    chip.focus_mode = Control.FOCUS_NONE
    chip.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
    chip.tooltip_text = MilitiaCard.fight_chip_tooltip(band, _band_labor.current_turn())
    var pill := HudStyle.chip_stylebox(HudStyle.LINE)
    pill.set_corner_radius_all(HudWorkVocab.MILITIA_CHIP_RADIUS)
    var hover := pill.duplicate() as StyleBoxFlat
    hover.border_color = HudStyle.WARN
    for style_name in ["normal", "pressed", "focus", "disabled"]:
        chip.add_theme_stylebox_override(style_name, pill)
    chip.add_theme_stylebox_override("hover", hover)
    var content := HBoxContainer.new()
    content.mouse_filter = Control.MOUSE_FILTER_IGNORE
    content.add_theme_constant_override("separation", HudWorkVocab.MILITIA_CHIP_SEPARATION)
    content.alignment = BoxContainer.ALIGNMENT_CENTER
    var glyph := MilitiaCard.CrossedSwordsGlyph.new()
    glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    content.add_child(glyph)
    for part_variant in MilitiaCard.fight_chip_parts(band):
        var part: Dictionary = part_variant
        var label := Label.new()
        label.text = String(part["text"])
        label.mouse_filter = Control.MOUSE_FILTER_IGNORE
        label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        label.add_theme_font_size_override("font_size", HudWorkVocab.ALLOC_SECTION_FONT_SIZE)
        label.add_theme_color_override("font_color", part["ink"] as Color)
        content.add_child(label)
    var arrow := Label.new()
    arrow.text = HudBattleVocab.FIGHT_CHIP_ARROW
    arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
    arrow.add_theme_font_size_override("font_size", HudWorkVocab.ALLOC_SECTION_FONT_SIZE)
    arrow.add_theme_color_override("font_color", HudStyle.INK_DIM)
    content.add_child(arrow)
    chip.add_child(content)
    # The content sits INSIDE the pill: inset by the pill's own margins, every child centred on the row's middle.
    content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    content.offset_left = pill.content_margin_left
    content.offset_right = -pill.content_margin_right
    content.offset_top = pill.content_margin_top
    content.offset_bottom = -pill.content_margin_bottom
    chip.custom_minimum_size = content.get_combined_minimum_size() + pill.get_minimum_size()
    var battle_id := MilitiaCard.last_battle_id(band)
    chip.pressed.connect(func() -> void: battle_requested.emit(battle_id))
    return chip

## **A WAR PARTY'S TARGET IS PICKED ON THE MAP**: arms the one verb pick under the raid mission. The click on a
## sighted army (in sight now, `ArmyTree.sighted_in_sight_at`, the same hit test March on... uses) sends the `unit=`
## form; the click on a band this people knows sends the band form. A click on neither shows the refusal hint at the
## cursor and leaves the pick armed. Hovering either states what the click would send it at.
func _arm_war_party_pick(band: Dictionary, people: int) -> void:
    var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
    var faction := int(band.get("faction", HudConst.PLAYER_FACTION_ID))
    _targeting.begin_verb_pick(band, HudArmyVocab.PICK_MISSION_RAID,
        func(target: Dictionary) -> String:
            var tile: Vector2i = target.get(TargetingController.PICK_TILE_KEY, Vector2i(-1, -1))
            var aim := _war_party_target_at(tile)
            if aim.is_empty():
                return HudArmyVocab.PICK_REFUSAL_RAID
            var payload := {HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_WAR_PARTY, "faction": faction,
                HudArmyVocab.PAYLOAD_BAND: band_id, HudArmyVocab.PAYLOAD_WARRIORS: people}
            if aim.has("army"):
                payload[HudArmyVocab.PAYLOAD_TARGET_UNIT] = int(aim["army"])
            else:
                payload[HudArmyVocab.PAYLOAD_TARGET] = int(aim["band"])
            war_party_requested.emit(payload)
            return TargetingController.PICK_COMMITTED,
        func(tile_info: Dictionary) -> String:
            var aim := _war_party_target_at(Vector2i(int(tile_info.get("x", -1)), int(tile_info.get("y", -1))))
            return String(aim.get("label", "")))

## **SEND SOLDIERS… FOR A PEOPLE WITH NO SQUAD** (#844): the lone band's War party form, already aimed at a source
## another people works. Send emits `war_party <f> <band> <count> <their band> tile|herd` with the form's count.
func open_war_party_at_source(band: Dictionary, source: Dictionary, target_band: int) -> void:
    var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
    var faction := int(band.get("faction", HudConst.PLAYER_FACTION_ID))
    MilitiaCard.open_war_party(_host, band,
        func(people: int) -> void:
            var payload := {HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_WAR_PARTY, "faction": faction,
                HudArmyVocab.PAYLOAD_BAND: band_id, HudArmyVocab.PAYLOAD_WARRIORS: people,
                HudArmyVocab.PAYLOAD_TARGET: target_band, HudArmyVocab.PAYLOAD_SOURCE: source}
            war_party_requested.emit(payload),
        HudWarnVocab.SEND_GO, HudWarnVocab.SEND_GO_TIP)

## What a war party can be sent at on `tile`: a sighted army in sight (`{army, label}`), else a band this people
## knows (`{band, label}`), else `{}`.
func _war_party_target_at(tile: Vector2i) -> Dictionary:
    var army := ArmyTree.sighted_in_sight_at(_band_labor.sighted(), tile)
    if not army.is_empty():
        return {"army": int(army.get(HudArmyVocab.SIGHTED_UNIT_KEY, 0)),
            "label": String(army.get(HudArmyVocab.SIGHTED_NAME_KEY, ""))}
    for known_variant in _band_labor.known_foreign_bands():
        var known: Dictionary = known_variant
        if known.get("tile", Vector2i(-1, -1)) == tile:
            return {"band": int(known.get("band_id", HudConst.NO_BAND_ID)), "label": String(known.get("label", ""))}
    return {}

func _skill_word(tier: String) -> String:
    return String(HudBattleVocab.SKILL_LABELS.get(tier, tier.capitalize()))

## The militia's skill: four tier segments with the tier word beside them. Read off the cohort, never
## computed here.
func _build_army_skill_row(tier: String) -> HBoxContainer:
    var row := HBoxContainer.new()
    row.name = "ArmySkillRow"
    row.add_theme_constant_override("separation", HudBattleVocab.SKILL_ROW_SEPARATION)
    var tip := HudBattleVocab.SKILL_MILITIA_TOOLTIP_FORMAT.strip_edges() % _skill_word(tier)
    var bar := SkillTierBar.new()
    bar.name = "ArmySkillBar"
    bar.tier = tier
    bar.tooltip_text = tip
    row.add_child(bar)
    var word := Label.new()
    word.text = _skill_word(tier)
    word.add_theme_font_size_override("font_size", HudWorkVocab.ALLOC_SECTION_FONT_SIZE)
    word.add_theme_color_override("font_color", HudStyle.INK_DIM)
    HudWidgets.set_label_tooltip(word, tip)
    row.add_child(word)
    return row

## The role card mounts the shared kit row with NO field key — see `_build_role_card`.
const ROLE_CARD_KIT_KEY_TEXT := ""

## The standing roles whose card offers a KIT PICKER.
##
## **Does this role's card NAME a kit at all?** Only these two (`_role_states_a_kit`). A role that
## names none is not the same as one naming the default: see `_build_role_card`.
const KIT_PICKER_ROLES := [HudConst.LABOR_KIND_SCOUT]

func _role_states_a_kit(kind: String) -> bool:
    return kind in KIT_PICKER_ROLES

## The `_role_kit_ids` key for one band's one role. Two terms because the cycler walks bands: a
## per-role key alone would carry the pick made on one band onto every other band's card.
func _role_kit_key(band: Dictionary, kind: String) -> String:
    return "%d:%s" % [int(band.get("entity", -1)), kind]

## **THE KIT THIS ROLE CARD STATES** — the player's own pick where they have made one, else the kit
## the SIM is already running this role at (the row's own resolved `LaborAssignment.kitId`), else the
## job default. Resolved through `KitRoster.resolve_selection` like every compose sheet, so an id held
## over from a previous world can never reach a picker, a gear line or the command.
##
## **THE WIRE IS THE SEED, NOT THE FALLBACK ORDER'S END.** Reading the assignment first is what makes
## a fresh session show what is actually running rather than what a default would be; an UNSTAFFED
## role has no assignment row at all, and `resolve_selection` then lands on the job default, which is
## exactly what the sim would resolve for the first `+`.
func _role_kit_id(band: Dictionary, kind: String) -> String:
    var composed := _composed_role_kit_id(band, kind)
    if composed == KitRoster.NO_KIT_ID:
        composed = HudBandLaborState.role_kit_id(band, kind)
    return KitRoster.resolve_selection(_band_labor.kits(), kind,
        _band_labor.default_kit_id(kind), composed, {}, "", KitRoster.BUILD_BRANCH_NONE,
        KitRoster.BUILD_RUNG_ANY)

func _composed_role_kit_id(band: Dictionary, kind: String) -> String:
    return String(_role_kit_ids.get(_role_kit_key(band, kind), KitRoster.NO_KIT_ID))

## A kit picked on a role card. **It EMITS on the press, like the work inspector's policy picker and
## unlike a compose sheet's** — this card has no Send to commit at, so a pick that only sat in client
## state would leave the sim running a different kit than the one the card now names, which is the
## silent substitution the whole kit arc exists to prevent. The command re-states the role's CURRENT
## head count; only the kit token moves.
##
## **AN UNSTAFFED ROLE EMITS NOTHING**, because `assign_labor … <role> 0` drops the assignment and the
## sim resolves no kit for it (`equipment.md` → "Unassigning resolves NO kit"). The pick is held here
## and rides the first `+`, which is the press that creates the row the kit belongs to.
## A tribe member's scout stepper: state the TRIBE's range, addressed by this band.
func _emit_tribe_scout(band: Dictionary, tiles: int) -> void:
    var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
    if band_id == HudConst.NO_BAND_ID:
        return
    emit_signal("tribe_scout_requested", {
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "band_id": band_id,
        "range": maxi(tiles, 0),
        "city": TribeRoster.is_ward(band),
    })

func _on_role_kit_picked(band: Dictionary, kind: String, kit_id: String, workers: int) -> void:
    _role_kit_ids[_role_kit_key(band, kind)] = kit_id
    if workers > 0:
        _emit_assign_labor(band, kind, workers, -1, -1, "",
            SourceForecast.DEFAULT_HARVEST_FLOOR, "", SourceForecast.IMPROVEMENT_NONE, kit_id)
        return
    rerender()

# ---- zone `work` (the sections) ------------------------------------------

## Zone `work`: the head, then the four sections' heads and rows, each a block of the returned column. The column keeps a
## reference to itself so a fold or a sort can refill this zone in place rather than re-render the whole panel.
func build_work_zone(band: Dictionary) -> VBoxContainer:
    var col := HudWidgets.make_zone_column()
    col.add_theme_constant_override("separation", HudWorkVocab.ZONE_BLOCK_SEPARATION)
    _work_zone_host = col
    _work_zone_band = band
    _fill_work_zone(col, band)
    return col

## The panel's `zones_resized` handler: the strip's geometry moved (a dock, a window, a collapse), and what the zones drew
## answers to it - the food chart's height is taken from the strip - so the zones are redrawn. A page that did not move its
## strip never gets here, and the page's one scroll keeps its offset across the redraw.
func _on_zones_resized() -> void:
    rerender()

## The panel's `shown_zone_changed` handler — the narrow shell swapped the zone its body draws.
##
## ⛔ **IT RECONCILES THE FLOAT AND PAGES NOTHING.** Every zone is BUILT on every render whichever tab
## is up (the narrow shell keeps the others detached but owned), so the boards are already correct for
## the new tab and a re-page here would rebuild the work zone on every tab click for no change in what
## it draws. What a tab switch really invalidates is the one surface drawn OUTSIDE the panel: the
## inspector card, anchored to a board the player has just tabbed away from and left floating over the
## map until the next snapshot. `_sync_work_inspector_dialog` is the same reconcile every fill ends
## on, so the card comes down (and comes back on the tab back) by exactly one rule.
func _on_shown_zone_changed() -> void:
    _sync_work_inspector_dialog(_work_zone_band)
    # …and the Trade tab's list popover and hover card, which are the other surfaces drawn OUTSIDE
    # the panel: a list open over the map for a tab the player has left has nothing behind it.
    if not _trade_zone_is_on_screen():
        _trade.dismiss()

## Refill the live work zone in place (a fold, a sort, a stepper press): only this zone's blocks are rebuilt. The blocks live
## where the panel put them - the zone's `FlowColumns` on the bottom dock, the zone's own column on the side dock.
func _repage_work_zone() -> void:
    # The faction page's opened band boxes carry the band's own rows, whose presses end here; there is no one zone host to
    # refill, so the page itself is redrawn (it keeps its one scroll offset by page key).
    if _panel_is_faction:
        rerender()
        return
    if _work_zone_host == null or not is_instance_valid(_work_zone_host) or _work_zone_band.is_empty():
        return
    var host: Control = _work_zone_host
    if _panel != null:
        host = _panel.block_host(BandCityPanel.ZONE_WORK, _work_zone_host)
    HudWidgets.clear_children(host)
    _fill_work_zone(host, _work_zone_band)

## The work zone's fill, plus the one thing that is no longer IN the zone: the inspector dialog.
##
## ⛔ **THE RECONCILE IS HERE RATHER THAN INSIDE THE COLUMN BUILDER, and that is what makes it total.**
## `_fill_work_zone_column` has three exits (an empty board, the expanded roster, the ordinary path)
## and a dialog left up over a board that no longer lists its row is the worst outcome available. So
## the column builder records what it resolved (`_work_inspected`) and this function — the ONE door
## every fill goes through — mounts or dismisses on the way out.
func _fill_work_zone(col: Control, band: Dictionary) -> void:
    _work_inspected = {}
    _fill_work_zone_column(col, band)
    _sync_work_inspector_dialog(band)

## **THE WORK ZONE IS FOUR COLLAPSIBLE SECTIONS IN ONE SCROLLING LIST** (`docs/plan_site_crews.md` §3):
## AGRICULTURE (every harvest row), HUSBANDRY (every hunt row), ROADWORK (its pool line and the roads it
## keeps) and GROUNDWORK (every extract row). The sections ARE the filter — the Gathering chips are
## retired — and each head's chevron folds its section away. The ROADWORK section lists EVERY road the
## band keeps.
##
## ⛔ **ONE SPINNER PER SITE.** A site's crew keeps it before it collects, and builds on it, so a patch,
## a herd and a working are staffed on their OWN row and nowhere else; the Agriculture, Husbandry and
## Groundwork pool cards are retired with the pools. Roadwork is the one band-wide pool left, and it is
## ONE LINE at the top of its own section.
##
## **THE LIST IS BLOCKS OF THE PAGE.** Every item (a section head with its first row, then each row) is a
## block of the zone's column: the bottom dock flows them column-major at the strip's height, the side
## dock stacks them down the page's one scroll. Nothing here declares a height, a column count or a
## scroll, and no row is left out for want of room.
func _fill_work_zone_column(col: Control, band: Dictionary) -> void:
    # **THE DESTINATION TRACK IS DISMISSED BY ANY RE-FILL** (`docs/plan_standing_upkeep.md` §2.8): the
    # card is anchored to a row this pass is about to free.
    _rung.dismiss()
    var idle := _band_labor.effective_idle(band)
    var models := _work_source_models(band)
    var extract_models := _extract_source_models(band)
    var tile_models := _tile_source_models(band)
    tile_models.append_array(_band_improvement_models(band))
    col.add_child(_build_work_head(band, models,
        _work_component_sum(models, "rate"),
        _work_component_sum(models, "fodder_rate")))
    var roster_models := _roadwork_roster_models(band)
    var roster_unseen := _roadwork_roster_unseen(band, roster_models.size())
    _sort_work_models(models)
    # Drop an inspector pinned to a source that has left the board.
    # A GROUNDWORK row opens the same card, so the search spans its models too.
    var inspected := _find_work_model(models + extract_models + roster_models, _work_open_key)
    if inspected.is_empty():
        _work_open_key = ""
    _work_inspected = inspected
    _add_work_blocks(col, _work_section_items(band, models, extract_models,
        roster_models, roster_unseen, tile_models))

## One placeable ITEM of the sections list: a control, the height it reserves, and whether it must
## stay in the same column as the item after it (a section's gap and head ride with its first row).
const WORK_ITEM_NODE := "node"
const WORK_ITEM_KEEP := "keep_with_next"

func _work_item(node: Control, keep_with_next: bool = false) -> Dictionary:
    return {WORK_ITEM_NODE: node, WORK_ITEM_KEEP: keep_with_next}

## **THE FOUR SECTIONS, AS PLACEABLE ITEMS, IN THE SPEC'S ORDER.** There is no build section: a
## declared build is worked by its own site's crew and is drawn on that site's row. ROADWORK draws where the band has roads to keep (`_roadwork_section_shows`); AGRICULTURE, HUSBANDRY
## and GROUNDWORK draw only where the band has a row on that web. A band working nothing also gets the
## board's own empty hint, after the sections.
func _work_section_items(band: Dictionary, models: Array, extract_models: Array,
        roster_models: Array, roster_unseen: bool, tile_models: Array = []) -> Array:
    var items: Array = []
    _attach_muster_sources(band, models, extract_models)
    # **THE CHIEF'S ORDERS GROUP COMES FIRST** (#860), and takes the rows it lists, plus the player's
    # rows of an ordered kind (under `Yours`), out of today's sections. A leaderless band skips it whole.
    var orders_part := _orders_items(band, models, extract_models)
    items.append_array(orders_part["items"])
    models = orders_part["models"]
    extract_models = orders_part["extract_models"]
    var forage: Array = models.filter(func(m): return String(m["kind"]) \
        == SourceForecast.LABOR_KIND_FORAGE)
    var hunt: Array = models.filter(func(m): return String(m["kind"]) \
        == SourceForecast.LABOR_KIND_HUNT)
    for spec in [[HudWorkVocab.WORK_SECTION_AGRICULTURE, forage],
            [HudWorkVocab.WORK_SECTION_HUSBANDRY, hunt]]:
        var rows: Array = spec[1]
        if rows.is_empty():
            continue
        var nodes: Array = []
        for model in rows:
            nodes.append(_tag_row(_build_work_row(band, model as Dictionary), band, model as Dictionary))
        _append_work_section(items, spec[0], _build_work_section_head(spec[0], rows), nodes)
    var roadwork := int(_band_labor.effective_role_workers(
        band, HudConst.LABOR_KIND_ROADWORK).get("workers", 0))
    if _roadwork_section_shows(roster_models, roster_unseen, roadwork):
        _append_work_section(items, HudWorkVocab.WORK_SECTION_ROADWORK,
            _build_work_section_head(HudWorkVocab.WORK_SECTION_ROADWORK),
            [_build_roadwork_block(band, roster_models, roster_unseen)])
    if not extract_models.is_empty() or not tile_models.is_empty():
        var nodes: Array = []
        for model in extract_models:
            nodes.append(_tag_row(_build_extract_row(band, model as Dictionary), band, model as Dictionary))
        # Tile crews are site crews like a working's, so they ride the same section.
        for model in tile_models:
            if String((model as Dictionary).get("kind", "")) == HudConst.LABOR_KIND_BAND:
                nodes.append(_tag_row(_build_band_improvement_row(band, model as Dictionary), band, model as Dictionary))
            else:
                nodes.append(_tag_row(_build_tile_row(band, model as Dictionary), band, model as Dictionary))
        _append_work_section(items, HudWorkVocab.WORK_SECTION_GROUNDWORK,
            _build_work_section_head(HudWorkVocab.WORK_SECTION_GROUNDWORK), nodes)
    if items.is_empty() and models.is_empty() and extract_models.is_empty() and tile_models.is_empty():
        var hint := HudWidgets.alloc_hint_label(HudWorkVocab.WORK_EMPTY_HINT)
        hint.custom_minimum_size = Vector2(0.0, HudWorkVocab.WORK_ROW_HEIGHT)
        items.append(_work_item(hint))
    return items

## **THE ORDERS GROUP AND ITS TWO COMPANION SECTIONS** (#860). Partitions the forage / hunt / extract
## models three ways through `BandOrdersController.side_of`: the chief's rows (drawn under their order
## line, unchanged), the player's rows of an ordered kind (`Yours`), and everything else (returned to
## today's sections). Returns `{items, models, extract_models}`.
func _orders_items(band: Dictionary, models: Array, extract_models: Array) -> Dictionary:
    var result := {"items": [], "models": models, "extract_models": extract_models}
    if _orders == null or HudOrdersVocab.shown_orders(band).is_empty():
        return result
    var rows_by_kind: Dictionary = {}
    var also_by_kind: Dictionary = {}
    var yours: Array = []
    var keep_models: Array = []
    var keep_extract: Array = []
    var kit_by_kind: Dictionary = {}
    var shown_kinds: Array = []
    for order in HudOrdersVocab.chief_orders(HudOrdersVocab.shown_orders(band)):
        shown_kinds.append(String(order.get("kind", "")))
    for pair in [[models, keep_models], [extract_models, keep_extract]]:
        for model_variant in pair[0]:
            var model: Dictionary = model_variant
            var side := _orders.side_of(band, model)
            var node: Control = null
            match String(side["side"]):
                BandOrdersController.SIDE_ORDER:
                    var kind := String(side["kind"])
                    model["order_kind"] = kind
                    node = _build_extract_row(band, model) \
                        if String(model.get("kind", "")) == HudConst.LABOR_KIND_EXTRACT \
                        else _build_work_row(band, model)
                    _tag_row(node, band, model)
                    if not rows_by_kind.has(kind):
                        rows_by_kind[kind] = []
                    (rows_by_kind[kind] as Array).append({
                        BandOrdersView.ROW_NODE: node,
                        BandOrdersView.ROW_STAFFED: int(model.get("workers", 0)) > 0})
                    _note_also_lines(band, model, kind, shown_kinds, also_by_kind)
                    _note_kit_short(band, model, kind, kit_by_kind)
                BandOrdersController.SIDE_YOURS:
                    node = _build_extract_row(band, model) \
                        if String(model.get("kind", "")) == HudConst.LABOR_KIND_EXTRACT \
                        else _build_work_row(band, model)
                    yours.append(_tag_row(node, band, model))
                _:
                    pair[1].append(model)
    var items: Array = []
    var group := BandOrdersView.build_group(band, _orders, rows_by_kind, also_by_kind, kit_by_kind,
        _item_display_names)
    items.append(_work_item(group))
    var by_products := BandOrdersView.by_product_lines(band)
    if not by_products.is_empty():
        _append_work_section(items, HudWorkVocab.WORK_SECTION_BY_PRODUCTS,
            _build_work_section_head(HudWorkVocab.WORK_SECTION_BY_PRODUCTS), by_products)
    if not yours.is_empty():
        _append_work_section(items, HudWorkVocab.WORK_SECTION_YOURS,
            _build_work_section_head(HudWorkVocab.WORK_SECTION_YOURS), yours)
    result["items"] = items
    result["models"] = keep_models
    result["extract_models"] = keep_extract
    return result

## What this chief row is short of (its `kit_toe`, in the roster's on-screen item words), noted for its order's
## line: `kit_by_kind[kind]` gains `{name, short}` where the row is short of anything.
func _note_kit_short(band: Dictionary, model: Dictionary, kind: String, kit_by_kind: Dictionary) -> void:
    var assignment := _orders.assignment_of_model(band, model)
    var short := HudOrdersVocab.row_kit_short(
        assignment.get(SourceForecast.ASSIGNMENT_KIT_TOE_KEY, []) as Array, _item_display_names)
    if short.is_empty():
        return
    if not kit_by_kind.has(kind):
        kit_by_kind[kind] = []
    (kit_by_kind[kind] as Array).append({"name": String(model.get("name", model.get("label", ""))), "short": short})

## One `↳ Also +0.24 food from Hay Meadow (70, 19) · listed under Fodder` line for each OTHER shown order
## this chief row brought product in for last turn (food and fodder cross-fill; a material never does).
func _note_also_lines(band: Dictionary, model: Dictionary, listed_under: String,
        shown_kinds: Array, also_by_kind: Dictionary) -> void:
    var assignment := _orders.assignment_of_model(band, model)
    for kind in [HudOrdersVocab.KIND_FOOD, HudOrdersVocab.KIND_FODDER]:
        if kind == listed_under or not shown_kinds.has(kind):
            continue
        var amount := HudOrdersVocab.product_of(assignment, kind)
        if not SourceForecast.has_component(amount):
            continue
        var word := HudOrdersVocab.ALSO_FOOD_WORD if kind == HudOrdersVocab.KIND_FOOD \
            else HudOrdersVocab.ALSO_FODDER_WORD
        if not also_by_kind.has(kind):
            also_by_kind[kind] = []
        (also_by_kind[kind] as Array).append({
            "text": HudOrdersVocab.ALSO_FORMAT % [HudOrdersVocab.ALSO_AMOUNT_FORMAT % amount, word,
                String(model.get("label", model.get("name", "")))],
            "under": HudOrdersVocab.ALSO_UNDER_FORMAT % HudOrdersVocab.order_name(listed_under)})

## **DOES THE ROADWORK SECTION DRAW?** Where the band holds a road (a kept road it can see, or road
## keeping it owes out of sight) — a road crew with nothing to keep is a
## control with no subject. **And where the road crew still has hands on it**, so a band whose last road
## went never strands workers on a stepper it cannot reach to take them off.
func _roadwork_section_shows(roster_models: Array, roster_unseen: bool, road_crew: int) -> bool:
    return not roster_models.is_empty() or roster_unseen or road_crew > 0

## Append one section: its head with the collapse chevron installed, and
## its body unless the section is folded. The head keeps with what follows it, so a column never ends on a bare head.
func _append_work_section(items: Array, key: StringName, head: HBoxContainer,
        body: Array) -> void:
    var collapsed := _collapsed_sections.has(key)
    _install_work_section_chevron(head, key, collapsed)
    head.custom_minimum_size.y = maxf(head.custom_minimum_size.y,
        HudWorkVocab.WORK_SECTION_HEAD_HEIGHT)
    items.append(_work_item(head, not collapsed and not body.is_empty()))
    if collapsed:
        return
    for node in body:
        items.append(_work_item(node as Control))

## A section's head — the fold triangle (installed by `_append_work_section`) and the section's NAME,
## nothing else. ⛔ **THE `N on work` READOUT IS RETIRED**: the hands a section spends are on its own
## steppers one row down, and a count beside the name read as one more thing to reconcile.
func _build_work_section_head(key: StringName, rows: Array = []) -> HBoxContainer:
    # HUNTING BY NEED: a Hunting section holding a need row states how many hands are out, or that the
    # band hunts when it needs meat.
    var readout := ""
    if key == HudWorkVocab.WORK_SECTION_HUSBANDRY:
        var crew := 0
        var has_need_row := false
        for row in rows:
            if bool((row as Dictionary).get("need_row", false)):
                has_need_row = true
                crew += int((row as Dictionary).get("muster_crew", 0))
        if has_need_row:
            readout = HudWorkVocab.need_count_text(crew)
    return HudWidgets.zone_head(String(HudWorkVocab.WORK_SECTION_TITLES[key]), readout)

## HUNTING BY NEED: fill each crew-out need row's "From idle 2 · Woodcutting 3" line. The sources are
## the cohort's idle hands first, then every row of the band that lends hands next turn, in board
## order (forage rows, hunt rows, then workings) — so it is called after the board is sorted.
func _attach_muster_sources(band: Dictionary, models: Array, extract_models: Array) -> void:
    var sources: Array = []
    for kind in [SourceForecast.LABOR_KIND_FORAGE, SourceForecast.LABOR_KIND_HUNT]:
        for model in models:
            if String((model as Dictionary).get("kind", "")) == kind \
                    and int((model as Dictionary).get("lent_to_hunt", 0)) > 0:
                sources.append({"name": String((model as Dictionary).get("label", "")),
                    "count": int((model as Dictionary).get("lent_to_hunt", 0))})
    for model in extract_models:
        if int((model as Dictionary).get("lent_to_hunt", 0)) > 0:
            sources.append({"name": String((model as Dictionary).get("name", "")),
                "count": int((model as Dictionary).get("lent_to_hunt", 0))})
    var from_line := HudWorkVocab.need_from_line(int(band.get(HudWorkVocab.COHORT_IDLE_MUSTERED_KEY, 0)),
        sources)
    for model in models:
        if bool((model as Dictionary).get("need_row", false)):
            (model as Dictionary)["need_from"] = from_line

## **THE COLLAPSE CHEVRON, THE HEAD'S FIRST CHILD.** A `Button`, so it consumes its own press.
## It fires on the RELEASE (`BaseButton`'s default), because the toggle rebuilds the zone and a
## rebuild on the press kills any gesture that could start under it (PR #574's autopsy).
func _install_work_section_chevron(head: HBoxContainer, key: StringName, collapsed: bool) -> void:
    var chevron := Button.new()
    chevron.tooltip_text = HudWorkVocab.WORK_SECTION_CHEVRON_CLOSED_TOOLTIP if collapsed \
        else HudWorkVocab.WORK_SECTION_CHEVRON_OPEN_TOOLTIP
    chevron.focus_mode = Control.FOCUS_NONE
    chevron.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
    chevron.custom_minimum_size = Vector2(HudWorkVocab.WORK_SECTION_CHEVRON_WIDTH,
        HudWorkVocab.WORK_SECTION_CHEVRON_HEIGHT)
    HudStyle.apply_button(chevron, "ghost")
    HudWidgets.compact(chevron, HudWorkVocab.WORK_ROW_FONT_SIZE, HudWorkVocab.WORK_PAGER_PADDING_V)
    # **THE TRIANGLE IS DRAWN, NOT TYPED** (`DisclosureTriangle`): laid over the button full-rect and
    # centred in it by geometry, so it sits dead centre at every interface scale.
    var triangle := DisclosureTriangle.new()
    triangle.side = HudWorkVocab.WORK_SECTION_TRIANGLE_SIDE
    triangle.expanded = not collapsed
    triangle.color = HudStyle.INK_DIM
    triangle.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    triangle.set_meta(HudWorkVocab.WORK_SECTION_TRIANGLE_META, not collapsed)
    chevron.add_child(triangle)
    chevron.set_meta(HudWorkVocab.WORK_SECTION_CHEVRON_META, key)
    chevron.pressed.connect(func() -> void: _toggle_work_section(key))
    head.add_child(chevron)
    head.move_child(chevron, 0)
    head.set_meta(HudWorkVocab.WORK_SECTION_HEAD_META, key)
    head.set_meta(HudWorkVocab.WORK_SECTION_COLLAPSED_META, collapsed)

## Fold or unfold one section. **Zone MODE, which is the player's**, so it is not reset on a band
## change — `_work_sort`'s reasoning.
func _toggle_work_section(key: StringName) -> void:
    if _collapsed_sections.has(key):
        _collapsed_sections.erase(key)
    else:
        _collapsed_sections[key] = true
    _repage_work_zone()

## **THE ITEMS AS BLOCKS OF THE ZONE'S COLUMN.** Each item is one block (see `_item_blocks`); the bottom dock flows them
## column-major at the strip's height, the side dock stacks them in the page's one scroll. Nothing is declared: no height, no
## column count, no scroll.
func _add_work_blocks(col: Control, items: Array) -> void:
    for item in items:
        var item_dict: Dictionary = item
        for block in _item_blocks(item_dict[WORK_ITEM_NODE] as Control, bool(item_dict[WORK_ITEM_KEEP])):
            col.add_child(block)

## The zone's head row: WORK · n sources · the band's total rate(s) · the `⋯` section menu.
func _build_work_head(band: Dictionary, models: Array, income: float,
        fodder_income: float) -> HBoxContainer:
    # The two sorts are a mutually exclusive SET, so they carry the radio mark and `Unassign all` — an
    # action, not a member — does not. Without it the menu offered two sorts and stated neither, which
    # is what made the board's default order unreadable. `_repage_work_zone` rebuilds this head, so a
    # pick refreshes the mark with no extra wiring.
    var menu := HudWidgets.build_section_menu([
        {"label": HudWorkVocab.WORK_MENU_SORT_YIELD,
            HudWidgets.MENU_ENTRY_CHECKED: _work_sort == HudWorkVocab.WORK_SORT_YIELD,
            "on_pick": func() -> void: _set_work_sort(HudWorkVocab.WORK_SORT_YIELD)},
        {"label": HudWorkVocab.WORK_MENU_SORT_NAME,
            HudWidgets.MENU_ENTRY_CHECKED: _work_sort == HudWorkVocab.WORK_SORT_NAME,
            "on_pick": func() -> void: _set_work_sort(HudWorkVocab.WORK_SORT_NAME)},
        {"label": HudWorkVocab.WORK_MENU_UNASSIGN_FORMAT % models.size(), "disabled": models.is_empty(),
            "on_pick": func() -> void: _on_work_unassign_all_pressed(band, models.size())},
    ], HudWorkVocab.WORK_MENU_TOOLTIP)
    var head := HudWidgets.zone_head(HudWorkVocab.ZONE_HEADER_WORK, HudWorkVocab.WORK_SOURCES_FORMAT % models.size(), menu)
    # The total sits between the count and the menu, tinted like the Food line's net rate.
    var total := Label.new()
    total.text = SourceForecast.format_yield(income)
    total.add_theme_font_size_override("font_size", HudWorkVocab.ZONE_HEAD_FONT_SIZE)
    total.add_theme_color_override("font_color", HudStyle.HEALTHY if income > 0.0 else HudStyle.INK_DIM)
    HudWidgets.set_label_tooltip(total, HudWorkVocab.WORK_TOTAL_TOOLTIP)
    head.add_child(total)
    head.move_child(total, head.get_child_count() - 2)
    # **THE TRADE TOTAL IS RETIRED** (arc #527) with the account it summed. Its argument survives in
    # the fodder total below, which is the same argument in the account that remains.
    # THE FODDER TOTAL IS A SIBLING, NEVER A SUMMAND (issue #449). The food figure beside it is
    # `actual_yield`-denominated because that is the sim's larder identity, and fodder credits the
    # band's FODDER store and never the larder, so folding it in would break exactly that identity.
    # But leaving it out entirely made the header visibly not add up on a band working a sown hay
    # Field: its one source paid feed every turn and the head read as if it produced nothing.
    # Rendered only when non-zero, so a band growing no feed renders exactly as it did before — and
    # the word rather than a glyph, fodder having none.
    if SourceForecast.has_component(fodder_income):
        var fodder_total := Label.new()
        fodder_total.text = SourceForecast.PICKER_FODDER_PRODUCT_FORMAT % SourceForecast.format_signed(fodder_income)
        fodder_total.add_theme_font_size_override("font_size", HudWorkVocab.ZONE_HEAD_FONT_SIZE)
        fodder_total.add_theme_color_override("font_color", HudStyle.HEALTHY)
        HudWidgets.set_label_tooltip(fodder_total, HudWorkVocab.WORK_FODDER_TOTAL_TOOLTIP_FORMAT % SourceForecast.format_signed(fodder_income))
        head.add_child(fodder_total)
        head.move_child(fodder_total, head.get_child_count() - 2)
    # THE OUTPUT ITEM — a THIRD sibling, and it qualifies the two beside it rather than adding to
    # them: `output_multiplier` is the discontent modifier every rate on this board is already scaled
    # by, so it belongs where its consequence is visible and not as a row of the height-capped band
    # zone. Same gate the vitals row carried — only BELOW full output — because a head item
    # permanently reading `Output 100%` is noise on a row that is otherwise live summary. It trails
    # the rates deliberately: it is a note ABOUT them.
    var output: float = float(band.get("output_multiplier", SourceForecast.OUTPUT_FULL))
    if output < SourceForecast.OUTPUT_FULL:
        var output_item := Label.new()
        output_item.text = HudWorkVocab.WORK_OUTPUT_FORMAT % int(round(output * 100.0))
        output_item.add_theme_font_size_override("font_size", HudWorkVocab.ZONE_HEAD_FONT_SIZE)
        output_item.add_theme_color_override("font_color", BandFoodStatus.color_for_output(output))
        HudWidgets.set_label_tooltip(output_item, HudWorkVocab.WORK_OUTPUT_TOOLTIP_FORMAT % int(round(output * 100.0)))
        head.add_child(output_item)
        head.move_child(output_item, head.get_child_count() - 2)
    return head

## **THE ROADWORK SECTION'S BODY** — the pool's own line, the Spread/Priority pick where the pool owes
## anything, the unseen line where it owes roads the band cannot see, and the roads it keeps.
##
## ⛔ **ROADWORK IS STILL A POOL, AND IT IS THE ONLY KEEPING POOL LEFT** (`docs/plan_site_crews.md`
## §2.4). A road is band-wide infrastructure with no crew of its own to put on it, so its keeping stays
## one band-wide stepper; the fund mode is its split, and it renders only where the road bill is live.
func _build_roadwork_block(band: Dictionary, models: Array, unseen: bool) -> VBoxContainer:
    var block := VBoxContainer.new()
    block.set_meta(HudWorkVocab.ROADWORK_ROSTER_BLOCK_META, models.size())
    block.add_theme_constant_override("separation", 0)
    block.add_child(_build_roadwork_pool_line(band, unseen))
    for model in models:
        block.add_child(_build_roadwork_roster_row(band, model as Dictionary))
    return block

## **THE ROADWORK LINE** — the band's one remaining keeping pool, with the cohort's own published
## `{supplied, demand, shortfall}` as its cover (the road rows are fog-filtered, so summing them would
## understate a bill the band certainly owes).
func _build_roadwork_pool_line(band: Dictionary, unseen: bool = false) -> PanelContainer:
    var road_pool := _band_labor.roadwork_pool_state(band)
    # **THE FUND-MODE PICK AND THE UNSEEN LINE ARE THE POOL'S OWN LINES**, so they hang under its row in
    # its indent rather than flush-left in the section.
    var extras: Array = []
    var fund_mode := _build_upkeep_mode_row(band, road_pool)
    if fund_mode != null:
        extras.append(fund_mode)
    if unseen:
        extras.append(_build_roadwork_unseen_line())
    var cover := {
        HudWorkVocab.POOL_COVERAGE_SUPPLY_KEY: float(road_pool.get("supplied",
            SourceForecast.NO_UPKEEP_DEMAND)),
        HudWorkVocab.POOL_COVERAGE_ASKED_KEY: float(road_pool.get("demand",
            SourceForecast.NO_UPKEEP_DEMAND)),
        HudWorkVocab.POOL_COVERAGE_SHORTFALL_KEY: float(road_pool.get("shortfall",
            SourceForecast.NO_UPKEEP_DEMAND)),
    }
    return _build_pool_line(band, HudWorkVocab.ROLE_NAME_ROADWORK, HudWorkVocab.ROADWORK_ROLE_HINT,
        HudConst.LABOR_KIND_ROADWORK,
        _band_labor.effective_role_workers(band, HudConst.LABOR_KIND_ROADWORK), cover,
        HudWorkVocab.POOL_ICON_ROAD_CREW, HudWorkVocab.ROAD_CREW_POOL_SUBLINE, "", extras,
        HudWorkVocab.ROAD_MARK)

## The road crew owes keeping on roads the band cannot see — the honesty rule's case 2, a quiet line
## under the pool row in its indent.
func _build_roadwork_unseen_line() -> MarginContainer:
    var margin := MarginContainer.new()
    margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
    margin.add_theme_constant_override("margin_left", HudWorkVocab.WORK_ROW_ACCOUNTS_INDENT)
    margin.custom_minimum_size = Vector2(0.0, HudWorkVocab.WORK_INSPECTOR_NOTE_LINE_HEIGHT)
    var line := HudWidgets.alloc_hint_label(HudWorkVocab.ROADWORK_ROSTER_UNSEEN_LINE)
    line.set_meta(HudWorkVocab.ROADWORK_ROSTER_UNSEEN_META, true)
    margin.add_child(line)
    return margin

## **ONE POOL, ONE SITE-SHAPED ROW** — the retired pool CARD's reading drawn exactly like a site row:
## its icon, its name, the one-slot mark and the stepper on line one, what its hands do (and an optional
## quiet detail) on the muted line two, with the role's description, the coverage sentence, the tool
## sentence and the idle reading on the row's hover.
##
## **THE MARK KEEPS THE CARD'S ONE-SLOT RULE** (issues #715, #716): `⚠` in WARN when the pool does not
## cover what it is asked for, else the `ⓘ` in `INK_DIM` when its tools came up short or a worker is
## spare, else nothing. The three metas the cards carried ride the line under the same handles, so a
## probe reads the same states off the same names.
##
## **THE STEPPER SENDS NO `kit` TOKEN**, `_build_role_card`'s expression: the roadwork pool names no
## kit, so its command carries `NO_KIT_ID` and the sim resolves its own default.
func _build_pool_line(band: Dictionary, role_name: String, hint: String, kind: String,
        effective: Dictionary, cover: Dictionary, icon: String, subline: String,
        detail: String = "", extras: Array = [], mark: String = "") -> PanelContainer:
    var workers := int(effective.get("workers", 0))
    var pending := bool(effective.get("pending", false))
    var coverage_line := HudWorkVocab.upkeep_pool_coverage_line(cover)
    var is_short := HudWorkVocab.upkeep_pool_is_short(cover)
    var tool_line := _pool_tools_short_line(band, kind, effective, is_short)
    var idle_line := _pool_idle_line(band, kind, effective,
        bool(cover.get(HudWorkVocab.POOL_COVERAGE_SETTLED_SHORT_KEY, false)))
    var wants_idle_mark := not is_short and idle_line != ""
    var wants_info_mark := not is_short and (tool_line != "" or idle_line != "")
    # **A SITE ROW'S SHELL** — the backing, the stripe column and the two-line column a harvest row
    # draws in, so the pool's icon, title and stepper land in the site rows' own columns.
    var shell := _site_row_shell(HudWorkVocab.WORK_POOL_LINE_HEIGHT, false,
        HudStyle.WARN if is_short else (HudStyle.SIGNAL if pending else Color(0.0, 0.0, 0.0, 0.0)))
    var row: PanelContainer = shell[SITE_ROW_SHELL_ROW]
    var line: HBoxContainer = shell[SITE_ROW_SHELL_LINE]
    row.set_meta(HudWorkVocab.WORK_POOL_LINE_META, kind)
    row.set_meta(POOL_CARD_SHORT_META, is_short)
    row.set_meta(HudWorkVocab.POOL_CARD_TOOL_SHORT_META, tool_line)
    row.set_meta(HudWorkVocab.POOL_CARD_IDLE_META, idle_line if wants_idle_mark else "")
    row.tooltip_text = HudFormat.join_tooltip_lines([hint, coverage_line, tool_line, idle_line])
    row.mouse_filter = Control.MOUSE_FILTER_PASS
    line.add_child(HudWidgets.build_marker_icon(HudSprites.for_mark(mark), icon, HudWorkVocab.WORK_ROW_ICON_WIDTH,
        HudWorkVocab.WORK_ROW_FONT_SIZE))
    var title := Label.new()
    title.text = role_name
    title.clip_text = true
    title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
    title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    title.add_theme_font_size_override("font_size", HudWorkVocab.WORK_ROW_FONT_SIZE)
    # A PENDING edit and a SHORT pool are both WARN news; the info mark leaves the title calm, because
    # the amber has to keep meaning *something is being lost*.
    title.add_theme_color_override("font_color",
        HudStyle.WARN if pending or is_short else HudStyle.INK)
    title.mouse_filter = Control.MOUSE_FILTER_IGNORE
    line.add_child(title)
    if is_short:
        line.add_child(_pool_card_mark(HudWorkVocab.UPKEEP_POOL_SHORT_MARK, HudStyle.WARN))
    elif wants_info_mark:
        line.add_child(_pool_card_mark(HudWorkVocab.UPKEEP_POOL_IDLE_MARK, HudStyle.INK_DIM))
    var commanded_kit_id := _role_kit_id(band, kind) if _role_states_a_kit(kind) \
        else KitRoster.NO_KIT_ID
    # **ROADWORK IS A STAFFED ROW** (#871): the sim fills it from the road keeping's bill, so it draws the
    # read-only crew number and the crew bar where Builders, Scout and Warrior keep a stepper.
    var roadwork_row: Dictionary = {}
    if kind == HudConst.LABOR_KIND_ROADWORK:
        roadwork_row = _band_labor.effective_worker_map(band).get(
            _band_labor.pending_key(kind, -1, -1, ""), {})
        line.add_child(HudWidgets.build_crew_number(workers))
    else:
        HudWidgets.add_stepper_controls(line, workers, _band_labor.orderable_hands(band) > 0,
            func(n: int) -> void: _emit_assign_labor(
                band, kind, n, -1, -1, "", SourceForecast.DEFAULT_HARVEST_FLOOR,
                "", SourceForecast.IMPROVEMENT_NONE, commanded_kit_id), true, {},
            HudWorkVocab.STEPPER_NO_IDLE_REASON)
    # **LINE TWO SAYS WHAT THE HANDS DO**, in the rung line's quiet register — and the builders' kit
    # face after it, where the retired one-line form had it beside the title.
    var second := subline if detail == "" \
        else HudWorkVocab.WORK_INSPECT_SENTENCE_SEPARATOR.join(PackedStringArray([subline, detail]))
    (shell[SITE_ROW_SHELL_COLUMN] as VBoxContainer).add_child(
        _build_site_crew_line(second, HudWorkVocab.WORK_POOL_SUBLINE_META,
            _crew_bar_for_model(roadwork_row) if kind == HudConst.LABOR_KIND_ROADWORK else null))
    # **AND ANY LINE THAT BELONGS TO THE POOL ITSELF** (the road crew's fund-mode pick and its unseen
    # line) hangs under line two in the same indent, each charged to the row's reservation.
    for extra in extras:
        (shell[SITE_ROW_SHELL_COLUMN] as VBoxContainer).add_child(extra as Control)
        row.custom_minimum_size.y += (extra as Control).custom_minimum_size.y \
            + float(HudWorkVocab.TWO_LINE_STEPPER_SEPARATION)
    return row

## The keys of `_site_row_shell`'s answer.
const SITE_ROW_SHELL_ROW := "row"
const SITE_ROW_SHELL_COLUMN := "column"
const SITE_ROW_SHELL_LINE := "line"
const SITE_ROW_SHELL_BODY := "body"

## **A SITE ROW'S SHELL** — the `PanelContainer` with the work-row backing, the full-height severity
## stripe, the two-line column, and line one inside it — `_build_work_row`'s own frame, for the rows
## that must line up with it (the pool rows and the GROUNDWORK rows).
func _site_row_shell(height: float, open: bool, stripe_color: Color) -> Dictionary:
    var row := PanelContainer.new()
    row.custom_minimum_size = Vector2(0.0, height)
    row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    row.add_theme_stylebox_override("panel", HudStyle.work_row_stylebox(open))
    var body := HBoxContainer.new()
    body.add_theme_constant_override("separation", HudWorkVocab.WORK_ROW_SEPARATION)
    body.mouse_filter = Control.MOUSE_FILTER_PASS
    row.add_child(body)
    var stripe := ColorRect.new()
    stripe.custom_minimum_size = Vector2(HudWorkVocab.WORK_ROW_STRIPE_WIDTH, 0.0)
    stripe.size_flags_vertical = Control.SIZE_EXPAND_FILL
    stripe.color = stripe_color
    stripe.mouse_filter = Control.MOUSE_FILTER_IGNORE
    body.add_child(stripe)
    var col := VBoxContainer.new()
    col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    col.add_theme_constant_override("separation", HudWorkVocab.TWO_LINE_STEPPER_SEPARATION)
    col.mouse_filter = Control.MOUSE_FILTER_PASS
    body.add_child(col)
    var line := HBoxContainer.new()
    line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    line.add_theme_constant_override("separation", HudWorkVocab.WORK_ROW_SEPARATION)
    line.mouse_filter = Control.MOUSE_FILTER_PASS
    col.add_child(line)
    return {SITE_ROW_SHELL_ROW: row, SITE_ROW_SHELL_COLUMN: col, SITE_ROW_SHELL_LINE: line,
        SITE_ROW_SHELL_BODY: body}

## **WHICH ROADS THIS BAND IS PAYING FOR** — one entry per kept road it can see, nearest first.
##
## ⛔ **`has_keeper` IS READ BEFORE `keeper_band_id`, and the order is the whole filter.** `0` is a
## real `BandId` (`native/src/dict/routes.rs` says so at the field), so the bool is the field that
## answers *does anybody keep this*; testing the id first would hand every unkept road in the world
## to band 0, which on the free floor is most of the map.
##
## **THE LOCATOR IS THE ROW'S NAME because a road has none of its own.** Distance plus an 8-point
## bearing from the band's own camp is what makes three dirt roads three distinguishable rows; the
## rung is the VALUE, one cell over.
##
## Sorted by distance ascending and tie-broken by TILE, so the order is stable frame to frame — a
## roster that reshuffled under an unstable sort would move the `✕` a player was aiming at.
func _roadwork_roster_models(band: Dictionary) -> Array:
    var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
    var camp := SourceForecast.band_tile(band)
    var models: Array = []
    for road_variant in _band_labor.roads():
        if not (road_variant is Dictionary):
            continue
        var road: Dictionary = road_variant
        if not HudRouteVocab.has_keeper(road):
            continue
        if HudRouteVocab.keeper_band_id_of(road) != band_id:
            continue
        var tile := HudRouteVocab.tile_of(road)
        if tile.x < 0 or tile.y < 0:
            continue
        var distance := SourceForecast.hex_distance_wrapped(camp.x, camp.y, tile.x, tile.y,
            _band_labor.grid_width(), _band_labor.wrap_horizontal())
        models.append({
            "road": road,
            "tile": tile,
            "distance": distance,
            "locator": _roadwork_roster_locator(distance, camp, tile),
            # The work inspector's handles — the road opens the same card a harvest row does.
            "kind": HudConst.LABOR_KIND_ROADWORK,
            "key": _band_labor.pending_key(HudConst.LABOR_KIND_ROADWORK, tile.x, tile.y, ""),
            "x": tile.x,
            "y": tile.y,
        })
    models.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
        if int(a["distance"]) != int(b["distance"]):
            return int(a["distance"]) < int(b["distance"])
        var ta: Vector2i = a["tile"]
        var tb: Vector2i = b["tile"]
        if ta.y != tb.y:
            return ta.y < tb.y
        return ta.x < tb.x)
    return models

## `4 tiles E` — the row's name cell. **`SourceForecast.HEX_DISTANCE_UNKNOWN` is a MEANING rather
## than a distance**, so a road the client cannot place says so instead of claiming a bearing: the
## row still draws, the road being real and abandonable either way.
func _roadwork_roster_locator(distance: int, camp: Vector2i, tile: Vector2i) -> String:
    if distance == SourceForecast.HEX_DISTANCE_UNKNOWN:
        return HudWorkVocab.ROADWORK_ROSTER_LOCATOR_UNKNOWN
    var bearing := SourceForecast.compass_bearing(camp.x, camp.y, tile.x, tile.y,
        _band_labor.grid_width(), _band_labor.wrap_horizontal())
    if bearing == "":
        # The band is standing ON the road it keeps — a real and common state, and `0 tiles ` would
        # be a bearing-shaped hole rather than an answer.
        return HudWorkVocab.ROADWORK_ROSTER_LOCATOR_UNKNOWN if distance > 0 \
            else HudWorkVocab.ROADWORK_ROSTER_HERE
    if distance == 1:
        return HudWorkVocab.ROADWORK_ROSTER_LOCATOR_ONE % bearing
    return HudWorkVocab.ROADWORK_ROSTER_LOCATOR_FORMAT % [distance, bearing]

## Does this band owe roadwork it cannot show a row for? — **case 2 of the honesty rule**, and the
## one that must not be got wrong. The demand is the cohort's own published figure, which is summed
## sim-side precisely because the fog-filtered rows would understate it.
func _roadwork_roster_unseen(band: Dictionary, visible: int) -> bool:
    if visible > 0:
        return false
    return SourceForecast.has_upkeep(_band_labor.roadwork_pool_state(band))

## **ONE ROAD'S ROW — a site row** (`_site_row_shell`): the road's mark in the icon column, its
## locator as the title (`2 tiles SE`, one ink); line two its rung and state; and the build crew chip
## only while a road build is declared on it — a road has no take crew, so no stepper and no `Priority`.
## **A click on the row opens its INSPECTOR** (`_build_road_inspector`), which carries `Jump to source`
## and the put-down — so the row carries no `✕`, every site row's rule.
##
## ⛔ **LINE TWO IS `HudRouteVocab.road_row_value`, VERBATIM.** It already composes
## `Dirt road · 25% to paved · ⚠ washing out` for the tile card and the map's own readout, so the three
## surfaces cannot disagree about a road's state — one composer, one answer. Its ink forks on the same
## keeping-short answer, DANGER, and the row's stripe with it.
func _build_roadwork_roster_row(band: Dictionary, model: Dictionary) -> PanelContainer:
    var tile: Vector2i = model["tile"]
    var road: Dictionary = model["road"]
    var short := HudRouteVocab.is_keeping_short(road)
    var key := _band_labor.pending_key(HudConst.LABOR_KIND_ROADWORK, tile.x, tile.y, "")
    var declared := SourceForecast.build_is_declared(road, SourceForecast.BARE_SOURCE_PREFIX)
    var shell := _site_row_shell(HudWorkVocab.ROADWORK_ROSTER_ROW_HEIGHT,
        String(model.get("key", "")) == _work_open_key,
        HudStyle.DANGER if short else Color(0.0, 0.0, 0.0, 0.0))
    var row: PanelContainer = shell[SITE_ROW_SHELL_ROW]
    var col: VBoxContainer = shell[SITE_ROW_SHELL_COLUMN]
    var line: HBoxContainer = shell[SITE_ROW_SHELL_LINE]
    row.set_meta(HudWorkVocab.ROADWORK_ROSTER_ROW_META, tile)
    row.mouse_filter = Control.MOUSE_FILTER_STOP
    row.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
    row.gui_input.connect(func(event: InputEvent) -> void:
        if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
            _toggle_work_inspector(String(model.get("key", ""))))
    line.add_child(HudWidgets.build_marker_icon(HudSprites.for_mark(HudWorkVocab.ROAD_MARK),
        HudWorkVocab.ROADWORK_ROSTER_ICON,
        HudWorkVocab.WORK_ROW_ICON_WIDTH, HudWorkVocab.WORK_ROW_FONT_SIZE))
    var title := Label.new()
    title.text = String(model["locator"])
    title.clip_text = true
    title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
    title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    title.add_theme_font_size_override("font_size", HudWorkVocab.WORK_ROW_FONT_SIZE)
    title.add_theme_color_override("font_color", HudStyle.INK)
    title.mouse_filter = Control.MOUSE_FILTER_IGNORE
    title.set_meta(HudWorkVocab.ROADWORK_ROSTER_NAME_META, title.text)
    line.add_child(title)
    # **THE ROAD'S BUILD CREW CHIP** - a road has no labor row, so the chip rides its own road row's
    # builders (`RouteState.builders_*`); it is the same control a patch's work row carries.
    if declared:
        var road_model := {"kind": HudConst.LABOR_KIND_ROADWORK, "x": tile.x, "y": tile.y,
            "herd_id": "", "material": "", "road": true}
        var road_staffed := SourceForecast.build_crew_staffed(road, SourceForecast.BARE_SOURCE_PREFIX)
        var road_short := DetailFormat.build_toe_is_short(road, SourceForecast.BARE_SOURCE_PREFIX)
        var road_warn := road_staffed <= SourceForecast.BUILD_CREW_NONE or road_short
        line.add_child(_build_stop_chip(band, road_model, road,
            HudWorkVocab.ROADWORK_CHIP_WARN_FACE if road_warn else HudWorkVocab.ROADWORK_CHIP_FACE,
            HudStyle.WARN if road_warn else HudStyle.SIGNAL_DEEP))
    col.add_child(_build_working_yield_line(
        HudRouteVocab.road_row_value(road, _band_labor.road_queue_tiles()),
        HudStyle.DANGER if short else HudStyle.INK_DIM, HudWorkVocab.ROADWORK_ROSTER_VALUE_META))
    return row

## **PUT A ROAD DOWN — the same `abandon <faction> road <x> <y>` the road ladder's own button sends**,
## through `road_abandon_requested`, and no second command path. ⛔ The ROAD form names the road alone:
## it drops this band's keeping of that road and nothing else on the hex, so the hover is the ladder's
## own drop sentence and states no second consequence.
func _emit_road_abandon(band: Dictionary, tile: Vector2i) -> void:
    emit_signal("road_abandon_requested", {
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "x": tile.x,
        "y": tile.y,
        "road": true,
    })

## **WHICH WORKINGS THIS BAND IS HOLDING** — one entry per working it can see and has a crew row on,
## nearest first (arc #583). The roadwork roster's twin, and every rule there applies unchanged.
##
## ⛔ **THE CATCHMENT IS THE BAND'S OWN `extract` ROW, not a keeper field.** A working publishes no
## keeper — it is held by the band that WORKS it, which is the arc's one deliberate departure from the
## route branch — so membership is asked of this band's labor assignments and the `deposits` row
## supplies the state. **A row held at ZERO cutters still counts**: a working with no crew is still
## held and still owes, which is the whole reason the pool exists.
##
## Sorted by distance ascending, tie-broken by TILE and then by MATERIAL, so the order is stable frame
## to frame — a wooded highland's two rows would otherwise swap under an unstable sort.
func _workings_roster_models(band: Dictionary) -> Array:
    var camp := SourceForecast.band_tile(band)
    var models: Array = []
    for deposit_variant in _band_labor.deposits():
        if not (deposit_variant is Dictionary):
            continue
        var deposit: Dictionary = deposit_variant
        var tile := HudDepositVocab.tile_of(deposit)
        if tile.x < 0 or tile.y < 0:
            continue
        var material := HudDepositVocab.material_of(deposit)
        if _band_labor.extract_assignment_of(band, tile.x, tile.y, material).is_empty():
            continue
        var distance := SourceForecast.hex_distance_wrapped(camp.x, camp.y, tile.x, tile.y,
            _band_labor.grid_width(), _band_labor.wrap_horizontal())
        models.append({
            "deposit": deposit,
            "tile": tile,
            "material": material,
            "distance": distance,
            # **THE MATERIAL LEADS THE NAME CELL** — a working has half a name the road lacked, and
            # two workings on one tile differ in nothing else.
            "name": HudWorkVocab.WORKINGS_ROSTER_NAME_FORMAT % [
                HudDepositVocab.material_label(deposit),
                _roadwork_roster_locator(distance, camp, tile)],
        })
    models.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
        if int(a["distance"]) != int(b["distance"]):
            return int(a["distance"]) < int(b["distance"])
        var ta: Vector2i = a["tile"]
        var tb: Vector2i = b["tile"]
        if ta.y != tb.y:
            return ta.y < tb.y
        if ta.x != tb.x:
            return ta.x < tb.x
        return String(a["material"]) < String(b["material"]))
    return models

## **THE ROSTER ROW'S HOVER** — `HudDepositVocab.deposit_roster_tooltip`, then, on a FAR working, the
## same party block a far forage or hunt row draws on the work board (`HudWorkVocab.party_block_lines`)
## and what arrives home, in the working's own MATERIAL. There is nothing special about a far wood or
## quarry: it is the same caravan, read through the same `SourceForecast.party_readout`.
##
## **ON THE HOVER RATHER THAN THE ROW** because a roster row is ONE fixed-height line whose value cell
## states the ground, and the block's height is reserved in the Work zone's own arithmetic
## (`workings_roster_height`) — a multi-line party block there would move every reservation beside it.
func _workings_roster_tooltip(band: Dictionary, model: Dictionary, cutters: int) -> String:
    var deposit: Dictionary = model["deposit"]
    var tip := HudDepositVocab.deposit_roster_tooltip(deposit, cutters)
    var tile: Vector2i = model["tile"]
    var material := String(model["material"])
    var party := SourceForecast.party_readout(
        _band_labor.extract_assignment_of(band, tile.x, tile.y, material))
    if not SourceForecast.party_is_posted(party):
        return tip
    var lines: Array[String] = HudWorkVocab.party_block_lines(party,
        HudDepositVocab.crew_noun(HudDepositVocab.branch_of(deposit)).to_lower(),
        HudWorkVocab.WORK_ROW_PARTY_WALK_TARGET_WORKING)
    lines.append(HudWorkVocab.WORK_ROW_PARTY_RATE_HOME_FORMAT % [
        SourceForecast.format_signed(float(party[SourceForecast.ASSIGNMENT_NET_RATE_HOME_KEY])),
        material])
    var party_text := "\n".join(PackedStringArray(lines))
    return party_text if tip == "" else tip + "\n" + party_text

## **THE GROUNDWORK SECTION'S MODELS** — the workings this band holds a crew row on, nearest first,
## each with its crew, the ceiling that crew is measured against, and the site crew's keeping figures.
## Membership and order are `_workings_roster_models`' (a working is held by the band that works it).
func _extract_source_models(band: Dictionary) -> Array:
    var models: Array = []
    for model_variant in _workings_roster_models(band):
        var model: Dictionary = (model_variant as Dictionary).duplicate()
        model["kind"] = HudConst.LABOR_KIND_EXTRACT
        model["workers"] = _workings_roster_cutters(band, model)
        var tile: Vector2i = model["tile"]
        var key := _band_labor.pending_key(HudConst.LABOR_KIND_EXTRACT, tile.x, tile.y, "",
            String(model["material"]))
        model["key"] = key
        model["x"] = tile.x
        model["y"] = tile.y
        model["herd_id"] = ""
        model["material"] = String(model["material"])
        model["priority"] = HudWorkVocab.work_priority_of(_band_labor.extract_assignment_of(
            band, tile.x, tile.y, String(model["material"])).get("priority", ""))
        # HUNTING BY NEED: the hands this working gives up to next turn's hunt.
        model["lent_to_hunt"] = int(_band_labor.extract_assignment_of(
            band, tile.x, tile.y, String(model["material"])).get("lent_to_hunt", 0))
        _put_staffed_fields(model, _band_labor.effective_worker_map(band).get(key, {}),
            _band_labor.extract_assignment_of(band, tile.x, tile.y, String(model["material"])))
        models.append(model)
    return models

## **THE ROW'S SHORT-CREW REASON, FOLDED INTO ITS ONE `⚠`** (`HudWorkVocab.crew_shortfall`): appended to
## `warn_lines` so a row already warning carries both reasons in one hover. A kit reason (any `kit_toe` line
## with `filled < required`, named off the roster) REPLACES the row's own `kit_note` line, so the kit shortfall
## is stated once, in the one sentence; otherwise the hands reason.
## **A `bare_idle` ROW IS SHORT OF KIT, NEVER OF HANDS**: an unarmed hand adds nothing there, so idle hands
## cannot fill it and the cause is the missing kit even though `kit_toe` counts only the crew already armed
## (every staffed hunter holds spears, so no line reads `filled < required`). The sentence names the row's
## kit items instead of advising a Priority that cannot arm anyone.
func _add_short_crew_warn(warn_lines: Array, workers: int, max_workers: int, useful_crew: int,
        toe: Array, kit_note: String = "", bare_idle: bool = false, hold_crew: int = 0) -> void:
    var short := HudWorkVocab.crew_shortfall(workers, max_workers, useful_crew, bare_idle, hold_crew)
    if short <= 0:
        return
    var kit_names := HudWorkVocab.toe_short_item_names(toe, _item_display_names)
    if kit_names == "" and bare_idle:
        kit_names = HudWorkVocab.toe_item_names(toe, _item_display_names)
    if kit_names != "" and kit_note != "":
        warn_lines.erase(kit_note)
    warn_lines.append(HudWorkVocab.short_crew_reason(short, kit_names))

## **THE STAFFED FIELDS A ROW'S MODEL CARRIES** (#871): the Max, the hold figure, the three-way split of
## the crew and the kit's on-screen item words, off the merged row `merged` (pending-aware for the Max) and
## the confirmed assignment `assignment` (the table of equipment). One writer, so the work, groundwork
## and tile rows cannot read one crew three ways.
func _put_staffed_fields(model: Dictionary, merged: Dictionary, assignment: Dictionary) -> void:
    model["max_workers"] = int(merged.get("max_workers", 0))
    var warn_lines: Array = (model.get("warn_lines", []) as Array).duplicate()
    _add_short_crew_warn(warn_lines, int(model.get("workers", 0)), int(merged.get("max_workers", 0)),
        int(merged.get("useful_crew", 0)), assignment.get(SourceForecast.ASSIGNMENT_KIT_TOE_KEY, []) as Array,
        "", int(merged.get("bare_idle", 0)) != 0, int(merged.get("hold_crew", 0)))
    model["warn_lines"] = warn_lines
    model["hold_crew"] = int(merged.get("hold_crew", 0))
    model[HudWorkVocab.ROW_HANDS_TO_BENCH_KEY] = String(merged.get(HudWorkVocab.ROW_HANDS_TO_BENCH_KEY, ""))
    model["keepers_staffed"] = int(merged.get("keepers_staffed", 0))
    model["kitted_staffed"] = int(merged.get("kitted_staffed", 0))
    model["bare_staffed"] = int(merged.get("bare_staffed", 0))
    model["kit_names"] = HudWorkVocab.toe_item_names(
        assignment.get(SourceForecast.ASSIGNMENT_KIT_TOE_KEY, []) as Array, _item_display_names)

## **THE TILE CREW ROWS THIS BAND HOLDS** (issue #175) -- one model per `tile` labor row, nearest
## first. Empty until a band crews a tile improvement; a branch added to the config renders with no edit
## here. **Everything a row says comes off the catalog**: the branch's name from
## `ladder_branches`, the rung it stands on from `ladder_rungs`, and the standing bill and tools from the
## `tile_improvements` row, which carries the keys a deposit's does. A branch or rung the catalog does
## not carry reads as its humanised id, never blank.
func _tile_source_models(band: Dictionary) -> Array:
    var models: Array = []
    for assignment_variant in _band_labor.tile_assignments_of(band):
        var assignment: Dictionary = assignment_variant
        models.append(_tile_model(band, int(assignment.get("target_x", -1)),
            int(assignment.get("target_y", -1)), String(assignment.get("branch", "")), assignment))
    models.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
        if int(a["distance"]) != int(b["distance"]):
            return int(a["distance"]) < int(b["distance"])
        var ta: Vector2i = a["tile"]
        var tb: Vector2i = b["tile"]
        if ta.y != tb.y:
            return ta.y < tb.y
        if ta.x != tb.x:
            return ta.x < tb.x
        return String(a["branch"]) < String(b["branch"]))
    return models

## **ONE TILE CREW'S MODEL** -- the row `_tile_source_models` lists for a held `tile` labor row, and (with
## an empty `assignment`) the same shape for a tile the band does NOT crew, so the tile card's crew sheet
## draws its strip from one producer with the Work tab's row.
func _tile_model(band: Dictionary, x: int, y: int, branch: String, assignment: Dictionary) -> Dictionary:
    var camp := SourceForecast.band_tile(band)
    var branches: Array = _topbar.ladder_branches() if _topbar != null else []
    var catalog: Array = _topbar.ladder_rungs() if _topbar != null else []
    var row := _band_labor.tile_improvement_at(x, y, branch)
    var rung_key := String(row.get("current_rung", ""))
    var distance := SourceForecast.hex_distance_wrapped(camp.x, camp.y, x, y,
        _band_labor.grid_width(), _band_labor.wrap_horizontal())
    var key := _band_labor.pending_key(HudConst.LABOR_KIND_TILE, x, y, "", branch)
    var model := {
        "kind": HudConst.LABOR_KIND_TILE,
        "key": key, "x": x, "y": y, "herd_id": "", "branch": branch,
        "tile": Vector2i(x, y),
        "tile_row": row,
        "assignment": assignment,
        "distance": distance,
        "workers": _band_labor.effective_worker_map(band).get(key, {}).get(
            "workers", int(assignment.get("workers", 0))),
        "name": HudWorkVocab.WORKINGS_ROSTER_NAME_FORMAT % [
            HudRouteVocab.branch_name(branches, branch),
            _roadwork_roster_locator(distance, camp, Vector2i(x, y))],
        "rung_name": HudRouteVocab.rung_name_in(catalog, rung_key) \
            if rung_key != "" else HudRouteVocab.branch_root_name(catalog, branch),
    }
    if HudStorageVocab.is_store_branch(band, branch):
        # A STORE ROW NAMES WHAT IS BUILT (`Storage pit · in camp`) and its subline says the build's state.
        var place := _roadwork_roster_locator(distance, camp, Vector2i(x, y))
        var store_row := HudStorageVocab.tile_store_row(row, HudStorageVocab.store_rung_key(band, branch),
            HudRouteVocab.branch_root_key(catalog, branch))
        var state: int = store_row["state"]
        model["name"] = HudWorkVocab.WORKINGS_ROSTER_NAME_FORMAT % [
            HudRouteVocab.rung_name_in(catalog, String(store_row["rung_key"])),
            HudStorageVocab.STORE_IN_CAMP if place == HudWorkVocab.ROADWORK_ROSTER_HERE else place]
        model["rung_name"] = HudStorageVocab.state_line(state,
            float(row.get("build_fraction", HudStorageVocab.NO_BUILD_FRACTION)),
            # `held_stores` is scoped to the tile the band keeps, so only the camp tile's row reads its shelf life.
            HudStorageVocab.held_rows_of(band, branch) if distance == 0 else [])
    _put_staffed_fields(model, _band_labor.effective_worker_map(band).get(key, {}), assignment)
    return model

## **THE TILE CREW SHEET'S STRIP ROW** -- `{row, ...}` for one `(tile, branch)` whether or not this band crews
## it: the Work tab's own strip row (`_tile_strip_row`), ladder chip included, so the sheet's chip and the
## board row's cannot disagree. A band that does not crew the tile reads at a crew of zero; the rung card
## the chip opens is what names the missing crew.
func tile_strip_row(band: Dictionary, x: int, y: int, branch: String) -> Dictionary:
    var model := {}
    for candidate in _tile_source_models(band):
        if (candidate as Dictionary)["tile"] == Vector2i(x, y) \
                and String((candidate as Dictionary)["branch"]) == branch:
            model = candidate
    if model.is_empty():
        model = _tile_model(band, x, y, branch, {})
    var sheet_row := _tile_strip_row(model, model["tile_row"], Vector2i(x, y), branch)
    # Only the crew sheet's strip names its chip's rung (the sheet has the width); the Work tab row does not.
    sheet_row["chip_named"] = true
    return sheet_row

## **THE BAND IMPROVEMENT CREW ROWS THIS BAND HOLDS** (a drying rack): one model per `band` labor row.
## Staffed like a tile row (the sim strikes the crew; the Max lives on a sheet), but the improvement is
## the band's own, so the row has no tile - it names its branch alone. Listed with the tile crews, after
## them, and drawn by `_build_band_improvement_row`.
func _band_improvement_models(band: Dictionary) -> Array:
    var models: Array = []
    var branches: Array = _topbar.ladder_branches() if _topbar != null else []
    var catalog: Array = _topbar.ladder_rungs() if _topbar != null else []
    for assignment_variant in _band_labor.band_improvement_assignments_of(band):
        var assignment: Dictionary = assignment_variant
        var branch := String(assignment.get("branch", ""))
        var key := _band_labor.pending_key(HudConst.LABOR_KIND_BAND, -1, -1, "", branch)
        var merged: Dictionary = _band_labor.effective_worker_map(band).get(key, {})
        models.append({
            "kind": HudConst.LABOR_KIND_BAND,
            "key": key, "x": -1, "y": -1, "herd_id": "", "branch": branch,
            "tile": Vector2i(-1, -1),
            "assignment": assignment,
            "distance": 0,
            "workers": merged.get("workers", int(assignment.get("workers", 0))),
            "name": HudRouteVocab.branch_name(branches, branch),
            "rung_name": HudRouteVocab.branch_root_name(catalog, branch),
        })
        _put_staffed_fields(models[models.size() - 1], merged, assignment)
        _name_band_store(models[models.size() - 1], band, catalog)
    # A store the band knows how to raise gets its row before any crew is on it: the row IS the offer.
    for save_variant in band.get(HudStorageVocab.STORAGE_SAVES_KEY, []):
        if not (save_variant is Dictionary):
            continue
        var store_branch := HudStorageVocab.rung_branch(String((save_variant as Dictionary).get(
            HudStorageVocab.RUNG_KEY, "")))
        if not HudStorageVocab.is_known_unheld_band_store(band, store_branch):
            continue
        var crewed := false
        for existing in models:
            if String((existing as Dictionary).get("branch", "")) == store_branch:
                crewed = true
        if crewed:
            continue
        var placeholder := {
            "kind": HudConst.LABOR_KIND_BAND, "branch": store_branch, "workers": 0,
            "placeholder": true,
        }
        _name_band_store(placeholder, band, catalog)
        models.append(placeholder)
    return models

## A band store's row words: the rung it raises as the title, its build state as the subline.
func _name_band_store(model: Dictionary, band: Dictionary, catalog: Array) -> void:
    var branch := String(model.get("branch", ""))
    if not HudStorageVocab.is_store_branch(band, branch):
        return
    # A Stop pressed this turn withdraws the declaration before the snapshot says so: the row reads as
    # not building (and offers Build) on the press frame, off the same overlay a site row's chip uses.
    var stopped := _band_labor.pending_unqueues_for(int(band.get("entity", -1))).has(
        _band_labor.pending_key(HudConst.LABOR_KIND_BAND, -1, -1, "", branch))
    var state: int = HudStorageVocab.band_store_state(band, branch)
    if stopped and state == HudStorageVocab.StoreState.BUILDING:
        state = HudStorageVocab.StoreState.NOT_BUILT
    model["name"] = HudRouteVocab.rung_name_in(catalog, HudStorageVocab.store_rung_key(band, branch))
    model["rung_name"] = HudStorageVocab.state_line(state,
        HudStorageVocab.band_build_fraction(band, branch), HudStorageVocab.held_rows_of(band, branch))
    model["offer_build"] = HudStorageVocab.offers_build(band, branch) \
        or (stopped and HudStorageVocab.is_known_unheld_band_store(band, branch))
    model["building"] = state == HudStorageVocab.StoreState.BUILDING
    # A materials-blocked build says what it is waiting on, in amber, where `building, N%` would sit.
    if state == HudStorageVocab.StoreState.BUILDING \
            and HudStorageVocab.band_blocked_on_materials(band, branch):
        model["rung_name"] = HudStorageVocab.materials_line(HudStorageVocab.save_of(band, branch))
        model["rung_warn"] = true
    # While the rack is being built its crew is the builders (it has no keepers yet): the strip's count
    # is keepers + builders, the tile and deposit rows' own reading.
    if state == HudStorageVocab.StoreState.BUILDING:
        model[WorkStrip.ROW_BUILDERS_KEY] = HudStorageVocab.band_builders_staffed(band, branch)

func _build_band_improvement_row(band: Dictionary, model: Dictionary) -> PanelContainer:
    var shell := _site_row_shell(HudWorkVocab.EXTRACT_ROW_HEIGHT, false, Color(0.0, 0.0, 0.0, 0.0))
    var row: PanelContainer = shell[SITE_ROW_SHELL_ROW]
    var col: VBoxContainer = shell[SITE_ROW_SHELL_COLUMN]
    var line: HBoxContainer = shell[SITE_ROW_SHELL_LINE]
    row.set_meta(HudWorkVocab.BAND_IMPROVEMENT_ROW_META, String(model["branch"]))
    row.mouse_filter = Control.MOUSE_FILTER_PASS
    line.add_child(HudWidgets.build_marker_icon(null, "", HudWorkVocab.WORK_ROW_ICON_WIDTH,
        HudWorkVocab.WORK_ROW_FONT_SIZE))
    var title := Label.new()
    title.text = String(model["name"])
    title.clip_text = true
    title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
    title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    title.add_theme_font_size_override("font_size", HudWorkVocab.WORK_ROW_FONT_SIZE)
    title.add_theme_color_override("font_color", HudStyle.INK)
    title.mouse_filter = Control.MOUSE_FILTER_IGNORE
    line.add_child(title)
    _add_for_tribe_mark(line, band, model)
    col.add_child(_build_site_crew_line(HudWorkVocab.site_crew_line(String(model["rung_name"])),
        HudWorkVocab.SITE_CREW_LINE_META, null,
        HudStyle.WARN if bool(model.get("rung_warn", false)) else HudStyle.INK_DIM))
    var body: HBoxContainer = shell[SITE_ROW_SHELL_BODY]
    var branch := String(model["branch"])
    # The Build / Stop slot: Stop while a build is declared on the branch (blocked on wood counts), Build
    # where one is offered. Both ride the crewed row as well as the placeholder, since an unqueue keeps the crew.
    if bool(model.get("building", false)):
        body.add_child(_build_band_improvement_stop_button(band, branch))
    elif bool(model.get("offer_build", false)):
        var build := Button.new()
        build.text = HudStorageVocab.BUILD_BUTTON_LABEL
        build.focus_mode = Control.FOCUS_NONE
        build.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        build.set_meta(HudStorageVocab.BUILD_BUTTON_META, branch)
        HudStyle.apply_button(build, "primary")
        build.pressed.connect(func() -> void:
            _emit_assign_labor(band, HudConst.LABOR_KIND_BAND, 0, -1, -1, "",
                SourceForecast.FLOOR_UNNAMED, branch))
        body.add_child(build)
    if bool(model.get("placeholder", false)):
        # No crew row yet: the row is the offer, and its Build declares the branch's first build.
        return row
    # A READ-ONLY crew (the sim's), on the same strip every other work row wears.
    body.add_child(_build_row_strip(band, model))
    return row

## **THE `for the tribe` MARK** - a row whose crew the tribe levied (`for_tribe` on its labor row), marked
## beside its name on every Band panel: a member's own Work tab and the tribe page's opened lines alike.
func _add_for_tribe_mark(line: HBoxContainer, band: Dictionary, model: Dictionary) -> void:
    if not _row_is_for_tribe(band, model):
        return
    var mark := Label.new()
    var ward := TribeRoster.is_ward(band)
    mark.text = HudTribeVocab.CITY_FOR_MARK if ward else HudTribeVocab.FOR_TRIBE_MARK
    mark.tooltip_text = HudTribeVocab.CITY_FOR_TOOLTIP if ward else HudTribeVocab.FOR_TRIBE_TOOLTIP
    mark.mouse_filter = Control.MOUSE_FILTER_PASS
    mark.add_theme_font_size_override("font_size", HudTribeVocab.MARK_FONT_SIZE)
    mark.add_theme_color_override("font_color", HudStyle.SIGNAL_DEEP)
    mark.set_meta(HudTribeVocab.FOR_TRIBE_MARK_META, true)
    line.add_child(mark)

func _row_is_for_tribe(band: Dictionary, model: Dictionary) -> bool:
    var assignment: Dictionary = {}
    var x := int(model.get("x", -1))
    var y := int(model.get("y", -1))
    match String(model.get("kind", "")):
        SourceForecast.LABOR_KIND_FORAGE:
            assignment = _band_labor.forage_assignment_of(band, x, y)
        SourceForecast.LABOR_KIND_HUNT:
            assignment = _band_labor.hunt_assignment_of(band, String(model.get("herd_id", "")))
        HudConst.LABOR_KIND_EXTRACT:
            assignment = _band_labor.extract_assignment_of(band, x, y, String(model.get("material", "")))
        HudConst.LABOR_KIND_TILE, HudConst.LABOR_KIND_BAND:
            var held: Variant = model.get("assignment", {})
            assignment = held if held is Dictionary else {}
    return bool(assignment.get(HudTribeVocab.ROW_FOR_TRIBE, false))

## **THE STOP BUTTON OF A BAND IMPROVEMENT'S BUILD** - the Build button's slot while a build is declared.
## Ghost chrome in DANGER ink, like the panel's other destructive controls; no confirm, since `unqueue`
## keeps the meter and the crew.
func _build_band_improvement_stop_button(band: Dictionary, branch: String) -> Button:
    var stop := Button.new()
    stop.text = HudStorageVocab.STOP_BUTTON_LABEL
    stop.tooltip_text = HudStorageVocab.STOP_BUTTON_TOOLTIP
    stop.focus_mode = Control.FOCUS_NONE
    stop.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    stop.set_meta(HudStorageVocab.STOP_BUTTON_META, branch)
    HudStyle.apply_button(stop, "ghost")
    stop.add_theme_color_override("font_color", HudStyle.DANGER)
    stop.pressed.connect(func() -> void: _emit_band_improvement_unqueue(band, branch))
    return stop

## `unqueue <faction> <band_id> branch=<id>`: a band improvement is addressed by its band and branch, no
## tile. `material` carries the branch into the overlay's `pending_key` (the slot a band row keys on); the
## command builder reads neither it nor `kind`.
func _emit_band_improvement_unqueue(band: Dictionary, branch: String) -> void:
    emit_signal("unqueue_requested", {
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "band_id": int(band.get("band_id", HudConst.NO_BAND_ID)),
        "x": -1, "y": -1, "herd_id": "", "road": false,
        "branch": branch, "material": branch,
        "kind": HudConst.LABOR_KIND_BAND,
        "pending_entity": int(band.get("entity", -1)),
    })

## **ONE TILE CREW'S ROW** -- a site row's shell (`_site_row_shell`) carrying the catalog's name for the
## branch and its rung, the keeping mark off the standing bill, the crew count and, on a far posting, the
## party block a deposit crew draws, and the strip's ladder chip, which opens the tile branch's step card
## (`RungCardController.open_tile_track`). No stepper and no inspector: the crew is set from the tile card's
## `Assign crew ▸` sheet.
func _build_tile_row(band: Dictionary, model: Dictionary) -> PanelContainer:
    var tile: Vector2i = model["tile"]
    var branch := String(model["branch"])
    var improvement: Dictionary = model["tile_row"]
    var assignment: Dictionary = model["assignment"]
    var shell := _site_row_shell(HudWorkVocab.EXTRACT_ROW_HEIGHT, false, Color(0.0, 0.0, 0.0, 0.0))
    var row: PanelContainer = shell[SITE_ROW_SHELL_ROW]
    var col: VBoxContainer = shell[SITE_ROW_SHELL_COLUMN]
    var line: HBoxContainer = shell[SITE_ROW_SHELL_LINE]
    row.set_meta(HudWorkVocab.TILE_ROW_META, "%d,%d:%s" % [tile.x, tile.y, branch])
    row.mouse_filter = Control.MOUSE_FILTER_PASS
    # The icon slot wears the mark of the branch's built rung (read off the catalog); a branch whose rung has
    # no art keeps an empty slot so the name stays in the site rows' column.
    var row_ladder := HudTileVocab.tile_ladder(_topbar.ladder_rungs() if _topbar != null else [])
    var row_mark := HudTileVocab.branch_mark(row_ladder, branch)
    var row_icon := HudWidgets.build_marker_icon(HudSprites.for_mark(row_mark), "",
        HudWorkVocab.WORK_ROW_ICON_WIDTH, HudWorkVocab.WORK_ROW_FONT_SIZE)
    row_icon.set_meta(HudWorkVocab.TILE_ROW_MARK_META, row_mark)
    line.add_child(row_icon)
    var title := Label.new()
    title.text = String(model["name"])
    title.clip_text = true
    title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
    title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    title.add_theme_font_size_override("font_size", HudWorkVocab.WORK_ROW_FONT_SIZE)
    title.add_theme_color_override("font_color", HudStyle.INK)
    title.mouse_filter = Control.MOUSE_FILTER_IGNORE
    line.add_child(title)
    _add_for_tribe_mark(line, band, model)
    col.add_child(_build_site_crew_line(HudWorkVocab.site_crew_line(String(model["rung_name"]))))
    # Line three of a built store: what the pit holds (the row's pill-line slot is free on a tile row).
    var stored := HudWorkVocab.stored_line(improvement)
    if stored != "":
        var stored_line := _build_working_yield_line(stored,
            HudStyle.WARN if HudWorkVocab.stored_line_is_warn(improvement) else HudStyle.INK_DIM,
            HudWorkVocab.WORK_ROW_STORED_META)
        (stored_line.get_child(0) as Label).tooltip_text = HudWorkVocab.stored_line_tooltip(improvement,
            _band_labor.band_label_for_id(int(improvement.get("store_owner_band", HudConst.NO_BAND_ID))))
        col.add_child(stored_line)
    var party := SourceForecast.party_readout(assignment)
    if SourceForecast.party_is_posted(party):
        var lines: Array[String] = HudWorkVocab.party_block_lines(party, HudWorkVocab.TILE_CREW_NOUN,
            HudWorkVocab.WORK_ROW_PARTY_WALK_TARGET_TILE)
        for party_line in lines:
            col.add_child(_build_working_yield_line(party_line, HudStyle.INK_DIM,
                HudWorkVocab.WORK_ROW_PARTY_META))
    var strip_row := _tile_strip_row(model, improvement, tile, branch)
    (shell[SITE_ROW_SHELL_BODY] as HBoxContainer).add_child(_build_row_strip(band, strip_row))
    return row

## The strip row of a tile crew's row (and of the crew sheet): the keeping mark off the standing bill and
## the crew, and the ladder chip (`_put_tile_ladder_chip`). A tile crew has no floor, so that part draws nothing.
func _tile_strip_row(model: Dictionary, improvement: Dictionary, tile: Vector2i, branch: String) -> Dictionary:
    var kept := float(improvement.get("upkeep_supplied", SourceForecast.NO_UPKEEP_DEMAND))
    var demand := float(improvement.get("upkeep_demand", SourceForecast.NO_UPKEEP_DEMAND))
    var tools_short := SourceForecast.upkeep_tools_short(improvement,
        HudComposeVocab.BARE_FORECAST_PREFIX)
    var strip_row := model.duplicate()
    strip_row["keep_kept"] = kept
    strip_row["keep_demand"] = demand
    strip_row["keep_tools_short"] = tools_short
    strip_row["keep_tools_named"] = _site_short_tool_names(improvement) if tools_short else ""
    strip_row["tending"] = HudWorkVocab.tending_of(improvement,
        HudComposeVocab.BARE_FORECAST_PREFIX, "")
    _put_tile_standing_mark(strip_row, improvement, tile, branch)
    _put_tile_ladder_chip(strip_row, improvement, tile, branch, int(model.get("workers", 0)))
    return strip_row

## **THE TILE ROW'S STANDING-RUNG MARK** -- the harvest rows' twin (`_work_source_rung`): the rung the tile
## STANDS on, in the strip's rung slot, when it is a built rung above the branch root and carries art in
## `HudTileVocab.RUNG_MARKS`. At the root rung (nothing built) the row has none, as a wild source has none.
func _put_tile_standing_mark(strip_row: Dictionary, improvement: Dictionary, tile: Vector2i,
        branch: String) -> void:
    var ladder := HudTileVocab.tile_ladder(_topbar.ladder_rungs() if _topbar != null else [])
    if ladder.is_empty():
        return
    var site := HudTileVocab.site_of(improvement, ladder, branch, tile.x, tile.y)
    var rows := HudDepositVocab.branch_ladder(ladder, branch)
    var held := String(site.get("rung", ""))
    if HudDepositVocab.ladder_order_of(rows, held) <= HudDepositVocab.catalog_order(
            HudTileVocab.root_entry(ladder, branch)):
        return
    for entry in rows:
        if HudDepositVocab.catalog_rung_key(entry) != held:
            continue
        var mark := HudTileVocab.rung_mark(entry)
        if mark == "":
            return
        strip_row["rung_glyph"] = FoodIcons.for_policy(HudDepositVocab.catalog_verb(entry))
        strip_row["rung_sprite"] = mark
        strip_row["rung_tooltip"] = HudWorkVocab.WORK_ROW_RUNG_TILE_TOOLTIP_FORMAT \
            % HudDepositVocab.ladder_rung_name(ladder, held)
        return

## **THE TILE ROW'S LADDER CHIP** -- the deposit row's twin, off the tile branch's catalog rows: a build
## declared on the improvement shows the verb being raised, otherwise the rung a press could land right now
## is offered (a missing crew is forgiven: the card the chip opens is what names it).
func _put_tile_ladder_chip(strip_row: Dictionary, improvement: Dictionary, tile: Vector2i,
        branch: String, crew: int) -> void:
    var ladder := HudTileVocab.tile_ladder(_topbar.ladder_rungs() if _topbar != null else [])
    if ladder.is_empty():
        return
    var site := HudTileVocab.site_of(improvement, ladder, branch, tile.x, tile.y)
    var next_entry := HudDepositVocab.ladder_next_entry(ladder, site)
    if HudDepositVocab.is_queued(site) and not next_entry.is_empty():
        var verb := HudDepositVocab.catalog_verb(next_entry)
        strip_row["building_glyph"] = FoodIcons.for_policy(verb)
        strip_row["building_sprite"] = _rung_or_verb_mark(next_entry, verb)
        strip_row["building_name"] = HudDepositVocab.catalog_display_name(next_entry)
        strip_row["building_policy"] = verb
        strip_row["building_progress"] = HudDepositVocab.build_fraction_of(site)
        strip_row[WorkStrip.ROW_BUILDERS_KEY] = SourceForecast.build_crew_staffed(improvement,
            SourceForecast.BARE_SOURCE_PREFIX)
        strip_row[WorkStrip.ROW_BUILD_TIP_KEY] = DetailFormat.build_crew_tooltip(improvement,
            SourceForecast.BARE_SOURCE_PREFIX, _item_display_names, false)
        return
    var tile_info := {"x": tile.x, "y": tile.y, "belief": _band_labor.tile_belief_at(tile.x, tile.y)}
    var ready := RungGates.tile_rung_ready(site, ladder, _player_knowledge(),
        _topbar.knowledge_labels() if _topbar != null else {}, crew, tile_info)
    if not ready.is_empty():
        strip_row["ready_glyph"] = FoodIcons.for_policy(HudDepositVocab.catalog_verb(ready))
        strip_row["ready_sprite"] = _rung_or_verb_mark(ready, HudDepositVocab.catalog_verb(ready))
        strip_row["ready_name"] = HudDepositVocab.catalog_display_name(ready)

## **ONE WORKING'S ROW — a harvest or hunt row's shape** (the site rows' shell, `_site_row_shell`).
## Line one is the icon (the MATERIAL's mark), the name (`Wood · 2 tiles SE`, one ink — it names the
## working, the rung is line two's) and the work strip at the row's trailing end (`_extract_strip_row`
## through `_build_row_strip`: the ladder chip, the `⚠`, the crew number over its bar); line two is the
## rung it stands on; line three its YIELD (`_working_yield_text`), or the loan / dig-load line; line four
## the `Priority` pill.
##
## **A CLICK ON THE ROW OPENS THE WORKING'S COMPOSE SHEET** (`_open_source_sheet`), as a harvest row's
## does; the sheet's `Stop working here` is where the working is put down, so the row carries no `✕`
## and no stepper. The strip's own buttons stop the press and open the rung card.
func _build_extract_row(band: Dictionary, model: Dictionary) -> PanelContainer:
    var tile: Vector2i = model["tile"]
    var deposit: Dictionary = model["deposit"]
    var material := String(model["material"])
    var ladder := _deposit_ladder()
    var cutters := int(model.get("workers", 0))
    var useful := _workings_roster_max_useful(band, model)
    var row_floor := _band_labor.floor_for_extract(band, tile.x, tile.y, material) \
        if HudDepositVocab.renews(deposit) else SourceForecast.FLOOR_UNNAMED
    var value_ink := HudDepositVocab.deposit_value_color(deposit, ladder, cutters, useful, row_floor)
    var dig_assignment := _band_labor.extract_assignment_of(band, tile.x, tile.y, material)
    var load_line := HudWorkVocab.dig_load_line(dig_assignment, material)
    var shell := _site_row_shell(HudWorkVocab.EXTRACT_ROW_HEIGHT - _chief_row_pill_saving(model) \
        + (HudWorkVocab.WORK_ROW_PARTY_LINE_HEIGHT if load_line != "" else 0.0),
        false,
        HudStyle.WARN if value_ink == HudStyle.WARN else Color(0.0, 0.0, 0.0, 0.0))
    var row: PanelContainer = shell[SITE_ROW_SHELL_ROW]
    var col: VBoxContainer = shell[SITE_ROW_SHELL_COLUMN]
    var line: HBoxContainer = shell[SITE_ROW_SHELL_LINE]
    row.set_meta(HudWorkVocab.WORKINGS_ROSTER_ROW_META, "%d,%d:%s" % [tile.x, tile.y, material])
    row.mouse_filter = Control.MOUSE_FILTER_STOP
    row.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
    row.tooltip_text = _workings_roster_tooltip(band, model, cutters)
    # A click opens the working's sheet, as a forage or hunt row's does (issue #877).
    row.gui_input.connect(func(event: InputEvent) -> void:
        if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
            _open_source_sheet(model))
    # The material's bundled art (`hud/wood.png`, `hud/stone.png`, the one the order lines draw), sized as the
    # forage and hunt rows size theirs; the emoji is only the fallback when the texture does not load.
    line.add_child(HudWidgets.build_marker_icon(HudSprites.for_mark(material), FoodIcons.for_material(material),
        HudWorkVocab.WORK_ROW_ICON_WIDTH, HudWorkVocab.WORK_ROW_FONT_SIZE))
    var title := Label.new()
    title.text = String(model["name"])
    title.clip_text = true
    title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
    title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    title.add_theme_font_size_override("font_size", HudWorkVocab.WORK_ROW_FONT_SIZE)
    title.add_theme_color_override("font_color", HudStyle.INK)
    title.mouse_filter = Control.MOUSE_FILTER_IGNORE
    title.set_meta(HudWorkVocab.WORKINGS_ROW_NAME_META, title.text)
    line.add_child(title)
    _add_for_tribe_mark(line, band, model)
    var rung_name := HudDepositVocab.ladder_rung_name(ladder, HudDepositVocab.rung_of(deposit))
    var floor := row_floor
    col.add_child(_build_site_crew_line(HudWorkVocab.site_crew_line(
        rung_name if rung_name != "" else HudWorkVocab.SITE_CREW_RUNG_WILD)))
    var extract_lent := int(model.get("lent_to_hunt", 0))
    if extract_lent > 0:
        # A donor working: line three is the loan, in warn ink, in place of the yield it is not making.
        var lent_line := _build_working_yield_line(
            HudWorkVocab.WORK_ROW_LENT_LINE_FORMAT % extract_lent, HudStyle.WARN,
            HudWorkVocab.WORK_ROW_LENT_LINE_META)
        col.add_child(lent_line)
    else:
        col.add_child(_build_working_yield_line(_working_yield_text(band, model, deposit, ladder,
            cutters, useful, floor), value_ink))
    if load_line != "":
        var load_node := _build_working_yield_line(load_line, HudStyle.INK_DIM,
            HudWorkVocab.DIG_LOAD_LINE_META)
        col.add_child(load_node)
    # A chief's row drops its own Priority chip: the order's Priority governs.
    if HudOrdersVocab.row_order_kind(model) == "":
        col.add_child(_build_pill_line(band, model, true))
    (shell[SITE_ROW_SHELL_BODY] as HBoxContainer).add_child(_build_row_strip(band,
        _extract_strip_row(model, deposit, ladder, cutters), deposit))
    return row

## **A WORKING'S STRIP ROW** — the work-row vocabulary the strip reads, filled from the `deposits` row and
## the catalog: the next rung on offer (`⌃` + its verb glyph), the build in flight on this working, and
## the site's keeping. A working has no floor mark and no standing-rung mark, so those stay empty.
func _extract_strip_row(model: Dictionary, deposit: Dictionary, ladder: Array[Dictionary],
        cutters: int) -> Dictionary:
    var row := model.duplicate()
    var rung_after := HudDepositVocab.catalog_display_name(
        HudDepositVocab.ladder_next_entry(ladder, deposit)) \
        if HudDepositVocab.is_queued(deposit) else ""
    var tools_short := SourceForecast.upkeep_tools_short(deposit, HudComposeVocab.BARE_FORECAST_PREFIX)
    row["keep_kept"] = HudDepositVocab.upkeep_supplied_of(deposit)
    row["keep_demand"] = HudDepositVocab.upkeep_demand_of(deposit)
    row["keep_tools_short"] = tools_short
    row["keep_tools_named"] = _site_short_tool_names(deposit) if tools_short else ""
    row["tending"] = HudWorkVocab.tending_of(deposit, HudComposeVocab.BARE_FORECAST_PREFIX, rung_after)
    var meter := HudDepositVocab.build_fraction_of(deposit)
    var climbing := HudDepositVocab.is_queued(deposit) \
        or (meter > HudDepositVocab.METER_UNSTARTED and meter < HudDepositVocab.METER_COMPLETE)
    var next_entry := HudDepositVocab.ladder_next_entry(ladder, deposit)
    if climbing and not next_entry.is_empty():
        var verb := HudDepositVocab.catalog_verb(next_entry)
        row["building_glyph"] = FoodIcons.for_policy(verb)
        row["building_sprite"] = _verb_mark(verb)
        row["building_policy"] = verb
        row["building_progress"] = meter
        # The working's own build crew (`builders_staffed` on its `deposits` row) and the hover it states.
        row[WorkStrip.ROW_BUILDERS_KEY] = SourceForecast.build_crew_staffed(deposit,
            SourceForecast.BARE_SOURCE_PREFIX)
        row[WorkStrip.ROW_BUILD_TIP_KEY] = DetailFormat.build_crew_tooltip(deposit,
            SourceForecast.BARE_SOURCE_PREFIX, _item_display_names, false)
    else:
        var ready := RungGates.deposit_rung_ready(deposit, ladder, _player_knowledge(),
            _topbar.knowledge_labels() if _topbar != null else {}, cutters)
        if not ready.is_empty():
            row["ready_glyph"] = FoodIcons.for_policy(HudDepositVocab.catalog_verb(ready))
            row["ready_sprite"] = _verb_mark(HudDepositVocab.catalog_verb(ready))
    return row

## The `HudSprites` mark id for an improvement verb, `""` where the verb has no art (the chip then keeps
## its text glyph). The mark id IS the verb, so this only asks whether a texture stands behind it.
static func _verb_mark(verb: String) -> String:
    return verb.strip_edges().to_lower() if HudSprites.for_policy(verb) != null else ""

## A tile-branch rung's own mark where it has one (`storage_pit`, `monument`), else its verb's.
static func _rung_or_verb_mark(entry: Dictionary, verb: String) -> String:
    var mark := HudTileVocab.rung_mark(entry)
    return mark if mark != "" else _verb_mark(verb)

## **THE GROUNDWORK ROW'S YIELD LINE** — what this band's crew takes (`+0.30 wood /turn`, off the band's
## own `extract` row through `SourceForecast.source_yield_readout`, the harvest row's accounts
## composer), then every clause the working's value states after its rung
## (`HudDepositVocab.deposit_row_qualifiers` — the build in flight, idle, over-cut or runway, the
## hazard), then the floor where the ground renews. The rung itself is line two's.
func _working_yield_text(band: Dictionary, model: Dictionary, deposit: Dictionary,
        ladder: Array[Dictionary], cutters: int, useful: int, floor: float) -> String:
    var tile: Vector2i = model["tile"]
    var assignment := _band_labor.extract_assignment_of(band, tile.x, tile.y,
        String(model["material"]))
    var parts: Array[String] = []
    if bool(assignment.get("has_yield", false)):
        var yld := SourceForecast.source_yield_readout(assignment, HudConst.LABOR_KIND_EXTRACT,
            HudDepositVocab.published_useful_cutters(assignment))
        var accounts := SourceForecast.yield_components(0.0, 0.0,
            SourceForecast.row_zero_account(assignment, HudConst.LABOR_KIND_EXTRACT),
            yld.get("material_rows", []))
        # A material term carries no rate suffix of its own (`+0.30 wood`); this line is a RATE, so it
        # takes the food headline's ` /turn`.
        if accounts != "":
            parts.append(accounts + SourceForecast.YIELD_PER_TURN_SUFFIX)
    parts.append_array(HudDepositVocab.deposit_row_qualifiers(deposit, ladder, cutters, useful, floor))
    if floor != SourceForecast.FLOOR_UNNAMED:
        # The EFFECTIVE floor: a rung that cannot reach below its own floor fraction leaves that much
        # standing whatever the dial says (`HudDepositVocab.composed_floor`).
        parts.append(HudComposeVocab.FLOOR_VALUE_FORMAT % SourceForecast.floor_percent(
            HudDepositVocab.composed_floor(deposit, floor)))
    return HudWorkVocab.WORK_INSPECT_SENTENCE_SEPARATOR.join(parts)

## The yield line itself — the accounts line's indent and quiet type, its ink the working value's own
## (`deposit_value_color`: WARN where it carries a hazard). It elides and states its whole self on its
## hover; PASS, so the row's own click still reaches the row.
func _build_working_yield_line(text: String, ink: Color,
        meta: StringName = HudWorkVocab.WORK_ROW_ACCOUNTS_META) -> MarginContainer:
    var margin := MarginContainer.new()
    margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
    margin.add_theme_constant_override("margin_left", HudWorkVocab.WORK_ROW_ACCOUNTS_INDENT)
    var label := Label.new()
    label.text = text
    label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
    label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    label.add_theme_color_override("font_color", ink)
    label.add_theme_font_size_override("font_size", HudWorkVocab.ALLOC_SECTION_FONT_SIZE)
    HudWidgets.set_label_tooltip(label, text)
    label.mouse_filter = Control.MOUSE_FILTER_PASS
    label.set_meta(meta, text)
    margin.add_child(label)
    return margin

## **THE ROW'S PRIORITY MARK** (`docs/plan_site_crews.md` §2.4 as amended): `Priority` where the row
## has a crew to rank (a harvest, hunt or working row — never a road). It CYCLES and sends the site's own
## address (`Main.site_address`); a declared build ranks by this same one mark.
func _add_priority_pills(line: Container, band: Dictionary, model: Dictionary,
        with_priority: bool) -> void:
    if with_priority:
        line.add_child(_build_priority_pill(HudWorkVocab.WORK_ROW_PRIORITY_PILL_FORMAT,
            String(model.get("priority", HudWorkVocab.WORK_PRIORITY_NORMAL)),
            HudWorkVocab.WORK_ROW_PRIORITY_PILL_META, HudWorkVocab.WORK_ROW_PRIORITY_PILL_TOOLTIP,
            func(level: String) -> void: _commit_work_priority(band, model, level)))
        # **A STATIC `Max N` CHIP** (#871), only while the player set a Max - a label, not a control.
        if int(model.get("max_workers", 0)) > 0:
            line.add_child(HudWidgets.build_max_chip(int(model.get("max_workers", 0))))

## **THE ROW'S PILL LINE** — `Priority` on a line of its own under the row, so the pill takes no width
## from a line of text above it.
func _build_pill_line(band: Dictionary, model: Dictionary, with_priority: bool) -> MarginContainer:
    var margin := MarginContainer.new()
    margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
    margin.add_theme_constant_override("margin_left", HudWorkVocab.WORK_ROW_ACCOUNTS_INDENT)
    margin.set_meta(HudWorkVocab.WORK_ROW_PILL_LINE_META, true)
    # **A FLOW, NOT A ROW — THE PILLS WRAP RATHER THAN SET THE ROW'S MINIMUM WIDTH.** An HBox reported the
    # sum of its pills (`Priority` + `Max N`, ~150px) as the left column's minimum, which the
    # strip then sat beside: the whole row asked for more than the zone and every right-hand control
    # (strip, crew bar, `⋮`) was clipped. A flow's minimum is its widest single pill.
    var line := HFlowContainer.new()
    line.mouse_filter = Control.MOUSE_FILTER_IGNORE
    line.add_theme_constant_override("h_separation", HudWorkVocab.WORK_ROW_SEPARATION)
    line.add_theme_constant_override("v_separation", HudWorkVocab.WORK_ROW_SEPARATION)
    margin.add_child(line)
    _add_priority_pills(line, band, model, with_priority)
    return margin


## **THE ROW'S RUNG LINE** — the rung the site stands on, indented onto the name's column in the
## accounts' quiet register. It ELIDES and states its whole self on its hover.
func _build_site_crew_line(text: String,
        meta: StringName = HudWorkVocab.SITE_CREW_LINE_META, split: Control = null,
        ink: Color = HudStyle.INK_DIM) -> MarginContainer:
    var margin := MarginContainer.new()
    margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
    margin.add_theme_constant_override("margin_left", HudWorkVocab.WORK_ROW_ACCOUNTS_INDENT)
    var line := HBoxContainer.new()
    line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    line.mouse_filter = Control.MOUSE_FILTER_IGNORE
    line.add_theme_constant_override("separation", HudWorkVocab.WORK_ROW_SEPARATION)
    margin.add_child(line)
    # **THE FACTION PAGE'S BY WORK LIST TAGS EACH ROW WITH ITS BAND**, in READY ink leading line two (`Stagmoor · Wild`).
    # Empty everywhere else, so the band and tribe pages draw exactly what they did.
    if _site_row_band_tag != "":
        var tag := Label.new()
        tag.text = HudFactionWorkVocab.BAND_TAG_FORMAT % _site_row_band_tag
        tag.add_theme_color_override("font_color", HudStyle.READY)
        tag.add_theme_font_size_override("font_size", HudWorkVocab.ALLOC_SECTION_FONT_SIZE)
        tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
        tag.set_meta(HudFactionWorkVocab.BAND_TAG_META, _site_row_band_tag)
        line.add_child(tag)
    var label := Label.new()
    label.text = text
    label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
    label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    label.add_theme_color_override("font_color", ink)
    label.add_theme_font_size_override("font_size", HudWorkVocab.ALLOC_SECTION_FONT_SIZE)
    HudWidgets.set_label_tooltip(label, text)
    label.mouse_filter = Control.MOUSE_FILTER_PASS
    label.set_meta(meta, text)
    line.add_child(label)
    # **THE CREW SPLIT RIDES THE END OF THIS LINE, under the stepper above it** — one mark per worker,
    # the tending share off the row's own `keep_hands`. It shares the line with the rung word rather than
    # taking a line of its own, so the row's reserved height does not move; both halves expand, the
    # marks fitting themselves to the width they are given (`CrewSplitMarks`).
    if split != null:
        split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        line.add_child(split)
    return margin

## **THE CREW BAR FOR A WORK-TAB ROW** (#871) - keepers / with gear / bare, the three counts the sim
## struck for the row (`keepers_staffed` / `kitted_staffed` / `bare_staffed`), or `null` on a row with no
## crew to draw (a need row, an empty crew). The hover words are `HudWorkVocab.crew_bar_words`.
func _crew_bar_for_model(model: Dictionary) -> Control:
    if bool(model.get("need_row", false)):
        return null
    return _crew_bar(int(model.get("keepers_staffed", 0)), int(model.get("kitted_staffed", 0)),
        int(model.get("bare_staffed", 0)), String(model.get("kit_names", "")),
        int(model.get("hold_crew", 0)))

## The bar itself. A crew of zero still draws no marks but states `Nobody here this turn` on its hover,
## so the row never goes silent about why it is empty.
func _crew_bar(keepers: int, kitted: int, bare: int, kit_names: String, hold_crew: int) -> Control:
    return CrewSplitMarks.build(keepers, kitted, bare, kit_names, hold_crew, false)


# ---- the work strip: ONE control on every row with a crew and on the same source's sheet ------------

## The strip for one row model. `deposit` is the `deposits` row of a working, whose ladder opens the
## deposit track instead of the plant / animal one.
func _build_row_strip(band: Dictionary, row: Dictionary, deposit: Dictionary = {}) -> Control:
    var strip := WorkStrip.build(
        WorkStrip.model_from_row(row), strip_handlers(band, row, deposit))
    strip.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
    var hands_line := WorkStrip.build_hands_line(WorkStrip.model_from_row(row))
    if hands_line == null:
        return strip
    # The sentence rides its own line under the strip; only a row that has one is wrapped.
    var column := VBoxContainer.new()
    column.add_theme_constant_override("separation", 0)
    column.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
    column.add_child(strip)
    column.add_child(hands_line)
    return column

## What the strip's two buttons do: both open the SAME rung card, from a row or from a sheet.
func strip_handlers(band: Dictionary, row: Dictionary, deposit: Dictionary = {},
        wire_source: Dictionary = {}, tribe: Dictionary = {}) -> Dictionary:
    var source := _bare_patch_of(wire_source) \
        if String(row.get("kind", "")) == SourceForecast.LABOR_KIND_FORAGE else wire_source
    if String(row.get("kind", "")) == HudConst.LABOR_KIND_TILE:
        var tile_x := int(row.get("x", -1))
        var tile_y := int(row.get("y", -1))
        var tile_branch := String(row.get("branch", ""))
        return {
            "on_ladder": func(anchor: Control) -> void:
                _rung.open_tile_track(band, {"x": tile_x, "y": tile_y}, tile_branch,
                    _band_labor.tile_rows_held(tile_x, tile_y, tile_branch), anchor, tribe),
            "on_ring": func(_anchor: Control) -> void: pass,
        }
    return {
        "on_ladder": func(anchor: Control) -> void:
            if deposit.is_empty():
                _rung.open_track(band, row, anchor, source)
            else:
                _rung.open_deposit_track(band, deposit, int(row.get("workers", 0)), anchor),
        "on_ring": func(anchor: Control) -> void: _rung.open_ring_card(band, row, anchor, source),
    }

## **A SOURCE'S WORK-STRIP ROW, FOR THE SHEET** — `{row, deposit}`: the row dictionary the Work tab
## would draw for this source, in the vocabulary `WorkStrip.model_from_row` reads. Both a worked source
## and one the band does not work yet go through the SAME producer (`_work_source_model`), the second
## from an empty assignment (crew 0), so the sheet and the row can never disagree.
##
## `source` is the wire source the SHEET renders from (the herd, or the tile's `patch_`-prefixed cross-ref):
## the row is read off it rather than off the board's lookups, so a sheet never draws its strip from a
## different dictionary than the readout beside it.
func source_strip_row(band: Dictionary, kind: String, x: int, y: int, herd_id: String,
        material: String, source: Dictionary = {}) -> Dictionary:
    if kind == HudConst.LABOR_KIND_EXTRACT:
        var deposit: Dictionary = source if not source.is_empty() \
            else _band_labor.find_deposit(x, y, material)
        if deposit.is_empty():
            return {}
        var model := {}
        for candidate in _extract_source_models(band):
            var tile: Vector2i = (candidate as Dictionary)["tile"]
            if tile == Vector2i(x, y) and String((candidate as Dictionary)["material"]) == material:
                model = candidate
        if model.is_empty():
            model = _unworked_extract_model(deposit, x, y, material)
        return {"row": _extract_strip_row(model, deposit, _deposit_ladder(),
            int(model.get("workers", 0))), "deposit": deposit}
    var key := _band_labor.pending_key(kind, x, y, herd_id)
    var merged: Dictionary = _band_labor.effective_worker_map(band).get(key, {})
    var m: Dictionary = merged if not merged.is_empty() else {"kind": kind, "x": x, "y": y,
        "herd_id": herd_id, "workers": 0, "floor": SourceForecast.DEFAULT_HARVEST_FLOOR,
        "improvement": ""}
    var is_need := kind == SourceForecast.LABOR_KIND_HUNT and bool(m.get("move_with_herd", false))
    return {"row": _work_source_model(band, key, m, kind, is_need,
        _bare_patch_of(source) if kind == SourceForecast.LABOR_KIND_FORAGE else source),
        "deposit": {}}

## A tile card's `patch_`-prefixed cross-ref as the BARE-keyed patch the board's lookup holds, so one
## reader (`HudComposeVocab.BARE_FORECAST_PREFIX`) serves both. `{}` stays `{}`.
func _bare_patch_of(tile_info: Dictionary) -> Dictionary:
    var bare := {}
    var prefix := HudComposeVocab.FORAGE_FORECAST_PREFIX
    for field in tile_info:
        var name := String(field)
        if name.begins_with(prefix):
            bare[name.substr(prefix.length())] = tile_info[field]
    if not bare.is_empty():
        bare["x"] = tile_info.get("x", -1)
        bare["y"] = tile_info.get("y", -1)
    return bare

## A working the band holds no row on, in the shape `_extract_source_models` gives a held one.
func _unworked_extract_model(deposit: Dictionary, x: int, y: int, material: String) -> Dictionary:
    var key := _band_labor.pending_key(HudConst.LABOR_KIND_EXTRACT, x, y, "", material)
    var model := {"kind": HudConst.LABOR_KIND_EXTRACT, "tile": Vector2i(x, y), "material": material,
        "deposit": deposit, "key": key, "x": x, "y": y, "herd_id": "", "workers": 0,
        "name": material.capitalize()}
    _put_staffed_fields(model, {}, {})
    return model

## The sheet's `Show on map`: recentre the camera on the source and change nothing else. A herd is found
## at its LIVE tile (herds migrate). The selection is untouched, so the open sheet stays open.
func show_source_on_map(kind: String, x: int, y: int, herd_id: String) -> void:
    if kind == SourceForecast.LABOR_KIND_HUNT:
        var herd := _band_labor.find_world_herd(herd_id)
        x = int(herd.get("x", x))
        y = int(herd.get("y", y))
    if x >= 0 and y >= 0:
        emit_signal("alert_focus_requested", x, y)

## **A CLICK ON A SOURCE'S ROW OPENS ITS SHEET** (issue #877): select the source exactly as `Jump to
## source` does, then ask the HUD to open the compose sheet on it. The sheet is a different surface
## from this controller's, so the request leaves as a signal and `Hud` relays it.
func _open_source_sheet(model: Dictionary) -> void:
    _focus_work_source(model)
    source_sheet_requested.emit(String(model.get("kind", "")), int(model.get("x", -1)),
        int(model.get("y", -1)), String(model.get("herd_id", "")), String(model.get("material", "")))

## **ONE PRIORITY PILL** — `Priority: High` / `Build: Normal`, a text-only ghost button that CYCLES the
## level on a press. No optimistic write: both marks are captured live, so the new level arrives on the
## command's own recapture.
func _build_priority_pill(format: String, level: String, meta: StringName, tooltip: String,
        on_pick: Callable) -> Button:
    var pill := Button.new()
    pill.text = HudWorkVocab.work_priority_pill_text(format, level)
    pill.set_meta(meta, HudWorkVocab.work_priority_of(level))
    pill.tooltip_text = tooltip
    pill.focus_mode = Control.FOCUS_NONE
    pill.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
    HudStyle.apply_button(pill, "ghost")
    HudWidgets.compact(pill, HudWorkVocab.ALLOC_SECTION_FONT_SIZE, HudWorkVocab.WORK_PAGER_PADDING_V,
        HudWorkVocab.WORK_ROW_PILL_PADDING_H)
    pill.add_theme_color_override("font_color", HudWorkVocab.work_priority_ink(level))
    pill.pressed.connect(func() -> void: on_pick.call(HudWorkVocab.next_work_priority(level)))
    return pill

## ⛔ **THE TAKE CREW ON ONE WORKING — the CREW gate's whole input, and the one thing the `deposits`
## row cannot state.** A working publishes no crew; it is held by whichever band has an `extract` row
## on the `(tile, material)` pair, which is the same membership test `_workings_roster_models` filters
## on — so this asks the BAND, keyed through the pair for that function's reason (a tile-keyed read
## would hand the Wood crew's hands to the Stone row beside it).
##
## **PENDING-AWARE**, the rule every readout on this panel follows, and here it is also the CORRECT
## reading rather than merely the kind one: `handle_assign_labor` mutates the band's `LaborAllocation`
## the moment the command arrives, so a crew staffed this frame is a crew the deposit verb sent the
## next frame will find.
func _workings_roster_cutters(band: Dictionary, model: Dictionary) -> int:
    var tile: Vector2i = model["tile"]
    return _band_labor.effective_extract_workers(band, tile.x, tile.y, String(model["material"]))

## ⛔ **THE MOST CUTTERS THIS BAND'S ROW CAN USE, GEAR INCLUDED** — the other half of the roster's
## waste question, and the reason it is asked here rather than inside the composer: a working
## publishes no crew AND no band's kit or floor, so the cap comes off the band's own `extract` row or
## not at all. It is the sim's `usefulCutters` (`HudDepositVocab.published_useful_cutters`), the rule
## the compose sheet's `+` caps at — never a client quotient over the bare `perWorkerBiomass`, which a
## geared crew out-cuts. A band with no row here reads `CUTTERS_UNCAPPED`.
func _workings_roster_max_useful(band: Dictionary, model: Dictionary) -> int:
    var tile: Vector2i = model["tile"]
    # ⛔ **NEVER `workers_needed` HERE.** On an `extract` row that field is the take INVERTED
    # (`workers_needed_for_take`, clamped into `[1, crew]`), so it can never exceed the crew already
    # standing — a `+` gated on it is dead the moment the crew takes anything. That is what greyed a
    # one-forester deadfall's `+` beside a sheet offering two. `useful_cutters` is the working's
    # "most hands that still help" (`docs/plan_site_crews.md` §4), the compose sheet reads it on the
    # row's own composition, and the map's band source list reads it too.
    return HudDepositVocab.published_useful_cutters(_band_labor.extract_assignment_of(
        band, tile.x, tile.y, String(model["material"])))

## **THE DEPOSIT BRANCHES' CATALOG, as ordered rows** — `SubsistenceSection.ladderRungs`, per world.
## `[]` before any snapshot has arrived, which every consumer renders as *no ladder to show* rather
## than as branches with nothing on them.
func _deposit_ladder() -> Array[Dictionary]:
    return _rung.deposit_ladder()






## One mark beside a pool card's name, at the name's own size. Shared so the states cannot be drawn
## at different sizes on one row.
##
## **THE INK IS AN ARGUMENT BECAUSE THE SLOT CARRIES THREE STATES** (issues #715, #716): a WORK
## shortfall wears the WARN amber, and the info mark (tools short on a covered pool, or a spare hand)
## wears `HudStyle.INK_DIM` — ordinary secondary ink,
## claiming no severity — so it cannot be mistaken for something being lost. Not `SIGNAL`, whose
## documented meaning is *calm, nothing needs you* and which is cream on cream against `INK` on the
## `ember` `DEFAULT_THEME`. Passed in rather than derived from the glyph, which would make the colour a
## second lookup free to disagree with the caller's own fork.
##
## **IT WEARS `WORK_ROW_MARKS_META`, the work row's own handle**, because it is the same kind of node
## answering the same question — *which marks is this thing flying* — and a harness must identify it
## by handle rather than by text: the glyph is what is under test, so matching on it would assert the
## string the caller just passed in.
func _pool_card_mark(glyph: String, ink: Color) -> Control:
    # The hazard glyph wears the bundled `warn` art (tinted `ink`) — the meta still carries the GLYPH,
    # which is what a harness reads, so the model's needle is unchanged.
    if glyph == SymbolSprites.WARN_GLYPH:
        var art := SymbolSprites.warn_rect(HudWorkVocab.WORK_ROW_FONT_SIZE, ink)
        if art != null:
            art.set_meta(HudWorkVocab.WORK_ROW_MARKS_META, glyph)
            return art
    var mark := Label.new()
    mark.text = glyph
    mark.set_meta(HudWorkVocab.WORK_ROW_MARKS_META, glyph)
    mark.add_theme_font_size_override("font_size", HudWorkVocab.WORK_ROW_FONT_SIZE)
    mark.add_theme_color_override("font_color", ink)
    mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
    return mark

## **WHETHER THIS POOL'S TOOLS CAME UP SHORT, IN THE FORM ITS MARK TAKES** — `Short of tools.` under
## the `⚠` (`work_short`), the INFO form under the info mark, or `""` (issue #716). The card
## never names or counts a tool; see `HudWorkVocab.pool_tools_short_line`.
##
## > #### ⛔ RETIRED — `_pool_kit_short_line`, WHICH READ THE POOL ROW'S OWN KIT COVERAGE
## >
## > It was `_work_row_kit_note(HudBandLaborState.role_assignment_of(band, kind))` — the WORK ROW's own
## > producer with no special case, on the reasoning that *"every gate it already carries is the gate a
## > pool needs"*: silence on `kit_workers_holding == workers`, silence on a kit the roster cannot
## > name, silence on an unstaffed pool with no row at all.
## >
## > **`docs/plan_pool_toe.md` §4 left it with nothing to fire on.** A pool row publishes `kitId` `""`
## > and `kitWorkersHolding == workers` — the *nothing to be short of* reading, deliberately, so no
## > existing reader reports a shortfall on a pool — so every one of those gates now answers silence
## > for every pool in the game, and a pool short of its tools said so nowhere. The reason it cannot
## > simply be repaired is the model rather than the field: a pool's tools are derived per SITE at that
## > site's rung, and a Roadwork pool keeping a dirt road and a paved road wants TWO tools where one kit
## > id has room for one.
##
## ⛔ **PENDING IS STILL A GATE, AND IT IS `_pool_toe_settled_rows`' NOW** — the card's sentence and the
## work row's remedy both read the TOE through it, so neither can answer for a staffing the turn has
## not resolved while the other answers for the one it has.
func _pool_tools_short_line(band: Dictionary, kind: String, effective: Dictionary,
        work_short: bool) -> String:
    return HudWorkVocab.pool_tools_short_line(_pool_toe_settled_rows(band, kind, effective),
        work_short, kind, _item_display_names)

## `{item_id: display_name}` off the equipment roster, pushed by `HudLayer` with the roster. The kit
## and tool lines name the short ITEMS by these.
var _item_display_names: Dictionary = {}
## The army section's units, a `Callable() -> Array` set by the HUD: the tribe page's guard line reads the
## guard's own soldiers from it.
var _army_units_provider: Callable = Callable()

func set_army_units_provider(provider: Callable) -> void:
    _army_units_provider = provider

func set_item_display_names(names: Dictionary) -> void:
    _item_display_names = names

## The roster's item names, as the Work tab's order lines word them (the order sheets read the same).
func item_display_names() -> Dictionary:
    return _item_display_names

## A SITE's short keeping tools, named — off its own `upkeep_toe` lines and the roster's names, `""`
## while the roster has not arrived (the generic sentence stands).
func _site_short_tool_names(source: Dictionary) -> String:
    return HudWorkVocab.toe_short_item_names(
        SourceForecast.upkeep_toe(source, HudComposeVocab.BARE_FORECAST_PREFIX), _item_display_names)

## **WHAT THIS POOL'S BILL DID NOT USE — the wire's figure, ADJUSTED BY WHAT THE PLAYER HAS JUST
## DONE THAT THE SIM HAS NOT SEEN** (issue #715).
##
## **THE FIGURE IS THE WIRE'S.** `PopulationCohortState.poolCrew` states each keeping pool's idle
## keepers, struck AFTER the sim has put leftover hands back bare onto sites still carrying a
## deficit, so it means *these people did nothing at all this turn*. With nothing changed since the
## turn resolved — no stepper edit — it is read WHOLE and nothing is computed; see
## `HudBandLaborState.pool_crew_for` for why a client cannot honestly compute the absolute, and
## `_projected_pool_idle` for the one commitment the sim's figure provably does not know about.
##
## ⛔ **ONE PENDING TRANSITION IS STILL SILENCED, AND IT IS A NARROW GATE RATHER THAN THE OLD WIDE
## ONE.** Where the pool was SHORT at the settled staffing and the edit COVERS it, the reading says
## nothing. **The reason is not *pending is unknowable* — that was the over-application Ray reported
## — it is that the ABSORBED REMAINDER is unknowable across this one transition.** The projection's
## `+` branch rests on the sim having proved that whatever it published as idle had nowhere to go;
## on a short pool the published figure is `0` because every hand went into the deficit, so a hand
## added there goes into the deficit too — and how MUCH of it the shortfall swallowed is exactly what
## this client cannot price. A pool short by 0.5 of a hand's work, stepped up by one, honestly has
## half a worker spare and the projection would claim a whole one: a mark whose promise is *you can
## step this pool down by one* telling the player to undo the `+` that just fixed their shortfall.
##
## ⛔ **AND THE REMAINDER IS NOT SUBTRACTED FROM THE COVER DICT INSTEAD.** `supply` there is the
## notional-kit projection this whole reading was moved off the wire to stop consulting, so pricing
## the absorbed part with it would trade a bounded over-claim for an unbounded wrong one. Silence is
## what this codebase answers where it cannot answer honestly — and it is **one frame, one
## transition**, self-correcting the moment the turn resolves and the wire states the settlement.
##
## **A POOL THAT IS STILL SHORT AFTER THE EDIT NEEDS NO GATE** — the card's own `is_short` takes the
## slot there — so this test is the SETTLED half alone.
##
## ⛔ **AND THE GATE STAYS PENDING-ONLY WHILE THE PROJECTION'S QUEUED TERM WENT UNCONDITIONAL.** They
## are not the same question: the term adjusts for a commitment the wire has not seen, which is true
## on any frame, while the gate guards the short→covered TRANSITION — a change in the pool's own
## coverage that only a stepper edit can cause. With nothing pending there is no transition and the
## settled figure is the sim's own settlement, so gating a calm frame would silence a reading that
## has nothing unknowable in it.
func _pool_idle_line(band: Dictionary, kind: String, effective: Dictionary,
        settled_short: bool) -> String:
    if bool(effective.get("pending", false)) and settled_short:
        return ""
    return HudWorkVocab.upkeep_pool_idle_line(_projected_pool_idle(band, kind, effective))

## **THE POOL'S SPARE KEEPERS AS THEY STAND *THIS FRAME*** — the wire's figure plus the stepper edit
## the player has made.
##
## ```
## projected = max(0, idleKeepers + (current_head_count - keepers))
## ```
##
## ⛔ **BOTH TERMS OF THE DELTA COME OFF THE WIRE'S OWN PAIR, AND ANCHORING IT ON THE BAND'S LABOR
## ROW IS THE DEFECT THIS FUNCTION WAS REPORTED FOR TWICE.** The delta read
## `effective.workers - workers_for_role(band, kind)` — the pending-aware count less the band's
## published row — which is non-zero only while the client's optimistic overlay is ahead of that
## row. It never is: the server applies `assign_labor` to the row IMMEDIATELY, outside the turn, so
## by the time the card next draws both sides of that subtraction have moved to the new count, the
## delta is `0`, and the projection collapses to a stale `idleKeepers` struck against a staffing the
## player has already changed. Live, on turn 1: three keepers put on `agriculture` with no sources at
## all, and the card said nothing. `PoolCrewLine.keepers` is the head count the sim struck
## `idleKeepers` against — the two are written at one seam when the TURN settles — so it is the one
## honest basis for *how much has changed since*, and the pending overlay is not part of the
## subtraction at all.
##
## ⛔ **PENDING WAS A GATE AND THE GATE OVER-APPLIED ITS OWN REASON.** It answered `""` on any pending
## row, because the crew account is the settlement the turn RESOLVED and a `+` just pressed must not
## be answered with the idleness of the staffing left behind — which would tell the player to step
## down a pool they have just stepped up. **That reason bites in one direction only.** Answering with
## a STALE figure is wrong; answering with NOTHING is also wrong, and it is what a player hit: two
## Agriculture workers assigned on turn 1, and no mark until turn 2 resolved. The adjustment answers
## both halves — it never quotes the staffing left behind, and it never falls silent.
##
## ⛔ **AND IT IS AN ADJUSTMENT, NEVER A RE-DERIVATION FROM `{supply, asked}`.** That projection
## prices hands at a NOTIONAL kit off the band's roster and is blind both to the tools the settlement
## actually handed this pool and to the sim's step-5 top-up — which is the whole reason this reading
## was moved onto the wire. **What makes the adjustment legitimate where a re-derivation is not:** a
## hand added by a stepper press is a **BARE** hand (`docs/plan_pool_toe.md` §2.3 step 5 fixes that a
## top-up hand claims no tool), so the marginal hand's rate is the bare rate — the same unit the sim
## counts its leftover in. The client can price the CHANGE correctly even though it cannot price the
## ABSOLUTE.
##
## **THE TWO BRANCHES OF THE `+`/`−` ASYMMETRY.** Removing hands shrinks the leftover 1:1 down to
## none. Adding them is sound because the sim already proved that whatever it published as idle had
## nowhere to go, so a further hand is idle too.
##
## **THE ADJUSTMENT IS UNCONDITIONAL.** It is a change in the head count since the turn settled it, and
## that is exactly as legitimate on a calm frame as on a pending one.
##
## **`delta` IS NATURALLY ZERO ON A SETTLED FRAME** — the turn stamps the crew line and the labor
## row from the same staffing — so there is no branch and no pending test: one expression serves the
## calm frame and the edited one. **That is why the pending FLAG plays no part here**: what the
## reading turns on is whether the head count has moved since the turn settled it, which the two
## published numbers answer between them, and an overlay dropped early (or never recorded) would
## otherwise take a real change back to zero.
##
## **`max(0, …)` IS A FLOOR AND NOT A FUDGE**: the reading is *how many keepers are doing nothing*,
## and that cannot go below none.
func _projected_pool_idle(band: Dictionary, kind: String, effective: Dictionary) -> float:
    var crew := HudBandLaborState.pool_crew_for(band, kind)
    if crew.is_empty():
        return HudWorkVocab.UPKEEP_POOL_IDLE_KEEPERS_NONE
    var delta := float(effective.get("workers", 0)) \
        - float(crew.get(HudBandLaborState.POOL_CREW_KEEPERS_KEY, 0.0))
    return maxf(float(crew.get(HudBandLaborState.POOL_CREW_IDLE_KEY, 0.0)) + delta,
        HudWorkVocab.UPKEEP_POOL_IDLE_KEEPERS_NONE)

## ⛔ **THIS POOL'S TOE ROWS, OR NOTHING WHILE A ROLE EDIT IS PENDING** — the ONE gated reading of
## `HudBandLaborState.pool_toe_for`, and the seam that makes *the card and the row answer from one
## test* structural rather than a discipline two call sites have to keep.
##
## **THE GATE IS WHY IT EXISTS.** The TOE is the settlement the turn RESOLVED, so a `+` the player just
## pressed would be answered with the requirement of the staffing they have left behind. The work
## BOARD gets that free on a SOURCE (`effective_worker_map` drops the key on a pending source) and a
## POOL has no such merge — so a work row's tool arm, which joins on a pool rather than on its own
## source, needs the same gate the pool card applies.
##
## ⛔ **AND UNGATING EITHER CALLER PUTS THE TWO SURFACES BACK INTO DISAGREEMENT.** With the row's arm
## ungated, pressing `+` on a tool-short Agriculture pool dropped the card's tool line and its mark,
## while every under-kept plant row simultaneously switched to *"Agriculture needs tools, not hands"*:
## the card and the remedy contradicting each other on one screen, which is the defect the shared
## predicate was introduced to close.
##
## **AN EMPTY ARRAY IS THE GATED ANSWER, never a second sentinel**: `pool_tools_short_line` answers `""`
## and `pool_toe_is_short` answers `false` for it, which is exactly *nothing to be short of* — the same
## reading a pool with no TOE row at all gets.
func _pool_toe_settled_rows(band: Dictionary, kind: String, effective: Dictionary) -> Array:
    if bool(effective.get("pending", false)):
        return []
    return HudBandLaborState.pool_toe_for(band, kind)






## The rung catalog's builder caps - what the "Take it to..." card reads "up to N builders at once" from.
func _max_builders_by_rung() -> Dictionary:
    return RungLadder.max_builders_by_rung(_topbar.ladder_rungs() if _topbar != null else [])

## **THE BUILD CREW CHIP** - the in-flight control of a declared build, on every site row that carries
## one (a patch, a herd, a working, a road). Its face is the rung's glyph and how far in, or a `⚠` when the
## build is stalled, has no spare hands or is short of its own tools; its hover is the crew
## (`DetailFormat.build_crew_tooltip`); a press STOPS the build (`unqueue`).
func _build_stop_chip(band: Dictionary, model: Dictionary, src: Dictionary, face: String,
        ink: Color) -> Button:
    var chip := Button.new()
    chip.text = face
    # A face that LEADS with the hazard glyph wears the art as the button's icon, the glyph dropped.
    var warn_led := face.begins_with(SymbolSprites.WARN_GLYPH) \
        and SymbolSprites.apply_button_icon(chip, HudWorkVocab.WORK_ROW_FONT_SIZE, ink)
    if warn_led:
        chip.text = face.trim_prefix(SymbolSprites.WARN_GLYPH)
    chip.focus_mode = Control.FOCUS_NONE
    chip.tooltip_text = DetailFormat.build_crew_tooltip(src, SourceForecast.BARE_SOURCE_PREFIX,
        _item_display_names)
    HudStyle.apply_button(chip, "ghost")
    HudWidgets.compact(chip, HudWorkVocab.WORK_ROW_FONT_SIZE, HudWorkVocab.WORK_PAGER_PADDING_V)
    chip.add_theme_color_override("font_color", ink)
    chip.set_meta(HudWorkVocab.WORK_ROW_STOP_CHIP_META, true)
    chip.mouse_filter = Control.MOUSE_FILTER_STOP
    chip.pressed.connect(func() -> void: _emit_unqueue(band, model))
    return chip

func _emit_unqueue(band: Dictionary, model: Dictionary) -> void:
    emit_signal("unqueue_requested", {
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "x": int(model.get("x", -1)),
        "y": int(model.get("y", -1)),
        "herd_id": String(model.get("herd_id", "")),
        # **THE SITE'S ADDRESS HALVES** (`Main.site_address`): a working carries its material and a road
        # says it is a road, or the server reads the bare tile as the PATCH on that hex.
        "material": String(model.get("material", "")),
        "road": bool(model.get("road", false)),
        # **THE OPTIMISTIC HALF'S TWO KEYS, AND NEITHER IS A COMMAND TOKEN**
        # (`docs/plan_standing_upkeep.md` §4.7b ④). `kind` keys the withdrawal in the overlay
        # (`pending_key`'s own shape) and `pending_entity` is the client-local handle a FAILED send
        # hands back to `drop_pending_unqueue` — `assign_labor`'s rollback shape, exactly. The relay
        # records the withdrawal BEFORE emitting, which is that shape's whole precondition.
        # `Main.format_unqueue` reads neither.
        "kind": String(model.get("kind", "")),
        "pending_entity": int(band.get("entity", -1)),
    })

## Σ of ONE yield component over a model set — the zone's single summing primitive, so the head's
## three totals and every chip's three totals are added up the same way over the same rows and cannot
## drift. `key` names a model's yield component (`"rate"` = food, `"fodder_rate"`), never a rate
## itself.
func _work_component_sum(models: Array, key: String) -> float:
    var total := 0.0
    for m in models:
        total += float((m as Dictionary).get(key, 0.0))
    return total

## TWO-LINE source row. **Line one is IDENTITY AND CONTROLS** — severity stripe · glyph · name ·
## SOURCE-RUNG mark · the rung-on-offer slot · policy/⚠ marks · the −/+ stepper. **Line two is the
## ACCOUNTS**, full width, indented onto the name's own column. Clicking anywhere but the stepper and
## the rung-track button opens the row in the inspector strip.
##
## **THE ACCOUNTS LEFT LINE ONE BECAUSE 356px DOES NOT HOLD BOTH.** The row carries a name, a
## VARIABLE-LENGTH account list, four affordances and a stepper, and everything but the name is
## fixed-width — so the accounts' fixed 46px slot could state one material and count the rest
## (`+0.24 fibre +3`) while the name it was taking pixels from ellipsised on any species longer than
## `Hunt Red Deer`. On its own full-width line the list is stated IN FULL and the name column roughly
## doubles, which is what puts `Hunt Woolly Mammoth` on the board whole. The elide survives on both
## labels as a FLOOR — a `Label` with no overrun behaviour reports its whole text as its minimum
## width, which lays every row out past its column — but it should not be reachable in normal play.
##
## The rung mark and the policy marks are TWO AXES and both are needed: the rung says what the source
## IS (wild / Tended Patch / Field, wild / pastoral / penned), the marks say what is being done to it
## right now. A Tended Patch on Sustain and a Tended Patch on Deplete are different situations.
## The height a chief's row gives back by drawing no Priority pill line.
func _chief_row_pill_saving(model: Dictionary) -> float:
    return HudWorkVocab.WORK_ROW_PILL_LINE_COST if HudOrdersVocab.row_order_kind(model) != "" else 0.0

func _build_work_row(band: Dictionary, model: Dictionary) -> PanelContainer:
    var row := PanelContainer.new()
    # **THE ROW GROWS BY ITS PARTY BLOCK, and it is reserved at exactly what it draws at**, so the
    # flow never places a row shorter than its lines.
    row.custom_minimum_size = Vector2(0.0,
        HudWorkVocab.site_row_height(_work_row_party_lines(model)) - _chief_row_pill_saving(model))
    row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    row.mouse_filter = Control.MOUSE_FILTER_STOP
    row.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
    row.tooltip_text = String(model.get("tooltip", ""))
    row.add_theme_stylebox_override("panel", HudStyle.work_row_stylebox(false))
    # **A CLICK ON THE ROW OPENS THE SOURCE'S SHEET** (issue #877): the source is selected exactly as
    # `Jump to source` selects it, then its compose sheet floats beside the selection card. The strip's
    # own buttons are STOP, so a press on one never reaches here.
    row.gui_input.connect(func(event: InputEvent) -> void:
        if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
            _open_source_sheet(model))
    # **THE STRIPE IS OUTSIDE BOTH LINES, which is what keeps it the ROW's mark.** It is an
    # `EXPAND_FILL` sibling of the text column rather than a child of line one, so it runs the full
    # height of the row; inside line one it would paint the top 28px of a 44px row and read as a mark
    # on the name rather than on the source.
    var body := HBoxContainer.new()
    body.add_theme_constant_override("separation", HudWorkVocab.WORK_ROW_SEPARATION)
    row.add_child(body)
    # Severity stripe: WARN when the source is overdrawing or overstaffed, SIGNAL while an edit is
    # still pending, transparent otherwise — so the eye finds trouble without reading a word.
    var stripe := ColorRect.new()
    stripe.custom_minimum_size = Vector2(HudWorkVocab.WORK_ROW_STRIPE_WIDTH, 0.0)
    stripe.size_flags_vertical = Control.SIZE_EXPAND_FILL
    stripe.color = _work_row_stripe_color(model)
    stripe.mouse_filter = Control.MOUSE_FILTER_IGNORE
    body.add_child(stripe)
    # The text column, stacked. `TWO_LINE_STEPPER_SEPARATION` is the gap `WORK_ROW_TWO_LINE_HEIGHT`
    # reserves, so what the row draws at and what the capacity arithmetic paid for are one expression.
    var col := VBoxContainer.new()
    col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    col.add_theme_constant_override("separation", HudWorkVocab.TWO_LINE_STEPPER_SEPARATION)
    body.add_child(col)
    var line := HBoxContainer.new()
    line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    line.add_theme_constant_override("separation", HudWorkVocab.WORK_ROW_SEPARATION)
    col.add_child(line)
    # The SOURCE mark: bundled art where the client has it, the emoji where it does not. The column
    # is the same fixed `WORK_ROW_ICON_WIDTH` either way, so a board mixing art and emoji rows still
    # lines up down the icon column (issue #439).
    line.add_child(HudWidgets.build_marker_icon(
        model.get("icon_texture") as Texture2D, String(model.get("icon", "")),
        HudWorkVocab.WORK_ROW_ICON_WIDTH, HudWorkVocab.WORK_ROW_FONT_SIZE))
    var label := Label.new()
    label.text = String(model.get("label", ""))
    label.clip_text = true
    # A label too long even for the widened column ELLIPSISES rather than hard-cutting: `Hunt Woolly
    # Mamm…` reads as a truncation, `Forage (73, 20` reads as a wrong coordinate.
    label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
    label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    label.add_theme_color_override("font_color",
        HudStyle.WARN if bool(model.get("pending", false)) else HudStyle.INK)
    label.add_theme_font_size_override("font_size", HudWorkVocab.WORK_ROW_FONT_SIZE)
    label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    line.add_child(label)
    _add_for_tribe_mark(line, band, model)
    # **LINE TWO NAMES THE RUNG THE SITE STANDS ON**, and nothing else: covered keeping says nothing,
    # a short one is the strip's `⚠`, and the accounts line below says what the take produces.
    col.add_child(_build_site_crew_line(HudWorkVocab.site_crew_line(
        String(model.get("rung_word", HudWorkVocab.SITE_CREW_RUNG_WILD)))))
    col.add_child(_build_work_row_accounts(band, model))
    # **THE PRIORITY MARK, ON ITS OWN LINE UNDER THE ROW** (`docs/plan_site_crews.md` §2.4). A line of
    # its own, so neither the rung line nor the accounts line is cut short to seat it; it ranks the site
    # crew's claim on scarce tools and goods and is on every row.
    if HudOrdersVocab.row_order_kind(model) == "":
        col.add_child(_build_pill_line(band, model, true))
    # **THE WORK STRIP, AT THE RIGHT OF LINES ONE AND TWO** — the rung mark, the ladder slot, the floor,
    # `⚠`, and the crew number over the crew bar. The sheet of the same source mounts the same control.
    body.add_child(_build_row_strip(band, model))
    return row

## LINE TWO — every account this source pays, in full, then the floor, indented onto the name's column.
##
## **IT CARRIES WHAT THE INSPECTOR'S RETIRED SENTENCE CARRIED**, through `_work_row_summary_text`:
## the strip existed because the row could not show everything, and these are the parts it no longer
## has to borrow. See that function for why the FLOOR came with the accounts rather than the accounts
## moving alone.
##
## **IT STATES EVERY ACCOUNT, where the retired 46px slot fell through food → fodder → materials to
## pick ONE.** The fall-through was a width compromise, not a reading: a hay meadow paying meat AND
## feed had to pick, and a four-crop patch could name one material and count three. A full-width line
## has no such choice to make, so it makes none.
##
## **THE ELIDE IS A FLOOR AND SHOULD NOT BE REACHABLE.** A `Label` with autowrap off reports its whole
## text as its minimum width, and this zone's content fills its column — so one long line clamps the entire tab's column up to its own width and pushes
## the right edge of every row's stepper out of it. `OVERRUN_TRIM_ELLIPSIS` drops that minimum to a pixel; what
## keeps it from being SEEN is the width, which is now the whole row rather than 46px of it.
##
## **THE WHOLE LINE RIDES ITS OWN HOVER, and that is what keeps the elide honest.** The floor's ONLY
## home is this line now — the inspector's sentence is retired and `HudFormat.floor_hint` carries the
## zone's prose rather than the percentage — so a cut that reaches the trailing clause would put a
## number nowhere else on the panel out of reach, which is the one thing an elide may not do. Measured:
## the four-cash-crop worst case asks **332px of a 322px line** and the trim lands on the floor. Every
## other elided line in this zone takes the same treatment (`HudWidgets.build_status_part(…, elide)`
## → `set_label_tooltip`); what is different here is only that the hover is set unconditionally rather
## than on a shortened-string test, since the row cannot know its own allocated width at build time.
##
## **PASS, not the STOP `set_label_tooltip` leaves behind** — the rung slot's rule: the whole row is a
## click target, and STOP across the row's widest control would punch a full-width dead hole in it.
## PASS shows the tooltip AND lets the press bubble to the row's `gui_input`. It does shadow the ROW's
## own tooltip over this line, which is the accepted cost: line one is the row's identity and most of
## its height, and a hover on the accounts that spells the accounts out is coherent on its own terms.
func _build_work_row_accounts(band: Dictionary, model: Dictionary) -> MarginContainer:
    var margin := MarginContainer.new()
    margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
    margin.add_theme_constant_override("margin_left", HudWorkVocab.WORK_ROW_ACCOUNTS_INDENT)
    # The two parts share one row. Zero separation — the prefix carries the sentence separator in its
    # own text, exactly as the accounts carry the one before the floor clause, so the spacing of this
    # line is stated in ONE place (`WORK_INSPECT_SENTENCE_SEPARATOR`) rather than half in a string and
    # half in a container constant.
    var line_two := HBoxContainer.new()
    line_two.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    line_two.mouse_filter = Control.MOUSE_FILTER_IGNORE
    line_two.add_theme_constant_override("separation", HudWorkVocab.WORK_ROW_SEPARATION)
    var accounts := Label.new()
    # HUNTING BY NEED: a need row's line two is its state ("Hunting · … down in ~3 turns"), and a donor
    # row's is the loan ("1 out hunting · back after the kill", in warn ink) — each REPLACES the yield
    # line, which prices a standing crew the row does not have at that moment.
    var lent_hands := int(model.get("lent_to_hunt", 0))
    var accounts_ink := HudStyle.INK_DIM
    if bool(model.get("need_row", false)):
        accounts.text = String(model.get("need_primary", ""))
        accounts_ink = HudStyle.INK if int(model.get("muster_crew", 0)) > 0 else HudStyle.INK_DIM
    elif lent_hands > 0:
        accounts.text = HudWorkVocab.WORK_ROW_LENT_LINE_FORMAT % lent_hands
        accounts_ink = HudStyle.WARN
        accounts.set_meta(HudWorkVocab.WORK_ROW_LENT_LINE_META, accounts.text)
    else:
        accounts.text = _work_row_summary_text(model)
    accounts.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
    accounts.add_theme_color_override("font_color", accounts_ink)
    accounts.add_theme_font_size_override("font_size", HudWorkVocab.ALLOC_SECTION_FONT_SIZE)
    HudWidgets.set_label_tooltip(accounts, accounts.text)
    accounts.mouse_filter = Control.MOUSE_FILTER_PASS
    accounts.set_meta(HudWorkVocab.WORK_ROW_ACCOUNTS_META, accounts.text)
    accounts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    var foreign_build := String(model.get("foreign_build", ""))
    if foreign_build != "":
        var owner_box := HBoxContainer.new()
        owner_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
        owner_box.add_theme_constant_override("separation", 0)
        owner_box.set_meta(HudWorkVocab.WORK_ROW_FOREIGN_BUILD_META, foreign_build)
        var band_name := String(model.get("foreign_band_name", ""))
        var tail := foreign_build + HudWorkVocab.WORK_INSPECT_SENTENCE_SEPARATOR
        if band_name != "" and foreign_build.begins_with(band_name):
            # The band's name is a LINK: it jumps the map to that band and selects it.
            var link := Button.new()
            link.text = band_name
            link.flat = true
            link.focus_mode = Control.FOCUS_NONE
            link.mouse_filter = Control.MOUSE_FILTER_STOP
            link.add_theme_color_override("font_color", HudStyle.WARN)
            link.add_theme_color_override("font_hover_color", HudStyle.INK)
            link.add_theme_font_size_override("font_size", HudWorkVocab.ALLOC_SECTION_FONT_SIZE)
            link.set_meta(HudWorkVocab.WORK_ROW_FOREIGN_BAND_META, int(model.get("foreign_band_id", HudConst.NO_BAND_ID)))
            var builder_id := int(model.get("foreign_band_id", HudConst.NO_BAND_ID))
            link.pressed.connect(func() -> void: jump_to_builder_band(builder_id))
            owner_box.add_child(link)
            tail = foreign_build.substr(band_name.length()) + HudWorkVocab.WORK_INSPECT_SENTENCE_SEPARATOR
        var owner_label := Label.new()
        owner_label.text = tail
        owner_label.add_theme_color_override("font_color", HudStyle.WARN)
        owner_label.add_theme_font_size_override("font_size", HudWorkVocab.ALLOC_SECTION_FONT_SIZE)
        owner_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
        owner_box.add_child(owner_label)
        line_two.add_child(owner_box)
    line_two.add_child(accounts)
    # **THE PARTY BLOCK HANGS UNDER THE ACCOUNTS, IN THEIR OWN INDENT** — one column, so the lines
    # sit under the row's NAME exactly as line two does and the block reads as part of this row
    # rather than as a row of its own. A party-less row mounts the column with line two alone in it
    # and is byte-identical to what it drew before the work party existed.
    var column := VBoxContainer.new()
    column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    column.mouse_filter = Control.MOUSE_FILTER_IGNORE
    # The same gap `work_row_height` prices every one of these lines at, so the block draws at what
    # the board reserved for it.
    column.add_theme_constant_override("separation", HudWorkVocab.TWO_LINE_STEPPER_SEPARATION)
    column.add_child(line_two)
    if bool(model.get("need_row", false)) and int(model.get("muster_crew", 0)) > 0:
        column.add_child(_build_need_meter(float(model.get("need_progress", 0.0))))
    if bool(model.get("follow_offered", false)):
        column.add_child(_build_follow_toggle(band, model))
    for line in _work_row_party_lines_text(model):
        column.add_child(_build_work_row_party_line(String(line)))
    margin.add_child(column)
    return margin


## The thin kill meter under a crew that is out; its fill is the banked share of the animal.
func _build_need_meter(progress: float) -> Control:
    var margin := MarginContainer.new()
    margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
    margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    var bar := ProgressBar.new()
    bar.show_percentage = false
    bar.min_value = 0.0
    bar.max_value = 1.0
    bar.value = clampf(progress, 0.0, 1.0)
    bar.custom_minimum_size = Vector2(0.0, HudWorkVocab.WORK_ROW_NEED_METER_HEIGHT)
    bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var fill := StyleBoxFlat.new()
    fill.bg_color = HudStyle.WARN
    var track := StyleBoxFlat.new()
    track.bg_color = HudStyle.LINE_SOFT
    bar.add_theme_stylebox_override("fill", fill)
    bar.add_theme_stylebox_override("background", track)
    bar.set_meta(HudWorkVocab.WORK_ROW_NEED_METER_META, bar.value)
    margin.add_child(bar)
    return margin


## Where the band stands against the herd it follows, as the one status line — `""` when either tile
## is unknown. Wrap-aware through the same hex distance the rest of the board uses.
func _follow_status_line(band: Dictionary, herd: Dictionary) -> String:
    var hexes := _follow_hexes_behind(band, herd)
    var known := hexes != FOLLOW_DISTANCE_UNKNOWN
    return HudWorkVocab.follow_status_line(known, known and hexes == 0,
        int(herd.get("next_x", -1)), int(herd.get("next_y", -1)), maxi(hexes, 0))

## `_follow_hexes_behind`'s answer when either tile is unknown.
const FOLLOW_DISTANCE_UNKNOWN := -1

## Wrap-aware hex distance from the band to the herd, `FOLLOW_DISTANCE_UNKNOWN` when either tile is.
func _follow_hexes_behind(band: Dictionary, herd: Dictionary) -> int:
    var band_tile := SourceForecast.band_tile(band)
    var herd_x := int(herd.get("x", -1))
    var herd_y := int(herd.get("y", -1))
    if band_tile.x < 0 or band_tile.y < 0 or herd_x < 0 or herd_y < 0:
        return FOLLOW_DISTANCE_UNKNOWN
    return SourceForecast.hex_distance_wrapped(band_tile.x, band_tile.y, herd_x, herd_y,
        _band_labor.grid_width(), _band_labor.wrap_horizontal())

## The animal the hunt brings down, in the singular: the herd's species name, lower-cased.
func _need_animal_noun(herd: Dictionary, herd_id: String) -> String:
    var species := _herd_label_for_id(herd_id) if herd_id != "" else ""
    if species == "" or species == herd_id:
        species = String(herd.get("species", ""))
    return species.to_lower() if species != "" else HudWorkVocab.WORK_ROW_NEED_ANIMAL_FALLBACK

## The row's migration-mode toggle: pressed when the flag is on, and a press re-sends the row's own
## `assign_labor` (same herd, floor, crew, kit) with the flag flipped, through the same emitter as the
## sheet so the pending row carries it too.
func _build_follow_toggle(band: Dictionary, model: Dictionary) -> Button:
    var on := bool(model.get("move_with_herd", false))
    var btn := Button.new()
    var mark := HudSprites.for_mark(HudWorkVocab.FOLLOW_MARK)
    if mark != null:
        btn.icon = mark
        btn.add_theme_constant_override("icon_max_width", HudWorkVocab.WORK_ROW_FOLLOW_TOGGLE_ICON_MAX_WIDTH)
        btn.text = HudWorkVocab.WORK_ROW_FOLLOW_TOGGLE_ART_TEXT
    else:
        btn.text = HudWorkVocab.WORK_ROW_FOLLOW_TOGGLE
    btn.toggle_mode = true
    btn.button_pressed = on
    btn.focus_mode = Control.FOCUS_NONE
    btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
    btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
    HudStyle.apply_pill_toggle(btn, on)
    HudWidgets.compact(btn, HudWorkVocab.ALLOC_SECTION_FONT_SIZE, HudWorkVocab.WORK_PAGER_PADDING_V)
    btn.set_meta(HudWorkVocab.WORK_ROW_FOLLOW_TOGGLE_META, on)
    btn.pressed.connect(func() -> void:
        # **HUNTING BY NEED.** Turning following ON states a need row: `hunt 0 … follow`, the sim
        # musters the crew. Turning it OFF states an ordinary STAFFED hunt with no Max (#871) - the sim
        # strikes the crew from the floor, so the count slot is `0` either way and `follow` is the difference.
        _emit_work_assign(band, model, HudComposeVocab.NEED_ROW_STANDING_HANDS, RESTATE_STANDING_FLOOR,
            RESTATE_STANDING_SPECIES, RESTATE_STANDING_KIT, 0 if on else 1))
    return btn

## One line of a row's party block, in the quiet ink of the accounts above it. **None of its lines is
## a warning**: the home band feeds its party through its ordinary consumption, so a posting has no
## supply gap to state (`.claude/rules/core_sim/work-party.md` → "RETIRED: an eat-first rule"). The
## one amber line is the walk's spoilage (#706) — a loss, tinted as the Food line's `Spoiled` row is.
##
## `OVERRUN_TRIM_ELLIPSIS` and the unconditional hover are the accounts line's treatment, taken for
## its reason: a `Label` with autowrap off reports its whole text as its minimum width, and this zone
## fills its column, so one long line would clamp the tab's column to its own width and push the
## right edge of every row's stepper out of it. `MOUSE_FILTER_PASS`
## likewise — the whole row is a click target and STOP would punch a full-width hole in it.
func _build_work_row_party_line(text: String) -> Label:
    var label := Label.new()
    label.text = text
    label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
    # The spoil line (#706) is the one line of the block that states a LOSS, so it wears the Food
    # line's `Spoiled` amber; every other line is the quiet ink of the accounts above it.
    label.add_theme_color_override("font_color",
        HudStyle.WARN if HudWorkVocab.is_party_spoils_line(text) else HudStyle.INK_DIM)
    label.add_theme_font_size_override("font_size", HudWorkVocab.ALLOC_SECTION_FONT_SIZE)
    HudWidgets.set_label_tooltip(label, text)
    label.mouse_filter = Control.MOUSE_FILTER_PASS
    label.set_meta(HudWorkVocab.WORK_ROW_PARTY_META, text)
    label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    return label

## **THE CREW NOUN THIS ROW'S SOURCE TAKES**, through the existing resolvers and never a third one: the
## plant web has one word (`HudFormat.plant_crew_label`); the animal web forks Hunters / Herders off the
## standing rung (`SourceForecast.is_managed_hunt_source`), the predicate the compose sheet asks too.
## A herd is read LIVE (`find_world_herd`) — herds migrate, so the assignment's launch-time tile is not
## where the animal stands.
func _work_row_crew_noun(model: Dictionary) -> String:
    var herd_id := String(model.get("herd_id", ""))
    if String(model.get("kind", "")) != SourceForecast.LABOR_KIND_HUNT:
        return HudFormat.plant_crew_label(_band_labor.forage_patch_lookup().get(
            Vector2i(int(model.get("x", -1)), int(model.get("y", -1))), {}),
            HudComposeVocab.BARE_FORECAST_PREFIX)
    return HudComposeVocab.HERD_CREW_LABEL \
        if SourceForecast.is_managed_hunt_source(_band_labor.find_world_herd(herd_id),
            String(model.get("improvement", ""))) \
        else HudComposeVocab.HUNT_CREW_LABEL

## **HOW MANY LINES THIS ROW'S PARTY BLOCK DRAWS** — the row's own height, the board's reservation
## and the drawn block all come through this one count, so a line added to the block is paid for
## without a second edit anywhere.
func _work_row_party_lines(model: Dictionary) -> int:
    # The migration-mode toggle is one more compact line at the head of the column, and a crew that is
    # out draws its progress meter as one more.
    var meter_lines := 1 if bool(model.get("need_row", false)) \
        and int(model.get("muster_crew", 0)) > 0 else 0
    return _work_row_party_lines_text(model).size() \
        + (1 if bool(model.get("follow_offered", false)) else 0) + meter_lines

## **THE BLOCK ITSELF, AS TEXT** (`docs/plan_civilization_steps.md` §One work party) — `[]` on the
## ordinary local row, which is what makes that row identical to the one that shipped before any of
## this existed.
##
## The order is the block's own and is load-bearing to read: who and where, the walk out while it
## lasts, when the next load lands, and what the walk loses to rot (#706).
##
## ⛔ **EVERY LINE BUT THE FIRST IS PRESENT ONLY WHEN ITS OWN FIELD SAYS SO.** Each of the two
## countdowns reads `0` as *there is nothing to say* (`walkOutRemaining` for the rest of a posting once
## it has arrived, `nextLoadHomeIn` whenever nobody is carrying a load), and a line drawn at `0` would
## be a promise about something that is not happening.
##
## ⛔ **THERE IS NO FOOD ACCOUNT ON THE BLOCK** — no *ate*, no *needs from home*. The whole take walks
## home and the band feeds its party through its ordinary consumption, so the row has nothing of the
## party's own eating to state.
##
## **THE HANDS WALKING HOME FROM THIS SOURCE CLOSE THE BLOCK** (`HudWorkVocab.row_homeward_line`,
## `model["homeward_line"]`) — one quiet line, on a far row still posted or on one whose crew the
## player just took to 0. It is counted here so the row's height and the board's reservation pay for
## it with the party lines.
func _work_row_party_lines_text(model: Dictionary) -> Array[String]:
    var lines: Array[String] = []
    # MIGRATION MODE's status line leads the block; the work-party lines run beneath it unchanged.
    var follow_line := String(model.get("follow_line", ""))
    if bool(model.get("need_row", false)):
        # HUNTING BY NEED: a crew that is out states who it came from (the follow status would be
        # redundant — the band is in the herd); a waiting row keeps the follow status beneath its
        # primary line.
        if int(model.get("muster_crew", 0)) > 0:
            var from_line := String(model.get("need_from", ""))
            if from_line != "":
                lines.append(from_line)
        elif follow_line != "":
            lines.append(follow_line)
    elif follow_line != "":
        lines.append(follow_line)
    lines.append_array(_work_row_posted_party_lines(model))
    var homeward := String(model.get("homeward_line", ""))
    if homeward != "":
        lines.append(homeward)
    var rejoining := String(model.get("rejoining_line", ""))
    if rejoining != "":
        lines.append(rejoining)
    return lines

## The posted party's own lines — `[]` on a row with no party out.
func _work_row_posted_party_lines(model: Dictionary) -> Array[String]:
    var party: Dictionary = model.get("party", {})
    if not SourceForecast.party_is_posted(party):
        return []
    # The board's existing crew-noun resolver, never a third one: the plant web has one word and the
    # animal web forks Hunters/Herders off the standing rung, and both answers are already spelled by
    # the inspector's own key. The walk-out line names the SOURCE the party walks to, off the row's
    # own kind. The lines themselves are `HudWorkVocab.party_block_lines`, which the workings roster's
    # far wood and stone rows state too.
    var target := HudWorkVocab.WORK_ROW_PARTY_WALK_TARGET_HERD \
        if String(model.get("kind", "")) == SourceForecast.LABOR_KIND_HUNT \
        else HudWorkVocab.WORK_ROW_PARTY_WALK_TARGET_PATCH
    return HudWorkVocab.party_block_lines(party, _work_row_crew_noun(model).to_lower(), target,
        int(model.get(WorkStrip.ROW_BUILDERS_KEY, 0)))

func _work_row_stripe_color(model: Dictionary) -> Color:
    if bool(model.get("warn", false)) or String(model.get("note", "")) != "":
        return HudStyle.WARN
    # A need row with a crew out wears the warn accent (the prototype's `.hunt.out`).
    if bool(model.get("need_row", false)) and int(model.get("muster_crew", 0)) > 0:
        return HudStyle.WARN
    if bool(model.get("pending", false)):
        return HudStyle.SIGNAL
    return Color(0.0, 0.0, 0.0, 0.0)


## **A ROAD ROW'S INSPECTOR — the work board's card, cut to a road.** The head (the road's mark, its
## locator and its state) and the two pure actions: `Jump to source`, and PUTTING THE ROAD DOWN
## (`ROAD_LADDER_ABANDON_LABEL`, the road ladder card's own words and hover) where a harvest row has
## `Unassign`. A road has no take crew, so there is no PRIORITY section; its build crew chip is the
## row's.
func _build_road_inspector(band: Dictionary, model: Dictionary) -> PanelContainer:
    var tile: Vector2i = model["tile"]
    var road: Dictionary = model["road"]
    var strip := PanelContainer.new()
    strip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    var reserved := _road_inspector_height()
    strip.custom_minimum_size = Vector2(0.0, reserved)
    strip.set_meta(HudWorkVocab.WORK_INSPECTOR_META, reserved)
    strip.add_theme_stylebox_override("panel", HudStyle.work_inspector_stylebox())
    var col := VBoxContainer.new()
    col.add_theme_constant_override("separation", HudWorkVocab.ZONE_BLOCK_SEPARATION)
    strip.add_child(col)
    var head := HBoxContainer.new()
    head.add_theme_constant_override("separation", HudWorkVocab.WORK_ROW_SEPARATION)
    head.add_child(HudWidgets.build_marker_icon(HudSprites.for_mark(HudWorkVocab.ROAD_MARK),
        HudWorkVocab.ROADWORK_ROSTER_ICON,
        HudWorkVocab.WORK_ROW_ICON_WIDTH, HudWorkVocab.WORK_ROW_FONT_SIZE))
    var title := Label.new()
    title.text = String(model.get("locator", "")) + HudWorkVocab.WORK_INSPECT_RUNG_SEPARATOR \
        + HudRouteVocab.road_row_value(road, _band_labor.road_queue_tiles())
    title.add_theme_font_size_override("font_size", HudWorkVocab.WORK_ROW_FONT_SIZE)
    title.clip_text = true
    title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    head.add_child(title)
    var close := Button.new()
    close.text = HudWorkVocab.INSPECTOR_CLOSE_GLYPH
    close.focus_mode = Control.FOCUS_NONE
    close.tooltip_text = HudWorkVocab.INSPECTOR_CLOSE_TOOLTIP
    HudStyle.apply_button(close, "ghost")
    HudWidgets.compact(close, HudWorkVocab.WORK_ROW_FONT_SIZE, HudWorkVocab.INSPECTOR_CLOSE_PADDING_V)
    close.pressed.connect(func() -> void: _toggle_work_inspector(String(model.get("key", ""))))
    head.add_child(close)
    col.add_child(head)
    _build_work_inspector_rule(col)
    var actions := HBoxContainer.new()
    actions.add_theme_constant_override("separation", HudWorkVocab.COMPOSITION_KEY_SEPARATION)
    actions.add_child(HudWidgets.build_inline_link(HudWorkVocab.WORK_INSPECT_JUMP, HudStyle.INK,
        func() -> void: emit_signal("alert_focus_requested", tile.x, tile.y)))
    var gap := Control.new()
    gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
    actions.add_child(gap)
    var put_down := HudWidgets.build_inline_link(HudRouteVocab.ROAD_LADDER_ABANDON_LABEL,
        HudStyle.DANGER, func() -> void:
            close_work_inspector()
            _emit_road_abandon(band, tile))
    put_down.tooltip_text = HudRouteVocab.ROAD_LADDER_ABANDON_TOOLTIP
    put_down.set_meta(HudWorkVocab.ROADWORK_ROSTER_ABANDON_META, tile)
    actions.add_child(put_down)
    col.add_child(actions)
    return strip

## The road card's reservation — the base (head, actions, gaps, padding) and the rule over the actions.
func _road_inspector_height() -> float:
    return HudWorkVocab.WORK_INSPECTOR_HEIGHT + HudWorkVocab.WORK_INSPECTOR_ACTIONS_RULE_HEIGHT



## The rule itself, also used bare above the actions row — which has no header, being two verbs rather
## than a section.
func _build_work_inspector_rule(col: VBoxContainer) -> void:
    var rule := ColorRect.new()
    rule.color = HudStyle.LINE_SOFT
    rule.custom_minimum_size = Vector2(0.0, HudWorkVocab.WORK_INSPECTOR_SECTION_RULE_THICKNESS)
    rule.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
    col.add_child(rule)







## > ⛔ RETIRED — **`_work_inspector_upkeep_job`**, the web's keeping job: *"`agriculture` keeps
## > ground and `husbandry` keeps animals, and the sim REFUSES a plant keeping kit named on a herd
## > outright rather than falling back — so the picker must offer only its own web's tools."* Both
## > halves were true of a per-site PICK; there is none (`docs/plan_pool_toe.md` §3), and its two
## > readers went with the control. The web's keeping ROLE is still named where the player can act on
## > it — `HudWorkVocab.keeping_role_name`, on the work row's under-kept note.





## > ### ⛔ RETIRED — `_build_work_inspector_upkeep_kit_picker`
## >
## > It was *"the UPKEEP PICKER — what this SITE is held with, turn after turn"*, and
## > `docs/plan_pool_toe.md` §3 retired the choice: a site's tools follow from its own rung, so the
## > control answered a question the model no longer asks.
## >
## > **IT HAD ALSO STOPPED BEING ABLE TO ANSWER ITS OWN.** Its whole subtlety was the `(default)`
## > mark: *"the wire states the RESOLVED kit and a separate flag for whether the player named it,
## > precisely because the id alone cannot say — a player may name the very kit the derivation would
## > have picked."* §4 made `upkeepKitNamed` `false` on every source, so every row marked its entry
## > `(default)`, including straight after a pick — the one distinction the control existed to draw,
## > answering the same way in both directions.
## >
## > **The rule under it is the one to keep, and it is why nothing here is worth "repairing".** The
## > mark could NEVER be re-derived client-side: the id cannot recover what the flag used to say,
## > because the sim no longer decides the kit at all — the site's own rung does.
## >
## > `_emit_upkeep_kit`, `upkeep_kit_requested`, its HudLayer relay and `Main.format_upkeep_kit` went
## > with it. `build_kit`'s chain did NOT — `cargo xtask command-guard` still drives that grammar, and
## > both verbs retire end to end in the slice that owns the gate.




## **THE RANK COMMAND** — `work_priority <faction> <band> <source…> high|normal|low`
## (`docs/plan_standing_upkeep.md` §4.9 item 9b).
##
## The picker CLOSES on the pick, exactly as the floor picker does: the strip has said its piece, and
## a picker left open over a value that has not landed yet invites a second press at the same button.
##
## ⛔ **NO OPTIMISTIC WRITE AND THEREFORE NO ROLLBACK HANDLE:** `LaborAssignment.priority` is captured
## live off the allocation the command mutates and the server re-captures after every command, so the
## new mark arrives on THIS command's own recapture. A client-side pending copy would be a second
## statement of one value — the drift §4.9 forbids — and a send that does not go leaves nothing behind
## to undo.
func _commit_work_priority(band: Dictionary, model: Dictionary, level: String) -> void:
    if model.is_empty():
        return
    emit_signal("work_priority_requested", {
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "band_id": int(band.get("band_id", HudConst.NO_BAND_ID)),
        "x": int(model.get("x", -1)),
        "y": int(model.get("y", -1)),
        "herd_id": String(model.get("herd_id", "")),
        "material": String(model.get("material", "")),
        "level": HudWorkVocab.work_priority_of(level),
    })
    _repage_work_zone()


## **LINE TWO'S WHOLE STRING — every account this source pays, then the floor the player set it to.**
## The accounts go through `SourceForecast.yield_components`, which already carries the
## render-only-when-non-zero rule, the food-leads order, the fodder WORD (fodder has no glyph, and
## borrowing another account's mark would say the wrong thing) and the per-material terms; a source
## with no confirmed yield at all states no account clause rather than a zero.
##
## **THE FLOOR IS HERE BECAUSE THE INSPECTOR'S SENTENCE IS GONE, AND IT IS WHAT PAID FOR THE ROW'S
## SECOND LINE.** That sentence read *accounts · 50% left standing · ● Working · 3 assigned* on ONE
## `Label`, so dropping the accounts clause alone freed nothing — a line survives three of its four
## clauses. The floor was the only clause the row could not otherwise state (the stepper states the
## crew, the stripe and the name's ink state pending), so it moved HERE and the whole sentence went,
## which is the 20px the two-line row costs the zone. `HudComposeVocab.FLOOR_VALUE_FORMAT` is the
## phrasing the floor presets' tooltips and the chart's caption use, so one number is never worded two
## ways.
##
## **THE JOINER IS THE SENTENCE'S OWN** (`WORK_INSPECT_SENTENCE_SEPARATOR`), because what it joins is
## a CLAUSE to a list rather than one account to another — the two consts hold the same glyph today
## and mean different things, and the accounts' own separator is `SourceForecast.COMPONENT_SEPARATOR`
## one layer down.
##
## **IT REPLACED A ONE-SLOT FALL-THROUGH — food → fodder → materials, picking exactly ONE** — and the
## fall-through was a WIDTH compromise rather than a reading. A board row's accounts had a fixed 46px
## slot beside the marks and the stepper, so a hay meadow paying meat AND feed had to choose, and a
## four-cash-crop patch could name one material and count the other three (`+0.24 fibre +3`). Line two
## is the row's whole width, so there is no choice left to make and none is made.
func _work_row_summary_text(model: Dictionary) -> String:
    var parts: Array[String] = []
    if bool(model.get("has_yield", false)):
        # Both products, each only when non-zero (issue #449): a hay Field leads with its fodder rate
        # instead of asserting "+0.00 /turn".
        parts.append(SourceForecast.yield_components_labelled(
            float(model.get("rate", 0.0)), float(model.get("fodder_rate", 0.0)),
            SourceForecast.YIELD_ACCOUNT_FOOD, model.get("material_rows", []),
            String(model.get("order_kind", "")) == HudOrdersVocab.KIND_FODDER))
    parts.append(HudComposeVocab.FLOOR_VALUE_FORMAT % SourceForecast.floor_percent(
        float(model.get("floor", SourceForecast.DEFAULT_HARVEST_FLOOR))))
    return HudWorkVocab.WORK_INSPECT_SENTENCE_SEPARATOR.join(parts)

# ---- work-zone models + state ----------------------------------------------

## One dict per worked source, carrying everything the row, the chips and the inspector need — built
## ONCE per render off `_band_labor.effective_worker_map` (confirmed + optimistic pending), so the board, the
## chip counts and the totals can never disagree.
func _work_source_models(band: Dictionary) -> Array:
    var models: Array = []
    var merged := _band_labor.effective_worker_map(band)
    for key in merged:
        var m: Dictionary = merged[key]
        var kind := String(m.get("kind", "")).strip_edges().to_lower()
        var workers := int(m.get("workers", 0))
        # **A ROW IS ADMITTED ON ITS TAKE CREW** (`docs/plan_standing_upkeep.md` §2.5), or as a staffed
        # row at a crew of zero (below). A declared build is worked by the source's own crew and rides
        # this same row (`docs/plan_labor_at_scale.md`), so it needs no admission of its own: the sim
        # keeps the labor row of a source whose build is declared, and so does the board.
        var pending := bool(m.get("pending", false))
        if not (kind == SourceForecast.LABOR_KIND_FORAGE or kind == SourceForecast.LABOR_KIND_HUNT):
            continue
        #
        # **AND A ROW WITH HANDS STILL WALKING HOME FROM IT IS ADMITTED TOO.** Unassigning a far crew
        # takes the row to 0 at once, but the hands are not free until they are back; hiding the row
        # the player just acted on read as the unassign having failed. The row stays, at crew 0, with
        # its walker line, until the last hand is home.
        # …AND A NEED ROW (a hunt row that moves camp with its herd) holds 0 standing hands by design,
        # so it is admitted on the flag: it IS the order the band is carrying out.
        var is_need_row := kind == SourceForecast.LABOR_KIND_HUNT \
            and bool(m.get("move_with_herd", false))
        # **A STAFFED ROW STAYS ON THE BOARD AT A CREW OF ZERO** (#871): the crew is the sim's, so `0` is
        # "nobody this turn" (below its floor, no hands free), not an unassign - the player ends a staffed
        # row with `stop_labor`, and the server removes it.
        if workers <= 0 and not pending \
                and HudWorkVocab.row_homeward_workers(m) <= 0 and not is_need_row \
                and not HudBandLaborState.is_staffed_row(kind):
            continue
        models.append(_work_source_model(band, key, m, kind, is_need_row))
    return models

## **ONE SOURCE'S ROW MODEL** — everything the row, the strip, the chips and the sheet read about a
## forage or hunt source, built from the merged labor row `m`. One producer, so the Work tab and the
## source's compose sheet draw the same strip off the same numbers. `is_need_row` is a hunting-by-need row
## (no standing hands).
func _work_source_model(band: Dictionary, key: Variant, m: Dictionary, kind: String,
        is_need_row: bool, source_override: Dictionary = {}) -> Dictionary:
    var workers := int(m.get("workers", 0))
    var pending := bool(m.get("pending", false))
    var x := int(m.get("x", -1))
    var y := int(m.get("y", -1))
    var herd_id := String(m.get("herd_id", ""))
    var floor := SourceForecast.clamp_floor(
        float(m.get("floor", SourceForecast.DEFAULT_HARVEST_FLOOR)))
    # THE SECOND AXIS (issue #442) — what this crew is BUILDING here, "" for nothing. It is what
    # the rung marks and the herding-crew floor key on; the escapement floor is purely how hard
    # this crew pulls.
    var improvement := String(m.get("improvement", "")).strip_edges().to_lower()
    var icon := ""
    # The row's bundled ART, resolved BESIDE the emoji rather than instead of it (issue #439):
    # the emoji stays as the fallback, it is not replaced. BOTH webs fill it, and that is
    # deliberate — hunt and forage rows share ONE list and ONE icon column, so spriting only the
    # hunt half would leave a board that is half art and half emoji, a new inconsistency
    # introduced by the fix. `null` where the client has no art for this source, which is the
    # case `HudWidgets.build_marker_icon` renders the glyph for.
    var icon_texture: Texture2D = null
    var label := ""
    # **THE SOURCE'S OWN CEILING, HELD BESIDE THE `+` GATE THAT ALREADY READS IT.** The gate
    # answers *may this `+` add another hand*; this is the number it answers against, kept because
    # the row asks a SECOND question of it below — whether the crew already standing here is
    # bigger than the ground can use. `MAX_USEFUL_UNBOUNDED` until an arm prices one.
    var useful := SourceForecast.MAX_USEFUL_UNBOUNDED
    var live_herd := {}
    var patch := {}
    if kind == SourceForecast.LABOR_KIND_FORAGE:
        # The board draws the glyph in its OWN fixed column, so it takes the RAW icon — not
        # `HudFormat.source_icon_prefix`, which welds it to the label with a trailing space for the
        # single-label row this replaced.
        icon = _band_labor.food_module_icon(x, y)
        icon_texture = _band_labor.food_module_sprite(x, y)
        # Held in a local because the RUNG mark reads it too — `forage_patch_lookup` spells its keys
        # BARE (`is_cultivated` / `is_field`), unlike the `patch_`-prefixed `tile_info` cross-ref.
        patch = source_override if not source_override.is_empty() \
            else _band_labor.forage_patch_lookup().get(Vector2i(x, y), {})
        # THE ROW'S VERB IS `Harvest` AT EVERY RUNG, through the same `HudFormat.plant_crew_label`
        # the compose sheet's noun goes through (§4.9 item 12c). ⛔ It used to FORK — *"a crew on a
        # Tended Patch or a Field is TENDING, not foraging, so `Forage (27, 26)` would name an
        # activity the sim does not run there"* — and the second word was already taken by the
        # Agriculture pool, so the sheet read `ASSIGN TENDERS` over the *Gathering* kit. The rung
        # MARK beside it answers a different question (what the source IS) and both stay.
        label = String(HudWorkVocab.WORK_ROW_PLANT_FORMATS.get(
            HudFormat.plant_crew_label(patch, HudComposeVocab.BARE_FORECAST_PREFIX), "")) % [x, y]
        # **THE VERB NO LONGER MOVES THIS ROW'S CAP** (`docs/plan_standing_upkeep.md` §2.2). It
        # used to twice over — the take was dipped while a build ran, and the rung's own
        # `crew_needed` floored the count back up — because one crew did both jobs. The build has
        # its own crew now, so the take is the plain one and the count is the plain quotient.
        # **THE CAP IS THE SIM'S**: the row's `workers_needed` is the most hands that still help
        # on this site, keeping included (`docs/plan_site_crews.md`) — read through the ONE
        # producer the compose sheet reads on this row's own composition, so the two `+`s cannot
        # strike at two ceilings.
        useful = SourceForecast.worked_row_ceiling(kind, m, patch)
    else:
        var herd_label := _herd_label_for_id(herd_id)
        icon = FoodIcons.for_herd(herd_label)
        icon_texture = FaunaSprites.for_herd(herd_label)
        label = HudWorkVocab.WORK_ROW_HUNT_FORMAT % herd_label
        # Herds MIGRATE, so the cap reads the herd's LIVE dict from `_band_labor.world_herds()` rather than the
        # assignment's launch-time target.
        live_herd = source_override if not source_override.is_empty() \
            else _band_labor.find_world_herd(herd_id)
        # The verb is not a term here either (see the forage branch): a crew building a pen is
        # its own allocation, so the hunters' take is the plain one.
        # **NO KEEPER FLOOR ON THIS ROW'S CEILING EITHER** (`docs/plan_standing_upkeep.md` §2.2)
        # — the compose twin dropped the same term. The keepers a managed herd demands are the
        # MAINTAIN allocation, answered by the compose sheet's keeping row and by `maintain`,
        # so raising the TAKE row's `+` to `herdersNeeded` staffed one crew against another
        # crew's demand.
        #
        # **AND THE CEILING IS THE SIM'S, NOT A QUOTIENT.** This row is priced with no crew-take
        # reply in hand, so `max_useful_workers` used to fall through to the closed form —
        # `take_workers`, which divides by a reach carrying no attack, no defense and no
        # durability — and the board quoted a ceiling the compose sheet's own curve disagreed
        # with on any fight-bound quarry. The wire publishes the plateau of that same curve on
        # every assigned hunt row; carrying it onto the forecast is all it takes for both cap
        # twins to read it. **The forage branch above deliberately does not**: its `0` is a
        # structural *does not apply*, never *no crew is useful here*.
        useful = SourceForecast.worked_row_ceiling(kind, m, live_herd)
    # ⛔ **AND WHETHER THE CREW ALREADY HERE IS BIGGER THAN THE SOURCE CAN USE** — the third web's
    # question, asked on all three now (`SourceForecast.crew_is_wasted`). It is a SECOND reading of
    # the same ceiling the `+` gate above is struck at, and it is not that gate's `note`: the note
    # explains a dead `+` to a band with idle hands, so an over-staffed source whose band has
    # nobody idle states nothing at all — which is exactly the band that should be moving hands.
    #
    # **AND IT IS UNREACHABLE FROM THE COMPOSE SHEET.** Every web's stepper caps at this same
    # ceiling, so the over-assignment cannot be made there; what lands here is the GROUND MOVING
    # UNDER A STANDING CREW — a patch drawn down, a herd thinned — which no stepper can gate.
    #
    # ⛔ **ONE NUMBER, TWO SPELLINGS, NEVER BOTH.** Where the wire published this row's ceiling
    # the readout's NOTE states the condition in figures — *only 3 of 5 bring anything home* — on
    # the `+`'s own number (`worked_row_published_ceiling`); where it is silent (a rehydrated
    # save) the `⚠ overstaffed` clause answers on the closed form `useful` resolved above. One
    # test decides which, so a row never wears both marks. Both used to read `workers_needed`,
    # which on a hunt row is the take this crew RAN inverted rather than the `+`'s
    # `hunt_useful_workers`, so a crew the `+` allowed could read overstaffed.
    var published_ceiling := SourceForecast.worked_row_published_ceiling(kind, m,
        patch if kind == SourceForecast.LABOR_KIND_FORAGE else live_herd)
    # The row's own worker noun for the overstaffed hover line, through the same fork the inspector's
    # take key makes (herders on a managed hunt source, hunters on a wild one, harvesters on a patch).
    var row_crew_noun := (HudComposeVocab.HARVEST_CREW_LABEL \
        if kind == SourceForecast.LABOR_KIND_FORAGE \
        else (HudComposeVocab.HERD_CREW_LABEL \
            if SourceForecast.is_managed_hunt_source(live_herd, String(m.get("improvement", ""))) \
            else HudComposeVocab.HUNT_CREW_LABEL)).to_lower()
    var yld := SourceForecast.source_yield_readout(m, kind, published_ceiling, row_crew_noun)
    var overstaffed := "" \
        if published_ceiling != SourceForecast.MAX_USEFUL_UNBOUNDED \
        else HudDepositVocab.overstaffed_clause(workers, useful)
    var note := String(yld.get("note", ""))
    # **THE NOTE'S SEVERITY IS MODEL STATE, NOT A RENDER-SITE CONSTANT** (§2.7). It was a
    # hard-coded `HudStyle.WARN` at both this board's inspector and the drawer's twin, which is
    # right for a staffing shortfall and wrong for a missing GOOD — a dead kit costs hands, a
    # missing material stops the work outright, and the two must not read alike. The producer that
    # knows which shortfall it is says so here; neither renderer sniffs the sentence.
    var note_severity := HudWorkVocab.NOTE_SEVERITY_WARN
    # **AND HOW FAR THIS ROW'S GEAR REACHES, IN A SLOT OF ITS OWN.** It is deliberately NOT the
    # `note` above: that one is the sim's `workers_needed` telemetry, and a row can be
    # understaffed AND short of kits in the same turn — two independent facts with two different
    # remedies. (The `note`/`overstaffed` pair shares one slot for the opposite reason, being
    # mutually exclusive by construction; `HudWorkVocab`'s kit arm carries the distinction.)
    var kit_note := _work_row_kit_note(m)
    var rung := _work_source_rung(kind, patch, live_herd)
    # THE RUNG ON OFFER — a third axis, orthogonal to both `marks` (the verb in flight) and
    # `rung_glyph` (the rung the source STANDS on). Same `RungGates` answer the map's badge and the
    # compose sheet's gates use, so the three surfaces cannot disagree about what is climbable.
    var rung_source: Dictionary = patch if kind == SourceForecast.LABOR_KIND_FORAGE else live_herd
    # A rung UNDER WAY takes the slot from a rung on OFFER — they are one axis in two states, and
    # mutually exclusive by construction (`next_rung_ready` excludes the verb in flight).
    #
    # ⛔ **RETIRED HERE — the *eroded rung nobody has ordered is an offer* re-route.** It dropped
    # `building` when `_rung_is_an_unordered_repair` recognised a rung stamped BUILT whose meter
    # was short of its cost, so the row wore a `⌃` instead of a `%` face. The sim publishes a
    # per-rung meter as a publication of its standing verdict now, so *achieved* and *full* are
    # one fact and that state cannot be reached — see `SourceForecast`'s epitaph for
    # `rung_needs_repair`, which was the whole of the test.
    var building := RungGates.rung_in_progress(kind, rung_source, improvement)
    # **THE RUNG THE ENTRY IS HEADED FOR, HELD BEFORE THE READOUTS MOVE TO THE LEG.** A queue
    # entry's PRICE is the whole climb's, so the two cost fields below stay on the declared rung;
    # what follows the leg is the percentage and its verb. Keeping both is what stops one fix
    # quietly understating a two-leg job's bill.
    var destination_rung := String(building.get("policy", ""))
    # **AND THE READOUTS SHOW THE LEG IN FLIGHT, NOT THE DESTINATION**
    # (`docs/plan_standing_upkeep.md` §2.8). A `sow` ordered on untended ground is one entry and
    # two legs, and `rung_in_progress` names the rung the player DECLARED — whose meter is honestly
    # 0% while the crew is still clearing the ground beneath it. Reported from play: the queue row
    # and this row's rung chip both read `0%` for thirty-nine turns beside a tile card reading
    # `18%`. BOTH Work-tab readouts take the leg from this ONE re-pointing — the chip below, and
    # the queue row's percent and verb, which read `building_glyph` / `building_policy` /
    # `building_progress` off this model.
    building = RungGates.leg_in_progress(rung_source, building)
    var ready := {} if not building.is_empty() \
        else RungGates.next_rung_ready(kind, RungGates.seen_by_band(rung_source, band),
            improvement, _player_knowledge())
    # The row's HARVEST mark is the floor's ZONE glyph — where this crew's floor sits relative to
    # the food peak. A continuous number cannot wear one glyph per value, and the zone is the whole
    # of what one mark can honestly say about it; the exact percent is in the row tooltip.
    # **IS THAT RUNG UNSTAFFED, OR LOSING GROUND? — THE MAP BADGE'S OWN TWO QUESTIONS, ASKED OF
    # THE SAME TWO SEAMS** (`docs/plan_standing_upkeep.md` §4.6a). `BandOverlayRenderer` forks its
    # source plate on exactly this pair and drops the percent; this row printed a confident
    # `▦45%` whatever the staffing, so one screen carried two verdicts and the wrong one was the
    # one with a number on it.
    #
    # **IT IS NOT RE-DERIVED HERE — not from the crew count, not from the percentage sitting
    # right there.** `SourceForecast.build_is_stalled` is the ONE producer of this verdict and the
    # map badge calls the same function on the same two inputs, so the two surfaces cannot come
    # apart again. A build merely PARKED with its keeping covered answers `false` and keeps its
    # number, because that number is honest.
    # **ANOTHER PEOPLE'S BUILD IS NOT OURS**: only the owner's work moves the meter, so the row names
    # whose it is (line two, warn ink) and the ready slot offers and reports nothing of ours.
    var foreign_owner := RungQuotes.foreign_owner(rung_source, HudComposeVocab.BARE_FORECAST_PREFIX)
    var foreign_build := ""
    var foreign_band_id := HudConst.NO_BAND_ID
    var foreign_band_name := ""
    if foreign_owner != RungQuotes.NO_FOREIGN_OWNER:
        # The BAND only, on the row (screen space), as a link; the people's name where the wire
        # names no builder or the roster does not hold it.
        foreign_band_id = RungQuotes.builder_band(rung_source, HudComposeVocab.BARE_FORECAST_PREFIX)
        foreign_band_name = _band_labor.builder_label(foreign_band_id)
        if foreign_band_name == "":
            foreign_band_id = HudConst.NO_BAND_ID
        if not building.is_empty():
            foreign_build = HudWorkVocab.WORK_ROW_FOREIGN_BUILD_FORMAT % [
                foreign_band_name if foreign_band_name != "" else FactionMark.faction_name(foreign_owner),
                HudComposeVocab.improvement_running_label(String(building.get("policy", ""))).to_lower(),
                HudFormat.progress_percent(float(building.get("progress", 0.0)))]
        building = {}
        ready = {}
    # **THE CREW IS THE SITE'S OWN**: the builders the sim staffed on THIS source's build this turn.
    var builders := SourceForecast.build_crew_staffed(rung_source,
        HudComposeVocab.BARE_FORECAST_PREFIX)
    # **THE BUILD SLOT'S HOVER, RESOLVED ONCE FOR BOTH THE MARK AND THE ROW** (§4.7a ①, §2.8).
    # The sentence says what the press does — it OPENS A TRACK now rather than queueing outright,
    # so a hover still promising a one-click declaration would describe a control that no longer
    # exists. The line beneath is the NEXT rung's PRICE — its `<rung>WorkCost` pile and its
    # `<rung>UpkeepDemand` rate — which left the compose sheet on Ray's call that a cost belongs on
    # the surface that queues and funds jobs. **No turn count**: the BUILD QUEUE row's date is the
    # sim's chained answer, and a second estimate here would be two producers for one number.
    #
    # **A RUNNING BUILD'S SLOT OPENS THE SAME TRACK AND SAYS SO INSTEAD.** It quotes no price: the
    # price it would state is the rung already being raised, which the face beside it is metering.
    var ready_tooltip := ""
    if not ready.is_empty():
        var ready_rung := String(ready.get("policy", ""))
        ready_tooltip = HudFormat.join_tooltip_lines([
            HudWorkVocab.WORK_ROW_READY_TRACK_TOOLTIP,
            DetailFormat.build_price_clause(
                SourceForecast.build_work_cost(rung_source,
                    HudComposeVocab.BARE_FORECAST_PREFIX, ready_rung),
                SourceForecast.BUILD_TURNS_NO_ESTIMATE,
                SourceForecast.build_upkeep_demand(rung_source,
                    HudComposeVocab.BARE_FORECAST_PREFIX, ready_rung),
                SourceForecast.source_kind_for_labor(kind))])
    # **THE ONE `⚠`'S SENTENCES** (the work strip): the existing hover of every hazard the sim flags on
    # this row, collected here and drawn once by `WorkStrip`. Nothing below derives a warning.
    var warn_lines: Array[String] = []
    if bool(yld.get("warn", false)):
        warn_lines.append(HudWorkVocab.WORK_WARN_OVERDRAW_LINE)
    # **THE ONE AT-RISK MARK, AND IT USED TO BE TWO** (`docs/plan_standing_upkeep.md` §4.6a).
    # `SourceForecast.is_under_kept` is the single test on both webs and on both sides of
    # completion: the band's keeping pool owes an at-risk meter at any fullness, so a half-built
    # rung and a held one are short for the same reason and have the same remedy. It was split on
    # `build_is_in_flight` into a keeper warning and a builder warning — a distinction that existed
    # only while an unbuilt rung was billed to its BUILD crew, and which had the board telling a
    # player to staff builders for a bill the keeping pool owes.
    #
    # **IT MEASURES THIS SOURCE'S SHARE OF THE POOL AGAINST ITS KEEPING DEMAND** (§2.5) — the herd
    # drawer's `Keepers` row and the source card's rung mark call the same test, so no two surfaces
    # can disagree. It counted the per-source `maintain` crew until maintenance left the tile; that
    # crew no longer exists, so the count went to `0` on every managed source and the ⚠ would have
    # been permanently up.
    #
    # **THE NOTE NAMES THE BAND ROLE THAT MOVES IT, NOT THIS ROW'S `+`** — the stepper beside it
    # moves the TAKE crew, so the remedy is the WORKFORCE zone's Husbandry or Agriculture card.
    # The two are the same sentence about different webs, which is why the pair is keyed on `kind`
    # rather than spelled twice.
    var under_kept := SourceForecast.is_under_kept(
        rung_source, HudComposeVocab.BARE_FORECAST_PREFIX)
    # **AND THE COUNTDOWN RIDES THIS ROW'S HOVER — ONLY THIS ONE.** The source's own card states
    # the same first sentence and no figure at all: this board is where staffing is decided this
    # turn, so *how long you have* is actionable here, while a card is where you look at the
    # ground and a number you cannot act on from it is noise. **One producer with a flag**
    # (`HudWorkVocab.under_kept_tooltip`), never two, or the two surfaces word one hazard
    # differently. The rung it names is `at_risk_rung`'s — the newest meter carrying work, the
    # same routing the built row's own mark uses — because a source publishes ONE countdown and
    # can carry two meters.
    #
    # **`at_risk` IS READ BEFORE `grace`, and the two zeros are opposite news** (`upkeep_state`'s
    # own rule): `0` grace on an at-risk source means the penalty is biting THIS turn, while a
    # source that is not at risk states a `0` meaning nothing is at stake — so the flag decides,
    # and an unflagged source counts down from now.
    #
    # **AND WHEN THE MISSING THING IS A GOOD, THE NOTE NAMES IT INSTEAD** (§2.7). The row's own
    # published pair — what its SOURCE was billed in materials and what the band's store paid —
    # is what says so, and it supersedes the staffing sentence because it names a remedy the
    # keeping stepper cannot reach: twelve keepers do not mend a fence with no hurdles. The
    # countdown is unchanged, since either shortfall drives the same decay through the same
    # grace.
    var material_note := HudWorkVocab.material_short_note(
        SourceForecast.material_payoff_rows(m.get(
            SourceForecast.ASSIGNMENT_MATERIAL_UPKEEP_DEMAND_KEY, [])),
        SourceForecast.material_payoff_rows(m.get(
            SourceForecast.ASSIGNMENT_MATERIAL_UPKEEP_SUPPLIED_KEY, [])))
    # ⛔ **A GOOD-SHORT ROW IS UNDER-KEPT WHATEVER ITS WORK ACCOUNT SAYS, and reading only the work
    # gate would have hidden the whole arm.** The two currencies are billed and judged SEPARATELY —
    # that separation is the wire's own rule, so a full store cannot paper over missing hands —
    # which means a pen whose keepers are paid in full and whose fence is not has
    # `upkeep_shortfall == 0` and is losing its rung all the same. One shortfall of EITHER kind
    # trips the same grace and drives the same decay, so it earns the same ⚠, the same slot and
    # the same countdown.
    var at_risk := under_kept or material_note != ""
    # **WHETHER THIS SITE'S OWN KEEPING TOOLS CAME UP SHORT** (`upkeepToolsShort`,
    # `docs/plan_site_crews.md` §2.2). The site's crew keeps it, so the tool claim is the site's —
    # read off the source the row is about, never off a band-wide pool.
    var tools_short := SourceForecast.upkeep_tools_short(rung_source,
        HudComposeVocab.BARE_FORECAST_PREFIX)
    # …and WHICH tools, off the site's own `upkeep_toe` lines and the roster's names. The bool
    # stays the gate (it is the viewer-scoped verdict); the lines only name what it says.
    var tools_named := _site_short_tool_names(rung_source) if tools_short else ""
    # **WHAT THE SITE'S CREW KEPT AGAINST WHAT IT OWES, AND HOW MANY HANDS THAT TOOK** — the row's
    # site-crew line and its keeping mark read these three off the wire and derive nothing.
    var keep_state := SourceForecast.upkeep_state(rung_source,
        HudComposeVocab.BARE_FORECAST_PREFIX)
    var keep_kept := float(keep_state.get("supplied", SourceForecast.NO_UPKEEP_DEMAND))
    var keep_demand := float(keep_state.get("demand", SourceForecast.NO_UPKEEP_DEMAND))
    # **THIS ROW'S OWN keeping hands**, not the site's `upkeep_hands` — that sums every band
    # keeping the site, so two bands on one patch would each draw the other's tenders.
    var keep_hands := float(m.get(SourceForecast.ASSIGNMENT_KEEP_HANDS_KEY,
        SourceForecast.NO_UPKEEP_DEMAND))
    var site_short := HudWorkVocab.site_keeping_is_short(keep_kept, keep_demand)
    var standing := SourceForecast.standing_improvement(rung_source,
        HudComposeVocab.BARE_FORECAST_PREFIX)
    var rung_word := DetailFormat.improvement_done_noun(standing, rung_source,
        HudComposeVocab.BARE_FORECAST_PREFIX)
    if rung_word == "":
        rung_word = HudWorkVocab.SITE_CREW_RUNG_WILD
    var under_kept_hint := ""
    if at_risk:
        var source_kind := SourceForecast.source_kind_for_labor(kind)
        var upkeep := SourceForecast.upkeep_state(rung_source,
            HudComposeVocab.BARE_FORECAST_PREFIX)
        under_kept_hint = HudWorkVocab.under_kept_tooltip(kind,
            DetailFormat.rung_badge_word(SourceForecast.at_risk_rung(
                rung_source, HudComposeVocab.BARE_FORECAST_PREFIX, source_kind), rung_source,
                HudComposeVocab.BARE_FORECAST_PREFIX),
            int(upkeep["grace"]) if bool(upkeep.get("at_risk", false)) else 0, material_note,
            tools_short, tools_named)
    # **THE KEEPING SHORTFALL FLIES THE ROW'S OWN KEEPING MARK** (`_build_site_keeping_mark`), so
    # the marks run adds a `⚠` only where the loss is a missing GOOD with the work account paid —
    # the one at-risk case the keeping mark does not state.
    if at_risk:
        warn_lines.append(under_kept_hint)
    if at_risk:
        # **IT TAKES THE SLOT, where it used to yield to whatever was already in it.** The two
        # notes could not co-occur while containment came off the hunting crew — a herd could not
        # be short of hunters and overstaffed with them at once — and with the crews split they
        # can: an overstaffed TAKE crew on a source nobody keeps is an ordinary state. They are not
        # equal in weight, so the slot is not first-come: the overstaff note says some hands bring
        # nothing home, and this one says the ground or the flock is being lost.
        note = HudWorkVocab.under_kept_note(kind, material_note, tools_short, tools_named)
        note_severity = HudWorkVocab.under_kept_note_severity(material_note)
    # **A PEN THE SIM SAYS IS UNDERFED FLIES THE SAME WARNING THE MAP AND THE TURN ORB DO** —
    # `PenStatus.herd_is_starving`, the one test the tile card's `Fed` row, the map's distress badge
    # and the orb's `starving_pen` item all ask. The row said `Penned` and nothing else while all
    # three warned. It takes the note slot only when the rung-loss note above has not (that is the
    # graver one), and always the `⚠` and the hover.
    var pen_underfed := kind == SourceForecast.LABOR_KIND_HUNT and PenStatus.herd_is_starving(rung_source)
    if pen_underfed:
        warn_lines.append(DetailFormat.pen_underfed_hover(rung_source))
        if note == "":
            note = DetailFormat.pen_underfed_note(rung_source)
            note_severity = HudWorkVocab.NOTE_SEVERITY_WARN
    # **A PEN THAT WOULD PAY NOTHING IS A PURE LOSS** — the Corral rung (on offer or in flight) forecast at
    # this row's floor pays under the flow floor. The sentence is a warning about the RUNG, so it rides the
    # strip's `⚠` on the row and on the sheet alike (it lived on the retired improvement control).
    if kind == SourceForecast.LABOR_KIND_HUNT and not rung_source.is_empty():
        var pen_rung := String(building.get("policy", "")) if not building.is_empty() \
            else String(ready.get("policy", ""))
        if pen_rung == SourceForecast.IMPROVEMENT_CORRAL and _pen_rung_pays_nothing(
                SourceForecast.improvement_forecast(rung_source,
                    SourceForecast.source_kind_for_labor(kind), HudComposeVocab.BARE_FORECAST_PREFIX,
                    floor, pen_rung), band):
            warn_lines.append(HudComposeVocab.IMPROVEMENT_DEAL_DEPLETED_NOTE)
    # **AND THE ROW FLIES A MARK OF ITS OWN FOR IT** — a KIT, never a second ⚠. The two hazards
    # have opposite remedies (the bench against the stepper), so one glyph for both would make a
    # player hover every marked row to learn which it is: the discovery problem this arc was
    # reported for. It is APPENDED rather than substituted — a row can be overdrawing, at risk
    # AND short of gear, and each of those is its own mark.
    if kit_note != "":
        warn_lines.append(kit_note)
    # **…AND THE ROW SHORT OF THE CREW IT ASKED FOR** shares that one ⚠ (a need row has no standing crew to be short).
    if not is_need_row:
        _add_short_crew_warn(warn_lines, workers, int(m.get("max_workers", 0)), int(m.get("useful_crew", 0)),
            m.get(SourceForecast.ASSIGNMENT_KIT_TOE_KEY, []) as Array, kit_note,
            int(m.get("bare_idle", 0)) != 0, int(m.get("hold_crew", 0)))
    # **THE WORK PARTY ON THIS ROW** (`docs/plan_civilization_steps.md` §One work party), read
    # ONCE here so the row's block, its height and the board's own reservation all ask the same
    # answer. `SourceForecast.party_readout` is the only place the wire's party keys are read and
    # the only place *"is there a party"* is decided.
    var party := SourceForecast.party_readout(m)
    # **MIGRATION MODE ON A HUNT ROW** — whether the row offers the toggle, whether it is on, and
    # the one status line saying where the band stands. Read once here, with the live herd in hand,
    # so the row's block, its height and the board's reservation all ask one answer.
    var follow_on := kind == SourceForecast.LABOR_KIND_HUNT and bool(m.get("move_with_herd", false))
    var follow_offered := kind == SourceForecast.LABOR_KIND_HUNT and (follow_on \
        or String(live_herd.get("size_class", "")) == HudComposeVocab.SIZE_CLASS_MIGRATORY)
    var follow_line := _follow_status_line(band, live_herd) if follow_on else ""
    # **HUNTING BY NEED** — the need row's count, primary line and meter, and a donor row's lent
    # hands. `behind` reads the same tiles the follow status does. The "From" source list needs
    # the SORTED board, so `_attach_muster_sources` fills it once the order is known.
    var muster_crew := int(m.get("muster_crew", 0))
    var meat_turns := float(m.get(HudWorkVocab.NEED_RUNWAY_KEY, BandFoodStatus.UNLIMITED_TURNS))
    var need_primary := ""
    if is_need_row:
        need_primary = HudWorkVocab.need_primary_line(muster_crew, int(m.get("turns_to_kill", 0)),
            _need_animal_noun(live_herd, herd_id),
            int(m.get(HudWorkVocab.NEED_TURNS_UNTIL_KEY, HudWorkVocab.NEED_TURNS_UNKNOWN)),
            _follow_hexes_behind(band, live_herd) > 0,
            int(roundf(meat_turns)) if BandFoodStatus.is_limited(meat_turns) else 0)
    return {
        "need_row": is_need_row, "muster_crew": muster_crew,
        "hunt_useful_workers": int(m.get(SourceForecast.ASSIGNMENT_HUNT_USEFUL_WORKERS_KEY, 0)),
        "lent_to_hunt": int(m.get("lent_to_hunt", 0)),
        "need_primary": need_primary,
        "need_progress": clampf(float(m.get("kill_progress", 0.0)), 0.0, 1.0),
        "need_from": "",
        "key": String(key), "kind": kind, "icon": icon, "icon_texture": icon_texture,
        "label": label,
        # ⛔ **A PARTY ROW STATES WHAT ARRIVES HOME, NOT WHAT IS TAKEN.** The amortized rate and
        # the steady rate coincide by construction, so the board prints ONE number and a far
        # posting never reads `0.0 · in transit` — which is the whole argument for hanging the
        # party off the row that staffed it: a near row and a far row are comparable figures on
        # one board.
        #
        # **It is a SUBSTITUTION and not a second figure, so the row, the zone head's total and
        # the filter chips cannot disagree** — all three read this key. Today the two are the
        # same number on the wire (`systems::labor` settles the row's own projection through the
        # party's flow: `row.realized = steady` and `party.net_rate_home = steady` come out of
        # one expression), so this changes no arithmetic; what it changes is WHICH field the
        # board is reading, and the one it reads now is the one that means *what the larder
        # gets*.
        "rate": float(party[SourceForecast.ASSIGNMENT_NET_RATE_HOME_KEY]) \
            if SourceForecast.party_is_posted(party) else float(yld.get("rate", 0.0)),
        # The row's FODDER component (issue #449), 0 on every hunt row and on any patch that
        # grows no feed.
        # Carried so the row's one-slot rate, the header total and the inspector sentence all state
        # a hay Field's whole product instead of reading it as a dead tile.
        "fodder_rate": float(yld.get("fodder_rate", 0.0)),
        # …and its MATERIAL component, a VECTOR (arc #527 follow-up). Empty on every row that
        # pays no material; an inedible quarry's whole product is here, which is what stops a
        # hunted wolf pack reading `+0.00 /turn` on the board it is commanded from.
        "material_rows": yld.get("material_rows", []),
        "has_yield": bool(m.get("has_yield", false)),
        "workers": workers, "pending": pending, "warn": bool(yld.get("warn", false)),
        # **ONE FLAG, WHERE THERE WERE TWO** (`docs/plan_standing_upkeep.md` §4.6a). It was
        # `under_herded` beside `unbuilt` — a keeper warning and a builder warning, split on
        # whether the meter was full — and one keeping pool owes both now, so the second key was a
        # distinction with nothing under it.
        #
        # ⛔ **AND THE SURVIVOR IS NO LONGER CALLED `under_herded`, BECAUSE IT STOPPED MEANING
        # THAT.** It is short in EITHER CURRENCY (§2.7): a pen whose keepers are paid in full and
        # whose fence is not is losing its rung exactly as fast, and calling that state
        # *under-herded* named a headcount nothing here reads. What it holds is **this source is
        # losing its rung, for any reason** — the source card's own `At risk:` vocabulary — so it
        # is spelled the way `SourceForecast.upkeep_state`'s gate is, and the row's stripe and its
        # ⚠ answer to it rather than to the work account alone.
        "at_risk": at_risk,
        "keep_kept": keep_kept, "keep_demand": keep_demand, "keep_hands": keep_hands,
        "keep_tools_short": tools_short, "keep_tools_named": tools_named, "rung_word": rung_word,
        # The rung the source STANDS on (`SourceForecast.standing_improvement`), the verb behind `rung_glyph`.
        "standing_improvement": standing,
        # **THE SITE'S TENDING IN WHOLE WORKERS AND TURNS** — the `⚠` hover and the inspector's
        # bill both render it. The rung after the build is the DECLARED destination, `""` while no
        # build is in flight here.
        "tending": HudWorkVocab.tending_of(rung_source, HudComposeVocab.BARE_FORECAST_PREFIX,
            DetailFormat.improvement_done_noun(destination_rung, rung_source,
                HudComposeVocab.BARE_FORECAST_PREFIX) if not building.is_empty() else ""),
        "upkeep_material_terms": RungLadder.upkeep_material_terms(
            rung_source, HudComposeVocab.BARE_FORECAST_PREFIX),
        # **THE SITE'S OWN BUILD CREW, AND THE HOVER COMPOSED FROM IT**: the strip's phase is
        # `builders_staffed` (nobody on the build = stalled) and its ladder chip hovers `build_tip`.
        WorkStrip.ROW_BUILDERS_KEY: builders,
        WorkStrip.ROW_BUILD_TIP_KEY: DetailFormat.build_crew_tooltip(rung_source,
            HudComposeVocab.BARE_FORECAST_PREFIX, _item_display_names, false) \
            if not building.is_empty() else "",
        "note": note, "note_severity": note_severity,
        # **THE GEAR SHORTFALL, IN ITS OWN SLOT** — `""` on a row that is not short, on a row
        # whose kit carries nothing (the sim hands `none` back the whole head count, so the
        # equality speaks for it) and on a PENDING row, which states no coverage until the
        # recapture re-cuts the band's ledger. Its ink is `HudWorkVocab.KIT_SHORT_SEVERITY`,
        # which is amber and not the missing-good red: a short kit makes the work dearer, it
        # does not stop it.
        "kit_note": kit_note,
        "muted_note": String(yld.get("muted_note", "")), "warn_lines": warn_lines,
        # The source's STANDING RUNG — orthogonal to `marks`, which carries the verb in flight.
        "rung_glyph": String(rung.get("glyph", "")), "rung_tooltip": String(rung.get("tooltip", "")),
        "rung_sprite": String(rung.get("sprite", "")),
        # …and the same rung's FACE, for the inspector strip's head line (§4.9 item 12c). It rides
        # the model beside the glyph because the two are one answer in two registers — a mark for
        # the row, a face for the strip — and `SourceForecast.standing_improvement` is the single
        # fork both go through. `""` on a wild source. **The board row does NOT draw this**: the
        # row has a fixed mark column and 356px of zone, which is why the mark exists at all.
        "rung_face": DetailFormat.standing_rung_face(rung_source,
            HudComposeVocab.BARE_FORECAST_PREFIX,
            SourceForecast.source_kind_for_labor(kind)),
        # **WHETHER THIS ROW MAY DECLARE ANOTHER FENCED RING, AND WHETHER ONE IS ALREADY UP**
        # (`docs/plan_standing_upkeep.md` §4.9 item 12c). Only a CORRALLED herd has a pen to widen,
        # which is the standing rung rather than a flag of its own — one fork, the same
        # `standing_improvement` the mark and the face already go through. The two are mutually
        # exclusive by construction: a ring in flight withdraws the offer, which is what stops a
        # second being declared over the first.
        "ring_in_flight": SourceForecast.pen_ring_is_in_flight(live_herd),
        "ring_offered": SourceForecast.standing_improvement(rung_source,
                HudComposeVocab.BARE_FORECAST_PREFIX) == SourceForecast.IMPROVEMENT_CORRAL \
            and not SourceForecast.pen_ring_is_in_flight(live_herd),
        # …and how far it has got, for the mark's hover alone. `pen_extend_fraction` is the ONE
        # division of the ring's work pair, shared with the build queue row's percentage, so one
        # ring can never be quoted two ways.
        "ring_progress": SourceForecast.pen_extend_fraction(live_herd),
        # The rung this source could climb NOW ("" for none) — see `ready` above.
        "ready_policy": String(ready.get("policy", "")), "ready_glyph": String(ready.get("glyph", "")),
        "ready_sprite": _verb_mark(String(ready.get("policy", ""))),
        # …and the hover BOTH the mark and the row state, resolved once above.
        "ready_tooltip": ready_tooltip,
        # The LEG the crew is on right now, and how far into it. Both Work-tab readouts spend
        # this trio — the row's rung chip and the queue row's percent-and-verb — so they cannot
        # name two different rungs. See `RungGates.leg_in_progress` for why it is the leg rather
        # than the entry's destination.
        "building_policy": String(building.get("policy", "")),
        "building_glyph": String(building.get("glyph", "")),
        "building_sprite": _verb_mark(String(building.get("policy", ""))),
        "building_progress": float(building.get("progress", 0.0)),
        # **A RING QUOTES ITS OWN METER, BECAUSE THE LADDER HAS NOTHING TO QUOTE FOR IT.** An
        # `extend_pen` entry widens the pen rung its herd already stands on — there is no leg to
        # climb, only more of the one the source is already on — so `building` above is empty, the
        # trio beside this reads `0%`, and it would read `0%` for the ring's whole life. The ring's
        # real meter is the herd's own `pen_extend_progress` / `pen_extend_cost` pair, in WORK
        # UNITS, and `SourceForecast.pen_extend_fraction` is the same single division the work
        # row's mark hover comes through — so the mark and the queue row cannot quote one ring two
        # ways. (It was the herd drawer's `Fencing N%` badge that shared it until §4.9 item 12c
        # retired the badge.) `PEN_EXTEND_EMPTY_METER` on every entry that is not a ring: the field
        # is meaningful only under the ring branch that `improvement` selects.
        "build_ring_progress": SourceForecast.pen_extend_fraction(live_herd) \
            if improvement == SourceForecast.BUILD_JOB_EXTEND_PEN \
            else SourceForecast.PEN_EXTEND_EMPTY_METER,
        # **WHAT THAT RUNG COSTS, BOTH HALVES — the one-off pile and the standing rate.** They ride
        # the model because this is where the raw wire source is in hand, and TWO surfaces spend
        # them: the queue row's tooltip states the job's full price, and the POOLS block reads the
        # rate to mark a keeping pool a queued job is about to need. Composed off the DESTINATION
        # rung so a pending declaration prices identically to a placed entry — which is the whole
        # of what makes the warning arrive at DECLARE time rather than a turn later — and
        # deliberately NOT off the leg in flight, whose cheaper rung would understate a two-leg
        # job's bill on the one surface that quotes it.
        "build_work_cost": SourceForecast.build_work_cost(rung_source,
            HudComposeVocab.BARE_FORECAST_PREFIX, destination_rung),
        "build_upkeep_demand": SourceForecast.build_upkeep_demand(rung_source,
            HudComposeVocab.BARE_FORECAST_PREFIX, destination_rung),
        # …and the BARE per-worker work rate that source publishes, which is what the POOLS block
        # prices a keeping pool's own hands at when the queue is the only thing asking for them.
        # Read here because this is where the raw wire source is in hand, exactly as the two
        # prices above are.
        "build_work_per_worker_turn": SourceForecast.build_work_per_worker_turn(rung_source,
            HudComposeVocab.BARE_FORECAST_PREFIX),
        # **AND WHAT THE SIM IS ALREADY BILLING THIS SOURCE**, which is what stops the POOLS block
        # counting one job twice: a queue entry keeps its position while its meter climbs, so the
        # moment the first work is banked the source's own `upkeepDemand` states the very rate the
        # queued entry is still quoting.
        "live_upkeep_demand": float(SourceForecast.upkeep_state(rung_source,
            HudComposeVocab.BARE_FORECAST_PREFIX).get("demand", SourceForecast.NO_UPKEEP_DEMAND)),
        "foreign_build": foreign_build,
        "foreign_band_id": foreign_band_id,
        "foreign_band_name": foreign_band_name,
        "floor": floor, "improvement": improvement, "x": x, "y": y, "herd_id": herd_id,
        # **WHERE THE PLAYER PUT THIS ROW WHEN THE BAND RUNS SHORT** (`docs/plan_standing_upkeep.md`
        # §4.9 item 9b) — one of the three WORDS, normalized by `effective_worker_map`. It rides
        # beside the floor because it is the same kind of thing: a standing property of the row
        # the player states, which line two prints and the inspector's picker edits.
        "priority": HudWorkVocab.work_priority_of(m.get("priority", "")),
        # **WHERE THIS ROW'S WORKERS ARE STANDING, WHEN IT IS NOT WHERE THE BAND IS.** The whole
        # readout in one key: `{present: false}` on the ordinary local row, whose block is not
        # drawn at all and which renders exactly as it did before the work party existed.
        "party": party,
        "follow_offered": follow_offered, "move_with_herd": follow_on,
        "follow_line": follow_line,
        # …and the one line saying who is walking home from this source and when they are free
        # (`HudWorkVocab.row_homeward_line`), `""` while nobody is. The party block closes on it.
        "homeward_line": HudWorkVocab.row_homeward_line(m),
        # …and the one saying how many of the row's own hands are walking back to it.
        "rejoining_line": HudWorkVocab.row_rejoining_line(m),
        # The sim's own chained estimate for the source, the strip's `done in ≈T` input.
        "build_turns": SourceForecast.build_turns_remaining(
            rung_source, HudComposeVocab.BARE_FORECAST_PREFIX),
        # **WHERE THE QUEUED ENTRY IS TAKING THIS SOURCE, AND WHAT IS LEFT OF THE CLIMB**
        # (`docs/plan_standing_upkeep.md` §2.8). An entry names a DESTINATION and lays every rung
        # between where the source stands and there, so it is ONE queue row with its legs INSIDE
        # — the block reads both off the model here, beside the position and the countdown they
        # belong with. `""` / `[]` on a source no band has queued.
        "build_destination": SourceForecast.build_destination_rung(
            rung_source, HudComposeVocab.BARE_FORECAST_PREFIX),
        "build_legs": SourceForecast.build_legs(
            rung_source, HudComposeVocab.BARE_FORECAST_PREFIX),
        # **WHAT THIS SITE IS BILLED TO STAND, PER TURN, AND WHETHER IT IS BILLED AT ALL.** One
        # list, spent twice: `_work_inspector_has_upkeep` reads its EMPTINESS as the gate, and
        # the bill line renders its TERMS. `RungLadder.upkeep_price_terms` carries why one
        # producer answers both, and why a wild source — standing on no rung, with no improvement
        # to keep — answers `[]`. Composed here for the reason the build fields above are: this
        # is where the raw wire source is in hand.
        #
        # ⛔ **THERE IS NO PER-SITE KEEPING KIT ON THIS MODEL.** A site's keeping tools follow
        # from its own rung (`docs/plan_pool_toe.md` §4), so the wire carries no such field.
        "upkeep_price_terms": RungLadder.upkeep_price_terms(
            rung_source, HudComposeVocab.BARE_FORECAST_PREFIX),
        # **WHY THE BUILDERS ARE HELD ON THIS ENTRY, THROUGH THE ONE PRODUCER THE SOURCE'S OWN
        # CARD USES** (`docs/plan_standing_upkeep.md` §4.6b). The countdown above says the pool is
        # stuck; these say which conjunct of the rung's gate refused, and — where the cause is the
        # escapement floor and the keeping is also short — what frees it. Composed here, beside
        # the other three build fields, because this is where the raw wire source is in hand;
        # the queue row spends it on its TOOLTIP, a one-line row having nowhere to put a
        # sentence. **`DetailFormat.build_blocked_lines` is that producer for BOTH surfaces** —
        # two copies of a refusal is how the card and the queue come to disagree — and the indent
        # is dropped because a tooltip hangs beneath no rung row.
        # **WHAT THE SHELF LACKS OF THE PILE THIS BUILD STILL DRAWS** — the queue row's own clause,
        # which the sim's `materials` cause cannot be: that key rides `-4` and fires only on an
        # EMPTY shelf. A pen ring weighs the pen rung's own pile at the ring's own meter.
        "build_material_shorts": DetailFormat.build_material_shortfalls(
            SourceForecast.corral_build_material_cost(rung_source,
                HudComposeVocab.BARE_FORECAST_PREFIX) \
                if improvement == SourceForecast.BUILD_JOB_EXTEND_PEN \
                else SourceForecast.build_material_cost(rung_source,
                    HudComposeVocab.BARE_FORECAST_PREFIX),
            DetailFormat.band_material_stock(band),
            SourceForecast.pen_extend_fraction(live_herd) \
                if improvement == SourceForecast.BUILD_JOB_EXTEND_PEN \
                else float(building.get("progress", 0.0))),
        "build_blocked_lines": DetailFormat.build_blocked_lines(
            rung_source, HudComposeVocab.BARE_FORECAST_PREFIX,
            SourceForecast.source_kind_for_labor(kind),
            HudWorkVocab.BUILD_TOOLTIP_UNINDENTED, floor, _band_labor.world_herds()),
        # **THE KIT THIS CREW IS ALREADY WORKING UNDER** (`LaborAssignment.kitId`, always a real
        # roster id on a forage/hunt row). It rides the model for one reason: `_emit_work_assign`
        # RESTATES it, so a `+`/`−` on the board cannot silently re-kit a crew back to the job
        # default — the same rule, and the same failure, as the improvement axis beside it.
        "kit_id": String(m.get("kit_id", KitRoster.NO_KIT_ID)),
        # **THE SIM'S CREW AND HOW IT DIVIDES** (#871) - the three passes' answer, read off the
        # merged row (`HudBandLaborState.STAFFED_KEYS`). The row draws a read-only number and the
        # crew bar from these; the Max is the player's, the only crew control a staffed row has.
        "max_workers": int(m.get("max_workers", 0)),
        "hold_crew": int(m.get("hold_crew", 0)),
        HudWorkVocab.ROW_HANDS_TO_BENCH_KEY: String(m.get(HudWorkVocab.ROW_HANDS_TO_BENCH_KEY, "")),
        "keepers_staffed": int(m.get("keepers_staffed", 0)),
        "kitted_staffed": int(m.get("kitted_staffed", 0)),
        "bare_staffed": int(m.get("bare_staffed", 0)),
        "kit_names": HudWorkVocab.toe_item_names(
            m.get(SourceForecast.ASSIGNMENT_KIT_TOE_KEY, []) as Array, _item_display_names),
        "schedule": HudBandLaborState.as_schedule(m.get("arrival_schedule", null)),
        "tooltip": HudFormat.join_tooltip_lines([String(yld.get("tooltip", "")),
            HudFormat.floor_hint(floor, kind),
            # **THE HAZARD THE FLAG BELOW IS RAISED FOR, IN THE ONE WORD ALL THREE WEBS USE.** A
            # row cannot carry a mark the player cannot read: on a band with no idle hands the
            # cap note above is empty, so without this the attention flag would have no sentence
            # anywhere on the row explaining what it is for.
            # **ONE LINE, ONE FACT, ON EITHER SPELLING OF THE CONDITION**: the closed-form clause
            # (`⚠ overstaffed`, where the wire published no ceiling) states its figure on the hover
            # in the same words the published one does — `⚠ Overstaffed: 2 of 3 herders add nothing`.
            "" if overstaffed == "" else SourceForecast.overstaff_hover(
                workers - useful, workers, row_crew_noun),
            # **THE KIT SHORTFALL RIDES THE HOVER for the same reason `overstaffed` does**: it
            # raises the row's attention flag, and a row may not carry a mark whose sentence is
            # nowhere on it. The board row has no prose line — the full pair is drawn in the
            # inspector card's KITS section, beside the picker that chose the kit.
            kit_note,
            under_kept_hint,
            DetailFormat.pen_underfed_hover(rung_source) if pen_underfed else "",
            ready_tooltip,
            HudWorkVocab.WORK_ROW_OPEN_HINT]),
        # A source wants attention when it overdraws, wastes workers, or is still unacknowledged.
        # **`note` AND `overstaffed` ARE ONE CONDITION WITH TWO SOURCES, AND THEY ARE MUTUALLY
        # EXCLUSIVE BY CONSTRUCTION** (see where `overstaffed` is resolved). `note` is the sim's
        # `workers_needed` telemetry in figures; `overstaffed` is this client's ceiling reading,
        # emitted only where the wire is silent. So the flag below is raised by whichever one
        # spoke, and the row can never carry both.
        # **AND A ROW WHOSE GEAR DOES NOT REACH ITS CREW WANTS IT TOO.** This chip's count is
        # what answers *how many rows are short* at a glance — deliberately, in place of the
        # band-level *"you are short N kits"* readout Ray declined: *"we don't need it if in the
        # work tab we show each row that is short of kits."*
        "attention": bool(yld.get("warn", false)) or note != "" or pending
            or overstaffed != "" or kit_note != "" or pen_underfed,
}

## **HOW FAR THIS ROW'S GEAR REACHES, AS THE ROW'S OWN SENTENCE** — `""` for every row with nothing
## to report, which is most of them.
##
## **THE SIM'S OWN PAIR, NEVER A CLIENT DIVISION** (`LaborAssignment.kitWorkersHolding` over the
## `workers` beside it). The band's ledger is cut ONCE over every row reaching for each item, settled
## by the rows' Priority — High first — with the largest remainder deciding only inside a short tier,
## so what one row holds depends on the rows BESIDE it and their marks, which no item count on this
## row could reproduce.
##
## Silent in four states, each for its own reason:
## - **NOT SHORT** — the rule, and the same test states it for an ITEMLESS kit: the sim hands `none`
##   back the row's whole head count on purpose, so the equality speaks for it and there is no
##   client-side `none` branch to keep in step.
## - **NO COVERAGE STATED** — a PENDING row, whose settled pair describes a staffing the `+` has
##   already moved (`HudBandLaborState.effective_worker_map`).
## - **A KIT THIS ROSTER DOES NOT CARRY** — an id held over from another world. The sentence names
##   the kit, and naming it `""` would state a shortfall of nothing.
##
## `KitRoster.shortfall_sentence` composes the figures, so this row and the compose sheet that
## staffed it state one shortfall in one wording.
##
## ⛔ **SHORT IS THE ROW'S OWN TABLE OF EQUIPMENT (`kit_toe`), NOT `kit_workers_holding < workers`.**
## Hands the row does not claim kit for work bare BY DESIGN, so the head-count comparison flags every
## over-crewed row falsely. A row is short where any CLAIMED item's line has `filled < required`, and
## the note NAMES those items — `Short of baskets`, `Short of spears and sleds` — off the equipment
## roster's display names, never counting them. An absent table claims nothing and says nothing.
## Would the pen rung's forecast payoff, at the band's output, round to nothing? Only the enclosing rung can
## say it ("Too depleted to PEN"); a plant rung paying zero is a different sentence.
func _pen_rung_pays_nothing(deal: Dictionary, band: Dictionary) -> bool:
    if deal.is_empty() or not bool(deal.get("enclosing", false)):
        return false
    var output := float(band.get("output_multiplier", SourceForecast.OUTPUT_FULL))
    return float(deal["payoff"]) * output < SourceForecast.FOOD_FLOW_MIN

func _work_row_kit_note(row: Dictionary) -> String:
    if not KitRoster.row_toe_is_short(row):
        return ""
    var names := HudWorkVocab.toe_short_item_names(
        row.get(SourceForecast.ASSIGNMENT_KIT_TOE_KEY, []) as Array, _item_display_names)
    if names != "":
        return HudWorkVocab.kit_short_note(HudWorkVocab.KIT_SHORT_ITEMS_FORMAT % names)
    # The roster has not named the items yet — the sentence the compose sheet states, off the counts.
    var coverage := KitRoster.row_coverage(row)
    var kit := KitRoster.kit_by_id(_band_labor.kits(),
        String(row.get("kit_id", KitRoster.NO_KIT_ID)))
    if coverage.is_empty() or kit.is_empty():
        return ""
    return HudWorkVocab.kit_short_note(KitRoster.shortfall_sentence(kit,
        int(coverage[KitRoster.ROW_COVERAGE_HELD_KEY]),
        int(coverage[KitRoster.ROW_COVERAGE_CREW_KEY])))

## The source's STANDING RUNG as `{glyph, tooltip}` — `{}` for WILD ground / a wild herd, which is the
## honest default and keeps the common row unmarked (see `HudWorkVocab.WORK_ROW_RUNG_TENDED_TOOLTIP`).
##
## **THE HIGHER RUNG IS TESTED FIRST, and that ordering is load-bearing**: a Field is ALSO
## `is_cultivated` and a penned herd is ALSO fully domesticated, so testing rung 2 first would mark
## every rung-3 source as a rung-2 one — collapsing exactly the distinction this mark exists to draw.
##
## The dicts are the RAW wire ones (`forage_patch_lookup` / `world_herds`), so every key is spelled
## BARE. Do NOT reach for the `patch_`-prefixed `tile_info` spellings here.
##
## ⛔ **THE POSITION COMES FROM `SourceForecast.standing_improvement`, NOT FROM EACH WEB'S PRIVATE
## FLAGS** (`docs/plan_standing_upkeep.md` §4.9 item 12c). It forked on `is_field` / `is_cultivated` /
## `corralled` / a `domestication >= HUSBANDRY_PROGRESS_COMPLETE` threshold — a reassembly of the very
## position the sim publishes outright as `current_rung`, which `improvement_is_done`'s own ⛔ records
## having removed one seam over. It mattered here the moment the INSPECTOR head line started stating
## the same rung's face (`DetailFormat.standing_rung_face`): a mark forking one way and a face forking
## another is two answers to *what is this source standing on*, and this row would draw both at once.
##
## **THE GLYPH AND THE HOVER STAY THIS FUNCTION'S**, because they are the MARK's — the face's glyph
## comes welded into `rung_built_label` and the hover names the crop, which no rung badge carries.
func _work_source_rung(kind: String, patch: Dictionary, herd: Dictionary) -> Dictionary:
    var source: Dictionary = patch if kind == SourceForecast.LABOR_KIND_FORAGE else herd
    match SourceForecast.standing_improvement(source, HudComposeVocab.BARE_FORECAST_PREFIX):
        SourceForecast.IMPROVEMENT_SOW:
            var field_crop := String(patch.get("committed_display_name", "")).strip_edges()
            return {
                "glyph": DetailFormat.field_glyph(), "sprite": HudConst.LABOR_POLICY_SOW,
                "tooltip": HudWorkVocab.WORK_ROW_RUNG_FIELD_TOOLTIP if field_crop == "" \
                    else HudWorkVocab.WORK_ROW_RUNG_FIELD_CROP_FORMAT % field_crop,
            }
        SourceForecast.IMPROVEMENT_CULTIVATE:
            var crop := String(patch.get("committed_display_name", "")).strip_edges()
            return {
                "glyph": DetailFormat.CULTIVATION_GLYPH, "sprite": SourceForecast.IMPROVEMENT_CULTIVATE,
                "tooltip": HudWorkVocab.WORK_ROW_RUNG_TENDED_TOOLTIP if crop == "" \
                    else HudWorkVocab.WORK_ROW_RUNG_TENDED_CROP_FORMAT % crop,
            }
        SourceForecast.IMPROVEMENT_CORRAL:
            return {"glyph": DetailFormat.CORRAL_GLYPH, "sprite": "corral",
                "tooltip": HudWorkVocab.WORK_ROW_RUNG_PENNED_TOOLTIP}
        SourceForecast.IMPROVEMENT_TAME:
            return {"glyph": DetailFormat.pastoral_glyph(), "sprite": HudConst.LABOR_POLICY_TAME,
                "tooltip": HudWorkVocab.WORK_ROW_RUNG_PASTORAL_TOOLTIP}
    return {}

func _sort_work_models(models: Array) -> void:
    if _work_sort == HudWorkVocab.WORK_SORT_NAME:
        models.sort_custom(_work_name_sorts_before)
    else:
        models.sort_custom(func(a, b): return _work_sorts_before(a as Dictionary, b as Dictionary))

## "Sort by name" — KIND FIRST, then label, then `key`.
##
## **THE LABEL PREFIX IS NOT A PROXY FOR THE KIND**, and the sort leads with the kind for that reason
## rather than because today's words happen to disagree. The `Forage`/`Hunt` filter chips select on
## `kind` (`_work_models_matching`), so a board ordered by label alone would not match the blocks
## those chips name whenever the two orders part.
##
## ⛔ **THEY PARTED UNTIL §4.9 item 12c AND THEY NO LONGER DO — the shipped vocabulary stopped being
## the witness.** The dead claim, verbatim: *"A forage row whose Cultivate improvement is done renders
## through `WORK_ROW_TEND_FORMAT` ("Tend (%d, %d)"), which is display only — its `kind` is still
## `forage`. With three live prefixes and "Forage" < "Hunt" < "Tend", a band working a wild patch, a
## herd and a Tended Patch would read Forage → Hunt → Tend, i.e. the forage block interrupted by the
## hunt block."* Every plant row reads `Harvest (…)` now and `"Harvest" < "Hunt"`, so label order and
## kind order coincide on every board the game can produce. **The rule is unchanged and the guard has
## to be synthetic**: `band_panel_preview` asserts the kind grouping over a hand-built pair whose
## labels run OPPOSITE to their kinds, because no shipped label can express that disagreement.
##
## The `key` tiebreak makes it a TOTAL ORDER. `sort_custom` is NOT stable in Godot and a label tie is
## genuinely reachable — two herds of the same species render the identical `WORK_ROW_HUNT_FORMAT`
## label — so without it two tied rows could swap on any unrelated re-render (a snapshot tick, a zone
## resize), which is the same row-jumps-under-the-pointer failure the default sort exists to remove.
## `key` is the source identity `_work_source_models` already assigns, i.e. the one available field no
## game state moves.
func _work_name_sorts_before(a: Dictionary, b: Dictionary) -> bool:
    # A BOOLEAN TIER, the same idiom `_work_sorts_before` uses, because there are exactly two labor
    # kinds. A third kind cannot be expressed this way — it would need an explicit rank table, since
    # a bool can only say "this one first".
    var a_is_forage := String(a.get("kind", "")) == SourceForecast.LABOR_KIND_FORAGE
    var b_is_forage := String(b.get("kind", "")) == SourceForecast.LABOR_KIND_FORAGE
    if a_is_forage != b_is_forage:
        return a_is_forage
    var by_label := String(a.get("label", "")).naturalnocasecmp_to(String(b.get("label", "")))
    if by_label != 0:
        return by_label < 0
    return String(a.get("key", "")) < String(b.get("key", ""))

## "Sort by yield", in TWO TIERS (issues #337 / #449) — the account order the rest of the arc uses:
## every FOOD-paying source first, ordered by its food figure descending; then the rest by their
## FODDER figure descending.
##
## **THIS IS NOT A RAW MAGNITUDE SORT, AND MUST NOT BE "FIXED" INTO ONE.** Ranking a hay Field's 0.40
## fodder above a patch's 0.15 food compares two quantities the sim publishes NO exchange rate
## between, and under a control labelled "sort by yield" that ordering asserts the meadow is the more
## productive source — a claim the game does not make and the player cannot check. Tiering asserts
## nothing about an exchange rate; it only fixes the ORDER OF ATTENTION.
##
## Why food takes the first tier is NOT "food is worth more per unit". It is that the larder is the
## live survival constraint the player is deciding against every turn, while fodder feeds the pens
## rather than the people. (Sorting on food ALONE was the original bug: it interleaved non-food
## sources among the zero-food rows at the bottom of the board, off page one on a busy band, which is
## the same "a source that pays no calories is worth nothing" reading the per-row work removed. A
## THIRD tier stood between these two for the trade account until arc #527 retired it.)
##
## A source paying into NO account has a fodder figure of 0.0 and therefore sorts to the BOTTOM of the
## fodder tier, i.e. last overall — unchanged in every board that grows no hay.
##
## **THE `key` TIEBREAK MAKES IT A TOTAL ORDER, and that is a correctness fix**: `sort_custom` is NOT
## stable in Godot and equal rates are common — two patches at the same food figure inside the food
## tier, and every source paying into no account at all, all of which sit together at 0.0 at the foot
## of the fodder tier. Tied rows could otherwise swap on any unrelated re-render. The tiebreak rides
## BELOW the tier + rate comparisons and changes neither.
func _work_sorts_before(a: Dictionary, b: Dictionary) -> bool:
    var a_pays_food := SourceForecast.has_component(float(a.get("rate", 0.0)))
    var b_pays_food := SourceForecast.has_component(float(b.get("rate", 0.0)))
    if a_pays_food != b_pays_food:
        return a_pays_food
    # Exact `!=` rather than `is_equal_approx`: an epsilon tie test is NOT transitive (a≈b and b≈c
    # without a≈c), which would break the strict weak ordering `sort_custom` requires — the very
    # property this tiebreak exists to establish.
    if a_pays_food:
        if float(a.get("rate", 0.0)) != float(b.get("rate", 0.0)):
            return float(a.get("rate", 0.0)) > float(b.get("rate", 0.0))
        return String(a.get("key", "")) < String(b.get("key", ""))
    if float(a.get("fodder_rate", 0.0)) != float(b.get("fodder_rate", 0.0)):
        return float(a.get("fodder_rate", 0.0)) > float(b.get("fodder_rate", 0.0))
    return String(a.get("key", "")) < String(b.get("key", ""))

func _find_work_model(models: Array, key: String) -> Dictionary:
    if key == "":
        return {}
    for m in models:
        if String((m as Dictionary).get("key", "")) == key:
            return m
    return {}

## Re-send this source's `assign_labor` at a new worker count (and optionally a new policy) — the
## same emit the old Current-actions stepper made.
##
## **THE IMPROVEMENT RIDES EVERY CREW EDIT** (issue #442). `assign_labor` deliberately does not touch
## the second axis, so a `+`/`−`/Unassign/stance pick that let the pending overlay default to
## `IMPROVEMENT_NONE` would blank the axis for the rest of the turn: the row's build badge and its
## `⌃`-vs-progress slot would flip back to advertising the very rung already under way. (It used to
## move the row's worker CAP too, through the retired `herd_crew_floor`; that floor went with the
## keeper crew's move onto its own allocation.) The row MODEL already carries
## the value `effective_worker_map` resolved (confirmed assignment overlaid with any pending edit), so
## it is restated from there rather than re-derived — re-deriving could disagree with the board the
## player is clicking on.
## `floor` defaults to `RESTATE_STANDING_FLOOR` — a sentinel outside the legal `0..1` range, so
## "leave the floor alone" is expressible on an axis where every real value including `0` is a
## meaningful choice. A crew-size edit must not silently re-point the crew.
const RESTATE_STANDING_FLOOR := -1.0

## **`workers` IS THE ROW'S COUNT SLOT, WHICH IS A MAX ON A STAFFED ROW** (#871) - the crew is the sim's,
## so a pick that merely restates the row (a crop, a kit, a floor) must send the Max the player set and
## never the crew the sim struck, or one click would turn the sim's staffing into a fixed order. This
## sentinel says *restate the row's own Max*.
const RESTATE_STANDING_COUNT := -1

## **`species` IS THE CROP TOKEN, AND ITS DEFAULT IS `RESTATE_STANDING_SPECIES` RATHER THAN `""`**
## (`docs/plan_standing_upkeep.md` §4.7a ③). `""` is a REAL instruction on this axis — *take the
## tile's dominant legal plant* — so it cannot double as *leave the crop alone*, which is the floor's
## own sentinel problem one field over. A `+`/`−` on the board therefore restates the row's committed
## crop, exactly as it restates the improvement and the kit; only the destination picker's crop step
## states one.
const RESTATE_STANDING_SPECIES := "￿"

## **AND `kit_id`'s OWN SENTINEL, for the crop's exact reason** (`docs/plan_standing_upkeep.md` §4.9
## item 12c). `""` is a REAL instruction on this axis too — `assign_labor`'s parser reads an omitted
## `kit` token as *the job's default* — so it cannot double as *leave the kit alone*. Every caller but
## the inspector strip's TAKE picker leaves it alone; that one picker is the only control on this zone
## that states a kit, and it states it by overriding this.
##
## It shares the crop's non-character sentinel rather than declaring a second one: both mean the same
## thing (*this caller is not speaking to this axis*) and a second value to recognise is a second
## thing that can be got wrong.
const RESTATE_STANDING_KIT := RESTATE_STANDING_SPECIES

## **AND MIGRATION MODE RIDES EVERY CREW EDIT TOO.** An omitted `follow` token means off, so a `+`/`−`
## that dropped it would end the band's following. `move_with_herd` is a tri-state int (this sentinel
## = restate the row's own flag, else 0/1 = state it) because a bool cannot say "leave it alone".
const RESTATE_STANDING_FOLLOW := -1

func _emit_work_assign(band: Dictionary, model: Dictionary, workers: int,
        floor: float = RESTATE_STANDING_FLOOR,
        species: String = RESTATE_STANDING_SPECIES,
        kit_id: String = RESTATE_STANDING_KIT,
        move_with_herd: int = RESTATE_STANDING_FOLLOW) -> void:
    var kind := String(model.get("kind", ""))
    if workers == RESTATE_STANDING_COUNT:
        workers = int(model.get("max_workers", 0))
    var standing := float(model.get("floor", SourceForecast.DEFAULT_HARVEST_FLOOR))
    _emit_assign_labor(band, kind, workers, int(model.get("x", -1)), int(model.get("y", -1)),
        String(model.get("herd_id", "")),
        standing if floor == RESTATE_STANDING_FLOOR else floor,
        _band_labor.species_for_forage(band, int(model.get("x", -1)), int(model.get("y", -1))) \
            if species == RESTATE_STANDING_SPECIES else species,
        String(model.get("improvement", "")),
        # **THE KIT RIDES EVERY CREW EDIT, for the improvement's reason.** An omitted `kit <id>` token
        # means "the job's default" to the parser, so a `+`/`−` that dropped it would re-kit a crew
        # the player deliberately sent out bare-handed. Restated from the row model, which carries the
        # assignment's own `kit_id`.
        String(model.get("kit_id", KitRoster.NO_KIT_ID)) if kit_id == RESTATE_STANDING_KIT \
            else kit_id,
        # **AND THE TAKE SELECTION RIDES IT TOO, for the identical reason one axis over.** An omitted
        # `take:` token means *the whole basket* to the parser and CLEARS whatever the row carried, so
        # a `+`/`−` on the board that dropped it would silently widen a crew the player had narrowed
        # to one plant. Restated off the band's OWN row rather than re-derived — the work model
        # carries no take selection, and a second derivation could disagree with the board being
        # clicked on.
        _band_labor.take_species_for_forage(band, int(model.get("x", -1)), int(model.get("y", -1))),
        bool(model.get("move_with_herd", false)) if move_with_herd == RESTATE_STANDING_FOLLOW \
            else move_with_herd != 0)

## Jump the map to a worked source — a fixed forage tile, or a herd at its LIVE (migrated) tile.
func _focus_work_source(model: Dictionary) -> void:
    if String(model.get("kind", "")) == SourceForecast.LABOR_KIND_HUNT:
        _focus_hunt_source(String(model.get("herd_id", "")), int(model.get("x", -1)), int(model.get("y", -1)))
    else:
        focus_labor_source(int(model.get("x", -1)), int(model.get("y", -1)))

## One inspector row at a time — opening a second RE-TARGETS the dialog rather than closing it, the
## same key press being what closes it.
##
func _toggle_work_inspector(key: String) -> void:
    _work_open_key = "" if _work_open_key == key else key
    _repage_work_zone()

## Mount, re-target or take down the inspector card against what the fill just resolved.
##
## **RE-MOUNTING IS THE RE-TARGET.** A second row selected while the card is up rebuilds its body and
## leaves the card standing — never a dismiss followed by a fresh open, which would blink the surface
## the player is working in and throw away the fit it had already settled on.
func _sync_work_inspector_dialog(band: Dictionary) -> void:
    if _work_inspected.is_empty() or not _work_zone_is_on_screen():
        _dismiss_work_inspector_dialog()
        return
    var dialog := _ensure_work_inspector_dialog()
    if dialog == null:
        return
    # **THE PANEL'S CARD RECT AND ITS MAP-FACING SIDE RIDE IN**, so the dialog centres itself in the
    # room the dock leaves rather than in the raw viewport — see `WorkInspectorDialog._room` for the
    # 340px card that made the difference visible. `BandCityPanel.map_facing_edge` is the ONE table
    # naming which side of a docked card faces the map; a second copy here would be free to disagree
    # with the panel's own seam about the same geometry.
    dialog.mount(_build_road_inspector(band, _work_inspected),
        _road_inspector_height(), _panel.card_rect(), _panel.map_facing_edge())

## **IS THE BOARD THE CARD BELONGS TO ACTUALLY VISIBLE?** The narrow shell shows ONE tab, and the panel
## can be collapsed or hidden outright — and a persistent card floating over the map for a board the
## player has tabbed away from is a surface with nothing behind it to act on. The wide shell shows
## every zone, so this only ever bites on a vertical dock.
func _work_zone_is_on_screen() -> bool:
    return _panel != null and _panel.shows_zone(BandCityPanel.ZONE_WORK)

## The card, built on first use and reused. `null` while the HUD cannot name a host — a `RefCounted`
## cannot parent, so an absent host is an honest "not yet" rather than an error.
func _ensure_work_inspector_dialog() -> WorkInspectorDialog:
    if _work_inspector_dialog != null and is_instance_valid(_work_inspector_dialog):
        return _work_inspector_dialog
    if _host == null or not _host.has_method("work_inspector_host"):
        return null
    var host: Node = _host.work_inspector_host()
    if host == null:
        return null
    _work_inspector_dialog = WorkInspectorDialog.new()
    host.add_child(_work_inspector_dialog)
    return _work_inspector_dialog

func _dismiss_work_inspector_dialog() -> void:
    if _work_inspector_dialog != null and is_instance_valid(_work_inspector_dialog):
        _work_inspector_dialog.dismiss()

## Is the inspector card up? Relayed by `HudLayer.is_work_inspector_open` for `Main`'s ESC chain.
##
## ⛔ **IT ANSWERED THE KEY ALONE, AND THE KEY OUTLIVES THE CARD.** The retired reasoning, quoted
## because it names a real hazard and simply does not settle this question: *"IT ANSWERS THE KEY, NOT
## THE NODE. The key is what every render reconciles the card against, so a reading taken off `visible`
## would disagree with it for exactly the one frame between a selection and the fill that mounts for
## it — and ESC arriving in that frame would open the pause menu instead."* The trade bought a
## one-frame window and paid for it with a state that PERSISTS: `_sync_work_inspector_dialog` dismisses
## the card without touching the key — on a collapse, a hide, a narrow-shell tab switch and a selected
## row leaving the board — so `Main.escape_claimant` kept answering `ESC_WORK_INSPECTOR`,
## `_unhandled_input` kept calling `set_input_as_handled()`, and the first ESC did nothing visible.
##
## **BOTH TERMS, AND EACH ANSWERS ITS OWN HALF.** The key is the board row's SELECTION, which is what
## `close_work_inspector` clears and what a re-render re-mounts from; `WorkInspectorDialog.is_open()`
## is whether the card is on screen, which is the only thing ESC can take down. The one-frame window
## the retired note guards is not reachable through the toggle — `_toggle_work_inspector` sets the key
## and mounts inside one call stack — and where a fill genuinely could not mount (no host), no card is
## drawn and the honest answer is the pause menu's.
func is_work_inspector_open() -> bool:
    return _work_open_key != "" and _work_inspector_dialog != null \
        and is_instance_valid(_work_inspector_dialog) and _work_inspector_dialog.is_open()

## Put the card away. The `✕`'s path in everything but its entry point, and ESC's
## (`Main.escape_claimant` → `HudLayer.close_work_inspector`).
func close_work_inspector() -> void:
    if _work_open_key == "":
        return
    _work_open_key = ""
    _work_inspected = {}
    _dismiss_work_inspector_dialog()
    _repage_work_zone()

func _set_work_sort(sort: StringName) -> void:
    if _work_sort == sort:
        return
    _work_sort = sort
    # A sort is a standing preference, not a per-session mood — persist it through the panel, which
    # owns the prefs file.
    if _panel != null:
        _panel.set_work_sort_pref(String(sort))
    _repage_work_zone()

## The Work menu's destructive entry. Scoped `work`: Forage + Hunt only — standing roles, parties and
## an in-progress move are untouched, which is exactly what the confirm promises.
func _on_work_unassign_all_pressed(band: Dictionary, count: int) -> void:
    if band.is_empty() or count <= 0:
        return
    _confirm_destructive(HudWorkVocab.WORK_UNASSIGN_CONFIRM_FORMAT % count, HudWorkVocab.WORK_UNASSIGN_CONFIRM_OK,
        func() -> void: _emit_cancel_order(band, HudComposeVocab.CANCEL_SCOPE_WORK))

## Clear labor for a band at `scope` (`all` / `work` / `roles`). Main formats the
## `cancel_order <faction> <band> <scope>` command.
func _emit_cancel_order(band: Dictionary, scope: String) -> void:
    if band.is_empty():
        return
    emit_signal("cancel_order_requested", band, scope)

## **THE NO-DOCK DRAWER'S TRADE AND PEOPLES SECTIONS**, in that order -- the flat host has no tabs, so
## it mounts both after the Parties zone in its own flow. Both are tracked like the dock's, so a
## connections-only or dealings-only frame re-fills them there too.
func build_flat_sections(band: Dictionary) -> Array[Control]:
    var peoples := ConnectionsRoster.build_section(int(band.get("band_id", HudConst.NO_BAND_ID)),
        _band_labor, _station_press(), _peoples_diplomacy())
    _track_connections_block(peoples, band)
    var trade := _trade.build_section(band, _dealing_actions(), _faction_policy())
    _track_trade_block(trade, band)
    return [trade, peoples]

# ---- zone `peoples` ---------------------------------------------------------

## Zone `peoples` (issue #549) - the narrow shell's fifth tab: the head and every tie the band holds, stacked in the page's one
## vertical scroll (the narrow shell never splits, so the tab keeps its own sections).
func build_peoples_zone(band: Dictionary) -> VBoxContainer:
    var tab := ConnectionsRoster.build_tab(int(band.get("band_id", HudConst.NO_BAND_ID)), _band_labor,
        _station_press(), _peoples_diplomacy())
    _track_connections_block(tab, band)
    var col := HudWidgets.make_zone_column()
    col.add_child(tab)
    return col

## **THE TRIBE OR CITY PAGE'S PEOPLES ZONE**: what waits on our answer (treaty proposals and warn-off demands, offers and peace, for
## every band of the people, through the Trade tab's own rows), then the diplomacy block with its whole strip. It is about the
## people, so every tribe's and city's page shows the same.
func build_group_peoples_zone(members: Array) -> VBoxContainer:
    var col := HudWidgets.make_zone_column()
    col.add_theme_constant_override("separation", HudWorkVocab.ZONE_BLOCK_SEPARATION)
    var diplomacy := _peoples_diplomacy(PeoplesDiplomacy.MODE_FULL)
    var waiting := DealingsRoster.build_group_treaty_block(_member_ids(members), _band_labor,
        Dictionary(diplomacy.get("dealing_actions", {})))
    if waiting != null:
        _mount_group_block(col, waiting)
    var block := PeoplesDiplomacy.build_block(_band_labor, Dictionary(diplomacy.get("policy", {})),
        Dictionary(diplomacy.get("actions", {})), PeoplesDiplomacy.MODE_FULL)
    if block != null:
        _mount_group_block(col, block)
    elif waiting == null:
        col.add_child(HudWidgets.alloc_hint_label(HudConnectionsVocab.EMPTY))
    return col

## A block of the people's zone: rows of the column-major flow on a bottom dock (the only place blocks split), whole on a side dock.
func _mount_group_block(col: Control, block: Control) -> void:
    if _panel != null and _panel.is_wide_shell():
        HudWidgets.add_flow(col, block)
    else:
        col.add_child(block)

func _member_ids(members: Array) -> Array:
    var ids: Array = []
    for band in members:
        ids.append(int((band as Dictionary).get("band_id", HudConst.NO_BAND_ID)))
    return ids

## What the group Peoples zone is built from, so a frame that moves none of it redraws nothing.
func _group_peoples_source_of(members: Array) -> Array:
    return [_band_labor.current_turn(), PeoplesDiplomacy.signature(_band_labor, _faction_policy()),
        DealingsRoster.group_treaty_rows(_member_ids(members), _band_labor)]

## The group Peoples tab's badge: how many answers wait (hot), else nothing.
func _push_group_peoples_badge(members: Array) -> void:
    var waiting := DealingsRoster.group_awaiting_count(_member_ids(members), _band_labor)
    _panel.set_tab_badge(BandCityPanel.ZONE_PEOPLES, str(waiting) if waiting > 0 else "", waiting > 0)

## The members of the tribe or city page showing, `[]` on any other page.
func _group_members() -> Array:
    if _tribe_page_id != HudTribeVocab.NO_TRIBE:
        return TribeRoster.members(_band_labor.player_bands(), _tribe_page_id)
    if _city_page_id != HudTribeVocab.NO_CITY:
        return TribeRoster.wards(_band_labor.player_bands(), _city_page_id)
    return []

## Is the open treaty or peace sheet one of this group's bands'? Those survive the page's re-render.
func _peoples_sheet_is_for(members: Array) -> bool:
    if not _compose.has_verb():
        return false
    var mission := _compose.verb_mission()
    if mission != HudDealingsVocab.COMPOSE_MISSION_TREATY and mission != HudWarnVocab.COMPOSE_MISSION_WARN:
        return false
    return _member_ids(members).has(int(verb_band().get("band_id", HudConst.NO_BAND_ID)))

# ---- zone `trade` -----------------------------------------------------------

## Zone `trade` (issue #731, merged with the dealings tab) - the narrow shell's fourth tab: three sections (waiting on an
## answer, this turn, history) stacked in the page's one vertical scroll. `TradeZoneController` authors it; this hands it the
## band and the answers. A wide shell never calls this: the same sections are a section under Parties there
## (`build_parties_zone`).
func build_trade_zone(band: Dictionary) -> VBoxContainer:
    var tab := _trade.build_tab(band, _dealing_actions(), _faction_policy())
    _track_trade_block(tab, band)
    var col := HudWidgets.make_zone_column()
    col.add_child(tab)
    return col

## Is the Trade content on screen — its own tab in the narrow shell, the Parties flank in the wide?
func _trade_zone_is_on_screen() -> bool:
    if _panel == null:
        return false
    return _panel.shows_zone(BandCityPanel.ZONE_PARTIES if _trade_wide else BandCityPanel.ZONE_TRADE)

# ---- zone `parties` ---------------------------------------------------------

## Zone `parties`: head + `⋯` menu · one row per party in the field.
##
## **IT HOLDS NO COMMANDS (issue #529).** The Scout / Deny / Trade / Split buttons that used to sit in
## a footer here are the band VERBS now, on the panel's action bar and on the tile panel's band drawer
## (`HudComposeVocab.BAND_VERBS`), and a verb's sheet opens in its band's drawer rather than in this
## zone. What is left is the list of who is out, which is what the zone is named for.
##
## **THE ZONE'S TOP-LEVEL CHILDREN ARE ITS BLOCKS** - the head, the empty hint, one block per party (and the open party's
## strip), then the Trade and Peoples sections' rows on a wide shell - and the zone owns no scroll: the bottom dock flows them
## column-major, the side dock stacks them in the page's one scroll.
func build_parties_zone(band: Dictionary, with_trade: bool = false,
        with_peoples: bool = false) -> VBoxContainer:
    var col := HudWidgets.make_zone_column()
    col.add_theme_constant_override("separation", HudWorkVocab.ZONE_BLOCK_SEPARATION)
    # A shipment is the Trade tab's end to end: the Parties zone lists, counts and badges everything out
    # but its trade parties (`HudBandLaborState.band_zone_parties`).
    var parties := _band_labor.band_zone_parties(band)
    var menu := HudWidgets.build_section_menu([
        {"label": HudComposeVocab.PARTY_RECALL_ALL_FORMAT % parties.size(), "disabled": parties.is_empty(),
            "on_pick": func() -> void: _on_recall_all_parties_pressed(parties)},
    ], HudComposeVocab.PARTY_MENU_TOOLTIP)
    col.add_child(HudWidgets.zone_head(HudWorkVocab.ZONE_HEADER_PARTIES,
        HudComposeVocab.PARTIES_HEADER_FORMAT % [parties.size(), _band_labor.band_zone_party_workers(band)], menu))
    # **THE EMPTY HINT IS ZONE-LEVEL, NOT A LIST ITEM** — `_fill_work_zone`'s idiom exactly, where the
    # board's empty hint is a sibling of the board rather than a row of it. What the zone says when
    # there are no parties is a statement about the ZONE, and it must never be something the player can
    # scroll away from; the list below it is simply empty.
    if parties.is_empty():
        col.add_child(HudWidgets.alloc_hint_label(HudComposeVocab.PARTIES_EMPTY_HINT))
    for exp in parties:
        col.add_child(_build_party_row(exp))
    # Order: rows, then the inspector strip of the party opened from one of them. Drop a strip pinned to a party that has
    # left the list (recalled, moved to another band), mirroring `_fill_work_zone`'s stale-key clear.
    var inspected := _party_by_open_key(parties)
    if inspected.is_empty():
        _party_open_key = ""
    else:
        col.add_child(_build_parties_inspector(inspected))
    # **THE WIDE SHELL'S HOME FOR THE TRADE CONTENT** (issue #731, option iii): a section at the foot of this zone, its rows
    # blocks of the flow - no fourth flank, the shell threshold unchanged. Only the DOCK asks for it (`with_trade`): the
    # drawer's flat host stacks the same sections after this zone itself (`build_flat_sections`).
    if with_trade:
        var trade := _trade.build_section(band, _dealing_actions(), _faction_policy())
        _track_trade_block(trade, band)
        HudWidgets.add_flow(col, trade)
    # **...AND FOR THE PEOPLES ROSTER** (issue #549), after Trade's section: every tie, no cap.
    if with_peoples:
        var peoples := ConnectionsRoster.build_section(int(band.get("band_id", HudConst.NO_BAND_ID)),
            _band_labor, _station_press(), _peoples_diplomacy())
        _track_connections_block(peoples, band)
        HudWidgets.add_flow(col, peoples)
    return col

## The party in `parties` whose entity matches `_party_open_key`, or `{}` when none is open / the open
## one has left the list (the caller then clears the stale key).
func _party_by_open_key(parties: Array) -> Dictionary:
    if _party_open_key == "":
        return {}
    for exp_variant in parties:
        if exp_variant is Dictionary:
            var exp: Dictionary = exp_variant
            if str(int(exp.get("entity", -1))) == _party_open_key:
                return exp
    return {}

## Toggle the parties inspector strip open/closed for `key` (an expedition entity as a string), then
## re-render the parties zone in place.
func _toggle_parties_inspector(key: String) -> void:
    _party_open_key = "" if _party_open_key == key else key
    rerender()

## The parties inspector strip — the full Mission/Target/Policy/Phase/Carried/Next-delivery/Position
## detail for one party, opened by a row click. Mirrors `_build_work_inspector`: a titled header with a
## close `✕`, the detail lines as dim status parts, and inline Jump/Recall links.
func _build_parties_inspector(exp: Dictionary) -> PanelContainer:
    var strip := PanelContainer.new()
    strip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    strip.add_theme_stylebox_override("panel", HudStyle.work_inspector_stylebox())
    var col := VBoxContainer.new()
    col.add_theme_constant_override("separation", HudComposeVocab.PARTIES_INSPECTOR_LINE_SEPARATION)
    strip.add_child(col)
    var entity := int(exp.get("entity", -1))
    var x := int(exp.get("current_x", -1))
    var y := int(exp.get("current_y", -1))
    var head := HBoxContainer.new()
    head.add_theme_constant_override("separation", HudWorkVocab.WORK_ROW_SEPARATION)
    head.add_child(HudWidgets.build_mission_mark(String(exp.get("expedition_mission", ""))))
    var title := Label.new()
    title.text = HudFormat.panel_expedition_summary(exp, _herd_label_for_id,
        _band_labor.host_label_for_id)
    title.add_theme_font_size_override("font_size", HudWorkVocab.WORK_ROW_FONT_SIZE)
    title.clip_text = true
    title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    head.add_child(title)
    var close := Button.new()
    close.text = HudWorkVocab.INSPECTOR_CLOSE_GLYPH
    close.focus_mode = Control.FOCUS_NONE
    close.tooltip_text = HudWorkVocab.INSPECTOR_CLOSE_TOOLTIP
    HudStyle.apply_button(close, "ghost")
    HudWidgets.compact(close, HudWorkVocab.WORK_ROW_FONT_SIZE, HudWorkVocab.INSPECTOR_CLOSE_PADDING_V)
    close.pressed.connect(func() -> void: _toggle_parties_inspector(str(entity)))
    head.add_child(close)
    col.add_child(head)
    # The strip's `Collapse:` row is a forecast QUERY now, and this controller is what may ask one —
    # it holds the seam and it re-renders on `answered`, so the reply lands back here.
    # It elides for the WORK strip's reason, one zone over: `Carried:` carries a term per material
    # batch and the `Collapse:` verdict is a whole sentence, so this strip's longest line is a
    # function of what the party is hauling — and a line wider than the reserved zone would take the
    # tab's own controls off its right edge rather than its own tail. See `build_status_part`.
    # **THE STRIP'S LINES ARE PLAIN LABELS, so a line carrying BBCode is stripped to its text** — the
    # `Collapse:` verdict carries its severity `[color]` for the Occupants drawer's RichTextLabel, and
    # here every row reads in the strip's one dim ink, the treatment the tinted `Carried:` row gets.
    for line in _banddetail.expedition_summary_lines(exp, null, launched_party_denial_view(exp)):
        col.add_child(HudWidgets.build_status_part(_plain_text(line), HudStyle.INK_DIM, true))
    var links := HBoxContainer.new()
    links.add_theme_constant_override("separation", HudWorkVocab.COMPOSITION_KEY_SEPARATION)
    links.add_child(HudWidgets.build_inline_link(HudComposeVocab.PARTY_INSPECT_JUMP, HudStyle.INK, func() -> void:
        select_expedition(entity, x, y)))
    links.add_child(HudWidgets.build_inline_link(recall_verb(exp), HudStyle.DANGER, func() -> void:
        confirm_recall_expedition(exp)))
    col.add_child(links)
    return strip

## One party row: mission glyph · subject · phase chip · an always-visible recall `✕` (dimmed at rest,
## bright on hover) as the quick removal path. Clicking the row BODY toggles the parties inspector
## strip (the full Mission/Target/…/Next-delivery detail), mirroring the work board's row → inspector.
func _build_party_row(exp: Dictionary) -> HBoxContainer:
    var phase := HudFormat.expedition_phase_key(exp)
    var row := HBoxContainer.new()
    row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    row.add_theme_constant_override("separation", HudWorkVocab.WORK_ROW_SEPARATION)
    var body := Button.new()
    HudWidgets.set_button_mission_mark(body, String(exp.get("expedition_mission", "")),
        HudFormat.panel_expedition_summary(exp, _herd_label_for_id, _band_labor.host_label_for_id))
    body.alignment = HORIZONTAL_ALIGNMENT_LEFT
    body.focus_mode = Control.FOCUS_NONE
    body.clip_text = true
    body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    HudStyle.apply_button(body, "ghost")
    # `Awaiting orders` is a demand on the player and wears amber; an envoy waiting on an answer asks
    # nothing of them.
    if HudFormat.awaits_orders(exp):
        body.add_theme_color_override("font_color", HudStyle.WARN)
    # A tooltip renders tags literally, and the denial row's `Collapse:` line carries one.
    body.tooltip_text = _plain_text(DetailFormat.expedition_row_tooltip(
        exp, phase, _band_labor.expedition_target_herd(exp), launched_party_denial_view(exp)))
    var entity := int(exp.get("entity", -1))
    body.pressed.connect(func() -> void: _toggle_parties_inspector(str(entity)))
    row.add_child(body)
    var recall := Button.new()
    recall.text = HudComposeVocab.PARTY_RECALL_GLYPH
    recall.focus_mode = Control.FOCUS_NONE
    # The GLYPH is the same either way (a ✕ removes the row on both branches); the tooltip is what says
    # whether the press cancels an order that never took effect or sends the party on a walk home.
    recall.tooltip_text = recall_tooltip(exp)
    recall.custom_minimum_size = Vector2(HudComposeVocab.PARTY_RECALL_WIDTH, 0.0)
    HudStyle.apply_button(recall, "ghost")
    # DANGER-red like the Work inspector's destructive "Unassign" link — it removes a party. The steady
    # red already reads as destructive, so it rests at full opacity (no alpha dim) and brightens no
    # further on hover. Confirms before recalling (its own single-party prompt, NOT the raw emit).
    recall.add_theme_color_override("font_color", HudStyle.DANGER)
    recall.pressed.connect(func() -> void: confirm_recall_expedition(exp))
    row.add_child(recall)
    return row

## The verb a single-party recall control wears for `exp` — `Cancel` where the sim will fold the party
## back on the spot, `Recall` where it will walk home. The row ✕, the parties inspector link and the
## Occupants drawer's button all read THIS, so they cannot promise different things about one press.
func recall_verb(exp: Dictionary) -> String:
    return HudComposeVocab.PARTY_CANCEL_VERB if _band_labor.party_cancels_in_camp(exp) \
        else HudComposeVocab.PARTY_RECALL_VERB

## The tooltip that goes with `recall_verb` — same fork, same one reading of the predicate.
func recall_tooltip(exp: Dictionary) -> String:
    return HudComposeVocab.PARTY_CANCEL_TOOLTIP if _band_labor.party_cancels_in_camp(exp) \
        else HudComposeVocab.PARTY_RECALL_TOOLTIP

## Act on a SINGLE party's recall. Wraps the button handlers (row ✕, inspector link, drawer button) —
## NOT the shared `_on_recall_expedition_pressed` emit, which "Recall all" loops under its own one
## confirm. The prompt names the party by its mission label.
##
## **A CANCEL ASKS NOTHING AND FIRES ON THE PRESS.** `_confirm_destructive` is for an action that LOSES
## something — the work board's unassign-all, a real recall abandoning a trip in progress. A party still
## standing in its home band's camp has spent no travel and abandoned no haul, and re-launching it is
## one press of the same verb, so a modal there is ceremony over a decision the player can
## simply re-make. The bulk `Recall all` keeps its single confirm regardless: it acts over a MIXED set,
## where the prompt is the only place the whole scope is stated.
func confirm_recall_expedition(exp: Dictionary) -> void:
    if _band_labor.party_cancels_in_camp(exp):
        _on_recall_expedition_pressed(exp)
        return
    _confirm_destructive(HudComposeVocab.PARTY_RECALL_ONE_CONFIRM_FORMAT % _party_confirm_label(exp),
        HudComposeVocab.PARTY_RECALL_ONE_CONFIRM_OK,
        func() -> void: _on_recall_expedition_pressed(exp))

## How a prompt NAMES a party — its mission label (`DetailFormat.expedition_mission_label`, the one
## resolution of `EXPEDITION_MISSION_LABELS`), lowercased to sit inside the sentence.
func _party_confirm_label(exp: Dictionary) -> String:
    return DetailFormat.expedition_mission_label(String(exp.get("expedition_mission", ""))).to_lower()

## Recall every party in one go — there is no bulk verb on the wire and parties are few, so this is
## one `recall_expedition` per party through the existing signal.
func _on_recall_all_parties_pressed(parties: Array) -> void:
    if parties.is_empty():
        return
    _confirm_destructive(HudComposeVocab.PARTY_RECALL_CONFIRM_FORMAT % parties.size(), HudComposeVocab.PARTY_RECALL_CONFIRM_OK,
        func() -> void:
            for exp in parties:
                _on_recall_expedition_pressed(exp))

## The pending verb's sheet, opened on the band's own tile. The mission is settled by the verb that
## opened it, so the sheet titles itself by mission and asks for the party; the TARGET is its last step
## — Send arms the map pick, unless Deny or Trade already has one pre-selected, in which case Send is
## the order. `✕` is the only way back.
func _build_compose_sheet(band: Dictionary, idle: int) -> VBoxContainer:
    var mission := _compose.verb_mission()
    var is_deny := mission == HudComposeVocab.COMPOSE_MISSION_DENY
    var is_trade := mission == HudComposeVocab.COMPOSE_MISSION_TRADE
    var is_station := mission == HudComposeVocab.COMPOSE_MISSION_STATION
    var is_dealing := mission == HudDealingsVocab.COMPOSE_MISSION_DEALING
    var is_treaty := mission == HudDealingsVocab.COMPOSE_MISSION_TREATY
    var is_warn := mission == HudWarnVocab.COMPOSE_MISSION_WARN
    var sheet := HudWidgets.make_zone_block()
    var head := HBoxContainer.new()
    var title := Label.new()
    title.text = HudComposeVocab.COMPOSE_TITLE_SCOUT
    if is_deny:
        title.text = HudComposeVocab.COMPOSE_TITLE_DENY
    elif is_trade:
        title.text = HudComposeVocab.COMPOSE_TITLE_TRADE
    elif mission == HudComposeVocab.COMPOSE_MISSION_SPLIT:
        title.text = HudComposeVocab.COMPOSE_TITLE_SPLIT
    elif is_station:
        title.text = HudComposeVocab.STATION_TITLE_FORMAT % _station_host_label()
    elif is_dealing:
        title.text = _dealing_sheet_title()
    elif is_treaty:
        title.text = HudDealingsVocab.TREATY_SHEET_TITLE_FORMAT % FactionMark.faction_name(_treaty_people)
    elif is_warn:
        title.text = _warn_title()
    title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    head.add_child(title)
    var cancel := Button.new()
    cancel.text = HudWorkVocab.INSPECTOR_CLOSE_GLYPH
    cancel.focus_mode = Control.FOCUS_NONE
    cancel.tooltip_text = HudComposeVocab.COMPOSE_CANCEL_TOOLTIP
    HudStyle.apply_button(cancel, "ghost")
    cancel.pressed.connect(func() -> void:
        close_verb_form())
    head.add_child(cancel)
    sheet.add_child(head)
    if is_deny:
        _fill_denial_compose_sheet(sheet, band, idle)
        return sheet
    if is_trade:
        _fill_trade_compose_sheet(sheet, band, idle)
        return sheet
    if is_station:
        _fill_station_compose_sheet(sheet, band, idle)
        return sheet
    if is_dealing:
        _fill_dealing_compose_sheet(sheet, band)
        return sheet
    if is_treaty:
        _fill_treaty_sheet(sheet, band, idle)
        return sheet
    if is_warn:
        _fill_warn_sheet(sheet, band, idle)
        return sheet
    if mission == HudComposeVocab.COMPOSE_MISSION_SPLIT:
        _fill_split_compose_sheet(sheet, band)
        return sheet
    # SCOUT — TWO inputs: how many go, and what they carry. The destination is not on the sheet: Send
    # arms the tile pick, and the map click on the destination commits.
    #
    # **THE KIT IS A REAL QUESTION HERE, and until the ranging kit existed it was not asked at all** —
    # the launch stamped the hunt job's default on the party and the player never saw it. A
    # provisioned party drains its larder every turn and is the only party in the game that has to
    # REPLACE what it eats out of contact with its band, which it does by gathering off the stands it
    # passes and, only if that was not enough, by taking the game it meets. One kit arms both halves,
    # so what is picked here decides how far the party can range before it starves
    # (`KitRoster.JOB_EXPEDITION`).
    #
    # **THE CEILING IS THE BAND'S IDLE WORKERS**, as it is on all three launch verbs: the sim carries no
    # rules cap on party size, and `max_expedition_party_size` — which nothing here reads — echoed how
    # far the retired estimate tables were sampled, never a limit anyone may send under.
    var party_max := idle
    _send_expedition_count = clampi(_send_expedition_count, HudConst.WORKER_STEP, party_max)
    sheet.add_child(HudWidgets.build_party_stepper_row(_send_expedition_count, party_max,
        func(n: int) -> void:
            _send_expedition_count = clampi(n, HudConst.WORKER_STEP, party_max)
            rerender()))
    sheet.add_child(HudWidgets.alloc_hint_label(HudComposeVocab.COMPOSE_OF_IDLE_FORMAT % idle))
    # **THE KIT ROW SITS BETWEEN THE STEPPER AND THE HINT**, the rule every other sheet and role card
    # follows: a kit describes the crew, so its row goes with the crew.
    #
    # ⛔ **NO QUARRY IS PASSED, AND THAT IS THE POINT RATHER THAN AN OMISSION.** The hunt sheets grey a
    # kit that cannot hurt the chosen animal and derive a per-quarry default from it; a scouting party
    # does not know what it will meet, so no kit is ever withheld here — the choice is a bet on the
    # terrain being walked into, not a solved answer. `KitRoster.kit_offer` withholds nothing on a job
    # that is not `hunt`, so the empty quarry below is the whole of the mechanism.
    var kits := _band_labor.kits()
    var default_kit := _band_labor.default_kit_id(KitRoster.JOB_EXPEDITION)
    # The pick is PER BAND (`_role_kit_key`): the parties zone cycles bands, and a per-job key alone
    # would carry a choice made for one band's party onto every other band's sheet.
    var kit_id := KitRoster.resolve_selection(kits, KitRoster.JOB_EXPEDITION, default_kit,
        _composed_role_kit_id(band, KitRoster.JOB_EXPEDITION))
    _mount_kit_row(sheet, kits, KitRoster.JOB_EXPEDITION, kit_id, default_kit, band,
        func(picked: String) -> void:
            _role_kit_ids[_role_kit_key(band, KitRoster.JOB_EXPEDITION)] = picked
            rerender(),
        {}, "", _send_expedition_count)
    sheet.add_child(HudWidgets.alloc_hint_label(HudComposeVocab.SEND_EXPEDITION_HINT))
    # **THE PACK AND WHAT IT IS FOR** (early diplomacy): an optional load for the first strangers the party
    # meets, drawn off the band's stores by the SHIPMENT'S OWN picker, and the order that says what to do
    # with it -- keep it (the default), give it, or offer it. Give and offer need something to hand over, so
    # either one with an empty pack is refused here, with its reason, rather than by the server's.
    sheet.add_child(_build_strangers_row())
    var pack_rows := _mount_cargo_picker(sheet, band, HudDealingsVocab.SCOUT_PACK_SECTION)
    var pack_lines := _trade_manifest_lines(pack_rows)
    var strangers := _strangers_order
    var workers := _send_expedition_count
    if strangers != HudDealingsVocab.STRANGERS_KEEP and pack_lines.is_empty():
        var why := HudWidgets.alloc_hint_label(HudDealingsVocab.SCOUT_STRANGERS_NEEDS_PACK)
        why.add_theme_color_override("font_color", HudStyle.WARN)
        sheet.add_child(why)
        sheet.add_child(_blocked_send_button(HudComposeVocab.SEND_EXPEDITION_BUTTON,
            HudDealingsVocab.SCOUT_STRANGERS_NEEDS_PACK))
        return sheet
    sheet.add_child(_build_verb_send(HudComposeVocab.COMPOSE_MISSION_SCOUT,
        HudComposeVocab.SEND_EXPEDITION_BUTTON, HudComposeVocab.SEND_EXPEDITION_HINT,
        HudWidgets.SEND_EXPEDITION_CONFIRM_META,
        func() -> void:
            _targeting.begin_verb_pick(band, HudComposeVocab.COMPOSE_MISSION_SCOUT,
                func(target: Dictionary) -> String:
                    var tile: Vector2i = target.get(TargetingController.PICK_TILE_KEY,
                        ComposeState.VERB_NO_TARGET)
                    close_verb_form()
                    # `Main._kit_token` omits the kit tail when the pick equals the job default,
                    # which is why the default travels beside it.
                    _targeting.send_expedition_to(band, workers, tile, kit_id, default_kit,
                        strangers, pack_lines)
                    return TargetingController.PICK_COMMITTED)))
    return sheet

## **THE SEND ARMS THE MAP PICK** (issue #529). A verb's sheet is filled in on the band's own drawer and
## its target is the LAST step: the send button arms the pick with the sheet's values captured, the
## sheet stays open, and the valid click commits. The button is a TOGGLE drawn `armed` while its pick is
## up, so the sheet itself says the pick is waiting; pressing it again takes the pick down.
##
## **THE CAPTURE IS RE-TAKEN ON EVERY RENDER WHILE ARMED** — `arm` runs again, and the controller swaps
## the pick's callables in place (`TargetingController.begin_verb_pick` / `begin_pick_quarry` on a pick
## already armed for this verb) — so a stepper tick or a kit switch while the pick is up changes what
## the click sends, and the hover banner prices what the sheet shows rather than what it showed.
func _build_verb_send(mission: String, face: String, tooltip: String, meta: String,
        arm: Callable) -> Button:
    var armed := _targeting.is_verb_pick_armed(mission)
    if armed:
        arm.call()
    var confirm := Button.new()
    confirm.text = face
    confirm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    confirm.toggle_mode = true
    confirm.button_pressed = armed
    confirm.tooltip_text = tooltip
    confirm.set_meta(meta, true)
    HudStyle.apply_button(confirm, HudComposeVocab.VERB_SEND_ARMED_STYLE if armed
        else HudComposeVocab.VERB_SEND_STYLE)
    confirm.pressed.connect(func() -> void:
        if _targeting.is_verb_pick_armed(mission):
            _targeting.disarm_verb_picks()
        else:
            arm.call()
        rerender())
    return confirm

## **The SPLIT form** (`docs/plan_band_fission.md` §Q6) — one stepper and one button.
##
## **THE PLAYER PICKS ONE NUMBER HERE, AND THE GEAR IS PICKED SOMEWHERE ELSE.** The share the worker
## count implies still divides the people, the larder and the material by itself; those readouts ride
## the tooltip on the `Workers` label (`_split_tooltip`) so the sheet stays two controls tall. What the
## worker count no longer settles is the new band's OUTFIT: since the per-band loadout arc a split
## opens an outfitting window on the splinter, standing at the proportional take it was just handed
## and revisable until the turn advances (`.claude/rules/client/starting-loadout.md`). The tooltip's
## last line says where the other question is answered.
func _fill_split_compose_sheet(sheet: VBoxContainer, band: Dictionary) -> void:
    var pool := _split_worker_pool(band)
    _split_workers = clampi(_split_workers, HudConst.WORKER_STEP, pool)
    sheet.add_child(HudWidgets.build_party_stepper_row(_split_workers, pool,
        func(n: int) -> void:
            _split_workers = clampi(n, HudConst.WORKER_STEP, pool)
            rerender(),
        HudComposeVocab.SPLIT_STEPPER_LABEL, HudComposeVocab.SPLIT_AT_MAX_REASON,
        _split_tooltip(band, pool)))

    # **THE FLOORS COME FROM THE SIM, THE SENTENCE IS THE CLIENT'S.** The sheet moves a stepper, so a
    # published verdict would need one field per possible composition; what crosses the wire is the
    # pair of thresholds (`SPLIT_MIN_WORKERS_KEY` / `SPLIT_PARENT_MIN_WORKERS_KEY`), never a copy of
    # the rule. Both are checked and BOTH are reported — fixing one otherwise just reveals the other.
    # The refusal rides the disabled button's tooltip: a footer line that came and went with the
    # stepper would change the bottom-anchored sheet's height and jump it under the cursor.
    var blocked := split_blocked_reason(band, _split_workers, pool)
    var confirm := Button.new()
    confirm.text = HudComposeVocab.SPLIT_BAND_BUTTON
    confirm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    HudStyle.apply_button(confirm, "primary")
    confirm.disabled = blocked != ""
    confirm.tooltip_text = blocked if confirm.disabled else HudComposeVocab.SPLIT_BAND_HINT
    if not confirm.disabled:
        confirm.pressed.connect(func() -> void:
            var workers := _split_workers
            close_verb_form()
            _on_split_band_pressed(band, workers))
    sheet.add_child(confirm)

## **THE SPLIT'S READOUTS, as the `Workers` label's tooltip** — plain text, one fact per line: the
## share, the new band, the home band after, the family limit (+ its warning) where the people is
## under one, and the after-note. This is the client's OWN arithmetic: dividing whole people by a
## share the player chose genuinely needs rounding, unlike the brackets themselves, which arrive
## already whole.
func _split_tooltip(band: Dictionary, pool: int) -> String:
    var share := (float(_split_workers) / float(pool)) if pool > 0 else 0.0
    # **BOTH HALVES ARE APPORTIONED IN ONE PASS.** Running it separately over each half lets both
    # round the same way and show 31 people leaving a band of 30. The chosen worker count is PINNED to
    # the integer the player picked and left out of the apportionment, so the stepper can never
    # disagree with the readout.
    var whole := _split_apportioned(band, share)
    var new_children: int = whole[0]
    var new_elders: int = whole[1]
    var kept_children: int = whole[2]
    var kept_working: int = whole[3]
    var kept_elders: int = whole[4]
    var new_people := _split_workers + new_children + new_elders
    var provisions := DetailFormat.band_provisions(band)
    # **EVERY `now` IS THE TWO HALVES ADDED BACK UP, NEVER A SECOND READING OF THE BAND.** `pool` is
    # the ASSIGNABLE worker count while the `after` side comes out of the apportionment, and the two
    # readings can still drift by a body; composing `now` from the halves makes each pair sum by
    # construction.
    var lines := int(band.get(HudLineageVocab.FOUNDING_LINES_KEY, 0))
    var taken := HudLineageVocab.split_taken(lines, share)
    var new_line := HudComposeVocab.SPLIT_TIP_NEW_FORMAT % [new_people, _split_workers,
        new_children, new_elders, HudComposeVocab.SPLIT_STOCK_FORMAT % (provisions * share)]
    var home_line := HudComposeVocab.SPLIT_TIP_HOME_FORMAT % [
        kept_working + _split_workers, kept_working,
        kept_children + new_children, kept_children,
        kept_elders + new_elders, kept_elders,
        HudComposeVocab.SPLIT_STOCK_FORMAT % provisions,
        HudComposeVocab.SPLIT_STOCK_FORMAT % (provisions * (1.0 - share))]
    if lines > 0:
        new_line += HudComposeVocab.SPLIT_TIP_NEW_FAMILIES_FORMAT % taken
        home_line += HudComposeVocab.SPLIT_TIP_HOME_FAMILIES_FORMAT % [
            lines, HudLineageVocab.split_home_lines(lines, taken)]
    var tip: Array[String] = [
        HudComposeVocab.SPLIT_SHARE_FORMAT % int(round(share * 100.0)), new_line, home_line]
    if HudLineageVocab.split_block_shown(band):
        var limits := HudLineageVocab.split_limits(band, taken)
        tip.append(HudComposeVocab.SPLIT_TIP_LIMIT_FORMAT % [
            HudLineageVocab.ceiling_of(band), limits["new_limit"], limits["home_limit"]])
        var warning := HudLineageVocab.split_warning(band, limits, new_people)
        if warning != "":
            tip.append(warning)
    tip.append(HudComposeVocab.SPLIT_BAND_AFTER_NOTE)
    return "\n".join(tip)

## **What a split may draw from: the band's WORKERS, not its idle ones.** A split is not staffing a
## job — it divides the band, and an assignment held by someone who leaves lapses with them. This is
## the same quantity the sim bounds the command by (`available_workers`), so the stepper's ceiling
## and the server's refusal cannot disagree.
func _split_worker_pool(band: Dictionary) -> int:
    return int(band.get(HudComposeVocab.SPLIT_WORKING_AGE_KEY, 0))

## Both halves' dependants as WHOLE BODIES, from one apportionment pass — see the call site for why
## it must be one. Returns `[new_children, new_elders, kept_children, kept_working, kept_elders]`.
func _split_apportioned(band: Dictionary, share: float) -> Array[int]:
    var children := float(band.get(HudComposeVocab.SPLIT_AGE_CHILDREN_KEY, 0))
    var elders := float(band.get(HudComposeVocab.SPLIT_AGE_ELDERS_KEY, 0))
    var working := float(band.get(HudComposeVocab.SPLIT_WORKING_AGE_KEY, 0))
    var people := int(band.get("size", 0))
    var parts: Array[float] = [
        children * share,
        elders * share,
        children * (1.0 - share),
        working - float(_split_workers),
        elders * (1.0 - share),
    ]
    return HudFormat.apportion_people_to(parts, people - _split_workers)

## **WHY the sim would refuse this split** — both floors, both reported.
##
## The numbers are the sim's, echoed onto the cohort; only the sentences are the client's, because the
## sim's own refusal strings are log-voice and far too long for a tooltip.
func split_blocked_reason(band: Dictionary, workers: int, pool: int) -> String:
    var lines: Array[String] = []
    var min_new := int(band.get(HudComposeVocab.SPLIT_MIN_WORKERS_KEY, 0))
    var min_parent := int(band.get(HudComposeVocab.SPLIT_PARENT_MIN_WORKERS_KEY, 0))
    if workers < min_new:
        lines.append(HudComposeVocab.SPLIT_BLOCKED_NEW_TOO_SMALL % min_new)
    var remaining := pool - workers
    if remaining < min_parent:
        lines.append(HudComposeVocab.SPLIT_BLOCKED_PARENT_TOO_SMALL % [remaining, min_parent])
    return HudComposeVocab.SPLIT_BLOCKED_SEPARATOR.join(lines)

## Mount the kit row where a sheet wants it — a no-op when the roster offers this job no kit at all,
## so a sheet rendered before the first snapshot (or against a world whose roster does not cover the
## verb) is byte-identical to what it was before the picker existed.
##
## `quarry` / `prefix` are what a kit's greying is resolved against (`KitRoster.kit_offer`); the
## denial mission has a herd in hand by the time this is reached.
## **`crew` IS THE PARTY STEPPER ABOVE IT**, handed on so the hint can state how far the band's gear
## reaches into the party being composed. A caller with none keeps the pre-clause line.
func _mount_kit_row(sheet: VBoxContainer, kits: Array, job: String, kit_id: String,
        default_kit: String, band: Dictionary, on_pick: Callable, quarry: Dictionary = {},
        prefix: String = "", crew: int = KitRoster.KIT_CREW_UNCOMPOSED) -> void:
    var row := KitRoster.build_kit_row(kits, job, kit_id, default_kit, band, on_pick, quarry, prefix,
        HudComposeVocab.COMPOSE_FIELD_KIT, false, crew)
    if row != null:
        sheet.add_child(row)

## **THE ONE FORECAST THAT STAYS HONEST FOR EVERY KIT**, rendered where the forecast has not answered
## yet. It is composed from wire terms — `max(0, attack − defense)` against the species' durability —
## at the SELECTED kit's effective attack rather than at the band's default-kit tier, so a bare-handed
## party against a defended species reads the plain refusal instead of a blank sheet. Same ink and same
## meta as the herd drawer's gate line, so the two surfaces cannot state one fight two ways.
func _mount_kit_gate_line(sheet: VBoxContainer, kits: Array, kit_id: String, band: Dictionary,
        herd: Dictionary, quarry: String) -> void:
    var selected_kit := KitRoster.kit_by_id(kits, kit_id)
    # The remedy is a fact about the KIT, the refusal about the band's resolved attack — see the
    # compose sheet's twin, which carries the argument.
    var gate := SourceForecast.hunt_gate_model_at(KitRoster.effective_attack_against(
        kits, selected_kit, band,
        float(herd.get(KitRoster.QUARRY_BODY_MASS_KEY, 0.0))), herd, quarry,
        KitRoster.kit_arms_the_party(kits, selected_kit))
    # **ONLY THE REFUSAL RENDERS.** A fight this party CAN take says nothing here and the sheet's
    # remaining lines are the answer.
    if not bool(gate["blocked"]):
        return
    var gate_label := HudWidgets.forecast_label("[color=#%s]%s[/color]" % [
        HudStyle.DANGER_HEX, SymbolSprites.swap_glyph(String(gate["text"]), HudStyle.DANGER)])
    gate_label.set_meta(HudWidgets.HUNT_GATE_META, true)
    sheet.add_child(gate_label)

## The DENIAL form (`docs/plan_denial_raid.md` §3): [PREY] → PARTY → KIT → the collapse verdict → send.
##
## **WHAT IS ABSENT IS THE SPECIFICATION.** No floor picker, no floor hint, no fill target, no crew
## preset, no max-useful cap — a denial party never stops engaging, so there is no escapement to dial
## and no pack to fill, and any of those controls would be a lever the command grammar
## (`send_denial_raid`, closed at four tokens) cannot even carry.
##
## **THE PREY IS OPTIONAL, AND IT DECIDES WHAT THE SEND DOES.** While this sheet is open the map
## highlights every eligible herd (`TargetingController.set_preselect`), and a click on one
## PRE-SELECTS it here without committing or selecting (`_set_denial_prey`). With a prey the sheet
## states everything the herd sets — the verdict, the caveat, the take, the short-handed refusal — and
## its Send commits straight away. With none, the Send arms the herd pick instead: the hover banner
## states the verdict and the click commits.
##
## **THERE IS NO REACH RULE** (`TargetingController.is_expedition_quarry`): denial is not a way of
## GETTING food, it is a way of ERASING a herd, so a denial raid may name any herd the band can see.
func _fill_denial_compose_sheet(sheet: VBoxContainer, band: Dictionary, idle: int) -> void:
    _targeting.set_preselect(band, HudComposeVocab.COMPOSE_MISSION_DENY,
        func(target: Dictionary) -> void:
            _set_denial_prey(target.get(TargetingController.PICK_HERD_KEY, {})))
    # Re-resolved LIVE every render: a herd can be raided out or leave the snapshot while the sheet is
    # open, and a form rendered against a stale id would forecast a collapse for a herd that is gone.
    var herd: Dictionary = {}
    if _compose.party_quarry_id() != "":
        herd = _band_labor.find_world_herd(_compose.party_quarry_id())
        if herd.is_empty() or not _targeting.is_expedition_quarry(band, herd):
            herd = {}
            _compose.clear_party_quarry()
    if not herd.is_empty():
        sheet.add_child(_build_quarry_row(band, herd))
    # **THE PARTY IS CAPPED BY THE BAND'S OWN IDLE WORKERS, AND BY NOTHING ELSE.** A denial raid has no
    # payload to plateau, and more hands always break the herd sooner. `max_expedition_party_size` is not a rules cap.
    var party_max := idle
    # **THE KIT IS RESOLVED AGAINST THE PREY, exactly as the row below it is mounted** —
    # `resolve_selection` skips a kit this animal withholds, so asking without the herd can settle on a
    # kit the picker then greys out. With no prey nothing is withheld.
    var deny_kits := _band_labor.kits()
    var deny_default_kit := _band_labor.default_kit_id(KitRoster.JOB_HUNT)
    var deny_kit_id := KitRoster.resolve_selection(deny_kits, KitRoster.JOB_HUNT, deny_default_kit,
        _compose.party_kit_id(), herd, HudComposeVocab.BARE_FORECAST_PREFIX)
    _compose.set_party_kit_id(deny_kit_id)
    var deny_view: Dictionary = {}
    var deny_answer: Dictionary = {}
    var deny_ready := false
    var party_needed := SourceForecast.DENIAL_PARTY_NEEDED_NONE
    if not herd.is_empty():
        deny_view = _denial_forecast_view(band, herd, deny_kit_id, _send_expedition_count, idle)
        deny_answer = deny_view["answer"]
        deny_ready = String(deny_view["state"]) == ForecastQuery.STATE_READY
        party_needed = SourceForecast.denial_party_needed(deny_answer)
        # **SEEDED ON THE SIM'S OWN REQUIREMENT, ONCE PER PREY**, and only once the answer it is made
        # of has landed (`ForecastQuery.answer_settled`). Below the reply's `party_needed` a raid
        # accomplishes nothing however long it runs. **NEVER SEEDED TO 0** — `DENIAL_PARTY_NEEDED_NONE`
        # means no quoted party drives this herd down, not "send nobody" — and clamped to the idle
        # workers, so a requirement the band cannot meet opens on the most it can field.
        if ForecastQuery.answer_settled(deny_view) and _compose.consume_party_autofill():
            if party_needed > SourceForecast.DENIAL_PARTY_NEEDED_NONE:
                _send_expedition_count = clampi(party_needed, HudConst.WORKER_STEP, party_max)
    _send_expedition_count = clampi(_send_expedition_count, HudConst.WORKER_STEP, party_max)
    sheet.add_child(HudWidgets.build_party_stepper_row(_send_expedition_count, party_max,
        func(n: int) -> void:
            _send_expedition_count = clampi(n, HudConst.WORKER_STEP, party_max)
            rerender()))
    sheet.add_child(HudWidgets.alloc_hint_label(HudComposeVocab.COMPOSE_OF_IDLE_FORMAT % idle))
    # **THE KIT, DIRECTLY UNDER THE PARTY IT DESCRIBES.** A denial raid is still a fight, so the offer
    # test applies to it unchanged: the prey and its forecast prefix ride through to
    # `KitRoster.kit_offer`'s greying exactly as they do on the hunt form.
    _mount_kit_row(sheet, deny_kits, KitRoster.JOB_HUNT, deny_kit_id, deny_default_kit, band,
        func(picked: String) -> void:
            _compose.set_party_kit_id(picked)
            rerender(),
        herd, HudComposeVocab.BARE_FORECAST_PREFIX, _send_expedition_count)
    var workers := _send_expedition_count
    if herd.is_empty():
        sheet.add_child(HudWidgets.alloc_hint_label(HudComposeVocab.SEND_DENIAL_RAID_HINT))
        sheet.add_child(_build_verb_send(HudComposeVocab.COMPOSE_MISSION_DENY,
            String(SourceForecast.DENIAL_VERDICTS[SourceForecast.DENIAL_OUTCOME_PAST_RECOVERY]["button"]),
            HudComposeVocab.SEND_DENIAL_RAID_HINT, HudWidgets.SEND_DENIAL_CONFIRM_META,
            func() -> void:
                _targeting.begin_pick_quarry(band,
                    func(target: Dictionary) -> String:
                        return _commit_denial(band, target.get(TargetingController.PICK_HERD_KEY, {}),
                            workers, deny_kit_id, deny_default_kit, idle),
                    func(tile_info: Dictionary) -> Dictionary:
                        return _deny_hover_detail(band, tile_info, workers, deny_kit_id, idle))))
        return
    var quarry_name := SourceForecast.herd_display_name(herd)
    var confirm := Button.new()
    confirm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    confirm.set_meta(HudWidgets.SEND_DENIAL_CONFIRM_META, true)
    var reason := ""
    if not deny_ready:
        # **NO ANSWER YET, OR NONE COMING.** The combat GATE, composed from wire terms and therefore
        # honest with no reply at all, plus the line saying whether we are waiting or have failed. The
        # send stays live and plainly styled: the raid launches; we simply cannot say yet how long it
        # takes.
        _mount_kit_gate_line(sheet, deny_kits, deny_kit_id, band, herd, quarry_name)
        sheet.add_child(HudWidgets.alloc_hint_label(
            HudComposeVocab.DENIAL_FORECAST_PENDING if String(deny_view["state"]) == ForecastQuery.STATE_PENDING
            else HudComposeVocab.FORECAST_FAILED_FORMAT % String(deny_view["error"])))
        SourceForecast.style_send_denial_button(confirm, {}, false)
    else:
        # THE COLLAPSE VERDICT — the reply's row for this party size, on the clock the player is on.
        # **The band and the grid pair are passed for the OUTBOUND WALK**: the row counts raiding
        # turns, and a verdict quoting bare raiding turns would name a shorter span than the trip.
        var forecast := SourceForecast.denial_forecast(herd, deny_answer.get("at_composed", {}),
            band, _band_labor.grid_width(), _band_labor.wrap_horizontal())
        var verdict := SourceForecast.denial_verdict_bbcode(forecast, quarry_name)
        if verdict != "":
            sheet.add_child(HudWidgets.forecast_label(verdict))
            # The caveat rides under the verdict WHENEVER THERE IS A NUMBER TO CAVEAT; a verdict with
            # no turn count has nothing for it to qualify.
            if SourceForecast.denial_turns_phrase(forecast) != "":
                sheet.add_child(HudWidgets.alloc_hint_label(SourceForecast.DENIAL_ESTIMATE_CAVEAT))
        # …and the take beneath it: what the raid kills, what little it hauls, and what it leaves on
        # the range. Quiet ink — the waste IS the mission, not a warning about it.
        var take := SourceForecast.denial_take_bbcode(forecast, quarry_name)
        if take != "":
            sheet.add_child(HudWidgets.forecast_label(take))
        # **THE SHORT-HANDED SENTENCE SUPERSEDES THE REFUSAL, it does not join it.** Both name the
        # party the sim quotes (one reading, `denial_party_needed`).
        var short_handed := SourceForecast.denial_is_short_handed(party_needed, idle)
        reason = SourceForecast.denial_short_handed_reason(herd, party_needed, idle)
        if reason == "":
            reason = SourceForecast.denial_refusal_reason(forecast, herd, party_needed)
        if reason != "":
            sheet.add_child(HudWidgets.alloc_hint_label(reason))
        # The button carries the verdict, and disables in EXACTLY ONE case — a band that cannot field
        # the party this herd requires at all. A party the player CHOSE to under-size still launches.
        SourceForecast.style_send_denial_button(confirm, forecast, short_handed)
    confirm.tooltip_text = reason if reason != "" else HudComposeVocab.SEND_DENIAL_RAID_HINT
    # **WITH A PREY, THE SEND IS THE ORDER** — no pick; the sheet closes on it.
    confirm.pressed.connect(func() -> void:
        _commit_denial(band, herd, workers, deny_kit_id, deny_default_kit, idle))
    sheet.add_child(confirm)

## A herd pre-selected for the Deny sheet — the map's highlighted-herd click, or the Prey row's chooser.
## The party re-seeds on the new prey's requirement once its answer lands.
func _set_denial_prey(herd: Dictionary) -> void:
    var herd_id := String(herd.get("id", "")).strip_edges()
    if herd_id == "":
        return
    _compose.set_party_quarry(herd_id)
    _compose.arm_party_autofill()
    rerender()

## The Prey row's `✕`: back to no prey, where the send arms the herd pick.
func _clear_denial_prey() -> void:
    _compose.clear_party_quarry()
    rerender()

## The Prey row — the pre-selected herd STATED, read-only (the species' bundled art where it has any, its
## emoji where it does not), the `⋯` chooser where its hex holds more than one eligible herd, and a `✕`
## that clears it.
func _build_quarry_row(band: Dictionary, herd: Dictionary) -> HBoxContainer:
    var name_text := SourceForecast.herd_display_name(herd)
    var sprite := FaunaSprites.for_herd(name_text)
    var face := name_text if sprite != null \
        else HudComposeVocab.COMPOSE_PREY_LABEL_FORMAT % [FoodIcons.for_herd(name_text), name_text]
    var row := HudWidgets.build_read_only_field(HudComposeVocab.COMPOSE_FIELD_PREY, face, sprite,
        HudComposeVocab.COMPOSE_PREY_ICON_MAX_WIDTH)
    # **THE HEX MAY HOLD MORE THAN ONE HERD** — the map click names a hex, and the choice between its
    # herds is made against the forecast, which exists only once the sheet is rendered.
    var candidates := _targeting.eligible_quarries_on_tile(
        band, int(herd.get("x", -1)), int(herd.get("y", -1)))
    if candidates.size() > 1:
        row.add_child(_build_quarry_choices_menu(herd, candidates))
    row.add_child(_build_field_clear_button(HudComposeVocab.COMPOSE_PREY_CLEAR_TOOLTIP,
        _clear_denial_prey))
    return row

## The prey chooser: the `⋯` menu the zone heads already use, with the candidates as radio-check items —
## a menu of plain items could not say which herd is the current one. A pick re-selects the prey.
func _build_quarry_choices_menu(chosen: Dictionary, candidates: Array) -> MenuButton:
    var chosen_id := String(chosen.get("id", ""))
    var entries: Array = []
    for candidate_variant in candidates:
        var candidate: Dictionary = candidate_variant as Dictionary
        var name_text := SourceForecast.herd_display_name(candidate)
        # Named exactly as the prey row names it — bundled ART where the species has any, the emoji
        # only where it does not — so two species sharing an emoji (Unicode ships ONE deer) stay apart.
        var sprite := FaunaSprites.for_herd(name_text)
        var entry := {
            "label": name_text if sprite != null \
                else HudComposeVocab.COMPOSE_PREY_LABEL_FORMAT % [FoodIcons.for_herd(name_text), name_text],
            HudWidgets.MENU_ENTRY_CHECKED: String(candidate.get("id", "")) == chosen_id,
            "on_pick": func() -> void: _set_denial_prey(candidate),
        }
        if sprite != null:
            entry[HudWidgets.MENU_ENTRY_ICON] = sprite
        entries.append(entry)
    var menu := HudWidgets.build_section_menu(entries, HudComposeVocab.COMPOSE_PREY_CHOICES_TOOLTIP)
    menu.set_meta(HudWidgets.QUARRY_CHOICES_META, true)
    return menu

## **THE DENY ORDER** — `send_denial_raid` at `herd` with the party and kit the sheet composed: the
## pre-selected prey's Send, or the armed pick's click. Answers the refusal to post instead, and sends
## nothing, in the ONE case the sheet disables its Send for: a band that cannot field the party this
## herd requires at all (`SourceForecast.denial_is_short_handed`). A party the player CHOSE to under-size
## still launches — it works the herd until recalled.
func _commit_denial(band: Dictionary, herd: Dictionary, workers: int, kit_id: String,
        default_kit: String, idle: int) -> String:
    var herd_id := String(herd.get("id", "")).strip_edges()
    if herd_id == "":
        return HudComposeVocab.COMPOSE_DENY_PREY_HINT
    var view := _denial_forecast_view(band, herd, kit_id, workers, idle)
    if String(view.get("state", "")) == ForecastQuery.STATE_READY:
        var needed := SourceForecast.denial_party_needed(view.get("answer", {}))
        if SourceForecast.denial_is_short_handed(needed, idle):
            return SourceForecast.denial_short_handed_reason(herd, needed, idle)
    emit_signal("send_denial_raid_requested", {
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "band_id": int(band.get("band_id", HudConst.NO_BAND_ID)),
        "party_workers": workers,
        "fauna_id": herd_id,
        "fauna_label": SourceForecast.herd_display_name(herd),
        # The party's kit, and the job default `Main` omits the `kit <id>` token for — the only order
        # the four-token grammar admits beyond the two it already carries.
        "kit_id": kit_id,
        "default_kit_id": default_kit,
    })
    close_verb_form()
    return TargetingController.PICK_COMMITTED

## **WHAT THE DENY BANNER SAYS OVER A HEX** — `<herd> · <verdict>` as the banner's text and the TAKE
## line as its tooltip, or no text (the base prompt) where no eligible herd stands. The verdict is the
## collapse forecast the sim answers for THIS party, kit and herd (`_denial_forecast_view`, a query on
## the command socket, idempotent on its key — so hovering a herd twice asks once, and the answer lands
## through the same `answered` edge that re-renders the sheet). Until it lands the sheet's own pending
## wording stands in. A hex holding several eligible herds names the first and counts the rest, because
## the click opens the chooser that tells them apart.
##
## **THE TAKE RIDES THE TOOLTIP, NOT THE BANNER.** The verdict already runs ~120 characters with its
## span and travel split; the take line beside it put the banner past 1500px, so the banner keeps the
## verdict and the take (`kills … · brings home … · leaves … on the range`) is the banner's tooltip.
func _deny_hover_detail(band: Dictionary, tile_info: Dictionary, workers: int, kit_id: String,
        idle: int) -> Dictionary:
    var candidates := _targeting.eligible_quarries_on_tile(band, int(tile_info.get("x", -1)),
        int(tile_info.get("y", -1)))
    if candidates.is_empty():
        return {}
    var herd: Dictionary = candidates[0]
    var herd_name := SourceForecast.herd_display_name(herd)
    var subject := herd_name
    if candidates.size() > 1:
        subject = HudComposeVocab.VERB_HOVER_MORE_FORMAT % [herd_name, candidates.size() - 1]
    var view := _denial_forecast_view(band, herd, kit_id, workers, idle)
    var state := String(view.get("state", ForecastQuery.STATE_PENDING))
    var line := HudComposeVocab.DENIAL_FORECAST_PENDING
    var take := ""
    if state == ForecastQuery.STATE_FAILED:
        line = HudComposeVocab.FORECAST_FAILED_FORMAT % String(view.get("error", ""))
    elif state == ForecastQuery.STATE_READY:
        var answer: Dictionary = view.get("answer", {})
        var needed := SourceForecast.denial_party_needed(answer)
        var forecast := SourceForecast.denial_forecast(herd, answer.get("at_composed", {}), band,
            _band_labor.grid_width(), _band_labor.wrap_horizontal())
        line = SourceForecast.denial_short_handed_reason(herd, needed, idle)
        if line == "":
            line = SourceForecast.denial_verdict_text(forecast, herd_name)
        take = _plain_text(SourceForecast.denial_take_bbcode(forecast, herd_name))
    return {
        TargetingController.PICK_HOVER_TEXT_KEY: HudComposeVocab.VERB_HOVER_DETAIL_FORMAT % [subject, line],
        TargetingController.PICK_HOVER_TOOLTIP_KEY: take,
    }

## BBCode's text alone — a tooltip renders tags literally.
static func _plain_text(bbcode: String) -> String:
    var tags := RegEx.new()
    tags.compile(BBCODE_TAG_PATTERN)
    return tags.sub(bbcode, "", true)

## **THE SHIPMENT FORM** (arc #527, issue #517, reworked to the approved prototype): `To` → PORTERS →
## the PACK meter → CARGO, one row per good → Send, and its reasons while it is greyed.
##
## **IT SHARES NO FIELD WITH THE HUNT FORM, which is why it is a mission and not a mode of one.** No
## quarry, no floor, no policy picker, no trip forecast: what a shipment needs to know is who it is
## for, how many hands carry it and what goes in the packs. Every one of those is a control the hunt
## grammar has nowhere to put, and every hunt control is a lever `send_trade_expedition` cannot carry.
##
## **THE TIE IS THE GATE, AND THE FORM TEACHES IT.** A destination is a band this one holds a live
## connection with; a PARKED tie (strength 0 — "we know such a people exist and have no current
## dealings") is listed DISABLED with that as its reason rather than hidden, because the thing the
## player has to learn is that the tie is what gates trade, not that some bands are missing.
##
## **THE DESTINATION IS REMEMBERED, NEVER SEEN.** A connection can only ever grant `Discovered`
## (`.claude/rules/core_sim/connections.md` → the keystone), so the position under the picker is
## where they WERE and the walk quoted from it wears a `≈`. A remembered band behaves exactly like a
## remembered herd, which the player has already been taught by every herd that moved.
##
## **THE MASS METER IS A COURTESY, NOT THE AUTHORITY.** `send_trade_expedition` refuses an over-cap
## manifest and its refusal names both numbers; this meter exists so the player never meets it. Both
## terms come off the wire (`carry_per_worker`,
## `carry_fodder_weight`, and each material's catalogue `carry_weight`) — a lever typed
## here would be one config edit from a meter that disagrees with the refusal it exists to prevent.
##
## **THE CARRY NUMBER ARRIVES RESOLVED, AND THAT IS WHY THIS SHEET MAY HOLD THE EXPRESSION AT ALL**
## (issue #626). `carry_per_worker` is not a config lever: it is the sim's own answer
## to *"what does one worker on this shipment carry"*, with whatever carry depends on already applied.
## The only part of the rule this client owns is the multiplication by the party, so when a cart, a
## wagon or a road grade enters the model the published number moves and nothing here is edited. The
## two cargo weights beside it ARE verbatim levers, deliberately — what a unit of hay or hide costs in
## pack space is a property of the goods, not of who is carrying them.
func _fill_trade_compose_sheet(sheet: VBoxContainer, band: Dictionary, idle: int) -> void:
    var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
    if _band_labor.known_bands(band_id).is_empty():
        # Visible-and-disabled-with-its-reason: a shipment needs a band to go to, and a people that has
        # met nobody else has nobody the pick could accept. The sentence says how a band becomes known,
        # because that is the action the player has to take and no control on this sheet can take it.
        sheet.add_child(HudWidgets.alloc_hint_label(HudComposeVocab.COMPOSE_DESTINATION_NO_TIES))
        sheet.add_child(_blocked_trade_send(HudComposeVocab.COMPOSE_DESTINATION_NO_TIES))
        return
    # **THE DESTINATION IS PICKED ON THE MAP, AND IT IS WHAT THE SEND WAITS FOR.** While this sheet is
    # open the map rings every band the PEOPLE knows (`TargetingController.set_preselect`) -- visible ones
    # where they stand, remembered ones at the freshest sighting any of its bands holds -- and a click on
    # one sets it here without committing or selecting. Re-resolved LIVE each render: a band the people
    # no longer knows drops the destination.
    _targeting.set_preselect(band, HudComposeVocab.COMPOSE_MISSION_TRADE,
        func(target: Dictionary) -> void:
            _set_trade_destination(int(target.get(TargetingController.PICK_DESTINATION_KEY,
                HudConst.NO_BAND_ID))))
    var known := _band_labor.people_last_known(_trade_destination)
    if _trade_destination == band_id or known.is_empty():
        _trade_destination = HudConst.NO_BAND_ID
    sheet.add_child(_build_trade_destination_row(band, _trade_destination, known))
    # **HOW IT IS SENT** (early diplomacy): a gift, an offer, or -- where the sim published a standing
    # link between this band and the destination -- a proposed trade. The link is never derived here.
    _settle_trade_mode(band)
    sheet.add_child(_build_trade_mode_row(band))
    # **THE PORTERS ARE THE CAP'S OTHER TERM**, so they are settled before the manifest is priced. The
    # ceiling is the band's IDLE WORKERS and nothing else: the sim carries no rules cap on party size,
    # and a shipment's own bound is the pack below rather than a head count.
    var party_max: int = maxi(idle, HudConst.WORKER_STEP)
    _send_expedition_count = clampi(_send_expedition_count, HudConst.WORKER_STEP, party_max)
    sheet.add_child(HudWidgets.build_party_stepper_row(_send_expedition_count, party_max,
        func(n: int) -> void:
            _send_expedition_count = clampi(n, HudConst.WORKER_STEP, party_max)
            rerender(),
        HudComposeVocab.TRADE_PORTERS_LABEL, HudComposeVocab.TRADE_PORTERS_AT_MAX_REASON))
    sheet.add_child(HudWidgets.alloc_hint_label(HudComposeVocab.TRADE_PORTERS_SUB_FORMAT % [
        _send_expedition_count, idle, HudCraftingVocab.BATCH_AMOUNT_FORMAT
            % float(band.get("carry_per_worker", 0.0))]))
    var proposing := _trade_mode == HudDealingsVocab.TRADE_MODE_PROPOSE
    # **A SMALLER PARTY TRIMS THE LOAD, IT DOES NOT REFUSE IT.** Fewer porters can leave the pack
    # over-full, so the manifest is fitted from the bottom up before it is priced -- inside the picker.
    var rows := _mount_cargo_picker(sheet, band,
        HudDealingsVocab.TRADE_YOU_GIVE_SECTION if proposing else HudComposeVocab.COMPOSE_CARGO_SECTION)
    var mass := _trade_manifest_mass(band, rows)
    var cap := _trade_carry_cap(band)
    if proposing:
        # The other side of the bargain: what we ask for. It is the other people's to hold, so it has
        # no ceiling but the pack. A proposal may give nothing (a request), but must ask for something:
        # goods for nothing are the Gift mode's.
        sheet.add_child(HudWidgets.alloc_section_label(HudDealingsVocab.TRADE_YOU_ASK_SECTION))
        _mount_leg_editor(sheet, _propose_ask, band, HudDealingsVocab.TRADE_ASK_EMPTY)
    elif rows.is_empty():
        sheet.add_child(_blocked_trade_send(HudComposeVocab.COMPOSE_CARGO_NO_STORES))
        return
    # **THE SEND SAYS EVERY REASON IT IS OFF, ON ITS HOVER AND UNDER IT.** One clause per failed
    # condition; over-cap stays as a guard behind the fit above, which leaves it unreachable in play.
    var reasons := PackedStringArray()
    if _trade_destination == HudConst.NO_BAND_ID:
        reasons.append(HudDealingsVocab.TRADE_PROPOSE_NEEDS_DESTINATION if proposing \
            else HudComposeVocab.TRADE_SEND_NEEDS_DESTINATION)
    if proposing and HudDealingsVocab.leg_is_empty(_propose_ask):
        reasons.append(HudDealingsVocab.TRADE_PROPOSE_NEEDS_ASK)
    if mass <= 0.0:
        if not proposing:
            reasons.append(HudComposeVocab.TRADE_SEND_NEEDS_CARGO)
    elif cap > 0.0 and mass > cap:
        reasons.append(HudComposeVocab.COMPOSE_CARGO_OVER_CAP_REASON)
    # The button keeps its mode's own name while it is off, so the reason reads against the right verb.
    var face := HudDealingsVocab.TRADE_PROPOSE_BUTTON if proposing \
        else (HudDealingsVocab.TRADE_SEND_OFFER_BUTTON \
            if _trade_mode == HudDealingsVocab.TRADE_MODE_OFFER \
        else HudComposeVocab.SEND_TRADE_EXPEDITION_BUTTON)
    if not reasons.is_empty():
        var reason := HudComposeVocab.TRADE_SEND_REASON_SEPARATOR.join(reasons)
        sheet.add_child(_blocked_send_button(face, reason))
        var why := HudWidgets.alloc_hint_label(reason)
        why.add_theme_color_override("font_color", HudStyle.WARN)
        why.set_meta(TRADE_SEND_REASON_META, true)
        sheet.add_child(why)
    else:
        var destination := _trade_destination
        var workers := _send_expedition_count
        var manifest := _trade_manifest_lines(rows)
        var ask_rows := HudDealingsVocab.leg_rows(_propose_ask)
        var confirm := Button.new()
        confirm.text = face
        confirm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        confirm.tooltip_text = HudDealingsVocab.TRADE_PROPOSE_HINT if proposing \
            else HudComposeVocab.SEND_TRADE_EXPEDITION_HINT
        confirm.set_meta(HudWidgets.SEND_TRADE_CONFIRM_META, true)
        HudStyle.apply_button(confirm, HudComposeVocab.VERB_SEND_STYLE)
        confirm.pressed.connect(func() -> void:
            if proposing:
                _commit_propose(band, destination, workers, manifest, ask_rows)
            else:
                _commit_trade(band, destination, workers, manifest))
        sheet.add_child(confirm)

# ---- EARLY DIPLOMACY (#233): the cargo picker, the choice rows, the leg editor, the answer sheet ----

## **THE SHIPMENT'S OWN CARGO PICKER, mounted for any sheet that loads goods** -- the pack meter, a
## section label, and one row per good the band HOLDS, each with its grades behind the drawn triangle.
## The trade sheet, the scout's pack, an offer's return and a counter's own leg all call it, so a good
## is chosen the same way on every one of them. It trims the load to the pack first (`_fit_manifest_to_pack`,
## the party being whatever `_send_expedition_count` is), and answers the rows it drew; with nothing to
## draw it says so and answers `[]`.
func _mount_cargo_picker(sheet: VBoxContainer, band: Dictionary, section_label: String, show_pack: bool = true,
        rows_into: VBoxContainer = null) -> Array:
    _fit_manifest_to_pack(band)
    var rows := _trade_cargo_rows(band)
    if show_pack:
        sheet.add_child(_build_pack_meter(_trade_manifest_mass(band, rows), _trade_carry_cap(band)))
    sheet.add_child(HudWidgets.alloc_section_label(section_label))
    var goods_box := rows_into if rows_into != null else sheet
    if rows.is_empty():
        goods_box.add_child(HudWidgets.alloc_hint_label(HudComposeVocab.COMPOSE_CARGO_NO_STORES))
        return rows
    var cargo := VBoxContainer.new()
    cargo.add_theme_constant_override("separation", HudWorkVocab.WORKER_STEPPER_SEPARATION)
    for good_variant in _trade_cargo_goods(band, rows):
        # The WHOLE row list rides along, because a good's ceiling is bounded by what the OTHER goods
        # already weigh -- `_trade_good_max` cannot be answered from one good alone.
        cargo.add_child(_build_cargo_good(good_variant as Dictionary, band, rows))
    goods_box.add_child(cargo)
    return rows

## A row of mutually exclusive choices -- the trade sheet's gift / offer / propose, the scout's keep / give
## / offer. `options` is `[{id, text, tip, disabled, reason}]`; the chosen one wears the primary style, the
## rest the ghost one, and a disabled one says why on its hover. Each button carries
## `HudDealingsVocab.CHOICE_META` = its id.
func _build_choice_row(options: Array, current: String, on_pick: Callable) -> HBoxContainer:
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", HudWorkVocab.WORKER_STEPPER_SEPARATION)
    for option_variant in options:
        var option: Dictionary = option_variant
        var id := String(option["id"])
        var button := Button.new()
        button.text = String(option["text"])
        button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        button.focus_mode = Control.FOCUS_NONE
        button.toggle_mode = true
        button.button_pressed = id == current
        var blocked := String(option.get("reason", ""))
        button.disabled = bool(option.get("disabled", false))
        button.tooltip_text = blocked if button.disabled and blocked != "" else String(option.get("tip", ""))
        button.set_meta(HudDealingsVocab.CHOICE_META, id)
        HudStyle.apply_button(button, "primary" if id == current else "ghost")
        HudWidgets.compact(button, HudWorkVocab.WORK_STEPPER_FONT_SIZE, HudWorkVocab.WORK_STEPPER_PADDING_V)
        button.pressed.connect(func() -> void: on_pick.call(id))
        row.add_child(button)
    return row

## **GIFT / OFFER / PROPOSE**, the shipment's mode row, with the current mode's one-line meaning under it.
## Propose is offered only where `treaties.standing_links` names this band and the picked destination:
## greyed with its reason otherwise, and never computed from the road here.
func _build_trade_mode_row(band: Dictionary) -> VBoxContainer:
    var box := VBoxContainer.new()
    box.add_theme_constant_override("separation", HudWorkVocab.WORKER_STEPPER_SEPARATION)
    box.add_child(HudWidgets.alloc_section_label(HudDealingsVocab.TRADE_MODE_SECTION))
    var linked := not _propose_link(band).is_empty()
    var propose_reason := ""
    var hostile_reason := HudWarnVocab.HOSTILE_REFUSAL if _band_labor.is_band_hostile(_trade_destination) else ""
    if _trade_destination == HudConst.NO_BAND_ID:
        propose_reason = HudDealingsVocab.TRADE_PROPOSE_NEEDS_DESTINATION
    elif hostile_reason != "":
        propose_reason = hostile_reason
    elif not linked:
        propose_reason = HudDealingsVocab.TRADE_MODE_PROPOSE_NO_LINK
    box.add_child(_build_choice_row([
        {"id": HudDealingsVocab.TRADE_MODE_GIFT, "text": HudDealingsVocab.TRADE_MODE_GIFT_LABEL,
            "tip": HudDealingsVocab.TRADE_MODE_GIFT_HINT},
        {"id": HudDealingsVocab.TRADE_MODE_OFFER, "text": HudDealingsVocab.TRADE_MODE_OFFER_LABEL,
            "tip": HudDealingsVocab.TRADE_MODE_OFFER_HINT, "disabled": hostile_reason != "", "reason": hostile_reason},
        {"id": HudDealingsVocab.TRADE_MODE_PROPOSE, "text": HudDealingsVocab.TRADE_MODE_PROPOSE_LABEL,
            "tip": HudDealingsVocab.TRADE_MODE_PROPOSE_HINT, "disabled": propose_reason != "",
            "reason": propose_reason},
    ], _trade_mode, func(picked: String) -> void:
        _trade_mode = picked
        rerender()))
    var hint := HudDealingsVocab.TRADE_MODE_GIFT_HINT
    if _trade_mode == HudDealingsVocab.TRADE_MODE_OFFER:
        hint = HudDealingsVocab.TRADE_MODE_OFFER_HINT
    elif _trade_mode == HudDealingsVocab.TRADE_MODE_PROPOSE:
        hint = HudDealingsVocab.TRADE_MODE_PROPOSE_HINT
    box.add_child(HudWidgets.alloc_hint_label(hint))
    return box

## The published standing link between the sheet's band and its picked destination, or `{}`.
func _propose_link(band: Dictionary) -> Dictionary:
    if _trade_destination == HudConst.NO_BAND_ID:
        return {}
    return _band_labor.standing_link_between(int(band.get("band_id", HudConst.NO_BAND_ID)),
        _trade_destination)

## Propose is a mode only while the sim publishes the link: a destination re-picked, or a road that
## stopped being kept, drops the sheet back to a gift rather than leaving a mode it cannot send.
func _settle_trade_mode(band: Dictionary) -> void:
    if _trade_mode == HudDealingsVocab.TRADE_MODE_PROPOSE and _propose_link(band).is_empty():
        _trade_mode = HudDealingsVocab.TRADE_MODE_GIFT
    # At hostility only a gift is open (`HudWarnVocab.HOSTILE_REFUSAL`).
    if _trade_mode != HudDealingsVocab.TRADE_MODE_GIFT and _band_labor.is_band_hostile(_trade_destination):
        _trade_mode = HudDealingsVocab.TRADE_MODE_GIFT

## The scout sheet's strangers order: keep the pack (the default), give it, or offer it.
func _build_strangers_row() -> VBoxContainer:
    var box := VBoxContainer.new()
    box.add_theme_constant_override("separation", HudWorkVocab.WORKER_STEPPER_SEPARATION)
    box.add_child(HudWidgets.alloc_section_label(HudDealingsVocab.SCOUT_STRANGERS_SECTION))
    box.add_child(_build_choice_row([
        {"id": HudDealingsVocab.STRANGERS_KEEP, "text": HudDealingsVocab.SCOUT_STRANGERS_KEEP_LABEL,
            "tip": HudDealingsVocab.SCOUT_STRANGERS_KEEP_HINT},
        {"id": HudDealingsVocab.STRANGERS_GIVE, "text": HudDealingsVocab.SCOUT_STRANGERS_GIVE_LABEL,
            "tip": HudDealingsVocab.SCOUT_STRANGERS_GIVE_HINT},
        {"id": HudDealingsVocab.STRANGERS_OFFER, "text": HudDealingsVocab.SCOUT_STRANGERS_OFFER_LABEL,
            "tip": HudDealingsVocab.SCOUT_STRANGERS_OFFER_HINT},
    ], _strangers_order, func(picked: String) -> void:
        _strangers_order = picked
        rerender()))
    var hint := HudDealingsVocab.SCOUT_STRANGERS_KEEP_HINT
    if _strangers_order == HudDealingsVocab.STRANGERS_GIVE:
        hint = HudDealingsVocab.SCOUT_STRANGERS_GIVE_HINT
    elif _strangers_order == HudDealingsVocab.STRANGERS_OFFER:
        hint = HudDealingsVocab.SCOUT_STRANGERS_OFFER_HINT
    box.add_child(HudWidgets.alloc_hint_label(hint))
    return box

## **THE PROPOSAL'S ORDER** -- `propose_trade` with both legs named. Nothing is drawn until the other
## people accepts, so the sheet closes on the press: the dealing appears on the Dealings tab as an
## outgoing row the moment the server confirms it.
func _commit_propose(band: Dictionary, destination: int, workers: int, give_rows: Array,
        ask_rows: Array) -> void:
    var label := _band_labor.host_label_for_id(destination)
    diplomacy_command_requested.emit({
        "command": HudDealingsVocab.COMMAND_PROPOSE_TRADE,
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "band_id": int(band.get("band_id", HudConst.NO_BAND_ID)),
        "party_workers": workers,
        "destination_band_id": destination,
        "destination_label": label,
        "give": give_rows,
        "ask": ask_rows,
    })
    close_verb_form()

# ---- the LEG EDITOR: the side of a bargain this band does not hold --------------------------------------

## A leg of goods the OTHER people holds, edited in place: one row per good with `−` / amount / `+` / `✕`,
## and `Add a good`. It has no ceiling (the other people's holdings are theirs); the sim refuses a leg that
## does not fit the party's pack or that the answering side does not hold when it is answered.
func _mount_leg_editor(sheet: VBoxContainer, leg: Dictionary, band: Dictionary, empty_hint: String) -> void:
    var box := VBoxContainer.new()
    box.add_theme_constant_override("separation", HudWorkVocab.WORKER_STEPPER_SEPARATION)
    var keys: Array = leg.keys()
    keys.sort()
    if keys.is_empty():
        box.add_child(HudWidgets.alloc_hint_label(empty_hint))
    for key_variant in keys:
        box.add_child(_build_leg_row(leg, String(key_variant)))
    box.add_child(_build_leg_add_menu(leg, band))
    sheet.add_child(box)

func _build_leg_row(leg: Dictionary, key: String) -> HBoxContainer:
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", HudComposeVocab.TRADE_CARGO_CONTROL_SEPARATION)
    row.set_meta(HudDealingsVocab.LEG_ROW_META, key)
    var name_label := Label.new()
    name_label.text = HudDealingsVocab.leg_label(key)
    name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    name_label.add_theme_color_override("font_color", HudStyle.INK)
    row.add_child(name_label)
    row.add_child(_build_leg_step(leg, key, HudWorkVocab.STEPPER_MINUS_FACE,
        -HudDealingsVocab.LEG_STEP, HudDealingsVocab.LEG_LESS_TOOLTIP))
    var amount := Label.new()
    amount.text = HudDealingsVocab.LEG_AMOUNT_FORMAT % float(leg.get(key, 0.0))
    amount.custom_minimum_size = Vector2(HudComposeVocab.TRADE_CARGO_FIELD_WIDTH, 0.0)
    amount.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
    amount.add_theme_color_override("font_color", HudStyle.INK)
    row.add_child(amount)
    row.add_child(_build_leg_step(leg, key, HudWorkVocab.STEPPER_PLUS_FACE,
        HudDealingsVocab.LEG_STEP, HudDealingsVocab.LEG_MORE_TOOLTIP))
    var remove := Button.new()
    remove.text = HudWorkVocab.INSPECTOR_CLOSE_GLYPH
    remove.focus_mode = Control.FOCUS_NONE
    remove.tooltip_text = HudDealingsVocab.LEG_REMOVE_TOOLTIP
    HudStyle.apply_button(remove, "ghost")
    remove.pressed.connect(func() -> void:
        leg.erase(key)
        rerender())
    row.add_child(remove)
    return row

func _build_leg_step(leg: Dictionary, key: String, face: String, step: float, tip: String) -> Button:
    var button := Button.new()
    button.text = face
    button.custom_minimum_size = Vector2(HudWorkVocab.WORKER_STEPPER_BUTTON_WIDTH, 0)
    button.focus_mode = Control.FOCUS_NONE
    button.tooltip_text = tip
    button.set_meta(HudDealingsVocab.LEG_STEP_META, key)
    HudStyle.apply_button(button, "ghost")
    HudWidgets.compact(button, HudWorkVocab.WORK_STEPPER_FONT_SIZE, HudWorkVocab.WORK_STEPPER_PADDING_V)
    button.pressed.connect(func() -> void:
        var next := float(leg.get(key, 0.0)) + step
        if next <= 0.0:
            leg.erase(key)
        else:
            leg[key] = next
        rerender())
    return button

## `Add a good` -- every account and material the leg does not name yet. Materials are the world's
## catalogue plus whatever this band holds or the dealing already names.
func _build_leg_add_menu(leg: Dictionary, band: Dictionary) -> MenuButton:
    var menu := MenuButton.new()
    menu.text = HudDealingsVocab.SHEET_ADD_GOOD
    menu.tooltip_text = HudDealingsVocab.SHEET_ADD_GOOD_TOOLTIP
    menu.focus_mode = Control.FOCUS_NONE
    menu.set_meta(HudDealingsVocab.LEG_ADD_META, true)
    HudStyle.apply_button(menu, "ghost")
    var keys: Array[String] = [HudDealingsVocab.LEG_KEY_FOOD, HudDealingsVocab.LEG_KEY_FODDER]
    var materials: Dictionary = {}
    for id in _band_labor.material_ids():
        materials[String(id)] = true
    for batch_variant in band.get(HudCraftingVocab.BAND_MATERIAL_BATCHES_KEY, []):
        if batch_variant is Dictionary:
            materials[String((batch_variant as Dictionary).get(HudCraftingVocab.BATCH_MATERIAL_ID_KEY, ""))] = true
    var ids: Array = materials.keys()
    ids.sort()
    for id in ids:
        if String(id) != "":
            keys.append(HudDealingsVocab.LEG_KEY_MATERIAL_PREFIX + String(id))
    var entries: Array = []
    for key in keys:
        if leg.has(key):
            continue
        var picked: String = key
        entries.append({"label": HudDealingsVocab.leg_label(picked),
            "on_pick": func() -> void:
                leg[picked] = HudDealingsVocab.LEG_STEP
                rerender()})
    if entries.is_empty():
        entries.append({"label": HudDealingsVocab.SHEET_NOTHING_TO_ADD, "disabled": true,
            "on_pick": func() -> void: pass})
    HudWidgets.fill_menu_popup(menu.get_popup(), entries)
    return menu

# ---- the DEALING ANSWER SHEET ------------------------------------------------------------------------------

func _dealing_sheet_title() -> String:
    var dealing := _band_labor.dealing_by_id(_dealing_sheet_id)
    if dealing.is_empty():
        return HudDealingsVocab.SHEET_NAME
    var people := FactionMark.faction_name(int(dealing.get("sender_faction", HudConst.NO_FACTION_ID)))
    match String(dealing.get("kind", "")):
        HudDealingsVocab.KIND_OFFER:
            return HudDealingsVocab.SHEET_TITLE_OFFER_FORMAT % people
        HudDealingsVocab.KIND_TREATY_PROPOSAL:
            return HudDealingsVocab.SHEET_TITLE_TREATY_FORMAT % people
    return HudDealingsVocab.SHEET_TITLE_COUNTER_FORMAT % people

## **OPEN THE ANSWER SHEET** on the band the dealing is addressed to (`accept` for an offer, which names
## the return; `counter` for a proposal, a counter or a treaty proposal). A verb sheet of its own mission
## that is not on the action bar -- the station sheet's shape -- so it opens in the band's own drawer and
## closes with the verb. The legs a counter edits are seeded from the dealing as it stands.
func _open_dealing_sheet(dealing: Dictionary, mode: String) -> void:
    var band_id := int(dealing.get("receiver_band", HudConst.NO_BAND_ID))
    var band := _band_labor.player_band_by_band_id(band_id)
    if band.is_empty():
        return
    _reset_verb_state()
    _targeting.disarm_verb_picks()
    band_verb_opened.emit(HudDealingsVocab.COMPOSE_MISSION_DEALING)
    _compose.open_verb(HudDealingsVocab.COMPOSE_MISSION_DEALING,
        int(band.get("entity", ComposeState.NO_BAND_ENTITY)), band_id, SourceForecast.band_tile(band))
    _dealing_sheet_id = int(dealing.get("id", 0))
    _dealing_sheet_mode = mode
    # The party bounds what can be carried home, and it is fixed by the dealing, not chosen here.
    _send_expedition_count = maxi(int(dealing.get("party_workers", 0)), HudConst.WORKER_STEP)
    _seed_dealing_legs(dealing, band)
    _select_band_on_map(band)
    rerender()

## Seed a counter's two sides from the dealing as it stands. **Legs are stated from the SHIPPER's point of
## view whoever is speaking**: `goods_sent` is what the shipper sends, `goods_asked` what it gets back. The
## answering band holds its own leg (the picker, bounded by its stores) and merely NAMES the other.
func _seed_dealing_legs(dealing: Dictionary, band: Dictionary) -> void:
    var kind := String(dealing.get("kind", ""))
    if kind == HudDealingsVocab.KIND_TREATY_PROPOSAL:
        var terms := Dictionary(dealing.get("treaty", {}))
        var keep: Array = []
        for _bundle in Array(terms.get("bundles", [])):
            keep.append(true)
        _dealing_terms = {"road_rights": bool(terms.get("road_rights", false)),
            "hospitality": bool(terms.get("hospitality", false)), "keep": keep, "added": []}
        return
    if kind == HudDealingsVocab.KIND_OFFER:
        return
    var mine_is_give := _answering_as_shipper(dealing)
    var mine := Dictionary(dealing.get("goods_sent" if mine_is_give else "goods_asked", {}))
    var theirs := Dictionary(dealing.get("goods_asked" if mine_is_give else "goods_sent", {}))
    _preload_cargo(band, mine)
    _dealing_other_leg = HudDealingsVocab.leg_from_goods(theirs)

## Is the band answering the one whose party walks? It then holds the `give` leg; otherwise the `ask`.
func _answering_as_shipper(dealing: Dictionary) -> bool:
    return int(dealing.get("shipper_band", HudConst.NO_BAND_ID)) \
        == int(dealing.get("receiver_band", HudConst.NO_BAND_ID))

## Load a goods dict into the cargo picker's state, clamped to what the band holds.
func _preload_cargo(band: Dictionary, goods: Dictionary) -> void:
    _clear_trade_manifest()
    _trade_food = float(goods.get(HudDealingsVocab.GOODS_FOOD, 0.0))
    _trade_fodder = float(goods.get(HudDealingsVocab.GOODS_FODDER, 0.0))
    var wanted: Dictionary = {}
    for batch_variant in Array(goods.get(HudDealingsVocab.GOODS_MATERIALS, [])):
        if batch_variant is Dictionary:
            var batch: Dictionary = batch_variant
            var id := String(batch.get("material_id", ""))
            wanted[id] = float(wanted.get(id, 0.0)) + float(batch.get("amount", 0.0))
    for id in wanted:
        _write_cargo(band, _trade_cargo_rows(band), TRADE_GOOD_KEY_PREFIX + String(id), float(wanted[id]))

func _on_dealing_accept_pressed(dealing: Dictionary) -> void:
    # An OFFER names its return on the sheet; a GIFT (like a reply) takes nothing back and is accepted bare.
    if String(dealing.get("kind", "")) == HudDealingsVocab.KIND_OFFER and not DealingsRoster.is_gift(dealing):
        _open_dealing_sheet(dealing, HudDealingsVocab.ANSWER_ACCEPT)
        return
    if String(dealing.get("kind", "")) == HudWarnVocab.KIND_DEMAND:
        # Leaving breaks nothing but costs the crew's place, so it confirms first.
        _confirm_destructive(HudWarnVocab.LEAVE_CONFIRM_FORMAT % HudWarnVocab.source_noun(Dictionary(dealing.get("source", {}))),
            HudWarnVocab.LEAVE_CONFIRM_OK, func() -> void:
                _emit_dealing_answer(dealing, {"answer": HudDealingsVocab.ANSWER_ACCEPT}))
        return
    _emit_dealing_answer(dealing, {"answer": HudDealingsVocab.ANSWER_ACCEPT})

func _on_dealing_places_pressed(dealing: Dictionary) -> void:
    warn_places_requested.emit(int(dealing.get("sender_faction", HudConst.NO_FACTION_ID)),
        Dictionary(dealing.get("source", {})))

func _on_people_places_pressed(faction: int) -> void:
    warn_places_requested.emit(faction, {})

## The panel's answers to a dealing waiting on us, by the same handlers the waiting list used.
func answer_dealing(dealing: Dictionary, answer: String) -> void:
    match answer:
        HudDealingsVocab.ANSWER_ACCEPT:
            _on_dealing_accept_pressed(dealing)
        HudDealingsVocab.ANSWER_REFUSE:
            _on_dealing_refuse_pressed(dealing)
        HudDealingsVocab.ANSWER_COUNTER:
            _on_dealing_counter_pressed(dealing)

func _on_people_offer_peace_pressed(faction: int) -> void:
    open_warn_sheet(HudWarnVocab.SHEET_PEACE, faction, {})

func _on_dealing_refuse_pressed(dealing: Dictionary) -> void:
    _emit_dealing_answer(dealing, {"answer": HudDealingsVocab.ANSWER_REFUSE})

func _on_dealing_counter_pressed(dealing: Dictionary) -> void:
    _open_dealing_sheet(dealing, HudDealingsVocab.ANSWER_COUNTER)

## Emit one `answer_dealing`. The sheet, if it was open, closes with the press: the dealing leaves the
## `dealings` section on the server's confirming frame, and an optimistic removal here would hide a
## refusal (an unheld return) the server is about to state.
func _emit_dealing_answer(dealing: Dictionary, extra: Dictionary) -> void:
    var payload := {
        "command": HudDealingsVocab.COMMAND_ANSWER_DEALING,
        "faction": int(dealing.get("receiver_faction", HudConst.PLAYER_FACTION_ID)),
        "dealing_id": int(dealing.get("id", 0)),
    }
    payload.merge(extra, true)
    # A reply is answered bare (see `Main.format_answer_dealing`), and says so in its receipt.
    payload["reply"] = DealingsRoster.is_reply(dealing)
    diplomacy_command_requested.emit(payload)
    if _compose.has_verb() and _compose.verb_mission() == HudDealingsVocab.COMPOSE_MISSION_DEALING:
        close_verb_form()

func _fill_dealing_compose_sheet(sheet: VBoxContainer, band: Dictionary) -> void:
    var dealing := _band_labor.dealing_by_id(_dealing_sheet_id)
    if dealing.is_empty():
        sheet.add_child(HudWidgets.alloc_hint_label(HudDealingsVocab.SHEET_GONE_REASON))
        return
    match String(dealing.get("kind", "")):
        HudDealingsVocab.KIND_TREATY_PROPOSAL:
            _fill_treaty_counter_sheet(sheet, band, dealing)
        HudDealingsVocab.KIND_OFFER:
            _fill_offer_answer_sheet(sheet, band, dealing)
        _:
            _fill_trade_counter_sheet(sheet, band, dealing)

## An offer's answer: they name nothing back, so the return is the player's to choose from the
## holdings, bounded by what the waiting party can carry home. **An empty return is allowed and reads as
## a gift**, which the button says.
func _fill_offer_answer_sheet(sheet: VBoxContainer, band: Dictionary, dealing: Dictionary) -> void:
    sheet.add_child(HudWidgets.alloc_hint_label(HudDealingsVocab.SHEET_THEY_OFFER_FORMAT
        % HudDealingsVocab.goods_text(Dictionary(dealing.get("goods_sent", {})))))
    var rows := _mount_cargo_picker(sheet, band, HudDealingsVocab.SHEET_RETURN_SECTION)
    var lines := _trade_manifest_lines(rows)
    var cap := _trade_carry_cap(band)
    if cap > 0.0:
        sheet.add_child(HudWidgets.alloc_hint_label(HudDealingsVocab.SHEET_LIMIT_FORMAT
            % (HudCraftingVocab.BATCH_AMOUNT_FORMAT % cap)))
    if lines.is_empty():
        sheet.add_child(HudWidgets.alloc_hint_label(HudDealingsVocab.SHEET_RETURN_EMPTY_HINT))
    var accept := Button.new()
    accept.text = HudDealingsVocab.SHEET_ACCEPT_GIFT_BUTTON if lines.is_empty() \
        else HudDealingsVocab.SHEET_ACCEPT_BUTTON
    accept.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    accept.tooltip_text = HudDealingsVocab.SHEET_ACCEPT_HINT
    accept.set_meta(HudDealingsVocab.SHEET_ACTION_META, HudDealingsVocab.ANSWER_ACCEPT)
    HudStyle.apply_button(accept, HudComposeVocab.VERB_SEND_STYLE)
    accept.pressed.connect(func() -> void:
        _emit_dealing_answer(dealing, {"answer": HudDealingsVocab.ANSWER_ACCEPT, "returned": lines}))
    sheet.add_child(accept)

## A proposal's or counter's counter: both legs shown and editable, prefilled with the dealing's own.
## The leg this band holds is the cargo picker; the other is named, not drawn.
func _fill_trade_counter_sheet(sheet: VBoxContainer, band: Dictionary, dealing: Dictionary) -> void:
    var as_shipper := _answering_as_shipper(dealing)
    var mine_label := HudDealingsVocab.SHEET_YOUR_LEG_SECTION if as_shipper \
        else HudDealingsVocab.SHEET_RETURN_SECTION
    var theirs_label := HudDealingsVocab.SHEET_YOU_GET_SECTION if as_shipper \
        else HudDealingsVocab.SHEET_THEIR_LEG_SECTION
    var rows := _mount_cargo_picker(sheet, band, mine_label)
    sheet.add_child(HudWidgets.alloc_section_label(theirs_label))
    _mount_leg_editor(sheet, _dealing_other_leg, band, HudDealingsVocab.SHEET_LEG_EMPTY)
    sheet.add_child(HudWidgets.alloc_hint_label(HudDealingsVocab.SHEET_THEIR_LEG_HINT))
    var mine := _trade_manifest_lines(rows)
    var theirs := HudDealingsVocab.leg_rows(_dealing_other_leg)
    var button := Button.new()
    button.text = HudDealingsVocab.SHEET_COUNTER_BUTTON
    button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    button.set_meta(HudDealingsVocab.SHEET_ACTION_META, HudDealingsVocab.ANSWER_COUNTER)
    HudStyle.apply_button(button, HudComposeVocab.VERB_SEND_STYLE)
    if mine.is_empty() and theirs.is_empty():
        button.disabled = true
        button.tooltip_text = HudDealingsVocab.SHEET_COUNTER_NEEDS_TERMS
    else:
        button.tooltip_text = HudDealingsVocab.SHEET_COUNTER_HINT
        button.pressed.connect(func() -> void:
            # `give` is the shipper's leg whoever is speaking.
            _emit_dealing_answer(dealing, {"answer": HudDealingsVocab.ANSWER_COUNTER,
                "give": mine if as_shipper else theirs, "ask": theirs if as_shipper else mine}))
    sheet.add_child(button)

## A treaty proposal's counter: tick the terms the band will agree to, and add agreed trade of its own
## (the same bundle editor the treaty sheet uses).
func _fill_treaty_counter_sheet(sheet: VBoxContainer, band: Dictionary, dealing: Dictionary) -> void:
    sheet.add_child(HudWidgets.alloc_hint_label(HudDealingsVocab.SHEET_TREATY_COUNTER_HINT))
    var terms := Dictionary(dealing.get("treaty", {}))
    var proposed_bundles: Array = Array(terms.get("bundles", []))
    var keep: Array = _dealing_terms.get("keep", [])
    if bool(terms.get("road_rights", false)):
        sheet.add_child(_build_term_check(HudDealingsVocab.SHEET_TREATY_ROAD,
            bool(_dealing_terms.get("road_rights", false)),
            func(on: bool) -> void: _dealing_terms["road_rights"] = on))
    if bool(terms.get("hospitality", false)):
        sheet.add_child(_build_term_check(HudDealingsVocab.SHEET_TREATY_HOSPITALITY,
            bool(_dealing_terms.get("hospitality", false)),
            func(on: bool) -> void: _dealing_terms["hospitality"] = on))
    for i in proposed_bundles.size():
        var index := i
        var bundle: Dictionary = proposed_bundles[i]
        sheet.add_child(_build_term_check(HudDealingsVocab.SHEET_TREATY_BUNDLE_FORMAT
            % HudDealingsVocab.terms_text({"bundles": [bundle]}),
            bool(keep[index]) if index < keep.size() else true,
            func(on: bool) -> void:
                var flags: Array = _dealing_terms.get("keep", [])
                if index < flags.size():
                    flags[index] = on))
    var added: Array = _dealing_terms.get("added", [])
    sheet.add_child(HudWidgets.alloc_hint_label(HudDealingsVocab.TREATY_SHEET_ADD_HINT))
    _mount_bundle_editor(sheet, added, band)
    var kept_bundles: Array = []
    for i in proposed_bundles.size():
        if i < keep.size() and bool(keep[i]):
            kept_bundles.append(proposed_bundles[i])
    kept_bundles.append_array(_bundles_payload(added))
    var counter_terms := {
        "road_rights": bool(_dealing_terms.get("road_rights", false)),
        "hospitality": bool(_dealing_terms.get("hospitality", false)),
        "bundles": kept_bundles,
    }
    var none_kept: bool = not bool(counter_terms["road_rights"]) \
        and not bool(counter_terms["hospitality"]) and kept_bundles.is_empty()
    var button := Button.new()
    button.text = HudDealingsVocab.SHEET_COUNTER_BUTTON
    button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    button.set_meta(HudDealingsVocab.SHEET_ACTION_META, HudDealingsVocab.ANSWER_COUNTER)
    HudStyle.apply_button(button, HudComposeVocab.VERB_SEND_STYLE)
    if none_kept:
        button.disabled = true
        button.tooltip_text = HudDealingsVocab.SHEET_TREATY_NEEDS_TERMS
    elif _bundles_need_a_shipment(added):
        button.disabled = true
        button.tooltip_text = HudDealingsVocab.TREATY_BUNDLE_NEEDS_SENT
    else:
        button.tooltip_text = HudDealingsVocab.SHEET_COUNTER_HINT
        button.pressed.connect(func() -> void:
            _emit_dealing_answer(dealing, {"answer": HudDealingsVocab.ANSWER_COUNTER,
                "terms": counter_terms}))
    sheet.add_child(button)

func _build_term_check(text: String, on: bool, on_toggle: Callable) -> CheckBox:
    var box := CheckBox.new()
    box.text = text
    box.focus_mode = Control.FOCUS_NONE
    box.button_pressed = on
    HudStyle.apply_checkbox(box)
    box.toggled.connect(func(pressed: bool) -> void:
        on_toggle.call(pressed)
        rerender())
    return box

# ---- THE PEOPLES TAB'S TREATY ACTIONS AND THE TREATY SHEET (C2) -----------------------------------------

## What the Peoples tab's diplomacy block reads and presses: the player's policy row (the hospitality
## overrides) and one Callable per action.
func _peoples_diplomacy(mode: String = "") -> Dictionary:
    if mode == "":
        mode = PeoplesDiplomacy.MODE_READ_ONLY if _band_labor.has_tribe() else PeoplesDiplomacy.MODE_NO_TRIBE
    return {
        "mode": mode,
        "policy": _faction_policy(),
        # The treaty proposals waiting on this band's answer, shown above the treaties in force.
        "dealing_actions": _dealing_actions(),
        "actions": {
            HudDealingsVocab.PEOPLE_ACTION_PROPOSE: Callable(self, "_on_people_propose_pressed"),
            HudDealingsVocab.PEOPLE_ACTION_OFFER_PEACE: Callable(self, "_on_people_offer_peace_pressed"),
            HudDealingsVocab.PEOPLE_ACTION_END: Callable(self, "_on_people_end_treaty_pressed"),
            HudDealingsVocab.PEOPLE_ACTION_HOSPITALITY: Callable(self, "_on_people_hospitality_pressed"),
            HudDealingsVocab.PEOPLE_ACTION_PLACES: Callable(self, "_on_people_places_pressed"),
        },
        # The `Trade` link on each row (rides this bundle rather than a fifth parameter on every builder).
        HudConnectionsVocab.TRADE_PRESS_KEY: Callable(self, "_on_trade_link_pressed"),
    }

## **ENDING A TREATY IS A BREACH, so it confirms** -- and the prompt says what the breach costs.
func _on_people_end_treaty_pressed(faction: int) -> void:
    _confirm_destructive(HudDealingsVocab.TREATY_END_CONFIRM_FORMAT % FactionMark.faction_name(faction),
        HudDealingsVocab.TREATY_END_CONFIRM_OK,
        func() -> void:
            diplomacy_command_requested.emit({
                "command": HudDealingsVocab.COMMAND_END_TREATY,
                "faction": HudConst.PLAYER_FACTION_ID,
                "other_faction": faction,
                "people_label": FactionMark.faction_name(faction),
            }))

## The per-people hospitality toggle. `open` is the state the press asks for. **Closing to a people whose
## treaty holds hospitality ends that treaty**, so it confirms with the same breach warning; every other
## flip fires on the press.
func _on_people_hospitality_pressed(faction: int, open: bool) -> void:
    var treaty := _band_labor.treaty_with(faction)
    var holds_open := not treaty.is_empty() \
        and bool(Dictionary(treaty.get("terms", {})).get("hospitality", false))
    if not open and holds_open:
        _confirm_destructive(HudDealingsVocab.HOSPITALITY_BREACH_CONFIRM_FORMAT % FactionMark.faction_name(faction),
            HudDealingsVocab.HOSPITALITY_BREACH_CONFIRM_OK,
            func() -> void: _emit_people_hospitality(faction, open))
        return
    _emit_people_hospitality(faction, open)

func _emit_people_hospitality(faction: int, open: bool) -> void:
    diplomacy_command_requested.emit({
        "command": HudDealingsVocab.COMMAND_SET_HOSPITALITY,
        "faction": HudConst.PLAYER_FACTION_ID,
        "open": open,
        "other_faction": faction,
        "people_label": FactionMark.faction_name(faction),
    })

func _on_people_propose_pressed(faction: int) -> void:
    _open_treaty_sheet(faction)

## **OPEN THE TREATY SHEET.** From a band's page it opens on that band; from a tribe or city page on the member that can reach
## the people best (`_sender_for_people`), and the page stays the tribe's while the sheet is open. A verb sheet of its own mission,
## off the action bar (the answer sheet's shape).
func _open_treaty_sheet(faction: int, band_id: int = HudConst.NO_BAND_ID) -> void:
    var members := _group_members()
    if band_id == HudConst.NO_BAND_ID:
        band_id = _sender_for_people(faction, members) if not members.is_empty() else _connections_block_band_id
    var band := _band_labor.player_band_by_band_id(band_id)
    if band.is_empty():
        return
    var terms: Dictionary = {"road_rights": false, "hospitality": false, "bundles": []}
    if _treaty_people == faction and not _treaty_draft.is_empty():
        terms["road_rights"] = bool(_treaty_draft.get("road_rights", false))
        terms["hospitality"] = bool(_treaty_draft.get("hospitality", false))
    _reset_verb_state()
    _targeting.disarm_verb_picks()
    band_verb_opened.emit(HudDealingsVocab.COMPOSE_MISSION_TREATY)
    _compose.open_verb(HudDealingsVocab.COMPOSE_MISSION_TREATY,
        int(band.get("entity", ComposeState.NO_BAND_ENTITY)), band_id, SourceForecast.band_tile(band))
    _treaty_people = faction
    _treaty_draft = terms
    _seat_sheet_band(band)
    rerender()

## **PUT A SHEET'S SENDING BAND ON THE MAP'S SELECTION** -- the drawer mounts a verb's sheet for the band it is selecting. A band's page
## also makes the band the page's subject; a tribe or city page keeps its own page and only seats the selection.
func _seat_sheet_band(band: Dictionary) -> void:
    if _group_members().is_empty():
        _select_band_on_map(band)
        return
    var entity := int(band.get("entity", -1))
    var x := int(band.get("current_x", -1))
    var y := int(band.get("current_y", -1))
    if x >= 0 and y >= 0:
        # The map answers a jump to an unselected hex as a click: it selects whoever stands first there.
        _seating_sheet = true
        emit_signal("alert_focus_requested", x, y)
        _seating_sheet = false
    if not _selectioncard.find_roster_unit(entity).is_empty():
        _selectioncard.select_roster_occupant("unit", entity)
        emit_signal("roster_occupant_selected", "unit", entity)
    else:
        _selectioncard.select_unlisted_band(band)

## **WHO SENDS FOR THE WHOLE PEOPLE** -- ONE answer for the demand, the treaty and the peace: a member with a standing road to a band
## of `people` (the road beats a nearer band); else the nearest member that knows them AND has a free hand (`orderable_hands`, the
## sim's own test for sending anyone); else the nearest that knows them, which only yields the true greyed reason; else the first.
## "Knows them" is a tie naming a band of theirs, and a tie's last-seen hex is where they are.
func _sender_for_people(people: int, members: Array) -> int:
    var free := HudConst.NO_BAND_ID
    var free_distance := -1
    var knowing := HudConst.NO_BAND_ID
    var knowing_distance := -1
    for band_variant in members:
        var band: Dictionary = band_variant
        var id := int(band.get("band_id", HudConst.NO_BAND_ID))
        if not _links_to_people(id, people).is_empty():
            return id
        var distance := _distance_to_people(band, people)
        if distance < 0:
            continue
        if _band_labor.orderable_hands(band) > 0 and (free_distance < 0 or distance < free_distance):
            free = id
            free_distance = distance
        if knowing_distance < 0 or distance < knowing_distance:
            knowing = id
            knowing_distance = distance
    if free != HudConst.NO_BAND_ID:
        return free
    if knowing != HudConst.NO_BAND_ID or members.is_empty():
        return knowing
    return int((members[0] as Dictionary).get("band_id", HudConst.NO_BAND_ID))

## How far `band` is from the nearest place it last saw a band of `people`, or -1 when it has never met them.
func _distance_to_people(band: Dictionary, people: int) -> int:
    var here := SourceForecast.band_tile(band)
    var best := -1
    for tie_variant in _band_labor.connections_for_band(int(band.get("band_id", HudConst.NO_BAND_ID))):
        var tie: Dictionary = tie_variant
        if int(tie.get("subject_faction", HudConst.NO_FACTION_ID)) != people:
            continue
        var distance := SourceForecast.hex_distance_wrapped(here.x, here.y, int(tie.get("last_seen_x", here.x)),
            int(tie.get("last_seen_y", here.y)), _band_labor.grid_width(), _band_labor.wrap_horizontal())
        if best < 0 or distance < best:
            best = distance
    return best

## **WHERE A SEND GOES FROM `band_id`**: `{by_road, target, label}`. Over a standing road the target is the road's other end;
## otherwise the band of `people` that works `source` (when the wire names it), else the known band of theirs nearest the sender.
func _send_route(band_id: int, people: int, source: Dictionary) -> Dictionary:
    var by_road := false
    var target := HudConst.NO_BAND_ID
    var links := _links_to_people(band_id, people)
    if not links.is_empty():
        by_road = true
        target = int((links[0] as Dictionary).get("other_band", HudConst.NO_BAND_ID))
    else:
        if not source.is_empty():
            target = _working_band_of(people, source)
        if target == HudConst.NO_BAND_ID:
            target = _nearest_band_of(people, SourceForecast.band_tile(_band_labor.player_band_by_band_id(band_id)))
    return {"by_road": by_road, "target": target, "label": _warn_band_label(target) if target != HudConst.NO_BAND_ID else ""}

## The known band of `people` nearest `from` (the first by id where none has a known hex).
func _nearest_band_of(people: int, from: Vector2i) -> int:
    var best := HudConst.NO_BAND_ID
    var best_distance := -1
    for known_variant in _band_labor.known_bands_of_people(people):
        var id := int((known_variant as Dictionary)["band_id"])
        var at := _known_band_tile(id)
        var distance := -1
        if at.x >= 0 and from.x >= 0:
            distance = SourceForecast.hex_distance_wrapped(from.x, from.y, at.x, at.y,
                _band_labor.grid_width(), _band_labor.wrap_horizontal())
        if best == HudConst.NO_BAND_ID or (distance >= 0 and (best_distance < 0 or distance < best_distance)):
            best = id
            best_distance = distance
    return best

## Where a band of another people is: its live hex, else where it was last seen, else (-1, -1).
func _known_band_tile(band_id: int) -> Vector2i:
    var live := SourceForecast.band_tile(_band_labor.foreign_band(band_id))
    if live.x >= 0:
        return live
    var tie := _band_labor.freshest_tie_to(band_id)
    if tie.is_empty():
        return Vector2i(-1, -1)
    return Vector2i(int(tie.get("last_seen_x", -1)), int(tie.get("last_seen_y", -1)))

## The published standing links from `band_id` to a band of the sheet's people.
func _treaty_links(band_id: int) -> Array:
    return _links_to_people(band_id, _treaty_people)

func _links_to_people(band_id: int, people: int) -> Array:
    var links: Array = []
    for link_variant in _band_labor.standing_links_for_band(band_id):
        if int((link_variant as Dictionary).get("other_faction", HudConst.NO_FACTION_ID)) == people:
            links.append(link_variant)
    return links

## The draft's terms in the shape `Main.format_propose_treaty` reads.
func _treaty_terms_payload() -> Dictionary:
    return {
        "road_rights": bool(_treaty_draft.get("road_rights", false)),
        "hospitality": bool(_treaty_draft.get("hospitality", false)),
        "bundles": _bundles_payload(Array(_treaty_draft.get("bundles", []))),
    }

## Draft bundles as the wire's rows plus their words for the receipt. A bundle with nothing carried is
## not sent (`_bundles_need_a_shipment` greys the send before it can matter).
func _bundles_payload(bundles: Array) -> Array:
    var rows: Array = []
    for bundle_variant in bundles:
        var bundle: Dictionary = bundle_variant
        if HudDealingsVocab.leg_is_empty(Dictionary(bundle.get("give", {}))):
            continue
        rows.append({
            "give_rows": HudDealingsVocab.leg_rows(Dictionary(bundle.get("give", {}))),
            "ask_rows": HudDealingsVocab.leg_rows(Dictionary(bundle.get("ask", {}))),
            "give_text": HudDealingsVocab.leg_text(Dictionary(bundle.get("give", {}))),
            "ask_text": HudDealingsVocab.leg_text(Dictionary(bundle.get("ask", {}))),
        })
    return rows

## A bundle must send something (an empty one would be covered by any cargo, however many times over), so
## one with an empty carries-side greys the send.
func _bundles_need_a_shipment(bundles: Array) -> bool:
    for bundle_variant in bundles:
        if HudDealingsVocab.leg_is_empty(Dictionary((bundle_variant as Dictionary).get("give", {}))):
            return true
    return false

## **THE TREATY SHEET**: tick road rights / hospitality, add agreed trade, send. Who sends, where and by what route is never asked: the
## sender is `_sender_for_people`'s answer (the sheet is opened on it), the route a standing road else one envoy, and the send's hover
## says who goes. Only the reason the send is greyed shows on screen. Never computes a link.
func _fill_treaty_sheet(sheet: VBoxContainer, band: Dictionary, _idle: int) -> void:
    var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
    var people := FactionMark.faction_name(_treaty_people)
    sheet.add_child(HudWidgets.alloc_section_label(HudDealingsVocab.TREATY_TERMS_SECTION))
    sheet.add_child(_build_term_check(HudDealingsVocab.SHEET_TREATY_ROAD,
        bool(_treaty_draft.get("road_rights", false)),
        func(on: bool) -> void: _treaty_draft["road_rights"] = on))
    sheet.add_child(_build_term_check(HudDealingsVocab.SHEET_TREATY_HOSPITALITY,
        bool(_treaty_draft.get("hospitality", false)),
        func(on: bool) -> void: _treaty_draft["hospitality"] = on))
    var bundles: Array = _treaty_draft["bundles"]
    _mount_bundle_editor(sheet, bundles, band)

    var route := _send_route(band_id, _treaty_people, {})
    var by_road := bool(route["by_road"])
    var picked := int(route["target"])
    var workers := 0 if by_road else HudWarnVocab.ENVOY_PARTY
    var terms := _treaty_terms_payload()
    var empty: bool = not bool(terms["road_rights"]) and not bool(terms["hospitality"]) \
        and Array(terms["bundles"]).is_empty()
    var reason := ""
    if empty:
        reason = HudDealingsVocab.TREATY_NEEDS_TERMS
    elif _bundles_need_a_shipment(bundles):
        reason = HudDealingsVocab.TREATY_BUNDLE_NEEDS_SENT
    elif picked == HudConst.NO_BAND_ID:
        reason = HudDealingsVocab.TREATY_ENVOY_NO_TARGET
    elif not by_road and _band_labor.orderable_hands(band) <= 0:
        reason = HudDealingsVocab.TREATY_ENVOY_NO_WORKERS
    var send := Button.new()
    send.text = HudDealingsVocab.TREATY_PROPOSE_BUTTON
    send.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    send.set_meta(HudDealingsVocab.TREATY_SEND_META, true)
    if reason != "":
        send.disabled = true
        send.tooltip_text = reason
        HudStyle.apply_button(send, "ghost")
        sheet.add_child(_warn_hint(reason))
    else:
        send.tooltip_text = _send_tip(band, by_road)
        HudStyle.apply_button(send, HudComposeVocab.VERB_SEND_STYLE)
        send.pressed.connect(func() -> void:
            diplomacy_command_requested.emit({
                "command": HudDealingsVocab.COMMAND_PROPOSE_TREATY if by_road \
                    else HudDealingsVocab.COMMAND_SEND_ENVOY,
                "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
                "band_id": band_id,
                "party_workers": workers,
                "destination_band_id": picked,
                "destination_label": String(route["label"]) if String(route["label"]) != "" else people,
                "people_label": people,
                "terms": terms,
            })
            close_verb_form())
    sheet.add_child(send)

## The send's hover: who goes and how, then what the answer may be. A tribe or city sends in its own name; a band with none in its own.
func _send_tip(band: Dictionary, by_road: bool) -> String:
    var governed: bool = String(band.get(HudTribeVocab.KEY_TRIBE_NAME, "")) != "" \
        or (TribeRoster.is_ward(band) and String(band.get(HudTribeVocab.KEY_CITY_NAME, "")) != "")
    var who := _government_name(band) if governed else HudFormat.band_name(band)
    return (HudWarnVocab.TIP_SEND_ROAD_FORMAT if by_road else HudWarnVocab.TIP_SEND_ENVOY_FORMAT) % who

# ---- warn off a source (#844): the demand, pay-to-stay and peace sheets ------------------------------------

## Open one of the three sheets on a band of ours. `sheet` is `HudWarnVocab.SHEET_*`; `source` the wire source
## (`{}` for peace); `band_id` the sending band, or NO_BAND_ID for the default (one with a standing road to a band
## of theirs, else the band nearest the source); `dealing_id` the answer a counter replies to (0 for none).
func open_warn_sheet(sheet: String, people: int, source: Dictionary, band_id: int = HudConst.NO_BAND_ID,
        dealing_id: int = 0, herd_label: String = "") -> void:
    var bands := _band_labor.current_player_bands()
    if bands.is_empty():
        return
    _reset_verb_state()
    _targeting.disarm_verb_picks()
    var band := _begin_warn(sheet, people, source, band_id, dealing_id, herd_label)
    if band.is_empty():
        return
    band_verb_opened.emit(HudWarnVocab.COMPOSE_MISSION_WARN)
    _compose.open_verb(HudWarnVocab.COMPOSE_MISSION_WARN,
        int(band.get("entity", ComposeState.NO_BAND_ENTITY)), _warn_band, SourceForecast.band_tile(band))
    _seat_sheet_band(band)
    rerender()

## Set the warn draft: the sheet, the people, the source, the sending band (the default when none is named: one with
## a standing road to a band of theirs, else the band nearest the source) and the stay turns. Answers the band, `{}` when none.
func _begin_warn(sheet: String, people: int, source: Dictionary, band_id: int, dealing_id: int, herd_label: String) -> Dictionary:
    var bands := _band_labor.current_player_bands()
    _warn_sheet = sheet
    _warn_people = people
    _warn_source = source
    _warn_dealing_id = dealing_id
    _warn_source_words = HudWarnVocab.source_words(source, herd_label) if not source.is_empty() else ""
    var members := _group_members()
    if members.is_empty() and (_warn_form_host or source.is_empty()):
        members = _warn_senders(bands)
    _warn_band = band_id if band_id != HudConst.NO_BAND_ID \
        else (_sender_for_people(people, members) if not members.is_empty() and (source.is_empty() or _warn_form_host) \
            else _default_warn_band(bands, people, source))
    var dealing := _band_labor.dealing_by_id(dealing_id)
    _warn_turns = int(dealing.get("stay_turns", 0)) if not dealing.is_empty() else 0
    _warn_their_leg = HudDealingsVocab.leg_from_goods(Dictionary(dealing.get("pay_goods", {}))) \
        if String(dealing.get("kind", "")) == HudWarnVocab.KIND_STAY_OFFER else {}
    if _warn_turns <= 0:
        _warn_turns = _band_labor.warn_off().stay_default_turns()
    return _band_labor.player_band_by_band_id(_warn_band)

## Make this controller the form host of the "Shared sites" panel (see `_warn_form_host`).
func become_warn_form_host() -> void:
    _warn_form_host = true

## The bands that can send for the people: ours that are not on an errand.
func _warn_senders(bands: Array) -> Array:
    var out: Array = []
    for band in bands:
        if band is Dictionary and not bool((band as Dictionary).get("is_expedition", false)):
            out.append(band)
    return out

## **TELL THEM TO LEAVE, AT ONCE** (the panel's button): who would carry it and whether it can go. `{band, target, by_road, reason,
## government}`: `reason` is the true reason nobody can go ("" when someone can), `government` the name our tribe or city's own
## page carries. The sender is the member with a standing road to them (no envoy), else the nearest band that knows them
## (an envoy of one); never the player's choice.
func demand_plan(people: int, source: Dictionary) -> Dictionary:
    var band := _begin_warn(HudWarnVocab.SHEET_DEMAND, people, source, HudConst.NO_BAND_ID, 0, "")
    if band.is_empty():
        return {"band": {}, "target": HudConst.NO_BAND_ID, "by_road": false, "reason": HudWarnVocab.NO_BAND_TO_SEND, "government": ""}
    var route := _warn_route(int(band.get("band_id", HudConst.NO_BAND_ID)))
    var by_road := bool(route["by_road"])
    var reason := ""
    if int(route["target"]) == HudConst.NO_BAND_ID:
        reason = HudWarnVocab.NO_BAND_OF_THEIRS
    elif not by_road and _band_labor.orderable_hands(band) <= 0:
        reason = HudDealingsVocab.TREATY_ENVOY_NO_WORKERS
    return {"band": band, "target": int(route["target"]), "by_road": by_road, "reason": reason, "government": _government_name(band)}

## Send the demand `demand_plan` describes. False when nobody can go.
func send_demand_now(people: int, source: Dictionary) -> bool:
    var plan := demand_plan(people, source)
    if String(plan["reason"]) != "":
        return false
    _send_warn(plan["band"], int(plan["target"]), 0 if bool(plan["by_road"]) else HudWarnVocab.ENVOY_PARTY, [],
        FactionMark.faction_name(people))
    _end_warn_send()
    return true

## What a band's tribe or city page is titled: the city's name for a ward, else the tribe's.
func _government_name(band: Dictionary) -> String:
    var city_name := String(band.get(HudTribeVocab.KEY_CITY_NAME, ""))
    if TribeRoster.is_ward(band) and city_name != "":
        return city_name
    return HudTribeVocab.TITLE_FORMAT % String(band.get(HudTribeVocab.KEY_TRIBE_NAME, ""))

## The panel's form: which sheet (`HudWarnVocab.SHEET_*`), for whom, about what. The draft survives a call that names the same
## sheet, people, source and dealing, so a refresh keeps the goods and the party count; any other call starts a fresh draft.
## Nothing on the map or in the dock is touched.
func set_warn_form(sheet: String, people: int, source: Dictionary, dealing_id: int = 0,
        paid_by: int = HudConst.NO_BAND_ID) -> void:
    if sheet == _warn_sheet and people == _warn_people and dealing_id == _warn_dealing_id \
            and WarnOffState.same_source(source, _warn_source) \
            and not _band_labor.player_band_by_band_id(_warn_band).is_empty():
        return
    _reset_verb_state()
    var answered := _band_labor.dealing_by_id(dealing_id)
    var band_id := int(answered.get("receiver_band", HudConst.NO_BAND_ID)) if not answered.is_empty() else paid_by
    _begin_warn(sheet, people, source, band_id, dealing_id, "")

## The form in its three parts (`WarnPlacesPanel.FORM_*`: what is asked, the goods, the send), because the panel scrolls the
## goods alone. `{}` when it has no band to send from. Built against the live bands every time.
func build_warn_form() -> Dictionary:
    var band := _band_labor.player_band_by_band_id(_warn_band)
    if band.is_empty() or _warn_sheet == "":
        return {}
    return _build_warn_panel_form(band, _band_labor.orderable_hands(band))

func clear_warn_form() -> void:
    _reset_verb_state()

## The send's own end: a form host starts a fresh draft and tells the panel; the dock closes its sheet.
func _end_warn_send() -> void:
    if _warn_form_host:
        _reset_verb_state()
        warn_form_sent.emit()
        return
    close_verb_form()

## The sending band picked on the sheet.
func _pick_warn_band(band_id: int) -> void:
    if _warn_form_host:
        _warn_band = band_id
        rerender()
        return
    # Opening the sheet on another band starts a fresh draft; the goods already picked are the player's, and each good is held to
    # what the new payer actually has when the sheet is drawn.
    var food := _trade_food
    var fodder := _trade_fodder
    var materials := _trade_materials.duplicate()
    open_warn_sheet(_warn_sheet, _warn_people, _warn_source, band_id, 0, "")
    _trade_food = food
    _trade_fodder = fodder
    _trade_materials = materials
    rerender()

## The sheet's default sending band: one with a published standing road to a band of `people`, else the nearest to the source.
func _default_warn_band(bands: Array, people: int, source: Dictionary) -> int:
    var best := HudConst.NO_BAND_ID
    var best_distance := -1
    for band_variant in bands:
        var band: Dictionary = band_variant
        var id := int(band.get("band_id", HudConst.NO_BAND_ID))
        _warn_people = people
        _treaty_people = people
        if not _treaty_links(id).is_empty():
            _treaty_people = HudConst.NO_FACTION_ID
            return id
        var tile := SourceForecast.band_tile(band)
        var at := Vector2i(int(source.get("x", tile.x)), int(source.get("y", tile.y)))
        var distance := SourceForecast.hex_distance_wrapped(tile.x, tile.y, at.x, at.y,
            _band_labor.grid_width(), _band_labor.wrap_horizontal())
        if best_distance < 0 or distance < best_distance:
            best = id
            best_distance = distance
    _treaty_people = HudConst.NO_FACTION_ID
    return best

func _warn_title() -> String:
    var people := FactionMark.faction_name(_warn_people)
    match _warn_sheet:
        HudWarnVocab.SHEET_PEACE:
            return HudWarnVocab.TITLE_PEACE_FORMAT % people
    return HudWarnVocab.TITLE_STAY_FORMAT % people

## **THE PEACE SHEET'S BODY** (the dock's): `Paid by` (only with more than one band that could pay), the optional goods, the send.
## Goods come from ONE band's stores and ride only with an envoy (the sim refuses goods on the road), so: no goods and a road goes by
## road, any goods go with an envoy. The envoy party is never asked: the fewest people who can carry what was picked (at least one,
## at most the band's free hands), and each good's `+` stops at what those free hands could carry together. The demand, pay-to-stay
## and counter forms are the "Shared sites" panel's own (`_build_warn_panel_form`).
func _fill_warn_sheet(sheet: VBoxContainer, band: Dictionary, _idle: int) -> void:
    var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
    var people := FactionMark.faction_name(_warn_people)
    if _warn_senders(_band_labor.current_player_bands()).size() > 1:
        sheet.add_child(_build_paid_by_row(band_id, _pick_warn_band))
    var route := _warn_route(band_id)
    var hands := _band_labor.orderable_hands(band)
    var rows: Array = []
    if hands > 0:
        rows = _mount_cargo_picker(sheet, band, HudWarnVocab.SECTION_GIVE, false)
    else:
        sheet.add_child(HudWidgets.alloc_section_label(HudWarnVocab.SECTION_GIVE))
        sheet.add_child(_warn_hint(HudWarnVocab.NO_HANDS_FOR_GOODS))
    var lines := _trade_manifest_lines(rows)
    var by_road: bool = bool(route["by_road"]) and lines.is_empty()
    var workers := 0 if by_road else peace_party_for(band, rows)
    var target := int(route["target"])
    var reason := ""
    if target == HudConst.NO_BAND_ID:
        reason = HudWarnVocab.NO_BAND_OF_THEIRS
    elif not by_road and hands <= 0:
        reason = HudDealingsVocab.TREATY_ENVOY_NO_WORKERS
    var send := Button.new()
    send.text = HudWarnVocab.BUTTON_PEACE
    send.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    send.set_meta(HudDealingsVocab.TREATY_SEND_META, true)
    if reason != "":
        send.disabled = true
        send.tooltip_text = reason
        HudStyle.apply_button(send, "ghost")
        sheet.add_child(_warn_hint(reason))
    else:
        send.tooltip_text = _send_tip(band, by_road)
        HudStyle.apply_button(send, HudComposeVocab.VERB_SEND_STYLE)
        send.pressed.connect(func() -> void:
            _send_warn(band, target, workers, lines, people)
            _end_warn_send())
    sheet.add_child(send)

## The envoy party a peace offer needs: the fewest people who can carry the goods picked (the sim's launch gate, `check_cargo`,
## refuses a shipment heavier than `workers x carry_per_worker`; the walk's rations are drawn apart from the pack and are not in
## that test), never fewer than one and never more than the band's free hands.
func peace_party_for(band: Dictionary, rows: Array) -> int:
    var per_worker := float(band.get("carry_per_worker", 0.0))
    var needed := HudConst.WORKER_STEP
    if per_worker > 0.0:
        needed = maxi(needed, int(ceil(_trade_manifest_mass(band, rows) / per_worker - CARGO_RESIDUE_EPSILON)))
    return clampi(needed, HudConst.WORKER_STEP, maxi(_band_labor.orderable_hands(band), HudConst.WORKER_STEP))

## How the warn form's message travels: `{by_road, target, label}` (`_send_route` for the sheet's people and source).
func _warn_route(band_id: int) -> Dictionary:
    return _send_route(band_id, _warn_people, _warn_source)

## **THE `Paid by` PICKER**: a drop-down of our bands, the paying (and sending) one selected; `on_pick` takes the chosen `band_id`. The
## "Shared sites" panel's forms and the peace sheet use this one control, and only where more than one band could pay.
func _build_paid_by_row(band_id: int, on_pick: Callable) -> HBoxContainer:
    var bands := _band_labor.current_player_bands()
    var from := OptionButton.new()
    from.name = "WarnPaidByPicker"
    HudStyle.apply_option_button(from)
    from.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    var at := 0
    for index in bands.size():
        var each: Dictionary = bands[index]
        from.add_item(HudFormat.band_name(each))
        from.set_item_metadata(index, int(each.get("band_id", HudConst.NO_BAND_ID)))
        if int(each.get("band_id", HudConst.NO_BAND_ID)) == band_id:
            at = index
    from.select(at)
    from.item_selected.connect(func(index: int) -> void:
        on_pick.call(int(from.get_item_metadata(index))))
    return _form_row(HudWarnVocab.FORM_PAID_BY, "", from)

## **THE PANEL'S FORM** (pay to stay, counter), at the panel's own text size: a `Paid by` picker where more than one band
## could pay, the turns, the goods and the send. The sender is never shown: a road when one is kept, else an envoy of one.
## Prose rides hovers; only a reason the send is greyed stays on screen. Countering a DEMAND is paid by us from our stores (the cargo
## picker, with no pack meter); countering a STAY OFFER keeps THEIR payer (`counter_stay` in the sim), so the goods are theirs to
## name (the leg editor, no ceiling) and the send reads "Ask for this".
## Three parts, never one box: the panel keeps the first and last in view and scrolls the goods.
func _build_warn_panel_form(band: Dictionary, idle: int) -> Dictionary:
    var theme := Theme.new()
    theme.default_font_size = HudWarnVocab.FORM_FONT_SIZE
    var head := HudWidgets.make_zone_block()
    var goods := HudWidgets.make_zone_block()
    var foot := HudWidgets.make_zone_block()
    for part: VBoxContainer in [head, goods, foot]:
        part.theme = theme
    var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
    var people := FactionMark.faction_name(_warn_people)
    var answered := _band_labor.dealing_by_id(_warn_dealing_id) if _warn_dealing_id != 0 else {}
    var is_answer := not answered.is_empty()
    var they_pay := is_answer and String(answered.get("kind", "")) == HudWarnVocab.KIND_STAY_OFFER
    var stays := _warn_sheet == HudWarnVocab.SHEET_STAY
    var senders := _warn_senders(_band_labor.current_player_bands())
    if not is_answer and senders.size() > 1:
        head.add_child(_build_paid_by_row(band_id, _pick_warn_band))
    var workers := 0
    var target := HudConst.NO_BAND_ID
    var by_road := false
    if not is_answer:
        var route := _warn_route(band_id)
        by_road = bool(route["by_road"])
        target = int(route["target"])
        workers = 0 if by_road else HudWarnVocab.ENVOY_PARTY
    var rows: Array = []
    var lines: Array = []
    if stays:
        var turns := HudWidgets.build_party_stepper_row(_warn_turns, _warn_turns + HudWarnVocab.TURNS_STEP,
            func(n: int) -> void:
                _warn_turns = maxi(HudWarnVocab.TURNS_MIN, n)
                rerender(),
            HudWarnVocab.TURNS_LABEL, "", HudWarnVocab.STAY_HINT)
        turns.name = "WarnTurnsRow"
        head.add_child(turns)
        if they_pay:
            var heading := Label.new()
            heading.name = "WarnTheyPay"
            heading.text = HudWarnVocab.FORM_THEY_PAY
            head.add_child(heading)
            _mount_leg_editor(goods, _warn_their_leg, band, HudDealingsVocab.SHEET_LEG_EMPTY)
            lines = HudDealingsVocab.leg_rows(_warn_their_leg)
        else:
            # Nobody packs these goods now: they walk only once the offer is taken. What the band could carry still
            # caps each good, and a greyed `+` says so.
            rows = _mount_cargo_picker(head, band, HudWarnVocab.SECTION_PAY, false, goods)
            lines = _trade_manifest_lines(rows)
    var reason := ""
    if not is_answer and target == HudConst.NO_BAND_ID:
        reason = HudWarnVocab.NO_BAND_OF_THEIRS
    elif stays and lines.is_empty():
        reason = HudWarnVocab.NEEDS_GOODS
    elif not is_answer and not by_road and idle <= 0:
        reason = HudDealingsVocab.TREATY_ENVOY_NO_WORKERS
    var send := Button.new()
    send.name = "WarnSend"
    if they_pay:
        send.text = HudWarnVocab.BUTTON_ASK
    else:
        send.text = HudWarnVocab.BUTTON_COUNTER if is_answer else HudWarnVocab.BUTTON_STAY
    send.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    send.set_meta(HudDealingsVocab.TREATY_SEND_META, true)
    if reason != "":
        send.disabled = true
        send.tooltip_text = reason
        HudStyle.apply_button(send, "ghost")
        foot.add_child(_warn_hint(reason))
    else:
        send.tooltip_text = HudWarnVocab.STAY_SEND_TIP
        HudStyle.apply_button(send, HudComposeVocab.VERB_SEND_STYLE)
        send.pressed.connect(func() -> void:
            _send_warn(band, target, workers, lines, people)
            _end_warn_send())
    HudWidgets.draw_as_picture(send, HudWarnVocab.MARK_PAY)
    var row := HBoxContainer.new()
    row.name = "WarnFootRow"
    row.add_theme_constant_override("separation", HudWarnVocab.ACTION_SEPARATION)
    row.add_child(send)
    foot.add_child(row)
    for part: VBoxContainer in [head, goods, foot]:
        _one_form_size(part)
    return {WarnPlacesPanel.FORM_HEAD: head, WarnPlacesPanel.FORM_GOODS: goods, WarnPlacesPanel.FORM_FOOT: foot,
        WarnPlacesPanel.FORM_ROW: row}

## The cargo picker and the stepper rows carry their own small sizes; the panel's form is one size throughout.
func _one_form_size(root: Node) -> void:
    for node in root.find_children("*", "Control", true, false):
        if node is Label or node is Button or node is LineEdit:
            if (node as Control).has_theme_font_size_override("font_size"):
                (node as Control).add_theme_font_size_override("font_size", HudWarnVocab.FORM_FONT_SIZE)

## A form row: the key on the left (its hover the row's prose), the control on the right.
func _form_row(key_text: String, tip: String, control: Control) -> HBoxContainer:
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", HudWorkVocab.WORKER_STEPPER_SEPARATION)
    var key := Label.new()
    key.text = key_text
    key.add_theme_color_override("font_color", HudStyle.INK)
    if tip != "":
        HudWidgets.set_label_tooltip(key, tip)
    row.add_child(key)
    row.add_child(control)
    return row

## A band of theirs by the client's name for it, else the words the peace sheet uses.
func _warn_band_label(band_id: int) -> String:
    var label := _band_labor.host_label_for_id(band_id)
    return label if label != "" else HudDealingsVocab.WHO_UNKNOWN_BAND

## The band of `people` that works `source`, when the wire names it (`foreign_workings.band` > 0).
func _working_band_of(people: int, source: Dictionary) -> int:
    for row in _band_labor.warn_off().workings_on(source):
        if int(row.get("faction", -1)) == people and int(row.get("band", 0)) > 0:
            return int(row["band"])
    return HudConst.NO_BAND_ID

func _send_warn(band: Dictionary, target: int, workers: int, lines: Array, people: String) -> void:
    var faction := int(band.get("faction", HudConst.PLAYER_FACTION_ID))
    if _warn_dealing_id != 0:
        # A pay-to-stay counter: the answer to the dealing, naming turns and goods.
        diplomacy_command_requested.emit({"command": HudDealingsVocab.COMMAND_ANSWER_DEALING,
            "faction": faction, "dealing_id": _warn_dealing_id, "answer": HudDealingsVocab.ANSWER_COUNTER,
            "turns": _warn_turns, "pay": lines})
        return
    var payload := {"faction": faction, "band_id": int(band.get("band_id", HudConst.NO_BAND_ID)),
        "dest_band": target, "envoy": workers, "people": people, "source": _warn_source,
        "source_words": _warn_source_words}
    match _warn_sheet:
        HudWarnVocab.SHEET_DEMAND:
            payload["command"] = HudWarnVocab.COMMAND_DEMAND_LEAVE
        HudWarnVocab.SHEET_PEACE:
            payload["command"] = HudWarnVocab.COMMAND_PROPOSE_PEACE
            payload["give"] = lines
        _:
            payload["command"] = HudWarnVocab.COMMAND_OFFER_STAY
            payload["turns"] = _warn_turns
            payload["pay"] = lines
    diplomacy_command_requested.emit(payload)

## The panel's own confirm, for a caller outside (the tile card's Send soldiers under a contract, the gate).
func confirm_action(body: String, ok_text: String, on_confirm: Callable) -> void:
    _confirm_destructive(body, ok_text, on_confirm)

## An amber one-line reason set beside the control it explains.
func _warn_hint(text: String) -> Label:
    var label := HudWidgets.alloc_hint_label(text)
    label.add_theme_color_override("font_color", HudStyle.WARN)
    return label

## **THE AGREED-TRADE EDITOR**, shared by the treaty sheet and a treaty counter: one block per bundle with
## its two goods lists (what a shipment carries, what the receiver pays back -- viewpoint-free: a treaty
## binds both peoples) and a `Remove`, then `Add agreed trade`. Both legs are NAMED, not drawn: a standing
## exchange moves no goods until a shipment is made, so neither is bounded by a pack.
func _mount_bundle_editor(sheet: VBoxContainer, bundles: Array, band: Dictionary) -> void:
    sheet.add_child(HudWidgets.alloc_section_label(HudDealingsVocab.TREATY_BUNDLES_SECTION))
    for i in bundles.size():
        var index := i
        var bundle: Dictionary = bundles[i]
        var head := HBoxContainer.new()
        var title := Label.new()
        title.text = HudDealingsVocab.TREATY_BUNDLE_HEAD_FORMAT % (i + 1)
        title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        title.add_theme_color_override("font_color", HudStyle.INK)
        head.add_child(title)
        var remove := Button.new()
        remove.text = HudWorkVocab.INSPECTOR_CLOSE_GLYPH
        remove.focus_mode = Control.FOCUS_NONE
        remove.tooltip_text = HudDealingsVocab.TREATY_REMOVE_BUNDLE_TOOLTIP
        remove.set_meta(HudDealingsVocab.TREATY_BUNDLE_REMOVE_META, index)
        HudStyle.apply_button(remove, "ghost")
        remove.pressed.connect(func() -> void:
            bundles.remove_at(index)
            rerender())
        head.add_child(remove)
        head.set_meta(HudDealingsVocab.TREATY_BUNDLE_META, index)
        sheet.add_child(head)
        sheet.add_child(HudWidgets.alloc_section_label(HudDealingsVocab.TREATY_BUNDLE_SENT_SECTION))
        _mount_leg_editor(sheet, bundle["give"], band, HudDealingsVocab.SHEET_LEG_EMPTY)
        if HudDealingsVocab.leg_is_empty(bundle["give"]):
            sheet.add_child(_warn_hint(HudDealingsVocab.TREATY_BUNDLE_NEEDS_SENT))
        sheet.add_child(HudWidgets.alloc_section_label(HudDealingsVocab.TREATY_BUNDLE_PAID_SECTION))
        _mount_leg_editor(sheet, bundle["ask"], band, HudDealingsVocab.SHEET_LEG_EMPTY)
    if bundles.is_empty():
        sheet.add_child(HudWidgets.alloc_hint_label(HudDealingsVocab.TREATY_BUNDLES_HINT))
    var add := Button.new()
    add.text = HudDealingsVocab.TREATY_ADD_BUNDLE
    add.focus_mode = Control.FOCUS_NONE
    add.tooltip_text = HudDealingsVocab.TREATY_ADD_BUNDLE_TOOLTIP
    add.set_meta(HudDealingsVocab.TREATY_ADD_BUNDLE_META, true)
    HudStyle.apply_button(add, "ghost")
    add.pressed.connect(func() -> void:
        bundles.append({"give": {}, "ask": {}})
        rerender())
    sheet.add_child(add)

## A tied band pre-selected as the Trade sheet's destination — the map's highlighted-band click.
func _set_trade_destination(destination: int) -> void:
    if destination == HudConst.NO_BAND_ID:
        return
    _trade_destination = destination
    rerender()

## The `To` row's `✕`: back to no destination, where the send arms the pick.
func _clear_trade_destination() -> void:
    _trade_destination = HudConst.NO_BAND_ID
    rerender()

## **THE `To` ROW, ALWAYS DRAWN** — `To  Brackwater · 8 tiles NE` with a `✕` that clears it, or
## `To  Pick a band on the map` in WARN ink while nothing is picked. The name is the Peoples tab's
## (`ConnectionsRoster.subject_label`); the distance and bearing are to where the tie last
## SAW them, and the remembered sighting and its walk ride the value's hover
## (`_trade_destination_notes`). Only the picked row carries `READ_ONLY_FIELD_META`, so "is a
## destination set" stays one meta lookup.
func _build_trade_destination_row(band: Dictionary, destination: int, known: Dictionary) -> HBoxContainer:
    if known.is_empty():
        var unset := HBoxContainer.new()
        unset.add_theme_constant_override("separation", HudWorkVocab.WORKER_STEPPER_SEPARATION)
        unset.add_child(HudWidgets.build_field_key(HudComposeVocab.COMPOSE_FIELD_DESTINATION))
        var hint := Label.new()
        hint.text = HudComposeVocab.TRADE_DESTINATION_NONE
        hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        hint.add_theme_color_override("font_color", HudStyle.WARN)
        unset.add_child(hint)
        unset.set_meta(TRADE_DESTINATION_UNSET_META, true)
        return unset
    var label := _band_labor.host_label_for_id(destination)
    var where := _trade_destination_where(band, known)
    var row := HudWidgets.build_read_only_field(HudComposeVocab.COMPOSE_FIELD_DESTINATION,
        label if where == "" else HudComposeVocab.TRADE_DESTINATION_FORMAT % [label, where])
    var value := row.get_child(row.get_child_count() - 1) as Label
    if value != null:
        HudWidgets.set_label_tooltip(value, "\n".join(_trade_destination_notes(band, known)))
    row.add_child(_build_field_clear_button(HudComposeVocab.COMPOSE_DESTINATION_CLEAR_TOOLTIP,
        _clear_trade_destination))
    return row

## `8 tiles NE` — the wrap-aware distance from this band to where the tie last saw the destination,
## and the compass bearing to it; `here` on the band's own tile; `""` where either tile is unknown.
func _trade_destination_where(band: Dictionary, known: Dictionary) -> String:
    var home := SourceForecast.band_tile(band)
    var tile: Vector2i = known.get("tile", Vector2i(-1, -1))
    var x := tile.x
    var y := tile.y
    if home.x < 0 or home.y < 0 or x < 0 or y < 0:
        return ""
    var distance := SourceForecast.hex_distance_wrapped(home.x, home.y, x, y,
        _band_labor.grid_width(), _band_labor.wrap_horizontal())
    if distance <= 0:
        return HudComposeVocab.TRADE_DESTINATION_HERE
    return HudComposeVocab.TRADE_DESTINATION_WHERE_FORMAT % [distance,
        HudComposeVocab.TRADE_DESTINATION_TILE_ONE if distance == 1
            else HudComposeVocab.TRADE_DESTINATION_TILE_MANY,
        SourceForecast.compass_bearing(home.x, home.y, x, y,
            _band_labor.grid_width(), _band_labor.wrap_horizontal())]

## A read-only field row's `✕` (`HudWidgets.FIELD_CLEAR_META`) — the Prey row's and the `To` row's.
func _build_field_clear_button(tooltip: String, on_clear: Callable) -> Button:
    var clear := Button.new()
    clear.text = HudWorkVocab.INSPECTOR_CLOSE_GLYPH
    clear.focus_mode = Control.FOCUS_NONE
    clear.tooltip_text = tooltip
    clear.set_meta(HudWidgets.FIELD_CLEAR_META, true)
    HudStyle.apply_button(clear, "ghost")
    clear.pressed.connect(on_clear)
    return clear

## **THE `Station people` PRESS** (issue #774) — the Peoples roster's link. Opens the station sheet on
## the band's own drawer through the verb machinery the shipment's sheet rides, but with its host
## already fixed (the link is on the host's row), so there is no map pick. A band with nobody free
## opens nothing.
func _on_station_link_pressed(band_id: int, host_id: int) -> void:
    var band := _band_labor.player_band_by_band_id(band_id)
    if band.is_empty() or host_id == HudConst.NO_BAND_ID:
        return
    if _band_labor.orderable_hands(band) <= 0:
        return
    _reset_verb_state()
    _targeting.disarm_verb_picks()
    band_verb_opened.emit(HudComposeVocab.COMPOSE_MISSION_STATION)
    _compose.open_verb(HudComposeVocab.COMPOSE_MISSION_STATION,
        int(band.get("entity", ComposeState.NO_BAND_ENTITY)), band_id, SourceForecast.band_tile(band))
    _station_host = host_id
    _select_band_on_map(band)
    rerender()

## **THE `Trade` PRESS** — the Peoples roster's link. Opens the band's Trade sheet exactly as the action
## bar's Trade verb does (`dispatch_verb`), then hands the row's band to the sheet through the
## pre-selection `choose` the sheet registered on that render: the same seam a map click on a ringed
## band uses, so the `To` row, its `✕` and the live-tie re-resolve are the sheet's own. A band with
## nobody free opens nothing (the link is greyed with its reason, `_build_trade_link`); a parked tie's link is
## live, since the sim accepts any edge the people holds.
func _on_trade_link_pressed(band_id: int, host_id: int) -> void:
    var band := _band_labor.player_band_by_band_id(band_id)
    if band.is_empty() or host_id == HudConst.NO_BAND_ID:
        return
    dispatch_verb(HudComposeVocab.COMPOSE_MISSION_TRADE, band)
    _targeting.choose_preselected({TargetingController.PICK_DESTINATION_KEY: host_id})

## The callable the roster's link calls back through (band id, host band id).
func _station_press() -> Callable:
    return Callable(self, "_on_station_link_pressed")

## The open sheet's host, named as the Peoples tab names it (`HudBandLaborState.host_label_for_id`).
func _station_host_label() -> String:
    return _band_labor.host_label_for_id(_station_host)

## **THE STATION SHEET** (issue #774) — `With` → `People` → what it costs and does → send, minimal on
## purpose: the host is fixed, there is no cargo and no kit to choose (the server defaults it).
##
## ```
## With     Rushford · 3 tiles NE
## People                          [−] 1 [+]
## 1 of 4 free workers · fed from Firbrook's food
## Keeps the tie from fading. Their news reaches you about 2 turns late.
## [ Station them ]
## ```
##
## **THE LAG IS THE REMEMBERED POSITION'S WALK.** What the party sees reaches home a runner's walk
## late; the client has no clock for that walk, so it prices the one distance it holds — from where the
## tie last saw the host to this band — through `SourceForecast.station_news_delay_turns`, the
## sim's `station_report_delay` (within messenger reach: the same turn). Where the band publishes no move rate that walk is `0` and
## the line says `a walk` rather than inventing a number.
func _fill_station_compose_sheet(sheet: VBoxContainer, band: Dictionary, idle: int) -> void:
    var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
    var known := _band_labor.people_last_known(_station_host)
    if known.is_empty():
        # Only a band the people has never met reaches here (the Peoples tab lists none of them).
        sheet.add_child(HudWidgets.alloc_hint_label(HudComposeVocab.STATION_SEND_UNKNOWN_REASON))
        sheet.add_child(_blocked_station_send(HudComposeVocab.STATION_SEND_UNKNOWN_REASON))
        return
    var label := _band_labor.host_label_for_id(_station_host)
    var where := _trade_destination_where(band, known)
    var with_row := HudWidgets.build_read_only_field(HudComposeVocab.STATION_FIELD_WITH,
        label if where == "" else HudComposeVocab.TRADE_DESTINATION_FORMAT % [label, where])
    var value := with_row.get_child(with_row.get_child_count() - 1) as Label
    if value != null:
        HudWidgets.set_label_tooltip(value, "\n".join(_trade_destination_notes(band, known)))
    sheet.add_child(with_row)
    var party_max: int = maxi(idle, HudConst.WORKER_STEP)
    _send_expedition_count = clampi(_send_expedition_count, HudConst.WORKER_STEP, party_max)
    sheet.add_child(HudWidgets.build_party_stepper_row(_send_expedition_count, party_max,
        func(n: int) -> void:
            _send_expedition_count = clampi(n, HudConst.WORKER_STEP, party_max)
            rerender(),
        HudComposeVocab.STATION_PEOPLE_LABEL, HudComposeVocab.STATION_PEOPLE_AT_MAX_REASON))
    sheet.add_child(HudWidgets.alloc_hint_label(HudComposeVocab.STATION_PEOPLE_SUB_FORMAT % [
        _send_expedition_count, idle, HudFormat.band_name(band)]))
    var seen_x: int = (known["tile"] as Vector2i).x
    var seen_y: int = (known["tile"] as Vector2i).y
    var late_turns := SourceForecast.station_news_delay_turns(band, seen_x, seen_y,
        _band_labor.grid_width(), _band_labor.wrap_horizontal())
    var host_distance := SourceForecast.station_host_distance(band, seen_x, seen_y,
        _band_labor.grid_width(), _band_labor.wrap_horizontal())
    sheet.add_child(HudWidgets.alloc_hint_label(
        HudComposeVocab.STATION_NEWS_SAME_TURN
        if late_turns == 0 and SourceForecast.station_host_in_reach(band, host_distance)
        else HudComposeVocab.STATION_NEWS_LATE_FORMAT % late_turns if late_turns > 0
        else HudComposeVocab.STATION_NEWS_LATE_UNKNOWN))
    if idle <= 0:
        sheet.add_child(_blocked_station_send(HudComposeVocab.STATION_SEND_NO_FREE_REASON))
        return
    if not _band_labor.station_party_for_host(band_id, _station_host).is_empty():
        sheet.add_child(_blocked_station_send(HudComposeVocab.STATION_SEND_ALREADY_REASON))
        return
    var host := _station_host
    var workers := _send_expedition_count
    var confirm := Button.new()
    confirm.text = HudComposeVocab.STATION_SEND_BUTTON
    confirm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    confirm.tooltip_text = HudComposeVocab.STATION_SEND_HINT
    confirm.set_meta(HudWidgets.SEND_STATION_CONFIRM_META, true)
    HudStyle.apply_button(confirm, HudComposeVocab.VERB_SEND_STYLE)
    confirm.pressed.connect(func() -> void:
        emit_signal("station_expedition_requested", {
            "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
            "band_id": band_id,
            "party_workers": workers,
            "host_band_id": host,
            "host_label": label,
        })
        close_verb_form())
    sheet.add_child(confirm)

## The station send when it cannot be pressed, wearing its reason.
func _blocked_station_send(reason: String) -> Button:
    var blocked := _blocked_send_button(HudComposeVocab.STATION_SEND_BUTTON, reason)
    blocked.set_meta(HudWidgets.SEND_STATION_CONFIRM_META, true)
    blocked.remove_meta(HudWidgets.SEND_TRADE_CONFIRM_META)
    return blocked


## **THE TRADE ORDER** — `send_trade_expedition` to `destination` with the party and the manifest the
## sheet composed: the pre-selected destination's Send, or the armed pick's click.
func _commit_trade(band: Dictionary, destination: int, workers: int, cargo: Array) -> String:
    var label := _band_labor.host_label_for_id(destination)
    emit_signal("send_trade_expedition_requested", {
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "band_id": int(band.get("band_id", HudConst.NO_BAND_ID)),
        "party_workers": workers,
        # The KEY the command addresses, and beside it the string the feed note renders — the
        # `fauna_id` / `fauna_label` pairing, for the same reason: a raw id is a database handle.
        "destination_band_id": destination,
        "destination_label": label,
        "cargo": cargo,
        # `offer` or `gift` (the default, unspelled on the line): who names the return.
        "mode": _trade_mode,
    })
    close_verb_form()
    return TargetingController.PICK_COMMITTED

## The Trade send when it cannot be pressed, showing its own reason — the "visible and disabled with
## its reason" convention this zone uses everywhere, in one place because the shipment form reaches it
## from three dead ends (no live tie, no stores, an unsendable manifest).
func _blocked_trade_send(reason: String) -> Button:
    return _blocked_send_button(HudComposeVocab.SEND_TRADE_EXPEDITION_BUTTON, reason)

## A send that cannot be pressed, showing its own reason.
func _blocked_send_button(face: String, reason: String) -> Button:
    var blocked := Button.new()
    blocked.text = face
    blocked.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    blocked.disabled = true
    blocked.tooltip_text = reason
    blocked.set_meta(HudWidgets.SEND_TRADE_CONFIRM_META, true)
    HudStyle.apply_button(blocked, "ghost")
    return blocked

## **WHAT IS KNOWN ABOUT WHERE THEY ARE, WORDED AS SOMETHING REMEMBERED.** One line for the sighting
## the tie recorded, and — only where the band publishes a move rate and both tiles are known — one
## for the approximate walk. Never a live position and never a bare number of turns.
func _trade_destination_notes(band: Dictionary, known: Dictionary) -> Array[String]:
    var lines: Array[String] = []
    var tile: Vector2i = known.get("tile", Vector2i(-1, -1))
    var x := tile.x
    var y := tile.y
    if x < 0 or y < 0:
        return lines
    # A band in sight stands where it stands; only a remembered position is worded as remembered.
    if not bool(known.get("visible", false)):
        lines.append(ConnectionsRoster.remembered_line(known["tie"], _band_labor.current_turn()))
    # **ONE DEFINITION OF TRAVEL IN THIS CLIENT.** `outbound_travel_turns` is the walk OUT, the same
    # reading the denial verdict takes, asked here about the REMEMBERED tile — which is why the
    # sentence says "if they are still there" rather than quoting the arrival as a fact.
    var out_turns := SourceForecast.outbound_travel_turns(band, {"x": x, "y": y},
        _band_labor.grid_width(), _band_labor.wrap_horizontal())
    if out_turns > 0:
        lines.append(HudComposeVocab.COMPOSE_DESTINATION_ETA_FORMAT % out_turns)
    return lines

## **THE MANIFEST'S ROWS, ONE PER THING THE BAND ACTUALLY HOLDS** — the food larder as one row and the
## fodder larder as another (two commodities, two rows), then one row per MATERIAL BATCH, which is one
## pile of one material AT ONE RATING.
##
## **FOOD AND HAY ARE TWO ROWS AND NEVER ONE** (issue #590). They are separate larders that never
## convert — a herd must not be able to eat its keepers' bread — so they are composed separately, sent
## as separate command tokens and landed in separate stores. The only thing they share is PACK SPACE,
## which `_trade_manifest_mass` prices; nothing here totals them.
##
## Each row is present only when the band HOLDS the thing, on that account's own flow floor
## (`FOOD_FLOW_MIN` / `FODDER_FLOW_MIN` — hay is quoted on a ~25x coarser scale than food, so the two
## floors are genuinely different questions). An absent store is an absent row, never a row at zero.
##
## **A BATCH IS NEVER MERGED WITH ANOTHER OF THE SAME MATERIAL.** A mammoth hide and a hare pelt are
## both `hide`; a row that summed them would offer the player a quantity of something that does not
## exist, and it would be the retired trade scalar rebuilt out of the vector that replaced it.
func _trade_cargo_rows(band: Dictionary) -> Array:
    var rows: Array = []
    var held_food := DetailFormat.band_provisions(band)
    if held_food >= SourceForecast.FOOD_FLOW_MIN:
        rows.append({
            "key": TRADE_FOOD_ROW_KEY,
            "is_material": false,
            "id": HudConst.STORE_ITEM_PROVISIONS,
            "label": HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL,
            "held": held_food,
            "amount": minf(_trade_food, held_food),
        })
    var held_fodder := DetailFormat.band_fodder_store(band)
    if held_fodder >= SourceForecast.FODDER_FLOW_MIN:
        rows.append({
            "key": TRADE_FODDER_ROW_KEY,
            "is_material": false,
            "id": HudConst.CARGO_ITEM_FODDER,
            "label": HudComposeVocab.COMPOSE_CARGO_FODDER_LABEL,
            "held": held_fodder,
            "amount": minf(_trade_fodder, held_fodder),
        })
    for batch_variant in band.get(HudCraftingVocab.BAND_MATERIAL_BATCHES_KEY, []):
        if not (batch_variant is Dictionary):
            continue
        var batch: Dictionary = batch_variant
        var material_id := String(batch.get(HudCraftingVocab.BATCH_MATERIAL_ID_KEY, "")).strip_edges()
        var held := float(batch.get(HudCraftingVocab.BATCH_AMOUNT_KEY, 0.0))
        if material_id == "" or not SourceForecast.has_component(held):
            continue
        var key := _trade_batch_key(batch)
        rows.append({
            "key": key,
            "is_material": true,
            "id": material_id,
            "label": _trade_material_label(batch),
            # The pile's grade alone (`dense: good`) for its line under the good, and the readings'
            # VALUES, which order the piles best first (`_trade_batch_sorts_before`).
            "grade_label": _trade_grade_label(batch),
            "reading_values": _trade_reading_values(batch),
            "held": held,
            "amount": minf(float(_trade_materials.get(key, 0.0)), held),
        })
    return rows

## A batch's identity across renders: the material AND the rating it is held at, which is exactly how
## the sim's own store keys it (a `BTreeMap` of `(material, rating band)`). The stepper's amount is
## remembered under this, so a snapshot that moves a pile's size cannot silently move the player's
## choice onto a different pile.
func _trade_batch_key(batch: Dictionary) -> String:
    var parts: Array[String] = [String(batch.get(HudCraftingVocab.BATCH_MATERIAL_ID_KEY, ""))]
    for reading_variant in batch.get(HudCraftingVocab.BATCH_READINGS_KEY, []):
        if reading_variant is Dictionary:
            parts.append(String((reading_variant as Dictionary).get(
                HudCraftingVocab.READING_BAND_NAME_KEY, "")))
    return TRADE_BATCH_KEY_SEPARATOR.join(parts)

## A pile's grade alone — `tough: excellent · supple: poor` — in the material's declared axis order,
## spelled with the Production overlay's keys. `""` for a material with no readings.
func _trade_grade_label(batch: Dictionary) -> String:
    var terms: Array[String] = []
    for reading_variant in batch.get(HudCraftingVocab.BATCH_READINGS_KEY, []):
        if not (reading_variant is Dictionary):
            continue
        var reading: Dictionary = reading_variant
        terms.append(HudComposeVocab.COMPOSE_CARGO_READING_FORMAT % [
            String(reading.get(HudCraftingVocab.READING_AXIS_KEY, "")),
            String(reading.get(HudCraftingVocab.READING_BAND_NAME_KEY, ""))])
    return HudComposeVocab.COMPOSE_CARGO_READING_SEPARATOR.join(terms)

## A pile's reading VALUES in the material's declared axis order — the sim's own numbers, which is
## what "best grade first" compares, so no client table of grade words ranks them.
func _trade_reading_values(batch: Dictionary) -> Array:
    var values: Array = []
    for reading_variant in batch.get(HudCraftingVocab.BATCH_READINGS_KEY, []):
        if reading_variant is Dictionary:
            values.append(float((reading_variant as Dictionary).get(
                HudCraftingVocab.READING_VALUE_KEY, 0.0)))
    return values

## `hide · tough: excellent` — **THE RATING IS WHAT MAKES THE ROW MEAN ANYTHING.** The readings are
## the band's own, in the material's declared axis order, spelled with the Production overlay's keys so
## a pile reads the same wherever it is quoted. A material with no readings reads as its bare id.
func _trade_material_label(batch: Dictionary) -> String:
    var terms: Array[String] = []
    for reading_variant in batch.get(HudCraftingVocab.BATCH_READINGS_KEY, []):
        if not (reading_variant is Dictionary):
            continue
        var reading: Dictionary = reading_variant
        terms.append(HudComposeVocab.COMPOSE_CARGO_READING_FORMAT % [
            String(reading.get(HudCraftingVocab.READING_AXIS_KEY, "")),
            String(reading.get(HudCraftingVocab.READING_BAND_NAME_KEY, ""))])
    var material_id := String(batch.get(HudCraftingVocab.BATCH_MATERIAL_ID_KEY, ""))
    if terms.is_empty():
        return material_id
    return HudComposeVocab.COMPOSE_CARGO_MATERIAL_FORMAT % [material_id,
        HudComposeVocab.COMPOSE_CARGO_READING_SEPARATOR.join(terms)]

## **THE CARGO, ONE ROW PER GOOD** — `Food`, `Hay`, then each MATERIAL the band holds, its grades
## behind the drawn disclosure triangle (see `band-city-panel.md` → "ONE ROW PER GOOD"). The manifest
## underneath is unchanged — one amount per PILE (`_trade_cargo_rows`) — so a loaded sheet sends the
## command it always sent for the same cargo.
##
## A good is `{key, name, weight, held, amount, batches, graded}`: `batches` are its piles BEST GRADE
## FIRST, the order its own controls load them in. Food and hay are goods of one pile, keyed by it.
func _trade_cargo_goods(band: Dictionary, rows: Array) -> Array:
    var goods: Array = []
    var by_material := {}
    for row_variant in rows:
        var row: Dictionary = row_variant as Dictionary
        if not bool(row.get("is_material", false)):
            goods.append({"key": String(row.get("key", "")), "name": String(row.get("label", "")),
                "weight": _trade_row_carry_weight(band, row), "batches": [row]})
            continue
        var material_id := String(row.get("id", ""))
        if not by_material.has(material_id):
            var good := {"key": TRADE_GOOD_KEY_PREFIX + material_id,
                "name": material_id.capitalize(),
                "weight": _trade_row_carry_weight(band, row), "batches": []}
            by_material[material_id] = good
            goods.append(good)
        ((by_material[material_id] as Dictionary)["batches"] as Array).append(row)
    for good_variant in goods:
        var good: Dictionary = good_variant
        var batches: Array = good["batches"]
        batches.sort_custom(_trade_batch_sorts_before)
        var held := 0.0
        var amount := 0.0
        for batch_variant in batches:
            held += float((batch_variant as Dictionary).get("held", 0.0))
            amount += float((batch_variant as Dictionary).get("amount", 0.0))
        good["held"] = held
        good["amount"] = amount
        good["graded"] = batches.size() > 1
    return goods

## **BEST GRADE FIRST** — the readings' values compared axis by axis in declared order, highest first;
## the pile key breaks a tie so the order is total.
func _trade_batch_sorts_before(a: Dictionary, b: Dictionary) -> bool:
    var va: Array = a.get("reading_values", [])
    var vb: Array = b.get("reading_values", [])
    for i in mini(va.size(), vb.size()):
        if not is_equal_approx(float(va[i]), float(vb[i])):
            return float(va[i]) > float(vb[i])
    return String(a.get("key", "")) < String(b.get("key", ""))

## The good carrying `key` in a freshly-built goods list, or `{}`.
func _trade_good_by_key(goods: Array, key: String) -> Dictionary:
    for good_variant in goods:
        if String((good_variant as Dictionary).get("key", "")) == key:
            return good_variant as Dictionary
    return {}

## **THE MOST A GOOD MAY TAKE — BOTH CAPS AT ONCE**, `_trade_row_max`'s rule one level up: what the
## band holds of it, under the pack headroom the OTHER goods leave, the pack term floored onto the
## tenth and the pile term exact.
func _trade_good_max(band: Dictionary, rows: Array, good: Dictionary) -> float:
    var held := float(good.get("held", 0.0))
    var cap := _trade_carry_cap(band)
    var weight := float(good.get("weight", 0.0))
    if cap <= 0.0 or weight <= 0.0:
        return held
    var mine := {}
    for batch_variant in good.get("batches", []):
        mine[String((batch_variant as Dictionary).get("key", ""))] = true
    var others: Array = []
    for row_variant in rows:
        if not mine.has(String((row_variant as Dictionary).get("key", ""))):
            others.append(row_variant)
    var headroom := _cargo_floor((cap - _trade_manifest_mass(band, others)) / weight)
    return maxf(minf(held, headroom), 0.0)

## The ceiling and the current amount behind one control's `key` — a GOOD's (its main line) or a
## PILE's (a grade line), resolved from the rows the caller just read.
func _cargo_ceiling(band: Dictionary, rows: Array, key: String) -> float:
    var good := _trade_good_by_key(_trade_cargo_goods(band, rows), key)
    if not good.is_empty():
        return _trade_good_max(band, rows, good)
    var row := _cargo_row_by_key(rows, key)
    return _trade_row_max(band, rows, row) if not row.is_empty() else 0.0

func _cargo_current(band: Dictionary, rows: Array, key: String) -> float:
    var good := _trade_good_by_key(_trade_cargo_goods(band, rows), key)
    if not good.is_empty():
        return float(good.get("amount", 0.0))
    return float(_cargo_row_by_key(rows, key).get("amount", 0.0))

## Is the pack full — less room left than any amount this sheet can name? `false` while the band
## publishes no carry number, the meter's unknown ceiling.
static func _trade_pack_is_full(mass: float, cap: float) -> bool:
    return cap > 0.0 and cap - mass < HudComposeVocab.TRADE_PACK_FULL_EPSILON

## One good's block: the main line `▸ Bone  [−][ 0.0 ][+] All` over `3.8 held · 4 grades`, then — while
## the triangle is open — one line per grade, best first, each with its own −/amount/+. The main
## line carries `CARGO_ROW_KEY_META` (the good's key) and `CARGO_GOOD_ROW_META`; a grade line carries
## `CARGO_ROW_KEY_META` (the pile's key) alone.
func _build_cargo_good(good: Dictionary, band: Dictionary, rows: Array) -> VBoxContainer:
    var key := String(good.get("key", ""))
    var block := VBoxContainer.new()
    block.add_theme_constant_override("separation", HudWorkVocab.WORKER_STEPPER_SEPARATION)
    var line := HBoxContainer.new()
    line.add_theme_constant_override("separation", HudComposeVocab.TRADE_CARGO_CONTROL_SEPARATION)
    line.set_meta(HudWidgets.CARGO_ROW_KEY_META, key)
    line.set_meta(HudWidgets.CARGO_GOOD_ROW_META, true)
    var open := bool(good.get("graded", false)) and _trade_open_goods.has(key)
    line.add_child(_build_cargo_disclosure(good, open))
    var name_col := VBoxContainer.new()
    name_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    name_col.add_theme_constant_override("separation", 0)
    var name_label := Label.new()
    name_label.text = String(good.get("name", ""))
    name_label.add_theme_color_override("font_color", HudStyle.INK)
    name_col.add_child(name_label)
    var sub := Label.new()
    sub.text = _trade_good_subline(good)
    sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    sub.add_theme_font_size_override("font_size", HudWorkVocab.ALLOC_SECTION_FONT_SIZE)
    sub.add_theme_color_override("font_color", HudStyle.INK_FAINT)
    name_col.add_child(sub)
    line.add_child(name_col)
    var amount := float(good.get("amount", 0.0))
    var held := float(good.get("held", 0.0))
    var ceiling := _trade_good_max(band, rows, good)
    _add_cargo_controls(line, key, amount, held, ceiling)
    line.add_child(_build_cargo_all_link(key, amount, held, ceiling))
    block.add_child(line)
    if open:
        for batch_variant in good.get("batches", []):
            var batch: Dictionary = batch_variant
            if float(batch.get("held", 0.0)) <= 0.0:
                continue
            block.add_child(_build_cargo_grade_line(batch, band, rows))
    return block

## `3.8 held · 4 grades · weighs 2.0 each` — the grade count only where there is more than one, the
## weight only where one unit is not one unit of pack space.
func _trade_good_subline(good: Dictionary) -> String:
    var parts := PackedStringArray([HudComposeVocab.TRADE_CARGO_HELD_FORMAT
        % (HudCraftingVocab.BATCH_AMOUNT_FORMAT % float(good.get("held", 0.0)))])
    if bool(good.get("graded", false)):
        parts.append(HudComposeVocab.TRADE_CARGO_GRADES_FORMAT % (good.get("batches", []) as Array).size())
    var weight := float(good.get("weight", 0.0))
    if not is_equal_approx(weight, HudComposeVocab.COMPOSE_CARGO_FOOD_CARRY_WEIGHT):
        parts.append(HudComposeVocab.TRADE_CARGO_WEIGHT_FORMAT
            % (HudCraftingVocab.BATCH_AMOUNT_FORMAT % weight))
    return HudComposeVocab.TRADE_CARGO_SUB_SEPARATOR.join(parts)

## The grade disclosure — the Work tab's drawn `DisclosureTriangle` over a ghost button — or, on a good
## of one grade, a spacer of the same width so every good's name starts in one column.
func _build_cargo_disclosure(good: Dictionary, open: bool) -> Control:
    var box := Vector2(HudWorkVocab.WORK_SECTION_CHEVRON_WIDTH, HudWorkVocab.WORK_SECTION_CHEVRON_HEIGHT)
    if not bool(good.get("graded", false)):
        var spacer := Control.new()
        spacer.custom_minimum_size = box
        spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
        return spacer
    var key := String(good.get("key", ""))
    var chevron := Button.new()
    chevron.tooltip_text = HudComposeVocab.TRADE_GRADES_HIDE_TOOLTIP if open \
        else HudComposeVocab.TRADE_GRADES_SHOW_TOOLTIP
    chevron.focus_mode = Control.FOCUS_NONE
    chevron.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
    chevron.custom_minimum_size = box
    chevron.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
    HudStyle.apply_button(chevron, "ghost")
    HudWidgets.compact(chevron, HudWorkVocab.WORK_ROW_FONT_SIZE, HudWorkVocab.WORK_PAGER_PADDING_V)
    var triangle := DisclosureTriangle.new()
    triangle.side = HudWorkVocab.WORK_SECTION_TRIANGLE_SIDE
    triangle.expanded = open
    triangle.color = HudStyle.INK_FAINT
    triangle.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    chevron.add_child(triangle)
    chevron.set_meta(HudWidgets.CARGO_GRADES_TOGGLE_META, key)
    chevron.pressed.connect(func() -> void: _toggle_trade_grades(key))
    return chevron

## Open or fold one good's grades. View state for the composing act; it goes with the verb.
func _toggle_trade_grades(key: String) -> void:
    if _trade_open_goods.has(key):
        _trade_open_goods.erase(key)
    else:
        _trade_open_goods[key] = true
    rerender()

## One expanded grade line: `dense: good · 3.8  [−][ 0.0 ][+]`, indented under the good's name. The
## grade text WRAPS rather than eliding — the whole axis text is the reason the line exists.
func _build_cargo_grade_line(batch: Dictionary, band: Dictionary, rows: Array) -> HBoxContainer:
    var key := String(batch.get("key", ""))
    var line := HBoxContainer.new()
    line.add_theme_constant_override("separation", HudComposeVocab.TRADE_CARGO_CONTROL_SEPARATION)
    line.set_meta(HudWidgets.CARGO_ROW_KEY_META, key)
    var indent := Control.new()
    indent.custom_minimum_size = Vector2(HudWorkVocab.WORK_SECTION_CHEVRON_WIDTH, 0.0)
    indent.mouse_filter = Control.MOUSE_FILTER_IGNORE
    line.add_child(indent)
    var held := float(batch.get("held", 0.0))
    var grade := Label.new()
    grade.text = HudComposeVocab.TRADE_GRADE_FORMAT % [String(batch.get("grade_label", "")),
        HudCraftingVocab.BATCH_AMOUNT_FORMAT % held]
    grade.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    grade.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    grade.add_theme_font_size_override("font_size", HudWorkVocab.ALLOC_SECTION_FONT_SIZE)
    grade.add_theme_color_override("font_color", HudStyle.INK_DIM)
    line.add_child(grade)
    var amount := float(batch.get("amount", 0.0))
    _add_cargo_controls(line, key, amount, held, _trade_row_max(band, rows, batch))
    return line

## The three amount controls one line carries — `−`, the typed field, `+` — each greyed with its
## reason (`selection-card.md` → "A DISABLED CONTROL SAYS WHY").
func _add_cargo_controls(line: HBoxContainer, key: String, amount: float, held: float,
        ceiling: float) -> void:
    line.add_child(_build_cargo_step_button(key, HudWorkVocab.STEPPER_MINUS_FACE,
        HudWidgets.CARGO_CONTROL_MINUS, -HudComposeVocab.COMPOSE_CARGO_STEP,
        HudComposeVocab.COMPOSE_CARGO_NONE_PACKED_REASON if amount <= 0.0 else ""))
    line.add_child(_build_cargo_field(key, amount, ceiling))
    line.add_child(_build_cargo_step_button(key, HudWorkVocab.STEPPER_PLUS_FACE,
        HudWidgets.CARGO_CONTROL_PLUS, HudComposeVocab.COMPOSE_CARGO_STEP,
        _cargo_add_blocked_reason(amount, held, ceiling)))

## Why a `+` or `All` is greyed, `""` while it can add: the row already carries all the band holds,
## or the pack is full. Both greys are the CEILING's (`amount >= ceiling`), never the pile's alone —
## a band holding 84 food against a full pack has nothing more this shipment can take.
func _cargo_add_blocked_reason(amount: float, held: float, ceiling: float) -> String:
    if amount < ceiling - CARGO_RESIDUE_EPSILON:
        return ""
    if amount >= held - CARGO_RESIDUE_EPSILON:
        return HudComposeVocab.TRADE_CARGO_ALL_LOADED_REASON
    return HudComposeVocab.TRADE_PACK_FULL_REASON

## One of the step buttons. **It captures the KEY and nothing else** — the amount and the ceiling are
## resolved at press time (`_step_cargo_amount`), because both move while the sheet stands.
##
## ⛔ **`FOCUS_NONE`, and that is what makes the flush deterministic rather than a race.** A focusable
## button grabs the keyboard on MOUSE-DOWN, which fires the field's `focus_exited`, which commits,
## which rebuilds the sheet — freeing this very button before the mouse-up that would have made it a
## `pressed`. Taking no focus leaves the field holding the keyboard across the whole gesture, so the
## press always arrives and the handler flushes the field itself.
##
## `blocked_reason` is the gate: `""` is a live step, anything else greys it and is its hover.
func _build_cargo_step_button(key: String, face: String, control: String, step: float,
        blocked_reason: String) -> Button:
    var button := Button.new()
    button.text = face
    button.custom_minimum_size = Vector2(HudWorkVocab.WORKER_STEPPER_BUTTON_WIDTH, 0)
    button.disabled = blocked_reason != ""
    button.tooltip_text = blocked_reason
    button.focus_mode = Control.FOCUS_NONE
    button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    button.set_meta(HudWidgets.CARGO_CONTROL_META, control)
    HudStyle.apply_button(button, "ghost")
    HudWidgets.compact(button, HudWorkVocab.WORK_STEPPER_FONT_SIZE, HudWorkVocab.WORK_STEPPER_PADDING_V)
    button.pressed.connect(func() -> void:
        _step_cargo_amount(key, step))
    return button

## The good's `All` — a small link, not a button: load the most of it the pack holds, best grade
## first. Greyed with the same reason the `+` beside it carries.
func _build_cargo_all_link(key: String, amount: float, held: float, ceiling: float) -> Button:
    var target := _cargo_floor(ceiling)
    var reason := _cargo_add_blocked_reason(amount, held, target)
    var link := HudWidgets.build_inline_link(HudComposeVocab.TRADE_CARGO_ALL_FACE, HudStyle.SIGNAL,
        func() -> void: _max_cargo_amount(key))
    link.disabled = reason != ""
    link.tooltip_text = reason if link.disabled else HudComposeVocab.TRADE_CARGO_ALL_HINT
    link.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    link.set_meta(HudWidgets.CARGO_CONTROL_META, HudWidgets.CARGO_CONTROL_MAX)
    return link

## **STEP ONE CONTROL, FROM WHAT IS ON SCREEN RIGHT NOW** — flush whatever is half-typed first, then
## read the amount and the ceiling LIVE, since the flush may have moved either.
func _step_cargo_amount(key: String, step: float) -> void:
    _flush_pending_cargo_field()
    var band := _band_labor.panel_band()
    if band.is_empty():
        return
    _apply_cargo(key, _cargo_current(band, _trade_cargo_rows(band), key) + step)

## …and the same live resolution for `All`: the ceiling floored onto the tenth.
func _max_cargo_amount(key: String) -> void:
    _flush_pending_cargo_field()
    var band := _band_labor.panel_band()
    if band.is_empty():
        return
    _apply_cargo(key, _cargo_floor(_cargo_ceiling(band, _trade_cargo_rows(band), key)))

## The row carrying `key` in a freshly-read row list, or `{}` if the band no longer holds it.
func _cargo_row_by_key(rows: Array, key: String) -> Dictionary:
    for row_variant in rows:
        var row: Dictionary = row_variant as Dictionary
        if String(row.get("key", "")) == key:
            return row
    return {}

## **COMMIT WHATEVER CARGO FIELD IS BEING TYPED INTO, WHICHEVER LINE IT BELONGS TO** — exactly one
## field can hold uncommitted text, the focused one. Row-agnostic on purpose: a pending amount in the
## FOOD field changes the headroom the HAY line's `All` is about to compute.
func _flush_pending_cargo_field() -> void:
    var field := _pending_cargo_field()
    if field == null:
        return
    var band := _band_labor.player_band_by_band_id(_warn_band) if _warn_form_host else _band_labor.panel_band()
    if band.is_empty():
        return
    var rows := _trade_cargo_rows(band)
    var key := _trade_cargo_focus_key
    if _trade_good_by_key(_trade_cargo_goods(band, rows), key).is_empty() \
            and _cargo_row_by_key(rows, key).is_empty():
        return
    _commit_cargo_field(field, key, _cargo_ceiling(band, rows, key), _cargo_current(band, rows, key))

## The cargo field the keyboard is in, if any. Asked of the VIEWPORT rather than of a handle this
## controller keeps, for `_restore_cargo_field_focus`'s reason: the sheet is rebuilt on every
## snapshot, so a stored node reference is a freed node about once a turn.
func _pending_cargo_field() -> LineEdit:
    if _trade_cargo_focus_key == "" or _host == null:
        return null
    var viewport := _host.get_viewport()
    if viewport == null:
        return null
    var focused := viewport.gui_get_focus_owner()
    if not (focused is LineEdit):
        return null
    if String((focused as LineEdit).get_meta(HudWidgets.CARGO_CONTROL_META, "")) \
            != HudWidgets.CARGO_CONTROL_FIELD:
        return null
    return focused as LineEdit

## **THE TYPED AMOUNT - a `LineEdit`, and the control type is a correctness rule rather than a
## preference.** `TextEntryFocus.is_text_entry` is the ONE definition of "the player is typing"
## (`node is LineEdit or node is TextEdit`) and `KeyboardArbiter` reads it to decide whether the
## client's POLLED keyboard reads - `MapView`'s pan/zoom and `Main`'s single-letter panel toggles -
## may act at all. A `SpinBox` wraps its field in a `Control` the predicate does not match, and a
## custom key-eating widget matches nothing: either one leaves WASD panning the map and the toggles
## firing on the keystrokes meant for this number.
##
## **IT COMMITS ON ENTER AND ON LEAVING, AND EVERY REFUSAL PUTS THE LAST VALUE BACK** - see
## `_commit_cargo_field` for what each malformed reading does and why. `Esc` is consumed here rather
## than left to fall through: the client's ESC opens the pause menu, and a player abandoning a
## half-typed number is not asking for that.
func _build_cargo_field(key: String, amount: float, row_max: float) -> LineEdit:
    var field := LineEdit.new()
    field.text = HudCraftingVocab.BATCH_AMOUNT_FORMAT % amount
    field.max_length = HudComposeVocab.COMPOSE_CARGO_FIELD_MAX_LENGTH
    field.custom_minimum_size = Vector2(HudComposeVocab.TRADE_CARGO_FIELD_WIDTH, 0)
    field.alignment = HORIZONTAL_ALIGNMENT_RIGHT
    field.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    field.tooltip_text = HudComposeVocab.COMPOSE_CARGO_FIELD_HINT
    field.set_meta(HudWidgets.CARGO_CONTROL_META, HudWidgets.CARGO_CONTROL_FIELD)
    HudStyle.apply_line_edit(field)
    field.add_theme_font_size_override("font_size", HudWorkVocab.WORK_STEPPER_FONT_SIZE)
    field.add_theme_color_override("font_color",
        HudStyle.INK if amount > 0.0 else HudStyle.INK_FAINT)
    field.text_submitted.connect(func(_text: String) -> void:
        _commit_cargo_field(field, key, row_max, amount))
    # **LEAVING THE FIELD COMMITS IT.** A player who types a number and clicks elsewhere has named an
    # amount; making them press Enter as well would be a control that quietly discards what it shows.
    field.focus_exited.connect(func() -> void:
        # A field detached by a rebuild emits this too, and that is NOT the player leaving: committing
        # there writes the dying row's own stale text back over whatever caused the rebuild, and
        # forgetting the key takes the keyboard off a player who is still typing.
        if _trade_cargo_zones_rebuilding:
            return
        _commit_cargo_field(field, key, row_max, amount)
        if _trade_cargo_focus_key == key:
            _forget_cargo_field_focus())
    field.focus_entered.connect(func() -> void:
        _trade_cargo_focus_key = key
        _trade_cargo_focus_text = field.text
        _trade_cargo_focus_caret = field.caret_column)
    field.text_changed.connect(func(text: String) -> void:
        if _trade_cargo_focus_key == key:
            _trade_cargo_focus_text = text
            _trade_cargo_focus_caret = field.caret_column)
    field.gui_input.connect(func(event: InputEvent) -> void:
        _on_cargo_field_input(event, field, amount))
    _restore_cargo_field_focus(field, key)
    return field

## **`Esc` PUTS THE LAST COMMITTED VALUE BACK AND HANDS THE KEYBOARD OVER**, and the event is eaten so
## it does not also reach `Main`'s pause overlay. Nothing else is intercepted: a `LineEdit` consumes
## the keys it uses and lets every other one fall through, which is what keeps the rest of the client
## reachable from a focused field.
func _on_cargo_field_input(event: InputEvent, field: LineEdit, amount: float) -> void:
    # **THROUGH THE ARBITER'S OWN MATCHER, never a raw `keycode` compare.** Escape is the one key in
    # the registry matched loosely — a stray held modifier must not strand the player in a field —
    # and `is_escape_key` is where that rule lives; `cargo xtask hotkey-guard` refuses a bare compare.
    if not KeyboardArbiter.is_escape_key(event):
        return
    field.text = HudCraftingVocab.BATCH_AMOUNT_FORMAT % amount
    _forget_cargo_field_focus()
    field.release_focus()
    field.accept_event()

## Re-take the keyboard on the row that had it, restoring the half-typed text and the caret. Deferred
## to `tree_entered` because a `Control` cannot hold focus before it is in the tree, and the row is
## built detached and mounted afterwards (into the band's drawer).
func _restore_cargo_field_focus(field: LineEdit, key: String) -> void:
    if _trade_cargo_focus_key != key:
        return
    var text := _trade_cargo_focus_text
    var caret := _trade_cargo_focus_caret
    field.tree_entered.connect(func() -> void:
        if not is_instance_valid(field) or field.is_queued_for_deletion():
            return
        field.text = text
        field.grab_focus()
        field.caret_column = clampi(caret, 0, field.text.length()), CONNECT_ONE_SHOT)

## Nobody is typing into a cargo row - the state a fresh sheet, an abandoned edit and a cleared
## manifest all leave behind.
func _forget_cargo_field_focus() -> void:
    _trade_cargo_focus_key = ""
    _trade_cargo_focus_text = ""
    _trade_cargo_focus_caret = 0

## **READ THE TYPED TEXT, AND EVERY REFUSAL PUTS THE LAST COMMITTED VALUE BACK RATHER THAN ZEROING.**
## A player who selects all, deletes and then clicks away has not asked to unload the wagon; a
## composed manifest destroyed by a stray keystroke is a worse failure than a row that ignored one.
## **Zeroing a row stays an explicit act** - type `0`.
##
## - empty or unparseable -> the last committed value;
## - `NaN` / `inf` -> the same, since neither names a quantity of anything;
## - negative -> `0`, which is what "take it all off" means;
## - above `_trade_row_max` -> the row max, **and the field's text snaps to it on the spot**, so the
##   player sees the clamp instead of wondering why the meter disagrees with what they typed.
##
## Everything that survives is FLOORED to `COMPOSE_CARGO_AMOUNT_DECIMALS` - never rounded, because a
## round can carry a manifest over a cap the meter just cleared and a floor cannot.
##
## **IT GUARDS AGAINST RE-ENTERING ITSELF.** Committing rerenders, the rerender frees this field, and
## a freed focused `Control` emits `focus_exited` - which is the other way in here.
func _commit_cargo_field(field: LineEdit, key: String, row_max: float, committed: float) -> void:
    if _trade_cargo_committing:
        return
    if not is_instance_valid(field) or field.is_queued_for_deletion():
        return
    _trade_cargo_committing = true
    var typed := field.text.strip_edges()
    # **THE FALLBACK IS WHAT THE ROW WAS SHOWING**, not the field the manifest remembers. The two
    # differ when the band's pile has shrunk under a larger remembered choice (the row renders
    # `min(remembered, held)`), and reverting to the remembered figure would put a number on screen
    # that the very next clamp takes back off.
    var settled := committed
    if typed.is_valid_float():
        var parsed := typed.to_float()
        if is_finite(parsed):
            settled = clampf(_cargo_floor(parsed), 0.0, _cargo_floor(row_max))
    field.text = HudCraftingVocab.BATCH_AMOUNT_FORMAT % settled
    _apply_cargo(key, settled)
    _trade_cargo_committing = false

## **THE MOST THIS ROW MAY TAKE - BOTH CAPS AT ONCE:**
##
## ```text
## row_max = min(what the band HOLDS,
##               (carry cap - the mass of every OTHER row) / this row's carry weight)
## ```
##
## **OTHER rows, never all of them.** A row's own current amount counted against its own headroom
## makes `Max` unable to reach the cap at all: press it and the row grows by nothing, because the
## space it is already occupying reads as spoken for.
##
## The other-rows term goes through `_trade_manifest_mass`, the one expression the meter and the
## server both price with, so the headroom this offers and the cap the send is refused at cannot come
## from two different formulas.
##
## **A BAND PUBLISHING NO PACK LEVER HAS NO SECOND CAP.** `_trade_carry_cap` answers 0 there and the
## meter renders an unknown ceiling rather than a cap of zero; the headroom term is dropped to match,
## or `Max` would refuse every row on a band the meter is refusing nothing on. A row whose carry
## weight is 0 has infinite headroom for the same reason - it cannot fill a pack, and
## `carryFodderWeight` may legitimately be 0 ("hay is weightless").
func _trade_row_max(band: Dictionary, rows: Array, row: Dictionary) -> float:
    var held := float(row.get("held", 0.0))
    var cap := _trade_carry_cap(band)
    if cap <= 0.0:
        return held
    var weight := _trade_row_carry_weight(band, row)
    if weight <= 0.0:
        return held
    # **THE PACK TERM IS FLOORED HERE AND THE PILE TERM IS NOT**, and the asymmetry is the point.
    # An unfloored headroom lands the manifest on the cap to within a float ulp, which the meter's own
    # `mass > cap` test can read as OVER — the send disabling on a load the client itself composed.
    # The PILE is a real quantity the band holds, so it stays exact: it is what the `+` clamp leaves
    # on the row (`21.050001`) and what `Main.cargo_wire_amount` exists to floor onto the wire.
    var headroom := _cargo_floor(
        (cap - _trade_other_rows_mass(band, rows, String(row.get("key", "")))) / weight)
    return maxf(minf(held, headroom), 0.0)

## What the manifest weighs WITHOUT one row - the same `_trade_manifest_mass` over the other rows, so
## there is still exactly one mass expression in this client.
func _trade_other_rows_mass(band: Dictionary, rows: Array, key: String) -> float:
    var others: Array = []
    for row_variant in rows:
        if String((row_variant as Dictionary).get("key", "")) != key:
            others.append(row_variant)
    return _trade_manifest_mass(band, others)

## What one unit of this row costs in pack space - the per-account term of
## `DetailFormat.shipment_mass`, told apart BY ROW KEY for `_store_cargo_amount`'s reason: `is_material`
## answers *batch or larder*, and there are two larders.
func _trade_row_carry_weight(band: Dictionary, row: Dictionary) -> float:
    if bool(row.get("is_material", false)):
        return MaterialCarry.weight_of(String(row.get("id", "")))
    if String(row.get("key", "")) == TRADE_FODDER_ROW_KEY:
        return float(band.get("carry_fodder_weight", 0.0))
    return HudComposeVocab.COMPOSE_CARGO_FOOD_CARRY_WEIGHT

## What the manifest currently carries of one row, read back out of the same three fields
## `_store_cargo_amount` writes - the value a refused edit reverts to.
func _cargo_amount_for_key(key: String, is_material: bool) -> float:
    if is_material:
        return float(_trade_materials.get(key, 0.0))
    if key == TRADE_FODDER_ROW_KEY:
        return _trade_fodder
    return _trade_food

## An amount as this sheet may name it: floored onto the tenth its readouts render
## (`COMPOSE_CARGO_AMOUNT_DECIMALS`). **Floor, never round** - see the constant.
func _cargo_floor(amount: float) -> float:
    var scale: float = pow(10.0, HudComposeVocab.COMPOSE_CARGO_AMOUNT_DECIMALS)
    return floorf(amount * scale) / scale

## **LOAD `amount` OF ONE CONTROL'S KEY — THE ONE WRITE PATH.** Typing, `−`/`+` and `All` all land
## here, so the pack meter, the manifest lines and the Send's state move together. The amount is
## clamped to the key's live ceiling; a GOOD's amount is then dealt out over its piles BEST GRADE
## FIRST, so loading takes the best and unloading gives back the worst.
##
## **A WRITE THAT CHANGES NOTHING REBUILDS NOTHING** (issue #620): the typed field commits when it
## loses focus, and rebuilding the sheet there would free a button between its press and release.
func _apply_cargo(key: String, amount: float) -> void:
    var band := _band_labor.panel_band()
    if band.is_empty():
        return
    var rows := _trade_cargo_rows(band)
    var loaded := clampf(amount, 0.0, _cargo_ceiling(band, rows, key))
    if not _write_cargo(band, rows, key, loaded):
        return
    # **THE MODEL MOVING SUPERSEDES WHAT WAS BEING TYPED** — the rebuilt field shows the new amount.
    if _trade_cargo_focus_key == key:
        _trade_cargo_focus_text = HudCraftingVocab.BATCH_AMOUNT_FORMAT % loaded
        _trade_cargo_focus_caret = _trade_cargo_focus_text.length()
    rerender()

## Write `loaded` onto a good (dealt over its piles best first) or onto one pile, with no rebuild.
## Answers whether any stored amount moved.
func _write_cargo(band: Dictionary, rows: Array, key: String, loaded: float) -> bool:
    var good := _trade_good_by_key(_trade_cargo_goods(band, rows), key)
    if good.is_empty():
        var row := _cargo_row_by_key(rows, key)
        if row.is_empty():
            return false
        return _store_cargo_amount(key, bool(row.get("is_material", false)), loaded)
    var changed := false
    var left := loaded
    for batch_variant in good.get("batches", []):
        var batch: Dictionary = batch_variant
        var take := clampf(left, 0.0, float(batch.get("held", 0.0)))
        if take < CARGO_RESIDUE_EPSILON:
            take = 0.0
        left -= take
        changed = _store_cargo_amount(String(batch.get("key", "")),
            bool(batch.get("is_material", false)), take) or changed
    return changed

## Store one pile's amount under its own field. **The commodity piles are told apart by their KEY, not
## by `is_material`**, which answers "batch or larder" — and there are two larders (issue #590).
func _store_cargo_amount(key: String, is_material: bool, amount: float) -> bool:
    if is_equal_approx(amount, _cargo_amount_for_key(key, is_material)):
        return false
    if is_material:
        _trade_materials[key] = amount
    elif key == TRADE_FODDER_ROW_KEY:
        _trade_fodder = amount
    else:
        _trade_food = amount
    return true

## **FIT THE MANIFEST TO THE PACK, BOTTOM UP.** Fewer porters can leave a composed load over the cap;
## the goods are trimmed from the LAST row up — each through `_write_cargo`, so a good gives back its
## worst grade first — until it fits. Floored onto the tenth, so the result never sits a float ulp
## over the cap the meter tests against.
func _fit_manifest_to_pack(band: Dictionary) -> void:
    var cap := _trade_carry_cap(band)
    if cap <= 0.0:
        return
    var rows := _trade_cargo_rows(band)
    var goods := _trade_cargo_goods(band, rows)
    for i in range(goods.size() - 1, -1, -1):
        var mass := _trade_manifest_mass(band, rows)
        if mass <= cap + CARGO_RESIDUE_EPSILON:
            return
        var good: Dictionary = goods[i]
        var weight := float(good.get("weight", 0.0))
        var amount := float(good.get("amount", 0.0))
        if weight <= 0.0 or amount <= 0.0:
            continue
        _write_cargo(band, rows, String(good.get("key", "")),
            _cargo_floor(maxf(amount - (mass - cap) / weight, 0.0)))
        rows = _trade_cargo_rows(band)

## What the composed manifest weighs, through the ONE shared expression
## (`DetailFormat.shipment_mass`) — the in-flight `Carrying:` row prices the same pack with it, so the
## meter a player sends against and the row they watch afterwards cannot disagree. This half only
## splits the sheet's mixed row list into the three accounts that expression takes.
##
## **THE SPLIT IS BY ROW KEY, and the hay term is not optional** (issue #590): a manifest with a bale
## in it priced without `carry_fodder_weight` reads LIGHTER than the sim will weigh
## it, so the meter clears a load the server then refuses — the exact failure the material lever
## ships to prevent, one account over.
func _trade_manifest_mass(band: Dictionary, rows: Array) -> float:
    var food := 0.0
    var fodder := 0.0
    var material_load := 0.0
    for row_variant in rows:
        var row: Dictionary = row_variant as Dictionary
        var amount := float(row.get("amount", 0.0))
        if bool(row.get("is_material", false)):
            material_load += amount * MaterialCarry.weight_of(String(row.get("id", "")))
        elif String(row.get("key", "")) == TRADE_FODDER_ROW_KEY:
            fodder += amount
        else:
            food += amount
    return DetailFormat.shipment_mass(food,
        fodder, float(band.get("carry_fodder_weight", 0.0)),
        material_load)

## `party_workers × carry_per_worker` — the SHIPMENT pack, never the hunt one. The
## wire number is the sim's RESOLVED per-worker carry (issue #626), so this product is the whole of the
## client's share of the rule. A band publishing no carry number answers 0, which the meter renders as
## an unknown ceiling rather than as a cap of zero that would refuse every manifest.
func _trade_carry_cap(band: Dictionary) -> float:
    # A pay-to-stay payment is sent later with as many workers as its load needs, up to the band's whole work pool
    # (the sim's `payment_workers`), so its cap is independent of the envoy stepper. Peace goods walk WITH the envoy, whose party is worked out from them (`peace_party_for`).
    var carriers := _send_expedition_count
    if _warn_sheet == HudWarnVocab.SHEET_STAY:
        carriers = MilitiaCard.working_age_of(band)
    elif _warn_sheet == HudWarnVocab.SHEET_PEACE:
        # The peace party is sized from the goods, so a good's ceiling is what the band's free hands could carry together.
        carriers = _band_labor.orderable_hands(band)
    return float(carriers) * float(band.get("carry_per_worker", 0.0))

## **THE PACK METER** — `Pack` on the left, `12.0 of 40.0 carried` on the right, a bar below that
## goes WARN when the pack is full and the figure DANGER if it is ever over. `TRADE_MASS_METER_META`
## rides the figure.
func _build_pack_meter(mass: float, cap: float) -> VBoxContainer:
    var meter := VBoxContainer.new()
    meter.add_theme_constant_override("separation", HudWorkVocab.WORKER_STEPPER_SEPARATION)
    var head := HBoxContainer.new()
    var key := Label.new()
    key.text = HudComposeVocab.TRADE_PACK_LABEL
    key.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    key.add_theme_color_override("font_color", HudStyle.INK_DIM)
    head.add_child(key)
    var figure := Label.new()
    figure.text = HudComposeVocab.TRADE_PACK_CARRIED_FORMAT % [
        HudCraftingVocab.BATCH_AMOUNT_FORMAT % mass, HudCraftingVocab.BATCH_AMOUNT_FORMAT % cap]
    figure.add_theme_color_override("font_color",
        HudStyle.DANGER if cap > 0.0 and mass > cap + CARGO_RESIDUE_EPSILON else HudStyle.INK)
    figure.set_meta(TRADE_MASS_METER_META, true)
    head.add_child(figure)
    meter.add_child(head)
    var bar := ProgressBar.new()
    bar.show_percentage = false
    bar.min_value = 0.0
    bar.max_value = 1.0
    bar.value = clampf(mass / cap, 0.0, 1.0) if cap > 0.0 else 0.0
    bar.custom_minimum_size = Vector2(0.0, HudComposeVocab.TRADE_PACK_BAR_HEIGHT)
    bar.add_theme_stylebox_override("background", _pack_bar_stylebox(HudStyle.LINE_SOFT))
    bar.add_theme_stylebox_override("fill", _pack_bar_stylebox(
        HudStyle.WARN if _trade_pack_is_full(mass, cap) else HudStyle.SIGNAL))
    bar.set_meta(TRADE_PACK_BAR_META, _trade_pack_is_full(mass, cap))
    meter.add_child(bar)
    return meter

static func _pack_bar_stylebox(color: Color) -> StyleBoxFlat:
    var box := StyleBoxFlat.new()
    box.bg_color = color
    box.set_corner_radius_all(HudComposeVocab.TRADE_PACK_BAR_RADIUS)
    return box

## The manifest as the command's own repeated tail: one `{id, is_material, amount}` line per LOADED
## row, in the order the sheet lists them. Rows at zero are dropped — a line naming no quantity is not
## a line the player asked for.
##
## **`id` IS WHAT NAMES THE ACCOUNT**, and it carries the whole distinction for the commodity rows:
## `HudConst.STORE_ITEM_PROVISIONS` becomes the command's `food` token and `HudConst.CARGO_ITEM_FODDER`
## its `fodder` one (`Main.format_send_trade_expedition`). `is_material` only says whether the id is a
## material id, which since issue #590 no longer settles which store a line draws from.
func _trade_manifest_lines(rows: Array) -> Array:
    var lines: Array = []
    for row_variant in rows:
        var row: Dictionary = row_variant as Dictionary
        var amount := float(row.get("amount", 0.0))
        if amount <= 0.0:
            continue
        lines.append({
            "id": String(row.get("id", "")),
            "is_material": bool(row.get("is_material", false)),
            "amount": amount,
        })
    return lines

## Empty the manifest. **It goes with the verb**: cargo loaded for a shipment the player cancelled is
## not cargo they asked to send now, and the next composing act would inherit it without ever being
## shown.
func _clear_trade_manifest() -> void:
    _trade_food = 0.0
    _trade_fodder = 0.0
    _trade_materials = {}
    _trade_open_goods = {}
    # The typed field's focus belongs to the composing act too: a key remembered past the manifest it
    # named would have the NEXT composition open with a field grabbing the keyboard unasked.
    _forget_cargo_field_focus()


# ---- the pending BAND VERB (issue #529) -------------------------------------

## **REGISTER THE BAND VERBS ON THE PANEL'S ACTION BAR** — every entry of `HudComposeVocab.BAND_VERBS`,
## in order, AHEAD of the panel's own `⚒` / `▲` (which the panel registers when it builds). Each one's
## `enabled` is `verb_enabled` against the panel band, the same predicate the drawer's verb row asks, and
## a press comes back on `action_invoked` into `dispatch_verb` — the drawer's row calls the same one.
func _register_band_verbs() -> void:
    if _panel == null:
        return
    for i in range(HudComposeVocab.BAND_VERBS.size()):
        var verb: Dictionary = HudComposeVocab.BAND_VERBS[i]
        var mission := String(verb[HudComposeVocab.VERB_KEY_MISSION])
        _panel.register_action(StringName(verb[HudComposeVocab.VERB_KEY_ID]),
            String(verb[HudComposeVocab.VERB_KEY_GLYPH]), String(verb[HudComposeVocab.VERB_KEY_TOOLTIP]),
            func() -> bool: return not _is_aggregate_page() and verb_enabled(mission, _band_labor.panel_band()),
            HudSprites.for_mark(String(verb[HudComposeVocab.VERB_KEY_MARK])), i,
            # The face's hover follows the same gate: the band's reasons LEAD it while it is greyed,
            # and the faction subject — the predicate's other conjunct — says so in its own words.
            func() -> String: return HudWidgets.disabled_tooltip(
                    PackedStringArray([HudComposeVocab.VERB_BLOCKED_FACTION_VIEW]),
                    String(verb[HudComposeVocab.VERB_KEY_TOOLTIP])) \
                if _is_aggregate_page() else verb_tooltip(mission, _band_labor.panel_band()))

## A press on the panel's action bar. Only the verbs are answered here — the `⚒` / `▲` have their own
## named relays (`production_requested` / `knowledge_requested`).
func _on_panel_action_invoked(id: StringName) -> void:
    var verb := HudComposeVocab.verb_for_id(id)
    if verb.is_empty() or _is_aggregate_page():
        return
    dispatch_verb(String(verb[HudComposeVocab.VERB_KEY_MISSION]), _band_labor.panel_band())

## **CAN `band` DO THIS VERB RIGHT NOW?** The one predicate both surfaces ask, carried over from the
## parties footer it replaced: the three expeditions want IDLE workers (a party is staffed out of the
## unassigned), a split wants WORKERS (it divides the band, and an assignment lapses with the person who
## held it), and Move wants only a band.
func verb_enabled(mission: String, band: Dictionary) -> bool:
    return verb_block_reasons(mission, band).is_empty()

## **WHY `band` CANNOT DO THIS VERB — THE GATE ITSELF, returning its reasons.** `verb_enabled` is this
## list being empty, so the greyed face and the sentence explaining it are one test and cannot drift
## (`selection-card.md` → "A DISABLED CONTROL SAYS WHY"). One plain clause per failed condition, each
## saying what to do; `[]` when the verb is available.
func verb_block_reasons(mission: String, band: Dictionary) -> PackedStringArray:
    var reasons := PackedStringArray()
    if band.is_empty():
        reasons.append(HudComposeVocab.VERB_BLOCKED_NO_BAND)
        return reasons
    if not HudConst.is_player_unit(band):
        reasons.append(HudComposeVocab.VERB_BLOCKED_NOT_PLAYER)
        return reasons
    if bool(band.get("is_expedition", false)):
        reasons.append(HudComposeVocab.VERB_BLOCKED_PARTY)
        return reasons
    match mission:
        HudComposeVocab.VERB_MISSION_MOVE:
            pass
        HudComposeVocab.COMPOSE_MISSION_SPLIT:
            if _split_worker_pool(band) <= 0:
                reasons.append(HudComposeVocab.VERB_BLOCKED_SPLIT_NO_WORKERS)
        _:
            if _band_labor.orderable_hands(band) <= 0:
                var verb := HudComposeVocab.verb_for_mission(mission)
                reasons.append(HudComposeVocab.VERB_BLOCKED_NO_IDLE_FORMAT
                    % String(verb.get(HudComposeVocab.VERB_KEY_ACTION, mission)))
    return reasons

## The verb face's hover for `band`: its name alone when it can act, else its reasons first
## (`HudWidgets.disabled_tooltip`). Both surfaces' faces read it — the drawer's verb row when it builds,
## the panel's action bar through `register_action`'s live tooltip.
func verb_tooltip(mission: String, band: Dictionary) -> String:
    var verb := HudComposeVocab.verb_for_mission(mission)
    return HudWidgets.disabled_tooltip(verb_block_reasons(mission, band),
        String(verb.get(HudComposeVocab.VERB_KEY_TOOLTIP, "")))

## **THE ONE DISPATCH** — the panel's action bar and the drawer's verb row both call it, with the band
## each surface is about. A verb pressed over a pending one replaces it.
##
## - **Move** arms the destination pick; the click is the order (`TargetingController.begin_move_band`).
## - **Scout / Deny / Trade / Split** open the verb's SHEET on the band's own hex: the band is selected
##   there through the ordinary band-selection path, so the sheet shows in that band's drawer. The
##   target, where the verb has one, is the sheet's LAST step — its send arms the map pick
##   (`_build_verb_send`) and the valid click commits.
func dispatch_verb(mission: String, band: Dictionary) -> void:
    if not verb_enabled(mission, band):
        return
    _reset_verb_state()
    _targeting.disarm_verb_picks()
    var live := _band_labor.player_band_by_entity(int(band.get("entity", -1)))
    if live.is_empty():
        live = band
    band_verb_opened.emit(mission)
    if mission == HudComposeVocab.VERB_MISSION_MOVE:
        _targeting.begin_move_band(live)
        rerender()
        return
    _compose.open_verb(mission, int(live.get("entity", ComposeState.NO_BAND_ENTITY)),
        int(live.get("band_id", HudConst.NO_BAND_ID)), SourceForecast.band_tile(live))
    _select_band_on_map(live)
    rerender()

## Is a verb pending? The drawer asks it to keep a player-band selection from taking the panel's
## subject away from the band the verb is FOR — see `holds_panel_subject`.
func has_pending_verb() -> bool:
    return _compose.has_verb()

## **WHILE A VERB IS PENDING THE PANEL STAYS ON THE BAND IT IS FOR**, so a selection made elsewhere while
## its sheet is open cannot put a different band on the panel under a sheet composing for this one.
## While a sheet seats its band from a tribe or city page, the map's answer is no pick of the player's and the page stands.
func holds_panel_subject() -> bool:
    if _seating_sheet:
        return true
    return _compose.has_verb() \
        and _compose.verb_band_entity() == int(_band_labor.panel_band().get("entity", -1))

## Is a verb OPEN — its sheet showing in its band's drawer?
func verb_is_open() -> bool:
    return _compose.verb_has_target()

## The hex the open verb's sheet is anchored to — its band's own.
func verb_target() -> Vector2i:
    return _compose.verb_target()

## The band a pending verb is FOR — live from the roster, `{}` when none is pending or it has gone.
func verb_band() -> Dictionary:
    if not _compose.has_verb():
        return {}
    return _band_labor.player_band_by_entity(_compose.verb_band_entity())

## **THE SELECTION MOVED — does the pending sheet survive it?** Called by every player-made selection
## change (`HudLayer`'s `show_*` / `clear_selection`), never by the per-snapshot restate. The sheet is
## anchored to its band's hex, so a selection landing anywhere else drops it, and its armed pick with
## it. A targeting click never reaches here: it commits without selecting (`MapView.targeting_clicked`).
func note_selection_tile(tile_info: Dictionary) -> void:
    if not _compose.verb_has_target():
        return
    var tile := Vector2i(int(tile_info.get("x", -1)), int(tile_info.get("y", -1)))
    if tile == _compose.verb_target():
        return
    # No re-render: every caller renders the drawer for the new selection straight after, and that
    # render takes the sheet down (`SubjectDrawerController.render_subject_drawer`).
    _reset_verb_state()
    _targeting.disarm_verb_picks()

## **THE SELECTION MOVED OFF THE VERB'S BAND — even on its own hex.** Called by every player-made
## OCCUPANT selection (`HudLayer`'s unit / herd / land picks and `clear_selection`) with the unit now
## selected, `{}` for none. The sheet mounts only while the selected unit IS the verb's band
## (`SubjectDrawerController._verb_form_matches`), so a verb kept alive past that point would be a
## hidden form whose highlight, click capture and Esc claim all stayed live. Cycling to the hex's land
## or a herd therefore ends the verb by the same path leaving the hex does. The TILE-level half is
## `note_selection_tile`, which cannot decide this: a map click selects the hex before its occupant.
func note_selection_occupant(unit: Dictionary) -> void:
    if _seating_sheet or not _compose.has_verb():
        return
    if int(unit.get("entity", -1)) == _compose.verb_band_entity():
        return
    _reset_verb_state()
    _targeting.disarm_verb_picks()

## The player backed out of the verb's armed pick (Esc, right-click, the banner's Cancel). **Only the
## pick is cancelled**: the sheet stays open with its values and its send un-armed, and a second Esc
## closes it (`Main.escape_claimant`'s `ESC_VERB_FORM`).
func on_verb_pick_cancelled() -> void:
    rerender()

## **BUILD THE PENDING VERB'S SHEET** for the drawer showing its band — the sheet the verb's mission
## names, under a line stating the verb and the band that carries it out. `null` when no verb is open or
## its band has gone. The drawer decides WHETHER this selection is the band; this only builds.
func build_verb_form() -> Control:
    if not _compose.verb_has_target():
        return null
    var band := verb_band()
    if band.is_empty():
        return null
    var mission := _compose.verb_mission()
    var verb := HudComposeVocab.verb_for_mission(mission)
    var form := VBoxContainer.new()
    form.name = HudWidgets.VERB_FORM_NAME
    form.set_meta(HudWidgets.VERB_FORM_META, mission)
    form.add_theme_constant_override("separation", HudWorkVocab.ZONE_BLOCK_SEPARATION)
    var verb_name := mission
    if mission == HudComposeVocab.COMPOSE_MISSION_STATION:
        verb_name = HudComposeVocab.STATION_SHEET_NAME
    elif mission == HudDealingsVocab.COMPOSE_MISSION_DEALING:
        verb_name = HudDealingsVocab.SHEET_NAME
    # The treaty and peace sheets are the whole people's, so they name no band here; their title says what and to whom.
    if not [HudDealingsVocab.COMPOSE_MISSION_TREATY, HudWarnVocab.COMPOSE_MISSION_WARN].has(mission):
        form.add_child(HudWidgets.alloc_section_label(HudComposeVocab.VERB_FORM_HEADER_FORMAT % [
            String(verb.get(HudComposeVocab.VERB_KEY_TOOLTIP, verb_name)), HudFormat.band_name(band)]))
    form.add_child(_build_compose_sheet(band, _band_labor.orderable_hands(band)))
    _verb_form_node = form
    # **THE SHEET SCROLLS INSIDE THE DRAWER, so it keeps a gutter the scrollbar's width on its right**,
    # reserved unconditionally (as `StartingLoadoutPanel._scroll_gutter` does) so a sheet that grows
    # past the cap does not put the bar over its right-aligned values or jump its width.
    var gutter := MarginContainer.new()
    gutter.add_theme_constant_override("margin_right", _scrollbar_gutter())
    gutter.add_child(form)
    return gutter

## The vertical scrollbar's own width at the active theme - the room a scrolling card reserves.
func _scrollbar_gutter() -> int:
    var bar := VScrollBar.new()
    var width := int(ceil(bar.get_combined_minimum_size().x))
    bar.free()
    return width

## **TAKE THE MOUNTED SHEET OFF ITS HOST, SYNCHRONOUSLY, INSIDE THE CARGO-FIELD TEARDOWN WINDOW.** The
## drawer calls this before it clears the host the sheet sits in. A focused cargo field fires
## `focus_exited` when it leaves the tree, and a deferred free would fire it AFTER the rebuild — where it
## would commit the dying row's stale text and re-render, and the re-render would restore focus to the
## new row and free it again. `_trade_cargo_zones_rebuilding` is what makes that exit a teardown.
func detach_verb_form() -> void:
    if _verb_form_node == null or not is_instance_valid(_verb_form_node):
        _verb_form_node = null
        return
    var parent := _verb_form_node.get_parent()
    _trade_cargo_zones_rebuilding = true
    if parent != null:
        parent.remove_child(_verb_form_node)
    _trade_cargo_zones_rebuilding = false
    _verb_form_node.queue_free()
    _verb_form_node = null

## **CLOSE THE PENDING VERB** — the sheet's `✕`, a send, a cancelled pick. Every piece of the composing
## act goes together, and any armed pick comes down with it, so a banner can never outlive its verb.
func close_verb_form() -> void:
    _reset_verb_state()
    _targeting.disarm_verb_picks()
    rerender()

## Every field of the composing act, reset as one. No render, no targeting: callers inside a render
## (`render_band`, `render_faction`) use it directly.
func _reset_verb_state() -> void:
    _compose.clear_verb()
    _split_workers = 1
    _send_expedition_count = HudConst.WORKER_STEP
    # The Deny sheet's prey, the Trade sheet's destination and their map highlight go with the verb (`clear_party_quarry` also resets
    # the composed kit).
    _compose.clear_party_quarry()
    _trade_destination = HudConst.NO_BAND_ID
    _station_host = HudConst.NO_BAND_ID
    # …and the diplomacy sheets' choices: a gift mode, an ask list or a strangers order composed for a
    # sheet the player cancelled are not choices they made for the next one.
    _trade_mode = HudDealingsVocab.TRADE_MODE_GIFT
    _propose_ask = {}
    _strangers_order = HudDealingsVocab.STRANGERS_KEEP
    _dealing_sheet_id = 0
    _dealing_sheet_mode = ""
    _dealing_other_leg = {}
    _dealing_terms = {}
    _treaty_people = HudConst.NO_FACTION_ID
    _treaty_draft = {}
    _warn_sheet = ""
    _warn_source = {}
    _warn_people = HudConst.NO_FACTION_ID
    _warn_band = HudConst.NO_BAND_ID
    _warn_turns = 0
    _warn_dealing_id = 0
    _warn_their_leg = {}
    _targeting.clear_preselect()
    # …and the manifest with it: goods loaded for a shipment the player cancelled are not goods they
    # asked to send. `_clear_trade_manifest` carries the pairing rule.
    _clear_trade_manifest()

## Injected by `HudLayer` once the selection drawer exists — see `_rerender_drawer_fn`.
func set_drawer_rerender(fn: Callable) -> void:
    _rerender_drawer_fn = fn

# ---- badges -----------------------------------------------------------------

## Push the narrow shell's tab badges: Work carries its attention count (hot) or its source count,
## Parties its size (hot while any party is awaiting orders). Band carries none — it is always there.
func _push_zone_badges(band: Dictionary) -> void:
    if _panel == null:
        return
    var models := _work_source_models(band)
    var attention: Array = models.filter(func(m): return bool(m["attention"]))
    _panel.set_tab_badge(BandCityPanel.ZONE_BAND, "", false)
    _panel.set_tab_badge(BandCityPanel.ZONE_ARMY, "", false)
    _panel.set_tab_badge(BandCityPanel.ZONE_WORK,
        str(attention.size()) if not attention.is_empty() else str(models.size()),
        not attention.is_empty())
    # A shipment is the Trade tab's end to end: the Parties zone lists, counts and badges everything out
    # but its trade parties (`HudBandLaborState.band_zone_parties`).
    var parties := _band_labor.band_zone_parties(band)
    var awaiting := false
    for exp in parties:
        if HudFormat.awaits_orders(exp):
            awaiting = true
    _panel.set_tab_badge(BandCityPanel.ZONE_PARTIES,
        str(parties.size()) if not parties.is_empty() else "", awaiting)
    # Trade carries what waits on THIS band's answer (hot: the window is one turn), else how many trade
    # items it waits on, and nothing at none.
    _push_trade_badge(int(band.get("band_id", HudConst.NO_BAND_ID)))
    # Peoples carries the treaty proposals awaiting this band's answer (hot), else how many ties the band
    # holds, parked included, and nothing at none.
    _push_peoples_badge(int(band.get("band_id", HudConst.NO_BAND_ID)))
    # Stores carries how many goods are short (hot when any is hungry).
    var short_rows := HudStoresVocab.short_rows(band)
    var any_hungry := not short_rows.is_empty() and HudStoresVocab.is_hungry(short_rows[0])
    _panel.set_tab_badge(BandCityPanel.ZONE_STORES,
        str(short_rows.size()) if not short_rows.is_empty() else "", any_hungry)

## **THE STORES ZONE** (#1075): `BandStoresView`'s blocks for this band. `names` is the roster's item names.
func build_stores_zone(band: Dictionary) -> Control:
    return BandStoresView.build_zone(band, _item_display_names, _band_labor.current_turn(), _stores_callbacks())

## What the Stores rows can do, wired to the supply controller (`set_supply`): open the sheet, set a goal, send.
func _stores_callbacks() -> Dictionary:
    if _supply == null:
        return {}
    return {
        "open": func(band: Dictionary, good: String) -> void: _supply.open_row(band, good, _open_order_sheet),
        "leads": func(band: Dictionary, good: String) -> bool: return _supply.row_leads(band, good),
        "send": func(band: Dictionary) -> void: _supply.open_sheet(band, SupplyController.MODE_SEND, ""),
        "goal": func(band: Dictionary, good: String, value: int) -> void: _supply.send_goal(band, good, value),
        "moved": func(band: Dictionary) -> Array: return _supply.moved_this_turn(band),
        "band_name": func(band_id: int) -> String: return _supply.band_name_of(band_id),
        "count_names": func() -> Dictionary: return _supply.count_names(),
    }

var _supply: SupplyController = null
var _leaders: LeaderController = null

## A Stores row's order outcome: the same sheet the Work tab's order opens.
func _open_order_sheet(band: Dictionary, kind: String) -> void:
    if _orders != null:
        _orders.open_sheet(band, kind)

func set_supply(controller: SupplyController) -> void:
    _supply = controller

## Bring the Stores tab/zone forward (the Work tab's goal link).
func show_stores_tab() -> void:
    if _panel != null:
        _panel.set_active_tab(BandCityPanel.ZONE_STORES)

## Recall the selected in-flight expedition (folds it home). Emits recall_expedition_requested;
## Main formats the `recall_expedition …` command.
func _on_recall_expedition_pressed(expedition: Dictionary) -> void:
    if expedition.is_empty():
        return
    # A detached party is a band too, and `recall_expedition <faction> <expedition_band_id>` names it
    # by the same durable id — never its ECS entity bits.
    emit_signal("recall_expedition_requested", {
        "faction": int(expedition.get("faction", HudConst.PLAYER_FACTION_ID)),
        "expedition_band_id": int(expedition.get("band_id", HudConst.NO_BAND_ID)),
    })

## Split the panel's band in two. Emits split_band_requested; Main formats the `split_band …`
## command.
func _on_split_band_pressed(band: Dictionary, workers: int) -> void:
    if band.is_empty() or workers <= 0:
        return
    # Same handle rule as the recall above: `split_band <faction> <band> <workers>` names the band by
    # its durable BandId — never its ECS entity bits, which the server would resolve to nothing at
    # all, silently. `cargo xtask command-guard` is what asserts it.
    emit_signal("split_band_requested", {
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "band_id": int(band.get("band_id", HudConst.NO_BAND_ID)),
        "workers": workers,
    })

## Render a player band's detail + labor allocation into the dockable Band/City panel and
## populate its header/cycler. The single place the panel's subject is set — shared by roster/map
## selection (`_render_occupant_drawer`) and the per-snapshot refresh (`refresh_snapshot`), so
## the panel is a persistent command center that survives selection changes.
func render_band(unit: Dictionary) -> void:
    if _panel == null or unit.is_empty():
        return
    # Leaving the faction page is a subject change like any other, so the composing act it interrupted
    # is closed on the way back the same way a band-to-band cycle closes one. The page itself composes
    # nothing, but the player may have opened a sheet, cycled away to read the rollup and cycled back.
    if _panel_is_faction:
        _faction_highlight_key = ""
        _panel_is_faction = false
    _tribe_page_id = HudTribeVocab.NO_TRIBE
    _city_page_id = HudTribeVocab.NO_CITY
    # A pending verb is FOR a band (a quarry's travel time, a party's idle ceiling and a manifest's
    # stores are all that band's), so the panel moving to ANOTHER band ends it. Reset inline rather than
    # through `close_verb_form`, which re-renders, and this IS the render.
    if _compose.has_verb() and int(unit.get("entity", -1)) != _compose.verb_band_entity():
        _reset_verb_state()
        _targeting.disarm_verb_picks()
    # DEEP-COPY the subject: the panel band must NOT alias the selection's unit dict (the
    # selection path passes it in). The panel persists across selection changes, so it needs its
    # own stable copy — a later selection swap (or an in-place edit of the selection's unit dict)
    # must not mutate or blank it. The zone closures below also capture this stable copy, so they
    # keep targeting the panel band regardless of the current selection.
    _band_labor.set_panel_band(unit.duplicate(true))
    # **THE LAYOUT IS DECLARED BEFORE THE ZONES ARE BUILT**, and the order is load-bearing: the shell
    # threshold is a sum over the declared zones, so arriving from the four-zone faction page can flip
    # the shell — and every builder below pages against `zone_size()`, which the flip moves.
    _panel.set_zone_layout(BAND_ZONE_LAYOUT)
    _panel.set_page_key(BAND_PAGE_KEY_FORMAT % int(unit.get("entity", -1)))
    # No tint-context reset here either: `_build_vitals_label` (inside the band zone below) builds its
    # own `DetailFormat.Context` per render, so the context cannot survive from the previous one.
    # The zone contents. Ownership passes to the panel, which frees the previous render's zones
    # and parents these into whichever shell (wide columns / narrow tabs) its width selected.
    # **THE ONE WINDOW IN WHICH A CARGO FIELD'S `focus_exited` IS TEARDOWN** — see
    # `_trade_cargo_zones_rebuilding`. Set around exactly this call because this is where the old
    # zones are detached, and cleared immediately after, so no early return can strand it.
    _trade_cargo_zones_rebuilding = true
    # **WHICH SHELL THE TRADE CONTENT IS AUTHORED FOR** is read once, here, before either builder that
    # places it runs — `build_parties_zone` appends it on a wide shell, and only a narrow one is handed
    # a Trade zone of its own.
    _trade_wide = _panel.is_wide_shell()
    var zones := {
        BandCityPanel.ZONE_BAND: build_band_zone(_band_labor.panel_band()),
        BandCityPanel.ZONE_WORK: build_work_zone(_band_labor.panel_band()),
        BandCityPanel.ZONE_PARTIES: build_parties_zone(_band_labor.panel_band(), _trade_wide, _trade_wide),
        BandCityPanel.ZONE_STORES: build_stores_zone(_band_labor.panel_band()),
    }
    # The Peoples roster moves on the same flip and reads the same record: a tab of its own in the
    # narrow shell, a section after Trade's under Parties in the wide one.
    if not _trade_wide:
        zones[BandCityPanel.ZONE_TRADE] = build_trade_zone(_band_labor.panel_band())
        zones[BandCityPanel.ZONE_PEOPLES] = build_peoples_zone(_band_labor.panel_band())
    _panel.set_zones(zones)
    _trade_cargo_zones_rebuilding = false
    _push_zone_badges(_band_labor.panel_band())
    # Header: settlement stage + name + stage label. The stage `id` is the panel's sprite key
    # (bundled art), the `icon` its emoji fallback for a stage with no art; both already flow
    # onto the marker/cohort dict. A missing stage falls back to a neutral glyph.
    var stage_view := HudFormat.settlement_stage_view(_band_labor.panel_band())
    var stage_id := String(stage_view["id"])
    var glyph := String(stage_view["icon"])
    var stage_label := String(stage_view["label"])
    var index := _index_of_player_band(int(_band_labor.panel_band().get("entity", -1)))
    _panel.set_header(stage_id, glyph, TribeRoster.qualified_band_name(_band_labor.panel_band()), stage_label,
        _panel_position_label(_band_labor.panel_band()),
        HudStyle.LEVEL_WARD if TribeRoster.is_ward(_band_labor.panel_band()) else HudStyle.LEVEL_BAND)
    _push_band_cycler(_band_labor.panel_band(), index)
    _push_breadcrumb(_band_labor.panel_band())
    # A band HAS a tile, and its `band` zone is a band's, so both header affordances come back on. Both
    # setters early-out on an unchanged value, so a band-to-band cycle costs nothing.
    _panel.set_subject_jumpable(true)
    # `set_zones` above already flipped the panel to band-present; just make sure it is shown.
    _panel.set_shown(true)
    # The verbs' `enabled` predicates read the band this render just installed.
    _panel.refresh_actions()

## Render the FACTION PAGE — the all-band rollup pinned as the cycler's first entry (issue #450).
##
## It fills the SAME three zones a band does, one scale up: `band` is who the faction is and what it
## holds, `work` is the whole workforce plus where those hands are and what the faction knows, and
## `parties` is everyone who is out. The arithmetic is `FactionRollup`'s — an all-`static` layer, this
## page carrying no state of its own — and every total it prints is a SUM over the per-band answers,
## so a band's page and this one cannot disagree about a number.
##
## **`_band_labor.panel_band()` IS DELIBERATELY LEFT ALONE.** It is what the cycler walks back into, so
## cycling faction → next returns to the band the player was reading rather than to the roster's first,
## and `_resolve_panel_band` still has a subject to re-resolve when the page is left.
func render_faction() -> void:
    if _panel == null or _band_labor.player_bands().is_empty():
        return
    _panel_is_faction = true
    _tribe_page_id = HudTribeVocab.NO_TRIBE
    _city_page_id = HudTribeVocab.NO_CITY
    # A pending verb belongs to the BAND it was pressed for, so leaving that band for this page ends it
    # — the identical rule `render_band` applies to a band-to-band cycle.
    if _compose.has_verb():
        _reset_verb_state()
        _targeting.disarm_verb_picks()
    # The page has no band to act, so every verb on the bar greys (`_register_band_verbs`).
    _panel.refresh_actions()
    # …and the Trade tab's list popover, which belongs to the band being left.
    _trade.dismiss()
    # This page builds no work BOARD, so the re-page path must have nothing to re-page: `_on_zones_resized`
    # would otherwise rebuild the previous band's board into a host `set_zones` is about to free.
    # **AND THE INSPECTOR'S CARD COMES DOWN WITH IT** — it lives outside the panel,
    # it is pinned to a row of the band being left, and no zone rebuild on this page would reach it.
    close_work_inspector()
    _work_zone_host = null
    _work_zone_band = {}
    # The faction's alerts, read from the ONE model the turn orb reads — so the orb, the map and this
    # page can never disagree about which band needs the player.
    var attention := _attention.build_band_attention(
        _band_labor.player_bands(), _band_labor.player_expeditions())
    # FOUR zones here (the army is the fourth), declared BEFORE the builders run — see
    # `render_band`.
    _panel.set_zone_layout(FACTION_ZONE_LAYOUT)
    _panel.set_page_key(FACTION_PAGE_KEY)
    _panel.set_zones({
        # Every zone of this page is a column of BLOCKS the panel flows (bottom dock) or stacks (side dock).
        BandCityPanel.ZONE_BAND: _faction_band_zone_column(),
        BandCityPanel.ZONE_WORK: _faction_work_zone_column(attention),
        # **THE PARTIES ROW'S JUMP GOES TO THE HOME BAND, which is what the row is NAMED for.** A
        # party's own tile means nothing without the map and there is nothing to DO to a party from
        # here — acting on it means cycling to the band it left, so that is where its link lands. The
        # row's TOGGLE still keys on the party (`FactionRollup.build_parties_zone`).
        BandCityPanel.ZONE_PARTIES:
            FactionRollup.build_parties_zone(_band_labor, _herd_label_for_id,
                attention, _faction_open_row, _toggle_faction_row, jump_to_band_entity),
        BandCityPanel.ZONE_ARMY: _faction_army_zone_column(),
        BandCityPanel.ZONE_LEADERS: _leaders.tab_column() if _leaders != null else HudWidgets.make_zone_column(),
    })
    _push_faction_zone_badges()
    _reveal_faction_target()
    # No stage id ⇒ no bundled art resolves and the emoji stands; the band count takes the stage word's
    # slot, and the empty position label hides the coordinate slot outright.
    _panel.set_header("", HudFormat.FACTION_PAGE_GLYPH, HudFormat.faction_page_title(),
        _faction_subtitle(), "", HudStyle.LEVEL_PEOPLE)
    _panel.set_cycler(FACTION_CYCLER_INDEX, _cycler_count())
    _push_breadcrumb({})
    # A faction has no tile to jump to. (The narrow shell's first tab reads `Faction` rather than
    # `Band` because `FACTION_ZONE_LAYOUT` says so — a subject names its own zone labels.)
    _panel.set_subject_jumpable(false)
    _panel.set_shown(true)

## **THE FACTION PAGE'S WORK ZONE** (`.claude/rules/client/band-city-panel.md`): the HANDS block, NEEDS YOU and BUILDING NOW (all
## read off models the band surfaces and the turn orb already answer), then the WORK list - by band (`TribePage` in faction mode, a
## folding box per band whose opened rows are `_build_tribe_band_rows`) or by work (`_faction_by_work_blocks`). `attention` is the
## array the turn orb reads.
func _faction_work_zone_column(attention: Array) -> VBoxContainer:
    var by_owner := FactionRollup.group_attention(attention)
    var bands := _band_labor.player_bands()
    var page := TribePage.new()
    page.faction_mode = true
    page.labor = _band_labor
    page.members = bands
    page.name_of = func(band: Dictionary) -> String: return HudFormat.band_name(band)
    page.open_folds = _tribe_open_folds
    page.on_changed = _on_faction_fold_changed
    page.on_open_band = func(band: Dictionary) -> void: _select_band_on_map(band)
    page.build_rows = _build_tribe_band_rows
    page.works_of = func(band: Dictionary) -> Array:
        return TribeRoster.works(TribeRoster.members(bands, TribeRoster.tribe_id_of(band))) \
            if TribeRoster.is_member(band) else []
    page.severity_of = func(band: Dictionary) -> String:
        return FactionRollup.worst_severity(by_owner.get(int(band.get("entity", -1)), []))
    page.split_blocks = _panel.is_wide_shell()
    page.work_zone_width = _panel.zone_size(BandCityPanel.ZONE_WORK).x
    page.work_mode = _faction_work_mode
    page.on_mode = func(mode: StringName) -> void:
        _faction_work_mode = mode
        rerender()
    page.build_by_work = _faction_by_work_blocks
    page.lead_blocks = _faction_lead_blocks(attention, bands)
    page.build_group = func(unit: Dictionary, zone_width: float) -> Control:
        return _faction_group_column(unit, zone_width, page.severity_of)
    page.on_open_group = func(unit: Dictionary) -> void:
        if String(unit[TribeRoster.SUBJECT_KIND]) == TribeRoster.SUBJECT_CITY:
            render_city(int(unit[TribeRoster.UNIT_ID]))
        else:
            render_tribe(int(unit[TribeRoster.UNIT_ID]))
    return page.build_work_zone()

## **AN OPENED CITY OR TRIBE ON THE FACTION PAGE**: the city page's / tribe page's own Work content (`_group_work_page`), as a
## column of blocks - a city's wards with their Focus pickers and `for the city`, then its shared works; a tribe's bands with
## `for the tribe`, then its works - flagged like the top level and folding on keys of their own level.
func _faction_group_column(unit: Dictionary, zone_width: float, severity_of: Callable) -> Control:
    var is_city := String(unit[TribeRoster.SUBJECT_KIND]) == TribeRoster.SUBJECT_CITY
    var page := _group_work_page(unit[TribeRoster.SUBJECT_MEMBERS], int(unit[TribeRoster.UNIT_ID]), is_city)
    page.nested_kind = String(unit[TribeRoster.SUBJECT_KIND])
    page.on_changed = _on_faction_fold_changed
    page.severity_of = severity_of
    page.work_zone_width = zone_width
    return page.build_work_zone()

## The header's second line: the top-level units by kind (`1 city · 2 tribes · 1 band`).
func _faction_subtitle() -> String:
    var counts := {TribeRoster.SUBJECT_CITY: 0, TribeRoster.SUBJECT_TRIBE: 0, TribeRoster.SUBJECT_BAND: 0}
    for unit in TribeRoster.faction_units(_band_labor.player_bands()):
        counts[String(unit[TribeRoster.SUBJECT_KIND])] = int(counts[String(unit[TribeRoster.SUBJECT_KIND])]) + 1
    return HudFormat.faction_page_subtitle(int(counts[TribeRoster.SUBJECT_CITY]),
        int(counts[TribeRoster.SUBJECT_TRIBE]), int(counts[TribeRoster.SUBJECT_BAND]))

func _on_faction_fold_changed() -> void:
    _faction_highlight_key = ""
    rerender()

## The fold key `TribePage._fold_key` gives a band box on the faction page (no tribe id, the faction prefix).
func _faction_fold_key(band: Dictionary) -> String:
    return "%s%d:%d" % [HudTribeVocab.FACTION_FOLD_KEY_PREFIX, HudTribeVocab.NO_TRIBE, int(band.get("band_id", -1))]

## HANDS, NEEDS YOU and BUILDING NOW, in page order.
func _faction_lead_blocks(attention: Array, bands: Array) -> Array[Control]:
    var out: Array[Control] = []
    var hands := {"rows": 0, "building": 0, "idle": 0}
    var food_net := 0.0
    var sources := 0
    for band_variant in bands:
        var band: Dictionary = band_variant
        var split := _band_labor.people_split(band)
        var working := int(split["working"])
        var building := mini(_band_labor.builders_of(band), working)
        hands["rows"] = int(hands["rows"]) + working - building
        hands["building"] = int(hands["building"]) + building
        hands["idle"] = int(hands["idle"]) + int(split["idle"])
        food_net += DetailFormat.band_net_food(band)
        for assignment_variant in HudBandLaborState.labor_assignments_of(band):
            if String((assignment_variant as Dictionary).get("kind", "")) in [SourceForecast.LABOR_KIND_FORAGE,
                    SourceForecast.LABOR_KIND_HUNT, HudConst.LABOR_KIND_EXTRACT, HudConst.LABOR_KIND_TILE]:
                sources += 1
    out.append_array(FactionWorkView.build_hands_blocks(hands, food_net, sources))
    out.append_array(FactionWorkView.build_needs_blocks(_faction_needs_rows(attention),
        _faction_needs_collapsed, func() -> void:
            _faction_needs_collapsed = not _faction_needs_collapsed
            _on_faction_fold_changed(), _faction_pick))
    out.append_array(FactionWorkView.build_building_blocks(_faction_builds(bands),
        _faction_building_collapsed, func() -> void:
            _faction_building_collapsed = not _faction_building_collapsed
            _on_faction_fold_changed(), _faction_pick))
    return out

## One NEEDS YOU row per attention entry - the orb's own array, read and not re-derived. The source tail is the entry's herd or
## patch where it names one (`""` otherwise), so a jump can light the row it is about.
func _faction_needs_rows(attention: Array) -> Array:
    var rows: Array = []
    for entry_variant in attention:
        if not (entry_variant is Dictionary):
            continue
        var entry: Dictionary = entry_variant
        var entity := int(entry.get("owner", AttentionController.OWNER_NONE))
        var band := _band_labor.player_band_by_entity(entity)
        var tail := ""
        if String(entry.get("herd_id", "")) != "":
            tail = "%s:%s" % [SourceForecast.LABOR_KIND_HUNT, String(entry["herd_id"])]
        elif String(entry.get("kind", "")) == HudAttentionVocab.ATTENTION_KIND_UNDER_KEPT_RUNG:
            tail = "%s:%d,%d" % [SourceForecast.LABOR_KIND_FORAGE, int(entry.get("x", -1)), int(entry.get("y", -1))]
            # A patch belongs to the faction, so its entry carries no owner: the band that works it stands in for the jump.
            if band.is_empty():
                band = _band_working_patch(int(entry.get("x", -1)), int(entry.get("y", -1)))
                entity = int(band.get("entity", entity))
        rows.append({"severity": String(entry.get("severity", "")), "label": String(entry.get("label", "")),
            "band_name": TribeRoster.band_label(band) if not band.is_empty() else HudFactionWorkVocab.LAND_BAND_LABEL,
            "plain_name": HudFormat.band_name(band) if not band.is_empty() else HudFactionWorkVocab.LAND_BAND_LABEL,
            "entity": entity, "tail": tail, "jumpable": not band.is_empty()})
    return rows

## The first player band, in roster order, with a forage assignment on the patch at (x, y); `{}` when nobody works it.
func _band_working_patch(x: int, y: int) -> Dictionary:
    for band_variant in _band_labor.player_bands():
        for assignment_variant in HudBandLaborState.labor_assignments_of(band_variant):
            var assignment: Dictionary = assignment_variant
            if String(assignment.get("kind", "")) == SourceForecast.LABOR_KIND_FORAGE \
                    and int(assignment.get("target_x", -1)) == x and int(assignment.get("target_y", -1)) == y:
                return band_variant
    return {}

## **EVERY BUILD IN FLIGHT, AS THE WORK BOARDS ALREADY DRAW IT**: each band's rows are built by the band tab's own producers and the
## build chips (the strips' `WORK_STRIP_META`, kind building / stalled) are read off them, so the verb, the progress and the crew
## are the chip's and cannot differ. The scratch rows are freed. Stalled first, then furthest along.
func _faction_builds(bands: Array) -> Array:
    var out: Array = []
    for band_variant in bands:
        var band: Dictionary = band_variant
        var scratch := _build_tribe_band_rows(band)
        _collect_builds(scratch, band, out)
        scratch.free()
    out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
        var a_stalled := int(a["builders"]) <= 0
        if a_stalled != (int(b["builders"]) <= 0):
            return a_stalled
        if not is_equal_approx(float(a["progress"]), float(b["progress"])):
            return float(a["progress"]) > float(b["progress"])
        return String(a["band_name"]) < String(b["band_name"]))
    return out

func _collect_builds(node: Node, band: Dictionary, out: Array) -> void:
    if node.has_meta(HudWorkVocab.WORK_STRIP_META):
        var strip: Dictionary = node.get_meta(HudWorkVocab.WORK_STRIP_META)
        if String(strip.get(WorkStrip.M_LADDER_KIND, "")) in [WorkStrip.LADDER_BUILDING, WorkStrip.LADDER_STALLED]:
            var row_node: Node = node
            while row_node != null and not row_node.has_meta(HudFactionWorkVocab.ROW_KEY_META):
                row_node = row_node.get_parent()
            var row: Dictionary = strip.get(WorkStrip.M_ROW, {})
            var verb := HudComposeVocab.improvement_running_label(String(row.get("building_policy", "")))
            if verb == "":
                verb = String(row.get("building_name", HudFactionWorkVocab.BUILD_VERB_FALLBACK))
            out.append({
                "band_name": TribeRoster.band_label(band), "entity": int(band.get("entity", -1)),
                "tail": String(row_node.get_meta(HudFactionWorkVocab.ROW_KEY_META)).split("|", true, 1)[1] \
                    if row_node != null else "",
                "verb": verb, "subject": String(row.get("label", row.get("name", ""))),
                "progress": float(strip.get(WorkStrip.M_LADDER_PROGRESS, 0.0)),
                "builders": int(strip.get(WorkStrip.M_BUILDERS, 0)),
                "turns": maxi(int(row.get("build_turns", 0)), 0),
                "texture": HudSprites.for_mark(String(strip.get(WorkStrip.M_LADDER_MARK, ""))),
                "glyph": String(strip.get(WorkStrip.M_LADDER_GLYPH, "")),
            })
    for child in node.get_children():
        _collect_builds(child, band, out)

## A NEEDS YOU or BUILDING NOW row was pressed: open that band's fold in the By band list, light the source's row (when the
## entry names one that is on the board) and ask the page to bring it into view.
func _faction_pick(data: Dictionary) -> void:
    var band := _band_labor.player_band_by_entity(int(data.get("entity", -1)))
    _faction_work_mode = HudFactionWorkVocab.MODE_BY_BAND
    if not band.is_empty():
        for key in TribePage.fold_chain(band):
            _tribe_open_folds[key] = true
    var tail := String(data.get("tail", ""))
    _faction_highlight_key = "%d|%s" % [int(band.get("band_id", HudFactionWorkVocab.ROW_KEY_ANY_BAND)), tail] \
        if tail != "" else ""
    _faction_reveal_pending = true
    rerender()

## **THE BY WORK LIST**: the band tab's sections in its order, each holding EVERY band's rows of that web - built by the SAME row
## builders, each row leading its second line with its band (`_site_row_band_tag`) - sorted by name, the head saying
## `N sources · N working`.
func _faction_by_work_blocks() -> Array:
    var sections: Array = [
        {"title": HudWorkVocab.WORK_SECTION_AGRICULTURE, "rows": []},
        {"title": HudWorkVocab.WORK_SECTION_HUSBANDRY, "rows": []},
        {"title": HudWorkVocab.WORK_SECTION_ROADWORK, "rows": []},
        {"title": HudWorkVocab.WORK_SECTION_GROUNDWORK, "rows": []},
    ]
    for band_variant in _band_labor.player_bands():
        var band: Dictionary = band_variant
        _site_row_band_tag = TribeRoster.band_label(band)
        var models := _work_source_models(band)
        var extract_models := _extract_source_models(band)
        var tile_models := _tile_source_models(band)
        tile_models.append_array(_band_improvement_models(band))
        var roster_models := _roadwork_roster_models(band)
        var roster_unseen := _roadwork_roster_unseen(band, roster_models.size())
        _sort_work_models(models)
        _attach_muster_sources(band, models, extract_models)
        for model_variant in models:
            var model: Dictionary = model_variant
            var web := 0 if String(model["kind"]) == SourceForecast.LABOR_KIND_FORAGE else 1
            (sections[web]["rows"] as Array).append({"name": String(model.get("label", "")),
                "workers": int(model.get("workers", 0)), "band": _site_row_band_tag,
                "node": _tag_row(_build_work_row(band, model), band, model)})
        var roadwork := int(_band_labor.effective_role_workers(band, HudConst.LABOR_KIND_ROADWORK).get("workers", 0))
        if _roadwork_section_shows(roster_models, roster_unseen, roadwork):
            (sections[2]["rows"] as Array).append({"name": _site_row_band_tag, "workers": roadwork,
                "band": _site_row_band_tag, "node": _build_roadwork_block(band, roster_models, roster_unseen)})
        for model_variant in extract_models:
            var model: Dictionary = model_variant
            (sections[3]["rows"] as Array).append({"name": String(model.get("name", "")),
                "workers": int(model.get("workers", 0)), "band": _site_row_band_tag,
                "node": _tag_row(_build_extract_row(band, model), band, model)})
        for model_variant in tile_models:
            var model: Dictionary = model_variant
            var node := _build_band_improvement_row(band, model) \
                if String(model.get("kind", "")) == HudConst.LABOR_KIND_BAND else _build_tile_row(band, model)
            (sections[3]["rows"] as Array).append({"name": String(model.get("name", model.get("label", ""))),
                "workers": int(model.get("workers", 0)), "band": _site_row_band_tag,
                "node": _tag_row(node, band, model)})
    _site_row_band_tag = ""
    var out: Array = []
    for section in sections:
        var rows: Array = section["rows"]
        if rows.is_empty():
            continue
        rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
            if String(a["name"]) != String(b["name"]):
                return String(a["name"]) < String(b["name"])
            return String(a["band"]) < String(b["band"]))
        var working := 0
        for row in rows:
            working += int(row["workers"])
        var sources := HudFactionWorkVocab.SOURCES_ONE if rows.size() == 1 \
            else HudFactionWorkVocab.SOURCES_FORMAT % rows.size()
        var head := HudWidgets.zone_head(String(HudWorkVocab.WORK_SECTION_TITLES[section["title"]]),
            HudFactionWorkVocab.SECTION_READOUT_FORMAT % [sources, working])
        FlowColumns.keep_with_next(head)
        out.append(head)
        for row in rows:
            out.append(row["node"])
    return out

## Stamp a built work row with its `"<band_id>|<source tail>"` key and, on the faction page, light it when a jump named it.
## Returns the node so a builder call can be wrapped in place.
func _tag_row(node: Control, band: Dictionary, model: Dictionary) -> Control:
    var band_id := int(band.get("band_id", HudFactionWorkVocab.ROW_KEY_ANY_BAND))
    var tail := _work_row_tail(model)
    node.set_meta(HudFactionWorkVocab.ROW_KEY_META, "%d|%s" % [band_id, tail])
    if _panel_is_faction and _faction_highlight_key != "" and node is PanelContainer:
        var parts := _faction_highlight_key.split("|", true, 1)
        if parts[1] == tail and (int(parts[0]) == HudFactionWorkVocab.ROW_KEY_ANY_BAND or int(parts[0]) == band_id):
            (node as PanelContainer).add_theme_stylebox_override("panel", HudStyle.work_row_stylebox(true))
    return node

## What identifies a source within its band: the patch by tile, the herd by id, anything else by kind, tile, material and branch.
func _work_row_tail(model: Dictionary) -> String:
    var kind := String(model.get("kind", ""))
    if kind == SourceForecast.LABOR_KIND_FORAGE:
        return "%s:%d,%d" % [kind, int(model.get("x", -1)), int(model.get("y", -1))]
    if kind == SourceForecast.LABOR_KIND_HUNT:
        return "%s:%s" % [kind, String(model.get("herd_id", ""))]
    return "%s:%d,%d:%s:%s" % [kind, int(model.get("x", -1)), int(model.get("y", -1)),
        String(model.get("material", "")), String(model.get("branch", ""))]

## After the page is up: bring a jump's target into view - its highlighted row, else the band's own box.
func _reveal_faction_target() -> void:
    if not _faction_reveal_pending:
        return
    _faction_reveal_pending = false
    var target: Node = null
    if _faction_highlight_key != "":
        target = _find_row_for_highlight(_panel)
    if target == null:
        var band_id := int(_faction_highlight_key.split("|")[0]) if _faction_highlight_key != "" else -1
        target = _find_meta_node(_panel, HudTribeVocab.BAND_LINE_META, band_id)
    if target is Control:
        _panel.reveal_control(target as Control)

func _find_row_for_highlight(root: Node) -> Node:
    if root.has_meta(HudFactionWorkVocab.ROW_KEY_META):
        var parts := String(root.get_meta(HudFactionWorkVocab.ROW_KEY_META)).split("|", true, 1)
        var want := _faction_highlight_key.split("|", true, 1)
        if parts[1] == want[1] and (int(want[0]) == HudFactionWorkVocab.ROW_KEY_ANY_BAND or parts[0] == want[0]):
            return root
    for child in root.get_children():
        var found := _find_row_for_highlight(child)
        if found != null:
            return found
    return null

func _find_meta_node(root: Node, meta: String, value: Variant) -> Node:
    if root.has_meta(meta) and root.get_meta(meta) == value:
        return root
    for child in root.get_children():
        var found := _find_meta_node(child, meta, value)
        if found != null:
            return found
    return null

## The Military zone of the city and tribe pages: the Guard and Defence boxes. Beyond the threshold, so it does not move
## the width at which these pages tab.
const MILITARY_ZONE := {BandCityPanel.ZONE_SPEC_KEY: BandCityPanel.ZONE_ARMY,
    BandCityPanel.ZONE_SPEC_LABEL: HudWorkVocab.ZONE_TAB_ARMY,
    BandCityPanel.ZONE_SPEC_MARK: HudWorkVocab.ZONE_MARK_ARMY,
    BandCityPanel.ZONE_SPEC_WIDTH: BandCityPanel.ZONE_ARMY_WIDTH, BandCityPanel.ZONE_SPEC_FLOW: true,
    BandCityPanel.ZONE_SPEC_BEYOND_THRESHOLD: true}

## The tribe page's four zones: the tribe's own tab (`band` key), Work, Military, then Peoples.
const TRIBE_ZONE_LAYOUT: Array[Dictionary] = [
    {BandCityPanel.ZONE_SPEC_KEY: BandCityPanel.ZONE_BAND,
        BandCityPanel.ZONE_SPEC_LABEL: HudTribeVocab.ZONE_TAB_TRIBE,
        BandCityPanel.ZONE_SPEC_MARK: HudTribeVocab.ZONE_MARK_TRIBE,
        BandCityPanel.ZONE_SPEC_WIDTH: BandCityPanel.ZONE_BAND_WIDTH, BandCityPanel.ZONE_SPEC_FLOW: true},
    {BandCityPanel.ZONE_SPEC_KEY: BandCityPanel.ZONE_WORK,
        BandCityPanel.ZONE_SPEC_LABEL: HudWorkVocab.ZONE_TAB_WORK,
        BandCityPanel.ZONE_SPEC_MARK: HudWorkVocab.ZONE_MARK_WORK,
        BandCityPanel.ZONE_SPEC_WIDTH: BandCityPanel.ZONE_WIDTH_EXPAND, BandCityPanel.ZONE_SPEC_FLOW: true},
    MILITARY_ZONE,
    # **PEOPLES IS A COLUMN HERE, NOT A NARROW-ONLY TAB**: the answers and the diplomacy of the whole people belong to its
    # tribe or city, so a wide dock gives them the last column and a side dock the last tab.
    {BandCityPanel.ZONE_SPEC_KEY: BandCityPanel.ZONE_PEOPLES,
        BandCityPanel.ZONE_SPEC_LABEL: HudWorkVocab.ZONE_TAB_PEOPLES,
        BandCityPanel.ZONE_SPEC_MARK: HudWorkVocab.ZONE_MARK_PEOPLES,
        BandCityPanel.ZONE_SPEC_WIDTH: BandCityPanel.ZONE_PARTY_WIDTH, BandCityPanel.ZONE_SPEC_FLOW: true},
]

## The city page's four zones: the tribe's, the first tab named for the city.
const CITY_ZONE_LAYOUT: Array[Dictionary] = [
    {BandCityPanel.ZONE_SPEC_KEY: BandCityPanel.ZONE_BAND,
        BandCityPanel.ZONE_SPEC_LABEL: HudTribeVocab.CITY_ZONE_TAB,
        BandCityPanel.ZONE_SPEC_MARK: HudTribeVocab.CITY_ZONE_MARK,
        BandCityPanel.ZONE_SPEC_WIDTH: BandCityPanel.ZONE_BAND_WIDTH, BandCityPanel.ZONE_SPEC_FLOW: true},
    {BandCityPanel.ZONE_SPEC_KEY: BandCityPanel.ZONE_WORK,
        BandCityPanel.ZONE_SPEC_LABEL: HudWorkVocab.ZONE_TAB_WORK,
        BandCityPanel.ZONE_SPEC_MARK: HudWorkVocab.ZONE_MARK_WORK,
        BandCityPanel.ZONE_SPEC_WIDTH: BandCityPanel.ZONE_WIDTH_EXPAND, BandCityPanel.ZONE_SPEC_FLOW: true},
    MILITARY_ZONE,
    # **PEOPLES IS A COLUMN HERE, NOT A NARROW-ONLY TAB**: the answers and the diplomacy of the whole people belong to its
    # tribe or city, so a wide dock gives them the last column and a side dock the last tab.
    {BandCityPanel.ZONE_SPEC_KEY: BandCityPanel.ZONE_PEOPLES,
        BandCityPanel.ZONE_SPEC_LABEL: HudWorkVocab.ZONE_TAB_PEOPLES,
        BandCityPanel.ZONE_SPEC_MARK: HudWorkVocab.ZONE_MARK_PEOPLES,
        BandCityPanel.ZONE_SPEC_WIDTH: BandCityPanel.ZONE_PARTY_WIDTH, BandCityPanel.ZONE_SPEC_FLOW: true},
]

## **RENDER A TRIBE'S PAGE** (`.claude/rules/client/tribe-panel.md`): the same panel, one scale up from a
## band. The builders are `TribePage`'s; this function is the subject switch the faction page also makes -
## leave the band, end a pending verb, drop the inspector - and `panel_band()` is left ALONE so leaving
## the page returns to the band the player was reading. No members left means nothing to show.
func render_tribe(tribe_id: int) -> void:
    if _panel == null:
        return
    var members := TribeRoster.members(_band_labor.player_bands(), tribe_id)
    if members.is_empty():
        return
    # A tribe whose bands are a city's wards is shown AS the city: the city page is its page.
    if TribeRoster.is_ward(members[0]):
        render_city(TribeRoster.city_id_of(members[0]))
        return
    _render_group_page(members, tribe_id, false)

## A tribe's page (a city's for a city) brought forward, the panel shown.
func show_tribe(tribe_id: int) -> void:
    render_tribe(tribe_id)
    if _panel != null:
        _panel.set_active_tab(BandCityPanel.ZONE_BAND)
        _panel.set_shown(true)

## **RENDER A CITY'S PAGE** (`.claude/rules/client/tribe-panel.md` -> "The city page"): the tribe page in city mode,
## over the city's wards in the sim's order. No wards left means nothing to show.
func render_city(city_id: int) -> void:
    if _panel == null:
        return
    var wards := TribeRoster.wards(_band_labor.player_bands(), city_id)
    if wards.is_empty():
        return
    _render_group_page(wards, city_id, true)

## **THE WORK HALF OF A CITY'S / TRIBE'S PAGE**: every collaborator its Work zone needs - the band list (with a ward's Focus
## picker in city mode), the shared works and their Stop - wired once, so the city / tribe page and the same level opened on the
## faction page (`_faction_group_column`) are built by one code path and cannot drift.
func _group_work_page(members: Array, group_id: int, is_city: bool) -> TribePage:
    var page := TribePage.new()
    page.labor = _band_labor
    page.members = members
    page.tribe_id = group_id
    page.city_mode = is_city
    page.name_of = func(band: Dictionary) -> String: return HudFormat.band_name(band)
    page.open_folds = _tribe_open_folds
    page.on_changed = rerender
    page.on_open_band = func(band: Dictionary) -> void: _select_band_on_map(band)
    page.on_stop = func(work: Dictionary) -> void: _emit_tribe_command({
        HudTribeVocab.ACTION_KEY: HudTribeVocab.COMMAND_STOP,
        "branch": String(work.get(HudTribeVocab.WORK_BRANCH, "")),
        "x": int(work.get(HudTribeVocab.WORK_X, -1)), "y": int(work.get(HudTribeVocab.WORK_Y, -1))}, members)
    page.on_focus = func(band: Dictionary, token: String) -> void: _emit_tribe_command({
        HudTribeVocab.ACTION_KEY: HudTribeVocab.COMMAND_CITY_FOCUS, "focus": token}, [band])
    page.build_rows = _build_tribe_band_rows
    page.split_blocks = _panel.is_wide_shell()
    if _leaders != null:
        page.leader_blocks = func() -> Array[Control]:
            return _leaders.government_blocks(TribeRoster.tribe_id_of(members[0]))
    page.branch_label = _tribe_branch_label
    page.rung_line = _tribe_rung_line
    return page

func _render_group_page(members: Array, group_id: int, is_city: bool) -> void:
    _tribe_page_id = HudTribeVocab.NO_TRIBE if is_city else group_id
    _city_page_id = group_id if is_city else HudTribeVocab.NO_CITY
    _panel_is_faction = false
    _faction_highlight_key = ""
    _tribe_former_members.clear()
    for band in members:
        _tribe_former_members.append(int((band as Dictionary).get("band_id", HudConst.NO_BAND_ID)))
    # A treaty or peace sheet opened from this page survives its re-render; any other pending verb ends here.
    if _compose.has_verb() and not _peoples_sheet_is_for(members):
        _reset_verb_state()
        _targeting.disarm_verb_picks()
    _panel.refresh_actions()
    _trade.dismiss()
    close_work_inspector()
    _work_zone_host = null
    _work_zone_band = {}
    var first: Dictionary = members[0]
    var page := _group_work_page(members, group_id, is_city)
    var bare_name := String(first.get(HudTribeVocab.KEY_CITY_NAME, "")) if is_city \
        else TribeRoster.bare_tribe_name(String(first.get(HudTribeVocab.KEY_TRIBE_NAME, "")))
    page.tribe_name = TribeRoster.city_title(bare_name) if is_city \
        else String(first.get(HudTribeVocab.KEY_TRIBE_NAME, ""))
    page.on_scout = func(tiles: int) -> void: _emit_tribe_scout(TribeRoster.address_band(members), tiles)
    page.on_levy = func(token: String) -> void: _emit_tribe_command({
        HudTribeVocab.ACTION_KEY: HudTribeVocab.COMMAND_LEVY, "level": token}, members)
    page.on_militia = func(band: Dictionary, militia: int) -> void: militia_requested.emit({
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "band_id": int(band.get("band_id", HudConst.NO_BAND_ID)), "militia": militia})
    page.on_militia_alert = func(band: Dictionary) -> void: MilitiaCard.open_equipment(_host, band, _item_display_names)
    page.on_guard = func(unit_id: int) -> void: order_of_battle_requested.emit(unit_id)
    var government := HudArmyVocab.GUARD_GOVERNMENT_CITY if is_city else HudArmyVocab.GUARD_GOVERNMENT_TRIBE
    if _army_units_provider.is_valid():
        var army: Array = _army_units_provider.call()
        page.army_units = army
        page.guard = ArmyTree.guard_unit(army, TribeRoster.tribe_id_of(first), government)
        if not page.guard.is_empty():
            page.guard_want = ArmyTree.guard_want(army, page.guard)
            page.guard_target = ArmyTree.guard_open_target(army, page.guard)
    _panel.set_zone_layout(CITY_ZONE_LAYOUT if is_city else TRIBE_ZONE_LAYOUT)
    _panel.set_page_key(("city:%d" if is_city else "tribe:%d") % group_id)
    # The boxes flow to the zones' widths; 0 (not settled yet) reads as the side dock's, and `zones_resized` re-renders
    # an aggregate page once the real width arrives or the dock moves.
    page.military_zone_width = _panel.zone_size(BandCityPanel.ZONE_ARMY).x
    page.work_zone_width = _panel.zone_size(BandCityPanel.ZONE_WORK).x
    _panel.set_zones({
        BandCityPanel.ZONE_BAND: page.build_band_zone(),
        BandCityPanel.ZONE_WORK: page.build_work_zone(),
        BandCityPanel.ZONE_ARMY: page.build_military_zone(),
        BandCityPanel.ZONE_PEOPLES: build_group_peoples_zone(members),
    })
    _group_peoples_source = _group_peoples_source_of(members)
    # The second line rides the position slot, which trims with an ellipsis, so it cannot widen the card.
    var page_key := ("city:%d" if is_city else "tribe:%d") % group_id
    if is_city:
        _panel.set_header(String(first.get(HudTribeVocab.KEY_CITY_STAGE_ID, "")),
            String(first.get(HudTribeVocab.KEY_CITY_STAGE_ICON, HudFormat.FACTION_PAGE_GLYPH)),
            page.tribe_name, "", HudFormat.city_subtitle(members.size()), HudStyle.LEVEL_CITY, bare_name, page_key)
    else:
        var anchor := TribeRoster.gathering_place(members)
        var parts := PackedStringArray([HudTribeVocab.SUBTITLE_ONE if members.size() == 1
            else HudTribeVocab.SUBTITLE_FORMAT % members.size()])
        if anchor.x >= 0:
            parts.append(HudTribeVocab.ANCHOR_FORMAT % [anchor.x, anchor.y])
        _panel.set_header(String(first.get(HudTribeVocab.KEY_STAGE_ID, "")),
            String(first.get(HudTribeVocab.KEY_STAGE_ICON, HudFormat.FACTION_PAGE_GLYPH)),
            page.tribe_name, "", HudTribeVocab.SUB_LINE_SEPARATOR.join(parts), HudStyle.LEVEL_TRIBE,
            bare_name, page_key)
    _panel.set_cycler(_cycler_index(), _cycler_count())
    _push_breadcrumb({})
    _panel.set_subject_jumpable(false)
    var work_count := TribeRoster.works(members).size()
    _panel.set_tab_badge(BandCityPanel.ZONE_BAND, "", false)
    _panel.set_tab_badge(BandCityPanel.ZONE_WORK, str(work_count) if work_count > 0 else "", false)
    # The camps' `short of weapons` alert is behind the Military tab, so the tab counts them.
    var short_camps := page.camps_short_of_weapons()
    _panel.set_tab_badge(BandCityPanel.ZONE_ARMY, str(short_camps) if short_camps > 0 else "", true)
    _push_group_peoples_badge(members)
    _panel.set_shown(true)

## One member band's rows on the tribe page - exactly the Work zone's sections for that band, through the
## SAME producers and row builders, so a row drawn here and on the band's own page cannot differ.
func _build_tribe_band_rows(band: Dictionary) -> Control:
    var models := _work_source_models(band)
    var extract_models := _extract_source_models(band)
    var tile_models := _tile_source_models(band)
    tile_models.append_array(_band_improvement_models(band))
    var roster_models := _roadwork_roster_models(band)
    var roster_unseen := _roadwork_roster_unseen(band, roster_models.size())
    _sort_work_models(models)
    var items := _work_section_items(band, models, extract_models, roster_models, roster_unseen, tile_models)
    var col := VBoxContainer.new()
    col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    col.add_theme_constant_override("separation", 0)
    for item in items:
        var node := (item as Dictionary)[WORK_ITEM_NODE] as Control
        for block in _item_blocks(node, bool((item as Dictionary)[WORK_ITEM_KEEP])):
            col.add_child(block)
    return col

## **ONE WORK ITEM AS FLOW BLOCKS.** An item is one block, except the chief's ORDERS GROUP: a bordered card holding a header,
## an order line per order, and that order's rows, which would be one block taller than the strip once an order is opened.
## On the bottom dock (the only place blocks are split) it is unwrapped into its own children - header, order lines, rows,
## summary - each a block, so the list continues into the next column instead of being clipped, and each is drawn as a PIECE
## of the card (`HudWidgets.box_pieces`: the card's side borders on every piece, the top border on the first, the bottom
## on the last) so the outline survives the split. The side dock never splits, so the card stays whole. `keep` marks the
## item's last block keep-with-next.
func _item_blocks(node: Control, keep: bool) -> Array[Control]:
    var out: Array[Control] = []
    if node.has_meta(HudOrdersVocab.ORDER_GROUP_META) and _panel != null and _panel.is_wide_shell():
        var card := node.get_child(0) as PanelContainer
        var column := card.get_child(0) as Control
        for child in column.get_children():
            column.remove_child(child)
            out.append(child as Control)
        return HudWidgets.box_pieces(out, HudStyle.readout_stylebox())
    if keep:
        FlowColumns.keep_with_next(node)
    out.append(node)
    return out

func _tribe_branch_label(branch: String) -> String:
    return HudRouteVocab.branch_name(_topbar.ladder_branches() if _topbar != null else [], branch)

## The rung line of a shared work: the target rung's name, or - when the work keeps what stands - the
## improvement the tile holds now.
func _tribe_rung_line(x: int, y: int, branch: String, target_rung: String) -> String:
    var catalog: Array = _topbar.ladder_rungs() if _topbar != null else []
    if target_rung != "":
        return HudRouteVocab.rung_name_in(catalog, target_rung)
    var held := String(_band_labor.tile_improvement_at(x, y, branch).get("current_rung", ""))
    return HudRouteVocab.rung_name_in(catalog, held) if held != "" \
        else HudRouteVocab.branch_root_name(catalog, branch)

## Emit one tribe-addressed command, addressed by the tribe's first member band.
func _emit_tribe_command(payload: Dictionary, members: Array) -> void:
    var anchor := TribeRoster.address_band(members)
    var band_id := int(anchor.get("band_id", HudConst.NO_BAND_ID))
    if band_id == HudConst.NO_BAND_ID:
        return
    payload["faction"] = int(anchor.get("faction", HudConst.PLAYER_FACTION_ID))
    payload["band_id"] = band_id
    emit_signal("tribe_command_requested", payload)

## The tab badges for the faction page: the totals its three zones answer, so the narrow shell states
## them without the player having to open each tab. `work` counts BANDS rather than sources — this
## zone's list is the roster, not a board — and `parties` keeps the band page's `hot` rule, an awaiting
## party being a demand on the player wherever it is standing.
func _push_faction_zone_badges() -> void:
    if _panel == null:
        return
    var population := 0
    for band_variant in _band_labor.player_bands():
        if band_variant is Dictionary:
            population += int((band_variant as Dictionary).get("size", 0))
    _panel.set_tab_badge(BandCityPanel.ZONE_BAND, str(population) if population > 0 else "", false)
    _panel.set_tab_badge(BandCityPanel.ZONE_WORK, str(_band_labor.player_bands().size()), false)
    _panel.set_tab_badge(BandCityPanel.ZONE_ARMY, "", false)
    var parties := _band_labor.faction_zone_parties()
    var awaiting := false
    for party in parties:
        if HudFormat.awaits_orders(party):
            awaiting = true
    _panel.set_tab_badge(BandCityPanel.ZONE_PARTIES,
        str(parties.size()) if not parties.is_empty() else "", awaiting)

## The band's hex coordinates for the panel header — the ONE place they are resolved, because the two
## paths that reach this panel spell them DIFFERENTLY and used to render differently because of it.
## The per-snapshot refresh hands over the cohort dict the native decoder built
## (`native/src/dict/population.rs`), which carries `current_x` / `current_y` and NO `pos`; a click on
## the band's map marker hands over MapView's marker copy, which carries a two-element `pos` array.
## So the snapshot path rendered no coordinates at all and the map path did, and a turn tick then took
## them away again. Preferring the cohort keys and falling back to `pos` makes both paths produce the
## identical header; neither resolvable ⇒ `""`, which the panel renders as nothing.
func _panel_position_label(band: Dictionary) -> String:
    if band.has("current_x") and band.has("current_y"):
        return HudFormat.BAND_HEADER_POSITION_FORMAT % [int(band["current_x"]), int(band["current_y"])]
    var pos_array: Array = Array(band.get("pos", []))
    if pos_array.size() == 2:
        return HudFormat.BAND_HEADER_POSITION_FORMAT % [int(pos_array[0]), int(pos_array[1])]
    return ""

## Select an expedition (from the panel's Active-expeditions list) on the map: recenter + select
## its hex (rebuilds that hex's roster), then pin the exact expedition so the map ring moves and the
## Occupants card renders its expedition drawer. Mirrors `cycle_band`'s routing. The Band/City
## panel itself stays on its band (expeditions detail in the Occupants card, per the existing split);
## a co-located band auto-select can't hijack it — we restore the panel band if it changed.
func select_expedition(entity: int, x: int, y: int) -> void:
    var panel_band_keep: Dictionary = _band_labor.panel_band().duplicate(true) if not _band_labor.panel_band().is_empty() else {}
    if x >= 0 and y >= 0:
        emit_signal("alert_focus_requested", x, y)
    if not _selectioncard.find_roster_unit(entity).is_empty():
        _selectioncard.select_roster_occupant("unit", entity)
        emit_signal("roster_occupant_selected", "unit", entity)
    if not panel_band_keep.is_empty() and int(_band_labor.panel_band().get("entity", -1)) != int(panel_band_keep.get("entity", -1)):
        render_band(panel_band_keep)

## A Current-actions row's label was clicked: show the source the band is working. Recenter + select
## its hex (`alert_focus_requested` → `MapView.focus_and_select_tile`) and, for a hunted herd, pin
## the herd itself (`roster_occupant_selected` → `MapView.select_occupant`) so its drawer opens on
## the herd rather than whatever occupant the hex auto-selects. This is exactly the routing the
## Active-expeditions rows and the turn-orb "Jump →" use — no new path. The Band/City panel stays on
## its band: focusing a hex that hosts another band would otherwise hijack the panel.
func focus_labor_source(x: int, y: int, herd_id: String = "") -> void:
    if x < 0 or y < 0:
        return
    var panel_band_keep: Dictionary = _band_labor.panel_band().duplicate(true) if not _band_labor.panel_band().is_empty() else {}
    emit_signal("alert_focus_requested", x, y)
    # The focus above rebuilt the hex's roster, so the subject is resolvable now.
    if herd_id != "" and not _selectioncard.find_roster_herd(herd_id).is_empty():
        _selectioncard.select_roster_occupant("herd", herd_id)
        emit_signal("roster_occupant_selected", "herd", herd_id)
    elif herd_id == "":
        # A FORAGE ROW NAMES THE LAND, exactly as a hunt row names its herd. Focusing the tile alone
        # left the hex's AUTO-PICK to choose the subject, which on a shared hex opens whichever band or
        # herd happens to stand there rather than the patch the player clicked — the row jumping to a
        # place but not to a THING. The land is the patch's subject (its rung rows and its Sow control
        # live on the land card), and `SUBJECT_LAND` is the established third kind on the `(kind, id)`
        # contract, so this is the forage twin of the herd branch above and not a new mechanism.
        _selectioncard.select_land_subject()
        emit_signal("roster_occupant_selected", HudSelectionState.SUBJECT_LAND, HudConst.LAND_SUBJECT_ID)
    if not panel_band_keep.is_empty() and int(_band_labor.panel_band().get("entity", -1)) != int(panel_band_keep.get("entity", -1)):
        render_band(panel_band_keep)

## Show a hunted herd. Herds MIGRATE each turn, so the hunt assignment's `target_x/target_y` is a
## stale launch position: resolve the herd's LIVE tile from the snapshot herd list first, exactly as
## `BandOverlayRenderer.draw_band_work_highlights` resolves the hunted-herd ring (`_herd_by_id`, falling back to
## the assignment target when the herd is unknown — e.g. it left the visible fauna set).
func _focus_hunt_source(herd_id: String, fallback_x: int, fallback_y: int) -> void:
    var herd := _band_labor.find_world_herd(herd_id)
    var x := int(herd.get("x", fallback_x))
    var y := int(herd.get("y", fallback_y))
    focus_labor_source(x, y, herd_id)

## Re-render the panel band into the panel container, keyed off `_band_labor.panel_band()` (never the current
## selection). The panel's own allocation rebuilds (optimistic pending, etc.) route through this so
## they stay pinned to the panel's subject even when a foreign hex is selected.
## **THE DENIAL QUESTION, COMPOSED AND ASKED** — the hunt twin's sibling, and deliberately its own
## function because the mission carries neither a floor nor preset floors: there is nothing to sample
## but party size, which is also why `party_needed` can be searched exactly.
##
## `max_party` is the band's idle workers, and it bounds that search — so `party_needed == 0` means
## "no party YOU can field drives this herd down", a fact the player can act on, rather than "no party
## the sim happened to sample did".
func _denial_forecast_view(band: Dictionary, herd: Dictionary, kit_id: String, party: int,
        max_party: int) -> Dictionary:
    if _forecast_query == null:
        return {"state": ForecastQuery.STATE_PENDING, "answer": {}, "error": ""}
    var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
    var herd_id := String(herd.get("id", ""))
    var subject := ForecastQuery.subject_of(ForecastQuery.KIND_DENIAL_RAID, band_id, herd_id)
    # No floor axis, so the key's floor slot is the one value every denial ask carries.
    var key := ForecastQuery.key_of(subject, kit_id, party, DENIAL_QUERY_FLOOR, band,
        _band_labor.kits())
    if party > 0 and band_id != HudConst.NO_BAND_ID and herd_id != "":
        _forecast_query.ask(ForecastQuery.KIND_DENIAL_RAID, subject, key, {
            "faction_id": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
            "band_id": band_id,
            "herd_id": herd_id,
            "kit_id": kit_id,
            "party_workers": party,
            "max_party_workers": max_party,
        })
    return _forecast_query.view(subject, key)

## **THE SAME DENIAL QUESTION, ASKED ON BEHALF OF A PARTY ALREADY IN THE FIELD** — what the parties
## strip's `Collapse:` row and the party row's tooltip render (`DetailFormat.expedition_collapse_line`).
##
## **A DETACHED PARTY IS A BAND, so the query takes it unchanged**: its own `band_id` is the durable
## handle the sim resolves, and its `kit_id` is the kit it was OUTFITTED with — an expedition prices its
## whole life from the choice made at launch and never re-resolves against its home band's stock, so
## quoting the home band's kit here would price a raid nobody sent. Its `size` is its worker count (a
## detached party is all hands), which is the reading `HudBandLaborState.band_party_workers` takes.
##
## **`max_party_workers` IS THE PARTY'S OWN SIZE, and that is a statement rather than a stand-in.** That
## argument bounds the sim's search for the smallest party that breaks the herd, and the only party
## this surface is about is the one already out there — a wider search would price hands nobody can send
## to a raid that has already left.
##
## `{}` — never a pending view — for anything that is not a launched denial party with a live target, so
## a scout and a shipment render no collapse row at all rather than one that waits forever.
##
## **PUBLIC BECAUSE THE OCCUPANTS DRAWER RENDERS THE SAME PARTY**, through the same
## `BandDetailLines.expedition_summary_lines`. `SubjectDrawerController` already holds this controller
## as a typed collaborator and dispatches into it; a second copy of the ask would be a second request-id
## stream and a second staleness rule over one socket, which is exactly what `ForecastQuery` being one
## injected instance exists to prevent.
func launched_party_denial_view(exp: Dictionary) -> Dictionary:
    if _forecast_query == null:
        return {}
    if String(exp.get("expedition_mission", "")) != HudExpeditionVocab.EXPEDITION_MISSION_DENY:
        return {}
    var band_id := int(exp.get("band_id", HudConst.NO_BAND_ID))
    var herd_id := String(exp.get("expedition_target_herd", "")).strip_edges()
    var party := int(exp.get("size", 0))
    if party <= 0 or band_id == HudConst.NO_BAND_ID or herd_id == "":
        return {}
    var kit_id := String(exp.get("kit_id", ""))
    var subject := ForecastQuery.subject_of(ForecastQuery.KIND_DENIAL_RAID, band_id, herd_id)
    # ⛔ **THE GEAR TERM IS THE PARTY'S OWN LEDGER, NOT ITS HOME BAND'S** — `exp`, the same dict this
    # whole function takes unchanged, for the reason stated above: an expedition prices its whole life
    # from the choice made at launch and never re-resolves against the band it left. The sim agrees
    # and says so (`equipment.md` → *"A DETACHED EXPEDITION IS DELIBERATELY OUTSIDE ALL OF IT — a
    # launched party carries its own wear ledger and works no source rows"*), so handing the home
    # band here would invalidate this raid's answer every time a crew back home picked up a spear.
    # A party that publishes no item ledger keys on the UNSTATED token, which is stable.
    var key := ForecastQuery.key_of(subject, kit_id, party, DENIAL_QUERY_FLOOR, exp,
        _band_labor.kits())
    _forecast_query.ask(ForecastQuery.KIND_DENIAL_RAID, subject, key, {
        "faction_id": int(exp.get("faction", HudConst.PLAYER_FACTION_ID)),
        "band_id": band_id,
        "herd_id": herd_id,
        "kit_id": kit_id,
        "party_workers": party,
        "max_party_workers": party,
    })
    return _forecast_query.view(subject, key)


func rerender() -> void:
    if _warn_form_host:
        warn_form_changed.emit()
        return
    # **A PENDING VERB'S SHEET LIVES IN THE SELECTION DRAWER**, so an edit on it (a stepper, a kit, a
    # cargo row) and a forecast answer about it redraw the drawer as well as the panel — and so does
    # the verb CLOSING, whose sheet is still mounted until that redraw takes it down.
    var sheet_mounted := _verb_form_node != null and is_instance_valid(_verb_form_node)
    if (_compose.has_verb() or sheet_mounted) and _rerender_drawer_fn.is_valid():
        _rerender_drawer_fn.call()
    if _panel == null:
        return
    # The faction page is a SUBJECT, not a band, so every re-render path has to ask which one is up:
    # falling through to `render_band` here would drop the player back onto a band on a caret click, a
    # zone resize or any other in-place refresh.
    if _panel_is_faction:
        render_faction()
        return
    if _tribe_page_id != HudTribeVocab.NO_TRIBE:
        render_tribe(_tribe_page_id)
        return
    if _city_page_id != HudTribeVocab.NO_CITY:
        render_city(_city_page_id)
        return
    if _band_labor.panel_band().is_empty():
        return
    render_band(_band_labor.panel_band())

## The leader screens' controller: it answers the leader blocks and builds the Leaders tab.
func set_leaders(leaders: LeaderController) -> void:
    _leaders = leaders

## The faction page on its Leaders tab, scrolled to the lit row (the orb's `See`).
func show_leaders_tab() -> void:
    render_faction()
    if _panel == null or not _panel_is_faction:
        return
    _panel.set_active_tab(BandCityPanel.ZONE_LEADERS)
    _panel.set_shown(true)
    var row := _leaders.highlighted_row()
    if row != null:
        _panel.reveal_control(row)

## Keep the panel a live, persistent command center each snapshot: hide it when there are no
## player bands, else re-resolve the shown band against the fresh snapshot (so steppers/idle stay
## current) and re-render it. Called from update_band_alerts after _band_labor.player_band()(s) refresh.
func refresh_snapshot() -> void:
    if _panel == null:
        return
    if _band_labor.player_bands().is_empty():
        _band_labor.set_panel_band({})
        # A faction with no band has no rollup either — the page is pinned to the cycler, and the
        # cycler is gone with the panel. Cleared here so a later band does not bring the page back as
        # the panel's subject without the player having asked for it.
        _panel_is_faction = false
        _panel.set_band_present(false)
        _panel.set_shown(false)
        # No band ⇒ no zones are rebuilt. The work inspector's card lives OUTSIDE the panel and must go
        # down with it, and a pending verb has no band left to act.
        close_work_inspector()
        if _compose.has_verb():
            _reset_verb_state()
            _targeting.disarm_verb_picks()
        _trade.dismiss()
        return
    # The page SURVIVES a snapshot, exactly as a band subject does — its totals are what the tick just
    # moved, so a tick is precisely when it must re-render rather than hand the panel back to a band.
    if _panel_is_faction:
        render_faction()
        return
    if _tribe_page_id != HudTribeVocab.NO_TRIBE:
        # Re-resolved by `tribe_id`, as `_resolve_panel_band` re-resolves a band by entity. A tribe that
        # dissolved under the page hands the panel to its first former member's own page.
        if not TribeRoster.members(_band_labor.player_bands(), _tribe_page_id).is_empty():
            render_tribe(_tribe_page_id)
            return
        _tribe_page_id = HudTribeVocab.NO_TRIBE
        for band_id in _tribe_former_members:
            var former := _band_labor.player_band_by_band_id(band_id)
            if not former.is_empty():
                render_band(former)
                return
    if _city_page_id != HudTribeVocab.NO_CITY:
        # Re-resolved by `city_id`; a city that fell under the page hands the panel to its first former ward.
        if not TribeRoster.wards(_band_labor.player_bands(), _city_page_id).is_empty():
            render_city(_city_page_id)
            return
        _city_page_id = HudTribeVocab.NO_CITY
        for band_id in _tribe_former_members:
            var former_ward := _band_labor.player_band_by_band_id(band_id)
            if not former_ward.is_empty():
                render_band(former_ward)
                return
    render_band(_resolve_panel_band())

## The band the panel should show: the same one across snapshots (re-fetched live by entity), or
## the first player band (the default actor) when the shown band is gone / unset.
func _resolve_panel_band() -> Dictionary:
    if not _band_labor.panel_band().is_empty():
        var entity := int(_band_labor.panel_band().get("entity", -1))
        for b in _band_labor.player_bands():
            if b is Dictionary and int((b as Dictionary).get("entity", -1)) == entity:
                return b
    return _band_labor.player_bands()[0] if not _band_labor.player_bands().is_empty() else {}

## Index of a band (by entity) within `_band_labor.player_bands()`, or -1 if absent.
func _index_of_player_band(entity: int) -> int:
    for i in range(_band_labor.player_bands().size()):
        if int((_band_labor.player_bands()[i] as Dictionary).get("entity", -1)) == entity:
            return i
    return -1

## Injected by Main: the dockable Band/City panel the band drawer renders into.
## (The Food/Morale disclosure `meta_clicked` is wired per-render on the fresh summary RichTextLabel
## in `render_band`, since main's section-block model rebuilds that label each render.)
func set_panel(panel: BandCityPanel) -> void:
    _panel = panel
    _trade.set_panel(panel)
    # THE PANEL OWNS THE FILE, THIS CONTROLLER OWNS THE VOCABULARY. The panel stores the work sort as
    # an opaque string, so validating it is this side's job: an empty (never chosen) or unknown value
    # — a hand-edited prefs file, a sort retired since it was written — leaves the default standing.
    # Without the guard it would not produce a broken board but a YIELD-sorted one: `_sort_work_models`
    # branches on `== WORK_SORT_NAME`, so anything else falls through to yield, silently reinstating
    # the re-ranking-under-your-own-edit behaviour issue #460 removed.
    if panel != null:
        var stored := StringName(panel.work_sort_pref())
        if HudWorkVocab.WORK_SORTS.has(stored):
            _work_sort = stored
    # The panel re-reports its zone box on a shell flip / dock change / collapse / window resize.
    # Re-PAGE the work board on it — the other two zones are unaffected by a box change.
    if panel != null and not panel.breadcrumb_activated.is_connected(_on_breadcrumb_activated):
        panel.breadcrumb_activated.connect(_on_breadcrumb_activated)
    if panel != null and not panel.rename_submitted.is_connected(_on_rename_submitted):
        panel.rename_submitted.connect(_on_rename_submitted)
    if panel != null and not panel.zones_resized.is_connected(_on_zones_resized):
        panel.zones_resized.connect(_on_zones_resized)
    # …and the narrow shell's TAB, which moves what is on screen without moving any box — the one
    # thing the line above cannot see. Only the floating card is reconciled on it; see
    # `_on_shown_zone_changed`.
    if panel != null and not panel.shown_zone_changed.is_connected(_on_shown_zone_changed):
        panel.shown_zone_changed.connect(_on_shown_zone_changed)
    # The header's `⚒` carries no subject — the header is subject-independent chrome — so WHICH band
    # it opens on is answered here: the panel band. **`render_faction` never touches `_panel_band`**,
    # which is what makes "the last band loaded" already sitting there rather than state this had to
    # add, and `refresh_snapshot` hides the panel outright at zero bands, so a visible header always
    # has a band behind it.
    if panel != null and not panel.production_requested.is_connected(_on_production_requested):
        panel.production_requested.connect(_on_production_requested)
    # The header's `▲` needs no such resolution and gets no handler of its own: what your people know
    # is a FACTION fact, so the signal is relayed straight through with nothing attached to it.
    if panel != null and not panel.knowledge_requested.is_connected(_on_knowledge_requested):
        panel.knowledge_requested.connect(_on_knowledge_requested)
    # **THE BAND VERBS** (issue #529) — registered on the panel's action bar, pressed back through
    # `action_invoked`.
    if panel != null:
        _register_band_verbs()
        if not panel.action_invoked.is_connected(_on_panel_action_invoked):
            panel.action_invoked.connect(_on_panel_action_invoked)
    # A faction drill-down row is a link to a BAND, and making that band the panel's subject is this
    # controller's job — the disclosure controller must not know the band panel exists.
    if _disclosures != null:
        _disclosures.set_faction_band_jump(jump_to_band_entity)
        _disclosures.set_belief_show(
            func(x: int, y: int, holder: int) -> void: emit_signal("belief_place_show_requested", x, y, holder))

## The header's `⚒`. From a band page this is that band; from the FACTION page it is the last band
## loaded, which is sitting on the model already because `render_faction` deliberately leaves
## `_panel_band` alone. An empty subject emits nothing rather than opening an empty panel.
func _on_production_requested() -> void:
    var band := _band_labor.panel_band()
    if band.is_empty():
        return
    if _tribe_page_id != HudTribeVocab.NO_TRIBE:
        # From the tribe's own page the panel opens on the tribe's entry (its members' benches one fold down).
        band = band.duplicate()
        band[HudTribeVocab.OPEN_TRIBE_KEY] = true
        band[HudTribeVocab.KEY_TRIBE_ID] = _tribe_page_id
    elif _city_page_id != HudTribeVocab.NO_CITY:
        # A city's benches are its tribe's; a city with no tribe behind it opens its first ward's bench.
        var ward := TribeRoster.address_band(TribeRoster.wards(_band_labor.player_bands(), _city_page_id))
        if TribeRoster.tribe_id_of(ward) != HudTribeVocab.NO_TRIBE:
            band = band.duplicate()
            band[HudTribeVocab.OPEN_TRIBE_KEY] = true
            band[HudTribeVocab.KEY_TRIBE_ID] = TribeRoster.tribe_id_of(ward)
    emit_signal("production_requested", band)

## The header's `▲`. **It resolves NOTHING, which is the whole difference from the `⚒` above.** A
## discovery unlocks a verb across the whole map and no band owns it, so there is no subject to look
## up and no empty-subject case to guard — the relay exists only so `HudLayer` connects one controller
## to another the way it does everywhere else.
func _on_knowledge_requested() -> void:
    emit_signal("knowledge_requested")

## Is the panel showing the FACTION page? Asked by the drawer, which otherwise re-asserts the selected
## band as the panel's subject on every render and would steal the page out from under a caret click.
func is_faction_page() -> bool:
    return _is_aggregate_page()

## The band the panel is DRILLED INTO - the panel shows one band that is in a tribe - else `{}`. The tile
## card's `Band:` picker asks it: a card opened from a member's own panel defaults to that band, any other
## to the tribe.
func drilled_member_band() -> Dictionary:
    return _band_labor.panel_band() if not _drilled_members().is_empty() else {}

## Land on a tribe's Work tab (a shared work was just started from a card): its page, Work zone up.
func show_tribe_work(tribe_id: int) -> void:
    if _panel == null:
        return
    render_tribe(tribe_id)
    _panel.set_active_tab(BandCityPanel.ZONE_WORK)

## The faction page or a tribe's page: a subject that is not one band, so the band verbs grey and the
## band-keyed tabs stand down.
func _is_aggregate_page() -> bool:
    return _panel_is_faction or _tribe_page_id != HudTribeVocab.NO_TRIBE or _city_page_id != HudTribeVocab.NO_CITY

## Expand or collapse a faction summary row. ONE row open at a time — the zones clip, and two open
## details would push the second list off the bottom of a horizontal dock's box.
func _toggle_faction_row(owner: int) -> void:
    _faction_open_row = FACTION_ROW_NONE if _faction_open_row == owner else owner
    rerender()

## Make a band the panel's subject, by entity — the faction page's drill-down rows route here, so a
## popover row reaches a band the same way the cycler does (recenter, pin, render), rather than by a
## second path that could drift from it. Unknown entity ⇒ no-op.
func jump_to_band_entity(entity: int) -> void:
    var band := _band_labor.player_band_by_entity(entity)
    if band.is_empty():
        return
    _select_band_on_map(band)

## **THE WORK ROW'S BUILDER LINK**: recentre the map on the band that builds a source and select it. Our
## own band takes the cycler's path (`_select_band_on_map`); a foreign band in sight is focused and
## picked in the tile roster, never made the panel's subject. A band the roster does not hold is a no-op.
func jump_to_builder_band(band_id: int) -> void:
    var band := _band_labor.band_entry_for_id(band_id)
    if band.is_empty():
        return
    if HudConst.is_player_unit(band):
        _select_band_on_map(band)
        return
    var x := int(band.get("current_x", -1))
    var y := int(band.get("current_y", -1))
    if x >= 0 and y >= 0:
        emit_signal("alert_focus_requested", x, y)
    var entity := int(band.get("entity", -1))
    if not _selectioncard.find_roster_unit(entity).is_empty():
        _selectioncard.select_roster_occupant("unit", entity)
        emit_signal("roster_occupant_selected", "unit", entity)

## Walk to the next/prev subject (cycler ◀/▶).
##
## **THE WALK IS `[the faction page] + one entry per top-level subject`** (`TribeRoster.subjects`): a band in
## no tribe is its own entry and a tribe is ONE entry, at its first member band's place. **WHILE DRILLED INTO
## A MEMBER BAND the walk is that tribe's members alone**, so the count reads n/N of them.
##
## A band routes through the SAME band-selection a roster click uses — recenter + select the band's hex
## (rebuilding that hex's roster), then pin the exact band — so the map ring, Tile card, roster and this
## panel all land on the cycled band.
##
## **THE FACTION PAGE AND A TRIBE'S PAGE MOVE NO CAMERA, and that is a documented exception to decision 2 of
## `docs/plan_band_city_dock.md`** ("panel cycling recenters the map on the cycled settlement"). Neither
## has a tile: there is nothing to centre on, and recentring on the band the player happened to leave
## would move the map for a page that says nothing about where it is.
func cycle_band(delta: int) -> void:
    if _panel == null:
        return
    var members := _drilled_members()
    if not members.is_empty():
        if members.size() <= 1:
            return
        var at := _member_index(members, int(_band_labor.panel_band().get("entity", -1)))
        _select_band_on_map(members[posmod(at + delta, members.size())])
        return
    var n := _cycler_count()
    # One band ⇒ two entries, so the cycler is live where it used to be dead: the faction page is
    # reachable from the first band a faction ever has.
    if n <= 1:
        return
    var next := ((_cycler_index() + delta) % n + n) % n
    if next == FACTION_CYCLER_INDEX:
        render_faction()
        return
    var subject: Dictionary = TribeRoster.subjects(_band_labor.player_bands())[next - FACTION_CYCLER_ENTRIES]
    if String(subject[TribeRoster.SUBJECT_KIND]) == TribeRoster.SUBJECT_TRIBE:
        render_tribe(int(subject[TribeRoster.SUBJECT_TRIBE_ID]))
        return
    if String(subject[TribeRoster.SUBJECT_KIND]) == TribeRoster.SUBJECT_CITY:
        render_city(int(subject[TribeRoster.SUBJECT_CITY_ID]))
        return
    _select_band_on_map(subject[TribeRoster.SUBJECT_BAND_DICT])

## How many entries the top-level walk has: every top-level subject plus the pinned faction page.
func _cycler_count() -> int:
    return TribeRoster.subjects(_band_labor.player_bands()).size() + FACTION_CYCLER_ENTRIES

## Where the panel's current subject sits in that walk.
func _cycler_index() -> int:
    if _panel_is_faction:
        return FACTION_CYCLER_INDEX
    var subjects := TribeRoster.subjects(_band_labor.player_bands())
    if _tribe_page_id != HudTribeVocab.NO_TRIBE:
        return _cycler_index_of_subject(TribeRoster.subject_index_of_tribe(subjects, _tribe_page_id))
    if _city_page_id != HudTribeVocab.NO_CITY:
        return _cycler_index_of_subject(TribeRoster.subject_index_of_city(subjects, _city_page_id))
    var band := _band_labor.panel_band()
    var at := TribeRoster.subject_index_of_band(subjects, int(band.get("entity", -1)))
    if at < 0 and TribeRoster.is_member(band):
        at = TribeRoster.subject_index_of_tribe(subjects, TribeRoster.tribe_id_of(band))
    return _cycler_index_of_subject(at)

## A subject's index as a CYCLER index — the pinned page's entry shifts every subject along by one. A
## subject absent from the walk (mid-swap, or a marker click on a band the snapshot has since dropped)
## resolves to the first, which is `_resolve_panel_band`'s own fallback.
func _cycler_index_of_subject(subject_index: int) -> int:
    return FACTION_CYCLER_ENTRIES + (subject_index if subject_index >= 0 else 0)

## The members of the tribe the panel is DRILLED INTO — the panel shows one band that is in a tribe — or
## `[]` when it shows a lone band, the faction page or a tribe's own page.
func _drilled_members() -> Array:
    if _is_aggregate_page():
        return []
    var band := _band_labor.panel_band()
    if not band.is_empty() and TribeRoster.is_ward(band):
        return TribeRoster.wards(_band_labor.player_bands(), TribeRoster.city_id_of(band))
    if band.is_empty() or not TribeRoster.is_member(band):
        return []
    return TribeRoster.members(_band_labor.player_bands(), TribeRoster.tribe_id_of(band))

func _member_index(members: Array, entity: int) -> int:
    for i in range(members.size()):
        if int((members[i] as Dictionary).get("entity", -1)) == entity:
            return i
    return 0

## The header's `n / N` for a band's page: of the tribe's members while drilled in, else of the walk.
func _push_band_cycler(band: Dictionary, _roster_index: int) -> void:
    var members := _drilled_members()
    if not members.is_empty():
        _panel.set_cycler(_member_index(members, int(band.get("entity", -1))), members.size())
        return
    _panel.set_cycler(_cycler_index(), _cycler_count())

## The breadcrumb above a member band's title (`‹ Reedwater tribe`); none for any other subject.
func _push_breadcrumb(band: Dictionary) -> void:
    if _panel == null:
        return
    if not band.is_empty() and TribeRoster.is_ward(band):
        _panel.set_breadcrumb(TribeRoster.city_title(String(band.get(HudTribeVocab.KEY_CITY_NAME, ""))))
        return
    if band.is_empty() or not TribeRoster.is_member(band):
        _panel.set_breadcrumb("")
        return
    _panel.set_breadcrumb(String(band.get(HudTribeVocab.KEY_TRIBE_NAME, "")))

## The header pencil's Enter on a tribe or city page: `tribe_rename`, addressed by the first member band.
func _on_rename_submitted(new_name: String) -> void:
    var members := TribeRoster.wards(_band_labor.player_bands(), _city_page_id) \
        if _city_page_id != HudTribeVocab.NO_CITY \
        else TribeRoster.members(_band_labor.player_bands(), _tribe_page_id)
    if members.is_empty():
        return
    _emit_tribe_command({HudTribeVocab.ACTION_KEY: HudTribeVocab.COMMAND_RENAME,
        HudTribeVocab.RENAME_KEY: new_name}, members)

## The breadcrumb's `‹ Reedwater tribe`: render the tribe the panel's band belongs to.
func _on_breadcrumb_activated() -> void:
    var band := _band_labor.panel_band()
    if not band.is_empty() and TribeRoster.is_ward(band):
        render_city(TribeRoster.city_id_of(band))
        return
    if band.is_empty() or not TribeRoster.is_member(band):
        return
    render_tribe(TribeRoster.tribe_id_of(band))

## Jump to the panel band on the map (the header title is a "jump to my band" affordance): recenter
## + select its hex and move the ring, WITHOUT changing which band the panel shows (it's already
## `_band_labor.panel_band()`). No-op when there is no panel band.
##
## Silent on the faction page. The panel already refuses the click there (`set_subject_jumpable`), so
## this is the second half of one rule rather than the only guard — but `focus_panel_band` is reached
## BY NAME through `Main`'s `has_method` probe, so the verb must be safe to call in every state.
func focus_band_id(band_id: int) -> void:
    for band_variant in _band_labor.player_bands():
        if int((band_variant as Dictionary).get("band_id", HudConst.NO_BAND_ID)) == band_id:
            _select_band_on_map(band_variant)
            return

func focus_band() -> void:
    if _is_aggregate_page():
        return
    _select_band_on_map(_band_labor.panel_band())

## Select a band's hex on the map — recenter + select the hex (rebuilding its roster) via
## `alert_focus_requested` (→ MapView.focus_and_select_tile) then pin the exact band so the map ring,
## Tile card, roster, and panel all agree. Shared by the cycler and the header "jump to band". A band
## with no live roster entry (no tile_info) is rendered directly into the panel instead.
func _select_band_on_map(band: Dictionary) -> void:
    if band.is_empty():
        return
    # **LEAVING THE FACTION PAGE IS THE FIRST THING THIS DOES, and the order matters.** This is the
    # explicit "make this band the subject" act — the cycler's ▶, a drill-down link, the header jump.
    # Its usual route is `roster_occupant_selected` → the drawer → the drawer's band branch, and that
    # branch is now GATED on the panel not being on the faction page (a passive re-render must not
    # steal the page). Clearing the flag here is what tells the gate this render is the wanted one;
    # without it the cycler walked off the page and the panel silently stayed on it.
    _panel_is_faction = false
    _tribe_page_id = HudTribeVocab.NO_TRIBE
    _city_page_id = HudTribeVocab.NO_CITY
    var entity := int(band.get("entity", -1))
    var x := int(band.get("current_x", -1))
    var y := int(band.get("current_y", -1))
    if x >= 0 and y >= 0:
        emit_signal("alert_focus_requested", x, y)
    if not _selectioncard.find_roster_unit(entity).is_empty():
        _selectioncard.select_roster_occupant("unit", entity)
        emit_signal("roster_occupant_selected", "unit", entity)
    else:
        render_band(band)
