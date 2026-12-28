class_name SubjectDrawerController
extends RefCounted

## The selection card's DRAWER RENDER DISPATCH (HUD decomposition Phase 2c-3, docs/plan_hud_decomposition.md):
## the last piece of the selection card to leave `Hud.gd`, after `SelectionCardController` took the
## identity/list half and `DrawerComposeController` took the compose half. It owns the one-drawer
## dispatch (`render_subject_drawer` → land vs occupant), the land-drawer content producer
## (`_tile_terrain_lines` + its `_forage_stock_lines` / `_graze_stock_lines` / `_stock_value` leaves — the
## two webs' rows are one rule rendered twice), the occupant/expedition/band-move `%AllocationPanel`
## branches, and the height-capping fit path.
##
## Built on the LegendController / SelectionCardController / DrawerComposeController / BandPanelController
## idiom: `HudLayer` holds one as `_drawer`, hands it the shared `RefCounted` state models BY REFERENCE
## (the SAME `HudSelectionState` / `HudBandLaborState` instances) and the sibling controllers it dispatches
## into, keeps the reflectively-reached coordinator core (`_render_selection_panel`) and the two-host
## disclosure fan-out (`_refresh_disclosure_hosts`) on the HUD node calling IN, and connects the two fit
## signals + `_refit_left_dock` to this controller's `fit_subject_drawer`.
##
## THE BAND VERBS ARE THE BAND PANEL'S (issue #529). A selected player band's drawer offers the verb
## row built from `HudComposeVocab.BAND_VERBS` — the list the Band panel's action bar registers — with
## the panel controller's own `verb_enabled` predicate and `dispatch_verb`, so the two surfaces cannot
## offer different verbs or gate one differently. A pending verb's SHEET is mounted here too, in the
## drawer of the band it is for, under that band's verb row (`_mount_verb_form`). A selected EXPEDITION keeps its own Move,
## which is the typed `TargetingController.begin_move_band`. The is-this-mine test needs no
## collaborator at all: `HudConst.is_player_unit` is a `class_name` static, called directly.
##
## THE FIT PATH IS THE HIGH-RISK PIECE. `fit_subject_drawer` does `await _host.get_tree().process_frame`
## — a `RefCounted` has no `get_tree()`, so the frame wait is threaded through the injected HOST node
## (the HUD CanvasLayer). A mis-threaded host or a dropped signal reconnection sizes/scrolls the drawer
## wrong while it still RENDERS, so the failure is silent; the fit path and its two signal reconnections
## (`subject_body.minimum_size_changed` and `viewport.size_changed.bind(true)` — the force-past-the-gate
## flag) are wired in HudLayer's `_ready` exactly as before, only repointed here.
##
## Word tables, formats and thresholds live in the topic vocab modules (`HudConst` / the matching
## `Hud*Vocab`) and the shared `DetailFormat` layer, read as `Module.X` — this file reaches for
## `HudConst` / `HudSelectionVocab` / `HudWorkVocab` / `HudExpeditionVocab` / `HudFloraVocab` /
## `DetailFormat` — so a phrase is still typed in exactly one place.

# --- Collaborators handed in by HudLayer (the SAME instances it holds) ---
var _selection: HudSelectionState = null
var _band_labor: HudBandLaborState = null
## ⛔ **THE PER-WORLD READOUTS, HELD FOR ONE FIELD: THE ROUTE RUNG CATALOG.** The road block's `Upkeep`
## row states a shortfall in HANDS, which needs the branch's published bare work rate — and that rate
## rides the catalog (`LadderRungState.buildWorkPerWorkerTurn`), the wire's only home for a number that
## is the same for every road in the world. It is resolved HERE and handed to the composer, exactly as
## the keeper's name is: `HudRouteVocab` is a vocabulary leaf that holds no catalog, and joining
## road→catalog inside it would give it one.
var _topbar: FactionReadouts = null
# Roster/emptiness reads (`tile_contents_unseen`) + the vitals row's `selected_terrain_label`.
var _selectioncard: SelectionCardController = null
# The compose half's herd drawer-action fill (`build_herd_drawer_actions`), the land card's doors
# (`open_door` / `open_door_meta` / the gates and standing facts) 
# and the per-snapshot sheet refresh (`refresh_compose_sheet`).
var _drawercompose: DrawerComposeController = null
# The band/city panel: the player-band fork (`has_panel` / `render_band`), the flat host's three zone
# builders, and the parties recall confirm.
var _bandpanel: BandPanelController = null
# The stateful band/party detail-line producer behind the occupant drawer (`unit_summary_lines`).
var _banddetail: BandDetailLines = null
# The HUD CanvasLayer — a `RefCounted` has no `get_tree()`, so the fit's frame wait goes through it.
var _host: Node = null

# --- The command-targeting cluster (see the class header) ---
# The expedition panel's Move button `.connect()`s straight to `_targeting.begin_move_band`.
var _targeting: TargetingController = null

# --- Scene nodes (handed in by HudLayer; they keep their `@onready` there — a `%Name` node loses
#     `unique_name_in_owner` if reparented, so the nodes stay put and the controller only writes them) ---
var _tile_detail: RichTextLabel = null
var _occupant_detail: RichTextLabel = null
var _allocation_panel: VBoxContainer = null
var _herd_assign_controls: VBoxContainer = null
var _subject_body: VBoxContainer = null
var _subject_scroll: ScrollContainer = null
# The fit ceiling — read only, the room the drawer may claim in the dock beneath the card.
var _left_dock_scroll: ScrollContainer = null

# --- Owned state (moved off HudLayer, all drawer-only) ---
# One drawer fit in flight at a time — see `fit_subject_drawer`.
var _enemy_card: EnemyArmyCard = null
var _force_card: ForceCard = null
var _camp_story: CampStoryController = null
var _subject_fit_pending: bool = false
# A request that arrived while a fit was in flight, and whether any of them FORCED — folded into the
# in-flight pass's measurement, its force kept.
var _subject_fit_requested: bool = false
var _subject_fit_force_requested: bool = false
# The last land-drawer BBCode STRING (skips a same-markup BBCode reparse) and the last-applied
# drawer content height (skips a same-height reflow).
#
# **IT CACHES THE MARKUP, NOT THE LINES, AND THE DIFFERENCE IS A REAL STALENESS BUG.** A rung row's
# HOVER rides the BBCode as `[hint=…]` and is registered from the SOURCE's shortfall, which can move
# while every rendered line stands still: a patch mid-Sow states its Field row as a countdown and its
# tended row as a bare badge whether or not the keeping is short, so a line diff skipped the reassign
# and the row kept the previous render's tooltip (or none). Composing the markup costs a string build
# per render; what the diff is protecting against is the `.text` REPARSE and the
# `minimum_size_changed` that follows it, which is the expensive half.
var _tile_detail_lines_cache: String = ""
# The last land render's lines + context, held so a hover / selection change re-renders the markup alone.
var _land_lines: Array[String] = []
var _land_ctx: DetailFormat.Context = null
# The door under the pointer, a clear queued by a hover-ended, and whether the markup is being written
# (the label fires a hover-ended of its own on a text reset).
var _hovered_door: String = ""
var _pending_hover_clear: String = ""
var _writing_markup: bool = false
var _markup_writes: int = 0
## The padded three-column table overflowed the label, so this card's marks ride inline (see `_apply_land_markup`).
var _marks_inline: bool = false
## The label width and tile the inline choice was made at: it stands for a same-width, same-tile restate (every turn)
## and is re-decided when the tile changes or the width moves by more than a scrollbar.
var _marks_inline_width: float = 0.0
var _marks_inline_tile: String = ""
## Bumped by every markup write, so `_verify_mark_column` can tell a reading of a stale layout from a settled one.
var _markup_serial: int = 0
## The label width the markup was last laid out for (see `_layout_width`); 0 until a card is rendered.
var _laid_out_width: float = 0.0
## True while `_apply_land_markup` runs: the label's own `resized` and hover signals must not re-enter it.
var _applying_land_markup: bool = false
var _mark_check_pending: bool = false
## Content wider than the label by less than this is sub-pixel layout noise, not a clipped column.
const FILL_OVERFLOW_TOLERANCE := 0.5
## How far short of the label's right edge the mark column may end, and the measured error below which no correction is made.
const DIGITS_PATTERN := "[0-9]"
## How many no-break spaces are laid out to read one's width (a single one is lost to the pixel grid).
const PAD_PROBE_COUNT := 40
## The land card's row groups, in display order (`_regroup_land_lines`): the door block, then the facts.
const LAND_GROUP_DEPOSIT := 0
const LAND_GROUP_ROAD := 1
const LAND_GROUP_BRANCH := 2
const LAND_GROUP_FOOD := 3
const LAND_GROUP_GRAZE := 4
const LAND_GROUP_FACTS := 5
const TABLE_OPEN := "[table=3]"
const TABLE_CLOSE := "[/table]"
const FLUSH_MARGIN_PX := 1.0
const FLUSH_TOLERANCE_PX := 0.5
## The largest pad correction trusted: the estimate is a few pixels off, never dozens (a bigger gap is a wrapping table).
const FLUSH_MAX_CORRECTION_PX := 40.0
## The scratch label sits this far off to the left, out of the way of the card.
const FLUSH_OFFSCREEN_PX := 4000.0
var _measure: RichTextLabel = null
var _subject_fit_last_height: float = NAN

## The sighted-army card's `Attack`: the HUD opens the order of battle in attack mode for this army.
signal army_attack_requested(enemy_unit: int)

func _init(selection: HudSelectionState, band_labor: HudBandLaborState,
        selectioncard: SelectionCardController, drawercompose: DrawerComposeController,
        bandpanel: BandPanelController, banddetail: BandDetailLines, host: Node,
        tile_detail: RichTextLabel, occupant_detail: RichTextLabel, allocation_panel: VBoxContainer,
        herd_assign_controls: VBoxContainer,
        subject_body: VBoxContainer, subject_scroll: ScrollContainer, left_dock_scroll: ScrollContainer,
        targeting: TargetingController, topbar: FactionReadouts) -> void:
    _selection = selection
    _band_labor = band_labor
    _topbar = topbar
    _selectioncard = selectioncard
    _drawercompose = drawercompose
    _bandpanel = bandpanel
    _banddetail = banddetail
    _host = host
    _tile_detail = tile_detail
    _occupant_detail = occupant_detail
    _allocation_panel = allocation_panel
    _herd_assign_controls = herd_assign_controls
    _subject_body = subject_body
    _subject_scroll = subject_scroll
    _left_dock_scroll = left_dock_scroll
    _targeting = targeting
    _wire_doors()

# ---- The drawer render dispatch --------------------------------------------------------------

## The single drawer, filled by whichever subject row is lit. Exactly one of the three content
## paths is visible at a time — that is what bounds the card's height.
##
## **`from_selection` SAYS WHETHER THE PLAYER JUST PICKED THIS OCCUPANT**, and it is the whole of what
## the band branch below uses to tell a SELECTION from a RESTATE. Only `Hud.show_unit_selection`'s
## render passes `true`; every re-render for a reason other than the player's pick — a disclosure
## caret flipping its hosts, the per-snapshot `reapply_selection`, a pending-edit restate — takes the
## default, because the faction page must survive all three.
func render_subject_drawer(from_selection: bool = false) -> void:
    # The pending verb's sheet comes off its host FIRST, synchronously — every branch below clears or
    # hides `%AllocationPanel`, and the sheet may hold a focused cargo field (see
    # `BandPanelController.detach_verb_form`).
    _bandpanel.detach_verb_form()
    if _enemy_card != null and is_instance_valid(_enemy_card):
        _enemy_card.visible = false
        _enemy_card.actions.visible = false
    if _force_card != null and is_instance_valid(_force_card):
        _force_card.visible = false
        _force_card.actions.visible = false
    # A lit battle row keeps the land card in the drawer: the battle itself is its own panel.
    if _selection.subject() == HudSelectionState.SUBJECT_LAND or _selection.subject() == HudSelectionState.SUBJECT_BATTLE:
        _render_land_drawer()
    elif _selection.subject() == HudSelectionState.SUBJECT_ARMY:
        _render_army_drawer()
    else:
        _render_occupant_drawer(from_selection)
    _mount_verb_form()
    # An OPEN compose sheet re-renders IN PLACE against the fresh subject. This is the SNAPSHOT path
    # (`reapply_selection` → here, every turn), and it must NOT close the sheet — closing would make
    # it unusable under autoplay (§15). A SELECTION change has already closed the sheet by the time it
    # reaches here, so this is a no-op there.
    _drawercompose.refresh_compose_sheet()
    fit_subject_drawer()

## **A FORECAST ANSWER LANDED — redraw only if it is about the party this drawer is showing.**
##
## A query triggers no snapshot, so `ForecastQuery.answered` is the only thing that can tell the
## occupant drawer its `Collapse:` row has an answer. It is deliberately SUBJECT-SCOPED rather than an
## unconditional `render_subject_drawer()`: the same signal fires on every reply to a compose sheet's
## stepper, and rebuilding this drawer (which re-runs the height fit) on each of those would reflow the
## card under a player who is composing something else entirely.
##
## The subject is recomposed from the shown party the same way the ask composes it, so a renamed or
## re-targeted party simply does not match and nothing is redrawn.
func on_forecast_answered(subject: String) -> void:
    var unit := _selection.unit()
    if unit.is_empty() or not bool(unit.get("is_expedition", false)):
        return
    if String(unit.get("expedition_mission", "")) != HudExpeditionVocab.EXPEDITION_MISSION_DENY:
        return
    var shown := ForecastQuery.subject_of(ForecastQuery.KIND_DENIAL_RAID,
        int(unit.get("band_id", HudConst.NO_BAND_ID)),
        String(unit.get("expedition_target_herd", "")).strip_edges())
    if shown == subject:
        render_subject_drawer()

