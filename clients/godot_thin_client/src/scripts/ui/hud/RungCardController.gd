class_name RungCardController
extends RefCounted

## **A job's rung presses**: the declaration of a next rung, its crop, a pen's next ring, a working's
## next step and a tile branch's work, with the commands' payloads. It draws nothing; `Hud` builds one and
## the job panel and `BandPanelController` share it.

signal improvement_requested(payload: Dictionary)
signal crop_chosen(band: Dictionary, model: Dictionary, species: String)
signal extend_pen_requested(payload: Dictionary)
signal unqueue_requested(payload: Dictionary)
## A tile branch's rung was pressed for a TRIBE (the `Band:` picker named it), so it joins the tribe's
## shared works instead of one band's row: `{action: "work", faction, band_id, branch, x, y, rung}` - relayed
## as `HudLayer.tribe_command_requested` and spelled `tribe_work <f> <b> <branch> <x> <y> [<rung>]`.
signal tribe_work_requested(payload: Dictionary)

var _band_labor: HudBandLaborState = null
var _topbar: FactionReadouts = null

func _init(band_labor: HudBandLaborState, topbar: FactionReadouts) -> void:
    _band_labor = band_labor
    _topbar = topbar

func _player_knowledge() -> Dictionary:
    return _topbar.faction_tracks(HudConst.PLAYER_FACTION_ID) if _topbar != null else {}

func _knowledge_labels() -> Dictionary:
    return _topbar.knowledge_labels() if _topbar != null else {}

# ---- the plant / animal declaration ---------------------------------------------------------------

## **THE DECLARATION** — the verb the source's chosen rung names, on the source the row already stands
## for. It sends the verb and nothing else; `workers` / `floor` / `pending_entity` ride the payload for
## the relay's optimistic write and are not command tokens.
func _emit_ready_declaration(band: Dictionary, model: Dictionary, rung: String) -> void:
    if rung == SourceForecast.IMPROVEMENT_NONE:
        return
    var herd_id := String(model.get("herd_id", ""))
    # A herd's rung is addressed at its LIVE tile; the model's `x`/`y` are the assignment's launch-time
    # ones, which a migrated herd has left.
    var live := _band_labor.find_world_herd(herd_id) if herd_id != "" else {}
    improvement_requested.emit({
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "improvement": rung,
        "kind": String(model.get("kind", "")),
        "x": int(live.get("x", model.get("x", -1))),
        "y": int(live.get("y", model.get("y", -1))),
        "herd_id": herd_id,
        # The source's CURRENT crew, floor, kit and migration flag, restated so the overlay's row is
        # this row: the pending entry REPLACES the merged row it shadows.
        "workers": int(model.get("workers", 0)),
        # …and the player's Max, which is what a staffed row's pending entry states.
        "max_workers": int(model.get("max_workers", 0)),
        "floor": float(model.get("floor", SourceForecast.DEFAULT_HARVEST_FLOOR)),
        "kit_id": String(model.get("kit_id", KitRoster.NO_KIT_ID)),
        "move_with_herd": bool(model.get("move_with_herd", false)),
        "leave_kill": bool(model.get("leave_kill", false)),
        "pending_entity": int(band.get("entity", -1)),
    })

## **THE STOP** — stop the build on a site: `unqueue`, which means *stop this build* now that builds join
## the site's crew (there is no queue to leave). The payload is the site chip's, key for key, so
## `Main.format_unqueue` and the optimistic relay serve every control without knowing which one stopped it.
func emit_unqueue(band: Dictionary, model: Dictionary) -> void:
    unqueue_requested.emit({
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "x": int(model.get("x", -1)),
        "y": int(model.get("y", -1)),
        "herd_id": String(model.get("herd_id", "")),
        # The site's address halves (`Main.site_address`): a working carries its material and a road
        # says it is a road, or the server reads the bare tile as the PATCH on that hex.
        "material": String(model.get("material", "")),
        # A tile-kind improvement is addressed by its branch, which leads (`Main.site_address`).
        "branch": String(model.get("branch", "")),
        "road": bool(model.get("road", false)),
        # The optimistic half's two keys, neither a command token.
        "kind": String(model.get("kind", "")),
        "pending_entity": int(band.get("entity", -1)),
    })

