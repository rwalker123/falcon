extends CanvasLayer
class_name HudLayer

## Map-zoom rail (bottom-left nav cluster). `map_zoom_step` carries +1 (in) / -1 (out);
## `map_zoom_fit` fits the map to the view. Main wires both to the single MapView zoom path.
signal map_zoom_step(direction: int)
signal map_zoom_fit
## The Production overlay asks to be closed (strip ✕, Esc): `Main` clears the map's overlay channel.
signal production_close_requested
## A launcher asks for the Production overlay: `Main` switches the map's channel to it.
signal production_open_requested
## The bands making the picked good and the open bench's band entity, for the map's rings; `Main` hands them to MapView.
signal production_focus_changed(making_entities: Array, open_entity: int)
## Emitted when the player clears ALL of a band's labor assignments (the "Clear all"
## affordance); carries the band dict so Main can extract faction + entity bits for the
## repurposed `cancel_order` command (now a clear-all → fully idle).
signal cancel_order_requested(band: Dictionary, scope: String)
## Early-Game Labor (docs/plan_early_game_labor.md, slice 3b): assign/unassign
## working-age workers to a source or band-wide role. Payload keys:
## { faction, band, kind ("forage"|"hunt"|"scout"|"warrior"), workers,
##   x, y (forage/hunt readout), herd_id, floor (the escapement floor, 0..1) }. Main formats the
## `assign_labor …` text command. workers==0 removes/zeroes the assignment.
signal assign_labor_requested(payload: Dictionary)
## The Telling (docs/plan_the_telling.md): the player answered a pending narrative fork.
## Payload keys: { faction, beat_id, choice_id }. Main formats the `answer_fork …` command.
signal answer_fork_requested(payload: Dictionary)
## The chief's build proposal, answered from the orb: `{action: approve|defer, faction, band_id, build_key}`.
## Main formats `approve_proposal` / `defer_proposal`.
signal chief_proposal_requested(payload: Dictionary)
## Emitted after the player picks a destination tile for the selected band's move.
## Payload keys: { faction, band, x, y }. Main formats the `move_band …` command.
signal move_band_requested(payload: Dictionary)
## Scouting expedition (docs/plan_exploration_and_sites.md §2). Sent from the Scout verb's sheet, which
## opens on the band's own tile (issue #529) — party size and kit, then Send, which arms the tile pick;
## the map click on the destination commits. Payload keys:
## { faction, band, party_workers, x, y }. Main formats the `send_expedition …` command.
signal send_expedition_requested(payload: Dictionary)
## A herd past the band's apron is an ordinary hunt whose crew posts a caravan
## (`docs/plan_civilization_steps.md` §One work party); there is no hunting expedition.
## DENIAL raid (`docs/plan_denial_raid.md`) — a mission launched from the parties zone's own
## compose sheet. Payload keys: { faction, band_id, party_workers, fauna_id, fauna_label } and
## **nothing else**: the command grammar `send_denial_raid <faction> <band> <party> <fauna_id>` is
## CLOSED at four tokens, so a floor or a fill target on this payload would be a hard parse error
## rather than an ignored extra. Main formats the `send_denial_raid …` command.
signal send_denial_raid_requested(payload: Dictionary)
## TRADE shipment (arc #527, issue #517) — the fourth mission, launched from the parties zone's own
## compose sheet. Payload keys: { faction, band_id, party_workers, destination_band_id,
## destination_label, cargo }, where `cargo` is an ORDERED array of `{ id, is_material, amount }`
## rows — the manifest the player built, in the order they built it, because
## `send_trade_expedition`'s tail is a REPEATED `food <amount>` / `fodder <amount>` /
## `material <id> <amount>` list and a shipment has no fixed arity. **`id` names the ACCOUNT**: the
## two commodity ids (`HudConst.STORE_ITEM_PROVISIONS`, `HudConst.CARGO_ITEM_FODDER`) both carry
## `is_material` false, so that flag alone no longer says which store a row draws from. `destination_band_id` is the DATABASE KEY the command addresses;
## `destination_label` is what the command-feed note reads, the `fauna_id` / `fauna_label` rule.
## Main formats the `send_trade_expedition …` command.
signal send_trade_expedition_requested(payload: Dictionary)
## STATIONED PARTY (issue #774) — people posted at a band this one holds a live tie with. Payload keys:
## { faction, band_id, party_workers, host_band_id, host_label }. Its own signal for the
## `send_trade_expedition_requested` reason: the grammar names a host band, not a herd or a tile.
## Main formats the `station_expedition …` command.
signal station_expedition_requested(payload: Dictionary)
## Emitted when the player recalls the selected in-flight expedition (folds it home). Payload
## keys: { faction, expedition }. Main formats the `recall_expedition …` command.
signal recall_expedition_requested(payload: Dictionary)
## Emitted when the player splits a RESIDENT band in two where it stands — fission, not an
## expedition (issue #511, `docs/plan_band_fission.md`). Both halves are ordinary bands the moment
## the command lands: no party, no walk, no arrival. The player picks `workers`, and children,
## elders and every store divide on the share that count implies.
## Payload keys: { faction, band_id, workers } and nothing else — **all three are REQUIRED**, since
## `Main.format_split_band` returns `{}` (a silent no-op, no command sent) when `band_id` or
## `workers` is missing. The grammar `split_band <faction> <band_id> <workers>` is CLOSED at three
## positional tokens.
## Main formats the `split_band …` command.
signal split_band_requested(payload: Dictionary)
## Emitted when the player extends a built pen by one fenced ring (Grazing 2d-γ). Payload keys:
## { faction, x, y, workers } — the pen's anchor tile and the crew that works the ring off. Main
## formats `extend_pen <faction> <x> <y> <workers>`. **The crew is required**: a ring rides the same
## pen rung as the pen it widens (`docs/plan_standing_upkeep.md` §2.2), so it cannot be the one build
## in the game that is free.
signal extend_pen_requested(payload: Dictionary)
## Emitted when the player DECLARES an improvement — the second axis (issue #442). Payload keys:
## { faction, improvement, kind, x, y, herd_id }. Main formats the matching verb
## (`cultivate` / `sow` / `tame` / `corral`).
##
## **ITS EMITTER IS THE WORK ROW'S `⌃`, AND THE COMPOSE SHEET NO LONGER DECLARES AT ALL**
## (`docs/plan_standing_upkeep.md` §4.7a ①). The sheet's checkbox was not the commit — the button that
## committed it read `Forage` — so ticking it and closing the sheet did nothing, reported from play
## repeatedly. The declaration is one click on the tab that owns the site's crew, and it reaches this
## signal through `_on_work_row_improvement_requested`, which carries the optimistic write. The sheet
## keeps the FORECAST.
##
## **IT CARRIES NO CREW** (`docs/plan_standing_upkeep.md` §2.5) — the verb DECLARES a build
## on the source, and the site's own crew raises it. A
## `workers` key rode this payload for one slice as a COMMAND token and the trailing token it
## produced is now a parse error; the one riding it today is the overlay's, and `format_improvement`
## does not read it.
signal improvement_requested(payload: Dictionary)

## The WITHDRAWAL of one of those declarations — { faction, x, y, herd_id }, Main formatting
## `unqueue <faction> <x> <y>` / `unqueue <faction> <herd_id>` (`docs/plan_standing_upkeep.md` §2.5).
## RELAYED from the work row's in-flight build chip (`BandPanelController`) and the site sheet's
## `Stop building` link (`DrawerComposeController`). It means *stop this build*.
##
## **ITS OWN SIGNAL BECAUSE ITS OWN GRAMMAR**: that one names a RUNG, this one names a SOURCE. It is
## also the fix for the defect where unticking re-sent the set verb at zero workers, which SET the
## declaration again instead of clearing it and left the rung stuck with no undo.
signal unqueue_requested(payload: Dictionary)

## ⛔ **PUT A SOURCE DOWN — `abandon <faction> <x> <y>`, which is NOT `unqueue`.** That one withdraws a
## declaration and leaves the row, its crew and its meter alone; this releases the holding itself, and
## it is the only undo a road with work banked on it has. Emitted by the road ladder's own control and
## built by `Main.format_abandon`.
signal abandon_requested(payload: Dictionary)


## > ⛔ RETIRED — **`build_kit_requested`** and **`upkeep_kit_requested`**: both verbs are refused by
## > the server now (`docs/plan_site_crews.md`), a build's and a site's tools following from the rung.

## Emitted when the player marks ONE worked row with their own rank — where the band gives it up when
## it cannot cover everything it holds (`docs/plan_standing_upkeep.md` §4.9 item 9b). Payload keys:
## { faction, band_id, x, y, herd_id, level }, `level` being `high` / `normal` / `low`. Main formats
## `work_priority <faction> <band_id> <source…> <level>`.
##
## **THE MARK IS A WORD ALL THE WAY DOWN.** `SourcePriority`'s ordinals put Normal at 0 (a default
## costs no wire bytes) while the band sheds Low, Normal, High, so the native decoder hands GDScript
## the WORD and nothing on this path ever holds a number it could sort on.
##
## No optimistic overlay and so no `pending_entity`: the mark is captured live off the allocation, and
## the server re-captures after every command, so it arrives on this command's own recapture.
signal work_priority_requested(payload: Dictionary)

## Emitted when the player stops a STAFFED row (a source sheet's `Stop working here`). Payload `{ faction, band_id, x, y, herd_id, material, branch, roadwork }`; Main formats
## `stop_labor <faction> <band_id> <source…>`. Records no overlay of its own, but `kind` and
## `pending_entity` ride along so `_on_stop_labor_requested` can drop that source's pending assign
## before the relay; the server restaffs the band at once and the next snapshot carries the row's absence.
signal stop_labor_requested(payload: Dictionary)

## Emitted when the player picks how a band splits a keeping POOL it cannot stretch
## (`docs/plan_standing_upkeep.md` §2.5). Payload keys: { faction, band_id, mode }, `mode` being
## `spread` or `priority`. Main formats `upkeep_mode <faction> <band_id> <mode>`.
##
## **IT IS A BAND POLICY, NOT A SOURCE ORDER** — which is what is left of the retired `maintain`
## once maintenance left the tile. The keeping CREW is set with `assign_labor … agriculture` /
## `husbandry`, i.e. through `assign_labor_requested` like every other standing role, so this signal
## carries the one decision the roles cannot express. RELAYED from `BandPanelController`, its only
## emitter.
signal upkeep_mode_requested(payload: Dictionary)
## A tribe member's scout range stepper (#862): `{ faction, band_id, range }`; Main formats
## `tribe_scout <faction> <band_id> <range>`. RELAYED from `BandPanelController`, its only emitter.
signal tribe_scout_requested(payload: Dictionary)
## A tribe-addressed command (`.claude/rules/client/tribe-panel.md`): `{action: work|stop|levy, faction, band_id,
## ...}`; Main formats `tribe_work` / `tribe_levy`. RELAYED from the tribe's page, the road card, the tile crew
## sheet and the rung card, none of which writes an optimistic overlay (a tribe's work has no row to shadow).
signal tribe_command_requested(payload: Dictionary)
## Emitted when the player sets, releases or claims a band order (#860). Payload `{ faction, band_id,
## kind, action, target, priority, x, y, herd_id }`; Main formats `band_order <faction> <band_id> <kind> ...`.
## RELAYED from `BandOrdersController`, the only emitter.
signal band_order_requested(payload: Dictionary)
## A logistics verb (Logistics L1, #1075): `{verb, faction, ...}` from `SupplyController`; Main formats `supply_move`,
## `supply_fill`, `supply_not_now` and `band_goal` (`Main.format_supply_command`).
signal supply_command_requested(payload: Dictionary)
## The leader screens' `assign_leader` (#956): `{faction, leader, band|tribe, fill?}` (`Main.format_leader_command`).
signal leader_command_requested(payload: Dictionary)
## Emitted when the player flips the faction page's HOSPITALITY toggle (issue #512,
## `docs/plan_band_fission.md` §Defection). Payload keys: { faction, open }. Main formats
## `set_hospitality <faction> open|closed`. A FACTION policy — whether another people's leavers and
## defecting parties may join this people's bands. RELAYED from `BandPanelController`, its only emitter.
signal hospitality_requested(payload: Dictionary)
signal warrior_settings_requested(payload: Dictionary)
## One group's order in the battle at the camp (`battle_order <faction> <band> army|militia <order> [pursue=]`).
## Payload keys: { faction, band_id, group, order, pursue? }. RELAYED from `BattleController`.
signal battle_order_requested(payload: Dictionary)
## The battle panel closed (the player's close, or its battle is gone).
signal battle_panel_closed
## The camp-under-attack story's map marks (threatened camps, arrows, flags, battlefield marks): `Main` hands them to MapView.
signal camp_story_map_changed(story: Dictionary)
## The muster points' map outline model, `{points, visible}` (`MusterController.map_changed`, relayed by the order of battle).
signal muster_map_changed(model: Dictionary)
## The selected headquarters' command range for the map (`ArmyMapController`; `{}` draws nothing).
signal command_range_changed(model: Dictionary)
## One order-of-battle command (`unit_draft` / `unit_resize` / ... / `unit_move`): `{ verb, faction, ... }`,
## spelled by `Main.format_unit_order`. RELAYED from `OrderOfBattleController`.
signal unit_order_requested(payload: Dictionary)
## Emitted for the diplomacy verbs (early diplomacy, issue #233): answering a dealing, proposing a trade
## over a standing link, and the faction page's gift toggle. `payload["command"]` names the verb
## (`Main.DIPLOMACY_*`) and `Main.format_diplomacy_command` spells it. RELAYED from
## `BandPanelController`, its only emitter.
signal diplomacy_command_requested(payload: Dictionary)
## Emitted when the player presses **Make** (count 1) or a suggestion's **Queue** (its whole count) in
## the Production overlay — an ORDER joins the back of the band's bench queue and nobody is recruited
## onto it. **The sim staffs the bench**, so there is no crew argument here: every order is staffed each
## turn from the band's idle hands, and there is no Crafter role card anywhere.
## Payload keys: { faction, band_id, recipe_id, count }. Main formats
## `bench_enqueue <faction> <band> recipe <id> count <n>`. RELAYED from `ProductionController`.
signal bench_enqueue_requested(payload: Dictionary)
## Emitted when a queued order's own `− n +` moves. Payload keys: { faction, band_id, order, count },
## `order` the order's index in `bench.orders` (0 = the head). Main formats
## `bench_order_count <faction> <band> order <i> count <n>`. RELAYED from `ProductionController`.
signal bench_order_count_requested(payload: Dictionary)
## Emitted when an order's ✕ is pressed — the well's ✕ is `order <worked>`. A drawn pile is lost (the control's
## tooltip says so). Payload keys: { faction, band_id, order }. Main formats
## `bench_remove <faction> <band> order <i>`. RELAYED from `ProductionController`.
signal bench_remove_requested(payload: Dictionary)
## Emitted when an order's ↑ is pressed — never on an unset index. Payload keys: { faction, band_id, order }.
## Main formats `bench_raise <faction> <band> order <i>`. RELAYED from `ProductionController`.
signal bench_raise_requested(payload: Dictionary)
## Emitted when a rung of an order's rank picker is pressed (#873): the player's own answer to which
## order the crew staffs first. Payload keys: { faction, band_id, order, level }, `order` the order's
## index in `bench.orders`, `level` one of `high` / `normal` / `low`. Main formats
## `bench_priority <faction> <band> order <i> <level>` — a SIBLING verb of `work_priority`, not a token
## of it. RELAYED from `ProductionController`.
signal bench_priority_requested(payload: Dictionary)
## Emitted when the bench's Auto switch is flipped. Payload keys: { faction, band_id, on }. Main formats
## `bench_auto <faction> <band> on|off`. RELAYED from `ProductionController`.
signal bench_auto_requested(payload: Dictionary)
## Emitted when the Skip link under a waiting auto order is pressed. Payload keys: { faction, band_id }.
## Main formats `bench_auto_skip <faction> <band>`. RELAYED from `ProductionController`.
signal bench_auto_skip_requested(payload: Dictionary)
## Emitted when a kit picker's Start is pressed (#780). Payload keys: { faction, band_id, kit_id, kits,
## recipe_ids }. Main formats `bench_enqueue_kit <faction> <band> kit <id> kits <n> recipe <id> ...`. RELAYED from `ProductionController`.
signal bench_enqueue_kit_requested(payload: Dictionary)
## Emitted when a kit order's box ✕ is pressed. Payload keys: { faction, band_id, kit_order }. Main formats
## `bench_remove_kit <faction> <band> kit_order <id>`. RELAYED from `ProductionController`.
signal bench_remove_kit_requested(payload: Dictionary)
## Emitted when a kit order's box ↑ is pressed. Payload keys: { faction, band_id, kit_order }. Main formats
## `bench_raise_kit <faction> <band> kit_order <id>`. RELAYED from `ProductionController`.
signal bench_raise_kit_requested(payload: Dictionary)
## Emitted when a kit row's − or + is pressed. Payload keys: { faction, band_id, kit_order, count } (whole kits).
## Main formats `bench_kit_count <faction> <band> kit_order <id> count <n>`. RELAYED from `ProductionController`.
signal bench_kit_count_requested(payload: Dictionary)
## Emitted when a bench row is dropped into a priority group. Payload keys: { faction, band_id, order | kit_order,
## level, place }. Main formats `bench_move <faction> <band> (order <i> | kit_order <id>) priority <level> place <k>`.
## RELAYED from `ProductionController`.
signal bench_move_requested(payload: Dictionary)
## Emitted on EVERY stepper press on the OPENING LOADOUT picker (issue #629) — the card holds no
## draft and defers no order. Payload keys:
## { faction, band_id, kits: [{id, count}], materials: [{id, units}], revert_kits, revert_materials }.
## Main formats `set_starting_loadout <faction> <band> [kit <id> <n>]... [material <id> <n>]...`.
## **The whole allocation goes in one line and never a diff** — the verb fails CLOSED and WHOLE
## server-side. The two `revert_*` maps are the pre-press allocation and are read only by
## `revert_starting_loadout`. RELAYED from `StartingLoadoutController`.
signal set_starting_loadout_requested(payload: Dictionary)
## Optimistic pending-labor state changed (Early-Game Labor slice 3b UX): carries the
## per-band pending map so MapView can draw the pending-action hex highlights. Main forwards
## it to `MapView.set_labor_pending`.
signal labor_pending_changed(pending: Dictionary)
## The player faction's {track: progress} row, pushed to MapView for the worked-source ready marks.
signal faction_knowledge_changed(knowledge: Dictionary)
signal next_turn_requested(steps: int)
## Emitted whenever the active command-targeting state changes. Carries a dict
## ({} when inactive) that Main forwards to MapView so the map can draw the
## reticle / valid-target glow / hover ETA.
signal targeting_changed(info: Dictionary)
## Emitted when the player clicks a band alert; Main forwards it to
## MapView.focus_on_tile so the map pans to the band that raised the alert.
signal alert_focus_requested(x: int, y: int)
## The "Shared sites" screen's map view changed (`WarnPlacesController.places_view_changed`): `Main` hands it to MapView.
signal places_view_changed(view: Dictionary)
## A place was picked on that screen: `Main` selects the hex on the map and brings it into view when it is off screen.
signal place_tile_requested(x: int, y: int, clear: Rect2)
## Emitted by the Beliefs popover's `show ▸`; Main forwards it to MapView.show_belief_place, which pans to the
## tile and shades the holder band's published reach until the band selection changes.
signal belief_place_show_requested(x: int, y: int, holder_entity: int)
## Emitted when a roster row (band or wildlife) is selected in the Occupants card.
## `kind` is "unit" (id = entity_id int) or "herd" (id = herd_id String). Main
## forwards it to MapView.select_occupant so the map selection ring follows the
## chosen occupant without a hex click.
signal roster_occupant_selected(kind: String, id: Variant)

## A CLIENT-SIDE note the player should see — an unanswered fork, a knowledge unlock, a command the
## transport could not seat. (Its first example was *"a refused quick-hunt"*, which retired with the
## map's double-click shortcut; the signal is unchanged and has other callers.) It used to be written straight into the left-dock command feed; that feed is retired and
## the surface these land on (`EventDockPanel`, System channel) belongs to `Main`, so the HUD emits
## and `Main` relays. Same shape as every other HudLayer signal: the coordinator mediates.
signal system_note_requested(label: String, detail: String)

## `band_id` (as a String) → the name this HUD gives that band, published on every snapshot from the
## player-band roster AND its detached parties. The sim writes `Band <BandId>` into a demographic
## event's label — an ID, not a row number — and repeats that id as a `band=` detail token, because a
## label is composed where no roster is in reach. The HUD's own name for the band is the cohort's
## `name` run through `HudFormat.band_name` (which tags a party with its mission word), so the two
## renderings differ by construction; the token is the only thing that can join them, and this map is
## the only place the join is possible.
signal band_labels_changed(labels: Dictionary)

## PURE FALLBACK build identifier of THIS client — used only when no git stamp is present.
## The real build id is the git stamp `scripts/run_stack.sh` writes to `res://build_stamp.txt`
## (`<commit-date>-<short-hash>[-dirty]`, mirroring the server's `CORE_SIM_BUILD_ID`), read via
## `ClientBuild.current()`. **No more hand-bumping** — the git stamp is the source of truth, and
## this const matches the server's own `dev-unknown` fallback. Shown in the bottom-centre overlay
## beside the server build so the running client+server builds can be confirmed at a glance.
const CLIENT_BUILD := "dev-unknown"
const ClientBuild := preload("res://src/scripts/ClientBuild.gd")
var _build_label: Label = null
var _server_build: String = "?"

@onready var layout_root: Control = $LayoutRoot
## The top-most container transient popovers parent into (see `popover_layer`).
var _popover_layer: Control = null
## **THE ROOM A FREE-FLOATING CARD MAY USE** — `LayoutRoot`'s rect pulled further off any surface
## that OVERLAYS an edge without reserving it (`set_overlay_inset`). It holds no children and draws
## nothing; it exists to BE a rect, so `AutoSizingPanel.room_bounds` goes on being one Control and a
## card's placement and its height fit still fall out of one number. Two rects rather than one
## because the HUD's own layout must NOT move for an overlay — that is what "overlay" means.
@onready var floating_room: Control = $FloatingRoom
## The gap between the two docks: the room the battle cards float in, so they cover neither dock.
@onready var center_room: Control = $LayoutRoot/RootColumn/ContentRow/CenterSpacer
@onready var left_dock_region: MarginContainer = $LayoutRoot/RootColumn/ContentRow/LeftDock
@onready var right_dock_region: MarginContainer = $LayoutRoot/RootColumn/ContentRow/RightDock
@onready var bottom_bar: HBoxContainer = $LayoutRoot/RootColumn/BottomBar
@onready var nav_backing: PanelContainer = $LayoutRoot/RootColumn/BottomBar/NavBacking
@onready var zoom_rail: VBoxContainer = $LayoutRoot/RootColumn/BottomBar/NavBacking/NavCluster/ZoomRail
@onready var zoom_in_button2: Button = $LayoutRoot/RootColumn/BottomBar/NavBacking/NavCluster/ZoomRail/ZoomInButton
@onready var zoom_out_button2: Button = $LayoutRoot/RootColumn/BottomBar/NavBacking/NavCluster/ZoomRail/ZoomOutButton
@onready var zoom_fit_button: Button = $LayoutRoot/RootColumn/BottomBar/NavBacking/NavCluster/ZoomRail/ZoomFitButton
@onready var zoom_level_label: Label = $LayoutRoot/RootColumn/BottomBar/NavBacking/NavCluster/ZoomRail/ZoomLevelLabel
@onready var victory_panel: PanelContainer = $LayoutRoot/RootColumn/ContentRow/RightDock/RightScroll/RightStack/VictoryPanel
@onready var victory_status_label: RichTextLabel = $LayoutRoot/RootColumn/ContentRow/RightDock/RightScroll/RightStack/VictoryPanel/Margin/VictoryLabel
@onready var telling_panel: PanelCard = $LayoutRoot/RootColumn/ContentRow/RightDock/RightScroll/RightStack/TellingPanel as PanelCard
@onready var telling_scroll: ScrollContainer = %TellingScroll
@onready var telling_label: RichTextLabel = %TellingLabel
@onready var left_dock_scroll: ScrollContainer = $LayoutRoot/RootColumn/ContentRow/LeftDock/LeftScroll
@onready var tile_panel: PanelCard = $LayoutRoot/RootColumn/ContentRow/LeftDock/LeftScroll/LeftStack/TilePanel as PanelCard
@onready var tile_detail: RichTextLabel = %TileDetail
@onready var occupant_detail: RichTextLabel = %OccupantDetail
# ONE card, ONE list, ONE drawer (docs/plan_tile_panel_layout.md). The chip strip carries the
# tile's standing condition and never scrolls; `%SubjectList` is the selectable list of subjects on
# this hex — the LAND first, then the bands and wildlife — and `%SubjectScroll` is the single,
# height-capped drawer every one of them fills. Only one drawer is ever open, which is what bounds
# the card: rows are ~30px, a compose block is 300+.
@onready var tile_chips: HFlowContainer = %TileChips
@onready var subject_list: VBoxContainer = %SubjectList
@onready var subject_scroll: ScrollContainer = %SubjectScroll
@onready var subject_body: VBoxContainer = %SubjectBody
# The 1px rule marking where the LIST ends and the DRAWER begins — without it the drawer's first
# row runs straight on from the last wildlife row and the two blocks read as one list.
@onready var subject_divider: Panel = %SubjectDivider
# Early-Game Labor allocation UI (slice 3b), all runtime-populated containers:
# the band's allocation panel (Working/Idle + assignment rows + Scout/Warrior + Move/Clear) and the
# herd "assign hunters" controls. (The LAND drawer has no container of its own: its sheets open from
# the door rows of `%TileDetail`.)
@onready var allocation_panel: VBoxContainer = %AllocationPanel
@onready var herd_assign_controls: VBoxContainer = %HerdAssignControls
@onready var left_stack: VBoxContainer = $LayoutRoot/RootColumn/ContentRow/LeftDock/LeftScroll/LeftStack
@onready var right_stack: VBoxContainer = $LayoutRoot/RootColumn/ContentRow/RightDock/RightScroll/RightStack
@onready var right_dock_scroll: ScrollContainer = $LayoutRoot/RootColumn/ContentRow/RightDock/RightScroll
@onready var turn_orb: TurnOrb = $LayoutRoot/RootColumn/BottomBar/TurnCluster
@onready var minimap_container: MarginContainer = $LayoutRoot/RootColumn/BottomBar/NavBacking/NavCluster/MinimapContainer

var hex_card: HexCard

# The right dock's TERRAIN LEGEND CARD is gone, with `L`, `LegendController` and its Name/Count sort
# header: the map's legend is the minimap picker's own popover now, keyed to whichever channel is
# painted (`.claude/rules/client/overlay-channels.md`). The left-dock COMMAND FEED is gone too: the
# event dock (`ui/EventDockPanel.gd`, its own CanvasLayer) replaced it, and the client-side notes
# that used to land in it are relayed out as `system_note_requested` instead.
const STACK_ADDITIONAL_MARGIN := 16.0
# ──────────────────────────────────────────────────────────────────────────────────────────────────