## **THE SIGHTED-ARMY CARD** -- read-only: the `EnemyArmyCard` scouting report, with `Attack` while it is in sight. The button asks the HUD (`army_attack_requested`) to open attack mode;
## this controller holds neither the order of battle nor the picker.
func _render_army_drawer() -> void:
    if _occupant_detail == null:
        return
    if _tile_detail != null:
        _tile_detail.visible = false
    if _herd_assign_controls != null:
        _herd_assign_controls.visible = false
    var army := _selection.army()
    _occupant_detail.visible = true
    if String(army.get("side", "")) == HudArmyVocab.SIDE_OWN:
        # MY army: a short card, no Attack.
        _occupant_detail.text = DetailFormat.detail_bbcode(HudArmyVocab.own_card_lines(army))
        if _allocation_panel != null:
            HudWidgets.clear_children(_allocation_panel)
            _allocation_panel.visible = false
        return
    # ANOTHER PEOPLE'S ARMY is the designed scouting-report card, not text rows.
    _occupant_detail.visible = false
    if _allocation_panel != null:
        HudWidgets.clear_children(_allocation_panel)
        _allocation_panel.visible = false
    var unit := int(army.get(HudArmyVocab.SIGHTED_UNIT_KEY, 0))
    var camp: Dictionary = _camp_story.camp_view(army) if _camp_story != null else {}
    var members: Array = army.get(SelectionCardController.FORCE_MEMBERS_KEY, [])
    if ArmyTree.is_force(members):
        # A hex holding several of their units: the force card, its Attack / Send recon acting on its largest unit.
        var lead: Dictionary = ArmyTree.force_target(members)
        unit = int(lead.get(HudArmyVocab.SIGHTED_UNIT_KEY, 0))
        camp = _force_camp(members, camp)
        var force := _ensure_force_card()
        force.render(members, _band_labor.current_turn(), camp, _recon_of(lead, unit))
        force.visible = true
        _subject_fit_last_height = -1.0
        return
    var card := _ensure_enemy_card()
    card.render(army, _band_labor.current_turn(), camp, _recon_of(army, unit))
    card.visible = true
    # The action row's height moves the room the body may take, and the body's own height may not have changed.
    _subject_fit_last_height = -1.0

## `{following, free}` for the recon buttons of the card on `army` (`unit` its id).
func _recon_of(army: Dictionary, unit: int) -> Dictionary:
    var following := false
    for party_variant in _band_labor.player_expeditions():
        if int((party_variant as Dictionary).get(HudExpeditionVocab.PARTY_FOLLOW_KEY, 0)) == unit and unit != 0:
            following = true
    return {EnemyArmyCard.RECON_FOLLOWING_KEY: following,
        EnemyArmyCard.RECON_FREE_KEY: _camp_story != null and _camp_story.recon_free(army)}

## The camp a force closes on: the first of its units that names one (they march together), else `camp`.
func _force_camp(members: Array, camp: Dictionary) -> Dictionary:
    if _camp_story == null:
        return camp
    for member in members:
        var view: Dictionary = _camp_story.camp_view(member)
        if not view.is_empty():
            return view
    return camp

## The one force card, kept beside the enemy-army card in the drawer body.
func _ensure_force_card() -> ForceCard:
    if _force_card == null or not is_instance_valid(_force_card):
        _force_card = ForceCard.new()
        _force_card.attack_requested.connect(func(enemy: int) -> void: army_attack_requested.emit(enemy))
        _force_card.recon_requested.connect(func(enemy: int) -> void:
            var army := _selection.army()
            if _camp_story == null:
                return
            for member in army.get(SelectionCardController.FORCE_MEMBERS_KEY, []):
                if int((member as Dictionary).get(HudArmyVocab.SIGHTED_UNIT_KEY, 0)) == enemy:
                    _camp_story.send_recon(member))
        _force_card.recall_requested.connect(func(enemy: int) -> void:
            if _camp_story != null:
                _camp_story.recall_recon(enemy))
        _force_card.unit_requested.connect(func(unit: int) -> void: _selectioncard.open_force_unit(unit))
        _subject_body.add_child(_force_card)
        _subject_body.move_child(_force_card, _occupant_detail.get_index() + 1)
        var card_content := _subject_scroll.get_parent()
        card_content.add_child(_force_card.actions)
        card_content.move_child(_force_card.actions, _subject_scroll.get_index() + 1)
    return _force_card

## The one enemy-army card, built on first use and kept in the drawer body right under the occupant text.
func _ensure_enemy_card() -> EnemyArmyCard:
    if _enemy_card == null or not is_instance_valid(_enemy_card):
        _enemy_card = EnemyArmyCard.new()
        _enemy_card.attack_requested.connect(func(enemy: int) -> void: army_attack_requested.emit(enemy))
        _enemy_card.recon_requested.connect(func(enemy: int) -> void:
            var army := _selection.army()
            if _camp_story != null and int(army.get(HudArmyVocab.SIGHTED_UNIT_KEY, 0)) == enemy:
                _camp_story.send_recon(army))
        _enemy_card.recall_requested.connect(func(enemy: int) -> void:
            if _camp_story != null:
                _camp_story.recall_recon(enemy))
        _subject_body.add_child(_enemy_card)
        _subject_body.move_child(_enemy_card, _occupant_detail.get_index() + 1)
        # PINNED under the scrolling body (a sibling of the scroll, not inside it): Attack is never below the fold.
        var card_content := _subject_scroll.get_parent()
        card_content.add_child(_enemy_card.actions)
        card_content.move_child(_enemy_card.actions, _subject_scroll.get_index() + 1)
    return _enemy_card

## The camp story the enemy-army card asks for our camp's soldiers and for the recon verbs (injected by `Hud`).
func set_camp_story(camp_story: CampStoryController) -> void:
    _camp_story = camp_story

## The LAND drawer: the terrain rows + the "Assign foragers" compose block (the land's only action).
## On a hex the player cannot see it also carries the unknown-contents statement — see below.
func _render_land_drawer() -> void:
    if _tile_detail == null:
        return
    # Skip the `.text` reassignment (and its implicit BBCode reparse + `minimum_size_changed`) when
    # the terrain lines are identical to last render — the common per-snapshot restate of the same
    # hex, where only numbers on OTHER widgets moved.
    # **A CONTEXT, ON THE ONE SURFACE THAT HAS NO BAND BEHIND IT.** Every TINT this card's rows take is
    # still a pure function of the row's own value; what the context carries here is the rung rows'
    # HOVERS (`row_tooltips`), which is a fact about the SOURCE and needs no band.
    var ctx := DetailFormat.Context.new()
    var lines := _tile_terrain_lines(_selection.tile_info(), ctx)
    # HIDDEN WHEN IT HAS NO ROWS, which since the FoW copy pass is a state that actually occurs: an
    # UNEXPLORED hex produces none at all (nothing about that ground is knowable, and its one
    # sentence is the roster note below). A visible empty RichTextLabel is not free — it still takes
    # its line height and the drawer's separation, so it would read as a blank gap between the land
    # row and that note.
    _tile_detail.visible = not lines.is_empty()
    _land_lines = lines
    _land_ctx = ctx
    # ⛔ **THE SHAPE DECISION SURVIVES A RESTATE.** The lines recompose every snapshot; throwing the inline choice away
    # here made every End Turn render the three-column table, notice a frame later it overflowed, and re-render inline
    # (a different height, so the drawer re-fitted): the card visibly vanished and redrew. It is re-decided only on a
    # different tile (here) or a different width (`_apply_land_markup_guarded`).
    var tile_key := _land_tile_key()
    if tile_key != _marks_inline_tile:
        _marks_inline = false
        _marks_inline_tile = tile_key
        _laid_out_width = 0.0
    # A hovered door that this render no longer carries is not hovered.
    if not ctx.door_metas.values().has(_hovered_door):
        _hovered_door = ""
    _apply_land_markup()
    if _allocation_panel != null:
        _allocation_panel.visible = false
    if _herd_assign_controls != null:
        _herd_assign_controls.visible = false
    _mount_store_actions(_selection.tile_info())
    # FORCED when the terrain rows came back empty — see `_render_unknown_contents_note`. With no
    # rows, no compose block and no note, every child of the drawer is hidden and the land subject
    # renders as a blank capped area under the divider.
    _render_unknown_contents_note(lines.is_empty())

## ⛔ **THE LAND CARD'S DOORS** — the rows that open a sheet (`DetailFormat.Context.door_metas`).
##
## The producer (`_tile_terrain_lines`) says which lines are doors; this half renders them with the hover
## and selected washes, answers a click by opening the sheet (`DrawerComposeController.open_door`) and a
## hover by showing the row's sentence. The lines and context of the last render are held so a hover or a
## sheet opening/closing re-renders the MARKUP only -- no line is recomposed.
func _wire_doors() -> void:
    if _tile_detail != null:
        _tile_detail.meta_clicked.connect(_on_door_clicked)
        _tile_detail.meta_hover_started.connect(_on_door_hover_started)
        _tile_detail.meta_hover_ended.connect(_on_door_hover_ended)
        _tile_detail.resized.connect(_on_detail_resized)
    if _drawercompose != null:
        _drawercompose.door_selection_changed.connect(_on_door_selection_changed)

## Write the held lines through the renderer with the current hover and selected doors. The markup diff
## (`_tile_detail_lines_cache`) skips an identical string, and the `.text` reset it avoids is also the
## one that can make the label fire a hover-ended under a still cursor, which `_writing_markup` ignores.
func _apply_land_markup() -> void:
    if _tile_detail == null or _land_ctx == null or _applying_land_markup:
        return
    _applying_land_markup = true
    _apply_land_markup_guarded()
    _applying_land_markup = false

## ⛔ **THE WIDTH THE CARD IS LAID OUT FOR NEVER GROWS BY A SCROLLBAR.** The shape of the table depends on the width (the
## pad, a meter bar lifted out of the column), and its height on the shape, and the drawer shows a scrollbar by height: a
## card laid out for W that needs the bar becomes W minus the bar, and laid out for that it may not need it, so the width
## went back up, the layout back to the first, and the frame loop never ended. A label that grows by no more than a bar's
## breadth keeps the layout it has (a few px short of flush, stable); one that shrinks is always re-laid out.
func _layout_width() -> float:
    var width := _tile_detail.size.x
    var growth := width - _laid_out_width
    if _laid_out_width > 0.0 and growth > 0.0 and growth <= _scrollbar_width() + FILL_OVERFLOW_TOLERANCE:
        return _laid_out_width
    return width

func _apply_land_markup_guarded() -> void:
    # The wash spans the label (see `DetailFormat.Context.fill_width`), measured in the label's own font.
    _land_ctx.fill_width = _layout_width()
    _land_ctx.fill_font = _tile_detail.get_theme_font("normal_font")
    _land_ctx.fill_font_size = _tile_detail.get_theme_font_size("normal_font_size")
    _land_ctx.fill_h_separation = float(_tile_detail.get_theme_constant("table_h_separation"))
    # The canvas-STRETCH scale lives on the viewport's final transform, not the label's canvas transform (which is 1.0
    # whatever the window), so both are composed.
    _land_ctx.fill_scale = (_tile_detail.get_viewport().get_final_transform() \
        * _tile_detail.get_global_transform_with_canvas()).get_scale().x
    var measured_width := _land_ctx.fill_width
    _laid_out_width = measured_width
    # The decision was taken at one label width: a width that moved by more than the scrollbar's own (a dock resize,
    # not the bar appearing, which would flip the shape back and forth forever) is a new question.
    if _marks_inline and absf(measured_width - _marks_inline_width) > _scrollbar_width():
        _marks_inline = false
    if _marks_inline:
        _land_ctx.fill_width = 0.0
    _land_ctx.hovered_door = _hovered_door
    _land_ctx.selected_door = _drawercompose.open_door_meta()
    _land_ctx.door_tooltips.clear()
    _write_land_markup(_flush_markup())
    # ⛔ **THE MARK COLUMN IS CHECKED AFTER THE RENDER**, one frame later (see `_verify_mark_column`).
    if _land_ctx.fill_width > 0.0 and not _marks_inline:
        _verify_mark_column()
    # The context keeps the label's width either way: `_on_detail_resized` compares against it.
    _land_ctx.fill_width = measured_width
    # **THE REMEDY IS THE ROW'S HOVER** -- `DetailFormat.wire_row_hovers` shows each registered sentence
    # over its own row only. Written on EVERY render rather than inside the markup diff: it is one string
    # assignment, and the shortfall it answers to can move while every rendered line stands still.
    DetailFormat.wire_row_hovers(_tile_detail, _land_ctx)
    # (it clears the tooltip, so a door still under the cursor gets its sentence back)
    if _hovered_door != "":
        _tile_detail.tooltip_text = String(_land_ctx.door_tooltips.get(_hovered_door, ""))

## ⛔ **THE PILLS END FLUSH WITH THE LABEL, BECAUSE THE PAD IS MEASURED, NOT ESTIMATED.** The pad that pushes the mark
## column to the right edge is computed from glyph advances, which the label's hinting makes wrong by a few pixels in a
## scale-dependent direction (9-19px short at one stretch, wrapping a value at another). So the markup is laid out once in
## an unseen scratch label (no wrap, same fonts), its true table width is read, and the difference to the label's width
## (less `FLUSH_MARGIN_PX`) is folded into the pad (`Context.fill_correction`) before the markup is written. One write,
## no extra frame. A table that cannot fit even unpadded is the inline fallback, decided here at once.
func _flush_markup() -> String:
    _land_ctx.fill_correction = 0.0
    _land_ctx.measure_width = _measure_run
    _land_ctx.pad_unit = _measure_run("\u00a0".repeat(PAD_PROBE_COUNT)) / float(PAD_PROBE_COUNT)
    _land_ctx.fine_pad_unit = _measure_run("[font_size=%d]%s[/font_size]" % [HudDisclosureVocab.DOOR_FINE_PAD_FONT_SIZE,
        "\u00a0".repeat(PAD_PROBE_COUNT)]) / float(PAD_PROBE_COUNT)
    var markup := DetailFormat.detail_bbcode(_land_lines, _land_ctx)
    if _land_ctx.fill_width <= 0.0:
        return markup
    var scratch := _measure_label()
    if scratch == null:
        return markup
    var target := _land_ctx.fill_width - FLUSH_MARGIN_PX
    var width := _tables_width(scratch, markup)
    scratch.text = ""
    # A width of 0 is a scratch label that has not laid the markup out: nothing was measured, so nothing is corrected.
    # A width far from the target is a table the real label WRAPS (it shrinks cells; the unwrapped scratch cannot), which
    # no pad correction describes, so the estimate stands and `_verify_mark_column` still has the last word.
    if width <= 0.0 or absf(width - target) <= FLUSH_TOLERANCE_PX or absf(width - target) > FLUSH_MAX_CORRECTION_PX:
        return markup
    _land_ctx.fill_correction = target - width
    return DetailFormat.detail_bbcode(_land_lines, _land_ctx)

## How wide `run` draws on one line, in the scratch label (0 when it cannot be laid out).
func _measure_run(run: String) -> float:
    var scratch := _measure_label()
    if scratch == null:
        return 0.0
    scratch.text = run
    var width := float(scratch.get_content_width())
    scratch.text = ""
    return width