# ---- the ring card ---------------------------------------------------------------------------------

## `extend_pen <faction> <x> <y>`, at the pen's anchor tile (the herd's own). Names no band.
func _emit_extend_pen(band: Dictionary, herd: Dictionary) -> void:
    var x := int(herd.get("x", -1))
    var y := int(herd.get("y", -1))
    if x < 0 or y < 0:
        return
    extend_pen_requested.emit({
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "x": x,
        "y": y,
    })

# ---- a job's own presses ----------------------------------------------------------------------------

## `Build` on a herd's next rung, `Cancel` on the one in hand, and the pen's next ring: the track's
## presses on a job's row (`model` is the source's work row).
func declare_source(band: Dictionary, model: Dictionary, rung: String) -> void:
    _emit_ready_declaration(band, model, rung)

## A plant rung with its crop named: the crop first and the rung second, as the card's crop step sends them.
func declare_crop(band: Dictionary, model: Dictionary, rung: String, species: String) -> void:
    crop_chosen.emit(band, model, species)
    _emit_ready_declaration(band, model, rung)

func extend_pen(band: Dictionary, herd: Dictionary) -> void:
    _emit_extend_pen(band, herd)

func max_builders_by_rung() -> Dictionary:
    return _max_builders_by_rung()

# ---- the deposit track -----------------------------------------------------------------------------

## The deposit branches' catalog as ordered rows, `[]` before any snapshot has arrived.
func deposit_ladder() -> Array[Dictionary]:
    return HudDepositVocab.deposit_ladder(_topbar.deposit_rungs() if _topbar != null else [])

## The site halves a deposit's `unqueue` names: the `(tile, material)` pair off the `deposits` row.
## `Build` on a working's next step, and `Cancel` on the one in hand: the track's two presses.
func declare_deposit(band: Dictionary, deposit: Dictionary, verb: String) -> void:
    _emit_deposit_declaration(band, deposit, verb)

func cancel_deposit(band: Dictionary, deposit: Dictionary) -> void:
    emit_unqueue(band, _deposit_unqueue_model(deposit))

func _deposit_unqueue_model(deposit: Dictionary) -> Dictionary:
    var tile := HudDepositVocab.tile_of(deposit)
    return {"x": tile.x, "y": tile.y, "herd_id": "", "material": HudDepositVocab.material_of(deposit),
        "kind": HudConst.LABOR_KIND_EXTRACT}

## `fell|coppice|quarry <faction> <x> <y> <material>`. The pair is read off the `deposits` row itself,
## never a label: one hex holds two workings, so a press that lost the material would raise the other.
func _emit_deposit_declaration(band: Dictionary, deposit: Dictionary, verb: String) -> void:
    if verb == SourceForecast.IMPROVEMENT_NONE or band.is_empty():
        return
    var tile := HudDepositVocab.tile_of(deposit)
    if tile.x < 0 or tile.y < 0:
        return
    var material := HudDepositVocab.material_of(deposit)
    if material == HudDepositVocab.MATERIAL_NONE:
        return
    improvement_requested.emit({
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "improvement": verb,
        "kind": HudConst.LABOR_KIND_EXTRACT,
        "x": tile.x,
        "y": tile.y,
        "material": material,
        "herd_id": "",
    })

# ---- the tile-branch track -------------------------------------------------------------------------

## The tile-sourced branches' catalog rows, `[]` before any snapshot has arrived.
func tile_ladder() -> Array[Dictionary]:
    return HudTileVocab.tile_ladder(_topbar.ladder_rungs() if _topbar != null else [])