# The band's FODDER larder (Flora roster F3): hay stockpiled to feed penned animals — a SECOND stock
# distinct from the food larder above, in fodder/grass units (the raw `FODDER` `LocalStore` value,
# `fodder_per_biomass × biomass` scale, ~25× the food scale — NOT comparable to and never summed onto
# the food larder, and there is NO food-equivalent conversion of it: hay is feed, not food, and the
# pen's food-unit terms are retired). The per-pen draw OUT of this stock is `fodder_draw`, the herd
# drawer's feed-split hay term, in these same units. Shown as its own stat line beneath Food —
# **mirroring that line beat for beat**: the stock, then the `fodder_need` / `fodder_income` rate pair
# that moves it, then the `turns_of_fodder` runway (999 = infinity, the SAME sentinel and the same
# renderer as `turns_of_food`). It renders for a band that HAS hay **or OWES a hay bill**, so the band
# whose pens need hay it does not have is the first to see the row rather than the only one that
# cannot; a forager band with no animals still sprouts no Fodder line at all.
# (The larder-runway vocabulary — `DetailFormat.FOOD_UNLIMITED_GLYPH` / `DetailFormat.FOOD_RUNWAY_UNIT`
# — travelled to that module with BOTH its readers: the one renderer (`food_turns_text`) and the one
# Food/Provisions/Carried threshold tint that recognizes the row by looking for that same unit word.
# The tint went dead once already because the two drifted; they are now typed in one file.)
const UI_BALANCE_CONFIG_PATH := "res://src/config/ui_balance.json"
# Dock-card visibility preferences. Reuses the file `NarrativeForkPanel` already writes the voice
# register into — one prefs file, its own section; the path/section constants are borrowed.
const HUD_PANELS_CONFIG_SECTION := "hud_panels"
const CONFIG_KEY_VICTORY_SUPPRESSED := "victory_suppressed"
# Both reference cards start HIDDEN: the right dock is the narrative surface's home, and Victory /
# Terrain Types are look-it-up readouts the player opens on demand (V / L) rather than standing
# furniture competing with the telling for dock height.
const PANEL_SUPPRESSED_BY_DEFAULT := true
const DEFAULT_TRAVEL_SPEED := 3.0
const DEFAULT_TRAVEL_PREVIEW_LIMIT := 12
# The narrative panel is owned by _telling; Hud delegates to it.
## The client-side note sink the three controllers that post one are handed (the top bar's
## knowledge unlock, the turn orb's unanswered fork, targeting's two quarry refusals). It was a
## `CommandFeedController` reference until that feed retired; a Callable onto `note_system_event`
## now, because the panel those notes land on is not the HUD's to hold.
var _note_sink: Callable = Callable(self, "note_system_event")
var _topbar: FactionReadouts = null
var _telling: TellingPanel = null
# Victory's counterpart to the legend's `legend_suppressed` — the player-hidden state of a dock
# card, distinct from "no victory data to show".
var _victory_suppressed: bool = PANEL_SUPPRESSED_BY_DEFAULT
var victory_state: Dictionary = {}
# "What the player is looking at" — the selection triplet, lit-row kind, roster, sticky-selection
# guard. Every former `_selected_*` / `_roster_*` / `_selection.choice_tile()` member lives here now.
var _selection: HudSelectionState = null
# "The digested per-snapshot player world + the optimistic pending overlay" — player bands /
# expeditions, world herds, the forage-patch / food-module lookups, grid scalars, the
# losing-population diff, the snapshot turn, and pending labor. Former `_player_*` / `_band_labor.panel_band()` /
# `_band_labor.world_herds()` / `_band_labor.pending_labor()` / `_band_labor.current_turn()` / `_grid_*` / `_band_labor.prev_band_sizes()` /
# `_band_labor.forage_patch_lookup()` / `_band_labor.food_module_by_tile()` members live here now.
var _band_labor: HudBandLaborState = null
# The IDENTITY/LIST half of the selection card (HUD decomposition Phase 2b) — the tile-card header,
# the condition-chip strip, the roster/subject list, the row clicks + the fresh-hex auto-select. It
# is handed the SAME `_selection`/`_band_labor` instances; HudLayer relays its `roster_occupant_selected`
# and re-renders on its `subject_changed`. The DRAWER + compose stay on HudLayer (Phase 2c).
var _selectioncard: SelectionCardController = null
# "What the player is dialing but has not committed" (HUD decomposition Phase 2c-1) — the forage /
# hunt drawer compose blocks, the parties-zone party compose, and the open sheet's subject identity.
# Every former `_forage_assign_*` / `_hunt_assign_*` / `_send_party_*` / `_compose_kind` /
# `_compose_subject` member lives here now. The `ComposeSheet` NODE lives on `DrawerComposeController`
# beside the lifecycle that opens it — a model holds pure data, never a scene handle. This state is
# shared: BOTH HudLayer (the parties zone) and that controller (the drawer) hold the same instance.
var _compose: ComposeState = null

## **THE FORECAST QUERY SEAM** — the client's half of the command socket's request/response channel,
## shared by every sheet that composes a raid. It owns no socket: `Main` injects the sender and pumps
## the replies in (see `forecast_query()`), so the HUD asks questions without reaching the network and
## a harness can drive every state of it with no server at all.
var _forecast_query: ForecastQuery = ForecastQuery.new()
# ---- Selection-card in-place update caches (docs/plan_hud_decomposition.md §2a) --------------
# The selection card re-renders on EVERY snapshot; to avoid a one-frame teardown/reflow flash each
# controller caches the last-rendered STRUCTURE of its widget, so an unchanged restate PATCHES the
# existing nodes in place instead of freeing + rebuilding them (rebuild only on a structural change).
# The chip-slot / roster-row caches (`_tile_chip_slots` / `_subject_row_keys`) moved WITH the
# identity/list code into `SelectionCardController` (Phase 2b), the drawer-ACTIONS shape signatures
# (`_forage_drawer_shape` / `_herd_drawer_shape`) moved WITH the drawer-action builders into
# `DrawerComposeController` (Phase 2c-2b), and the drawer's RENDER diff state (`_tile_detail_lines_cache`
# + the fit-flight/last-height guards) moved WITH the render dispatch into `SubjectDrawerController`
# (Phase 2c-3).
# The Food/Morale disclosure cluster (carets + the shared breakdown popover). Owns `_disclosure_state`
# / the stashed payloads / the `PopupPanel`; `state()` feeds the per-render `DetailFormat.Context`.
# The three per-render tint scalars it used to sit beside (`_selected_band_food_turns` / `_morale` /
# `_output`) are GONE from this file: they were pure out-parameters of one render, so they became
# fields on that context, constructed locally by whichever host is about to render.
var _disclosures: DisclosureController = null
# The band/party detail-line producers (Food / Morale / Output / stockpile rows + the party rows).
# Shared BY REFERENCE with `BandPanelController`, which renders the same rows into the dock.
var _banddetail: BandDetailLines = null
# Generic section header for the outfit block (hosts both the scout + hunt send verbs).









# The player-faction split (single player band, all player bands, expeditions) captured each
# snapshot lives on `_band_labor` — see `player_band()` / `player_bands()` / `player_expeditions()`.

# The authoritative snapshot turn, the grid scalars, and the optimistic pending-labor overlay all
# live on `_band_labor` (`current_turn()` / `grid_width()` / `grid_height()` / `pending_labor()`).
# The forage / hunt / party compose state (the dialed worker counts, policies, crop, actor bands, the
# party's quarry and the two autofill one-shots) lives on `_compose` — see `ComposeState`.
# The COMMAND-TARGETING cluster (HUD decomposition): the three pending flows (move-band /
# send-expedition / pick-quarry), the floating banner, and the dispatch. It emits its OWN signals;
# HudLayer relays each. HudLayer keeps thin reflective delegators (`is_targeting_active` /
# `cancel_active_targeting` / `notify_targeting_click`). Constructed AFTER `_drawercompose` + BEFORE `_bandpanel`.
var _targeting: TargetingController = null
var travel_tiles_per_turn: float = DEFAULT_TRAVEL_SPEED
var travel_preview_turn_cap: int = DEFAULT_TRAVEL_PREVIEW_LIMIT
var left_dock: PanelDock
var right_dock: PanelDock
# Edges reserved by docked panels (Inspector, Band/City panel). Each reserver
# registers a (edge, size) contribution keyed by a StringName id; the whole HUD
# insets by the summed per-edge totals.
var _reservations: Dictionary = {}
## **SURFACES THAT COVER A BAND OF THE WINDOW WITHOUT RESERVING IT** — the event dock today, keyed by
## the same StringName id shape as `_reservations` and holding the same `{edge, size}`. They change
## NOTHING about the HUD's own layout (that is what makes them overlays), and exist so a
## FREE-FLOATING card — placed by arithmetic instead of by a container — can be told which band is
## already covered. See `set_overlay_inset`.
var _overlays: Dictionary = {}
# ---- The Telling (docs/plan_the_telling.md) --------------------------------
# The turn-orb / attention / fork cluster (HUD decomposition Phase 1b, docs/plan_hud_decomposition.md).
# The pending forks, stance axes, the cached `_band_attention` band half, the auto-opened set, and the
# fork panel all live in the controller now; `update_band_alerts` feeds its band half via
# `set_band_attention`, and the five reflective methods are thin delegators below.
var _turnorb: TurnOrbController = null
var _supply: SupplyController = null
var _leaders: LeaderController = null
## THE STAGE (`docs/plan_panel_stage.md`): the one place opened screens and the game's questions are shown. Built
## before every controller that hands it a surface.
var _stage: StageController = null
# The drawer's COMPOSE half (HUD decomposition Phase 2c-2b): the compose-sheet lifecycle and node, the
# drawer-action builders, the two compose builders and the compose-only forecast/gate/picker layer.
# HudLayer keeps the drawer RENDER DISPATCH and calls in; the two methods Main reaches by name
# (`is_compose_sheet_open` / `close_compose_sheet`) stay here as thin delegators below.
var _drawercompose: DrawerComposeController = null
# The BAND/CITY PANEL (HUD decomposition Phase 2d): the panel handle itself, the three zone builders
# (`band` / `work` / `parties`) and everything under them, the zone state that survives a snapshot
# (filter / sort / page / open strips / party compose), the cycler + snapshot refresh, and the
# map-focus routing the panel's own rows use. HudLayer keeps the drawer dispatch and the legacy flat
# `%AllocationPanel` host that call in; the three methods Main reaches by name
# (`set_band_city_panel` / `cycle_panel_band` / `focus_panel_band`) stay here as thin delegators below.
var _bandpanel: BandPanelController = null
# The "Take it to…" rung card both the Work tab's rows and a source's compose sheet open (issue #877).
# Constructed with the compose controller's collaborators and handed to both; its commands leave through
# `_bandpanel`'s signals, whose relays are wired below.
var _rungcard: RungCardController = null
## The band orders door (#860): the sends, the row lookups and the sheet request, shared by the Work tab
## and the compose sheets.
var _bandorders: BandOrdersController = null
# The selection drawer's RENDER DISPATCH (HUD decomposition Phase 2c-3): the one-drawer land/occupant
# dispatch, the land-drawer terrain-line producer, the `%AllocationPanel` occupant/expedition/band-move
# branches, and the height-capping fit path. HudLayer keeps the reflectively-reached `_render_selection_panel`
# and the two-host `_refresh_disclosure_hosts` calling in, and `_targeting` (the expedition panel's Move
# connects to `begin_move_band`; a band's verbs go through `_bandpanel.dispatch_verb`). Constructed AFTER
# `_bandpanel` — it dispatches into it and `_drawercompose`.
var _drawer: SubjectDrawerController = null
var _warn_off: WarnOffController = null
var _warn_places: WarnPlacesController = null
# The BAND/EXPEDITION ATTENTION PRODUCERS + orb jump-routing (HUD decomposition). Owns the OTHER half
# of the turn-orb attention model from `TurnOrbController`: it PRODUCES the band/expedition rows
# (`build_band_attention`, fed to `_turnorb.set_band_attention` from `update_band_alerts`) and ROUTES
# their "Jump →" (`on_turn_orb_focus`). Constructed AFTER `_bandpanel` (it holds it for the pen/awaiting
# jumps); it emits its own `alert_focus_requested`, which HudLayer relays.
var _attention: AttentionController = null
# The BOTTOM-BAR CHROME PLACEMENT cluster (issue #324): on a HORIZONTAL Band/City dock it parks the
# nav cluster + turn orb into that panel's single trailing rail and drops `BottomBar` out of layout, so
# `ContentRow` reclaims the ~164px the stacked bar used to cost on top of the panel's own height. A
# vertical dock is untouched. Constructed in `_ready` after `_connect_zoom_rail()`, since it MEASURES
# the nav backing and that call is what applies the stylebox whose padding is part of the measurement.
var _dockrow: DockRowController = null
# The Production overlay's launch edge: `_bandpanel.production_requested` (the header's ⚒) and
# `_bandorders.production_requested` reach `_production.launch`, so the controllers never talk to each other directly.
## The Production overlay's panel group (#993); open exactly while its overlay channel is active.
var _production: ProductionController = null
# The BATTLES cluster (`docs/plan_battles.md`): the battle panel, a free-floating card on the floating
# room, with the battles the server sent held by id.
var _battles: BattleController = null
# The AFTER-THE-BATTLE panel: what a camp's fate came to once the victory order was given (`camp_raided` ... events).
var _aftermath: CampAftermathController = null
# The orb's way-back rows of the two battle surfaces, merged into the one list the orb takes.
var _battle_rows: Array = []
var _aftermath_rows: Array = []
# Another people's asks (a card each, their orb rows hold End Turn) and the answers to ours (one panel a turn): #844.
var _asks: DealingAskController = null
var _replies: DealingReplyController = null
var _reply_rows: Array = []
# The CAMP-UNDER-ATTACK story (`docs/plan_battles.md`): the warning, the gates, the battle replay and the aftermath.
var _camp_story: CampStoryController = null
# The ORDER OF BATTLE panel (the army tree, its orders and equipment): opened from the Warrior card's link
# or the `B` hotkey, fed by the snapshot's `army` section.
var _order_of_battle: OrderOfBattleController = null
# The KNOWLEDGE SCREEN cluster (`docs/plan_knowledge_screen.md` §3): its own free-floating panel,
# launched from the Band/City panel HEADER beside the ⚒, showing what the faction knows, what it is
# learning and what it has earned and is not using. It emits NO command signals at all — knowledge is
# earned by practice, so the screen is a reading rather than a planner — which is why nothing is
# relayed off it; `_bandpanel.knowledge_requested` is the launch edge.
var _knowledge: KnowledgePanelController = null
# The OPENING LOADOUT cluster (issue #629): the turn-one outfitting picker, its own free-floating
# panel. It has NO launcher on the Band/City header — the window opens itself on the first frame the
# sim declares it open and is gone after the first turn advance, so a permanent launch glyph would
# advertise a screen that does not exist for 99% of a campaign. It comes back through its own reopen
# pill and through the turn orb's row.
var _loadout: StartingLoadoutController = null
# The OPENING CARD: the Telling's tick-0 lines on a modal card, once per world, in place of the
# outfitting card's first auto-open — and handing off to it. See `OpeningCardController`.
var _opening: OpeningCardController = null
# The spoken narrator (docs/plan_telling_narrator.md). Triggers arrive as signals from the Telling panel,
# the opening card and the fork card; this holds the controller that voices them.
var _narrator: NarratorController = null
var _inset_left: float = 0.0
var _inset_right: float = 0.0
var _inset_top: float = 0.0
var _inset_bottom: float = 0.0
## The per-edge depths `_overlays` covers, measured from each screen edge. **A MAXIMUM, where the
## reservations above are a SUM** — an overlay publishes how far in from the edge it is drawn, which
## already includes whatever displaced it inboard, so adding two would double-count the strip they
## share. Only the two horizontal edges are fed today (the event dock is the only overlay and it
## docks top or bottom), and the other two stay at zero rather than being left out, so a future
## overlay on a side edge needs no new arithmetic here.
var _overlay_left: float = 0.0
var _overlay_right: float = 0.0
var _overlay_top: float = 0.0
var _overlay_bottom: float = 0.0
## The `MarginContainer` theme constant `set_right_column_bottom_clearance` writes, and a sentinel no
## margin can hold, so "not captured yet" is distinguishable from a genuinely zero authored margin.
const RIGHT_DOCK_MARGIN_BOTTOM := &"margin_bottom"
const RIGHT_DOCK_MARGIN_UNCAPTURED := -1
var _right_dock_margin_bottom: int = RIGHT_DOCK_MARGIN_UNCAPTURED
var _right_column_bottom_clearance: float = 0.0

## ---- THE COMPOSE LAYER: the write surfaces are drawn ABOVE the overlay bar -----------------------
##
## **THE DEFECT IT CLOSES.** `HudLayer.tscn`'s root declares no `layer`, so the whole HUD sat on
## CanvasLayer 1 until `Main` raised it to `HUD_LAYER` (101) — while `EventDockPanel` puts ITSELF on
## 104 in its own `_ready`. A compose sheet parented onto this node therefore drew UNDER a top-docked
## event bar and, worse, took none of the clicks over it: the bar is `MOUSE_FILTER_STOP` by design
## (it eats its own clicks so the map beneath does not get them), so the sheet's `✕` and its Band /
## Kit rows were simply unreachable under it. Reported from play with screenshots.
##
## **ONE LAYER ABOVE THE DOCK, STATED AS THAT RELATION rather than as the number it evaluates to.**
## The ladder it joins is `BandCityPanel.LAYER_INDEX` (103) → `EventDockPanel.LAYER_INDEX` (104) →
## `WORK_INSPECTOR_LAYER_INDEX` (105) → this → `Main`'s `PauseLayer` (200), which still covers
## everything. No cycle: `EventDockPanel`
## references nothing on `HudLayer` at class-load time, so the `const` direction runs one way only
## (see `.claude/rules/client/hud-modules.md`).
##
## ⛔ **THE BAND/CITY PANEL CHANGED SIDES, AND THAT IS A DECISION RATHER THAN A SIDE EFFECT.** The
## sheet used to sit at `HUD_LAYER` (101), i.e. UNDER the panel's 103; at 106 it is over it, and
## `ComposeSheet` IS a full-viewport `MOUSE_FILTER_STOP` dismiss catcher. So with a sheet open, the
## first click anywhere on the Band/City panel is swallowed as a dismissal instead of reaching the
## panel. **Intended, and not to be re-litigated**: no integer is both above 104 and below 103, a
## click on the panel IS a click outside the sheet, and one click to put a transient write surface
## away before using the persistent command centre is the wanted behaviour. The one case where the
## sheet would be sabotaging its own affordance — its `Work tab` link, which sends the player to a
## board on 103 — is closed by `DrawerComposeController._navigate_to_work_tab` closing the sheet as
## it navigates. `.claude/rules/client/panel-framework.md` carries the long form.
## **THE WORK INSPECTOR'S OWN LAYER, ONE ABOVE THE EVENT DOCK** (`docs/plan_standing_upkeep.md` §4.9
## item 12d). The Band panel's work-board inspector is a persistent, NON-MODAL, viewport-centred
## `WorkInspectorDialog` now rather than a strip inside the work zone, and it takes a layer for the one
## property that makes the rehost work: a `CanvasLayer` child does not participate in any zone's
## layout, so no expansion of that card can ever cost the board a row again.
##
## **ABOVE THE BAR (104) BECAUSE IT IS A SURFACE YOU WRITE INTO** — the bar is `MOUSE_FILTER_STOP` by
## design, so a picker drawn under it is not merely obscured but unreachable, which is the same
## autopsy `COMPOSE_LAYER_INDEX` below carries.
##
## ⛔ **AND BELOW THE COMPOSE LAYER, WHICH IS WHY THAT CONST IS NOW RELATIVE TO THIS ONE.**
## `ComposeSheet` IS a full-viewport `MOUSE_FILTER_STOP` dismiss catcher with its card centred inside
## it; a centred dialog drawn OVER it would take the clicks meant for that card and leave a modal sheet
## partly unreachable. So the sheet stays on top and a click on this dialog with a sheet open is a
## dismissal — exactly the trade already accepted for the Band/City panel itself.
## (The order of battle has no layer of its own: it is a work screen on the panel stage.)
const WORK_INSPECTOR_LAYER_INDEX := EventDockPanel.LAYER_INDEX + 1
## The node the const names, created in `_ready` (see `work_inspector_host`).
const WORK_INSPECTOR_LAYER_NAME := &"WorkInspectorLayer"
var _work_inspector_layer: CanvasLayer = null

const COMPOSE_LAYER_INDEX := WORK_INSPECTOR_LAYER_INDEX + 1
## The node the const names, created in `_ready` (see `compose_host`).
const COMPOSE_LAYER_NAME := &"ComposeLayer"
var _compose_layer: CanvasLayer = null

## The host a compose surface parents itself into — the drawer's compose sheet
## (`DrawerComposeController`).
##
## **NOT `self`, WHICH IS WHAT IT USED TO BE.** Everything else a `RefCounted` controller parents onto
## this node (the fork panel, the targeting banner, the disclosure popover, the confirm dialog) is
## content the event bar may legitimately overlap; a compose sheet is a MODAL WRITE surface, and a
## surface you are typing into cannot be under an overlay that swallows the pointer.
##
## A sibling `CanvasLayer` carries an identity transform (no `offset` / `scale` / `transform` is set
## on it), so the sheet's viewport arithmetic — `ComposeSheet._sync_to_viewport`, which reads
## `get_viewport().get_visible_rect()` and writes a parent-local `position` — resolves to exactly the
## global coordinates it did as a child of the HUD.
## Reached by `Main` through `has_method` for the Esc claimant chain (`Main.escape_claimant`).
func is_supply_sheet_open() -> bool:
    return _supply != null and _supply.is_sheet_open()

func close_supply_sheet() -> void:
    if _supply != null:
        _supply.close_sheet()

## The leader sheet, for the same Esc claimant chain.
func is_leader_sheet_open() -> bool:
    return _leaders != null and _leaders.is_sheet_open()

func close_leader_sheet() -> void:
    if _leaders != null:
        _leaders.close_sheet()

## The `leaders` section's configured statistics. `Main` sends it ahead of `update_leaders`, which re-renders.
func update_leader_statistics(statistics_variant: Variant) -> void:
    if statistics_variant is Array:
        _leaders.set_statistics(statistics_variant)

## The snapshot's `leaders` section (the player's own people, whole list). `Main` sends it ahead of the
## populations and the command events, which read the leaders' rows.
func update_leaders(leaders_variant: Variant) -> void:
    if not (leaders_variant is Array):
        return
    _leaders.set_leaders(leaders_variant)
    _turnorb.set_event_attention(_attention.event_attention())
    _bandpanel.rerender()

func compose_host() -> Node:
    return _compose_layer

## The host the Band panel's work inspector parents its dialog into — see `WORK_INSPECTOR_LAYER_INDEX`
## for the ladder and for why it is neither `self` nor the compose layer.
func work_inspector_host() -> Node:
    return _work_inspector_layer

## Is the Band panel's work inspector dialog up? Reached BY NAME from `Main._unhandled_input` for the
## ESC chain (`Main.escape_claimant`), the `is_compose_sheet_open` idiom — a `has_method` probe that
## fails SILENTLY, so this method must stay callable on the HUD node.
func is_work_inspector_open() -> bool:
    return _bandpanel != null and _bandpanel.is_work_inspector_open()

## …and put it away. ESC's handler, and the twin of `close_compose_sheet`.
func close_work_inspector() -> void:
    if _bandpanel != null:
        _bandpanel.close_work_inspector()

## Is a KNOWLEDGE READING open on the knowledge screen? Reached BY NAME from `Main._unhandled_input`
## for the ESC chain, the `is_compose_sheet_open` idiom — a `has_method` probe that fails SILENTLY,
## so this method must stay callable on the HUD node.
##
## ⛔ **IT ANSWERS FOR THE READING, NOT FOR THE SCREEN.** With the screen open and nothing selected
## this is `false`, so ESC falls through to the pause menu exactly as it did before
## (`docs/plan_knowledge_rows.md` §4 asks ESC to close the reading and asks nothing about the screen).
func is_knowledge_detail_open() -> bool:
    return _knowledge != null and _knowledge.is_detail_open()

## …and put the reading away. ESC's handler, and the twin of `close_work_inspector`.
func close_knowledge_detail() -> void:
    if _knowledge != null:
        _knowledge.close_detail()

## Does the stage hold anything? `Main.escape_claimant` asks BY NAME (a `has_method` probe), so this stays a thin
## delegator on the HUD node: a failed probe fails SILENTLY and Esc would fall through to the pause menu.
func is_stage_open() -> bool:
    return _stage != null and not _stage.is_empty()

## ESC on the stage: one step of Back (`StageController.back`).
func stage_back() -> void:
    if _stage != null:
        _stage.back()

## The stage, for the harnesses' assertions.
func stage() -> StageController:
    return _stage

## Is the opening card up? `Main.escape_claimant` asks BY NAME (a `has_method` probe).
func is_opening_card_open() -> bool:
    return _opening != null and _opening.is_open()

## ESC on the opening card — the same hand-off to the outfitting card as its button.
func dismiss_opening_card() -> void:
    if _opening != null:
        _opening.dismiss()

## The opening card's controller, for the harnesses' assertions.
func opening_card() -> OpeningCardController:
    return _opening

## The popover layer, raised to the last child so it draws and picks above everything the HUD added since.
func popover_layer() -> Control:
    move_child(_popover_layer, get_child_count() - 1)
    return _popover_layer

## The controllers and models hold each other in reference loops, so they would outlive the HUD and
## show as leaked at exit; this empties every reference they hold once nothing can call in (#1142).
func _notification(what: int) -> void:
    if what == NOTIFICATION_PREDELETE:
        HudTeardown.release_from(self)