## The widest padded (three-column) TABLE in `markup`, laid out unwrapped in `scratch`. A table lifted out for its meter bar is wider than the room by definition and says nothing about where the pills end. Only tables are measured: a prose line is not a column and
## the real label wraps it, while the unwrapped scratch would report it at full length.
func _tables_width(scratch: RichTextLabel, markup: String) -> float:
    var widest := 0.0
    var at := markup.find(TABLE_OPEN)
    while at >= 0:
        var end := markup.find(TABLE_CLOSE, at)
        if end < 0:
            break
        end += TABLE_CLOSE.length()
        # Only a table that carries a door mark says where the marks end: a bar-only table (the facts under the rule)
        # has no mark column, and a wide one is no measure of it.
        if not markup.substr(at, end - at).contains(DoorChipArt.PATH_PREFIX):
            at = markup.find(TABLE_OPEN, end)
            continue
        scratch.text = markup.substr(at, end - at)
        var width := float(scratch.get_content_width())
        if width <= 0.0:
            return 0.0
        widest = maxf(widest, width)
        at = markup.find(TABLE_OPEN, end)
    return widest

## The scratch label `_flush_markup` measures with: invisible, unwrapped, sized to its content, wearing the real label's fonts.
func _measure_label() -> RichTextLabel:
    if _tile_detail == null:
        return null
    if _measure != null and is_instance_valid(_measure):
        return _measure
    _measure = RichTextLabel.new()
    _measure.bbcode_enabled = true
    _measure.fit_content = true
    _measure.autowrap_mode = TextServer.AUTOWRAP_OFF
    _measure.scroll_active = false
    _measure.modulate.a = 0.0
    _measure.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _measure.position = Vector2(-FLUSH_OFFSCREEN_PX, 0.0)
    _measure.add_theme_font_override("normal_font", _tile_detail.get_theme_font("normal_font"))
    _measure.add_theme_font_size_override("normal_font_size", _tile_detail.get_theme_font_size("normal_font_size"))
    _measure.add_theme_constant_override("table_h_separation", _tile_detail.get_theme_constant("table_h_separation"))
    _tile_detail.add_child(_measure)
    return _measure

## ⛔ **THE MARK COLUMN IS NEVER CLIPPED.** The padded three-column table is an estimate with a minimum width of its
## own, so the label's laid-out content width is the truth: a table wider than the label clips its last column, which
## is the crew count. The label only lays out at its new width after the frame's resort (read at once it answers the
## PREVIOUS width and misreports an overflow), so the reading is taken a frame later. On a real overflow the card
## re-renders ONCE with each mark inline after its value (a two-column table, which wraps instead of clipping). The
## choice holds until the lines are next recomposed (`_render_land_drawer`), NOT per width: the two shapes differ in
## height, so a card toggling with the scrollbar's presence would flip between them forever.
func _verify_mark_column() -> void:
    if _mark_check_pending or _host == null:
        return
    _mark_check_pending = true
    # A reading is only the truth of a settled layout: a markup written (a resize re-render when the scrollbar
    # appears) while this waits restarts the wait, so the content is never read against a label of another width.
    var serial := -1
    while serial != _markup_serial:
        serial = _markup_serial
        await _host.get_tree().process_frame
        await RenderingServer.frame_pre_draw
    _mark_check_pending = false
    if _tile_detail == null or _land_ctx == null or _marks_inline or _land_ctx.fill_width <= 0.0:
        return
    var content := _tile_detail.get_content_width()
    # Content 0 is a label that has not laid out yet (hidden, or one pixel wide mid-reflow), not an overflow.
    if content > 0 and content - _tile_detail.size.x > FILL_OVERFLOW_TOLERANCE:
        _marks_inline = true
        _marks_inline_width = _tile_detail.size.x
        _apply_land_markup()

## The land label's font and size, which the drawn bars are sized to (`null` / 0 before the label exists: the default).
func _row_font() -> Font:
    return _tile_detail.get_theme_font("normal_font") if _tile_detail != null else null

func _row_font_size() -> int:
    return _tile_detail.get_theme_font_size("normal_font_size") if _tile_detail != null else 0

## The tile the land card shows, for keying the shape decision.
func _land_tile_key() -> String:
    var info := _selection.tile_info()
    # The tile and the SHAPE of its rows: numbers change every turn and must not re-decide the column, a row that
    # appears or reads differently must.
    var digits := RegEx.create_from_string(DIGITS_PATTERN)
    return "%s,%s:%d" % [str(info.get("x", "")), str(info.get("y", "")),
        digits.sub("\n".join(_land_lines), "", true).hash()]

## The width a vertical scrollbar takes from the label when the drawer starts to scroll.
func _scrollbar_width() -> float:
    return _subject_scroll.get_v_scroll_bar().get_combined_minimum_size().x if _subject_scroll != null else 0.0

func _write_land_markup(markup: String) -> void:
    if markup == _tile_detail_lines_cache:
        return
    _writing_markup = true
    _markup_writes += 1
    _markup_serial += 1
    _tile_detail.text = markup
    _writing_markup = false
    _tile_detail_lines_cache = markup

## The label's width settles after the first render (and moves with the dock), and the wash spans it.
func _on_detail_resized() -> void:
    if _land_ctx != null and not is_equal_approx(_layout_width(), _land_ctx.fill_width) \
            and _selection.subject() == HudSelectionState.SUBJECT_LAND:
        _apply_land_markup()

func _on_door_clicked(meta: Variant) -> void:
    var payload := String(meta)
    if not payload.begins_with(HudDisclosureVocab.DOOR_META_PREFIX):
        return
    _drawercompose.open_door(payload, _tile_detail)

func _on_door_hover_started(meta: Variant) -> void:
    var payload := String(meta)
    if not payload.begins_with(HudDisclosureVocab.DOOR_META_PREFIX) or _land_ctx == null:
        return
    # A started that follows an ended for the same door is the pair a text reset produces under a still
    # cursor: it cancels the pending clear and changes nothing.
    _pending_hover_clear = ""
    _tile_detail.tooltip_text = String(_land_ctx.door_tooltips.get(payload, ""))
    if payload != _hovered_door:
        _hovered_door = payload
        _apply_land_markup()

func _on_door_hover_ended(meta: Variant) -> void:
    var payload := String(meta)
    if not payload.begins_with(HudDisclosureVocab.DOOR_META_PREFIX) or _writing_markup:
        return
    _tile_detail.tooltip_text = ""
    _pending_hover_clear = payload
    # Deferred, so an ended -> started pair for one meta costs no re-render at all.
    _clear_hover_if_still_ended.call_deferred(payload)

func _clear_hover_if_still_ended(payload: String) -> void:
    if _pending_hover_clear != payload:
        return
    _pending_hover_clear = ""
    if _hovered_door == payload:
        _hovered_door = ""
        _apply_land_markup()

## A land sheet opened or closed: the selected wash follows. Only the land card carries doors.
func _on_door_selection_changed() -> void:
    # A lit battle row keeps the land card in the drawer: the battle itself is its own panel.
    if _selection.subject() == HudSelectionState.SUBJECT_LAND or _selection.subject() == HudSelectionState.SUBJECT_BATTLE:
        _apply_land_markup()

## How many times the land markup was actually rewritten (the harness asserts a repeated ended -> started
## costs at most one).
func land_markup_writes() -> int:
    return _markup_writes

## An EMPTY occupant list is a claim of emptiness the client cannot back up, so on a hex the player
## cannot see the list carries the land row and nothing else, and the drawer says so out loud. This
## is the whole point of the fog gate — silence would read as "nothing here".
##
## TWO INVARIANTS MEET HERE, AND `force` IS WHAT SATISFIES BOTH: the card never states the same
## unseen-contents sentence twice, AND the LAND drawer on an unseen hex is never empty.
##
## Skipped when the list DOES carry occupant rows, because there the sentence is already said: that
## only happens for your own party on an unseen hex, and `_rebuild_subject_list` appends
## `OCCUPANTS_UNSEEN_OTHERS_HINT` to the list in exactly that case.
##
## **THE HEX'S OWN CUTTERS ON ONE WORKING, summed across every player band** (issue #650) — the
## deposit twin of `SelectionCardController._forage_workers_on_tile`, and band-independent for that
## function's own reason: this card's subject is the GROUND, so its rows state what the faction has
## on this seam rather than what the band the player happens to have picked has. That is what makes
## the row the MINIMAL level of the pair Ray asked for; the band-specific level is the Work board's
## workings roster, whose value cell takes the panel band's own `cutters`.
##
## ⛔ **THE PENDING-AWARE READ, unlike the land row's.** `effective_extract_workers` overlays a
## commit this client has sent and the sim has not answered yet, and a working is the one source
## whose card is the surface the player lands back on the instant the compose sheet closes: reading
## the wire alone would leave the row saying `⚒0` about the crew they just committed until the turn
## resolved — the very silence this clause exists to end.
##
## `CUTTERS_UNSTATED` where there is no band model at all (the map-hover path builds its own text and
## the harnesses read the lines directly), which the composer answers with no clause rather than with
## a crew of nobody.
func _cutters_on_working(deposit: Dictionary) -> int:
    if _band_labor == null:
        return HudDepositVocab.CUTTERS_UNSTATED
    var tile := HudDepositVocab.tile_of(deposit)
    var material := HudDepositVocab.material_of(deposit)
    if tile.x < 0 or material == "":
        return HudDepositVocab.CUTTERS_UNSTATED
    var bands: Array = _band_labor.player_bands() if not _band_labor.player_bands().is_empty() \
        else [_band_labor.player_band()]
    var total := 0
    for band_variant in bands:
        if band_variant is Dictionary and not (band_variant as Dictionary).is_empty():
            total += _band_labor.effective_extract_workers(
                band_variant as Dictionary, tile.x, tile.y, material)
    return total

## **UNLESS `force`, which `_render_land_drawer` passes when the drawer produced NO terrain rows.**
## An UNEXPLORED hex produces none at all, and it routinely carries roster rows — the sim excludes
## expeditions from fog reveal, so your own party stands on unexplored ground as a matter of course.
## Suppressing the note there hid the last visible child of the drawer and left a blank gap where the
## land's whole content should be, so with nothing else to render the note renders regardless of the
## roster; the hint on the list above is a different sentence about the OTHER occupants.
func _render_unknown_contents_note(force: bool) -> void:
    if _occupant_detail == null:
        return
    var unseen := _selectioncard.tile_contents_unseen(_selection.tile_info())
    var roster_empty := _selection.roster_units().is_empty() and _selection.roster_herds().is_empty()
    if not unseen or not (roster_empty or force):
        _occupant_detail.visible = false
        _occupant_detail.text = ""
        return
    _occupant_detail.visible = true
    var message := HudConst.OCCUPANTS_UNKNOWN_UNEXPLORED \
        if String(_selection.tile_info().get("visibility_state", "")) == HudConst.VISIBILITY_UNEXPLORED \
        else HudConst.OCCUPANTS_UNKNOWN_REMEMBERED
    _occupant_detail.text = DetailFormat.detail_bbcode([message])

## Cap the drawer against the room left in the dock beneath the card, so a crowded hex scrolls
## INSIDE the drawer rather than dragging the whole dock.
##
## WAITS A WHOLE FRAME, not just `call_deferred`, and that is load-bearing. The drawer's content
## height is a function of its WIDTH — the detail label wraps, and the card's width is itself set by
## whichever compose block is showing — so a measurement taken before the new subject has been laid
## out reports the PREVIOUS subject's wrapping. On a card that just got narrower that under-reports
## the height and the drawer caps short with a scrollbar over content that would have fit. A
## deferred call is flushed inside the same frame and is not enough; one `process_frame` is.
## Coalesced, so the render + the body's own `minimum_size_changed` collapse into one fit. The frame
## wait is threaded through the injected HOST — a `RefCounted` has no `get_tree()`.
##
## ⛔ **IT MEASURES ONLY A SETTLED BODY, AND IT NEVER DROPS A REQUEST.** Reported from play: stepping the
## Split sheet's workers 4 → 5 grew the tile card a band of nothing under its last line. The
## mechanism: an OS click lands in the frame's INPUT step, so the sheet rebuild it triggers adds fresh
## wrapping Labels that have no width until the END-of-frame container sort — and this fit, resuming
## on that same frame's `process_frame`, measured them one word per line (a body of ~1600px against a
## real 574) and sized the drawer to it, capped only by the dock's room. The settle that followed was a
## second request arriving while a fit was in flight, which this function used to DROP — so whether
## the card ever came back depended on frame timing. Now (a) the body's height is read at that
## frame's `frame_pre_draw` — after the end-of-frame sort has given every fresh Label its width — and
## (b) a request arriving mid-fit is folded into that measurement, its `force` kept.
## `band_panel_preview._assert_drawer_fit_survives_an_unsettled_rebuild` stages the race exactly.
func fit_subject_drawer(force: bool = false) -> void:
    if _subject_scroll == null or _subject_body == null:
        return
    if _subject_fit_pending:
        _subject_fit_requested = true
        _subject_fit_force_requested = _subject_fit_force_requested or force
        return
    _subject_fit_pending = true
    _subject_fit_requested = false
    await _host.get_tree().process_frame
    # **…AND THEN FOR THAT FRAME'S CONTAINER SORT.** `process_frame` fires BEFORE the end-of-frame flush
    # of deferred calls, so a rebuild made in this frame's input step still has unsized wrapping Labels
    # here; `frame_pre_draw` fires AFTER the flush, so every Label added this frame has its width and
    # its real height.
    await RenderingServer.frame_pre_draw
    if _subject_scroll == null or _subject_body == null:
        _subject_fit_pending = false
        return
    _subject_fit_pending = false
    # Every request that arrived while this pass waited is answered by the measurement below, which is
    # taken after all of them — but a FORCED one (the dock's room moved) must not lose its force.
    force = force or _subject_fit_force_requested
    _subject_fit_requested = false
    _subject_fit_force_requested = false
    # Once the teardown/rebuild flash is gone, a same-structure restate settles to the SAME content
    # height, so the awaited resize (which reflows the drawer) is pure churn — skip it unless the
    # height actually moved, or a caller FORCES it because the dock ROOM changed (window resize, feed
    # toggle) while the content did not.
    var content_height := _subject_body.get_combined_minimum_size().y
    if not force and is_equal_approx(content_height, _subject_fit_last_height):
        return
    _subject_fit_last_height = content_height
    DockScrollFit.fit_height(
        _subject_scroll,
        content_height,
        _left_dock_scroll,
        HudSelectionVocab.SUBJECT_DRAWER_MIN_HEIGHT,
        HudSelectionVocab.SUBJECT_DRAWER_BOTTOM_MARGIN + _pinned_actions_height(),
    )

