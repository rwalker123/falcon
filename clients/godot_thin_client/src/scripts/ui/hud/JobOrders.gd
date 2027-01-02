class_name JobOrders
extends JobSide

## What a job sends: every press that sets, starts, stops, claims or releases, and the signals
## `Hud` relays as commands. It reads through the `JobReads*` parts.

## ⛔ **THE ROUTE BRANCH'S DECLARATION — `grade|pave <faction> <band> <x> <y>`** (arc #532 slice 13),
## relayed by `HudLayer` straight onto `improvement_requested` and formatted by
## `Main.format_improvement`, both unchanged. It is a signal because the command has no other
## emitter, so there is no HudLayer helper to route it through.
##
## **HudLayer relays it WITHOUT the optimistic overlay write** the work row's `⌃` gets: that write is
## keyed to a band's LABOR ROWS and a road has none, so there is nothing to record and nothing to roll
## back. The payload therefore carries no `pending_entity`.
signal road_improvement_requested(payload: Dictionary)

## `abandon <faction> road <x> <y>`, relayed by `HudLayer` onto its own `abandon_requested`. No
## optimistic write: a road has no labor row to shadow.
signal road_abandon_requested(payload: Dictionary)

## **A SHARED WORK STARTED FOR A TRIBE** (`.claude/rules/client/tribe-panel.md`): the picker named the
## tribe, so a road's grade / pave or a tile branch's crew goes out as `tribe_work <f> <b> <branch> <x> <y>
## [<rung>]` through `HudLayer.tribe_command_requested`, never as `build ...` / `assign_labor`. No optimistic
## write: a tribe's work has no labor row on any band until the sim deals it.
signal tribe_command_requested(payload: Dictionary)

## `build <verb> <f> <x> <y>`: the explicit first build of a tile improvement, sent after the no-limit crew line (`Main._on_hud_improvement`).
signal tile_improvement_requested(payload: Dictionary)


## A priority mark / a stop on a source the band works (#871), relayed through HudLayer to `Main`.
signal work_priority_requested(payload: Dictionary)
signal stop_labor_requested(payload: Dictionary)

## A working's job is asked for (`JobController` opens it in the bottom panel).
signal deposit_job_requested(subject_key: String)

## A herd's job is asked for.
signal herd_job_requested(herd_id: String)

## A patch's job is asked for.
signal patch_job_requested(subject_key: String)

## A store's, rack's or monument's job is asked for.
signal tile_job_requested(subject_key: String)

## What a job reads may have moved: a forecast answered, or a command is pending or rolled back.
signal job_data_changed

## A road's job is asked for.
signal road_job_requested(subject_key: String)

var emit_assign_labor_fn: Callable

var _deposit: JobReadsDeposit = null
var _forage: JobReadsForage = null
var _hunt: JobReadsHunt = null
var _reads: JobReads = null
var _road: JobReadsRoad = null
var _tile: JobReadsTile = null

func link(deposit_side: JobReadsDeposit, forage_side: JobReadsForage, hunt_side: JobReadsHunt, reads_side: JobReads, road_side: JobReadsRoad, tile_side: JobReadsTile) -> void:
    _deposit = deposit_side
    _forage = forage_side
    _hunt = hunt_side
    _reads = reads_side
    _road = road_side
    _tile = tile_side


## Issue a labor assignment. Retained on HudLayer because it owns the `assign_labor_requested` emit,
## the optimistic pending-labor write and `_after_pending_change()` — so this stays INDIRECT rather
## than becoming a third signal on this controller.
func _emit_assign_labor(band: Dictionary, kind: String, workers: int, x: int, y: int, herd_id: String,
        floor: float, species: String = "",
        improvement: String = SourceForecast.IMPROVEMENT_NONE,
        kit_id: String = KitRoster.NO_KIT_ID,
        take_species: PackedStringArray = PackedStringArray(),
        move_with_herd: bool = false, leave_kill: bool = false) -> void:
    emit_assign_labor_fn.call(band, kind, workers, x, y, herd_id, floor, species, improvement,
        kit_id, take_species, move_with_herd, leave_kill)