func _ready() -> void:
    # FIRST, before any controller is constructed: each is handed `self` as its host and reads
    # `compose_host()` / `work_inspector_host()` back off it lazily, and a null here would silently
    # re-parent a sheet onto the HUD — the exact bug these layers exist to close, and one that shows
    # only when a bar is docked.
    _work_inspector_layer = CanvasLayer.new()
    _work_inspector_layer.name = WORK_INSPECTOR_LAYER_NAME
    _work_inspector_layer.layer = WORK_INSPECTOR_LAYER_INDEX
    add_child(_work_inspector_layer)
    _compose_layer = CanvasLayer.new()
    _compose_layer.name = COMPOSE_LAYER_NAME
    _compose_layer.layer = COMPOSE_LAYER_INDEX
    add_child(_compose_layer)
    _selection = HudSelectionState.new()
    _band_labor = HudBandLaborState.new()
    # Both compose floors start on the sim's own default (the food peak); the number stays in
    # `SourceForecast`, not in the model.
    _compose = ComposeState.new(SourceForecast.DEFAULT_HARVEST_FLOOR)
    # The faction readouts cluster. **IT OWNS NO NODES AT ALL SINCE THE TOP-RIGHT BLOCK WAS RETIRED**
    # (issue #450): the Sedentarization meter, the demographics line, the discovered-sites strip and
    # the knowledge strip were the eight Labels it rendered into, and the faction page's `band` and
    # `knowledge` zones say all of it better. What survives is the INGEST — the per-faction snapshot
    # arrays, filtered to the player and retained, which that page reads back through
    # `faction_tracks` / `faction_sedentarization` / `faction_discovered_sites`.
    # **IT TAKES NO INJECTION AT ALL NOW.** Its one collaborator was `_note_sink`, for the one-shot
    # `"<Track> learned"` nudge onto the event dock's System channel; the turn orb's knowledge rows
    # supersede that note (`docs/plan_knowledge_screen.md` §5), so the cluster is pure ingest again.
    _topbar = FactionReadouts.new()
    # The telling GROWS TO FIT its current page, capped at `PAGE_MAX_HEIGHT` (docs/plan_the_telling_book_ux.md),
    # so it no longer needs a dock-scroll ceiling to fit against — a page is bounded (one turn's beats), and
    # the right dock's own scroll stacks it above Victory + Terrain Types with no bespoke height math.
    _telling = TellingPanel.new(telling_panel, telling_scroll, telling_label)
    # Turn orb / attention / fork — constructed AFTER _telling (it needs it), handed the HUD
    # CanvasLayer as the host it parents the fork panel into. It emits its OWN signals; HudLayer
    # relays each onto the signals Main connects to (the controller never emits a HudLayer signal).
    _stage = StageController.new()
    _stage.setup(self, floating_room, center_room)
    # THE HUD'S ONE DRAW ORDER, back to front: map, stage, the docked chrome (`LayoutRoot`: docks, bars, the orb),
    # then the popover layer. The stage sits BEHIND the chrome, so a docked panel wins any overlap and picking
    # follows the draw order; transient popovers live in `popover_layer()`, above everything.
    move_child(_stage.root(), layout_root.get_index())
    _popover_layer = Control.new()
    _popover_layer.name = "PopoverLayer"
    _popover_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _popover_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    add_child(_popover_layer)
    turn_orb.popover_host_provider = popover_layer
    # The stage's region follows the two rects it is the intersection of; a dock moving, the event bar and a window
    # resize all reach it through one of them (and through `_refit_floating_cards` for the writers that set them).
    floating_room.resized.connect(_stage.refit_room)
    center_room.resized.connect(_stage.refit_room)
    _turnorb = TurnOrbController.new(turn_orb, self, _telling, _note_sink)
    _turnorb.set_stage(_stage)
    _stage.changed.connect(_turnorb.on_stage_changed)
    _stage.waiting_requested.connect(_turnorb.open_attention_list)
    _turnorb.answer_fork_requested.connect(func(payload: Dictionary) -> void: answer_fork_requested.emit(payload))
    _turnorb.proposal_action_requested.connect(func(payload: Dictionary) -> void: chief_proposal_requested.emit(payload))
    _narrator = NarratorController.new()
    _narrator.setup(self)
    _telling.page_shown.connect(_narrator.speak.bind(HudNarratorVocab.SOURCE_PANEL))
    _telling.narration_stopped.connect(_narrator.stop_source.bind(HudNarratorVocab.SOURCE_PANEL))
    _turnorb.narration_requested.connect(_narrator.speak.bind(HudNarratorVocab.SOURCE_FORK))
    _turnorb.narration_stopped.connect(_narrator.stop_source.bind(HudNarratorVocab.SOURCE_FORK))
    # Preload the model once the HUD is in the tree (a no-op outside the game scene).
    _narrator.activate.call_deferred()
    _turnorb.advance_requested.connect(func() -> void: next_turn_requested.emit(1))
    # `_turnorb.focus_requested` is wired to `_attention.on_turn_orb_focus` further down, once `_attention`
    # exists (it needs `_bandpanel` for the expedition/pen jumps). The orb never emits during construction,
    # so deferring the connect is safe.
    # The selection card's identity/list half. Handed the three card nodes + the SAME selection/labor
    # models (it reads the labor readers straight off `_band_labor` now). A row/land click emits
    # `subject_changed` (HudLayer closes the compose sheet + re-renders), and `roster_occupant_selected`
    # relays to Main.
    _selectioncard = SelectionCardController.new(
        tile_panel, tile_chips, subject_list, _selection, _band_labor)
    _selectioncard.subject_changed.connect(_on_selection_subject_changed)
    # The units on a hex are the order of battle's to name: the card asks, it never holds the army.
    _selectioncard.set_units_provider(func(x: int, y: int) -> Array: return _order_of_battle.armies_at(x, y))
    _selectioncard.set_battles_provider(func(x: int, y: int) -> Array: return _battles.battles_on_tile(Vector2i(x, y)))
    _selectioncard.battle_requested.connect(func(id: int) -> void: _battles.reopen(id))
    _selectioncard.army_unit_requested.connect(
        func(row: Dictionary) -> void: _order_of_battle.show_unit(int(row["id"])))
    _selectioncard.roster_occupant_selected.connect(func(kind: String, id: Variant) -> void: roster_occupant_selected.emit(kind, id))
    # The drawer's compose half. Handed the SAME state models, the two drawer-action containers it
    # fills, the selection card it anchors the sheet beside, the HUD CanvasLayer as the host it
    # parents that sheet into, and the three HudLayer helpers that keep callers on this side.
    _rungcard = RungCardController.new(_band_labor, _topbar, self)
    _bandorders = BandOrdersController.new(_band_labor)
    _bandorders.band_order_requested.connect(
        func(payload: Dictionary) -> void: band_order_requested.emit(payload))
    _drawercompose = DrawerComposeController.new(
        _compose, _band_labor, _selection, _topbar, _selectioncard, self,
        herd_assign_controls, tile_panel,
        _resolve_assign_band, _herd_label_for_id, _emit_assign_labor)
    # A priority mark / `Stop working here` from a source sheet go straight out (#871): live on the
    # allocation, so no overlay of their own. A stop does drop the source's pending assign first.
    _drawercompose.work_priority_requested.connect(
        func(payload: Dictionary) -> void: work_priority_requested.emit(payload))
    _drawercompose.stop_labor_requested.connect(_on_stop_labor_requested)
    # **STOP BUILDING, FROM A SITE'S OWN SHEET** rides the work row chip's relay, so the optimistic half
    # (`record_pending_unqueue`) is written once whichever control ended the build.
    _drawercompose.unqueue_requested.connect(_on_queue_row_unqueue_requested)
    # **THE ROAD LADDER'S DECLARATION GOES STRAIGHT OUT — no optimistic overlay write.**
    # `_on_work_row_improvement_requested` records a pending LABOR ROW before it relays, which is
    # right for a `⌃` on the work board; a road has no work row, so there is nothing to record and
    # nothing a failed send would have to roll back. Same shape as the `extend_pen` relay below.
    _drawercompose.road_improvement_requested.connect(
        func(payload: Dictionary) -> void: improvement_requested.emit(payload))
    # **AND THE UNDO BESIDE IT.** `unqueue` withdraws a declaration; once work is banked the verb that
    # releases a keeper is `abandon`, which had no surface at all — so a road handed to the wrong band
    # could not be taken back. Relayed with no optimistic write for the reason above: a road has no
    # labor row to shadow, so a failed send has nothing to roll back.
    _drawercompose.road_abandon_requested.connect(
        func(payload: Dictionary) -> void: abandon_requested.emit(payload))
    # **THE COMPOSE SHEET ASKS FOR THE WORK TAB; THE PANEL IS REACHED ONLY FROM HERE** (§4.7a ①).
    # `_bandpanel` is constructed BELOW this line, so the relay is a lambda rather than a direct
    # connection to its method — by the time a link can be clicked it is populated, which is the same
    # lazy binding the `verb_pick_cancelled` relay below takes for the same reason.
    _drawercompose.work_tab_requested.connect(
        func(band_entity: int) -> void: _bandpanel.show_work_tab(band_entity))
    _targeting = TargetingController.new(
        _band_labor, _drawercompose, self, _resolve_assign_band, _after_pending_change)
    _targeting.targeting_changed.connect(func(info: Dictionary) -> void: targeting_changed.emit(info))
    # **WHILE A MAP PICK IS ARMED OR PRE-SELECTING THE STAGE STEPS ASIDE** (strip and surface): any non-empty targeting
    # descriptor counts, the passive pre-select of an open Trade or Deny sheet included. It comes back as it was.
    _targeting.targeting_changed.connect(func(info: Dictionary) -> void:
        _stage.set_suspended(not info.is_empty()))
    _targeting.move_band_requested.connect(func(payload: Dictionary) -> void: move_band_requested.emit(payload))
    _targeting.send_expedition_requested.connect(
        func(payload: Dictionary) -> void: send_expedition_requested.emit(payload))
    # **A CANCELLED VERB PICK LEAVES ITS SHEET OPEN** (issue #529) — Esc / the banner's Cancel /
    # right-click take the pick down and the sheet re-renders un-armed; a second Esc closes the sheet.
    # `_bandpanel` is constructed below, so the relay binds it lazily, the `rerender` nudge's pattern.
    _targeting.verb_pick_cancelled.connect(func() -> void: _bandpanel.on_verb_pick_cancelled())
    # The detail-row disclosure cluster (the Food/Morale carets + the breakdown popover they open).
    # It owns that cluster's ONLY `add_child`, so it is handed the HUD CanvasLayer as the host it
    # parents the popover into (the `TurnOrbController` pattern), plus `_refresh_disclosure_hosts` —
    # the single inbound re-render edge, which is the one thing about the hosts HudLayer still knows.
    _disclosures = DisclosureController.new()
    _disclosures.setup(self, _refresh_disclosure_hosts)
    # The band/party DETAIL-LINE producers — the stateful half of the detail-line family (the pure
    # half is `DetailFormat`'s statics). Constructed AFTER `_disclosures`, which it registers the
    # Food/Morale rows through, and handed the labor model plus the one genuine injection,
    # `_herd_label_for_id` (it reads three collaborators here, so it cannot fold onto the labor model).
    # BOTH detail hosts render through this one instance: the Occupants-card drawer below, and
    # `BandPanelController`'s vitals label + parties inspector strip.
    # It takes NO faction-scope cluster: the dormant `Fodder:` row's hover is a fixed sentence
    # (`DetailFormat.fodder_dormant_row`).
    _banddetail = BandDetailLines.new(_band_labor, _disclosures, _herd_label_for_id, _topbar.ladder_rungs,
        _topbar.faction_sedentarization)
    # The Band/City panel. Constructed AFTER `_disclosures` (the vitals row wires its carets through
    # it) and `_banddetail` (it renders its rows), and handed the SAME state models, the selection card
    # it routes map focus through, the HUD CanvasLayer as the host it parents its confirm dialog into,
    # and the six HudLayer helpers that keep callers on this side. It emits its OWN five signals; each
    # relays onto the HudLayer signal Main connects to.
    _bandpanel = BandPanelController.new(
        _band_labor, _compose, _selectioncard, _disclosures, _banddetail, self,
        _emit_assign_labor, _herd_label_for_id, _targeting, _topbar)
    _bandpanel.set_rung_card(_rungcard)
    _drawercompose.set_work_strip_sources(_bandpanel, _rungcard)
    _drawercompose.set_band_orders(_bandorders)
    _bandpanel.set_band_orders(_bandorders)
    # LOGISTICS (L1): the supply sheet, the Stores rows' actions and the orb's supply rows are one cluster.
    _supply = SupplyController.new()
    _supply.setup(compose_host, _turnorb)
    _supply.command_requested.connect(func(payload: Dictionary) -> void: supply_command_requested.emit(payload))
    _bandpanel.set_supply(_supply)
    # THE LEADER SCREENS (#956): the picker and assign panel, the leader blocks, the Leaders tab and the orb's rows.
    _leaders = LeaderController.new()
    _leaders.setup(compose_host, _turnorb, _bandpanel)
    _leaders.command_requested.connect(func(payload: Dictionary) -> void: leader_command_requested.emit(payload))
    _bandpanel.set_leaders(_leaders)
    _bandorders.order_sheet_requested.connect(_drawercompose.open_order_sheet)
    _bandorders.stores_requested.connect(func() -> void: _bandpanel.show_stores_tab())
    # A click on a Work-tab row opens that source's sheet (issue #877): the row has already selected
    # the source, and the compose controller resolves the selection and opens the right sheet.
    _bandpanel.source_sheet_requested.connect(_drawercompose.open_source_sheet)
    _bandpanel.cancel_order_requested.connect(
        func(band: Dictionary, scope: String) -> void: cancel_order_requested.emit(band, scope))
    _bandpanel.upkeep_mode_requested.connect(
        func(payload: Dictionary) -> void: upkeep_mode_requested.emit(payload))
    _bandpanel.tribe_scout_requested.connect(
        func(payload: Dictionary) -> void: tribe_scout_requested.emit(payload))
    _bandpanel.tribe_command_requested.connect(
        func(payload: Dictionary) -> void: tribe_command_requested.emit(payload))
    _drawercompose.tribe_command_requested.connect(
        func(payload: Dictionary) -> void: tribe_command_requested.emit(payload))
    _bandpanel.hospitality_requested.connect(
        func(payload: Dictionary) -> void: hospitality_requested.emit(payload))
    # The militia card's count and war party, and the tribe page's guard line. Mediated HERE, in the
    # coordinator: the panel and the order-of-battle controller never hold each other.
    _bandpanel.militia_requested.connect(
        func(payload: Dictionary) -> void: warrior_settings_requested.emit(payload))
    _bandpanel.war_party_requested.connect(
        func(payload: Dictionary) -> void: unit_order_requested.emit(payload))
    _bandpanel.order_of_battle_requested.connect(func(unit_id: int) -> void: _order_of_battle.open_view(unit_id))
    _bandpanel.diplomacy_command_requested.connect(
        func(payload: Dictionary) -> void: diplomacy_command_requested.emit(payload))
    # The work row's in-flight build chip joins the site sheet's `Stop building` on the ONE
    # `unqueue_requested` edge — the payloads are identical, so `Main.format_unqueue` serves both.
    # **THE WITHDRAWAL'S OPTIMISTIC HALF RIDES THIS RELAY**, which is why it is a method rather than a
    # lambda — see `_on_queue_row_unqueue_requested`.
    _bandpanel.unqueue_requested.connect(_on_queue_row_unqueue_requested)
    # …and the ring, whose entry point moved to the work row's standing-rung mark (§4.9 item 12c).
    _bandpanel.extend_pen_requested.connect(
        func(payload: Dictionary) -> void: extend_pen_requested.emit(payload))
    _bandpanel.work_priority_requested.connect(
        func(payload: Dictionary) -> void: work_priority_requested.emit(payload))
    _bandpanel.stop_labor_requested.connect(_on_stop_labor_requested)
    # The WORK row's `⌃` is the DECLARATION now (`docs/plan_standing_upkeep.md` §4.7a ①), and this
    # relay carries its optimistic write — see `_on_work_row_improvement_requested`.
    _bandpanel.improvement_requested.connect(_on_work_row_improvement_requested)
    _bandpanel.send_denial_raid_requested.connect(
        func(payload: Dictionary) -> void: send_denial_raid_requested.emit(payload))
    _bandpanel.send_trade_expedition_requested.connect(
        func(payload: Dictionary) -> void: send_trade_expedition_requested.emit(payload))
    _bandpanel.station_expedition_requested.connect(
        func(payload: Dictionary) -> void: station_expedition_requested.emit(payload))
    _bandpanel.recall_expedition_requested.connect(
        func(payload: Dictionary) -> void: recall_expedition_requested.emit(payload))
    _bandpanel.split_band_requested.connect(
        func(payload: Dictionary) -> void: split_band_requested.emit(payload))
    _bandpanel.alert_focus_requested.connect(
        func(x: int, y: int) -> void: alert_focus_requested.emit(x, y))
    _bandpanel.belief_place_show_requested.connect(
        func(x: int, y: int, holder: int) -> void: belief_place_show_requested.emit(x, y, holder))
    # **THE ROADWORK ROSTER'S `✕`, ONTO THE SAME `abandon` THE ROAD LADDER'S BUTTON TAKES** (arc
    # #532). Two emitters, one relay target and one `Main.format_abandon` — a second command path
    # would be a second place for the verb's grammar to drift. No optimistic write, for the reason
    # the drawer's relay above states: a road has no labor row to shadow.
    _bandpanel.road_abandon_requested.connect(
        func(payload: Dictionary) -> void: abandon_requested.emit(payload))
    _bandpanel.roster_occupant_selected.connect(
        func(kind: String, id: Variant) -> void: roster_occupant_selected.emit(kind, id))
    # PRODUCTION OVERLAY. Constructed after `_bandpanel` because the launch edge comes off it, and
    # handed the SAME labor model plus this CanvasLayer as the node it parents its panel into (a
    # `RefCounted` cannot `add_child` — the `TurnOrbController` pattern). Its two command signals relay
    # onto HudLayer's, like every other controller's; the two controllers are mediated here and never
    # hold each other.
    # The menu's room is the stage's region (`StageController.region()`); `floating_room` is only where its node is
    # first parented, before the stage takes it.
    _production = ProductionController.new()
    _production.setup(self, floating_room, _band_labor, _stage,
        func() -> Dictionary: return _selection.unit(), _herd_label_for_id)
    _production.close_requested.connect(func() -> void: production_close_requested.emit())
    _production.open_requested.connect(func() -> void: production_open_requested.emit())
    _production.focus_changed.connect(
        func(making: Array, open_entity: int) -> void: production_focus_changed.emit(making, open_entity))
    _production.bench_enqueue_requested.connect(
        func(payload: Dictionary) -> void: bench_enqueue_requested.emit(payload))
    _production.bench_order_count_requested.connect(
        func(payload: Dictionary) -> void: bench_order_count_requested.emit(payload))
    _production.bench_remove_requested.connect(
        func(payload: Dictionary) -> void: bench_remove_requested.emit(payload))
    _production.bench_raise_requested.connect(
        func(payload: Dictionary) -> void: bench_raise_requested.emit(payload))
    _production.bench_priority_requested.connect(
        func(payload: Dictionary) -> void: bench_priority_requested.emit(payload))
    _production.bench_auto_requested.connect(
        func(payload: Dictionary) -> void: bench_auto_requested.emit(payload))
    _production.bench_auto_skip_requested.connect(
        func(payload: Dictionary) -> void: bench_auto_skip_requested.emit(payload))
    _production.bench_enqueue_kit_requested.connect(
        func(payload: Dictionary) -> void: bench_enqueue_kit_requested.emit(payload))
    _production.bench_remove_kit_requested.connect(
        func(payload: Dictionary) -> void: bench_remove_kit_requested.emit(payload))
    _production.bench_raise_kit_requested.connect(
        func(payload: Dictionary) -> void: bench_raise_kit_requested.emit(payload))
    _production.bench_kit_count_requested.connect(
        func(payload: Dictionary) -> void: bench_kit_count_requested.emit(payload))
    _production.bench_move_requested.connect(
        func(payload: Dictionary) -> void: bench_move_requested.emit(payload))
    _bandpanel.production_requested.connect(
        func(band: Dictionary) -> void: _production.launch(band))
    _battles = BattleController.new()
    _battles.setup(self, _band_labor, _stage)
    _battles.battle_order_requested.connect(
        func(payload: Dictionary) -> void: battle_order_requested.emit(payload))
    _battles.battle_panel_closed.connect(
        func() -> void: battle_panel_closed.emit())
    _battles.victory_order_requested.connect(
        func(payload: Dictionary) -> void:
            var stamped := payload.duplicate()
            stamped["faction"] = HudConst.PLAYER_FACTION_ID
            unit_order_requested.emit(stamped))
    # The panels put away are way-back rows in the turn orb (mediated here: the controllers never hold each other).
    _battles.battle_rows_changed.connect(func(rows: Array) -> void:
        _battle_rows = rows
        _turnorb.set_battle_rows(_battle_rows + _aftermath_rows + _reply_rows))
    _aftermath = CampAftermathController.new()
    _aftermath.setup(self, _band_labor, _stage)
    _aftermath.rows_changed.connect(func(rows: Array) -> void:
        _aftermath_rows = rows
        _turnorb.set_battle_rows(_battle_rows + _aftermath_rows + _reply_rows))
    _order_of_battle = OrderOfBattleController.new()
    _order_of_battle.setup(self, _stage)
    # **THE FACTION PAGE'S ARMY ZONE REPORTS; THE FULL VIEW COMMANDS** (mediated here: the two controllers never hold
    # each other): the page asks for a fresh summary on every render, and its rows and button open the full view.
    # The Military tab's learned figure opens the knowledge screen, where every size reads under War.
    _order_of_battle.knowledge_requested.connect(func() -> void: _knowledge.open())
    _order_of_battle.muster_map_changed.connect(func(model: Dictionary) -> void: muster_map_changed.emit(model))
    _order_of_battle.command_range_changed.connect(func(model: Dictionary) -> void: command_range_changed.emit(model))
    _order_of_battle.locate_requested.connect(_show_own_army_at)
    _order_of_battle.set_leader_controller(_leaders)
    _order_of_battle.set_distance_provider(func(from: Vector2i, to: Vector2i) -> int:
        return SourceForecast.hex_distance_wrapped(from.x, from.y, to.x, to.y, _band_labor.grid_width(),
            _band_labor.wrap_horizontal()))
    _order_of_battle.map_view_controller().set_pick_hooks(
        func(band: Dictionary, mission: String, commit: Callable, hover: Callable) -> void:
            _targeting.begin_verb_pick(band, mission, commit, hover),
        func(mission: String) -> bool: return _targeting.is_verb_pick_armed(mission),
        func(mission: String) -> void:
            if _targeting.is_verb_pick_armed(mission):
                _targeting.disarm_verb_picks(),
        func() -> void: _targeting.refresh_hover())
    _targeting.targeting_changed.connect(
        func(_info: Dictionary) -> void: _order_of_battle.map_view_controller().on_targeting_changed())
    _bandpanel.set_army_zone_provider(func() -> Control: return _order_of_battle.build_zone())
    _bandpanel.set_army_units_provider(func() -> Array: return _order_of_battle.units())
    # March on… is picked on the map: the ONE verb pick (`targeting.md`), armed here and committed by the click.
    _order_of_battle.set_pick_hooks(
        func(mission: String, band: Dictionary, commit: Callable) -> void:
            _targeting.begin_verb_pick(band, mission, commit),
        func(mission: String) -> bool: return _targeting.is_verb_pick_armed(mission),
        func(mission: String) -> void:
            if _targeting.is_verb_pick_armed(mission):
                _targeting.disarm_verb_picks())
    _targeting.targeting_changed.connect(func(_info: Dictionary) -> void: _order_of_battle.refresh_pick_state())
    # The camp-under-attack story: its answers ride the signals the Warrior card, the order of battle and the move
    # targeting already relay, so `Main` needs no new command path but the follow tail on `send_expedition`.
    _camp_story = CampStoryController.new()
    _camp_story.setup(self, _band_labor, _stage)
    _camp_story.send_expedition_requested.connect(
        func(payload: Dictionary) -> void: send_expedition_requested.emit(payload))
    _camp_story.unit_order_requested.connect(
        func(payload: Dictionary) -> void: unit_order_requested.emit(payload))
    _camp_story.move_band_requested.connect(func(band: Dictionary) -> void: _targeting.begin_move_band(band))
    _camp_story.see_army_requested.connect(show_sighted_army)
    _camp_story.map_story_changed.connect(func(story: Dictionary) -> void: camp_story_map_changed.emit(story))
    # The battlefield marks are the battle controller's held battles (one list for the mark, the orb row and the panel).
    _camp_story.set_battlefield_provider(func() -> Array: return _battles.battle_marks())
    _battles.battle_marks_changed.connect(func(_marks: Array) -> void: _camp_story.republish_map())
    _camp_story.end_turn_caption_changed.connect(func(text: String) -> void: _turnorb.set_battle_caption(text))
    # Changing a camp answer cancels the order it sent (mediated here: the controllers never hold each other): the
    # recon party is recalled on the Band panel's own recall command, the move is cancelled by `cancel_order ... travel`,
    # and the armed move pick comes down.
    _camp_story.recall_expedition_requested.connect(
        func(payload: Dictionary) -> void: recall_expedition_requested.emit(payload))
    _camp_story.cancel_travel_requested.connect(func(band: Dictionary) -> void:
        cancel_order_requested.emit(band, HudCampStoryVocab.CANCEL_SCOPE_TRAVEL)
        # …and the client's optimistic pending move goes at once, so the map stops drawing its destination.
        drop_pending_move({"pending_entity": int(band.get("entity", -1))}))
    _camp_story.cancel_move_requested.connect(func() -> void: _targeting.cancel_active_targeting())
    _camp_story.answers_changed.connect(func(rows: Array) -> void: _turnorb.set_camp_answered(rows))
    # The camp's morale across the turn is the battle panel's cost-line morale; the camp story is who noted it.
    _battles.set_morale_provider(func(band_id: int) -> Dictionary: return _camp_story.morale_move(band_id))
    _turnorb.gates_focus_requested.connect(func(band_id: int) -> void: _camp_story.focus_gates(band_id))
    _camp_story.unanswered_gates_changed.connect(func(rows: Array) -> void: _turnorb.set_gates_attention(rows))
    _camp_story.own_force_requested.connect(func(unit_id: int) -> void: _order_of_battle.open_view(unit_id))
    _camp_story.help_requested.connect(func(request: Dictionary) -> void: _order_of_battle.open_help(request))
    _turnorb.answer_help_requested.connect(
        func(surface_id: String, subject: int) -> void: _camp_story.call_for_help(surface_id, subject))
    _turnorb.answer_change_requested.connect(func(surface_id: String, subject: int) -> void:
        if surface_id == HudStageVocab.ID_BATTLE:
            _battles.reopen(subject)
        elif surface_id == HudStageVocab.ID_AFTERMATH:
            _aftermath.reopen(subject)
        elif surface_id == HudStageVocab.ID_REPLIES:
            _replies.reopen()
        else:
            _camp_story.change_answer(surface_id, subject))
    var open_militia_band := func(band_id: int) -> void: _bandpanel.focus_band_id(band_id)
    _battles.militia_setting_requested.connect(open_militia_band)
    _battles.order_of_battle_requested.connect(func(unit_id: int) -> void: _order_of_battle.open_orders(unit_id))
    _order_of_battle.set_battle_group_provider(func(unit_id: int) -> Dictionary: return _battles.battle_group_of_unit(unit_id))
    _order_of_battle.battle_order_requested.connect(
        func(id: int, key: String, fields: Dictionary) -> void: _battles.order_group(id, key, fields))
    _warn_off = WarnOffController.new(_band_labor, _bandpanel, _order_of_battle)
    # "Shared sites": the form is a SECOND band-panel controller with its own compose state, so its draft shares nothing
    # with an open Trade, Treaty or Peace sheet. Its commands leave on the same relay as the dock's.
    var warn_form := BandPanelController.new(
        _band_labor, ComposeState.new(SourceForecast.DEFAULT_HARVEST_FLOOR), _selectioncard, _disclosures, _banddetail, self,
        _emit_assign_labor, _herd_label_for_id, _targeting, _topbar)
    warn_form.diplomacy_command_requested.connect(
        func(payload: Dictionary) -> void: diplomacy_command_requested.emit(payload))
    _selectioncard.set_peoples_on_hex(peoples_on_hex)
    _selectioncard.people_mark_pressed.connect(func(people: int, hex: Vector2i) -> void:
        _warn_places.open_for(people)
        _warn_places.pick_hex(hex))
    _warn_places = WarnPlacesController.new()
    _warn_places.setup(self, _band_labor, _stage, warn_form, _warn_off, _order_of_battle)
    _warn_places.places_view_changed.connect(func(view: Dictionary) -> void: places_view_changed.emit(view))
    _warn_places.place_tile_requested.connect(func(x: int, y: int, clear: Rect2) -> void: place_tile_requested.emit(x, y, clear))
    _band_labor.changed.connect(_on_labor_changed_for_places)
    _build_dealing_asks()
    _bandpanel.warn_places_requested.connect(func(people: int, source: Dictionary) -> void:
        _warn_places.open_for(people, source))
    _order_of_battle.set_source_provider(_warn_off.source_target_at, _warn_off.before_sending)
    _order_of_battle.set_source_tile_provider(_warn_off.place_of)
    _order_of_battle.place_requested.connect(
        func(tile: Vector2i) -> void: alert_focus_requested.emit(tile.x, tile.y))
    _order_of_battle.set_targets_provider(func() -> Array: return _band_labor.known_foreign_bands())
    # A Squad's stepper names the band it levies from, which the cohort rows know.
    _order_of_battle.set_bands_provider(func() -> Array: return _band_labor.player_bands())
    _order_of_battle.set_turn_provider(func() -> int: return _band_labor.current_turn())
    _order_of_battle.battle_requested.connect(func(unit_id: int) -> void:
        _battles.reopen(_battles.battle_id_of_unit(unit_id)))
    _order_of_battle.unit_order_requested.connect(
        func(payload: Dictionary) -> void: unit_order_requested.emit(payload))
    # An order line's `· short 3 hoes` clause OPENS the bench (never toggles it shut) on that band; the
    # bench has no open-at-item seam, so it opens as the header's `⚒` does.
    _bandorders.production_requested.connect(
        func(band: Dictionary) -> void: _production.launch(band, false))
    # The orb's Craft › opens the Production overlay on that band (open, never toggle: a second press must not close it).
    _supply.craft_requested.connect(func(band: Dictionary) -> void: _production.launch(band, false))
    # The knowledge screen, on the same room and the same launch idiom. It takes `_topbar` as well,
    # that cluster being where the player-faction filter over the intensification vector lives.
    _knowledge = KnowledgePanelController.new()
    _knowledge.setup(self, _band_labor, _topbar, _stage)
    # **THE LAUNCHER CARRIES NO SUBJECT**, unlike the ⚒'s: what your people know is a FACTION fact and
    # no band owns it, so there is nothing for the relay to resolve.
    _bandpanel.knowledge_requested.connect(func() -> void: _knowledge.toggle())
    # A vitals issue card's button (#1008): the knowledge screen is this layer's, every other act the panel's.
    _disclosures.issue_action_requested.connect(func(action: StringName, entity: int) -> void:
        if action == HudVitalsVocab.ACTION_KNOWLEDGE:
            _knowledge.open()
        else:
            _bandpanel.handle_issue_action(action, entity))
    # **AND THE ORB'S KNOWLEDGE ROWS NEED THE SAME SCREEN TO OPEN** (§5): both are non-locating, so a
    # press routes through `panel_requested` and `TurnOrbController` decides what that opens. Handed
    # over HERE rather than in that controller's construction, which happens well above this line —
    # the `_bandpanel.set_attention(_attention)` hand-over, for the same shape of reason.
    _turnorb.set_knowledge_panel(_knowledge)
    # The OPENING LOADOUT picker, on the same room and the same controller idiom — but with no
    # launcher, because it opens itself once and is gone after the first turn advance (see `_loadout`).
    # Its command signal relays onto HudLayer's like every other controller's, and its attention half
    # goes to the orb through the same `set_*_attention` seam the knowledge half uses.
    _loadout = StartingLoadoutController.new()
    _loadout.setup(self, _stage)
    _loadout.set_starting_loadout_requested.connect(
        func(payload: Dictionary) -> void: set_starting_loadout_requested.emit(payload))
    _loadout.attention_changed.connect(
        func(rows: Array) -> void: _turnorb.set_loadout_attention(rows))
    # …and the orb's loadout row has to bring that picker back, the knowledge row's hand-over one
    # line up, for the same reason.
    _turnorb.set_starting_loadout_panel(_loadout)
    # A band verb opening puts the outfitting card away, as its own Done/✕ would, so the verb's sheet
    # is never under it. The Band panel announces the verb; it does not reach the card itself.
    _bandpanel.band_verb_opened.connect(func(_mission: String) -> void: _loadout.collapse_for_verb())
    # The OPENING CARD takes the outfitting card's first auto-open of a world, says the Telling's
    # opening lines, and hands back to it. The loadout controller announces the hold; this one decides.
    _opening = OpeningCardController.new()
    _opening.setup(self, _loadout, _stage)
    _loadout.yield_opening_grant = true
    _loadout.opening_grant_held.connect(_opening.hold_opening_grant)
    _opening.narration_requested.connect(_narrator.speak.bind(HudNarratorVocab.SOURCE_OPENING))
    _opening.narration_stopped.connect(_narrator.stop_source.bind(HudNarratorVocab.SOURCE_OPENING))
    # The band/expedition attention producers + orb jump-routing. Constructed AFTER `_bandpanel` (its
    # expedition/pen jumps reuse the panel's own focus paths) and handed the ONE retained helper,
    # `_herd_label_for_id`. It emits its OWN `alert_focus_requested`, relayed onto the HudLayer signal
    # (a second relayer into that one signal alongside `_bandpanel`'s is fine — Main connects to it once).
    # The orb's focus signal is wired here, now that `_attention` exists (see the deferred connect above).
    _attention = AttentionController.new(_band_labor, _bandpanel, _herd_label_for_id)
    _attention.set_risen_rows_provider(_leaders.risen_rows)
    _attention.set_life_rows_provider(_leaders.life_rows)
    _attention.alert_focus_requested.connect(
        func(x: int, y: int) -> void: alert_focus_requested.emit(x, y))
    # A "a people awaits your answer" orb row brings the receiving band's Trade (or Peoples) tab forward.
    _turnorb.dealings_focus_requested.connect(
        _open_dealings_for_band)
    # The faction page's Work and Parties tabs read the same alerts the orb does. Handed over HERE
    # rather than in `_bandpanel`'s construction because `_attention` takes `_bandpanel` itself, so the
    # two cannot both be constructed with the other in hand.
    _bandpanel.set_attention(_attention)
    # **THE FORECAST QUERY SEAM, handed to BOTH composing controllers.** One instance: the drawer's
    # compose sheets and the dock's verb sheets ask the same sim over one socket, and two seams
    # would be two request-id sequences and two staleness rules over one socket. Injected here rather
    # than constructed into either — neither owns it, and `Main` has to reach it to inject the transport
    # (`forecast_query()`), which is the coordinator's job and not a controller's.
    #
    # An answer arrives with no snapshot behind it (a query triggers no re-capture), so `answered` is
    # the ONLY thing that tells a sheet to redraw. Both listen; whichever is not showing that subject
    # rebuilds into the same pixels.
    _drawercompose.set_forecast_query(_forecast_query)
    _leaders.set_query(_forecast_query)
    _bandpanel.set_forecast_query(_forecast_query)
    # …and the OCCUPANTS DRAWER, which renders a launched denial party's `Collapse:` row off the same
    # seam. It is fanned out here rather than in `_drawer`'s own construction for the ordinary reason
    # (`_drawer` is built below, after the controllers it dispatches into), and it re-renders only when
    # the answer is about the party it is showing — a full drawer rebuild on every stepper tick's reply
    # would reflow the card under the player while a compose sheet is being answered.
    # **AN ANSWER MAY RE-RENDER A SHEET AND MAY NEVER CLOSE ONE** (`may_close = false`). A reply is
    # about a question the sheet composed; only a SNAPSHOT can retire a subject, so the teardown
    # belongs to that path alone. See `DrawerComposeController.refresh_compose_sheet`.
    _forecast_query.answered.connect(func(subject: String) -> void:
        _drawercompose.refresh_compose_sheet(false)
        _bandpanel.rerender()
        _drawer.on_forecast_answered(subject)
        _leaders.on_answered(subject)
        # The Deny pick's hover banner prices the herd under the pointer through the same seam.
        _targeting.refresh_hover())
    _turnorb.focus_requested.connect(_attention.on_turn_orb_focus)
    # The fight's cost on the orb and the Militia card reads ONE rule for "this turn": whether the battle controller still holds
    # the battle. The orb's Jump opens its panel through the same `reopen`.
    _attention.set_battle_hooks(func(id: int) -> bool: return _battles.holds(id),
        func(id: int) -> bool: return _battles.reopen(id),
        func(band_id: int) -> Dictionary: return _battles.camp_battle_place(band_id))
    _bandpanel.set_battle_holds_provider(func(id: int) -> bool: return _battles.holds(id))
    _bandpanel.battle_requested.connect(func(id: int) -> void: _battles.reopen(id))
    # The selection drawer's render dispatch. Constructed AFTER `_bandpanel` + `_drawercompose` (it
    # dispatches into both) and handed the SAME selection/labor models, the sibling controllers, the
    # HUD CanvasLayer as the host its fit awaits a frame through (a RefCounted has no `get_tree()`), the
    # drawer scene nodes it writes (kept `@onready` here — a `%Name` node loses `unique_name_in_owner`
    # if reparented), and the targeting controller whose `begin_move_band` its expedition Move connects to.
    _drawer = SubjectDrawerController.new(
        _selection, _band_labor, _selectioncard, _drawercompose, _bandpanel, _banddetail, self,
        tile_detail, occupant_detail, allocation_panel, herd_assign_controls,
        subject_body, subject_scroll, left_dock_scroll, _targeting, _topbar)
    # The pending band verb's sheet lives in THIS drawer, so the panel controller — which owns the
    # sheet's builders and re-renders on every edit to it — is handed the drawer's redraw.
    _bandpanel.set_drawer_rerender(func() -> void: _drawer.render_subject_drawer())
    # The sighted-army card's `Attack` opens the same attack mode the event dock's does.
    _drawer.army_attack_requested.connect(
        func(enemy: int) -> void: _order_of_battle.open_attack(enemy, HudArmyVocab.NO_UNIT, HudConst.NO_BAND_ID))
    _drawer.set_camp_story(_camp_story)
    _load_ui_balance_config()
    _connect_zoom_rail()
    # AFTER `_connect_zoom_rail()`: that call applies the nav backing's stylebox, hence its padding,
    # hence its minimum size — and this controller's fit gate + declared rail widths are measurements
    # of exactly that. It captures `BottomBar`'s authored minimum height here too.
    _dockrow = DockRowController.new(bottom_bar, nav_backing, turn_orb)
    _setup_tooltip()
    _refresh_victory_status()
    _telling.render()
    _connect_selection_buttons()
    left_dock = PanelDock.new(left_stack)
    right_dock = PanelDock.new(right_stack)
    left_dock.add(tile_panel, 10)
    # THE LEFT DOCK IS THE SELECTION CARD'S AGAIN. The command feed that used to sit under it is
    # retired — its events are the event dock's now, and its 40%-of-dock cap existed only to stop it
    # crowding out the card that has the verbs on it.
    # The right dock is the narrative surface's home: the telling owns the top of it and, with both
    # reference cards hidden by default, effectively the whole column.
    right_dock.add(telling_panel, 10)
    right_dock.add(victory_panel, 20)
    _load_hud_panel_prefs()
    _apply_hud_style()
    _setup_build_overlay()
    # The selection drawer's Food/Morale labels are click-to-expand breakdown disclosures.
    _disclosures.wire_label(occupant_detail)
    # Re-cap the drawer whenever its content changes SIZE, whoever changed it — a stepper tick, a
    # policy click, a per-snapshot rebuild. One hookup instead of a refit call sprinkled through
    # every early-return in the three compose builders. No feedback loop: the fit writes the
    # SCROLL's minimum, which is outside the body it measures.
    if subject_body != null:
        subject_body.minimum_size_changed.connect(_drawer.fit_subject_drawer)
    # A window resize changes the dock's height, hence the room the drawer may claim — force the
    # refit past the same-height gate (the content is unchanged, but the room it fits into is not).
    get_viewport().size_changed.connect(_drawer.fit_subject_drawer.bind(true))