## The room the pinned enemy-card action row takes under the scroll (its height plus the card's row separation), 0 when
## it is hidden: the scroll's cap is the dock's room less this, so the row is never pushed out of the dock.
func _pinned_actions_height() -> float:
    var row: HBoxContainer = null
    if _enemy_card != null and is_instance_valid(_enemy_card) and _enemy_card.actions.visible:
        row = _enemy_card.actions
    elif _force_card != null and is_instance_valid(_force_card) and _force_card.actions.visible:
        row = _force_card.actions
    if row == null:
        return 0.0
    var card_content := _subject_scroll.get_parent() as Control
    return row.get_combined_minimum_size().y + float(card_content.get_theme_constant("separation"))

# ---- The land-drawer content producer -------------------------------------------------------

## The LAND DRAWER's rows: only what a CHIP CANNOT CARRY.
##
## The pinned chip strip above the list already states this tile's standing condition — Sight,
## Habitability, Climate, Tags, Site — so printing those as rows here restated the strip verbatim,
## and `Biome` restated the land ROW's own label (the "no restated identity" rule,
## docs/plan_tile_panel_layout.md §8). The chips REPLACE those rows; what is left is the numbers and
## the stocks, whose subject is the land: Height · the rivers · the two food webs' stocks and the
## basket that decomposes the human one · the committed crop and the two build meters.
##
## **AND NO FoW SENTENCE AT ALL.** This producer emits ROWS; each unseen state's one sentence is the
## roster's own unknown-contents note (`_render_unknown_contents_note`, rendered directly beneath
## this label), so a sentence here would be that sentence twice — see the two branch comments below.
##
## **THE TWO FOOD WEBS READ AS A PAIR, FORAGING THEN GRAZING, WITH NOTHING BETWEEN THEM.** Each is one
## row named for who eats it, carrying its stock and its ecology phase; the human layer's basket hangs
## indented beneath its row. They used to be four rows interleaved around the module row and the
## basket — the human layer split in half by the animal one, under names that inverted each other —
## and a playtest reader mistook one for the other three times. See `HudFloraVocab.FORAGING_KEY`.
##
## **THE `Forage:` MODULE ROW IS GONE.** `Riverine / Delta — River Garden` named a CATEGORY the player
## can neither choose nor change, and the basket beneath it says the same thing in the terms a decision
## is made in (which plants, what share, how much of each). Nothing replaced it; the module still
## drives the land row's glyph and the sim's yield.
##
## `_render_land_drawer` is the ONE caller (the map hover tooltip builds its own text in
## `show_tooltip`), so the trim is local to the drawer.


## Append the held road lines, registering each road's `Road` row as a door at its index in the FINAL
## lines (the local index plus where the block lands).
func _append_road_lines(lines: Array[String], road_lines: Array[String], road_doors: Dictionary,
        ctx: DetailFormat.Context, segs: Array) -> void:
    segs.append([lines.size(), lines.size() + road_lines.size(), LAND_GROUP_ROAD])
    if ctx != null:
        for local in road_doors:
            ctx.door_metas[lines.size() + int(local)] = String(road_doors[local])
    lines.append_array(road_lines)

## State a sentence on a row's hover, AFTER any sentence the row already registered (joined on a newline).
func _add_row_hover(ctx: DetailFormat.Context, row_key: String, sentence: String) -> void:
    if ctx == null or sentence == "":
        return
    var existing := String(ctx.row_tooltips.get(row_key, ""))
    ctx.row_tooltips[row_key] = sentence if existing == "" \
        else existing + HudSelectionVocab.DOOR_HOVER_SEPARATOR + sentence

## ⛔ **THE FORAGERS ON ONE HEX, summed across every player band, PENDING-AWARE** -- the forage twin of
## `_cutters_on_working`, for its reason: the row states the hex's staffing whichever band is picked, and
## the card is where the player lands back after the sheet closes.
func _crew_on_forage(tile_info: Dictionary) -> int:
    return _selectioncard.forage_site_crew(tile_info)

func _forage_hands(x: int, y: int) -> int:
    return _selectioncard.forage_hands(x, y)

func _forage_builders(tile_info: Dictionary) -> int:
    return _selectioncard.forage_builders(tile_info)

## **A DOOR ROW'S COUNT IS REFRESHED IN PLACE** when the bands or patches land under a card that is already
## showing: every `door_crews` entry that carries a `recount` Callable is re-read through it and the markup
## alone is rewritten (the markup diff skips an unchanged string), so the snapshot path pays a re-markup of
## the held lines and no recomposition. Called from `Hud.update_band_alerts` / `update_forage_patches`.
func refresh_land_crew() -> void:
    if _land_ctx == null or _tile_detail == null or not _tile_detail.visible:
        return
    var changed := false
    for index in _land_ctx.door_crews:
        var entry: Dictionary = _land_ctx.door_crews[index]
        if not entry.has("recount"):
            continue
        var crew := int((entry["recount"] as Callable).call())
        if crew != int(entry.get("crew", 0)):
            entry["crew"] = crew
            changed = true
        # The split in words rides the same refresh, so a stale `1 harvesting` never sits beside a fresh count.
        var words := String((entry["rewords"] as Callable).call())
        if words != String(entry.get("words", "")):
            var key := String(entry["hover_key"])
            _land_ctx.row_tooltips[key] = _swap_hover_words(
                String(_land_ctx.row_tooltips.get(key, "")), String(entry.get("words", "")), words)
            entry["words"] = words
            changed = true
    if changed:
        _apply_land_markup()

## `tip` with the old crew-split sentence swapped for the new one (added when there was none, dropped when there
## is none now); the rest of the hover is untouched.
func _swap_hover_words(tip: String, old_words: String, new_words: String) -> String:
    var sep := HudSelectionVocab.DOOR_HOVER_SEPARATOR
    if old_words != "" and tip.contains(old_words):
        if new_words != "":
            return tip.replace(old_words, new_words)
        return tip.replace(old_words + sep, "").replace(sep + old_words, "").replace(old_words, "")
    if new_words == "":
        return tip
    return new_words if tip == "" else tip + sep + new_words

func _forage_words(tile_info: Dictionary) -> String:
    return _selectioncard.forage_site_words(tile_info)

## The working's LIVE row (the HUD's `deposits` section) when it holds one, else the row the card rendered.
func _live_working(working: Dictionary) -> Dictionary:
    if _band_labor == null:
        return working
    var tile := HudDepositVocab.tile_of(working)
    var material := HudDepositVocab.material_of(working)
    for row_variant in _band_labor.deposits():
        if row_variant is Dictionary and HudDepositVocab.tile_of(row_variant) == tile \
                and HudDepositVocab.material_of(row_variant) == material:
            return row_variant
    return working

func _deposit_crew(working: Dictionary) -> int:
    var live := _live_working(working)
    var cutters := _cutters_on_working(live)
    if cutters == HudDepositVocab.CUTTERS_UNSTATED:
        return 0
    return HudWorkVocab.site_crew(cutters,
        SourceForecast.build_crew_staffed(live, SourceForecast.BARE_SOURCE_PREFIX))

func _deposit_words(working: Dictionary) -> String:
    var live := _live_working(working)
    return HudWorkVocab.site_crew_words(maxi(_cutters_on_working(live), 0),
        SourceForecast.build_crew_staffed(live, SourceForecast.BARE_SOURCE_PREFIX),
        HudDepositVocab.crew_noun(HudDepositVocab.branch_of(live)))

## **THE TILE-SOURCED BRANCHES' ROWS** (belief's monument, food stores' pit, ...). Nothing names a branch:
## each offered branch (`DrawerComposeController.tile_branch_models`) is stated by the row the catalog
## says (`HudTileVocab.readout_row_key`) -- the `Sacred site` row where the branch's site term is
## belief, else a row keyed by the branch's display name and valued by the rung the tile stands at. The
## crew rides `Context.door_crews` and is drawn as the workers mark plus its count. The row is the door to the crew sheet where the branch can be worked
## here; where the site term refuses it stays a readout and the refusal is its hover.
func _append_tile_branch_rows(lines: Array[String], tile_info: Dictionary,
        ctx: DetailFormat.Context, segs: Array) -> void:
    var models := _drawercompose.tile_branch_models(tile_info)
    var bands: Array = _band_labor.current_player_bands() if _band_labor != null else []
    var sacred := DetailFormat.sacred_ground_line(tile_info, bands)
    if sacred != "":
        var sacred_start := lines.size()
        _add_row_hover(ctx, DetailFormat.SACRED_GROUND_ROW, DetailFormat.sacred_ground_hover(tile_info, bands))
        var belief_model := _tile_model_for_row(models, DetailFormat.SACRED_GROUND_ROW)
        # The bar's filled blocks wear one shade per source, and the hover's last line states the stocks.
        var run := DetailFormat.sacred_ground_run(tile_info, _row_font(), _row_font_size())
        if ctx != null and run != "":
            ctx.value_runs[lines.size()] = run
        _append_tile_row(lines, ctx, sacred, belief_model)
        _add_row_hover(ctx, DetailFormat.SACRED_GROUND_ROW, DetailFormat.sacred_sources_sentence(tile_info))
        if not belief_model.is_empty() and bool(belief_model["door"]):
            segs.append([sacred_start, lines.size(), LAND_GROUP_BRANCH])
    for model in models:
        var row_key := String(model["row_key"])
        if row_key == DetailFormat.SACRED_GROUND_ROW:
            continue
        var branch_start := lines.size()
        var base_line := "%s: %s" % [row_key, String(model["rung_name"])]
        var store := _own_store_at(tile_info, String(model["branch"]))
        if not store.is_empty():
            # #711: the pit's contents and reach come from the ONE composer the Work tab line reads.
            base_line += HudWorkVocab.STORE_ROW_VALUE_JOINER + HudWorkVocab.stored_line(store["improvement"], true)
            if ctx != null and HudWorkVocab.stored_line_is_warn(store["improvement"]):
                ctx.warn_rows[row_key] = true
        _append_tile_row(lines, ctx, base_line, model)
        if not store.is_empty():
            _add_row_hover(ctx, row_key, HudWorkVocab.store_card_hover(store["improvement"],
                String(store["owner_name"]), float(store["shelf_life"])))
            _append_store_lines(lines, ctx, store)
        if bool(model["door"]):
            segs.append([branch_start, lines.size(), LAND_GROUP_BRANCH])

## **A STORE OF OUR OWN PEOPLE'S, ON THE CARD** (#1077): whose it is, what is in it, the room used (the row's own pair), whether it
## is open to any band in reach, and the falls-in line. The sim publishes a store's contents only for the viewer's own people, so a
## row that carries them IS ours; another people's store has no `store_capacity` and gets none of these lines.
func _append_store_lines(lines: Array[String], ctx: DetailFormat.Context, store: Dictionary) -> void:
    var improvement: Dictionary = store["improvement"]
    lines.append("%s: %s" % [HudWorkVocab.STORE_OWNER_ROW, String(store["keeper_name"])])
    var holds := HudWorkVocab.holds_text(improvement, _item_names)
    if holds != "":
        lines.append("%s: %s" % [HudWorkVocab.STORE_HOLDS_ROW, holds])
        _add_row_hover(ctx, HudWorkVocab.STORE_HOLDS_ROW, HudWorkVocab.STORE_HOVER_SEPARATOR.join(
            PackedStringArray(HudWorkVocab.stored_goods_lines(improvement, _item_names))))
    if bool(improvement.get("open_to_people", false)):
        lines.append(HudWorkVocab.STORE_OPEN_TRIBE_LINE if bool(improvement.get("has_owner_tribe", false)) \
            else HudWorkVocab.STORE_OPEN_LINE)
    var falls := HudWorkVocab.falls_in_text(improvement)
    if falls != "":
        lines.append(HudSelectionVocab.RUNG_HAZARD_GLYPH + " " + falls)

## The Supply controller: the Fetch and Goals buttons on a store's tile card open its sheets.
var _supply: SupplyController = null
func set_supply(controller: SupplyController) -> void:
    _supply = controller

## **THE STORE'S ACTIONS ON THE LAND CARD** (#1077, piece 2), mounted in the drawer's action host under the card. `Fetch` shows on a
## store the open band lists in its `open_stores` and that holds something it uses, and opens the Supply sheet on that store; `Goals`
## shows on a store of our tribe's and opens the tribe store sheet. A tile with both a pit and a storehouse names the store on each.
const STORE_ACTION_SEPARATION := 6
const STORE_ACTION_NAMED_FORMAT := "%s · %s"
func _mount_store_actions(tile_info: Dictionary) -> void:
    if _supply == null or _allocation_panel == null or _band_labor == null:
        return
    HudWidgets.clear_children(_allocation_panel)
    var x := int(tile_info.get("x", -1))
    var y := int(tile_info.get("y", -1))
    var stores: Array[Dictionary] = []
    for row_variant in _band_labor.tile_improvements():
        var row: Dictionary = row_variant
        if int(row.get("tile_x", -1)) == x and int(row.get("tile_y", -1)) == y \
                and float(row.get("store_capacity", 0.0)) > 0.0:
            stores.append(row)
    if stores.is_empty():
        return
    var band := _band_labor.panel_band()
    var actions := HBoxContainer.new()
    actions.add_theme_constant_override("separation", STORE_ACTION_SEPARATION)
    for store in stores:
        var branch := String(store.get("branch", ""))
        var kind := HudStorageVocab.store_kind_name(store)
        if not band.is_empty() and _supply.can_fetch(band, x, y, branch):
            var fetch := Button.new()
            fetch.text = HudStoresVocab.FETCH_BUTTON if stores.size() == 1 else STORE_ACTION_NAMED_FORMAT % [HudStoresVocab.FETCH_BUTTON, kind]
            fetch.tooltip_text = HudStoresVocab.FETCH_TIP
            fetch.focus_mode = Control.FOCUS_NONE
            HudStyle.apply_button(fetch, "primary")
            fetch.set_meta("store_fetch", branch)
            fetch.pressed.connect(func() -> void: _supply.open_fetch(band, x, y, branch))
            actions.add_child(fetch)
        if SupplyController.is_tribe_store(store):
            var goals := Button.new()
            goals.text = HudStoresVocab.STORE_SHEET_BUTTON if stores.size() == 1 else STORE_ACTION_NAMED_FORMAT % [HudStoresVocab.STORE_SHEET_BUTTON, kind]
            goals.tooltip_text = HudStoresVocab.STORE_SHEET_BUTTON_TIP
            goals.focus_mode = Control.FOCUS_NONE
            HudStyle.apply_button(goals, "ghost")
            goals.set_meta("store_goals", branch)
            goals.pressed.connect(func() -> void: _supply.open_store_sheet(x, y, branch))
            actions.add_child(goals)
    if actions.get_child_count() == 0:
        actions.queue_free()
        return
    HudWidgets.clear_children(_allocation_panel)
    _allocation_panel.add_child(actions)
    _allocation_panel.visible = true