## **A SOURCE THE BAND WORKS IS EDITED LIVE** (#871): its sheet's commit is `Stop working here`, so the
## Max, the floor, the kit (and a patch's take selection) re-send the assignment the moment they change,
## carrying everything the sheet composes. These three are the commit buttons' own emits, lifted so the
## live edit and the first commit cannot send two different lines.
func _send_hunt_assignment(band: Dictionary, herd_id: String, herd_x: int, herd_y: int,
        needs_hunt: bool) -> void:
    _emit_assign_labor(band, SourceForecast.LABOR_KIND_HUNT,
        HudComposeVocab.NEED_ROW_STANDING_HANDS if needs_hunt else _compose.hunt_max(),
        herd_x, herd_y, herd_id, _compose.hunt_floor(), "", _compose.hunt_improvement(),
        _compose.hunt_kit_id(), PackedStringArray(), needs_hunt,
        _hunt.hunt_leaves_kill(band, herd_x, herd_y, _compose.hunt_floor(), needs_hunt))
    var herd := _hunt.live_herd(herd_id, _band_labor.find_world_herd(herd_id))
    _compose.note_row_sent(ComposeState.GROUP_HUNT, _hunt.hunt_row_reading(band, herd),
        _band_labor.has_hunt_row(band, herd_id))

func _send_forage_assignment(band: Dictionary, x: int, y: int) -> void:
    _emit_assign_labor(band, SourceForecast.LABOR_KIND_FORAGE, _compose.forage_max(), x, y, "",
        _compose.forage_floor(), _compose.forage_species(), _compose.forage_improvement(),
        _compose.forage_kit_id(), _compose.forage_take_species())
    _compose.note_row_sent(ComposeState.GROUP_FORAGE,
        _forage.forage_row_reading(band, _selection.tile_info()), _band_labor.has_forage_row(band, x, y))

func _send_deposit_assignment(band: Dictionary, deposit: Dictionary, tile: Vector2i,
        material: String) -> void:
    var named_floor := _compose.deposit_floor() if HudDepositVocab.renews(deposit) \
        else SourceForecast.FLOOR_UNNAMED
    _emit_assign_labor(band, HudConst.LABOR_KIND_EXTRACT, _compose.deposit_max(), tile.x, tile.y, "",
        named_floor, material, SourceForecast.IMPROVEMENT_NONE, _compose.deposit_kit_id())
    _compose.note_row_sent(ComposeState.GROUP_DEPOSIT, _deposit.deposit_row_reading(band, tile, material),
        _band_labor.has_extract_row(band, tile.x, tile.y, material))

## Relay a priority mark for a source the band already works (`Main.format_work_priority`). The sheet's
## priority segment is LIVE on a working source and rides the commit on a new one.
func emit_work_priority(band: Dictionary, _kind: String, x: int, y: int, herd_id: String,
        material: String, level: String) -> void:
    work_priority_requested.emit({
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "band_id": int(band.get("band_id", HudConst.NO_BAND_ID)),
        "x": x, "y": y, "herd_id": herd_id, "material": material,
        "level": HudWorkVocab.work_priority_of(level),
    })

## Relay `Stop working here` (`Main.format_stop_labor`).
func emit_stop_labor(band: Dictionary, kind: String, x: int, y: int, herd_id: String,
        material: String = "") -> void:
    stop_labor_requested.emit({
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "band_id": int(band.get("band_id", HudConst.NO_BAND_ID)),
        "kind": kind,
        "x": x, "y": y, "herd_id": herd_id, "material": material,
        # Not a command token: `Hud._on_stop_labor_requested` drops THIS source's pending assign by it.
        "pending_entity": int(band.get("entity", -1)),
    })

## **OPEN THE SHEET OF A SOURCE THE PLAYER JUST CLICKED ON THE WORK TAB** (issue #877). The row has
## already selected the source (the land, or the herd), so the subject is resolved off the selection:
## the sheet then anchors beside the selection card exactly as the drawer's own button opens it, and the
## per-snapshot refresh finds the selected subject is the composed one and leaves it open.
func open_source_sheet(kind: String, x: int, y: int, herd_id: String, material: String) -> void:
    match kind:
        SourceForecast.LABOR_KIND_FORAGE:
            open_patch_job(_selection.tile_info())
        SourceForecast.LABOR_KIND_HUNT:
            open_herd_job(herd_id)
        HudConst.LABOR_KIND_EXTRACT:
            var working := {}
            for candidate in _deposit.tile_workings(_selection.tile_info()):
                if HudDepositVocab.material_of(candidate) == material \
                        and HudDepositVocab.tile_of(candidate) == Vector2i(x, y):
                    working = candidate
            if working.is_empty():
                working = _band_labor.find_deposit(x, y, material)
            if not working.is_empty():
                _open_deposit_job(JobReadsDeposit.deposit_source_key(working))
        HudConst.LABOR_KIND_TILE:
            # The branch rides the `material` slot, as it does in `pending_key`.
            var picked := _selection.tile_info()
            if int(picked.get("x", -1)) != x or int(picked.get("y", -1)) != y:
                picked = {"x": x, "y": y, "belief": _band_labor.tile_belief_at(x, y)}
            open_tile_job(picked, material)