## Apply the shared HudStyle console look to the selection panel: restyle its
## action buttons, tint the detail text, and bring the one remaining plain PanelContainer
## (victory) up to the same overlay card chrome the PanelCards use (`HudStyle.overlay_card_stylebox()`).
func _apply_hud_style() -> void:
    for detail in [tile_detail, occupant_detail]:
        if detail != null:
            detail.add_theme_color_override("default_color", HudStyle.INK_DIM)
            detail.add_theme_stylebox_override("normal", HudStyle.empty_stylebox())
            detail.add_theme_constant_override("table_h_separation", 16)
            detail.add_theme_constant_override("table_v_separation", 3)
    # The list ↔ drawer hairline: the palette owns the rule, the node owns its thickness.
    if subject_divider != null:
        subject_divider.add_theme_stylebox_override("panel", HudStyle.hairline_stylebox())
        subject_divider.custom_minimum_size = Vector2(0.0, HudSelectionVocab.SUBJECT_DIVIDER_HEIGHT)
        subject_divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
    if victory_panel != null:
        victory_panel.add_theme_stylebox_override("panel", HudStyle.overlay_card_stylebox())

## True while any command-targeting flow is armed. Reflective delegator: Main._unhandled_input probes it
## BY NAME so Esc yields to MapView's targeting-cancel, and a has_method probe fails SILENTLY — so it must
## resolve on the HUD node.
func is_targeting_active() -> bool:
    return _targeting.is_targeting_active()

## Cancel the active targeting (banner Cancel / Esc / right-click all route here). Reflective delegator:
## Main relays MapView's targeting_cancel_requested to it BY NAME.
func cancel_active_targeting() -> void:
    _targeting.cancel_active_targeting()

## Is a band verb's sheet open (issue #529)? Reflective delegator: `Main.escape_claimant` asks it BY
## NAME, behind targeting, so a first Esc takes an armed pick down and a second closes the sheet.
func is_verb_form_open() -> bool:
    return _bandpanel.verb_is_open()

## Close the band verb's sheet — the `ESC_VERB_FORM` claimant. Reflective delegator.
func close_verb_form() -> void:
    _bandpanel.close_verb_form()

## A LEFT CLICK ON THE MAP WHILE A COMMAND IS TARGETING (`MapView.targeting_clicked`, relayed by `Main`):
## the click is the pick, and it neither selects the hex nor changes the panel's subject. Reflective
## delegator, reached BY NAME.
func notify_targeting_click(tile_info: Dictionary) -> void:
    if tile_info.is_empty():
        return
    _targeting.try_dispatch(tile_info)

## The hex under the pointer (`MapView.tile_hovered`, relayed by `Main`): an armed Deny pick
## states what a click there would commit to in its banner. Reflective delegator, reached BY NAME.
func notify_hex_hovered(tile_info: Dictionary) -> void:
    _targeting.note_hover(tile_info)

## Bottom-CENTRE version overlay showing the client build and the streamed server build,
## so the running builds can be confirmed at a glance. It lives centre-bottom rather than
## lower-left because the minimap + zoom rail own the lower-left corner and hid it. Spans the
## full width with centred text (so it can never collide with the corner clusters) and is
## mouse-transparent so it never intercepts map clicks.
func _setup_build_overlay() -> void:
    _build_label = Label.new()
    _build_label.name = "BuildOverlay"
    _build_label.anchor_left = 0.0
    _build_label.anchor_right = 1.0
    _build_label.anchor_top = 1.0
    _build_label.anchor_bottom = 1.0
    _build_label.offset_left = 0.0
    _build_label.offset_top = -26.0
    _build_label.offset_right = 0.0
    _build_label.offset_bottom = -6.0
    _build_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    _build_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _build_label.add_theme_color_override("font_color", Color(0.85, 0.9, 1.0, 0.65))
    add_child(_build_label)
    _refresh_build_overlay()

func _refresh_build_overlay() -> void:
    if _build_label != null:
        _build_label.text = "build  cli %s · srv %s" % [ClientBuild.current(CLIENT_BUILD), _server_build]

## Called from Main with the server build id from each snapshot header.
func update_build_info(server_build: String) -> void:
    _server_build = server_build if server_build != "" else "?"
    _refresh_build_overlay()

func update_victory_state(state: Dictionary) -> void:
    print("[HUD] update_victory_state: ", state.keys())
    victory_state = state.duplicate(true) if state is Dictionary else {}
    _refresh_victory_status()

func update_overlay(turn: int, metrics: Dictionary) -> void:
    # **`metrics` HAS NO READER LEFT, and the parameter stays because `Main` reaches this BY NAME.**
    # It fed the top bar's `Units: N | Logistics: … | Sentiment: …` line, which is retired outright
    # (issue #450) — it named three faction aggregates the player can do nothing with, and nothing
    # replaced it. `Main._hud_invoke` probes this method with `has_method` and a failed probe fails
    # SILENTLY, so the signature is part of the contract even when half of it is unread.
    #
    # The turn is the live half: the orb's face carries it now, and the authoritative snapshot turn
    # drives optimistic-pending reconciliation (`_reconcile_pending`, from `update_band_alerts` later
    # in the same snapshot cycle).
    _band_labor.set_turn(turn)
    _turnorb.set_turn(turn)
    _leaders.set_turn(turn)
    _camp_story.set_turn(turn)
    _battles.set_turn(turn)
    _aftermath.set_turn(turn)
    _replies.set_turn(turn)
    # **THE SNAPSHOT BOUNDARY the outfitting card needs.** `Main` calls this first in every snapshot,
    # before populations and command_events, so the card can tell a refusal read in the SAME snapshot
    # as a newer published state (no line) from one read later (a line).
    _loadout.begin_snapshot()

## Top-bar faction readouts — thin delegators to the FactionReadouts controller (`_topbar`), which owns
## the Sedentarization / demographics / discoveries / intensification rendering. These
## names stay on HudLayer because Main reaches them by reflection (`_hud_invoke` → has_method+callv).

func update_sedentarization(sedentarization_variant: Variant) -> void:
    _topbar.update_sedentarization(sedentarization_variant)

## The mobility score (issue #800). A thin delegator for `update_sedentarization`'s reason, plus a
## faction-page re-render: the key can arrive on a frame that moves no band.
func update_mobility(mobility_variant: Variant) -> void:
    _topbar.update_mobility(mobility_variant)
    if _bandpanel != null and _bandpanel.is_faction_page():
        _bandpanel.rerender()

## **THE PLAYER FACTION'S POLICY ROW** (`faction_policies`, issue #512) — Hospitality. A thin
## delegator because `Main` reaches it BY NAME through `_hud_invoke`.
##
## **IT RE-RENDERS THE FACTION PAGE when that page is up**, because the section moves on a COMMAND,
## not a turn: the recapture after `set_hospitality` may carry no `populations` change at all, and
## that section is the page's only other re-render trigger — so without this the toggle would sit on
## the state the player clicked rather than the state the sim confirmed.
func update_faction_policies(policies_variant: Variant) -> void:
    _topbar.update_faction_policies(policies_variant)
    if _bandpanel != null and _bandpanel.is_faction_page():
        _bandpanel.rerender()
    # The gift setting lives at the top of the Trade tab's waiting section, and the hospitality overrides on
    # the Peoples tab: re-fill both in place.
    if _bandpanel != null:
        _bandpanel.refresh_dealings()
        _bandpanel.refresh_connections()

## **THE LADDER'S KNOWLEDGE ROSTER** (arc #532 / `docs/plan_knowledge_screen.md`) — what there IS to
## learn, per world. A thin delegator because `Main` reaches it BY NAME through `_hud_invoke`, whose
## `has_method` probe fails silently.
##
## It pushes the knowledge readouts for the same reason `update_intensification` does: `Main`
## dispatches each section independently, so the turn a world's roster lands may move nobody at all.
func update_ladder_knowledge(roster_variant: Variant) -> void:
    _topbar.update_ladder_knowledge(roster_variant)
    _refresh_knowledge_readouts()

## **THE SUBJECT AREAS' DISPLAY ORDER** (`docs/plan_knowledge_rows.md` §5) — which headings the
## knowledge screen's domain rows are gathered under, and in what order, per world. A thin delegator
## for `update_ladder_knowledge`'s reason: `Main` reaches it BY NAME through `_hud_invoke`, whose
## `has_method` probe fails silently.
##
## It pushes the knowledge readouts for that method's reason too: `Main` dispatches each section
## independently, so the turn a world's area order lands may move nobody at all.
func update_ladder_areas(areas_variant: Variant) -> void:
    _topbar.update_ladder_areas(areas_variant)
    _refresh_knowledge_readouts()

## **THE UNIFIED LADDER CATALOG** (issue #175) -- every branch's rungs, `Main`'s one entry point; the
## store splits it into the road and deposit views below. A thin delegator for `update_ladder_knowledge`'s
## reason: `Main` reaches it BY NAME through `_hud_invoke`. Pushes no re-render, for the views' reason.
func update_ladder_rungs(catalog_variant: Variant) -> void:
    _topbar.update_ladder_rungs(catalog_variant)

## The whole ladder catalog as ingested, for `Main.format_improvement`'s command shaping.
func ladder_rungs() -> Array:
    return _topbar.ladder_rungs()

## …and the branch declarations (`{branch, area, source_kind, label}`) beside it.
func update_ladder_branches(branches_variant: Variant) -> void:
    _topbar.update_ladder_branches(branches_variant)

## **THE ROUTE BRANCH'S RUNG CATALOG** (arc #532 slice 13) -- now the road view of `update_ladder_rungs`, still callable directly by a harness — what the road ladder HOLDS, per world.
## A thin delegator for `update_ladder_knowledge`'s reason: `Main` reaches it BY NAME through
## `_hud_invoke`, whose `has_method` probe fails silently.
##
## **IT PUSHES NO RE-RENDER.** The catalog is read at the moment the tile card's Road row is
## PRESSED, not at render, so a snapshot carrying it moves nothing on screen — and a world's catalog
## lands long before any road exists to open a ladder on.
func update_route_rungs(catalog_variant: Variant) -> void:
    _topbar.update_route_rungs(catalog_variant)

## **THE TWO DEPOSIT BRANCHES' RUNG CATALOG** (issue #650) — what the forestry and extraction ladders
## HOLD, per world. `update_route_rungs`' twin, and a thin delegator for its reason: `Main` reaches it
## BY NAME through `_hud_invoke`, whose `has_method` probe fails silently.
##
## **IT PUSHES NO RE-RENDER.** The catalog is read when a working's ladder is opened and when the tile
## card composes a deposit's rows, not at ingest, and a world's catalog lands long before any working
## exists to read it.
func update_deposit_rungs(catalog_variant: Variant) -> void:
    _topbar.update_deposit_rungs(catalog_variant)

## THE ROADS IN THE GROUND, into the shared labor model — the road twin of `update_forage_patches`,
## and it exists for one reader: a route knowledge is *in use* when one of the faction's own road
## tiles stands on the rung it unlocked, and a road tile is the only source that can.
func update_road_network(roads_variant: Variant) -> void:
    _band_labor.set_roads(roads_variant)

## THE LIVE WORKINGS ON THE GROUND, into the shared labor model (arc #583) — the deposit twin of
## `update_road_network`, and it exists for one reader: the WORKINGS ROSTER (the Work tab's GROUNDWORK
## rows), which names WHICH workings this band holds — each kept by its own crew. `Main` reaches this BY NAME through
## `_hud_invoke`, so it stays a thin `HudLayer` delegator.
func update_tile_improvements(rows_variant: Variant) -> void:
    _band_labor.set_tile_improvements(rows_variant)

func update_deposits(deposits_variant: Variant) -> void:
    _band_labor.set_deposits(deposits_variant)
    _refresh_tile_crew_counts()

func update_intensification(intensification_variant: Variant) -> void:
    _topbar.update_intensification(intensification_variant)
    # PUSH the player's knowledge row to MapView, which needs it to decide whether a worked source
    # wears the ⌃ ready mark and holds none of it itself. The knowledge is the ONLY input the map
    # lacks — it already has `forage_patch_lookup` and `herds` — so the push is one small dict rather
    # than a derived mark model, and the derivation stays in `RungGates` where all three surfaces
    # reach it. Mirrors the `labor_pending_changed` → `Main` → `set_labor_pending` path exactly.
    emit_signal("faction_knowledge_changed", _topbar.faction_tracks(HudConst.PLAYER_FACTION_ID))
    # **AND RE-RUN THE KNOWLEDGE READOUTS, because `Main` dispatches each section INDEPENDENTLY and
    # only when it CHANGED.** They are otherwise driven from `update_band_alerts`, which is skipped on
    # a delta whose `populations` are byte-identical — so a turn that finishes a track and moves nobody
    # would leave the pip, the orb's knowledge rows and the screen's own turn diff a turn stale, on the
    # very surfaces that exist to announce exactly that. Populations move on nearly every turn, and
    # "nearly" is what makes this latent rather than absent.
    #
    # `Main` dispatches `update_overlay` (which sets the live turn) BEFORE this section, so the diff
    # rolls against the right turn; the roll is turn-keyed and idempotent within a turn, so the
    # snapshot seam's own call stays and costs nothing.
    _refresh_knowledge_readouts()

## **WHAT THE PLAYER'S PEOPLE IS LEARNING BY CONTACT** (#531) — a thin delegator for
## `update_ladder_knowledge`'s reason (`Main` reaches it BY NAME, and a failed probe fails silently),
## re-running the knowledge readouts because the list can move on a turn that moves nobody.
func update_contact_lessons(lessons_variant: Variant) -> void:
    _topbar.update_contact_lessons(lessons_variant)
    _refresh_knowledge_readouts()

func update_discoveries(discovered_variant: Variant) -> void:
    _topbar.update_discoveries(discovered_variant)

## Render the live map-zoom readout (e.g. "1.6×"). Driven by MapView.zoom_changed
## via Main, so it reflects the rail buttons, the wheel, and the Q/E keys alike.
func set_zoom_readout(zoom_factor: float) -> void:
    if zoom_level_label != null:
        zoom_level_label.text = "%.1f×" % zoom_factor

## Wire the bottom-left zoom rail: ＋/－ step the map zoom, ⊡ fits to view. Every
## button is styled through HudStyle (no raw default-theme buttons); the readout
## label reads as tabular cyan mono.
func _connect_zoom_rail() -> void:
    if nav_backing != null:
        nav_backing.add_theme_stylebox_override("panel", HudStyle.nav_backing_stylebox())
    HudStyle.apply_button(zoom_in_button2, "ghost")
    HudStyle.apply_button(zoom_out_button2, "ghost")
    HudStyle.apply_button(zoom_fit_button, "ghost")
    if zoom_level_label != null:
        zoom_level_label.add_theme_color_override("font_color", HudStyle.SIGNAL)
    if zoom_in_button2 != null and not zoom_in_button2.is_connected("pressed", Callable(self, "_on_zoom_in_pressed")):
        zoom_in_button2.pressed.connect(_on_zoom_in_pressed)
    if zoom_out_button2 != null and not zoom_out_button2.is_connected("pressed", Callable(self, "_on_zoom_out_pressed")):
        zoom_out_button2.pressed.connect(_on_zoom_out_pressed)
    if zoom_fit_button != null and not zoom_fit_button.is_connected("pressed", Callable(self, "_on_zoom_fit_pressed")):
        zoom_fit_button.pressed.connect(_on_zoom_fit_pressed)

# ---- The Telling: turn-orb / attention / fork delegators -------------------
# The cluster lives in `_turnorb` (TurnOrbController, HUD decomposition Phase 1b). These five methods
# stay reachable on HudLayer because Main reaches them by reflection; each is a thin delegator.

func update_pending_forks(forks_variant: Variant) -> void:
    _turnorb.update_pending_forks(forks_variant)

func turn_orb_controller() -> TurnOrbController:
    return _turnorb

func update_stance_axes(axes_variant: Variant) -> void:
    _turnorb.update_stance_axes(axes_variant)

func update_voice_medium(medium_variant: Variant) -> void:
    _turnorb.update_voice_medium(medium_variant)
    _narrator.set_voice_medium(_turnorb.current_voice_medium())

## Is a fork holding the turn? Read by the Inspector-path advance note (the dev toolbar and
## autoplay are deliberately NOT gated — see docs/plan_the_telling.md).
func has_pending_fork() -> bool:
    return _turnorb.has_pending_fork()

## The dev toolbar / autoplay advanced past an unanswered fork. Not a gate — a RECEIPT: the
## server will expire the fork to its defer branch, which is a real narrative outcome, so a
## developer who skipped the question must be able to see that they did.
func note_unanswered_fork() -> void:
    _turnorb.note_unanswered_fork()

## The labor-allocation UI (allocation panel, herd/tile assign controls) is built at
## runtime with its own per-widget signal connections, so there are no static selection
## buttons left to wire here. Kept as a hook for future static selection controls.
func _connect_selection_buttons() -> void:
    pass

func _on_zoom_out_pressed() -> void:
    emit_signal("map_zoom_step", -1)

func _on_zoom_in_pressed() -> void:
    emit_signal("map_zoom_step", 1)

func _on_zoom_fit_pressed() -> void:
    emit_signal("map_zoom_fit")

# ---- Early-Game Labor allocation (slice 3b) --------------------------------
# Source-centric worker allocation for the single player band. The allocation panel
# (band drawer), the herd "assign hunters" controls, and the tile "assign foragers"
# controls are all built at runtime here; each emits `assign_labor_requested` (Main
# formats the `assign_labor …` command). The Work zone's bulk unassign reuses
# `cancel_order_requested`, scoped `work`.

## Resolve the band that assignment/move/clear commands target, in three rungs:
## **selected player unit → the PANEL band → the first player band**.
##
## The middle rung is what makes this correct once the player has more than one band. Selecting a
## HERD or a TILE — which is exactly when a compose sheet opens — leaves `_selection.unit()` empty,
## so the resolver used to fall straight through to `player_band()`, the FIRST player-faction cohort
## captured in `update_band_alerts`. With a second band founded (issue #510) the sheet then composed
## for the PARENT band while the Band/City panel read the colony: every number under it was honest
## and about the wrong band, capping the stepper at the parent's near-exhausted idle workers.
##
## The panel band is the right middle rung because it is the band the player has in FOCUS and it
## survives everything the sheet does: selecting a herd or a tile deliberately leaves it intact (the
## panel persists across selection changes), the faction page deliberately leaves it alone as the
## subject the cycler walks back into, and `refresh_snapshot` re-resolves it against every snapshot.
##
## **It is re-resolved LIVE by entity rather than returned as stored, and the stored dict is never
## returned at all.** `set_panel_band` keeps a deep copy taken at render time, and this answer feeds
## `source_crew_pool_hunt` / `source_crew_pool_forage` — the very idle counts the steppers cap
## against — so handing that copy back would put a stale-by-one-turn crew under the same steppers this
## exists to fix. And an entity the roster no longer lists is not merely stale, it is a band that is
## GONE: the panel band is only ever set from `player_bands()` and re-resolved by `refresh_snapshot`,
## so a failed lookup means the cohort left the world, and an assignment addressed to it would name a
## band the sim cannot find. The last rung takes that case, as it took every case before.
##
## `{}` when the player has no band at all.
func _resolve_assign_band() -> Dictionary:
    if not _selection.unit().is_empty() and HudConst.is_player_unit(_selection.unit()):
        return _selection.unit()
    var panel := _band_labor.panel_band()
    if not panel.is_empty() and HudConst.is_player_unit(panel):
        var live := _band_labor.player_band_by_entity(int(panel.get("entity", -1)))
        if not live.is_empty():
            return live
    return _band_labor.player_band()

## Map grid dimensions captured each snapshot (Main forwards the snapshot `grid` key). Width + wrap
## feed the wrap-aware hex distance the compose sheets' apron test (local crew vs work party) keys
## off. Grid rides full snapshots only; persists across deltas (fields default to the last value).
func set_grid_dimensions(grid: Variant) -> void:
    if not (grid is Dictionary):
        return
    var g: Dictionary = grid
    _band_labor.set_grid(int(g.get("width", _band_labor.grid_width())), int(g.get("height", _band_labor.grid_height())),
        bool(g.get("wrap_horizontal", _band_labor.wrap_horizontal())))

## The world's herds captured each snapshot (Main forwards the snapshot `herds` key, the same array
## `MapView._rebuild_herd_markers` consumes). Herds MIGRATE every turn, so this — not a hunt
## assignment's launch-time `target_x/target_y` — is the authority on where a hunted herd IS.
func update_herds(herds_variant: Variant) -> void:
    if not (herds_variant is Array):
        return
    _band_labor.set_world_herds(herds_variant)
    _targeting.refresh_live_targets()

## **THE VIEWER'S PENDING DEALINGS** (early diplomacy) -- offers, proposals, counters and treaty
## proposals addressed to this people or sent by it. A thin delegator because `Main` reaches it BY NAME
## through `_hud_invoke`. Three things follow a frame that moves it, none of which waits for a turn:
## the open Trade tab's waiting list (and the Peoples tab's treaty proposals) is re-filled in place, the orb's "awaits your answer" half is rebuilt
## (**the answer window is ONE turn**, so the row cannot trail the offer by a `populations` frame), and
## the tab badge is re-pushed.
func update_dealings(dealings_variant: Variant) -> void:
    _band_labor.set_dealings(dealings_variant)
    _turnorb.set_dealing_attention(_attention.build_dealing_attention())
    _bandpanel.refresh_dealings()
    _asks.sync()
    _replies.refresh()