## The roster's item names, for the card's goods.
var _item_names: Dictionary = {}
func set_item_display_names(names: Dictionary) -> void:
    _item_names = names

## The branch's published store on this tile when its contents are published to this player (`{}` otherwise):
## `{improvement, owner_name, keeper_name, shelf_life}`. `owner_name` is the owner BAND's roster name (`""` for a tribe's or nobody's
## store); `keeper_name` is the card's `Owner` value: the band, else the tribe, else `Nobody's`. `shelf_life` is
## `STORE_NO_SHELF_LIFE` unless the owner's `held_stores` row for the branch carries it.
func _own_store_at(tile_info: Dictionary, branch: String) -> Dictionary:
    if _band_labor == null:
        return {}
    var improvement := _band_labor.tile_improvement_at(
        int(tile_info.get("x", -1)), int(tile_info.get("y", -1)), branch)
    if improvement.is_empty() or HudWorkVocab.stored_line(improvement) == "":
        return {}
    # The wire has no `own` flag: a store's contents, owner and fall-in clock read zero for every other viewer, so a store
    # that shows any of them is ours. An ownerless store of ours is told by what it holds or who may use it.
    var owner_name := ""
    var shelf_life := HudWorkVocab.STORE_NO_SHELF_LIFE
    var keeper := HudWorkVocab.STORE_OWNER_NOBODY
    if bool(improvement.get("has_store_owner", false)):
        var owner_id := int(improvement.get("store_owner_band", HudConst.NO_BAND_ID))
        owner_name = _band_labor.band_label_for_id(owner_id)
        if owner_name == "":
            return {}
        keeper = owner_name
        var owner := _band_labor.player_band_by_band_id(owner_id)
        if not owner.is_empty():
            var held := HudStorageVocab.held_of(owner, branch)
            if held.has(HudStorageVocab.SHELF_LIFE_KEY):
                shelf_life = float(held[HudStorageVocab.SHELF_LIFE_KEY])
    elif bool(improvement.get("has_owner_tribe", false)):
        keeper = _tribe_name_of(int(improvement.get("owner_tribe", -1)), keeper)
    elif HudWorkVocab.stored_amount(improvement) <= 0 and not bool(improvement.get("open_to_people", false)) \
            and not HudWorkVocab.falls_in(improvement):
        return {}
    return {
        "improvement": improvement,
        "owner_name": owner_name,
        "keeper_name": keeper,
        "shelf_life": shelf_life,
    }

## A tribe's name, read off a member band of ours (`tribe_name`); `fallback` when none of ours carries it.
func _tribe_name_of(tribe_id: int, fallback: String) -> String:
    for band_variant in _band_labor.current_player_bands():
        var band: Dictionary = band_variant
        if int(band.get(HudTribeVocab.KEY_TRIBE_ID, HudTribeVocab.NO_TRIBE)) == tribe_id \
                and String(band.get(HudTribeVocab.KEY_TRIBE_NAME, "")) != "":
            return String(band.get(HudTribeVocab.KEY_TRIBE_NAME, ""))
    return fallback

func _tile_model_for_row(models: Array[Dictionary], row_key: String) -> Dictionary:
    for model in models:
        if String(model["row_key"]) == row_key:
            return model
    return {}

func _append_tile_row(lines: Array[String], ctx: DetailFormat.Context, base_line: String,
        model: Dictionary) -> void:
    var line := base_line
    if not model.is_empty():
        if ctx != null:
            if bool(model["door"]):
                ctx.door_metas[lines.size()] = HudDisclosureVocab.door_meta(
                    HudDisclosureVocab.DOOR_KIND_TILE, String(model["branch"]))
                ctx.door_crews[lines.size()] = {"crew": int(model["crew"]), "warn": false}
                _add_row_hover(ctx, String(model["row_key"]), String(model.get("crew_words", "")))
            else:
                var refusal: Dictionary = model["refusal"]
                _add_row_hover(ctx, String(model["row_key"]), HudTileVocab.refusal_hover(refusal))
                # A refused branch is a readout, but a crew standing on it is still a fact the card states.
                if int(model["crew"]) > 0:
                    ctx.door_crews[lines.size()] = {"crew": int(model["crew"]), "warn": false}
    lines.append(line)

## The box the basket rows' crop-role art is drawn in — the HOST LABEL's own resolved font size, so
## a mark is the size of the text it leads and tracks it if that size ever changes.
##
## **DERIVED, NEVER A CONSTANT** — the same rule the discoveries strip follows when it boxes a
## `WonderSprites` texture ("boxed to the label's derived `get_theme_font_size`, never a hardcoded
## pixel size"). `%TileDetail` sets no font-size override, so this reads the stock theme value;
## writing that number here instead would silently stop tracking the day one is added, and it is
## also the figure the art's own legibility was judged at.
##
## `0` when there is no label yet, which `FoodIcons.for_crop_role` reads as "text only" — the
## honest answer, since with no label there is no size to match and the emoji still renders.
func _role_icon_px() -> int:
    if _tile_detail == null:
        return 0
    return _tile_detail.get_theme_font_size("normal_font_size")