## **A SHARED WORK ON A TRIBE'S PAGE** opens its job FOR THE TRIBE, where the band's own row opens it for
## the band crewing it. The tribe is pinned for the open and no longer.
func open_tribe_tile_job(tribe_id: int, x: int, y: int, branch: String) -> void:
    _tile.tile_tribe_pin = tribe_id
    var tile_info := _reads.tile_info_at(x, y)
    open_tile_job(tile_info, branch)
    _tile.tile_tribe_pin = HudTribeVocab.NO_TRIBE

## **A REFRESH ALONE IS NOT ENOUGH.** A job ADOPTS the overlay's declaration into the composition, so
## after the drop the rung would stay composed and the job would go on forecasting a build. The
## adoption is withdrawn here, only for this source and this rung.
##
## `improvement` empty (an ordinary crew rollback, which declares nothing) is a plain refresh.
func withdraw_declaration(kind: String, x: int, y: int, herd_id: String,
        improvement: String) -> void:
    # The rolled-back command stated every setting, so the job goes back to the row's.
    _compose.mark_row_stale(kind)
    if improvement != SourceForecast.IMPROVEMENT_NONE:
        if kind == SourceForecast.LABOR_KIND_FORAGE \
                and _compose.forage_key() == _forage.forage_source_key({"x": x, "y": y}) \
                and _compose.forage_improvement() == improvement:
            _compose.set_forage_improvement(SourceForecast.IMPROVEMENT_NONE)
        elif kind == SourceForecast.LABOR_KIND_HUNT and _compose.hunt_key() == herd_id \
                and _compose.hunt_improvement() == improvement:
            _compose.set_hunt_improvement(SourceForecast.IMPROVEMENT_NONE)
    note_job_data()

## A forecast answered, a command is pending or rolled back, or a snapshot landed: what a job reads may
## have moved.
func note_job_data() -> void:
    job_data_changed.emit()

# ---- THE LAND CARD'S DOORS (the rows that open a sheet) --------------------------------------------
#
# A source is opened through the live resolution, never a captured dict.

## Open the sheet a door row stands for. **Everything is re-resolved off the LIVE selection at press
## time** (`live_tile_info` / `_live_deposit`), so a door whose row was drawn a turn ago opens against
## this turn's figures.
## One working's job opens in the bottom panel, not in a sheet.
func _open_deposit_job(subject_key: String) -> void:
    deposit_job_requested.emit(subject_key)

func open_door(meta: String) -> void:
    var parts := HudDisclosureVocab.parse_door_meta(meta)
    if parts.is_empty():
        return
    var kind := String(parts[0])
    var subject := String(parts[1])
    var tile := _selection.tile_info()
    match kind:
        HudDisclosureVocab.DOOR_KIND_FORAGE:
            open_patch_job(_forage.live_tile_info(subject, tile))
        HudDisclosureVocab.DOOR_KIND_DEPOSIT:
            _open_deposit_job(subject)
        HudDisclosureVocab.DOOR_KIND_ROAD:
            open_road_job(tile, int(subject))
        HudDisclosureVocab.DOOR_KIND_TILE:
            open_tile_job(tile, subject)

func open_road_job(tile_info: Dictionary, index: int) -> void:
    if index < 0 or index >= _road.tile_roads(tile_info).size():
        return
    # The rung catalog arrives with the first snapshot; without it no rung can be stated.
    if HudRouteVocab.route_ladder(_topbar.route_rungs()).is_empty():
        push_warning("DrawerComposeController: a road was pressed with no route rung catalog on the wire")
        return
    _road.road_key = ""
    road_job_requested.emit(_road.road_subject(int(tile_info.get("x", -1)), int(tile_info.get("y", -1)), index))

func road_set_band(entity: int) -> void:
    _road.road_tribe_id = HudTribeVocab.NO_TRIBE
    _road.road_band_entity = entity

func road_set_tribe(tribe_id: int) -> void:
    _road.road_tribe_id = tribe_id