## **THE WARN-OFF SECTION** (#844) -- whole-section replace, reached BY NAME from `Main`. Re-renders the tile card
## (its lines read it), the Peoples tab and the orb's dealing rows.
func update_warn_off(section_variant: Variant) -> void:
    _band_labor.set_warn_off(section_variant)
    _turnorb.set_dealing_attention(_attention.build_dealing_attention())
    _bandpanel.refresh_dealings()
    _asks.sync()
    _selectioncard.refresh_people_marks()

## **ASKS AND ANSWERS** (#844): the ask cards and the answers panel, wired to the dock's own answer handlers.
func _build_dealing_asks() -> void:
    _asks = DealingAskController.new()
    _asks.setup(self, _band_labor, _stage)
    _asks.rows_changed.connect(func(rows: Array) -> void: _turnorb.set_ask_attention(rows))
    _asks.action_requested.connect(_on_ask_action)
    _turnorb.ask_focus_requested.connect(func(id: int) -> void: _asks.bring_forward(id))
    _replies = DealingReplyController.new()
    _replies.setup(self, _band_labor, _stage, _warn_off)
    _replies.set_ask_finder(func(people: int, source: Dictionary) -> int: return _asks.find(people, source))
    _replies.rows_changed.connect(func(rows: Array) -> void:
        _reply_rows = rows
        _turnorb.set_battle_rows(_battle_rows + _aftermath_rows + _reply_rows))
    _replies.place_requested.connect(func(people: int, source: Dictionary) -> void: _warn_places.open_for(people, source))
    _replies.hex_requested.connect(func(x: int, y: int) -> void: alert_focus_requested.emit(x, y))
    _replies.answer_requested.connect(func(people: int, source: Dictionary) -> void:
        _asks.bring_forward(_asks.find(people, source)))

## A button on an ask card: the same handlers the Trade and Peoples tabs and the Shared sites screen use.
func _on_ask_action(action: String, dealing: Dictionary) -> void:
    var stay := String(dealing.get("kind", "")) == HudWarnVocab.KIND_STAY_OFFER
    match action:
        HudAskVocab.ACT_PLACE:
            _warn_places.open_dealing(dealing)
        HudAskVocab.ACT_PAY:
            _warn_places.open_dealing(dealing)
            _warn_places.press_action(WarnPlacesController.ACT_PAY)
        HudAskVocab.ACT_COUNTER when stay:
            _warn_places.open_dealing(dealing)
            _warn_places.press_action(WarnPlacesController.ACT_COUNTER)
        HudAskVocab.ACT_COUNTER:
            _bandpanel.answer_dealing(dealing, HudDealingsVocab.ANSWER_COUNTER)
        HudAskVocab.ACT_REFUSE:
            _bandpanel.answer_dealing(dealing, HudDealingsVocab.ANSWER_REFUSE)
        _:
            _bandpanel.answer_dealing(dealing, HudDealingsVocab.ANSWER_ACCEPT)

## The labor model changed: a refresh the "Shared sites" screen redraws on, and no other reason.
func _on_labor_changed_for_places(reason: StringName) -> void:
    if HudWarnVocab.PLACES_REFRESH_REASONS.has(reason):
        _warn_places.on_labor_changed(reason)

## An orb row for a people's answer: a band with exactly one demand or stay offer waiting opens that place on
## the "Shared sites" screen; any other row opens the band's Dealings tab.
func _open_dealings_for_band(band_id: int) -> void:
    var waiting: Array = []
    for dealing in _band_labor.dealings():
        if dealing is Dictionary and int(dealing.get("receiver_band", -1)) == band_id \
                and int(dealing.get("receiver_faction", -1)) == HudConst.PLAYER_FACTION_ID:
            waiting.append(dealing)
    var places: Array = waiting.filter(func(d: Dictionary) -> bool:
        return d.get("kind", "") == HudWarnVocab.KIND_DEMAND or d.get("kind", "") == HudWarnVocab.KIND_STAY_OFFER)
    if places.size() == 1 and waiting.size() == 1:
        _warn_places.open_dealing(places[0])
        return
    _bandpanel.focus_dealings(band_id)

## The "Shared sites" screen on a people (and a place of theirs when `source` is given), reached from the tile card's name
## mark, the Peoples tab's row and the waiting line's `Answer →`.
func open_warn_places(people: int, source: Dictionary = {}) -> void:
    _warn_places.open_for(people, source)

func warn_places() -> WarnPlacesController:
    return _warn_places

## The map was left-clicked on `hex`: a place of theirs picks it, any other hex clears the pick.
func pick_place_hex(col: int, row: int) -> void:
    _warn_places.pick_hex(Vector2i(col, row))

## The people (not us) with a place on `hex`, for the tile card's name marks.
func peoples_on_hex(hex: Vector2i) -> Array:
    return WarnOffPlaces.peoples_on_hex(hex, WarnOffPlaces.context(_band_labor, HudConst.PLAYER_FACTION_ID))

## The people we promised to leave `source`, or -1: the break-promise gate's question, reached BY NAME from `Main`.
func promised_to(source: Dictionary) -> int:
    for row in _band_labor.warn_off().our_promises(HudConst.PLAYER_FACTION_ID):
        if WarnOffState.same_source(row.get("source", {}), source):
            return int(row.get("to", -1))
    return -1

## **THE VIEWER'S TRADE HISTORY** -- one record per trade that ended, oldest first, a whole-section
## replace. A thin delegator because `Main` reaches it BY NAME through `_hud_invoke`. A frame that moves
## only the history re-fills the open Trade tab's History list in place.
func update_trade_history(history_variant: Variant) -> void:
    _band_labor.set_trade_history(history_variant)
    _bandpanel.refresh_dealings()

## The goodwill section (`{known, own, cuts}`) and the treaty section (`{treaties, standing_links}`).
## Held for their readers -- the trade sheet's propose mode asks the published standing links; the
## Peoples tab's goodwill words and treaty rows read them too -- and a frame that moves a standing link re-renders the band page
## so the offer of the mode follows the sim's answer.
func update_goodwill(goodwill_variant: Variant) -> void:
    _band_labor.set_goodwill(goodwill_variant)
    # The Peoples tab's regard words are read off this section: re-fill in place.
    _bandpanel.refresh_connections()

func update_treaties(treaties_variant: Variant) -> void:
    _band_labor.set_treaties(treaties_variant)
    _bandpanel.refresh_standing_links()
    _bandpanel.refresh_connections()

## Ingests the viewer's CONTACT TIES (arc #527) — one directed row per edge, already filtered
## sim-side to this faction's observing bands. Two readers: the band page's Peoples tab
## (`ConnectionsRoster`) and the trade compose sheet's destination picker, a tie being what gates a
## shipment. The open band page's roster and the Peoples tab badge are re-filled in place on the same
## frame (`BandPanelController.refresh_connections`), since a frame may move the ties and no population.
func update_connections(connections_variant: Variant) -> void:
    _band_labor.set_connections(connections_variant)
    _targeting.refresh_live_targets()
    _bandpanel.refresh_connections()
    _order_of_battle.refresh_targets()

## Ingests MapView's terrain-stamped food sites (x/y/module/kind + terrain_id) into the per-tile map
## the Forage row reads, so its glyph matches the map marker (riverine split included). The per-tile
## lookup lives on `_band_labor` (`food_module_by_tile()`).
## The per-tile temperatures `MapView` already ingested, forwarded by `Main` (issue #614). The orb
## needs them to say WHY a band is shrinking on ground that is freezing it — food-independent deaths
## reach none of the other decline reasons. See `HudBandLaborState._tile_temperature`.
func update_tile_temperatures(temperatures_variant: Variant) -> void:
    _band_labor.set_tile_temperatures(temperatures_variant)

## The per-tile habitability drains the map ingested (`MapView.tile_habitability`), so band morale
## wording can follow the same rating the tile card shows.
func update_tile_habitability(habitability_variant: Variant) -> void:
    _band_labor.set_tile_habitability(habitability_variant)

## The per-tile belief the map ingested (`MapView.tile_belief`), for a tile branch's site gate.
func update_tile_beliefs(beliefs_variant: Variant) -> void:
    _band_labor.set_tile_beliefs(beliefs_variant)

## The per-tile terrain tags the map ingested (`MapView.terrain_tags_overlay`) and the grid width, for the
## knowledge screen's Worked Land test (a field on ground with no fresh water).
func update_tile_terrain_tags(tags: PackedInt32Array, width: int, river_edges: Dictionary = {}) -> void:
    _band_labor.set_terrain_tags(tags, width, river_edges)

func update_food_modules(modules_variant: Variant) -> void:
    _band_labor.set_food_modules(modules_variant)

## The world's KIT ROSTER and the FIVE job defaults (`docs/plan_denial_raid.md`) — the compose
## sheets' picker list, ingested once per world onto `_band_labor` (`kits()` / `default_kit_id()`).
## `Main` forwards the wire keys together because they are one fact; a roster whose defaults named
## kits it did not contain would open every picker on an entry it cannot show. Scout
## joined the list when the roster gained gear for it, and EXPEDITION joined it with the ranging kit, which is what a
## provisioned party gathers and hunts on (`KitRoster.JOB_EXPEDITION`).
func update_kit_roster(kits_variant: Variant, default_hunt: Variant, default_forage: Variant,
        default_scout: Variant, default_expedition: Variant,
        default_extract: Variant = KitRoster.NO_KIT_ID) -> void:
    _band_labor.set_kit_roster(kits_variant, String(default_hunt), String(default_forage),
        String(default_scout), String(default_expedition),
        String(default_extract))

## The world's CRAFTING CATALOGUES (`docs/plan_crafting_and_materials.md` §7) — the materials, the
## shared rating vocabulary, the recipe book and each faction's craft knowledge. Forwarded by `Main`
## as ONE call for the reason the kit roster is: they are one fact, and a recipe book ingested without
## its materials would render a rail with no craft tracks and costs in materials the panel cannot name.
## They live on `ProductionController` rather than on a state model — one cluster reads them.
func update_crafting_catalogues(materials: Variant, characteristic_bands: Variant,
        recipes: Variant, craft_knowledge: Variant) -> void:
    _production.set_catalogues(materials, characteristic_bands, recipes, craft_knowledge)
    # …and the diplomacy sheets' ask lists name goods the band may not hold, so they need the catalogue.
    _band_labor.set_material_catalog(materials)
    # …and every load computation weighs a material by the catalogue's own `carry_weight`.
    MaterialCarry.set_catalogue(materials)
    # The knowledge screen reads TWO of the four: the recipe book, for its "is anything made of this
    # craft" join, and the craft tracks, which are its whole CRAFT column. Two readers of one wire
    # field rather than a copy — re-deriving either would be a second answer to a question the
    # the Production overlay already asks.
    _knowledge.set_catalogues(recipes, craft_knowledge)
    # …and the opening-loadout picker is the THIRD reader of the recipe book: its "what this builds"
    # column prices every row off the published `inputs` and `work`, and re-deriving a cost anywhere
    # else would be a second answer to a question this book already answers.
    _loadout.set_recipes(recipes)
    # The craft half of the readouts, re-run for `update_intensification`'s reason: a world whose
    # recipe book or craft tracks moved without its populations moving is a delta this section arrives
    # alone on, so the pip, the orb's knowledge rows and the screen's domain rows would otherwise disagree about
    # what the faction knows. Idempotent within a turn.
    _refresh_knowledge_readouts()

## The sim's `stock_warning` levers (turns of run-out), read by the Production overlay.
func update_stock_warning(warning: Variant) -> void:
    _production.set_stock_warning(warning)

## The overlay channel the map now shows (`Main` relays `MapView.overlay_legend_changed`): the Production
## panels are open exactly while it is a channel that brings them.
func note_overlay_channel(key: String) -> void:
    _production.note_channel(key)

## The player picked `key` in the overlay picker (`Main.wire_overlay_pick`).
func note_overlay_channel_picked(key: String) -> void:
    _production.on_channel_picked(key)

## Is the Production overlay on (its tab held, in front or not)?
func is_production_open() -> bool:
    return _production != null and _production.is_open()

## The Production controller, for the harnesses' assertions.
func production() -> ProductionController:
    return _production

## The snapshot's `battles` section (the viewer's own camp battles). Reached BY NAME from `Main`.
func update_battles(battles: Variant) -> void:
    _battles.update_battles(battles)
    _order_of_battle.refresh_battles()
    _camp_story.update_battles(battles)

## The snapshot's `army.occupations` (the viewer's camps an enemy unit holds). Reached BY NAME from `Main`.
func update_occupations(list: Variant) -> void:
    _camp_story.update_occupations(list)
    _bandpanel.set_occupations(list)
    _battles.update_occupations(list)
    _attention.set_occupations(list)

## The run's music follows its people. `Main` calls this once a frame's every section has landed: whose battle
## it is needs `battles`, `army` and `populations` together.
func refresh_music() -> void:
    var bands := _band_labor.player_bands()
    MusicPlayer.update_run(bands, bands.any(DetailFormat.band_has_starving_alert), _battles.viewer_fights_this_turn())

## The camp-under-attack story, for the harnesses' assertions.
func camp_story() -> CampStoryController:
    return _camp_story

## The battles cluster, for the harnesses' assertions.
func battles() -> BattleController:
    return _battles

## The incoming asks and the answers panel, for the harnesses' assertions.
func asks() -> DealingAskController:
    return _asks

func replies() -> DealingReplyController:
    return _replies

## The after-the-battle cluster, for the harnesses' assertions.
func aftermath() -> CampAftermathController:
    return _aftermath

## The snapshot's `army` section (the viewer's own order of battle). Reached BY NAME from `Main`.
func update_army_learning(learning: Variant) -> void:
    if learning is Dictionary and not (learning as Dictionary).is_empty():
        HudArmyVocab.apply_learning(learning)
    _order_of_battle.update_learning(learning)
    # The knowledge screen's Unit sizes domain is built off the same section.
    if _knowledge != null:
        _knowledge.set_army_learning(learning)
        _refresh_knowledge_readouts()

func update_army(units: Variant) -> void:
    if units is Array:
        _leaders.set_units(units)
    _order_of_battle.update_army(units)
    _battles.update_army(units)
    _camp_story.update_army(units)
    _selectioncard.refresh_own_army()
    _selectioncard.refresh_rows()

## The snapshot's `army.station_walks`: the turns between a guard's member bands (a whole-section replace).
## Reached BY NAME from `Main`.
func update_station_walks(list: Variant) -> void:
    _order_of_battle.update_station_walks(list)

## The snapshot's `attack_walks`: the turns each unit needs to reach each army in sight (a whole-section replace).
## Reached BY NAME from `Main`.
func update_attack_walks(list: Variant) -> void:
    _order_of_battle.update_attack_walks(list)

## The snapshot's `muster_points`: the viewer's own named hexes (a whole-section replace). Reached BY NAME from `Main`.
func update_muster_points(list: Variant) -> void:
    _order_of_battle.update_muster_points(list)

## The snapshot's `muster_walks`: the turns each unit needs to reach each muster point. Reached BY NAME from `Main`.
func update_muster_walks(list: Variant) -> void:
    _order_of_battle.update_muster_walks(list)

## `B`: show/hide the order of battle. Reached BY NAME from `Main`.
## The armies of other peoples this people has sighted: a whole-section replace.
func update_sighted_armies(list: Variant) -> void:
    if list is Array:
        list = sighted_with_camps(list)
    _order_of_battle.update_sighted(list)
    _camp_story.update_sighted(list)
    if list is Array:
        _band_labor.set_sighted(list)
        _selectioncard.refresh_army(list)
        _selectioncard.refresh_rows()

## The sighted set with each army's `camp_name` -- the band this people knows at its tile, `""` when none.
## `Main` hands the same list to the event dock, so every surface names an assembling army's camp alike.
func sighted_with_camps(list: Array) -> Array:
    var out: Array = []
    for army_variant in list:
        var army: Dictionary = (army_variant as Dictionary).duplicate()
        army[HudArmyVocab.SIGHTED_CAMP_NAME_KEY] = _band_labor.camp_name_at(
            Vector2i(int(army.get("x", -1)), int(army.get("y", -1))))
        out.append(army)
    return out

## The event dock's `Attack` button: open the order of battle in attack mode aimed at `enemy_unit`, the near
## unit (or, failing it, the near band's home guard) already ticked. Reached BY NAME from `Main`.
func show_attack_mode(enemy_unit: int, near_unit: int, near_band: int) -> void:
    _order_of_battle.open_attack(enemy_unit, near_unit, near_band)

func toggle_order_of_battle() -> void:
    _order_of_battle.toggle()

## Is the order of battle's full view up? (Main's Esc routing asks `order_of_battle_has_escape_step` instead.)
func is_order_of_battle_open() -> bool:
    return _order_of_battle != null and _order_of_battle.is_open()

## Esc's handler for `ESC_ORDER_OF_BATTLE`: takes the order of battle's inner step (`escape()`); it does not close the view,
## which is a stage page left by the stage's Back.
func close_order_of_battle() -> void:
    _order_of_battle.escape()

## Whether Esc has an inner step to take inside the showing order of battle (a rename, a chooser, the muster list, a send
## mode); with none, Esc is the stage's Back.
func order_of_battle_has_escape_step() -> bool:
    return _order_of_battle != null and _order_of_battle.has_escape_step()

## A feed row's `Show` on an army event: the unit in the order of battle.
func show_army_unit(unit_id: int) -> void:
    _order_of_battle.open_view(unit_id)

## The event dock's `Show` on a leader's old-age or death line: the place they lead or led, else a pool leader's row on
## the Leaders tab. `post` is the line's `post=` token.
func show_leader_place(post: String, place_id: int, leader_id: int) -> void:
    match post:
        HudLeaderVocab.EVENT_POST_BAND:
            _bandpanel.focus_band_id(place_id)
        HudLeaderVocab.EVENT_POST_TRIBE:
            _bandpanel.show_tribe(place_id)
        HudLeaderVocab.EVENT_POST_UNIT:
            show_army_unit(place_id)
        HudLeaderVocab.EVENT_POST_POOL:
            _leaders.show_in_tab(leader_id)

## The order-of-battle cluster, for the harnesses' assertions.
func order_of_battle() -> OrderOfBattleController:
    return _order_of_battle

## **THE CAMPAIGN'S HALF OF THE OUTFITTING WINDOW** (issue #629, `CampaignSection.openingLoadout`) —
## the pick list, the two pre-fills and the craftable recipe ids, one per world. Absence means
## unchanged, like every other whole section.
##
## ⛔ **IT NO LONGER OPENS OR SHUTS ANYTHING.** A window is a fact about one BAND now, so `open` and
## the two budgets ride the cohorts and reach the picker through `update_band_alerts` below.
func update_opening_loadout(state: Variant) -> void:
    _loadout.set_campaign_loadout(state)

## The whole effective `EquipmentConfig`, serialized (`SubsistenceSection.equipmentConfigJson`).
## Forwarded to the loadout picker, which is the HUD's only consumer of it: the KIT ROSTER has no
## typed wire field of its own and this blob is where it rides, so the picker parses it rather than
## the sim publishing a second copy of a list it already sends.
func update_equipment_config(config_json: Variant) -> void:
    _loadout.set_equipment_config(config_json)
    # ...and the Production overlay reads a bench tool's craft stats off the same blob.
    _production.set_equipment_config(config_json)
    # ...and the order of battle names its weapons off the same roster.
    _order_of_battle.set_item_display_names(_loadout.item_display_names())
    _aftermath.set_item_names(_loadout.item_display_names())
    # The item NAMES ride to the Band panel, whose kit and tool lines name the short items.
    _bandpanel.set_item_display_names(_loadout.item_display_names())
    _supply.set_item_names(_loadout.item_display_names())
    _supply.set_item_count_names(_loadout.item_count_names())
    TradeLedger.set_item_names(_loadout.item_display_names())

## Open / close the OPENING LOADOUT picker. Reached BY NAME from the preview harnesses, which stand
## the panel up without a live campaign — a by-name opener, like the others.
func open_starting_loadout_panel() -> void:
    _loadout.open()

func close_starting_loadout_panel() -> void:
    _loadout.collapse()

## The picker's controller, for the harnesses' assertions.
func starting_loadout_panel() -> StartingLoadoutController:
    return _loadout

## ⛔ **THE OUTFITTING CARD'S OPTIMISTIC WRITE, TAKEN BACK.** A stepper press writes the band's
## allocation and emits the command in one act, and only `Main` learns whether the line went — so a
## refused send hands the emitted payload straight back here and the card restores the allocation it
## carried before the press. A thin delegator because `Main` reaches it by `has_method`, and a failed
## probe fails SILENTLY (`hud-modules.md` → "AN OPTIMISTIC WRITE NEEDS A ROLLBACK").
func revert_starting_loadout(payload: Dictionary) -> void:
    _loadout.revert_order(payload)

## Open / close the knowledge screen. Reached BY NAME from the preview harnesses, which stand the
## panel up without a Band/City panel to launch it from — a by-name opener, like the others.
func open_knowledge_panel() -> void:
    _knowledge.open()

func close_knowledge_panel() -> void:
    _knowledge.close()

## The knowledge screen's controller, for the harnesses' assertions — and for the pip below, which is
## the one thing about that screen the rest of the HUD reads.
func knowledge_panel() -> KnowledgePanelController:
    return _knowledge

## **ROLL THE KNOWLEDGE SCREEN'S TURN DIFF AND RE-PUSH BOTH READOUTS DERIVED FROM IT** — the
## launcher's pip and the orb's knowledge row. Every caller takes this method; neither push it makes
## has a caller of its own.
##
## **THIS IS THE ORDERING MECHANISM, AND IT IS THE WHOLE POINT OF THE METHOD.** The orb's row names the
## track that finished THIS TURN, which is `refresh_snapshot`'s diff — and that diff rolls THIRTY
## LINES BELOW `build_band_attention` in `update_band_alerts`. A knowledge producer built with the
## band ones would therefore read the PREVIOUS turn's diff and name the wrong discovery, in a row that
## renders perfectly plausibly. It happens to be right today only because `Main` dispatches
## `update_intensification` ahead of `update_band_alerts` and that section rolls the diff too — a
## coincidence of which sections a delta carries, not a guarantee. Putting the roll and the two pushes
## in ONE method, adjacent, is what makes the ordering unbreakable by a reorder somewhere else.
##
## `refresh_snapshot` is turn-keyed and idempotent within a turn, so the three seams that call this
## (the snapshot roster, the intensification section and the crafting catalogues) cost one roll
## between them however many of them a given delta carries.
func _refresh_knowledge_readouts() -> void:
    if _knowledge == null:
        return
    _knowledge.refresh_snapshot()
    # **ONE ROSTER BUILD FOR BOTH READOUTS.** The walk behind `nodes()` resolves the faction's
    # patches, herds, kit and bench, and both readouts derive from it — so asking for it twice per
    # snapshot is a second walk of the whole player world for one answer, on a seam that runs on
    # every delta carrying populations, knowledge or catalogues. It shipped that way first, and the
    # cost showed up as a FLAKE: `band_panel_preview`'s queue auto-scroll gesture is bounded by a
    # frame budget, and the extra walk left it 53px short of the 56 it drives for.
    var roster := _knowledge.nodes()
    _push_knowledge_pip(roster)
    _push_knowledge_attention(roster)

## Push the orb's KNOWLEDGE row (`docs/plan_knowledge_screen.md` §5) — a discovery that finished this
## turn. Built off the roster the columns draw and the pip counts, so the three surfaces are one answer.
##
## **TWO CALLERS, and the second deliberately does NOT roll the diff.**
## `_refresh_knowledge_readouts` is the per-snapshot one, and it rolls on the line above — see its
## docstring for why those two must not be separated. `reset_world_state` is the other: it pushes
## straight after `_knowledge.reset_world_state()`, which has just DROPPED the diff, so there is
## nothing to roll and what it pushes is the new world's nothing.
func _push_knowledge_attention(roster: Array) -> void:
    if _turnorb == null:
        return
    _turnorb.set_knowledge_attention(AttentionController.knowledge_attention(roster))

## Push the launcher's PIP — how many discoveries the faction has earned and nothing is using.
##
## **IT IS DERIVED FRESH EVERY TURN, NEVER LATCHED, AND OPENING THE SCREEN DOES NOT CLEAR IT.** What
## clears an unspent count is USING the knowledge; a pip that went quiet on a look would tell the
## player they had dealt with something they had not. It answers with the panel closed and never
## built, which is the point — the pip is what says there is something on a screen you have not opened.
##
## **AND IT IS THE ONLY SURFACE CARRYING THAT COUNT.** §5 asked for an orb row beside it; that row was
## built and cut, because an unspent discovery is a STANDING condition and the orb never went quiet
## again — see `AttentionController.knowledge_attention`. This pip is mounted on all three of the
## Band/City panel's layouts, including the collapsed rail, so the nudge is always on screen.
func _push_knowledge_pip(roster: Array) -> void:
    if _bandpanel == null or not _bandpanel.has_panel():
        return
    _bandpanel.set_action_pip(BandCityPanel.ACTION_KNOWLEDGE,
        KnowledgePanelController.unspent_count_of(roster))

## **THE FORECAST QUERY SEAM, for `Main` to wire the transport into.** `Main` owns the command client,
## so it injects the sender and pumps `CommandBridge.poll_query_replies` in once a frame; nothing in
## the HUD reaches the socket itself. Also the harnesses' handle for driving a canned answer.
func forecast_query() -> ForecastQuery:
    return _forecast_query

## Ingests the snapshot forage patches into the per-tile lookup the Current-actions Forage row reads
## to cap its worker stepper at max-useful, mirroring MapView's `forage_patch_lookup` ingest. The
## per-tile lookup lives on `_band_labor` (`forage_patch_lookup()`).
## The land row's count and the drawer's door counts, re-read together against the data that just landed.
func _refresh_tile_crew_counts() -> void:
    if _selectioncard != null:
        _selectioncard.refresh_rows()
    if _drawer != null:
        _drawer.refresh_land_crew()

func update_forage_patches(patches_variant: Variant) -> void:
    _band_labor.set_forage_patches(patches_variant)
    _refresh_tile_crew_counts()

## The player's starting band tile (col,row) — the first player-faction band captured this snapshot
## into `_band_labor.player_band()` (via update_band_alerts). Returns (-1,-1) when there is no player band, so a
## caller (Main's startup-view centering) can defensively skip the focus. Reads the same `current_x/y`
## cohort fields `SourceForecast.band_tile` does.
func get_player_band_tile() -> Vector2i:
    if _band_labor.player_band().is_empty():
        return Vector2i(-1, -1)
    return SourceForecast.band_tile(_band_labor.player_band())


## Wrap-aware odd-r hex distance between two offset tiles, supplying the snapshot's grid geometry to
## the ONE implementation (`SourceForecast.hex_distance_wrapped`). This pass-through exists precisely
## because the module is stateless: the grid pair (`grid_width`, `wrap_horizontal`) lives on
## `_band_labor` (fed by `set_grid_dimensions`), and the distance readouts that call this (herd reach,
## expedition range, work-range checks) have no other business knowing about it. -1 for an unknown tile.
func _hex_distance_wrapped(a_col: int, a_row: int, b_col: int, b_row: int) -> int:
    return SourceForecast.hex_distance_wrapped(
        a_col, a_row, b_col, b_row, _band_labor.grid_width(), _band_labor.wrap_horizontal())

## A friendlier label for a herd id — the roster/selected herd's label when known, else the
## snapshot-wide herd list (a hunted herd usually sits on a DIFFERENT hex than the one selected,
## so the roster alone left those rows reading the raw `game_deer_07` id).
##
## **THE LAST TIER IS A PARTY'S OWN DECLARED NAME, AND IT IS WHY THE ID NO LONGER REACHES THE SCREEN.**
## The three tiers above it all need the herd to be in a live array the player can currently see, and
## the one case where that is *guaranteed to fail* is a raiding party's own quarry: herd telemetry is
## fog-filtered to hexes lit right now, a detached party is deliberately not a vision source, and local
## extinction prunes the herd outright — so the party outlives every array that could name its target
## (issue #378). The sim resolves the species at launch and ships it on the party
## (`expeditionTargetSpecies`), so the name survives the join failing.
##
## It is deliberately LAST: while the herd is visible, the live telemetry is the better answer (a
## renamed or re-tagged species reads correctly), and the party's copy is a launch-time snapshot. The
## bare id remains only for a herd nobody is bound to and nobody can see, which is not a state any row
## renders.
func _herd_label_for_id(herd_id: String) -> String:
    var herd := _selectioncard.find_roster_herd(herd_id)
    if not herd.is_empty():
        return String(herd.get("species", herd.get("label", herd_id)))
    if String(_selection.herd().get("id", "")) == herd_id:
        return String(_selection.herd().get("species", _selection.herd().get("label", herd_id)))
    var world_herd := _band_labor.find_world_herd(herd_id)
    if not world_herd.is_empty():
        return String(world_herd.get("species", world_herd.get("label", herd_id)))
    var declared := _band_labor.expedition_target_label(herd_id)
    if declared != "":
        return declared
    return herd_id