## `ctx` is an OUT-PARAMETER for the rung rows' HOVERS and nothing else — the `Context` the drawer is
## about to render these lines through, filled here because the producer that knows a rung is slipping
## is the one that wrote its row. A caller with no context (the harnesses, which read the LINES) passes
## none and gets exactly the lines it always did.
func _tile_terrain_lines(tile_info: Dictionary,
        ctx: DetailFormat.Context = null) -> Array[String]:
    var lines: Array[String] = []
    # `[start, end, group]` runs of `lines` that belong to the door block (see `_regroup_land_lines`); a line in none is a land fact.
    var segs: Array = []
    if tile_info.is_empty():
        lines.append("Hover or click a tile to inspect details.")
        return lines
    # Fog of War: never-seen tiles reveal nothing; remembered (Discovered) tiles
    # show only their last-known terrain, not current contents. See MapView
    # _apply_visibility_to_info, which redacts the hidden fields before this runs.
    #
    # NEITHER UNSEEN STATE ADDS A SENTENCE HERE — the drawer emits ROWS, and the one sentence each
    # state gets is the roster's own unknown-contents note (`_render_unknown_contents_note`, which
    # renders directly beneath this label). An unexplored hex used to append `Not yet scouted — send
    # a band to reveal this area.` immediately above `Nobody has been here. Send a band to reveal
    # what's on this ground.`, which is the same sentence twice — with the `Unexplored` chip pinned
    # above saying it a third time. Exactly the duplication the remembered branch below had.
    var visibility_state := String(tile_info.get("visibility_state", ""))
    if visibility_state == HudConst.VISIBILITY_UNEXPLORED:
        return lines
    if tile_info.has("relative_height"):
        if ctx != null:
            ctx.value_runs[lines.size()] = DetailFormat.height_run(int(tile_info["relative_height"]), _row_font(), _row_font_size())
        lines.append("Height: %d" % int(tile_info["relative_height"]))
    # Hex-edge rivers — which SIDES of this tile carry water (the sides a crossing cost will
    # apply to). Terrain-intrinsic permanent geography, so it renders before the discovered
    # early-return, like Pasture below. Guarded on the key so a rehydrated snapshot
    # degrades to no row instead of a wrong one; RiverEdges returns [] on a riverless tile, so it
    # never emits an empty "River:" label. Same formatter the map hover tooltip uses.
    if tile_info.has("river_edges"):
        lines.append_array(RiverEdges.summary_lines(int(tile_info["river_edges"])))
    # THE ROADS CROSSING THIS HEX (arc #532) — **the tile card is the road's readout**, and this is
    # where it goes for the same reason the rivers do: a road is IN THE GROUND. It is a world object
    # belonging to no faction, that outlives every band that walks it — so it is a property of the
    # LAND, not of an occupant, and the land drawer is the one surface in the client whose subject is
    # a piece of ground. (It is not ownerless: exactly one band KEEPS each tile. What it has no
    # owner in is the sense the order-path overlay does, which is coloured per faction. And it has no
    # STAMPED PATH — that model went with the per-tile rebuild.)
    #
    # **COMPOSED ABOVE THE DISCOVERED EARLY-RETURN, APPENDED LAST ON BOTH BRANCHES, AND THE FIRST
    # HALF OF THAT MATCHES THE SIM'S OWN FOG GATE.** A road is published to a faction that has seen
    # the TILE — `Discovered`, deliberately NOT the herd list's `Active` — because a road does not
    # wander off, so remembering one is remembering something true. So the block is COMPOSED here,
    # above the return, where a remembered hex still reaches it; MOVING it below that return would
    # drop the whole block from every remembered hex the sim went to the trouble of sending it for.
    # An UNEXPLORED hex is already covered: this producer returns before here.
    #
    # **WHERE IT RENDERS IS A SEPARATE QUESTION FROM WHERE IT IS COMPOSED, and the answer is LAST.**
    # Ray, on a live Alluvial Plain card: *"Road should go last in the list"* — the deposits and the
    # two food webs are what the ground IS, and the road is what has been built across it, so it
    # closes the card rather than splitting the rivers from the seams. The lines are therefore held
    # in `road_lines` and appended at the END of BOTH branches, which keeps Road last in both fog
    # states while leaving the data path — and the fog gate above — exactly as it was.
    #
    # ONE BLOCK PER ROAD — a hex may carry more than one, and each is its own investment with its own
    # bill, so they are never summed into a hex total.
    #
    # ⛔ **THE KEEPER'S NAME IS RESOLVED HERE AND NOWHERE ELSE.** A road carries a `band_id`, and this
    # client has exactly one band-naming rule (`HudBandLaborState.band_label_for_id` →
    # `HudFormat.band_name`) — so the vocab composer is HANDED the label rather than
    # inventing one from an id, and a road's keeper cannot be called something the dock does not.
    # `""` is a band outside the player's roster, which a road really can have: the composer says
    # *another people* rather than printing a number nobody can act on.
    #
    # ⛔ **AND THE BRANCH'S BARE WORK RATE IS RESOLVED HERE FOR THE SAME REASON.** The `Upkeep` row
    # states a shortfall in HANDS (`ceil(shortfall / rate)`), and the rate is published once per world
    # on the rung catalog rather than on any road row. Reading it here and handing it over keeps the
    # road→catalog join at the CALL SITE: `HudRouteVocab` stays a leaf with no catalog dependency, the
    # property that lets `SourceForecast` alias its rung keys at `const` level. `0.0` before a catalog
    # has arrived, which the composer reads as *the gap cannot be stated in hands* and answers by not
    # stating it — never by substituting a rate of its own.
    # ⛔ **AND THE GOOD ITS STANDING BILL IS DENOMINATED IN, per road, for the identical reason.**
    # `route:paved_road` owes stone every turn it stands, and the `Upkeep` row has to be able to say
    # WHICH currency is short — *"you cannot mend a road with no stone, so a shortfall message that
    # names the pool is wrong advice"* (`docs/plan_standing_upkeep.md` §2.7). The noun is
    # `LadderRungState.buildMaterialId` for the rung the tile **holds**, not the one it is climbing
    # toward, so it is resolved per ROAD below off the same ladder this rate comes from — and never
    # spelled `stone` in this client, which would be a second authority for a config fact.
    var ladder: Array[Dictionary] = []
    var build_rate := HudRouteVocab.RUNG_CATALOG_NO_BUILD_RATE
    if _topbar != null:
        ladder = HudRouteVocab.route_ladder(_topbar.route_rungs())
        build_rate = HudRouteVocab.branch_build_work_per_worker_turn(ladder)
    var queued_tiles: Dictionary = {}
    if _band_labor != null:
        queued_tiles = _band_labor.road_queue_tiles()
    # HELD, NOT EMITTED — see the placement note above. Every join this block needs (`ctx` included,
    # which the rung rows' hovers are registered on as they are composed) happens right here on the
    # fog-safe side of the return; only the APPEND is deferred to the end of each branch.
    var road_lines: Array[String] = []
    # …and which of those lines are DOORS (local index -> meta): every road's `Road` row opens the ladder
    # card for that road's index in `_tile_roads`, so the index counts the same Dictionaries it does.
    var road_doors: Dictionary = {}
    var road_index := 0
    for road in Array(tile_info.get("roads", [])):
        if road is Dictionary:
            road_doors[road_lines.size()] = HudDisclosureVocab.door_meta(
                HudDisclosureVocab.DOOR_KIND_ROAD, str(road_index))
            road_index += 1
            var keeper_label := ""
            if _band_labor != null and HudRouteVocab.has_keeper(road):
                keeper_label = _band_labor.band_label_for_id(
                    HudRouteVocab.keeper_band_id_of(road))
            var upkeep_material := HudRouteVocab.catalog_material_id(
                HudRouteVocab.ladder_entry_of(ladder, HudRouteVocab.rung_of(road)))
            road_lines.append_array(HudRouteVocab.road_lines(road, keeper_label, ctx, build_rate,
                queued_tiles, upkeep_material))
    # THE DEPOSITS THIS HEX HOLDS (issue #650) — **the tile card is the working's readout**, and this
    # is where it goes for the road block's reason one paragraph up: a seam is IN THE GROUND, so it is
    # a property of the LAND and the land drawer is the one surface whose subject is a piece of ground.
    #
    # **ABOVE THE DISCOVERED EARLY-RETURN, WITH THE RIVERS, AND EMITTED WHERE IT IS COMPOSED.** The
    # sim publishes a deposit row under the same `Discovered` gate a road takes — a seam does not
    # wander off, so remembering one is remembering something true — so appending below that return
    # would drop the block from every remembered hex the sim went to the trouble of sending it for.
    # Unlike the road block above, these rows RENDER here as well: the deposits sit between the
    # rivers and the two food webs, which is the order Ray asked for.
    #
    # **ONE ROW PER MATERIAL, AND THE PAYOFF ROW BENEATH IT WHERE THE RUNG BUYS SOMETHING.** A hex
    # carries up to two (`(tile, material)` is the registry key), and each is its own seam with its
    # own rung — so they are never summed into a hex total.
    #
    # ⛔ **THE CATALOG JOIN IS RESOLVED HERE AND HANDED OVER**, exactly as the road block's keeper
    # name, build rate and material noun are: the rung's display name, its reach and its renewal all
    # ride `SubsistenceSection.ladderRungs`, and `HudDepositVocab` stays a leaf with no catalog
    # dependency. `[]` before a catalog has arrived, which the composer reads as *the rung cannot be
    # named* and answers with the raw wire key rather than a blank.
    var deposit_ladder: Array[Dictionary] = []
    if _topbar != null:
        deposit_ladder = HudDepositVocab.deposit_ladder(_topbar.deposit_rungs())
    #
    # ⛔ **AND THE CREW IS RESOLVED HERE TOO, PER MATERIAL** (issue #650) — the second join this
    # block threads in, for the catalog's reason: `HudDepositVocab` holds no band roster, so a count
    # summed over the faction's bands cannot be composed inside it. The row said nothing at all about
    # a crew until now, which is why a player who had just put diggers on a seam saw no sign of it
    # anywhere on the hex.
    for deposit_variant in Array(tile_info.get("deposits", [])):
        if deposit_variant is Dictionary:
            var working: Dictionary = deposit_variant
            # **THE ROW IS THE DOOR TO ITS WORKING'S SHEET** where the retired button would have shown, and
            # that button's standing summary now rides the row: its `⚠` on the crew clause, every line of it
            # on the row's hover.
            var deposit_start := lines.size()
            var working_door := _drawercompose.deposit_door_open(working)
            var working_facts: Dictionary = _drawercompose.deposit_standing_facts(working) \
                if working_door else {}
            var cutters := _cutters_on_working(working)
            var cutting_builders := SourceForecast.build_crew_staffed(working,
                SourceForecast.BARE_SOURCE_PREFIX)
            if ctx != null and working_door:
                ctx.door_metas[lines.size()] = HudDisclosureVocab.door_meta(
                    HudDisclosureVocab.DOOR_KIND_DEPOSIT, _drawercompose.deposit_subject_key(working))
            # The count is the working's whole crew whether or not the row is a door (see the forage row), and the
            # entry is registered even at a crew of nothing so a late `update_deposits` / band roster can fill it.
            var working_words := _deposit_words(working)
            if ctx != null:
                var mark := HudDepositVocab.crew_mark(working,
                    cutters if cutters == HudDepositVocab.CUTTERS_UNSTATED \
                        else HudWorkVocab.site_crew(cutters, cutting_builders),
                    bool(working_facts.get("warn", false)))
                mark["recount"] = func() -> int: return _deposit_crew(working)
                mark["hover_key"] = HudDepositVocab.material_label(working)
                mark["words"] = working_words
                mark["rewords"] = func() -> String: return _deposit_words(working)
                ctx.door_crews[lines.size()] = mark
            _add_row_hover(ctx, HudDepositVocab.material_label(working), working_words)
            var working_lines := HudDepositVocab.deposit_lines(working, deposit_ladder, ctx)
            lines.append_array(working_lines)
            if not working_lines.is_empty():
                _add_row_hover(ctx, HudDepositVocab.material_label(working),
                    String(working_facts.get("hover", "")))
            if working_door:
                segs.append([deposit_start, lines.size(), LAND_GROUP_DEPOSIT])
    # THE DEAD THIS PLACE HOLDS (issue #699) — belief is a property of the PLACE, so it is a land row,
    # and it is emitted here, above the discovered early-return, for the deposits' reason: the dead do
    # not wander off, so a remembered hex states them truly. No dead, no row.
    _append_tile_branch_rows(lines, tile_info, ctx, segs)
    # (A discovered Wondrous Site is a standing condition of the ground — it rides the chip strip.)
    #
    # A REMEMBERED TILE KEEPS BOTH WEBS' CAPACITIES AND LOSES BOTH THEIR STOCKS (issue #462). The rule
    # cuts across the two webs, not between them: a capacity is recomputed from the tile every turn
    # and no player action moves it, so the value we hold for an unseen hex is the value that hex last
    # showed; a biomass moves every turn as the ground is grazed or gathered, so a remembered reading
    # of it is stale by construction. It reads `Foraging: — / 205` over `Grazing: — / 130` — the same
    # two rows in the same order as the live card, which is what keeps the pair's POSITIONAL meaning
    # intact and is why this stays an explicit branch rather than a consequence of the redaction: the
    # card states what it knows because we decided what it knows, not because a key happened to be
    # missing. `MapView.FOW_DISCOVERED_HIDDEN_KEYS` carries the other half of this rule.
    #
    # It renders WITHOUT the basket, and that follows from the same fact. Each basket row states the
    # biomass its share amounts to, so with no stock to decompose the rows would be the free-floating
    # "three more resources" list the layout exists to stop (`land-readouts.md` → the basket).
    #
    # IT ENDS AT THE ROWS — there is no "Last seen — information incomplete. Scout to update." line
    # any more. It was the SECOND sentence on the card saying the hex is remembered (the drawer's own
    # `OCCUPANTS_UNKNOWN_REMEMBERED` note says it below, and the pinned `Remembered` chip says it a
    # third time above), and both sentences closed with a promise scouting cannot keep: scouting makes
    # a hex DISCOVERED, which is the state being described — seeing current contents needs SIGHT, a
    # band standing there now. The `— / K` rows carry "this number is unknown" on the datum itself,
    # which is the job that line was failing to do.
    # **THE REMEMBERED BRANCH DOES NOT TAKE THE GATHERING-SITE GATE BELOW**, and cannot: `food_module`
    # is in `FOW_DISCOVERED_HIDDEN_KEYS`, so a remembered tile has no reading to gate on, and inferring
    # "not a site" from the redacted key would silently drop the `Foraging: — / K` row from every
    # remembered hex — the exact card #462 built `_assert_fog_stock_parity` to prevent. A remembered
    # card states each web's CAPACITY and withholds its stock; whether the ground can be worked is a
    # question about the present, which is precisely what a remembered tile does not know.
    var stock_known := visibility_state != HudConst.VISIBILITY_DISCOVERED
    var graze_lines := _graze_stock_lines(tile_info, stock_known)
    if not stock_known:
        var remembered_forage_start := lines.size()
        lines.append_array(_forage_stock_lines(tile_info, false))
        segs.append([remembered_forage_start, lines.size(), LAND_GROUP_FOOD])
        var remembered_graze_start := lines.size()
        lines.append_array(graze_lines)
        segs.append([remembered_graze_start, lines.size(), LAND_GROUP_GRAZE])
        # …AND THE ROAD LAST HERE TOO. A remembered hex keeps its road (the sim publishes one under
        # this very fog gate), so this append is what makes "Road is last" true in BOTH fog states
        # rather than only on the live card.
        _append_road_lines(lines, road_lines, road_doors, ctx, segs)
        return _regroup_land_lines(lines, ctx, segs, false)
    # FORAGING — the HUMAN-edible stock, and the first of the pair. Standing biomass over the patch's
    # ceiling, with the ecology phase inline: the phase is a condition OF this stock and gates whether
    # cultivation can accrue at all, so it belongs on the stock's own row rather than on a second row
    # named so much like the pasture's that the two inverted each other. The row's own
    # "no patch here → no row" test lives in `_forage_stock_lines`, beside the pasture's; this local
    # copy of the capacity is the BASKET's guard, which needs the same answer one level out.
    # **AND ONLY WHERE ANYONE CAN GATHER** (issue #464). The plant web's stand is a stock a *person*
    # can eat, and the sim's plant rungs 1–3 all require a gathering site — so on ground that is not
    # one, `Foraging 195 / 195 · Thriving` over a basket led by Wild Emmer describes a larder nobody
    # can open. Every signal in that block reads as an invitation (full, Thriving, the best food crop
    # in the game) while the land row two rows up says `No forage` and the drawer offers no way to
    # work it: the card was arguing with itself, and the stand was the half that was lying.
    #
    # **The row is an AFFORDANCE, not a property.** `Foraging` is a VERB, and a verb label on ground
    # where the verb is impossible is the contradiction — so the block appears when the verb does.
    # When rung 4 (Farm) drops `requires_gathering_site`, more ground qualifies and the block returns
    # there, which is the discovery that rung is made of.
    #
    # **The animal web is untouched and that is the point**: `Grazing` still renders here, so the card
    # never goes silent about ground that feeds herds — what disappears is only the claim that PEOPLE
    # can eat it. Fodder needs no forage action, and it keeps its row.
    var workable := DetailFormat.tile_is_workable(tile_info)
    var patch_capacity := DetailFormat.patch_capacity(tile_info)
    # Hoisted because BOTH halves read it: the stock row states it against the capacity, and the
    # basket below decomposes it. Reading it twice is how the row and its own decomposition would
    # start describing different stands.
    var patch_biomass := float(tile_info.get("patch_biomass", 0.0))
    var crop_species := String(tile_info.get("patch_committed_species", "")).strip_edges()
    var food_door := false
    if workable and patch_capacity > 0.0:
        var forage_start := lines.size()
        # **THE FORAGING ROW IS THE DOOR TO THE FORAGE SHEET** where the retired `Assign harvesters ▸`
        # would have shown, carrying that button's second line: the hex's crew (with the `⚠` of an over-take) rides
        # `Context.door_crews` and is drawn as the workers mark plus count; the summary's lines are the hover.
        var forage_door := _drawercompose.forage_door_open(tile_info)
        food_door = forage_door
        var forage_facts: Dictionary = _drawercompose.forage_standing_facts(tile_info) \
            if forage_door else {}
        # **THE COUNT IS THE SITE'S WHOLE CREW WHETHER OR NOT THE ROW IS A DOOR**: a band that works the site
        # at all (harvesters on the road, walking home, or none with builders present) has a crew to state,
        # and gating the count on the sheet being openable hid it exactly on those rows.
        var forage_crew := _crew_on_forage(tile_info)
        if ctx != null and forage_door:
            ctx.door_metas[lines.size()] = HudDisclosureVocab.door_meta(
                HudDisclosureVocab.DOOR_KIND_FORAGE, _drawercompose.forage_subject_key(tile_info))
        # Registered even at a crew of nothing (a crew-0 entry draws no mark): the entry carries the `recount`
        # that `refresh_land_crew` uses when the bands and patches land under an already-showing card.
        var forage_words := _forage_words(tile_info)
        if ctx != null:
            ctx.door_crews[lines.size()] = {
                "crew": forage_crew, "warn": bool(forage_facts.get("warn", false)),
                "recount": func() -> int: return _crew_on_forage(tile_info),
                "hover_key": HudFloraVocab.FORAGING_KEY, "words": forage_words,
                "rewords": func() -> String: return _forage_words(tile_info)}
        lines.append_array(_forage_stock_lines(tile_info, true))
        _add_row_hover(ctx, HudFloraVocab.FORAGING_KEY, String(forage_facts.get("hover", "")))
        _add_row_hover(ctx, HudFloraVocab.FORAGING_KEY, forage_words)
        # …AND WHAT THAT STOCK IS MADE OF — one indented row per realized plant, always visible and
        # never behind a disclosure, each led by an icon for what the plant is FOR (staple / cash /
        # fodder) and closing with the biomass its share amounts to. The indent is what says these
        # decompose the row above; the icons are what make "62% of what grows here is not food"
        # legible at a glance; the absolutes are what let the rows visibly sum to the stock. The
        # committed member is marked in SIGNAL so the eye joins it to the `Crop:` row below.
        #
        # NESTED UNDER THE CAPACITY GUARD DELIBERATELY. The basket itself is biome-derived and
        # survives fog, but a share is only a share OF something: with no `Foraging` row above them
        # and no capacity to state each plant's biomass, these rows would be exactly the free-floating
        # "three more resources" list this layout exists to stop being.
        # **THE STANDING STOCK, not the capacity.** These rows say what the `205 / 205` above them is
        # MADE OF, so on a drawn-down patch reading `90 / 100` they must sum to 90 — splitting the
        # ceiling instead would decompose a full patch nobody is looking at, and the card would hold
        # two numbers disagreeing about which stand is under discussion.
        lines.append_array(DetailFormat.flora_composition_lines(
            tile_info.get("patch_composition", []), crop_species, patch_biomass, _role_icon_px()))
        segs.append([forage_start, lines.size(), LAND_GROUP_FOOD])
    # GRAZING — the animal-edible stock, directly under Foraging. Same shape, same phase-inline rule.
    # The adjacency IS the point: what HUMANS can eat here (seeds, nuts, tubers — food-module tiles
    # only) against what ANIMALS can eat here (grass and browse — cellulose people cannot digest, on
    # nearly every land tile). Your best farm is usually not your best pasture, and a comparison the
    # player cannot make in one glance is not a comparison.
    var graze_start := lines.size()
    lines.append_array(graze_lines)
    segs.append([graze_start, lines.size(), LAND_GROUP_GRAZE])
    # **GROUND A LESSON WOULD OPEN** (Worked Land): off the gathering sites and refused only for want of
    # a lesson, the card says which lesson and what teaches it instead of going silent. The verdict is
    # the server's (`site_refusal == needs_lesson`); once the lesson is learned the same ground reads
    # as workable and this row gives way to the forage block above.
    if not workable:
        var lesson_labels: Dictionary = _topbar.knowledge_labels() if _topbar != null else {}
        var lesson_knowledge: Dictionary = _topbar.faction_tracks(HudConst.PLAYER_FACTION_ID) \
            if _topbar != null else {}
        var lesson_line := DetailFormat.site_lesson_line(tile_info, lesson_labels, lesson_knowledge)
        if lesson_line != "":
            lines.append("%s: %s" % [HudFloraVocab.SITE_LESSON_ROW, lesson_line])
            if ctx != null:
                ctx.row_tooltips[HudFloraVocab.SITE_LESSON_ROW] = DetailFormat.site_lesson_tooltip(
                    tile_info, lesson_labels, lesson_knowledge)
    # THE COMMITTED CROP — what the band committed this patch to, recorded on the FIRST worked turn,
    # ~25 turns before the build lands. It is a different fact from the basket above: committing
    # REWEIGHTS the basket as the build completes (issue #433 — a Tended Patch lifts the favored share
    # to `min(1, share x tended_weeding_gain)` off the least abundant members, a Field forces it to
    # 1.0) and until then the basket has not moved at all, so rendering only this row once claimed a
    # 64/36 tile was 100% emmer the instant the order was given. It reads with the BUILD METERS below
    # rather than beside the basket, because what it states is the standing INVESTMENT on this ground,
    # not part of the stock pair above; the SIGNAL mark inside the basket is what joins the two.
    var crop_name := String(tile_info.get("patch_committed_display_name", "")).strip_edges()
    if crop_species != "" and crop_name != "":
        lines.append("%s: %s" % [HudFloraVocab.FLORA_CROP_ROW, crop_name])
    # Forage-patch intensification ladder: while a patch is being tended it shows the
    # cultivation progress; once cultivated it reads as a "Tended Patch" (SIGNAL tint).
    # Mirrors the herd Husbandry row. Only when the snapshot carries the field so we
    # never invent a state on a patch that isn't being worked.
    # RETIRED — **`building_rung`**, the assignment's own improvement folded across every band,
    # which the two rung rows compared themselves against to ask *am I the one being built*
    # (`docs/plan_standing_upkeep.md` §4.6a). **`SourceForecast.build_verb` answers that, and it is the
    # answer the sim's own per-source countdown is published for** — a declaration honoured only at a
    # zero meter, so a rung with banked work answers for itself. Comparing against the raw declaration
    # instead put the source's ONE countdown on whichever row happened to name the declared verb.
    # **WHICH RUNG IS DECLARED AND UNMANNED.** A build has its OWN crew now
    # (`docs/plan_standing_upkeep.md` §2.2), so a rung can be declared and unmanned — which is a
    # THIRD thing from filling and from bleeding, and read as neither: at a meter of zero the row
    # below is not rendered at all, and above zero it wore the build's own word and neutral ink.
    # Confirmed-row only, deliberately, so a just-committed build cannot flash this warning — see
    # `HudBandLaborState.unstaffed_build_forage`. It is also what the rows hand `rung_row_value` as
    # their `declared_rung`, from which that producer derives BOTH facts a row needs: whether this rung
    # is the declared one, and whether it is the one in flight.
    var unstaffed_rung := _band_labor.unstaffed_build_forage(
        int(tile_info.get("x", -1)), int(tile_info.get("y", -1)),
        SourceForecast.build_crew_staffed(tile_info, HudComposeVocab.FORAGE_FORECAST_PREFIX))
    # **ONE ROW PER LIVE METER, AND THE TURNS LEAD IT** (issue #545). A rung declares a fixed size in
    # work units and a crew produces work units per turn, so what a glance wants off a build is HOW
    # LONG — which is now the row itself rather than an indented sub-line under a meter stating the
    # same job a second way. The work absolutes went with it, to the compose sheet, where the stepper
    # that moves them lives. `DetailFormat.rung_row_value` is the one fork for all four rungs on both
    # webs, and it is what guarantees every failure state carries a mark: with the `Keeping:` row gone,
    # a bare row is the only thing that says this rung is fine.
    var prefix: String = HudComposeVocab.FORAGE_FORECAST_PREFIX
    # **ONE ROW PER RUNG THE PATCH QUOTES, IN CLIMB ORDER** (issue #175): the patch's own `rung_quotes`
    # (stamped from the catalog with each rung's verb), so a fourth step the config adds draws its own
    # row here with no edit. Each rung has its OWN meter -- a Field may stand on ground that was never
    # tended (seed travels, so `Sow` needs no prior patch) -- so they are rows, never one merged number;
    # a patch holding a Tended rung while a Field goes up reads `Cultivation: Tended 100%` over
    # `Field: ~30 turns (12%)`, and one merged row would silently drop either the rung you hold or the
    # build in flight. The FACTION's knowledge is not shown here; it is a property of your people.
    var tile_x := int(tile_info.get("x", -1))
    var tile_y := int(tile_info.get("y", -1))
    var rung_start := lines.size()
    for quote in RungQuotes.quotes(tile_info, prefix):
        var verb := RungQuotes.verb_of(quote)
        if verb == "":
            continue
        var reached := bool(quote.get(RungQuotes.KEY_REACHED, false))
        var progress := float(quote.get(RungQuotes.KEY_PROGRESS, 0.0))
        # **DECLARED AND UNMANNED is its own state**, and the row renders at a meter of ZERO for it.
        var declared := unstaffed_rung == verb
        if not (reached or progress > DetailFormat.BUILD_METER_EMPTY or declared):
            continue
        # **THE ROW TAKES THE REAL BUILD CREW, NOT A *THIS RUNG IS IN FLIGHT* BOOL**
        # (`docs/plan_standing_upkeep.md` section 4.6a): the crew is what `BUILD_METER_HOLDS` cannot carry.
        var crew := SourceForecast.build_crew_staffed(tile_info, prefix)
        var row_key := DetailFormat.patch_rung_row_key(quote)
        # Another people's build in progress: the row names whose it is, in warn ink, and carries none
        # of this viewer's crew-dependent readings.
        var foreign_owner := RungQuotes.foreign_owner(tile_info, prefix)
        if foreign_owner != RungQuotes.NO_FOREIGN_OWNER and not reached:
            lines.append("%s: %s" % [row_key, DetailFormat.foreign_rung_value(foreign_owner, progress,
                _band_labor.builder_label(RungQuotes.builder_band(tile_info, prefix)))])
            continue
        var value := DetailFormat.rung_row_value(tile_info, prefix, verb,
            SourceForecast.SOURCE_KIND_FORAGE, DetailFormat.rung_built_label(verb, tile_info, prefix),
            reached, progress, crew, unstaffed_rung)
        lines.append("%s: %s" % [row_key, value])
        # …and the LAPSED row's sentence, routed off the value the row just composed, registered before
        # the keeping hover below, which outranks it wherever a rung is both lapsed and under-kept.
        DetailFormat.note_lapsed_hover(ctx, row_key, value, progress,
            SourceForecast.meter_rot_per_turn(tile_info, prefix))
        # **THE REMEDY IS THE ROW'S HOVER**: `slipping` on the row, and one sentence naming the role that
        # pays behind it.
        DetailFormat.note_under_kept_hover(ctx, row_key, tile_info, prefix,
            SourceForecast.SOURCE_KIND_FORAGE, verb)
        if SourceForecast.build_verb(tile_info, prefix, SourceForecast.SOURCE_KIND_FORAGE,
                unstaffed_rung) == verb:
            lines.append_array(DetailFormat.build_gear_lines(tile_info, prefix))
            lines.append_array(DetailFormat.build_blocked_lines(tile_info, prefix,
                SourceForecast.SOURCE_KIND_FORAGE, DetailFormat.MORALE_BREAKDOWN_INDENT,
                _band_labor.working_floor_forage(tile_x, tile_y)))
    # **AND NOTHING BENEATH THEM ABOUT THE KEEPING.** The `At risk:` row that used to close this
    # producer — a shortfall, a countdown and an indented remedy — is retired: the state is on the rung
    # row (`⚠ slipping`) and the remedy is that row's hover, so the card carries one row where it
    # carried three, and no figure the player cannot act on from here.
    #
    # THE ROAD BLOCK CLOSES THE CARD, composed far above beside the rivers and held until now — see
    # the placement note there. Last on the live branch as it is on the remembered one.
    segs.append([rung_start, lines.size(), LAND_GROUP_FOOD])
    _append_road_lines(lines, road_lines, road_doors, ctx, segs)
    return _regroup_land_lines(lines, ctx, segs, food_door)