## **`Build`**: a tribe's road is shared work (`tribe_work ... route ...`), a band's is `grade|pave`. A
## rung already building sends nothing. `true` when a command went out.
func road_build(facts: Dictionary, verb: String) -> bool:
    var band: Dictionary = facts["band"]
    if verb == RungLadder.route_building_verb(facts["track"]) or band.is_empty():
        return false
    var tribe: Dictionary = facts["tribe"]
    if tribe.is_empty():
        _emit_road_improvement(band, facts["tile_info"], verb)
    else:
        _emit_tribe_command(tribe, HudTribeVocab.COMMAND_WORK, HudTribeVocab.ROAD_BRANCH,
            facts["x"], facts["y"], _road.road_rung_key(verb))
    return true

## **`Stop keeping it`**, only where the keeper is one of the player's bands.
func road_stop(facts: Dictionary) -> void:
    var keeper: Dictionary = facts["keeper"]
    if not keeper.is_empty():
        _emit_road_abandon(keeper, facts["tile_info"])

## **PUT THE ROAD DOWN — `abandon <faction> <x> <y>`, built by `Main.format_abandon`.**
##
## ⛔ **NO BAND TOKEN, AND THAT IS THE SIM'S GRAMMAR RATHER THAN AN OMISSION.** `abandon` names a
## faction and a place; it drops every band of that faction's holding there. The band dict is read for
## its FACTION alone, exactly as `_emit_road_improvement` reads it for the faction beside the band.
func _emit_road_abandon(band: Dictionary, tile_info: Dictionary) -> void:
    var x := int(tile_info.get("x", -1))
    var y := int(tile_info.get("y", -1))
    if x < 0 or y < 0:
        return
    emit_signal("road_abandon_requested", {
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "x": x,
        "y": y,
        # `abandon <f> road <x> <y>` — the bare tile is the patch on that hex (`Main.format_abandon`).
        "road": true,
    })

## **DECLARE A ROUTE RUNG — `grade|pave <faction> <band> <x> <y>`, and the command has not moved.**
##
## ⛔ **THE BAND TOKEN IS THE KEEPER.** A patch's keeper is whoever is already foraging it; a road has
## no work row at all, so who will keep the tile has to be said out loud — and issuing the verb
## declares the job and names the keeper in one act. `Main.IMPROVEMENT_NO_BAND` refuses a payload
## carrying none rather than guessing one, which is why the ladder's rows gate on the acting band.
##
## **IT CARRIES NO `pending_entity`, so no optimistic overlay is written.** That overlay's entries are
## keyed to a band's LABOR ROWS, and a road has none — the declaration lands on the road's own build
## meter, which the next snapshot restates.
func _emit_road_improvement(band: Dictionary, tile_info: Dictionary, verb: String) -> void:
    if verb == SourceForecast.IMPROVEMENT_NONE or band.is_empty():
        return
    var x := int(tile_info.get("x", -1))
    var y := int(tile_info.get("y", -1))
    if x < 0 or y < 0:
        return
    emit_signal("road_improvement_requested", {
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "improvement": verb,
        "band_id": int(band.get("band_id", HudConst.NO_BAND_ID)),
        "x": x,
        "y": y,
    })

# ---- THE TILE CARD'S TILE-BRANCH DOORS (belief's monument, food stores' pit, ...) ----------------
#
# ⛔ **NOTHING HERE NAMES A BRANCH.** One row model per `source_kind == "tile"` branch the catalog carries
# and the card offers, its words (rung, noun, lesson, site term) read off the rung rows by `HudTileVocab`.
# The branch's row on the card is its door: pressing it opens the branch's job (`open_tile_job`), whose
# `Build` is the crew line that also PLACES the improvement. A branch is offered when its first buildable
# rung's lesson is known or the tile already holds an improvement of it, so a fresh game's card carries
# neither; a tile that fails the site term keeps the row as a plain readout and states the reason on its
# hover.

## **OPEN A STORE'S, RACK'S OR MONUMENT'S JOB** in the bottom panel: what stands there, or the first
## build on ground that takes one. A hex with neither opens nothing.
func open_tile_job(tile_info: Dictionary, branch: String) -> void:
    var x := int(tile_info.get("x", -1))
    var y := int(tile_info.get("y", -1))
    if not _tile.has_store_page(x, y, branch) and not _tile.tile_build_available(tile_info, branch):
        return
    # Each opening starts on the band that works it.
    _compose.reset_tile_source()
    _tile.seed_tile(x, y, branch)
    tile_job_requested.emit(JobReadsTile.tile_job_subject(x, y, branch))