## Emit an assign_labor request for the given band, and record it as an OPTIMISTIC pending
## action so the panel + map reflect the change immediately (reconciled by the next
## newer-turn snapshot). Main formats the text command from the emitted payload.
## `species` is the FORAGE-only crop selection (flora roster S1) — which named plant a Cultivate/Sow
## should commit the patch to. Empty (the default, and what every non-forage caller sends) means "pick
## the tile's dominant legal plant for me", the same absent-means-default convention the floor has.
##
## `improvement` NEVER reaches the command (issue #442) — `assign_labor` sets the STANCE and the crew
## and deliberately does not touch the second axis; that is what makes a crew edit stop re-asserting a
## build and re-running its gates. It is recorded on the PENDING overlay alone, so an optimistic edit
## keeps showing the build the source is already doing instead of blanking it for a turn.
func _emit_assign_labor(band: Dictionary, kind: String, workers: int, x: int, y: int, herd_id: String,
        floor: float, species: String = "",
        improvement: String = SourceForecast.IMPROVEMENT_NONE,
        kit_id: String = KitRoster.NO_KIT_ID,
        take_species: PackedStringArray = PackedStringArray(),
        move_with_herd: bool = false) -> void:
    # TWO handles, and they are not interchangeable. `band_id` is the DURABLE id the command names —
    # the sim resolves a band by it and by nothing else, because ECS entity bits are renumbered by a
    # rollback. `entity` is the CLIENT-LOCAL key the optimistic pending overlay is filed under (every
    # `pending_assigns_for` reader looks a band up by `entity`), so it must not follow the command.
    var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
    var entity := int(band.get("entity", -1))
    if band_id == HudConst.NO_BAND_ID or entity < 0:
        return
    var clamped: int = max(0, workers)
    # **THE OPTIMISTIC WRITE HAPPENS BEFORE THE EMIT, AND THE ORDER IS THE ROLLBACK'S WHOLE
    # CORRECTNESS.** `Main` is connected to this signal with no flags, so `emit_signal` runs
    # `_on_hud_assign_labor` SYNCHRONOUSLY — send, and on failure `drop_pending_assign`. Emitting
    # first meant that drop ran against an overlay this function had not written yet: it found
    # nothing, returned false, and the phantom entry landed immediately afterwards and SURVIVED, so a
    # command that never reached the server left the card showing workers the sim had never heard of
    # until the next turn quietly reconciled them away. `hud-modules.md` → "AN OPTIMISTIC WRITE NEEDS
    # A ROLLBACK" already specified record-then-emit; the code had drifted from it.
    #
    # **THE WORK ROW'S `⌃` FOLLOWS THE SAME ORDER** (`_on_work_row_improvement_requested`), so there
    # is ONE rule for every optimistic write on this layer rather than two orderings to reason about.
    # **THE KIT TRAVELS WITH THE OPTIMISTIC WRITE, because this command STATES it.** The overlay row
    # REPLACES the confirmed one, so a kit left off here is a pending row with no kit at all — which
    # blanks the work inspector's take picker and, through `_emit_work_assign`'s restate, re-kits the
    # crew to the job default on the next `+`. `record_pending_assign` carries the long form.
    # ⛔ **ON AN `extract` ROW THE `species` TOKEN IS THE MATERIAL, AND IT IS HALF THE OVERLAY KEY**
    # (arc #583). One tile can hold two workings, so the pending entry has to be keyed by
    # `(tile, material)` exactly as the confirmed row is — without it a Wood edit and a Stone edit on
    # one hex overwrite each other. It is read on that kind ALONE: on a forage row the same token is
    # the CROP COMMIT, which is not part of that row's identity and must not enter its key.
    # …and on a `tile` row it is the BRANCH, which is half that row's key (`pending_key`).
    var material := species if kind == HudConst.LABOR_KIND_EXTRACT \
        or kind == HudConst.LABOR_KIND_TILE or kind == HudConst.LABOR_KIND_BAND else ""
    # ⛔ **A SHEET THAT OFFERED NO DIAL NAMES NO FLOOR, AND THE COMMAND THEN CARRIES NO TOKEN**
    # (issue #650). `SourceForecast.FLOOR_UNNAMED` arrives from the deposit sheet's finite arm and from
    # nowhere else; what an omitted token MEANS is the sim's to answer, and on ground that never renews
    # it answers `STRIP_IT_BARE` rather than the shared default — so substituting the default here is
    # exactly the conservation choice nobody made.
    #
    # **THE PENDING OVERLAY STILL NEEDS A NUMBER, and it records the sim's own answer to silence.**
    # `FLOOR_MIN` is that answer on the only ground this sentinel can reach; every deposit reader
    # discards a crew floor on finite ground anyway (`HudDepositVocab.composed_floor`), so this is what
    # the row will read AS rather than a figure any surface renders.
    var names_floor := not is_equal_approx(floor, SourceForecast.FLOOR_UNNAMED)
    var recorded_floor := SourceForecast.clamp_floor(floor) if names_floor \
        else SourceForecast.FLOOR_MIN
    _band_labor.record_pending_assign(entity, kind, clamped, x, y, herd_id, recorded_floor,
        improvement, kit_id, material, move_with_herd)
    _after_pending_change()
    var payload := {
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "band_id": band_id,
        "kind": kind,
        "workers": clamped,
        "x": x,
        "y": y,
        "herd_id": herd_id,
        # WHERE THIS CREW STOPS, as a fraction of the source's carrying capacity — the whole of the
        # harvest axis since the four stances were deleted. `Main` renders it as the optional numeric
        # token `assign_labor` takes; the sim REJECTS the four stance words by name, so a stale
        # emitter fails loudly rather than being silently reinterpreted. **ERASED BELOW where the
        # sheet offered no dial** — absence is the whole of what a builder can say for a player who
        # was never asked.
        "floor": recorded_floor,
        "species": species,
        # **WHICH PLANTS THIS FORAGE CREW CARRIES HOME** (the selective gather) — the FULL selection,
        # every commit, never a delta: the sim reads an omitted `take:` token as *"the whole basket"*
        # and CLEARS whatever the row carried, exactly as an omitted floor or species token resets
        # those. An empty answer is therefore the honest default rather than "unchanged", and it is
        # what keeps a composition that never touched the chips emitting the byte-identical line it
        # emitted before this axis existed. Forage only; `Main` reads it on that branch alone.
        "take_species": take_species,
        # **MIGRATION MODE — the bare `follow` token on a hunt line** (`Main.format_assign_labor`). A
        # statement, not a delta, like the kit and the take selection: omitted means off.
        "move_with_herd": move_with_herd,
        # **THE CREW'S KIT, AND THE DEFAULT IT IS MEASURED AGAINST** (`docs/plan_denial_raid.md`).
        # Both travel, because `Main._kit_token` OMITS the token when the two agree — that is what
        # keeps today's command lines byte-identical where the player named no kit, and the builder
        # cannot know the default on its own (it is world data, not payload data).
        #
        # **IT IS THE HERD'S OWN DEFAULT ON A HUNT ROW, because that is what an ABSENT token means to
        # the sim now** (`equipment.md` → "It is resolved SIM-side"): `handle_assign_labor` resolves
        # `quarry_default_hunt_kit` for a Hunt target. Measuring against the JOB default instead would
        # omit the token for a player who deliberately picked Stalking on a warren, and the sim would
        # then run Trapping — the silent substitution the named path refuses outright, arriving
        # through the absent-token door. `default_kit_for` answers the job default for every other
        # role and for a herd the snapshot does not carry.
        "kit_id": kit_id,
        #
        # **AND THE WORKING'S OWN DEFAULT ON AN `extract` ROW, for the identical reason** (issue #663):
        # an absent token means the working's derived kit to the sim, so the token is omitted only
        # where the pick IS that kit. The job's `defaultExtractKitId` is the fallback behind a
        # working that states none, exactly as the job's hunt default stands behind a herd.
        "default_kit_id": KitRoster.default_kit_for(kind,
            _band_labor.find_deposit(x, y, material) if kind == HudConst.LABOR_KIND_EXTRACT
                else _band_labor.find_world_herd(herd_id), _band_labor.default_kit_id(kind)),
        # **THE ROLLBACK HANDLE, AND IT IS NOT A COMMAND TOKEN.** The optimistic write above has
        # already happened and the send's OUTCOME is only known in `Main`, so the failure path has to be able to
        # name the entry it must undo — and every reader of the overlay looks a band up by the
        # client-local `entity`, never by `band_id` (see the two handles above). No `format_*` builder
        # reads this key; `Main._on_hud_assign_labor` hands it straight back to `drop_pending_assign`.
        "pending_entity": entity,
    }
    # **THE KEY IS ERASED RATHER THAN SET TO A SENTINEL**, so `Main`'s builders test `has()` — the same
    # question the sim's parser asks of the line — instead of every one of them learning a magic value.
    if not names_floor:
        payload.erase("floor")
    emit_signal("assign_labor_requested", payload)

## **A DECLARATION FROM THE WORK ROW'S `⌃`, AND ITS OPTIMISTIC HALF**
## (`docs/plan_standing_upkeep.md` §4.7a ①). The verb goes on the wire; the declaration is ALSO
## on the frame the mark was pressed, rather than a turn later.
##
## **IT IS ONE SEAM, NEVER A SECOND OVERLAY.** `record_pending_assign` already takes an
## this source's CURRENT crew and floor restated and the improvement set.
##
## **AND NO `assign_labor` GOES WITH IT.** The overlay write is client-side only: the band already
## works this source, so there is no staffing command to send, and issuing one would re-assert a crew
## the player did not touch. Nothing here reaches the command socket but the verb.
##
## **THE RECORD PRECEDES THE EMIT, WHICH IS THE ROLLBACK'S WHOLE PRECONDITION.** `Main` handles the
## signal SYNCHRONOUSLY and hands the payload straight back to `drop_pending_assign` when the send
## fails, so an entry written afterwards would survive its own failed command.
func _on_work_row_improvement_requested(payload: Dictionary) -> void:
    var entity := int(payload.get("pending_entity", -1))
    if entity >= 0:
        _band_labor.record_pending_assign(entity, String(payload.get("kind", "")),
            int(payload.get("workers", 0)), int(payload.get("x", -1)), int(payload.get("y", -1)),
            String(payload.get("herd_id", "")), float(payload.get("floor",
                SourceForecast.DEFAULT_HARVEST_FLOOR)),
            String(payload.get("improvement", "")),
            # **THE ROW'S OWN KIT, RESTATED LIKE ITS CREW AND ITS FLOOR.** The `⌃` sends no
            # `assign_labor`, so nothing here changes the take kit — but the overlay entry REPLACES
            # the merged row, so omitting it would blank the kit of a row the player only declared a
            # rung on, exactly as omitting the crew would blank the crew.
            String(payload.get("kit_id", KitRoster.NO_KIT_ID)), "",
            bool(payload.get("move_with_herd", false)))
        _after_pending_change()
        # …and an OPEN compose sheet on that source flips OFFERED → DECLARED on the same frame. It
        # reads the declaration through the overlay (`build_verb`'s `composed` argument), and
        # `_after_pending_change` re-renders the drawer but not the floating sheet, so a sheet left
        # open while the player declares from the board would go on offering a rung already queued.
        _drawercompose.refresh_compose_sheet()
    improvement_requested.emit(payload)

# ---- Optimistic pending labor (slice 3b UX) --------------------------------
# The pending-overlay DATA (record / reconcile / the effective-worker maps + `as_schedule`) lives on
# `_band_labor`; the HUD keeps only the orchestration around it — the re-render and the
# `labor_pending_changed` push to MapView.

## Re-render the current selection (so pending shows in the Occupants/Tile cards) and push the
## pending map to MapView (so pending hexes show), after any optimistic change. Also re-render the
## Band/City panel keyed off the panel band — a worker-stepper edit in the panel must show its
## optimistic pending even when the current selection is a foreign hex (never blank it).
func _after_pending_change() -> void:
    if not _selection.tile_info().is_empty() or not _selection.unit().is_empty() or not _selection.herd().is_empty():
        _render_selection_panel(_selection.tile_info(), _selection.unit(), _selection.herd())
    _bandpanel.rerender()
    # The orb's idle alert reads the same pending-aware `people_idle` the bar does, so a stepper press
    # moves it on the same frame (only the idle rows are rebuilt; see `refresh_idle_rows`).
    if _turnorb != null:
        _turnorb.set_band_attention(_attention.refresh_idle_rows(
            _turnorb.band_attention(), _band_labor.player_bands()))
    emit_signal("labor_pending_changed", _band_labor.pending_labor())

## **A STOPPED BUILD, AND ITS OPTIMISTIC HALF** (`docs/plan_standing_upkeep.md` §4.7b ④). The `unqueue`
## goes on the wire; the withdrawal is ALSO written to the pending overlay so the build leaves the work
## row on the frame the chip is pressed rather than a turn later. A declaration made this turn shows
## immediately, and without this a stop would not — the overlay carried additions only.
##
## ⛔ **IT KEYS ON THE TURN, NOT ON THE NEXT SNAPSHOT.** The build's declaration is captured
## LIVE off the allocation `unqueue` mutates, so what the overlay covers is the ROUND TRIP between the
## press and the reply. `record_pending_unqueue` files it in the same per-band record
## `reconcile_pending` already drops on a snapshot with a NEWER turn, which carries it across that
## window and no further.
##
## **THE RECORD PRECEDES THE EMIT**, this layer's standing rollback precondition: `Main` handles the
## signal synchronously and hands the payload back to `drop_pending_unqueue` when the send fails, so a
## record written afterwards would survive its own failed command.
func _on_queue_row_unqueue_requested(payload: Dictionary) -> void:
    var entity := int(payload.get("pending_entity", -1))
    if entity >= 0:
        _band_labor.record_pending_unqueue(entity, String(payload.get("kind", "")),
            int(payload.get("x", -1)), int(payload.get("y", -1)),
            String(payload.get("herd_id", "")), String(payload.get("material", "")))
        _after_pending_change()
        # …and an OPEN compose sheet on that source stops reading DECLARED on the same frame, the
        # mirror of the declaration relay's own refresh: `_after_pending_change` re-renders the drawer
        # and the panel but never the floating sheet.
        _drawercompose.refresh_compose_sheet()
    unqueue_requested.emit(payload)

## **THE WITHDRAWAL'S ROLLBACK**, for an `unqueue` that never left the client — `drop_pending_assign`'s
## rule and its reasons, one key at a time so the band's other un-acknowledged edits survive.
## `has_method`-probed by name from `Main`, so it stays a thin delegator.
func drop_pending_unqueue(payload: Dictionary) -> void:
    var entity := int(payload.get("pending_entity", -1))
    if entity < 0:
        return
    if _band_labor.drop_pending_unqueue(entity, _band_labor.pending_key(
            String(payload.get("kind", "")), int(payload.get("x", -1)),
            int(payload.get("y", -1)), String(payload.get("herd_id", "")),
            String(payload.get("material", "")))):
        _after_pending_change()
        _drawercompose.refresh_compose_sheet()

## **THE OPTIMISTIC WRITE'S UNDO, FOR A COMMAND THAT NEVER WENT.** `_emit_assign_labor` records the
## pending entry BEFORE the send, which is right; nothing rolled it back when the send failed, so a
## dropped `assign_labor` left the role card showing workers the server had never heard of until the
## next turn reconciled them away.
##
## **BOTH OF THESE ARE `has_method`-PROBED BY NAME FROM `Main`, so they are thin HudLayer delegators
## and stay ones** (`hud-modules.md` → the reflective-seam rule): a failed probe fails SILENTLY, and
## the drop itself lives on `HudBandLaborState` beside `record_pending_assign` / `reconcile_pending`,
## where the overlay's data lives.
##
## **`_after_pending_change()` RUNS ON THE ROLLBACK TOO** — the same re-render + MapView push the
## write got. Without it the card keeps the number it has just stopped believing, which is the whole
## defect one frame later.
##
## **AND THE ROLLBACK REFRESHES EVERYTHING THE WRITE REFRESHED, WHICH IS ONE SURFACE MORE THAN THAT.**
## `_on_work_row_improvement_requested` — the declaration this same rollback undoes — follows
## `_after_pending_change()` with an explicit compose-sheet refresh, because that helper re-renders
## the drawer and the panel but NOT the floating sheet. Dropping the entry without the same call left
## a sheet open on that source rendering DECLARED for a declaration the server refused, beside a queue
## row that had already vanished: two surfaces disagreeing about one source, which is the failure this
## arc keeps paying for.
##
## **IT GOES THROUGH `withdraw_declaration` RATHER THAN `refresh_compose_sheet`, and a plain refresh
## really does leave the sheet saying DECLARED** — the sheet ADOPTS the overlay's rung into its own
## composition on the frame the `⌃` is pressed, so the refresh alone re-renders a declaration nothing
## is keeping. That seam withdraws the adoption for THIS source and THIS rung and then re-renders;
## the whole reason it lives on the controller is that the compose state is the controller's.
func drop_pending_assign(payload: Dictionary) -> void:
    var entity := int(payload.get("pending_entity", -1))
    if entity < 0:
        return
    # **THE KEY IS REBUILT THE WAY THE WRITE BUILT IT**, material included — see `_emit_assign_labor`
    # for why an `extract` row's `species` token is half its identity. A rollback that dropped the
    # material would miss the entry it was sent to undo and leave the phantom crew standing.
    var kind := String(payload.get("kind", ""))
    var material := String(payload.get("species", "")) \
        if kind == HudConst.LABOR_KIND_EXTRACT else ""
    if _band_labor.drop_pending_assign(entity, _band_labor.pending_key(
            kind, int(payload.get("x", -1)),
            int(payload.get("y", -1)), String(payload.get("herd_id", "")), material)):
        _after_pending_change()
        _drawercompose.withdraw_declaration(String(payload.get("kind", "")),
            int(payload.get("x", -1)), int(payload.get("y", -1)),
            String(payload.get("herd_id", "")), String(payload.get("improvement", "")))

## **A STOP DROPS THE SOURCE'S PENDING ASSIGN BEFORE IT RELAYS.** `reconcile_pending` only retires an
## entry from an EARLIER turn, so a row assigned and stopped within one turn would otherwise be
## re-inserted over the recaptured snapshot by `effective_worker_map` until the turn advanced. Only
## THIS source's entry goes; other pending edits on the band survive. The key is rebuilt the way
## `_emit_assign_labor` built it: tile/band kinds carry their BRANCH in the material slot.
func _on_stop_labor_requested(payload: Dictionary) -> void:
    var entity := int(payload.get("pending_entity", -1))
    if entity >= 0:
        var kind := String(payload.get("kind", ""))
        var material := String(payload.get("material", ""))
        if kind == HudConst.LABOR_KIND_TILE or kind == HudConst.LABOR_KIND_BAND:
            material = String(payload.get("branch", ""))
        if _band_labor.drop_pending_assign(entity, _band_labor.pending_key(
                kind, int(payload.get("x", -1)), int(payload.get("y", -1)),
                String(payload.get("herd_id", "")), material)):
            _after_pending_change()
    stop_labor_requested.emit(payload)

## The move twin. The move overlay is one slot per band, so the payload's rollback handle is the whole
## identity — see `HudBandLaborState.drop_pending_move`.
##
## **IT DOES NOT REFRESH THE COMPOSE SHEET, AND THAT IS NOT THE ASYMMETRY ABOVE.** A move is written
## from targeting, and `TargetingController.begin_move_band` CLOSES the sheet before the player is
## asked to click the map (§15 — a sheet floating over a targeting click is a trap), so no sheet can
## be open on the source when the send fails. The write path refreshes nothing for the same reason, so
## the pair still matches; adding a call here would only re-render a sheet nobody can have open.
func drop_pending_move(payload: Dictionary) -> void:
    var entity := int(payload.get("pending_entity", -1))
    if entity < 0:
        return
    if _band_labor.drop_pending_move(entity):
        _after_pending_change()

## Drop pending entries the server has already processed: a snapshot with a turn NEWER than the
## entry's issue turn is authoritative confirmation (and reflects any clamping). Called each snapshot
## from update_band_alerts, after update_overlay has set the turn. The DATA drop lives on the model;
## the HUD pushes the pruned overlay to MapView when the model reports anything changed.
func _reconcile_pending() -> void:
    if _band_labor.reconcile_pending(_band_labor.current_turn()):
        emit_signal("labor_pending_changed", _band_labor.pending_labor())

## Re-render whichever hosts can be showing a disclosure caret, so it flips with the popover. Both
## hosts, unconditionally — that is the `is_panel` fork this change exists to remove.
func _refresh_disclosure_hosts() -> void:
    # **`rerender`, NEVER `render_band` — this must re-render whichever SUBJECT the panel is on.**
    # Opening a disclosure re-renders its hosts so the caret can flip ▸→▾, and rendering a BAND here
    # threw the FACTION page away every time one of its own carets was clicked: that page deliberately
    # keeps `panel_band()` intact (it is what the cycler walks back into), so the old guard was
    # satisfied and the panel silently changed subject instead of opening the popover. `rerender` is
    # the routing method that exists for exactly this, and it carries both guards internally.
    _bandpanel.rerender()
    # No `from_selection` here, deliberately: a caret flip is the archetypal PASSIVE re-render, and the
    # drawer's band branch must not re-assert the selected band as the panel's subject on one.
    _drawer.render_subject_drawer()

# ---- THE COMPOSE SHEET: the two reflective delegators -----------------------------------------
#
# The sheet itself (lifecycle, drawer actions, compose builders, forecast/gate/picker layer) lives in
# `DrawerComposeController`. These two methods are probed BY NAME from outside the HUD — Esc
# precedence in `Main._unhandled_input` and the ui_preview harness — and a `has_method` probe fails
# SILENTLY, so they must keep resolving on the HUD node itself.

## Is a compose sheet open? `Main._unhandled_input` asks this FIRST on Esc — the sheet is the
## innermost surface, so it claims the key ahead of targeting-cancel and the pause menu (§15).
func is_compose_sheet_open() -> bool:
    return _drawercompose.is_compose_sheet_open()

## Close any open sheet and return to the read state. Idempotent, so every close reason (commit, ✕,
## catcher click, Esc, selection change, targeting) can call it unconditionally.
func close_compose_sheet() -> void:
    _drawercompose.close_compose_sheet()


# ⛔ **RETIRED: `quick_assign_hunters(herd_id)`** — the map's double-click convenience, which
# assigned *"ALL of the player band's currently-idle workers to hunt `herd_id` at the default floor"*.
#
# **IT FIRED ON THE INSPECT GESTURE, AND WHAT IT COMMITTED WAS UNBOUNDED.** A double-click on a herd
# is how a player LOOKS at one; this put the band's entire idle pool on it with no confirmation, and
# it read no crew ceiling at all — fifteen hunters onto a herd whose `max_useful_workers` the compose
# sheet one line below states as three. Reported from play by Ray, who kept triggering it, assumed he
# had misclicked, and only noticed afterwards. **Inspecting must not mutate state.**
#
# `MapView.herd_quick_hunt_requested`, its `Main` forward and the branch that emitted it went in the
# same pass; the compose sheet is the assign path and always was. `_band_labor.improvement_for_hunt`
# is NOT retired with it — the herd compose sheet is a live caller (see `DrawerComposeController`'s
# seed and `composed_improvement`), and it kept a running pen off the pending overlay here for the
# same reason it does there.

func get_upper_stack_height() -> float:
    var max_bottom := 0.0
    # **THE TOP-BAR TERMS WENT WITH THE TOP BAR** (issue #450). This measured the `Turn N` / `Units`
    # readouts' bottom edge, and those Labels no longer exist; what is left is the Victory card, which
    # lives in the RIGHT DOCK and is hidden by default — so on an ordinary frame this falls through to
    # the `max_bottom <= 0` floor, which is the honest answer for a HUD with no top furniture at all.
    for label in [victory_status_label]:
        if label == null:
            continue
        var top: float = label.position.y
        var size: float = label.get_combined_minimum_size().y
        if size <= 0.0:
            size = label.size.y
        if size <= 0.0:
            size = 20.0
        max_bottom = max(max_bottom, top + size)
    if max_bottom <= 0.0:
        max_bottom = 24.0
    return max_bottom + STACK_ADDITIONAL_MARGIN

## Reserve a strip of one edge for a docked panel (keyed by reserver id). The
## panels keep their natural docks; the whole layout just lives in the smaller
## rectangle, matching the shrunk map area. `edge` is a Godot Side const
## (SIDE_LEFT/SIDE_TOP/SIDE_RIGHT/SIDE_BOTTOM); `size <= 0` releases the reserver.
func set_reserved_inset(id: StringName, edge: int, size: float) -> void:
    if size <= 0.0:
        _reservations.erase(id)
    else:
        _reservations[id] = {"edge": edge, "size": size}
    _recompute_insets()
    _apply_room_rects()
    _refit_floating_cards()

## **A SURFACE THAT COVERS PIXELS WITHOUT TAKING SPACE** — the twin of `set_reserved_inset`, for the
## one kind of neighbour that one cannot express. The event dock overlays the map by design
## (`event-dock.md`): the HUD and the map go on laying out underneath it, so it must NOT inset
## `LayoutRoot` — doing that would push the whole layout down and undo a decision that has nothing to
## do with whoever is colliding with the bar. But a FREE-FLOATING card is not laid out by a
## container; it places itself by arithmetic against a rect, and a rect that ignores the bar puts the
## card's header underneath it (reported in play: a card's title drawn through a
## top-docked event bar).
##
## So the overlay publishes what it covers and only the FREE-FLOATING ROOM shrinks. `size` is the
## depth covered measured from the screen `edge`, absolute — it already includes any displacement
## that pushed the surface inboard — and `size <= 0` releases the overlay, which is what a hidden one
## publishes. Re-registering the same `id` on a different edge MOVES it, exactly as a reservation
## moves, so a bar that flips top→bottom frees the edge it left.
func set_overlay_inset(id: StringName, edge: int, size: float) -> void:
    if size <= 0.0:
        if not _overlays.has(id):
            return
        _overlays.erase(id)
    else:
        var held: Dictionary = _overlays.get(id, {})
        if int(held.get("edge", -1)) == edge and is_equal_approx(float(held.get("size", 0.0)), size):
            return
        _overlays[id] = {"edge": edge, "size": size}
    _recompute_overlays()
    _apply_room_rects()
    _refit_floating_cards()

## **A ROOM THAT CHANGED SHAPE UNDER AN OPEN CARD.** A card already open was placed and sized against
## the OLD rect, and nothing else will move it: a panel can dock, change edge, collapse or be
## released, and the event bar can appear, flip edge, grow a row or be hidden with `R`, at any time —
## none of which is a snapshot. So BOTH writers of `FloatingRoom` end here, and that symmetry is the
## point: the reserved half was missing it, so a card left open while the Band/City panel docked
## stayed fitted to a room that no longer existed and was sliced mid-row by the panel.
##
## **Re-FIT, never re-render.** The payload has not changed, and rebuilding the ledger to answer a
## question about geometry would throw away the player's scroll position.
func _refit_floating_cards() -> void:
    if _stage != null:
        _stage.refit_room()
    # The outfitting card's collapsed reopen pill is not on the stage; it re-places itself against the stage's region.
    if _loadout != null:
        _loadout.refit_room()

## Write the two rects every other surface measures itself against: `LayoutRoot`, which the docked
## reservations inset and the HUD lays out inside, and `FloatingRoom`, which is that rect pulled
## further off any OVERLAY. One writer, so the two can never be inset from different registries.
func _apply_room_rects() -> void:
    if layout_root != null:
        layout_root.offset_left = _inset_left
        layout_root.offset_top = _inset_top
        layout_root.offset_right = -_inset_right
        layout_root.offset_bottom = -_inset_bottom
    if floating_room != null:
        # `max`, not `+`: both terms are depths from the SAME screen edge, so a reserved strip and an
        # overlay drawn inboard of it overlap rather than stack, and summing them would hold clear a
        # band twice the size of anything on screen.
        floating_room.offset_left = maxf(_inset_left, _overlay_left)
        floating_room.offset_top = maxf(_inset_top, _overlay_top)
        floating_room.offset_right = -maxf(_inset_right, _overlay_right)
        floating_room.offset_bottom = -maxf(_inset_bottom, _overlay_bottom)
    if _targeting != null and layout_root != null and floating_room != null:
        # The targeting banner starts where the floating room does, i.e. below the event bar.
        _targeting.set_banner_top_extra(floating_room.offset_top - layout_root.offset_top)