## ⛔ **THE LAND CARD'S ROW ORDER: THE DOORS FIRST, THEN THE LAND'S FACTS.** Every row that opens a sheet (a deposit,
## a road, a tile branch such as the food store or a sacred site the belief branch offers, Foraging with its plants
## and rungs) is one block, so the rows that carry a work pill are contiguous; Grazing sits directly under it (the two
## food webs stay adjacent); a thin dashed rule (`BREAKDOWN_DIVIDER_LINE`) closes the block; the facts follow (Height,
## river sides, a sacred site that is only a readout, the crop, the lesson, every other readout). A row that is not a
## door this render is a fact, except that a Foraging row with no door keeps its place above Grazing.
##
## The producer emits in its own order and tags each run it knows is a door (`segs`); this is the last step of the
## producer, and it moves the line-index keyed `Context` maps (`door_metas`, `door_crews`, `value_runs`) with the lines,
## so no caller sees a line and its metadata disagree. Row-keyed maps (`row_tooltips`) need no move.
func _regroup_land_lines(lines: Array[String], ctx: DetailFormat.Context, segs: Array,
        food_door: bool) -> Array[String]:
    var group_of: Array[int] = []
    group_of.resize(lines.size())
    group_of.fill(LAND_GROUP_FACTS)
    var has_doors := food_door
    for seg in segs:
        for i in range(int(seg[0]), mini(int(seg[1]), lines.size())):
            group_of[i] = int(seg[2])
        if int(seg[1]) > int(seg[0]) and int(seg[2]) < LAND_GROUP_FOOD:
            has_doors = true
    var order: Array[int] = []
    var facts: Array[int] = []
    for group in range(LAND_GROUP_FACTS):
        for i in range(lines.size()):
            if group_of[i] == group:
                order.append(i)
    for i in range(lines.size()):
        if group_of[i] == LAND_GROUP_FACTS:
            facts.append(i)
    var rule_at := -1
    if has_doors and not facts.is_empty() and not order.is_empty():
        rule_at = order.size()
    order.append_array(facts)
    var out: Array[String] = []
    var new_index: Dictionary = {}
    for position in range(order.size()):
        if position == rule_at:
            out.append(DetailFormat.BREAKDOWN_DIVIDER_LINE)
        new_index[order[position]] = out.size()
        out.append(lines[order[position]])
    if ctx != null:
        ctx.door_metas = _remap_line_keys(ctx.door_metas, new_index)
        ctx.door_crews = _remap_line_keys(ctx.door_crews, new_index)
        ctx.value_runs = _remap_line_keys(ctx.value_runs, new_index)
    return out

func _remap_line_keys(source: Dictionary, new_index: Dictionary) -> Dictionary:
    var moved: Dictionary = {}
    for key in source:
        moved[int(new_index.get(int(key), int(key)))] = source[key]
    return moved

## The FORAGING row (or nothing) — the human-edible web's stock over its ceiling. The exact twin of
## `_graze_stock_lines` below, and it is a helper for that reason: the two webs are one rule rendered
## twice, so each branch of `_tile_terrain_lines` calls the pair and neither can grow a shape the
## other lacks (issue #462 was precisely that drift).
##
## Empty when the ground carries no patch at all (`DetailFormat.patch_capacity <= 0`): a moduleless
## tile prints nothing, never a "0 / 0" that would read as an exhausted stand rather than an absent one.
##
## **THE CAPACITY COMES THROUGH `DetailFormat.patch_capacity`, never off a key here.** A remembered
## hex has no `patch_carrying_capacity` — it carries the Field rung's gain, so the fog list redacts it
## — and this row states `patch_tile_capacity`, the ground beneath it, instead. Reading the ceiling
## key directly would find `0` on every remembered hex and drop the `Foraging` row from the card
## entirely, which is the failure `_assert_fog_stock_parity` exists to catch.
func _forage_stock_lines(tile_info: Dictionary, stock_known: bool) -> Array[String]:
    var lines: Array[String] = []
    var capacity := DetailFormat.patch_capacity(tile_info)
    if capacity <= 0.0:
        return lines
    var value := _stock_value(float(tile_info.get("patch_biomass", 0.0)), capacity,
        String(tile_info.get("patch_ecology_phase", "")), stock_known)
    lines.append("%s: %s" % [HudFloraVocab.FORAGING_KEY, value])
    return lines

## The GRAZING row (or nothing), built once and emitted by BOTH visibility branches — the remembered
## tile, where it states a capacity alone, and the live tile, where it states the full stock under
## `Foraging`. Extracted so the two branches cannot drift into rendering the animal layer two
## different ways.
##
## Empty when the ground carries no pasture at all (`graze_capacity <= 0`, mirroring the sim's
## `GrazeRegistry`): a glacier prints nothing, never a "0 / 0" that would read as a starved pasture
## rather than an absent one.
func _graze_stock_lines(tile_info: Dictionary, stock_known: bool) -> Array[String]:
    var lines: Array[String] = []
    var graze_capacity := float(tile_info.get("graze_capacity", 0.0))
    if graze_capacity <= 0.0:
        return lines
    lines.append("%s: %s" % [HudFloraVocab.GRAZING_KEY, _stock_value(
        float(tile_info.get("graze_biomass", 0.0)), graze_capacity,
        String(tile_info.get("graze_ecology_phase", "")), stock_known)])
    return lines

## One food web's stock row VALUE — `205 / 205 · Thriving`, or the bare `205 / 205` where the wire
## states no phase. Shared by both webs so the pair can never read in two different shapes, and the
## phase goes through the same `DetailFormat.ecology_phase_label` a herd's Ecology row uses; the
## amber/red tint follows from `DetailFormat._value_hex`, which keys both row names to
## `ecology_value_hex` and matches the phase word wherever in the value it sits.
##
## `stock_known == false` is the REMEMBERED tile: `— / 205`, the capacity alone. **The phase goes with
## the biomass and is never rendered here**, because a phase is `classify_ecology_phase`'s reading OF
## that biomass — printing `Thriving` beside an unknown stock would state the very thing the em-dash
## just declined to. It is passed as a FLAG rather than inferred from an absent key so that the row
## says what it says by decision; a fixture that leaks a redacted key must not silently restore a
## live-looking reading (`.claude/rules/client/land-readouts.md` → "Fog splits a stock from its
## capacity").
func _stock_value(biomass: float, capacity: float, phase: String, stock_known: bool) -> String:
    if not stock_known:
        return HudFloraVocab.STOCK_UNKNOWN_FORMAT % capacity
    var stock := HudFloraVocab.STOCK_FORMAT % [biomass, capacity]
    var normalized := phase.strip_edges().to_lower()
    if normalized == "":
        return stock
    return HudFloraVocab.STOCK_PHASE_CLAUSE_FORMAT % [
        stock, DetailFormat.ecology_phase_label(normalized)]

# ---- The occupant drawer + its %AllocationPanel branches --------------------------------------