## A band picked on a job's `Who`: the keeper to be, or whom the first build is for.
func tile_set_band(facts: Dictionary, entity: int) -> void:
    if bool(facts["standing"]):
        _tile.page_who_tribe = HudTribeVocab.NO_TRIBE
        _tile.page_who_band = entity
    else:
        _tile.tile_tribe_id = HudTribeVocab.NO_TRIBE
        _compose.set_tile_band(entity)

func tile_set_tribe(facts: Dictionary, tribe_id: int) -> void:
    if bool(facts["standing"]):
        _tile.page_who_tribe = tribe_id
    else:
        _tile.tile_tribe_id = tribe_id

## **`Build`**: the tribe's shared work with the rung NAMED (a work with no rung only places the branch's
## root and declares nothing), else the band's first build.
func tile_first_build(facts: Dictionary) -> bool:
    if bool(facts["too_few"]) or not (facts["refusal"] as Dictionary).is_empty():
        return false
    var x: int = facts["x"]
    var y: int = facts["y"]
    var tribe: Dictionary = facts["tribe"]
    if not tribe.is_empty():
        _emit_tribe_command(tribe, HudTribeVocab.COMMAND_WORK, facts["branch"], x, y, facts["rung_key"])
    else:
        _send_first_build(facts["band"], x, y, facts["branch"], facts["verb"])
    return true

## **A BAND'S FIRST BUILD HERE, WITH NO LIMIT ON ITS CREW**: `assign_labor <f> <band> tile <branch> <x> <y> 0` (a staffed row at 0 has
## no Max - the sim sends the workers - and declares the branch's first rung), then the explicit `build <verb> <f> <x> <y>` naming it.
func _send_first_build(band: Dictionary, x: int, y: int, branch: String, verb: String) -> void:
    _emit_assign_labor(band, HudConst.LABOR_KIND_TILE, 0, x, y, "", SourceForecast.FLOOR_UNNAMED, branch)
    tile_improvement_requested.emit({
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)), "improvement": verb, "x": x, "y": y})

func tile_fetch(facts: Dictionary) -> void:
    var band := _band_labor.panel_band()
    if _supply != null and not band.is_empty():
        _supply.open_fetch(band, facts["x"], facts["y"], facts["branch"])

## `Stop`: the tribe's shared work, else the keeping band's row.
func tile_stop(facts: Dictionary) -> void:
    var x: int = facts["x"]
    var y: int = facts["y"]
    var keeper: Dictionary = facts["keeper"]
    if not (facts["work"] as Dictionary).is_empty():
        _emit_tribe_command(facts["tribe"], HudTribeVocab.COMMAND_STOP, facts["branch"], x, y, "")
    elif not keeper.is_empty():
        emit_tile_stop(keeper, x, y, facts["branch"])

## `Send workers` / `Take over`: the owning tribe, else the owning band, else whoever is picked.
func tile_keep_up(facts: Dictionary) -> void:
    var x: int = facts["x"]
    var y: int = facts["y"]
    var branch := String(facts["branch"])
    var members: Array = facts["owner_members"]
    var owner_band: Dictionary = facts["owner_band"]
    if not members.is_empty():
        _emit_tribe_command(_reads.tribe_ctx_of(members), HudTribeVocab.COMMAND_WORK, branch, x, y, "")
    elif not owner_band.is_empty():
        _send_workers_band(owner_band, x, y, branch)
    else:
        _send_workers_for_picked(x, y, branch)

# ---- WHAT STANDS ON ONE TILE IMPROVEMENT ----------------------------------------------------------------

## A band looks after it: the no-limit crew line, the same one the build sheet sends (the improvement stands, so nothing is declared).
func _send_workers_band(band: Dictionary, x: int, y: int, branch: String) -> void:
    _emit_assign_labor(band, HudConst.LABOR_KIND_TILE, 0, x, y, "", SourceForecast.FLOOR_UNNAMED, branch)

func _send_workers_for_picked(x: int, y: int, branch: String) -> void:
    var bands: Array = _band_labor.current_player_bands()
    if _tile.page_who_tribe != HudTribeVocab.NO_TRIBE:
        var members: Array = TribeRoster.members(bands, _tile.page_who_tribe)
        if not members.is_empty():
            _emit_tribe_command(_reads.tribe_ctx_of(members), HudTribeVocab.COMMAND_WORK, branch, x, y, "")
            return
    var band := _tile.picked_keeper_band()
    if not band.is_empty():
        _send_workers_band(band, x, y, branch)