## A rung of a tile branch pressed: the band's declaration, or the tribe's shared work.
func declare_tile(band: Dictionary, x: int, y: int, verb: String, branch: String,
        tribe: Dictionary = {}) -> void:
    _emit_tile_declaration(band, x, y, verb, branch, tribe)

## Stop building on a tile: the tribe's shared work, else the band's queued row.
func cancel_tile(band: Dictionary, x: int, y: int, branch: String, tribe: Dictionary = {}) -> void:
    if not tribe.is_empty():
        _emit_tribe_work(tribe, branch, x, y, "", HudTribeVocab.COMMAND_STOP)
        return
    emit_unqueue(band, {"x": x, "y": y, "herd_id": "", "branch": branch,
        "material": branch, "kind": HudConst.LABOR_KIND_TILE})

## The rows of one tile branch's track on one hex -- what the card renders, and what a harness re-asks of
## a drawn `⌃` to prove its press opens something.
func tile_track_rows(band: Dictionary, tile_info: Dictionary, branch: String,
        crew: int) -> Array[Dictionary]:
    var ladder := tile_ladder()
    var x := int(tile_info.get("x", -1))
    var y := int(tile_info.get("y", -1))
    var row := _band_labor.tile_improvement_at(x, y, branch)
    var site := HudTileVocab.site_of(row, ladder, branch, x, y)
    # A Work-tab row has no land card behind it: the belief standing on the tile comes off the map's
    # lookup (a tile with none has no entry, which reads as zero).
    if not tile_info.has("belief"):
        tile_info = tile_info.duplicate()
        tile_info["belief"] = _band_labor.tile_belief_at(x, y)
    return RungLadder.tile_track(site, ladder, _player_knowledge(), _knowledge_labels(), crew,
        tile_info, SourceForecast.build_crew_staffed(row, SourceForecast.BARE_SOURCE_PREFIX), band)

## `build <verb> <faction> <x> <y>` -- a tile improvement names a bare tile (its crew is the site crew, so
## no band token). It carries no `pending_entity`: the declaration lands on the improvement's own meter.
func _emit_tile_declaration(band: Dictionary, x: int, y: int, verb: String, branch: String = "",
        tribe: Dictionary = {}) -> void:
    if verb == SourceForecast.IMPROVEMENT_NONE or band.is_empty() or x < 0 or y < 0:
        return
    if not tribe.is_empty():
        # `tribe_work <f> <b> <branch> <x> <y> <branch>:<rung>` - the rung id is the catalog's own key.
        _emit_tribe_work(tribe, branch, x, y, rung_key_of_verb(branch, verb))
        return
    improvement_requested.emit({
        "faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "improvement": verb,
        "kind": HudConst.LABOR_KIND_TILE,
        "x": x,
        "y": y,
        "herd_id": "",
    })

## The catalog's rung key (`<branch>:<rung>`) for the rung a verb raises on a tile branch, `""` when the
## catalog names none.
func rung_key_of_verb(branch: String, verb: String) -> String:
    for entry in tile_ladder():
        if HudDepositVocab.catalog_branch(entry) == branch and HudDepositVocab.catalog_verb(entry) == verb:
            return HudDepositVocab.catalog_rung_key(entry)
    return ""

func _emit_tribe_work(tribe: Dictionary, branch: String, x: int, y: int, rung: String,
        action: String = HudTribeVocab.COMMAND_WORK) -> void:
    tribe_work_requested.emit({
        HudTribeVocab.ACTION_KEY: action,
        "faction": int(tribe.get("faction", HudConst.PLAYER_FACTION_ID)),
        "band_id": int(tribe.get("band_id", HudConst.NO_BAND_ID)),
        "branch": branch, "x": x, "y": y, "rung": rung,
    })

## The rung catalog's builder caps - what the "Take it to..." card reads "up to N builders at once" from.
func _max_builders_by_rung() -> Dictionary:
    return RungLadder.max_builders_by_rung(_topbar.ladder_rungs() if _topbar != null else [])