## The detail drawer + action buttons for the currently-selected occupant. Shares the one drawer
## with the land, so it hides the land's content first — exactly one subject fills it.
##
## `from_selection` is `render_subject_drawer`'s — see the band branch below, which is its only reader.
func _render_occupant_drawer(from_selection: bool = false) -> void:
    if _occupant_detail == null:
        return
    if _tile_detail != null:
        _tile_detail.visible = false
    # This render's tint context, constructed LOCALLY: the band line producers below fill it as they
    # emit rows, and it is handed to the formatter at the bottom. Nothing outlives this call.
    var ctx := DetailFormat.Context.new()
    var is_band := not _selection.unit().is_empty()
    var is_herd := not _selection.herd().is_empty()
    var is_expedition := is_band and bool(_selection.unit().get("is_expedition", false))
    var is_player_band := is_band and not is_expedition and HudConst.is_player_unit(_selection.unit())
    # A selected player band is the panel's subject: its detail + labor allocation render into the
    # dockable Band/City panel (docs/plan_band_city_dock.md §3), and the Occupants card shows NO
    # band detail (the roster still lists it). Falls back to the legacy in-card drawer only when no
    # panel is injected (e.g. the HUD-only ui_preview harness).
    if is_player_band and _bandpanel.has_panel():
        # **A SELECTION WINS; A PASSIVE RE-RENDER DOES NOT.** This branch re-asserts the selected band
        # as the panel's subject on EVERY render, and the drawer is re-rendered for reasons that have
        # nothing to do with the selection — a disclosure toggle re-renders its hosts so a caret can
        # flip, and a snapshot restates the whole card every turn. So with a band selected, opening any
        # faction row threw the page away and landed on that band. Reported from play; it is the second
        # half of the same defect `_refresh_disclosure_hosts` carried, and it hid behind the first
        # because both need a band SELECTED to show up.
        #
        # **A BARE "not on the faction page" GATE WAS TOO WIDE**, though, and that was the other half of
        # the report: with the page up, clicking a player band's marker moved the map ring and rendered
        # the pointer below while the panel went on showing the rollup, so only the cycler could leave
        # the page. `from_selection` is what tells the two apart — the player picking an occupant is the
        # explicit "make this the subject" act, and it wins exactly as the cycler's ▶ does.
        # `render_band` clears the page flag itself, so nothing else is needed here.
        #
        # The panel is deliberately decoupled from the selection already ("selecting a herd or an empty
        # tile leaves `panel_band` intact — the panel persists across selection changes"); this branch
        # was the one exception, and the faction page is where that exception starts doing damage.
        #
        # **…AND A PENDING VERB HOLDS IT** (issue #529): while a verb is pending for the panel's band,
        # another player band selected on the same hex must not replace the band the verb is FOR
        # (`BandPanelController.holds_panel_subject`).
        if (from_selection or not _bandpanel.is_faction_page()) and not _bandpanel.holds_panel_subject():
            _bandpanel.render_band(_selection.unit())
        if _herd_assign_controls != null:
            _herd_assign_controls.visible = false
        # The drawer is now VISIBLE furniture rather than a hidden card, so an empty one reads as a
        # rendering fault. Point at where the band's detail actually went instead of leaving a gap.
        _occupant_detail.visible = true
        _occupant_detail.text = DetailFormat.detail_bbcode([HudSelectionVocab.BAND_PANEL_POINTER_TEXT])
        # The band's orders that stay HERE (§18): the verb row, the Band panel's own list. Player
        # resident bands only — this branch is already player-band-gated, and a foreign band's orders
        # aren't ours.
        _build_band_verb_actions()
        return
    # Herd / expedition / non-player band (or no-panel fallback) → the Occupants card drawer,
    # unchanged. Expedition → Recall/Move panel; player band (fallback) → allocation panel; herd →
    # assign-hunters controls. All mutually exclusive with the current selection.
    _occupant_detail.visible = true
    var lines: Array[String] = []
    if not _selection.unit().is_empty():
        # A launched DENIAL party's `Collapse:` row is a forecast QUERY, and the ask belongs to a
        # controller (`BandPanelController.launched_party_denial_view` — one seam, one request-id
        # stream). It answers `{}` for anything else, which renders no row at all.
        lines = _banddetail.unit_summary_lines(
            _selection.unit(), _selectioncard.selected_terrain_label(), ctx, true,
            _bandpanel.launched_party_denial_view(_selection.unit()),
            _band_labor.terrain_rating_at(int(_selection.unit().get("current_x", -1)),
                int(_selection.unit().get("current_y", -1))) if _band_labor != null else "")
    elif not _selection.herd().is_empty():
        # **NO KEEPER COUNT IS THREADED IN ANY MORE** (`docs/plan_standing_upkeep.md` §2.5). The
        # drawer used to be handed the `maintain` crews summed across the player's bands; maintenance
        # left the tile, so the herd's own published upkeep — its share of the band's husbandry pool —
        # is the whole of what the keeping rows read, and the producer resolves it from the herd dict.
        # **THE ONE LABOR FACT THE PURE PRODUCER CANNOT SEE IS THREADED IN**: a rung this faction has
        # declared on the herd and put nobody on, which is what makes the Husbandry / Corral row
        # render at a meter of zero instead of vanishing (`DetailFormat.BUILD_UNSTARTED_VALUE`).
        # **AND THE BUILD CREW BESIDE IT** (`docs/plan_standing_upkeep.md` §4.6a): the wire's
        # `BUILD_METER_HOLDS` is a crew treading water with a crew on it and a build parked on purpose
        # without one, and the producer cannot see which from the herd dict alone.
        # **AND THE CONTEXT GOES IN, for the rung rows' hovers** — the animal twin of the tile card's
        # `⚠ drifting` row, whose remedy is that row's own `[hint=…]` since the `At risk:` row it used
        # to hang under is retired.
        lines = DetailFormat.herd_summary_lines(_selection.herd(), _band_labor.world_herds(),
            _band_labor.unstaffed_build_hunt(String(_selection.herd().get("id", "")),
                SourceForecast.build_crew_staffed(_selection.herd(), HudComposeVocab.BARE_FORECAST_PREFIX)),
            SourceForecast.build_crew_staffed(_selection.herd(), HudComposeVocab.BARE_FORECAST_PREFIX), ctx,
            _band_labor.working_floor_hunt(String(_selection.herd().get("id", ""))),
            _band_labor.builder_label(RungQuotes.builder_band(_selection.herd())))
    _occupant_detail.text = DetailFormat.detail_bbcode(lines, ctx)
    # …and the animal web's half of the same hover, on the drawer that describes one herd.
    DetailFormat.wire_row_hovers(_occupant_detail, ctx)
    if is_expedition:
        _build_expedition_panel(_selection.unit())
    elif is_player_band:
        _build_allocation_panel(_selection.unit())
    elif _allocation_panel != null:
        _allocation_panel.visible = false
    if is_herd:
        _drawercompose.build_herd_drawer_actions(_selection.herd())
    elif _herd_assign_controls != null:
        _herd_assign_controls.visible = false

## Stack the ZONE contents into `target` — the legacy flat host (the Occupants card's
## %AllocationPanel, used by the no-dock `ui_preview` harness). It renders exactly what the dock
## renders, through the SAME three builders (`BandPanelController.build_*_zone`); there is no second
## layout to maintain.
##
## It writes the drawer's `%AllocationPanel` node — HudLayer's, passed in — so it stays with the
## drawer render dispatch; the controller never needs a second host. Its two siblings on the same host
## (`_build_band_verb_actions` / `_build_expedition_panel`) are branches of `_render_occupant_drawer`
## and live here for the same reason.
func _build_allocation_panel(band: Dictionary, target: VBoxContainer = null) -> void:
    var container: VBoxContainer = target if target != null else _allocation_panel
    if container == null:
        return
    HudWidgets.clear_children(container)
    var is_player := not band.is_empty() and HudConst.is_player_unit(band)
    container.visible = is_player
    if not is_player:
        return
    container.add_child(_bandpanel.build_band_zone(band, false))
    container.add_child(_bandpanel.build_work_zone(band))
    container.add_child(_bandpanel.build_parties_zone(band))
    # The Trade and Peoples zones are tabs of the dock; this host has no tabs, so both follow Parties,
    # Trade first — or the flat host could reach neither. They join the drawer's own flow rather than
    # the Parties list, whose scroll is a few rows tall here.
    for section in _bandpanel.build_flat_sections(band):
        container.add_child(section)
    # The docked path offers the verbs from `_build_band_verb_actions`; this host must offer them too,
    # or a selected player band has no way to be ordered at all here (see `_make_band_verb_row`).
    container.add_child(_make_band_verb_row(band))

## The selected PLAYER band's drawer actions (§18): the verb row. Shares the allocation-panel host
## with `_build_expedition_panel` and `_build_allocation_panel` — all three branches are mutually
## exclusive on the selected occupant, so the fallback path's own row is never doubled.
func _build_band_verb_actions() -> void:
    if _allocation_panel == null:
        return
    _clear_allocation_panel()
    _allocation_panel.visible = true
    _allocation_panel.add_child(_make_band_verb_row(_selection.unit()))

## **THE VERB ROW — built from the SAME list the Band panel's action bar registers**
## (`HudComposeVocab.BAND_VERBS`), in the same order, with the same face (`BandCityPanel.make_icon_button`),
## the same `enabled` predicate and the same dispatch (`BandPanelController.verb_enabled` /
## `dispatch_verb`). **Both hosts build it through here**: the docked path beside the panel pointer and
## the NO-PANEL fallback under the band content, which used to inherit its only order from a block the
## Band panel rework deleted and silently offered none. `ui_preview`'s tile-panel chapter asserts the
## row carries the five ids in order, which is what catches either host losing it.
##
## The row acts on THIS row's band — the one the player picked in the list, which on a hex carrying
## several is the whole point — re-read live from the roster so a press never dispatches a stale dict.
func _make_band_verb_row(band: Dictionary) -> HBoxContainer:
    var live := _band_labor.player_band_by_entity(int(band.get("entity", -1)))
    if live.is_empty():
        live = band
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", BandCityPanel.ACTION_BAR_SEPARATION)
    for verb in HudComposeVocab.BAND_VERBS:
        var mission := String(verb[HudComposeVocab.VERB_KEY_MISSION])
        var button := BandCityPanel.make_icon_button(String(verb[HudComposeVocab.VERB_KEY_GLYPH]),
            String(verb[HudComposeVocab.VERB_KEY_TOOLTIP]),
            HudSprites.for_mark(String(verb[HudComposeVocab.VERB_KEY_MARK])))
        button.set_meta(HudWidgets.VERB_BUTTON_META, StringName(verb[HudComposeVocab.VERB_KEY_ID]))
        button.disabled = not _bandpanel.verb_enabled(mission, live)
        # **A GREYED VERB SAYS WHY** — the gate's own reasons lead the hover, the verb's name follows
        # (`selection-card.md` → "A DISABLED CONTROL SAYS WHY"). An available verb keeps its name.
        button.tooltip_text = _bandpanel.verb_tooltip(mission, live)
        button.pressed.connect(func() -> void: _bandpanel.dispatch_verb(mission, live))
        row.add_child(button)
    return row

## Empty the allocation host. The pending verb's sheet is detached before this runs
## (`render_subject_drawer`), so what is freed here never holds a focused field.
func _clear_allocation_panel() -> void:
    if _allocation_panel == null:
        return
    HudWidgets.clear_children(_allocation_panel)

## **IS THE SELECTION THE BAND THE PENDING VERB IS FOR?** The sheet belongs to that band's drawer and
## no other — not another band on its hex, not the hex's land or herds. The drop rule is the other
## half: a selection that LEAVES the hex ends the verb (`BandPanelController.note_selection_tile`).
func _verb_form_matches() -> bool:
    if not _bandpanel.verb_is_open():
        return false
    var sender := _bandpanel.verb_band()
    return not sender.is_empty() \
        and int(sender.get("entity", -1)) == int(_selection.unit().get("entity", -2))

## Mount the pending verb's sheet under the band's verb row, when the selection is the band the verb is
## for. Always LAST, so the sheet sits at the bottom of the card with the other verbs.
func _mount_verb_form() -> void:
    if _allocation_panel == null or not _verb_form_matches():
        return
    var form := _bandpanel.build_verb_form()
    if form == null:
        return
    # A branch that HID the host (the land, a herd, a foreign band) left the previous subject's
    # content parented under it — a player band's verb row, say — and showing the host again would
    # show that too. The sheet is the host's whole content there.
    if not _allocation_panel.visible:
        _clear_allocation_panel()
    _allocation_panel.visible = true
    _allocation_panel.add_child(form)

## The dedicated panel for a selected in-flight expedition (no labor in v1): an awaiting-orders
## callout (echoing the pulsing map ring) plus Move (retarget via move_band on the expedition
## entity) and Recall. Reuses the allocation-panel host; player expeditions only.
func _build_expedition_panel(expedition: Dictionary) -> void:
    if _allocation_panel == null:
        return
    _clear_allocation_panel()
    var is_player := not expedition.is_empty() and HudConst.is_player_unit(expedition)
    _allocation_panel.visible = is_player
    if not is_player:
        return
    var phase := String(expedition.get("expedition_phase", "")).strip_edges().to_lower()
    if phase == HudExpeditionVocab.EXPEDITION_PHASE_AWAITING:
        # THE ARRIVAL ANSWERS, named in the order the buttons below sit in.
        var callout := HudWidgets.alloc_hint_label(HudExpeditionVocab.EXPEDITION_AWAITING_CALLOUT)
        callout.add_theme_color_override("font_color", HudStyle.WARN)
        _allocation_panel.add_child(callout)
    var actions := HBoxContainer.new()
    actions.add_theme_constant_override("separation", HudWorkVocab.WORKER_STEPPER_SEPARATION)
    var move_btn := Button.new()
    move_btn.text = "Move"
    HudStyle.apply_button(move_btn, "ghost")
    move_btn.tooltip_text = "Send the expedition onward, then click a target tile."
    move_btn.pressed.connect(_targeting.begin_move_band)
    actions.add_child(move_btn)
    # Already homeward-bound: the button reads its state ("Returning", disabled) rather than a
    # mysterious grayed-out "Recall". Otherwise it takes the verb the SIM will honour — `Cancel` for a
    # party still standing in its home camp, `Recall` for one in the field — off the same
    # `BandPanelController.recall_verb`/`recall_tooltip` pair the parties zone's row and inspector read,
    # so the three surfaces cannot disagree about one press.
    var returning := phase == HudExpeditionVocab.EXPEDITION_PHASE_RETURNING
    var recall_btn := Button.new()
    recall_btn.text = "Returning" if returning else _bandpanel.recall_verb(expedition)
    HudStyle.apply_button(recall_btn, "primary")
    recall_btn.tooltip_text = "Heading home — folds workers + provisions back on arrival." if returning \
        else _bandpanel.recall_tooltip(expedition)
    recall_btn.disabled = returning
    recall_btn.pressed.connect(func() -> void: _bandpanel.confirm_recall_expedition(expedition))
    actions.add_child(recall_btn)
    _allocation_panel.add_child(actions)