func _emit_tribe_command(ctx: Dictionary, action: String, branch: String, x: int, y: int, rung: String) -> void:
    if ctx.is_empty():
        return
    tribe_command_requested.emit({
        HudTribeVocab.ACTION_KEY: action,
        "faction": int(ctx.get("faction", HudConst.PLAYER_FACTION_ID)),
        "band_id": int(ctx.get("band_id", HudConst.NO_BAND_ID)),
        "branch": branch, "x": x, "y": y, "rung": rung,
    })

## `stop_labor <f> <band> <branch> <x> <y>` -- `Main.site_address` leads a tile improvement with its branch.
func emit_tile_stop(band: Dictionary, x: int, y: int, branch: String) -> void:
    stop_labor_requested.emit({
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "band_id": int(band.get("band_id", HudConst.NO_BAND_ID)),
        "kind": HudConst.LABOR_KIND_TILE,
        "x": x, "y": y, "herd_id": "", "material": "", "branch": branch,
        # Not a command token: `Hud._on_stop_labor_requested` drops THIS row's pending assign by it
        # (key rebuilt with the branch in the material slot, as `_emit_assign_labor` filed it).
        "pending_entity": int(band.get("entity", -1)),
    })


# ---- THE TILE CARD'S DEPOSIT DOORS (issue #650) -------------------------------------------------
#
# **WHAT REPLACED IT IS THE THREE SURFACES THIS CLIENT ALREADY HAS**, one per question:
#   • *what is on this ground* — a `Key: value` ROW per material on the tile card itself
#     (`HudDepositVocab.deposit_lines`, rendered by `SubjectDrawerController._tile_terrain_lines`);
#   • *put a crew on it* — the two COMPOSE SHEETS below, the forage sheet's own spine;
#   • *take it up a rung* — the shared `RungLadder` TRACK, on the Work board where `cultivate` and
#     `sow` are pressed.
#
# ⛔ **ONE SHEET PER *WORKING*, AND THE DOOR IS THE WORKING'S OWN ROW.** The registry key is
# `(tile, material)`: a wooded highland carries timber AND rock, and putting foresters on the timber
# is not putting diggers on the rock. So each material's row on the tile card is a door to a sheet
# about ONE working. A single door for the pair is exactly the tile-keyed collapse the `material`
# field exists to prevent.
#
# The word "quarry" is one rung of one branch, so a working's crew is `Foresters` or `Diggers`.

## The dial moving under the pointer: the composition only, nothing sent.
func deposit_drag_floor(floor: float) -> void:
    _compose.set_deposit_floor(floor)

## **THE PRESSES.** A working the band holds sends each change at once; a new one keeps it until
## `deposit_start`. All of them read the composition `deposit_facts` wrote.
func deposit_set_floor(facts: Dictionary, floor: float) -> void:
    _compose.set_deposit_floor(floor)
    if bool(facts["is_working"]):
        _send_deposit_assignment(facts["band"], facts["deposit"], facts["tile"], facts["material"])

func deposit_set_priority(facts: Dictionary, level: String) -> void:
    _compose.set_deposit_priority(level)
    if bool(facts["is_working"]):
        var tile: Vector2i = facts["tile"]
        _compose.hold_priority(ComposeState.GROUP_DEPOSIT, facts["band"])
        emit_work_priority(facts["band"], HudConst.LABOR_KIND_EXTRACT, tile.x, tile.y, "",
            facts["material"], level)

func deposit_set_max(facts: Dictionary, count: int) -> void:
    _compose.set_deposit_max(count)
    if bool(facts["is_working"]):
        _send_deposit_assignment(facts["band"], facts["deposit"], facts["tile"], facts["material"])

func deposit_set_kit(facts: Dictionary, kit_id: String) -> void:
    _compose.set_deposit_kit_id(kit_id)
    if bool(facts["is_working"]):
        _send_deposit_assignment(facts["band"], facts["deposit"], facts["tile"], facts["material"])

func deposit_set_band(entity: int) -> void:
    _compose.set_deposit_band(entity)

## `Start`: the assignment, then its priority where it is not Normal.
func deposit_start(facts: Dictionary) -> void:
    var tile: Vector2i = facts["tile"]
    _send_deposit_assignment(facts["band"], facts["deposit"], tile, facts["material"])
    if _compose.deposit_priority() != HudWorkVocab.WORK_PRIORITY_NORMAL:
        _compose.hold_priority(ComposeState.GROUP_DEPOSIT, facts["band"])
        emit_work_priority(facts["band"], HudConst.LABOR_KIND_EXTRACT, tile.x, tile.y, "",
            facts["material"], _compose.deposit_priority())