## The RIGHT dock's own bottom clearance, in pixels — how far above `ContentRow`'s bottom edge the
## right column's CARDS must stop. `Main` pushes it; `size <= 0` releases it.
##
## **`set_reserved_inset` above cannot express this, which is the whole reason this exists.** That one
## offsets `LayoutRoot` on a whole EDGE, so a bottom reservation shortens both lateral columns across
## the entire window — and on a bottom band dock exactly one of them has to yield. The band card's
## parked chrome (minimap + zoom rail + turn orb) sits at the strip's TRAILING end, flush to the
## screen, which is the same corner the right dock's cards occupy; the LEFT column has nothing in that
## strip and must keep running to the window's bottom edge, that being the clipping the conditional
## inset was written to fix.
##
## **It is a MARGIN on the dock's own `MarginContainer`, not a height on the region.** The region is a
## cell of `ContentRow` and the row writes its rect every layout pass, so a height written here would
## be overwritten; the margin is the container's own declared padding, and shortening `RightScroll`
## through it is what keeps the cards inside — the scroll then scrolls rather than overflowing, so no
## card can draw into the strip however tall its content grows. `right_dock_region`'s RECT is
## untouched, so `lateral_column_widths()` and `right_column_width()` answer exactly as before and no
## clearance can feed back into the yield rule that produced it.
func set_right_column_bottom_clearance(size: float) -> void:
    if right_dock_region == null:
        return
    var clearance: float = maxf(size, 0.0)
    if _right_dock_margin_bottom == RIGHT_DOCK_MARGIN_UNCAPTURED:
        # Captured ONCE, before the first override: a theme constant read back after an override
        # answers the override, so the scene's authored margin has to be taken while it is still the
        # only value there.
        _right_dock_margin_bottom = right_dock_region.get_theme_constant(RIGHT_DOCK_MARGIN_BOTTOM)
    elif is_equal_approx(clearance, _right_column_bottom_clearance):
        return
    _right_column_bottom_clearance = clearance
    right_dock_region.add_theme_constant_override(RIGHT_DOCK_MARGIN_BOTTOM,
        _right_dock_margin_bottom + int(roundf(clearance)))
    _refit_right_dock()

## What the right column is currently holding clear at its bottom. Read by the harnesses, which have no
## `Main` to ask.
func right_column_bottom_clearance() -> float:
    return _right_column_bottom_clearance

## Sum the registered reservations into the four per-edge totals.
func _recompute_insets() -> void:
    _inset_left = 0.0
    _inset_right = 0.0
    _inset_top = 0.0
    _inset_bottom = 0.0
    for reservation in _reservations.values():
        var size: float = float(reservation["size"])
        match int(reservation["edge"]):
            SIDE_LEFT:
                _inset_left += size
            SIDE_TOP:
                _inset_top += size
            SIDE_RIGHT:
                _inset_right += size
            SIDE_BOTTOM:
                _inset_bottom += size

## Reduce the registered overlays to the deepest one per edge. See `_overlay_left` for why this is a
## maximum where `_recompute_insets` is a sum.
func _recompute_overlays() -> void:
    _overlay_left = 0.0
    _overlay_right = 0.0
    _overlay_top = 0.0
    _overlay_bottom = 0.0
    for overlay in _overlays.values():
        var size: float = float(overlay["size"])
        match int(overlay["edge"]):
            SIDE_LEFT:
                _overlay_left = maxf(_overlay_left, size)
            SIDE_TOP:
                _overlay_top = maxf(_overlay_top, size)
            SIDE_RIGHT:
                _overlay_right = maxf(_overlay_right, size)
            SIDE_BOTTOM:
                _overlay_bottom = maxf(_overlay_bottom, size)

## WORLD BOUNDARY (`Main._reset_per_world_state`): the snapshot about to be applied describes a
## DIFFERENT world, so every HUD cache keyed to the old one is dropped. Coordinator ONLY — each
## module resets ITSELF; nothing but delegation belongs here.
func reset_world_state() -> void:
    _topbar.reset_world_state()
    _leaders.reset_world_state()
    # The dealings, goodwill and treaties belong to ONE world: their ids and band handles restart in the
    # next, and a held "awaits your answer" row would name a band that no longer exists.
    _band_labor.reset_diplomacy()
    _turnorb.set_dealing_attention([])
    # The Telling is deliberately NOT reset per snapshot (see `TellingPanel.ingest_events`), and this
    # is the one exception: a world CHANGE is not another snapshot of the same story, it is a
    # different story, and the previous world's beats are not part of it.
    _telling.reset()
    # Targeting addresses a band/tile of the world being replaced. Cancelling through the normal path
    # also clears MapView's reticle (via `targeting_changed`), so the two can't desync.
    cancel_active_targeting()
    # The forecast seam holds answers keyed by band + herd id, and a NEW WORLD REUSES BOTH — band ids
    # restart low and herd ids are derived from species + index — so a held answer matches the new
    # world's composed key exactly and renders the old world's numbers as a live forecast. See
    # `ForecastQuery.reset`.
    _forecast_query.reset()
    # The Production overlay is scoped to BAND ENTITIES, and a new world renumbers entities from the same
    # low range, so `reset` drops its scope: nothing about the previous world's crafting survives.
    _production.reset()
    # Battles are keyed to the old world's bands and camps.
    _battles.reset_world_state()
    _aftermath.reset_world_state()
    _asks.reset_world_state()
    _replies.reset_world_state()
    _camp_story.reset_world_state()
    _order_of_battle.reset_world_state()
    # The knowledge screen holds a per-TURN diff of what was learned, keyed to the OLD world's turn
    # counter, alongside its selection and filter. A new world's turn 0 differs from that stale
    # `_diff_turn`, so the diff branch would run on the first observation and report every track the
    # new world starts KNOWING as "New this turn" — exactly what the `UNSEEN_TURN` sentinel exists to
    # prevent. See `KnowledgePanelController.reset_world_state`.
    _knowledge.reset_world_state()
    # …and the orb's knowledge row goes with it. It is a CACHED half of the registry, so a row naming
    # the old world's discovery would otherwise sit on the orb until the next snapshot that happens
    # to carry a section this pushes from. `_topbar.reset_world_state()` above has already emptied
    # the tracks, so what this pushes is the new world's nothing.
    _push_knowledge_attention(_knowledge.nodes())
    # The OPENING LOADOUT window belongs to ONE world: its budgets are derived from the band that
    # spawned in it, and its picks name that world's profile. A new world publishes its own section a
    # frame later, so the surface and every pick go now — including `_auto_opened`, or the new world's
    # picker would never open itself.
    _loadout.reset_world_state()
    # …and the opening card with it, so the new world's opening is said again.
    _opening.reset_world_state()
    # Whatever the controllers left held or waiting on the stage belongs to the world that is gone.
    _stage.reset()
    _warn_places.reset()

## **A BATTLE IS A STOP OF THE HEX'S CLICK CYCLE** (`.claude/rules/client/hud-modules.md` -> "One battle panel"): the map's
## select-then-cycle reached the battle `id` on the selected hex (or its "Battle this turn" row was pressed). The land card
## stays, the battle row is lit and the battle's panel comes back to the stage with its verdict showing -- it never replays.
## `reapply_selection` never reaches here, so a refresh does not reopen what the player put away.
func show_battle_selection(id: int) -> void:
    close_compose_sheet()
    _bandpanel.note_selection_occupant({})
    var row := {"id": id, "title": ""}
    for held in _selectioncard.battles_here():
        if int((held as Dictionary)["id"]) == id:
            row = held
    _selectioncard.apply_battle_row(row)
    _battles.reopen(id)
    _on_selection_subject_changed()

func show_tile_selection(tile_info: Dictionary) -> void:
    # A selection change invalidates the subject being composed (§15) — and a pending band verb's
    # sheet, unless the new tile is its band's. A targeting click never lands here: MapView hands it to
    # `notify_targeting_click` instead of selecting.
    close_compose_sheet()
    _bandpanel.note_selection_tile(tile_info)
    _selection.select_tile(tile_info.duplicate(true) if tile_info is Dictionary else {})
    _render_selection_panel(_selection.tile_info(), {}, {})
    _open_gates_card_at(_selection.tile_info())

func show_unit_selection(unit_data: Dictionary) -> void:
    # A selection change invalidates the subject being composed (§15).
    close_compose_sheet()
    var tile_info: Dictionary = {}
    var tile_variant: Variant = unit_data.get("tile_info", {})
    if tile_variant is Dictionary:
        tile_info = (tile_variant as Dictionary).duplicate(true)
    else:
        tile_info = _selection.tile_info()
    _bandpanel.note_selection_tile(tile_info)
    _bandpanel.note_selection_occupant(unit_data)
    _selection.set_tile_info(tile_info)
    _selection.select_unit(unit_data.duplicate(true))
    _production.on_unit_selected(unit_data)
    # **THE ONE `from_selection` CALLER.** This is the player picking an occupant — a map-marker click,
    # a roster pick relayed from the map, the cycler's own hop through `_select_band_on_map` — so a
    # player band chosen here becomes the Band/City panel's subject even if the faction page is up.
    _render_selection_panel(tile_info, _selection.unit(), {}, true)
    _open_gates_card_at(tile_info)

func show_herd_selection(herd_data: Dictionary) -> void:
    # A selection change invalidates the subject being composed (§15).
    close_compose_sheet()
    var tile_info: Dictionary = {}
    var tile_variant: Variant = herd_data.get("tile_info", {})
    if tile_variant is Dictionary and not (tile_variant as Dictionary).is_empty():
        tile_info = (tile_variant as Dictionary).duplicate(true)
    elif _herd_matches_selected_tile(herd_data):
        # Same hex as the currently-selected tile (a map click on a hex that has
        # both a gather module and a fauna group): surface Harvest alongside the
        # herd verbs. A herd picked from the inspector (no tile_info, unrelated tile
        # selected) falls through to herd-only so Harvest can't mis-target.
        tile_info = _selection.tile_info()
    _bandpanel.note_selection_tile(tile_info)
    _bandpanel.note_selection_occupant({})
    _selection.set_tile_info(tile_info)
    _selection.select_herd(herd_data.duplicate(true))
    _render_selection_panel(tile_info, {}, _selection.herd())

## The map's select-then-cycle reached an ARMY stop — an army row of the tile panel (one per people). Does what
## clicking that row does (mine lights the land and opens the order of battle on the row's unit, another people's lights
## the read-only army card), minus
## the `roster_occupant_selected` echo: the map is where the selection came from.
func show_army_selection(row: Dictionary) -> void:
    _bandpanel.note_selection_occupant({})
    _selectioncard.apply_army_row(row)
    _on_selection_subject_changed()
    _open_gates_card_at(_selection.tile_info())

## Clicking the camp under threat, or the army at its gates, brings that camp's gates card forward.
func _open_gates_card_at(tile_info: Dictionary) -> void:
    _camp_story.open_gates_at(int(tile_info.get("x", -1)), int(tile_info.get("y", -1)))

## **"SEE THEIR ARMY ›"** on the warning and at-the-gates cards: put the map's selection on the army's hex, then light
## the SAME read-only enemy-army card the tile card's army row opens.
func show_sighted_army(army: Dictionary) -> void:
    alert_focus_requested.emit(int(army.get("x", 0)), int(army.get("y", 0)))
    _bandpanel.note_selection_occupant({})
    _selectioncard.show_sighted_army(army)
    _on_selection_subject_changed()

## The order of battle's "Show on the map": the map goes to the unit's hex, and the hex's army is lit in place of the
## band a fresh hex opens on.
func _show_own_army_at(hex: Vector2i) -> void:
    alert_focus_requested.emit(hex.x, hex.y)
    if _selectioncard.light_own_army():
        _bandpanel.note_selection_occupant({})
        _on_selection_subject_changed()

## The map's select-then-cycle reached the LAND stop of an occupied hex — the third map→HUD
## selection entry point beside `show_unit_selection` / `show_herd_selection`. It takes no payload:
## the `tile_selected` → `show_tile_selection` of the SAME click already seated this hex's
## `tile_info`, which is the whole of the land subject.
##
## `select_land_subject` (not a bare `select_land`) is the load-bearing part — it records the CHOICE
## TILE, so the re-render below and every later `reapply_selection("tile", …)` see a DECIDED hex
## rather than a fresh one and leave the land alone. Without it the auto-pick inside
## `SelectionCardController.render` takes the selection straight back to the first band and the
## cycle's land stop is invisible.
func show_land_selection() -> void:
    # A selection change invalidates the subject being composed (§15).
    close_compose_sheet()
    _bandpanel.note_selection_occupant({})
    _selectioncard.select_land_subject()
    _render_selection_panel(_selection.tile_info(), {}, {})

## True when the currently-selected tile is the same hex the herd occupies, so it
## is safe to keep showing that tile's Harvest verb alongside the herd verbs.
func _herd_matches_selected_tile(herd_data: Dictionary) -> bool:
    if _selection.tile_info().is_empty():
        return false
    return int(_selection.tile_info().get("x", -1)) == int(herd_data.get("x", -2)) \
        and int(_selection.tile_info().get("y", -1)) == int(herd_data.get("y", -2))

## Coordinator: render both left-dock cards from the current selection state.
## The two cards are two scene nodes driven by one script — the Tile card is the
## place (terrain + Forage), the Occupants card is the selectable band/wildlife
## roster + a detail drawer for the chosen occupant. The `*_data` params mirror
## the members the show_*/pending flows already set; the members are authoritative.
## Re-render the selection panel for the still-selected occupant/tile using fresh
## snapshot data (called from Main after each snapshot via MapView.refresh_selection_payload).
## Unlike the show_* entry points this runs NO click-time side effects — no pending-scout
## dispatch, no forage/hunt/follow consumption — so refreshing every turn can't misfire a
## pending command. Keeps the panel live across turn advances instead of going stale until
## the user reselects the hex. "none" means the selected band/herd is gone → drop to its
## tile if we still have one, else hide the cards (without cancelling pending forage).
func reapply_selection(kind: String, data: Dictionary) -> void:
    match kind:
        "unit":
            _selection.select_unit(data.duplicate(true) if data is Dictionary else {})
            _adopt_tile_info_from(_selection.unit())
            _render_selection_panel(_selection.tile_info(), _selection.unit(), {})
        "herd":
            _selection.select_herd(data.duplicate(true) if data is Dictionary else {})
            _adopt_tile_info_from(_selection.herd())
            _render_selection_panel(_selection.tile_info(), {}, _selection.herd())
        "tile":
            var fresh_tile: Dictionary = data.duplicate(true) if data is Dictionary else {}
            if (_selection.has_army() or _lit_battle_held()) and _same_tile(fresh_tile, _selection.tile_info()):
                # A lit sighted army is neither a band nor a herd, so MapView answers `tile` for it. `select_tile`
                # would clear it every snapshot; keep it on its own hex (`refresh_army` retires it if it left
                # the sighted list).
                _selection.set_tile_info(fresh_tile)
            else:
                _selection.select_tile(fresh_tile)
            _render_selection_panel(_selection.tile_info(), {}, {})
        _:
            # The selected occupant is no longer in the frame. Drop to its last tile if known, else
            # hide the card. Intentionally does not touch pending state.
            #
            # ⛔ **ABSENCE MEANS OUT OF SIGHT, NOT DEATH.** A foreign band's row is published only
            # while it stands where the viewer can see (`.claude/rules/core_sim/factions.md` → the
            # three tiers), so a rival walking behind a ridge leaves the frame and comes back when it
            # returns — the same way a fog-gated herd does. That is why this arm quietly falls back to
            # the tile rather than announcing anything: a "band lost" note here would report a
            # stranger's death every time one walked out of view.
            _selection.select_land()
            if _selection.tile_info().is_empty():
                _hide_selection_card()
            else:
                _render_selection_panel(_selection.tile_info(), {}, {})

## Whether the lit battle row is still a battle held on the selected hex (the turn that held it may have ended).
func _lit_battle_held() -> bool:
    if not _selection.has_battle():
        return false
    for held in _selectioncard.battles_here():
        if int((held as Dictionary)["id"]) == int(_selection.battle().get("id", 0)):
            return true
    return false

## Do two tile_info dictionaries name the same hex?
func _same_tile(a: Dictionary, b: Dictionary) -> bool:
    return int(a.get("x", -1)) == int(b.get("x", -2)) and int(a.get("y", -1)) == int(b.get("y", -2))

## Pull the fresh tile_info a refresh payload carries alongside the occupant, so the tile
## card + roster render against the same snapshot the occupant came from.
func _adopt_tile_info_from(occupant: Dictionary) -> void:
    var ti_variant: Variant = occupant.get("tile_info", {})
    if ti_variant is Dictionary and not (ti_variant as Dictionary).is_empty():
        _selection.set_tile_info((ti_variant as Dictionary).duplicate(true))

## **`from_selection` MARKS THE ONE CALLER WHERE THE PLAYER JUST PICKED THE OCCUPANT.** The drawer's
## player-band branch makes the selected band the Band/City panel's subject, and that must win over a
## standing faction page — but only when it IS a pick. Every other caller here is a RESTATE of the
## same selection (a snapshot's `reapply_selection`, a pending-edit re-render, a deselect), and a
## restate must leave the page alone. See `SubjectDrawerController.render_subject_drawer`.
func _render_selection_panel(_tile_info: Dictionary, _unit_data: Dictionary, _herd_data: Dictionary,
        from_selection: bool = false) -> void:
    if tile_panel == null or tile_detail == null:
        return
    # No tint context is reset here any more: it is no longer a member that outlives a render. Each
    # host below (the drawer, the panel's vitals label) constructs its own `DetailFormat.Context`
    # immediately before it renders, so there is nothing stale for this orchestrator to clear.
    # The identity/list half — roster assembly, tile-card header + chips, auto-select, subject list —
    # lives in the controller (HUD decomposition Phase 2b); the DRAWER stays here (Phase 2c).
    _selectioncard.render(_selection.tile_info())
    _drawer.render_subject_drawer(from_selection)

## The controller changed the lit subject via a roster/land CLICK. Re-render BOTH halves: close the
## compose sheet (a selection change invalidates the subject being composed, §15) then re-run the whole
## panel (which resets the tint context, re-renders the list accent, and re-renders the drawer for the
## new subject). The auto-pick does NOT route here — it emits only `roster_occupant_selected`, since it
## runs mid-`render`.
func _on_selection_subject_changed() -> void:
    close_compose_sheet()
    _render_selection_panel(_selection.tile_info(), {}, {})

## Hide the whole selection card (no tile, no occupant). One place, so the drawer's three
## compose blocks can't be left visible behind a hidden card.
func _hide_selection_card() -> void:
    if tile_panel != null:
        tile_panel.visible = false
    _hide_drawer_blocks()

func _hide_drawer_blocks() -> void:
    if allocation_panel != null:
        allocation_panel.visible = false
    if herd_assign_controls != null:
        herd_assign_controls.visible = false

# ---- THE BAND/CITY PANEL: the three reflective delegators -------------------------------------
#
# The panel itself (its handle, the three zone builders, the zone state, the cycler + snapshot
# refresh) lives in `BandPanelController`. These three methods are reached BY NAME from
# `Main._wire_band_city_panel` — `has_method` probes, and the latter two are then bound to
# `BandCityPanel`'s `cycle_requested` / `subject_activated` signals as `Callable(hud, "…")`. A failed
# probe fails SILENTLY, so they must keep resolving on the HUD node itself.

## Injected by Main: the dockable Band/City panel a player band's detail renders into. It goes to the
## dock-row controller too — that one parks the bottom-bar chrome into the panel's single trailing rail
## on a horizontal dock (issue #324).
## The map's terrain-label lookup `(x, y) -> String`, for naming a band order's site. `Main` probes
## this BY NAME, so it stays a thin delegator.
func set_terrain_label_lookup(lookup: Callable) -> void:
    _bandorders.set_terrain_label_lookup(lookup)

func set_band_city_panel(panel: BandCityPanel) -> void:
    _bandpanel.set_panel(panel)
    if _dockrow != null:
        _dockrow.set_panel(panel)

## Reflow the bottom-bar chrome into the Band/City panel's row on a horizontal dock (issue #324).
## `Main` probes this BY NAME, so it stays a thin delegator on `HudLayer`.
func reflow_dock_row(edge: int, size: float) -> void:
    if _dockrow != null:
        _dockrow.apply(edge, size)

## WILL the bottom-bar chrome vacate the row for a panel reserving `size` on `edge`? Asked by
## `Main.band_dock_overlays_hud` before it decides whether the HUD may keep a BOTTOM dock's strip: the
## strip is only free of HUD furniture once the chrome has moved into the card's rail. A thin delegator
## for the same reason `reflow_dock_row` is one — `Main` probes it by name.
func bottom_chrome_parks_for(edge: int, size: float) -> bool:
    return _dockrow != null and _dockrow.parks_for(edge, size)

## …and how wide a rail it will ask that card for (0 when it parks nothing). The band card's own
## affordability test has to subtract the chrome column BEFORE the chrome has been pushed, so it takes
## the width from here rather than from whatever the panel was last told.
func bottom_chrome_rail_width(edge: int, size: float) -> float:
    return 0.0 if _dockrow == null else _dockrow.rail_width_for(edge, size)

## Walk to the next/prev player band (the panel cycler's ◀/▶).
func cycle_panel_band(delta: int) -> void:
    _bandpanel.cycle_band(delta)

## Jump to the panel band on the map (the panel header's "jump to my band" affordance).
func focus_panel_band() -> void:
    _bandpanel.focus_band()

## The `entity` an unresolvable band resolves to, named beside its only reader rather than written as
## a bare `-1`: it is the whole of `show_band_work_tab`'s unknown-band case, and it has to sit below
## `BandPanelController.show_work_tab`'s own `>= 0` guard for that case to behave.
const NO_BAND_ENTITY := -1

## The event dock's `Go there` link on a warn-off row (#844): recentre the map on the source's place.
func source_place_known(token: String) -> bool:
    return _warn_off.place_of(HudWarnVocab.source_from_token(token)).x >= 0

func show_source_place(token: String) -> void:
    var at := _warn_off.place_of(HudWarnVocab.source_from_token(token))
    if at.x >= 0:
        alert_focus_requested.emit(at.x, at.y)

## **THE EVENT DOCK ASKS FOR A BAND'S WORK TAB** — the `Work tab` link on a row where the sim cut,
## dropped or narrowed one of that band's labor rows. `Main` relays `band_work_tab_requested` here;
## the strip never reaches the panel itself, exactly as the compose sheet never reaches the dock.
##
## **THIS IS WHERE THE TWO BAND HANDLES MEET, AND IT IS THE ONLY PLACE THEY CAN.** The dock holds the
## sim's durable `band_id` (an event's `band=` token is all it ever gets); `show_work_tab` takes the
## client-local `entity` every overlay reader keys on. The roster is what joins them, and the roster
## is here — so the id is resolved once, in this method, and neither end learns the other's handle.
##
## **AN UNRESOLVABLE ID STILL GETS THE TAB**, which is `show_work_tab`'s own rule and not a second
## one: a band the roster has never heard of resolves to `NO_BAND_ENTITY`, the jump is skipped and
## the tab switch — the half that is always right — still happens. A pressed link doing nothing at all
## is the failure that rule exists to prevent.
func show_band_work_tab(band_id: int) -> void:
    var band := _band_labor.player_band_by_band_id(band_id)
    _bandpanel.show_work_tab(int(band.get("entity", NO_BAND_ENTITY)))

func clear_selection() -> void:
    # A selection change invalidates the subject being composed (§15).
    close_compose_sheet()
    _selection.select_land()
    # The occupant cleared, so the verb's band is no longer the selection and its sheet goes. No tile
    # at all closes the card, which is closing the selection.
    _bandpanel.note_selection_tile(_selection.tile_info())
    _bandpanel.note_selection_occupant({})
    # Keep pending move-band so the user can still choose a destination after deselecting.
    if _selection.tile_info().is_empty():
        _hide_selection_card()
    else:
        _render_selection_panel(_selection.tile_info(), {}, {})

func _travel_eta_hint(tile_info: Dictionary) -> String:
    var distance := int(tile_info.get("nearest_unit_distance", -1))
    if distance < 0:
        return ""
    var turns := _estimate_travel_turns(distance)
    if turns < 0:
        return ""
    var label := String(tile_info.get("nearest_unit_label", "")).strip_edges()
    if label == "":
        label = "Band"
    return "Nearest band %s is %d tiles away (~%d turns)." % [label, distance, turns]

func _travel_turns_for_tile(tile_info: Dictionary) -> int:
    var distance := int(tile_info.get("nearest_unit_distance", -1))
    return _estimate_travel_turns(distance)

func _estimate_travel_turns(distance: int) -> int:
    if distance < 0:
        return -1
    if travel_tiles_per_turn <= 0.0:
        return distance
    var turns := int(ceil(float(distance) / travel_tiles_per_turn))
    if travel_preview_turn_cap > 0:
        turns = min(turns, travel_preview_turn_cap)
    return turns

func _load_ui_balance_config() -> void:
    if not FileAccess.file_exists(UI_BALANCE_CONFIG_PATH):
        return
    var file := FileAccess.open(UI_BALANCE_CONFIG_PATH, FileAccess.READ)
    if file == null:
        return
    var text := file.get_as_text()
    file.close()
    var data: Variant = JSON.parse_string(text)
    if not (data is Dictionary):
        return
    var travel_dict_variant: Variant = data.get("travel", {})
    if travel_dict_variant is Dictionary:
        var travel_dict: Dictionary = travel_dict_variant
        var speed_value := float(travel_dict.get("tiles_per_turn", travel_tiles_per_turn))
        if speed_value > 0.0:
            travel_tiles_per_turn = speed_value
        var cap_value := int(travel_dict.get("max_preview_turns", travel_preview_turn_cap))
        if cap_value > 0:
            travel_preview_turn_cap = cap_value

## The Telling's half of the command-event stream. It filters for the kinds it OWNS (the split's one
## definition is `TellingPanel.handles_kind`), and the event dock — which `Main` feeds the same array
## — skips exactly those, so a kind can never be claimed by both surfaces or dropped by both.
##
## This is also the Telling panel's BACKFILL: a full snapshot carries the server's whole
## `commandEvents` ring, so a player opening the client mid-session sees recent history.
func ingest_command_events(events_variant: Variant) -> void:
    _telling.ingest_events(events_variant)
    _aftermath.ingest_events(events_variant)
    _replies.ingest_events(events_variant)
    _camp_story.ingest_events(events_variant)
    # The opening card reads the same beats — only tick 0's, once per world.
    _opening.ingest_command_events(events_variant)
    # **AND THE ATTENTION MODEL TAKES THE BUILD HAND-OFFS OFF THE SAME ARRAY**
    # (`docs/plan_standing_upkeep.md` §2.3). A finished build's crew moves — onto the new rung's
    # keeping, or back to the idle pool — and the player has to re-task around it BEFORE ending the
    # turn, which a feed line read after the fact cannot deliver. It is a THIRD reader of one stream
    # rather than a fourth surface: the row it produces lands in the turn orb's registry beside every
    # other demand on the player. The rows are the registry's EVENT half, pushed here as they are
    # ingested — `Main` runs `update_band_alerts` first, so the band build cannot carry them.
    _attention.ingest_command_events(events_variant, _band_labor.current_turn())
    _turnorb.set_event_attention(_attention.event_attention())
    # …and the outfitting card takes its REFUSALS off it: a refused `set_starting_loadout` moves no
    # band row, so this row is the only word the card gets that its optimistic picks were turned down.
    _loadout.ingest_command_events(events_variant, _band_labor.current_turn())