## Drops what was composed for a working, as closing a sheet does.
func deposit_forget() -> void:
    _compose.reset_deposit_source()

func deposit_stop(facts: Dictionary) -> void:
    var tile: Vector2i = facts["tile"]
    emit_stop_labor(facts["band"], HudConst.LABOR_KIND_EXTRACT, tile.x, tile.y, "", facts["material"])

## `Crew it yourself` takes this stand back from the leader; `Let the elders` gives it.
func deposit_release(facts: Dictionary) -> void:
    var tile: Vector2i = facts["tile"]
    _orders.send_release(facts["band"], facts["material"], {"x": tile.x, "y": tile.y})

func deposit_claim(facts: Dictionary, whole: bool = false) -> void:
    var tile: Vector2i = facts["tile"]
    _orders.send_claim(facts["band"], facts["material"], {} if whole else {"x": tile.x, "y": tile.y})

func deposit_open_order(facts: Dictionary) -> void:
    _orders.open_sheet(facts["band"], facts["material"])

## The dial moving under the pointer: the composition only, nothing sent.
func herd_drag_floor(floor: float) -> void:
    _compose.set_hunt_floor(floor)

## **THE PRESSES.** A herd the band hunts sends each change at once; a new one keeps it until
## `herd_start`. All of them read the composition `herd_facts` wrote.
func _herd_resend(facts: Dictionary, needs_hunt: bool) -> void:
    if bool(facts["is_working"]):
        _send_hunt_assignment(facts["band"], facts["herd_id"], facts["x"], facts["y"], needs_hunt)

func herd_set_floor(facts: Dictionary, floor: float) -> void:
    _compose.set_hunt_floor(floor)
    _herd_resend(facts, facts["needs_hunt"])

func herd_set_priority(facts: Dictionary, level: String) -> void:
    _compose.set_hunt_priority(level)
    if bool(facts["is_working"]):
        _compose.hold_priority(ComposeState.GROUP_HUNT, facts["band"])
        emit_work_priority(facts["band"], SourceForecast.LABOR_KIND_HUNT, facts["x"], facts["y"],
            facts["herd_id"], "", level)

func herd_set_max(facts: Dictionary, count: int) -> void:
    _compose.set_hunt_max(count)
    _herd_resend(facts, facts["needs_hunt"])

func herd_set_kit(facts: Dictionary, kit_id: String) -> void:
    _compose.set_hunt_kit_id(kit_id)
    _herd_resend(facts, facts["needs_hunt"])

func herd_set_leave_kill(facts: Dictionary, on: bool) -> void:
    _compose.set_hunt_leave_kill(on)
    _herd_resend(facts, facts["needs_hunt"])

func herd_set_move_camp(facts: Dictionary, on: bool) -> void:
    _compose.set_hunt_move_with_herd(on)
    _herd_resend(facts, on and bool(facts["migratory"]))

func herd_set_band(entity: int) -> void:
    _compose.set_hunt_band(entity)

## `Start`: the assignment, then its priority where it is ranked and holds standing hands.
func herd_start(facts: Dictionary) -> void:
    var needs_hunt: bool = facts["needs_hunt"]
    _send_hunt_assignment(facts["band"], facts["herd_id"], facts["x"], facts["y"], needs_hunt)
    if not needs_hunt and _compose.hunt_priority() != HudWorkVocab.WORK_PRIORITY_NORMAL:
        _compose.hold_priority(ComposeState.GROUP_HUNT, facts["band"])
        emit_work_priority(facts["band"], SourceForecast.LABOR_KIND_HUNT, facts["x"], facts["y"],
            facts["herd_id"], "", _compose.hunt_priority())

## Drops what was composed for a herd, as closing a sheet does.
func herd_forget() -> void:
    _compose.reset_hunt_source()

func herd_stop(facts: Dictionary) -> void:
    emit_stop_labor(facts["band"], SourceForecast.LABOR_KIND_HUNT, facts["x"], facts["y"],
        facts["herd_id"])

## `Crew it yourself` takes this herd back from the leader; `Let the elders` gives it.
func herd_release(facts: Dictionary) -> void:
    _orders.send_release(facts["band"], String((facts["order_info"] as Dictionary)["kind"]),
        {"herd_id": facts["herd_id"]})