func update_band_alerts(populations_variant: Variant) -> void:
    if not (populations_variant is Array):
        return
    var populations: Array = populations_variant
    # 1. PURE roster split — no attention built here anymore (it moved to `AttentionController`).
    # Capture the player bands each snapshot; the labor-allocation UI targets them (assign/move/
    # clear) and reads their labor_assignments for the herd/tile assign controls. `player_band`
    # (first) stays the default actor; `player_bands` backs the assign controls' band-picker.
    # Split expeditions out of the band roster: they are detached scout/hunt parties, never a labor
    # actor band, and must not be counted by the cycler, listed in the band-picker, or given
    # band-style attention labels. The attention producers key off the bands-only list, so a party
    # never surfaces as "<band> starving/losing/idle" — its own producer says "awaiting orders".
    var new_sizes: Dictionary = {}
    var player_band: Dictionary = {}
    var player_bands: Array = []
    var player_expeditions: Array = []
    var foreign_bands: Array = []
    for entry_variant in populations:
        if not (entry_variant is Dictionary):
            continue
        var entry: Dictionary = entry_variant
        if int(entry.get("faction", -1)) != HudConst.PLAYER_FACTION_ID:
            if not bool(entry.get("is_expedition", false)):
                foreign_bands.append(entry)
            continue
        if bool(entry.get("is_expedition", false)):
            player_expeditions.append(entry)
            continue
        if player_band.is_empty():
            player_band = entry
        player_bands.append(entry)
        new_sizes[int(entry.get("entity", -1))] = int(entry.get("size", 0))
    # 1a. This snapshot is authoritative: drop optimistic pending actions the server has now processed
    # (issued on an older turn) BEFORE attention is built, because the idle producer reads the
    # pending-aware `people_idle` — against last turn's overlay the orb would disagree with the bar for
    # the whole turn. It depends only on the turn `update_overlay` already set.
    _reconcile_pending()
    # 2. Attention BEFORE ingest — a load-bearing ordering. Producer 2 (losing-population) reads
    # `_band_labor.prev_band_sizes()`, which `ingest_snapshot_bands` OVERWRITES for next turn, so the
    # build must run against the PRE-INGEST sizes or every band silently stops reporting decline.
    var attention := _attention.build_band_attention(player_bands, player_expeditions)
    # 2a. **AND THE OUTFITTING PICKER TAKES ITS WINDOWS OFF THE SAME ROSTER** (the per-band loadout
    # arc). Every band gets a window — the spawned band's grant, and a take on the home band for
    # every splinter a split makes — so the picker reads `loadout_window` off the cohorts rather than
    # off a campaign section, and it is handed the roster this method has already filtered to the
    # player's own bands rather than walking `populations` a second time. Parties are excluded with
    # them: a detached party is those same people walking somewhere, not a band to outfit.
    _loadout.set_bands(player_bands)
    # 3. Ingest (overwrites prev_band_sizes) — unchanged.
    _band_labor.set_foreign_bands(foreign_bands)
    _band_labor.ingest_snapshot_bands(new_sizes, player_band, player_bands, player_expeditions)
    # A tile card already showing re-reads its crew counts against the roster that just landed.
    _refresh_tile_crew_counts()
    # The order of battle's "March on…" picker lists the foreign bands now in sight.
    _order_of_battle.refresh_targets()
    # An open Deny / Trade sheet's highlight and an armed pick are derived from where the bands
    # stand, so they follow this roster (`TargetingController.refresh_live_targets`).
    _targeting.refresh_live_targets()
    # 3a. Publish this roster's band NAMES for the event dock (see `band_labels_changed`). Keyed by
    # the durable `band_id` the sim puts in an event's `band=` token, valued with the same
    # `HudFormat.band_name` the cycler, the picker and the orb's rows all use — so one band has one
    # name across every surface. Rebuilt each snapshot, so a roster change relabels the dock's
    # already-held rows too.
    #
    # **PARTIES ARE PUBLISHED ALONGSIDE THE BANDS**, because a detached party carries its OWN
    # `band_id` and the sim writes events about it — without them a scout party's rows rendered with
    # the sim's raw `Band <id>` and nothing joined onto it (issue #615). A party's value is its home
    # band's name plus the mission word, exactly as the map marker reads.
    var band_labels: Dictionary = {}
    for roster_band_variant in player_bands:
        var roster_band: Dictionary = roster_band_variant
        band_labels[str(int(roster_band.get("band_id", -1)))] = HudFormat.band_name(roster_band)
    for party_variant in player_expeditions:
        var party: Dictionary = party_variant
        band_labels[str(int(party.get("band_id", -1)))] = HudFormat.band_name(party)
    # …and the bands this faction holds a TIE to, by the name the tie remembers (clock 1): a dealing's
    # `sender=` / `destination=` is another people's band, which no roster here holds, and the dock would
    # otherwise print the sim's `band 7`. The roster's own name always wins.
    for tie_variant in _band_labor.connections():
        if not (tie_variant is Dictionary):
            continue
        var tie: Dictionary = tie_variant
        var tied_key := str(int(tie.get("subject_band_id", -1)))
        if not band_labels.has(tied_key) and String(tie.get("subject_name", "")) != "":
            band_labels[tied_key] = String(tie.get("subject_name", ""))
    band_labels_changed.emit(band_labels)
    # 4. Feed the band/expedition half to the turn-orb controller, which caches it and pushes the whole
    # registry (bands + the fork producer) as ONE replace — set_attention is wholesale, so a separate
    # call would wipe these rows.
    _turnorb.set_band_attention(attention)
    _supply.refresh(player_bands, _band_labor.current_turn())
    _camp_story.note_bands()
    _leaders.set_bands(player_bands)
    # Pending was reconciled at step 1a; the panels now render the confirmed state.
    # Keep the dockable Band/City panel a persistent, live command center: shown whenever ≥1
    # player band exists, re-rendering the current _band_labor.panel_band() so its steppers/idle stay current.
    _bandpanel.refresh_snapshot()
    # The Production overlay is a live surface too: its bench progress and its goods move every turn.
    # Refreshed from the same seam as the dock, so the two can never be a turn apart about the same band.
    _production.refresh_snapshot()
    # The Home guard's militia rows read the cohort, which moves with the muster.
    _order_of_battle.refresh_bands()
    # The knowledge screen is live too, and its readouts run whether or not the panel is OPEN: the
    # launcher's pip is on the Band/City header and the orb's knowledge rows are on the orb, and both
    # have to be right on a turn nobody opened the screen.
    _refresh_knowledge_readouts()
    # Keep the on-screen allocation panel / assign controls live as the band's staffing
    # changes turn to turn (the coordinator re-renders occupant/tile cards separately, but
    # a herd/tile selection reads _band_labor.player_band(), which only just refreshed here).
    _drawercompose.refresh_drawer_actions()
    # An OPEN compose sheet re-renders IN PLACE against the fresh subject — it must not close on a
    # snapshot, or it would be unusable under autoplay (§15). It closes only if its subject is gone.
    _drawercompose.refresh_compose_sheet()

## HOW WIDE THE HUD'S OWN FURNITURE IS ON EACH SIDE, inside whatever strip the docks have already
## reserved. A horizontal panel that spans the HUD's width draws over these — the event dock's bar
## does exactly that, reported live as a bar sitting on top of the `Turn N` / `Units` / `Pop`
## readouts — so it asks here and stops short of them.
##
## **BOTH ARE AUTHORED, NOT MEASURED, and that is the whole point.** They read
## `custom_minimum_size.x` off the scene's own regions, which no content can move: `PanelDock`
## zeroes the dock stacks' horizontal minimum on construction, so a card cannot widen its column,
## and the top-bar readout block carries an authored minimum of its own for the same reason. A bar
## whose edge tracked a MEASURED width would jump every time the player selected a tile and the
## selection card appeared, or the metrics string gained a digit — the same flicker rule that keeps
## `BandCityPanel`'s reservation content-independent, and worse here, because an event arrives every
## turn. `ui_preview` asserts the live rects never exceed these, so a scene edit that outgrows them
## fails loudly instead of the bar quietly overlapping again.
func left_column_width() -> float:
    return left_dock_region.custom_minimum_size.x if left_dock_region != null else 0.0

## The right side is ONE region now — the right dock. It was the wider authored minimum of a PAIR, the
## dock and the top-bar readout block above it (in Ray's report the readouts were the wider); the block
## is retired with the top bar (issue #450), so there is nothing left to take a `max` against.
func right_column_width() -> float:
    return right_dock_region.custom_minimum_size.x if right_dock_region != null else 0.0

## **THE WIDEST THE RIGHT-HAND COLUMN CAN EVER GET, and the ONE bound a rule may reason FORWARD from.**
##
## `right_column_width()` above is what the scene RESERVES; `lateral_column_widths()` below is what the
## column currently OCCUPIES; and where a live readout outgrows its authored minimum the two disagree.
## That gap is not cosmetic, because two different consumers ask the two different questions about the
## same column: `Main.band_dock_overlays_hud` decides whether the HUD keeps its bottom strip from the
## authored pair (it must — a live read there would depend on the rule's own output, the cycle
## `348e5c09` sabotage-verified), and the card is then placed against the live pair. Every pixel of
## daylight is a band of window widths in which the HUD keeps its strip believing the card can afford
## the wide shell while the card, paying the larger bound, collapses to the narrow tabbed shell — the
## exact trade that rule exists to REFUSE. Measured with a 344 authored minimum against a 419 live
## readout: a stable, reproducible 75px band (logical widths 2215-2289) in which every bottom dock
## rendered the tabbed shell over a HUD that had kept its columns.
##
## So the rule reads a CEILING instead: a constant no live content can exceed, which keeps the answer
## acyclic and jitter-free (both properties the live pair lacks) while making it CONSERVATIVE — where
## it says the card can afford the bounds, the card really can, with the ceiling's own slack to spare.
##
## **IT IS DERIVED FROM THE SCENE'S OWN AUTHORED WIDTHS, WHICH IS WHY IT CAN BE EXACT.** It was `561.0`
## for a long time, and that number measured a surface that no longer exists: the top-bar KNOWLEDGE
## STRIP's first row (`⚒ Your people know:` plus two in-progress tracks with meters and percents), the
## widest line the retired readouts could produce. `TurnBlock`, `TopBar` and all eight of their Labels
## are gone from `HudLayer.tscn` (issue #450), so nothing in the client renders that line, and 561
## carried ~209px of headroom that measured nothing at all.
##
## **What the column IS now is the RIGHT DOCK alone, and it stacks in exactly three terms:**
##
## | term | what it is |
## |---|---|
## | `RIGHT_DOCK_WIDEST_CARD_MIN_WIDTH` | the widest AUTHORED card minimum in `RightStack` — `TellingPanel.custom_minimum_size.x` |
## | `RIGHT_DOCK_SCROLLBAR_SPAN` | `RightScroll`'s vertical scrollbar, which its own minimum width includes while the stack overflows |
## | `RIGHT_DOCK_MARGIN_SPAN` | `RightDock`'s authored horizontal margins, `margin_left` 8 + `margin_right` 16 |
##
## `PanelDock._configure_scroll` disables HORIZONTAL scrolling on `RightScroll` and zeroes the stack's
## horizontal minimum, so the scroll's minimum width is its widest visible CARD's minimum plus its
## scrollbar, and the region is that plus its margins. The first and third terms are also exactly the
## `344` authored on `RightDock.custom_minimum_size.x` — i.e. the reservation is this derivation
## MINUS the scrollbar, which is the whole of the gap between `right_column_width()` and this.
##
## **THE COLUMN IS CONTENT-DERIVED ABOVE THAT FLOOR, AND THE SWEEP SAYS WHERE THE CONTENT STOPS.**
## `lateral_column_widths().y` read **344** in every one of `band_panel_preview`'s 84 states and every
## one of `ui_preview`'s 274, at every viewport those harnesses stage (1280→2560 logical) and at
## `ui_scale` 1.0 and 1.35 alike — the scrollbar is absent until the stack overflows. Staged at the
## widest content the dock can hold (the Victory card beside a Terrain Types legend long enough to
## reach that card's own height cap) it reads **352**, which is this derivation exactly.
##
## **THAT LEGEND CARD HAS SINCE BEEN RETIRED, and the derivation is unaffected** — its numbers are
## kept because they are what was MEASURED. A card leaving the dock can only lower the widest-visible
## -card term, and the legend's minimum was **228** against the Telling panel's binding **320**, so it
## was never the term. Re-measure only if a card WIDER than the Telling panel is ever added.
## Measured beside the Telling panel's 320 in that state: the Victory card's minimum is **50** and the
## legend's **228**, so the Telling panel's authored minimum is the binding term and the other two are
## nowhere near it.
##
## **A HARNESS SWEEP BOUNDS THE FIXTURES, NOT THE SNAPSHOT — so the content paths were probed
## individually, and all but one are structurally bounded.** A legend row's label is a plain `Label`
## whose minimum IS its text width, which looks like an unbounded path and is not: `LegendScroll`
## leaves horizontal scrolling on `AUTO`, so a row's width never reaches the card. The Victory card's
## `RichTextLabel` sets no `fit_content`, so its minimum ignores its text. Probed with pathological
## content — 11 rows of 75-character terrain names, and a 120-character unbroken victory string — the
## column did not move off 352.
##
## **THE ONE PATH THAT COULD EXCEED IT WAS A CARD TITLE, AND IT IS NOW BOUNDED AT THE CARD.**
## `PanelCard._header` was a `RichTextLabel` with `fit_content = true` and `AUTOWRAP_OFF`, which
## reports its full unwrapped text width as a minimum on BOTH axes with no per-axis switch — so a
## title was a hard minimum on its card and widened the whole column. Probed against the widest
## staging: a 58-character legend title took the column to **489**, i.e. 137px past this ceiling, and
## a margin cannot bound a string (an unexplained pad is exactly what 561 became). The header is a
## `Label` now, with `clip_text` and `OVERRUN_TRIM_ELLIPSIS`, so it reports a ~zero width minimum and
## trims instead; the same probe reads **352** after. **Nothing the player can see was traded for
## that**: every title the client can actually author was swept through the real card — the legend's
## `Terrain Types` / `Terrain Tags` / `Provinces` / `No Overlay` plus all thirteen overlay-channel
## labels the native decoder ships, the longest being `Forage (Human Food Capacity)` — and the widest
## leaves the legend card at **253**, 67px BELOW the Telling panel's 320, so the ellipsis never
## engages on a real title and the title term contributes nothing to this derivation at all.
##
## **THE DANGEROUS DIRECTION IS DOWN.** Too high only makes `affords_wide_shell_with_bounds`
## conservative — it refuses the wide shell in windows where the card would have fitted, costing layout
## quality. Too low means a column that renders wider than the bound gets DRAWN THROUGH by the card.
## So when a right-dock card is authored wider than 320, the fix is to raise
## `RIGHT_DOCK_WIDEST_CARD_MIN_WIDTH`, not to pad this. (A long TITLE is no longer one of the ways
## that happens — see above — so the only thing that can move this number is an authored minimum.)
##
## **NOTHING CHARGES IT TODAY, so the retune moved no behaviour.** Its one consumer is
## `Main.band_dock_overlays_hud`, which reaches `affords_wide_shell_with_bounds` only on a **BOTTOM**
## dock (a top dock answers `true` before that line, every other edge `false`) — and
## `BandCityPanel._trailing_bound_for` charges a bottom dock NO trailing bound, so the number is passed
## in and discarded. The fork is `wide_shell_min_width() + rail span + the LEADING ceiling` and does not
## contain this term at all.
##
## **The guard that can see an overrun does not depend on the value**:
## `band_panel_preview._assert_ceilings_cover_the_widest_right_column` stages the dock at its widest and
## asserts the ceiling still covers what the column occupies, so a card that outgrew it fails the run
## rather than silently re-opening the band the day something charges this again. It reads `352 / 352`
## now, where against 561 it passed with 209px of slack and tested nothing.
const RIGHT_DOCK_WIDEST_CARD_MIN_WIDTH := 320.0
const RIGHT_DOCK_SCROLLBAR_SPAN := 8.0
const RIGHT_DOCK_MARGIN_SPAN := 24.0
const RIGHT_COLUMN_CEILING := RIGHT_DOCK_WIDEST_CARD_MIN_WIDTH \
    + RIGHT_DOCK_SCROLLBAR_SPAN + RIGHT_DOCK_MARGIN_SPAN

## The `maxf` cannot bind while the derivation above holds — the constant is the reservation PLUS the
## scrollbar, so it is the larger of the two by construction. It stays as the floor guard for the case
## that breaks that: a scene edit that raises `RightDock.custom_minimum_size.x` without raising
## `RIGHT_DOCK_WIDEST_CARD_MIN_WIDTH` with it, where a ceiling under its own reservation would be the
## dangerous direction.
func right_column_ceiling() -> float:
    return maxf(right_column_width(), RIGHT_COLUMN_CEILING)

## …and the leading column's ceiling, which needs no constant of its own: the left dock's cards are
## authored to its own `custom_minimum_size.x` and measure exactly that live, so the reservation IS the
## ceiling there. It exists as a named pair with `right_column_ceiling` so the rule reads one concept
## on both ends, and so a left column that ever outgrows its minimum has an obvious home rather than a
## call site to rewrite.
func left_column_ceiling() -> float:
    return left_column_width()

## The room the two HUD side columns actually occupy, as `(leading, trailing)` — what a panel sharing
## the HUD's strip must keep clear of (issue #377, `Main._update_band_panel_lateral_bounds`).
##
## **It takes the LIVE rect where that exceeds the authored minimum, unlike `left_column_width` /
## `right_column_width` above, and the difference is deliberate.** Those two bound the EVENT DOCK's edge,
## which must not move every turn — so they are authored, and a column that draws wider than its minimum
## merely overlaps a little. This bound decides whether a CARD is drawn THROUGH a column, where being a
## little wrong is not cosmetic.
##
## **A RULE MUST NOT REASON FORWARD FROM THIS.** It is a measurement of the moment, so it disagrees
## with `right_column_width` whenever a live line exceeds its reservation — and a decision that reads
## one while the card is placed against the other is wrong across a whole band of window widths (see
## `right_column_ceiling`, which exists for exactly that caller and bounds this from above).
##
## **The case that made it live is gone, and the rule is not.** It was the top-bar readouts: measured at
## 1920 they rendered 419px against a 344px authored minimum, because `Units: 0 | Logistics: 0.00 |
## Sentiment: 0.00` is simply longer than the minimum allows for, so an authored bound put the card
## straight through them. That block is retired (issue #450) and the surviving regions are the two
## DOCKS, whose stacks have their horizontal minimum zeroed by `PanelDock` — so today the live read
## rarely exceeds the authored one. Keep it live anyway: a card is what this bounds, a dock card that
## outgrows its column is the same failure one surface along, and the band card re-lays-out per
## snapshot regardless so tracking the live width costs it nothing.
func lateral_column_widths() -> Vector2:
    var lead: float = left_column_width()
    if left_dock_region != null:
        lead = maxf(lead, left_dock_region.get_global_rect().size.x)
    var trail: float = right_column_width()
    if right_dock_region != null:
        trail = maxf(trail, right_dock_region.get_global_rect().size.x)
    return Vector2(lead, trail)

## **HOW FAR DOWN THE WINDOW THE LEFT COLUMN ACTUALLY *DRAWS*** — the bottom edge of its painted cards,
## in global coordinates. `NOTHING_PAINTED` where the column is empty.
##
## ⛔ **NEVER `left_dock_region`, WHOSE RECT SPANS THE WHOLE ROW WHETHER OR NOT ANYTHING IS PAINTED IN
## IT**, and that distinction is a defect this client has already had once, one column over:
## `348e5c09` bounded the chrome rail against the right column's reserved REGION rather than against its
## drawn content and left a visible band of dead map beside it.
## `lateral_column_widths` above answers *how WIDE is the column*, which the region is the honest source
## for; this answers *is the column THERE, at this height*, which it is not — measured on a 1920x1080
## bottom dock, the region runs 0→1080 while the one card in it (`TilePanel`, the only card
## `left_dock.add` ever registers) stops at **224**, with the strip's top edge at 662. Charging a
## 360px column at the row's height on that evidence reserves clearance against nothing.
##
## **CLIPPED TO `LeftScroll`, because a card taller than the box hangs out of the bottom of it** and
## what the player sees is the clip. That is `band_panel_preview._right_dock_content_reach`'s rule for
## the other column, and the two must answer the same kind of question or the pair of bounds means two
## different things.
##
## **IT IS A LIVE READ, AND THE COLUMN IS ALLOWED TO GROW INTO THE STRIP** — the left column keeps its
## full height on a bottom dock by design (`set_right_column_bottom_clearance`: only the RIGHT column
## yields, because a bottom inset on `LayoutRoot` would shorten both and that is the clipping the
## conditional inset exists to fix). So this is not a worst case to be assumed away; it is the question
## asked per push, and a tile card that really does descend into the strip charges the bound again.
func left_column_content_reach() -> float:
    if left_stack == null or left_dock_scroll == null:
        return NOTHING_PAINTED
    var clip := left_dock_scroll.get_global_rect()
    var bottom := NOTHING_PAINTED
    for child in left_stack.get_children():
        var card := child as Control
        if card == null or not card.visible:
            continue
        var drawn := card.get_global_rect().intersection(clip)
        if drawn.size.x <= 0.0 or drawn.size.y <= 0.0:
            continue
        bottom = maxf(bottom, drawn.end.y)
    return bottom

## What `left_column_content_reach` answers for a column with nothing painted in it. `-INF` rather than
## `0`: a global y of 0 is the TOP of the window, which every strip is below, so a zero sentinel would
## read as *the column reaches everywhere* — the wrong direction for a bound.
const NOTHING_PAINTED := -INF

## A CLIENT-SIDE note — today only the turn orb's unanswered fork. It used to land in the left-dock
## command feed; it is a System-channel event on the event dock now, which is `Main`'s panel, so the
## HUD EMITS rather than reaching for it. `_note_sink` is the Callable `TurnOrbController` was handed
## in place of the retired feed.
func note_system_event(label: String, detail: String) -> void:
    system_note_requested.emit(label, detail)
func _refresh_victory_status() -> void:
    # A data refresh never un-hides a card the player suppressed.
    _apply_victory_visibility()
    if victory_status_label == null:
        return
    if victory_state.is_empty():
        victory_status_label.visible = false
        victory_status_label.text = ""
        return
    victory_status_label.visible = true
    var lines: Array = ["[b]Victory[/b]"]
    var winner_variant: Variant = victory_state.get("winner", {})
    if winner_variant is Dictionary and not (winner_variant as Dictionary).is_empty():
        var winner_dict: Dictionary = winner_variant
        var label_text := String(winner_dict.get("label", winner_dict.get("mode", "Victory")))
        var tick := int(winner_dict.get("tick", 0))
        lines.append("[color=gold]Winner:[/color] %s · Tick %d" % [label_text, tick])
    else:
        lines.append("[color=gray]No victory declared.[/color]")
    var modes_variant: Variant = victory_state.get("modes", [])
    if modes_variant is Array:
        var sorted_modes: Array = _sorted_victory_modes(modes_variant as Array)
        var limit: int = min(sorted_modes.size(), 3)
        for idx in range(limit):
            var mode_dict: Dictionary = sorted_modes[idx]
            var label_text := String(mode_dict.get("label", mode_dict.get("id", "Mode")))
            if label_text.strip_edges() == "":
                label_text = _format_victory_label(String(mode_dict.get("id", mode_dict.get("kind", "Mode"))))
            var pct: float = clamp(float(mode_dict.get("progress_pct", 0.0)), 0.0, 1.0) * 100.0
            var achieved := bool(mode_dict.get("achieved", false))
            var prefix := "✔" if achieved else "•"
            lines.append("%s %s — %.1f%%" % [prefix, label_text, pct])
    victory_status_label.bbcode_enabled = true
    victory_status_label.text = String("\n".join(lines))

func _sorted_victory_modes(source: Array) -> Array:
    var entries: Array = []
    for entry in source:
        if entry is Dictionary:
            entries.append((entry as Dictionary).duplicate(true))
    entries.sort_custom(Callable(self, "_victory_mode_sort"))
    return entries

func _victory_mode_sort(a: Dictionary, b: Dictionary) -> bool:
    var pct_a := float(a.get("progress_pct", 0.0))
    var pct_b := float(b.get("progress_pct", 0.0))
    if is_equal_approx(pct_a, pct_b):
        var label_a := _format_victory_label(String(a.get("label", a.get("id", ""))))
        var label_b := _format_victory_label(String(b.get("label", b.get("id", ""))))
        return label_a < label_b
    return pct_a > pct_b

func _format_victory_label(raw: String) -> String:
    var trimmed := raw.strip_edges()
    if trimmed == "":
        return "Victory Mode"
    var sanitized := trimmed.replace("_", " ").replace("-", " ").replace(".", " ")
    var parts: Array = sanitized.split(" ", false)
    for i in range(parts.size()):
        parts[i] = String(parts[i]).capitalize()
    return String(" ".join(parts)).strip_edges()

## Bound to `V` in Main. Hides/shows the card through the dock so the stack reflows with no gap, and
## remembers the choice for next session.
func toggle_victory() -> void:
    _victory_suppressed = not _victory_suppressed
    _apply_victory_visibility()
    _save_panel_pref(CONFIG_KEY_VICTORY_SUPPRESSED, _victory_suppressed)

func _apply_victory_visibility() -> void:
    if victory_panel == null:
        return
    var should_show := not _victory_suppressed
    if right_dock != null:
        right_dock.set_relevant(victory_panel, should_show)
    else:
        victory_panel.visible = should_show
    _refit_right_dock()

## The Telling panel grows to fit its own (bounded) page, so a sibling's visibility flip no longer
## changes its height — `refit()` just re-syncs the page geometry and re-fits the current page's height
## (it does NOT touch the inner scroll). Kept so this call stays valid and the right dock reflows the
## toggleable cards below it.
func _refit_right_dock() -> void:
    if _telling != null:
        _telling.refit()

# ---- dock-card visibility persistence --------------------------------------

func _load_hud_panel_prefs() -> void:
    var cfg := ConfigFile.new()
    if cfg.load(NarrativeForkPanel.config_path()) == OK:
        _victory_suppressed = bool(cfg.get_value(
            HUD_PANELS_CONFIG_SECTION, CONFIG_KEY_VICTORY_SUPPRESSED, PANEL_SUPPRESSED_BY_DEFAULT))
    _apply_victory_visibility()

## Persist ONE panel's preference — never the whole section.
##
## Writing both keys on either toggle is how a transient state becomes a stored preference: pressing
## `V` used to also write whatever the legend happened to be showing at that instant. That is fine
## while both values are genuine user choices, but it makes the file a snapshot of live UI state
## rather than of decisions, and anything that sets visibility WITHOUT intending to persist it (a
## preview harness, a future "peek" affordance) silently corrupts the other panel's preference. A
## toggle owns its own key and nothing else.
func _save_panel_pref(key: String, suppressed: bool) -> void:
    var cfg := ConfigFile.new()
    cfg.load(NarrativeForkPanel.config_path())   # preserve every other section/key; ignore load errors
    cfg.set_value(HUD_PANELS_CONFIG_SECTION, key, suppressed)
    cfg.save(NarrativeForkPanel.config_path())
func _setup_tooltip() -> void:
    hex_card = HexCard.new()
    add_child(hex_card)

func _process(delta: float) -> void:
    _suppress_tooltip_over_ui()
    _narrator.process(delta)
    MusicPlayer.set_narrator_speaking(_narrator.is_reading())

## Hide the hex card whenever the pointer is over an interactive HUD control (panel, button, minimap,
## inspector). The map cannot detect this itself: those controls are MOUSE_FILTER_STOP and consume the
## motion events, so the map never receives a "moved away" event to clear its hover and the card would
## otherwise stay frozen on top of the panel.
func _suppress_tooltip_over_ui() -> void:
    if hex_card == null or not hex_card.visible:
        return
    var viewport := get_viewport()
    if viewport != null and viewport.gui_get_hovered_control() != null:
        hex_card.visible = false

## MapView.tile_hovered lands here — the hex card (`HexCard`, rows from `HexCardRows`). The hovered hex
## is not recorded here: an armed pick's banner reads it through `notify_hex_hovered` →
## `TargetingController.note_hover`.
func show_tooltip(info: Dictionary) -> void:
    if hex_card == null:
        return
    if info.is_empty():
        hex_card.visible = false
        return
    # Never show over interactive HUD controls (see _suppress_tooltip_over_ui).
    var hover_viewport := get_viewport()
    if hover_viewport != null and hover_viewport.gui_get_hovered_control() != null:
        hex_card.visible = false
        return
    hex_card.show_model(HexCardRows.build(info, _band_labor))
    var hex_rect: Rect2 = info.get(HudHexCardVocab.INFO_HEX_RECT, Rect2())
    if hex_rect.size == Vector2.ZERO:
        var mouse := hover_viewport.get_mouse_position()
        hex_rect = Rect2(mouse, Vector2.ZERO)
    hex_card.place(hex_rect, hover_viewport.get_visible_rect().size,
        info.get(HudHexCardVocab.INFO_AVOID_RECT, Rect2()))

## What the hex card says, for harnesses that read it in place of the old tooltip's one Label.
func hex_card_text() -> String:
    return hex_card.text_dump() if hex_card != null else ""

## What the HUD has selected, read-only. The playtest report (issue #1102) records it; nothing else
## reaches past the HUD for it.
func selection_state() -> HudSelectionState:
    return _selection

## The roster state `ConnectionsRoster.subject_label` reads, handed to the map so a remembered band's
## ghost names itself by the Peoples tab's own rule. `Main` pushes it once at wiring.
func band_labor_state() -> HudBandLaborState:
    return _band_labor

## Returns the minimap container for embedding the minimap panel.
## Returns null if container not found.
func get_minimap_container() -> Control:
    return minimap_container