func herd_claim(facts: Dictionary) -> void:
    _orders.send_claim(facts["band"], String((facts["order_info"] as Dictionary)["kind"]),
        {"herd_id": facts["herd_id"]})

func herd_open_order(facts: Dictionary) -> void:
    _orders.open_sheet(facts["band"], String((facts["order_info"] as Dictionary)["kind"]))

## **OPEN A HERD'S JOB** in the bottom panel; a herd it cannot be shown for closes it again.
func open_herd_job(herd_id: String) -> void:
    if herd_id == "":
        return
    herd_job_requested.emit(herd_id)

## The dial moving under the pointer: the composition only, nothing sent.
func patch_drag_floor(floor: float) -> void:
    _compose.set_forage_floor(floor)

## **THE PRESSES.** A patch the band works sends each change at once; a new one keeps it until
## `patch_start`. All of them read the composition `patch_facts` wrote.
func _patch_resend(facts: Dictionary) -> void:
    if bool(facts["is_working"]):
        _send_forage_assignment(facts["band"], facts["x"], facts["y"])

func patch_set_floor(facts: Dictionary, floor: float) -> void:
    _compose.set_forage_floor(floor)
    _patch_resend(facts)

func patch_set_priority(facts: Dictionary, level: String) -> void:
    _compose.set_forage_priority(level)
    if bool(facts["is_working"]):
        _compose.hold_priority(ComposeState.GROUP_FORAGE, facts["band"])
        emit_work_priority(facts["band"], SourceForecast.LABOR_KIND_FORAGE, facts["x"], facts["y"],
            "", "", level)

func patch_set_max(facts: Dictionary, count: int) -> void:
    _compose.set_forage_max(count)
    _patch_resend(facts)

func patch_set_kit(facts: Dictionary, kit_id: String) -> void:
    _compose.set_forage_kit_id(kit_id)
    _patch_resend(facts)

func patch_set_band(entity: int) -> void:
    _compose.set_forage_band(entity)

## One plant on or off; the last one on stays.
func patch_toggle_take(facts: Dictionary, species: String) -> void:
    if _compose.toggle_forage_take_species(species, _forage.take_basket_keys(facts["basket"])):
        _patch_resend(facts)

## The crop a composed build commits the ground to.
func patch_set_crop(facts: Dictionary, species: String) -> void:
    _compose.set_forage_species(species)
    _patch_resend(facts)

## The crop named on a rung being declared, so a later change re-sends it and not the old pick.
func patch_note_declared(rung: String, species: String) -> void:
    _compose.set_forage_improvement(rung)
    _compose.set_forage_species(species)

## `Start`: the assignment, then its priority where it is ranked.
func patch_start(facts: Dictionary) -> void:
    _send_forage_assignment(facts["band"], facts["x"], facts["y"])
    if _compose.forage_priority() != HudWorkVocab.WORK_PRIORITY_NORMAL:
        _compose.hold_priority(ComposeState.GROUP_FORAGE, facts["band"])
        emit_work_priority(facts["band"], SourceForecast.LABOR_KIND_FORAGE, facts["x"], facts["y"],
            "", "", _compose.forage_priority())

## Drops what was composed for a patch, as closing a sheet does.
func patch_forget() -> void:
    _compose.reset_forage_source()

func patch_stop(facts: Dictionary) -> void:
    emit_stop_labor(facts["band"], SourceForecast.LABOR_KIND_FORAGE, facts["x"], facts["y"], "")

## `Crew it yourself` takes this patch back from the leader; `Let the elders` gives it.
func patch_release(facts: Dictionary) -> void:
    _orders.send_release(facts["band"], String((facts["order_info"] as Dictionary)["kind"]),
        {"x": facts["x"], "y": facts["y"]})

func patch_claim(facts: Dictionary) -> void:
    _orders.send_claim(facts["band"], String((facts["order_info"] as Dictionary)["kind"]),
        {"x": facts["x"], "y": facts["y"]})

func patch_open_order(facts: Dictionary) -> void:
    _orders.open_sheet(facts["band"], String((facts["order_info"] as Dictionary)["kind"]))

## **OPEN A PATCH'S JOB** in the bottom panel.
func open_patch_job(tile_info: Dictionary) -> void:
    if not _forage.forage_compose_available(tile_info):
        return
    patch_job_requested.emit(_forage.patch_subject(tile_info))
