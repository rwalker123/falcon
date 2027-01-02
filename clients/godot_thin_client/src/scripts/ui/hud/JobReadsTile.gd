class_name JobReadsTile
extends JobSide

## What a hex's builds and stores read, and which band and people they are set to.

## `12,7:belief` -- one tile improvement's compose subject key. The branch is half of it.
const TILE_BRANCH_SUBJECT_KEY_FORMAT := "%d,%d:%s"

var tile_tribe_id: int = HudTribeVocab.NO_TRIBE

## The tribe a shared work's row opened the tile sheet for, only while that sheet is being opened.
var tile_tribe_pin: int = HudTribeVocab.NO_TRIBE

## Whom a nobody's store is looked after for: a tribe id, else a band's entity (`page_who_band`).
var page_who_tribe: int = HudTribeVocab.NO_TRIBE
var page_who_band: int = ComposeState.NO_BAND_ENTITY

var _reads: JobReads = null

func link(reads_side: JobReads) -> void:
    _reads = reads_side


## The branches this tile's card states, as row models. `[]` on an unseen hex and before the catalog has
## arrived. Each model: `branch`, `row_key` (the card row that states it), `rung_name` (the rung the tile
## stands at), `crew` (every player band's hands on it), `refusal` (`{short, long}` of a site term the
## tile fails, `{}` if it suits) and `door` (the row opens the branch's job: something of ours stands
## there, or a first build can be offered).
func tile_branch_models(tile_info: Dictionary) -> Array[Dictionary]:
    var models: Array[Dictionary] = []
    if _topbar == null:
        return models
    var x := int(tile_info.get("x", -1))
    var y := int(tile_info.get("y", -1))
    if x < 0 or y < 0 or _selectioncard.tile_contents_unseen(tile_info):
        return models
    var ladder := HudTileVocab.tile_ladder(_topbar.ladder_rungs())
    var knowledge := _reads.player_knowledge()
    for branch in HudTileVocab.branches(ladder):
        var crew := _band_labor.tile_crew_total(x, y, branch)
        var improvement := _band_labor.tile_improvement_at(x, y, branch)
        var builders := SourceForecast.build_crew_staffed(improvement, SourceForecast.BARE_SOURCE_PREFIX)
        var holds := _band_labor.tile_rows_held(x, y, branch) > HudTileVocab.CREW_NONE \
            or not improvement.is_empty()
        if not HudTileVocab.is_offered(ladder, branch, knowledge, holds):
            continue
        var entry := HudTileVocab.first_buildable(ladder, branch)
        if entry.is_empty():
            continue
        var card_store := store_card_row(x, y, branch)
        models.append({
            "branch": branch,
            "row_key": String(card_store["name"]) if not card_store.is_empty() \
                else HudTileVocab.readout_row_key(entry, _topbar.ladder_branches()),
            "rung_name": String(card_store["value"]) if not card_store.is_empty() \
                else HudTileVocab.standing_rung_name(ladder, branch, improvement, x, y),
            # EVERYONE ON THE IMPROVEMENT: the hands on its row plus the builders the sim staffed on its build.
            "crew": HudWorkVocab.site_crew(crew, builders),
            "crew_words": HudWorkVocab.site_crew_words(crew, builders, HudWorkVocab.TILE_CREW_NOUN),
            "refusal": HudTileVocab.site_refusal(entry, tile_info),
            "verb": HudDepositVocab.catalog_verb(entry),
            "build_name": HudDepositVocab.catalog_display_name(entry),
            "store_row": not card_store.is_empty(),
            "door": tile_build_available(tile_info, branch) or has_store_page(x, y, branch),
        })
    return models

## Can a first build be offered on this tile improvement? A real tile, a band to spend, a branch the
## catalog carries a buildable rung for, and ground that meets the branch's site term.
func tile_build_available(tile_info: Dictionary, branch: String) -> bool:
    if tile_info.is_empty() or _topbar == null or _reads.resolve_assign_band().is_empty():
        return false
    if int(tile_info.get("x", -1)) < 0 or int(tile_info.get("y", -1)) < 0 \
            or _selectioncard.tile_contents_unseen(tile_info):
        return false
    var ladder := HudTileVocab.tile_ladder(_topbar.ladder_rungs())
    var entry := HudTileVocab.first_buildable(ladder, branch)
    return not entry.is_empty() and HudTileVocab.site_refusal(entry, tile_info).is_empty()

## `tile:12,7:belief` -- one tile improvement's job subject.
static func tile_job_subject(x: int, y: int, branch: String) -> String:
    return JobReads.JOB_VOCAB.TILE_SUBJECT + TILE_BRANCH_SUBJECT_KEY_FORMAT % [x, y, branch]

## Whether the improvement at (x, y, branch) is one of ours that stands, is being built or is falling in.
func has_store_page(x: int, y: int, branch: String) -> bool:
    return not tile_standing_facts(x, y, branch).is_empty()

## A job already composing this hex keeps its pick; a new one starts on the band that works it.
func seed_tile(x: int, y: int, branch: String) -> void:
    if _band_labor == null:
        return
    var subject_key := TILE_BRANCH_SUBJECT_KEY_FORMAT % [x, y, branch]
    var resolved := _reads.band_working_source(func(candidate: Dictionary) -> bool:
        return _band_labor.has_tile_row(candidate, x, y, branch))
    if _compose.tile_key() != subject_key:
        _compose.begin_tile_source(subject_key,
            int(resolved.get("entity", ComposeState.NO_BAND_ENTITY)))
        _seed_tile_tribe(x, y, branch, resolved)
    elif tile_tribe_pin != HudTribeVocab.NO_TRIBE:
        tile_tribe_id = tile_tribe_pin

## **THE JOB'S FACTS**: `tile_standing_facts` with its picker rows, else the first build's; `{}` once
## neither can be shown. `standing` tells the two apart.
func tile_facts(subject: String) -> Dictionary:
    if _band_labor == null or _topbar == null:
        return {}
    var parts := subject.trim_prefix(JobReads.JOB_VOCAB.TILE_SUBJECT).split(":", true, 1)
    var at := parts[0].split(",")
    if parts.size() < 2 or at.size() < 2:
        return {}
    var x := int(at[0])
    var y := int(at[1])
    var branch := String(parts[1])
    # A tribe picked for another store that no band belongs to now is no pick.
    if page_who_tribe != HudTribeVocab.NO_TRIBE \
            and TribeRoster.members(_band_labor.current_player_bands(), page_who_tribe).is_empty():
        page_who_tribe = HudTribeVocab.NO_TRIBE
    var standing: Dictionary = _supply.store_view(x, y, branch) if _supply != null else {}
    if not standing.is_empty():
        return _standing_job_facts(standing, x, y, branch)
    return _first_build_facts(x, y, branch)

func _standing_job_facts(view: Dictionary, x: int, y: int, branch: String) -> Dictionary:
    var out := view.duplicate()
    var who: Array = []
    var who_name := ""
    if bool(out["picker"]):
        var bands: Array = _band_labor.current_player_bands()
        var band := picked_keeper_band()
        who = _reads.who_rows(band, page_who_tribe, x, y)
        who_name = TribePicker.face_of(bands, band, page_who_tribe)
    var tile := _reads.tile_info_at(x, y)
    out.merge({"standing": true, "tile_info": tile, "who": who, "who_name": who_name}, true)
    return out

func _first_build_facts(x: int, y: int, branch: String) -> Dictionary:
    var tile_info := _reads.tile_info_at(x, y)
    var ladder := HudTileVocab.tile_ladder(_topbar.ladder_rungs())
    var entry := HudTileVocab.first_buildable(ladder, branch)
    if entry.is_empty() or _selectioncard.tile_contents_unseen(tile_info) or _reads.resolve_assign_band().is_empty():
        return {}
    seed_tile(x, y, branch)
    var band := _band_labor.player_band_by_entity(_compose.tile_band())
    if band.is_empty():
        band = _reads.resolve_assign_band()
        _compose.set_tile_band(int(band.get("entity", ComposeState.NO_BAND_ENTITY)))
    var bands: Array = _band_labor.current_player_bands()
    # A tribe picked is addressed by its first member, and everything that reads a band reads that one.
    var members: Array = TribeRoster.members(bands, tile_tribe_id) \
        if tile_tribe_id != HudTribeVocab.NO_TRIBE else []
    if tile_tribe_id != HudTribeVocab.NO_TRIBE and members.is_empty():
        tile_tribe_id = HudTribeVocab.NO_TRIBE
    var tribe := _reads.tribe_ctx_of(members)
    if not members.is_empty():
        band = TribeRoster.address_band(members)
    var too_few := int(band.get("working_age", 0)) < HudTileVocab.CREW_DEFAULT
    # `Build` brings its own crew line, so the ladder is read as crewed wherever there is anyone to send.
    var crew := _band_labor.tile_rows_held(x, y, branch)
    if not too_few:
        crew = maxi(crew, HudTileVocab.CREW_DEFAULT)
    return {"standing": false, "x": x, "y": y, "branch": branch, "tile_info": tile_info, "entry": entry,
        "name": HudDepositVocab.catalog_display_name(entry), "verb": HudDepositVocab.catalog_verb(entry),
        "rung_key": String(entry.get(HudStorageVocab.CATALOG_RUNG_KEY, "")),
        "price": HudDepositVocab.deposit_ladder_price_face(entry),
        "refusal": HudTileVocab.site_refusal(entry, tile_info),
        "too_few": too_few,
        "band": band, "tribe": tribe, "crew": crew,
        "who": _reads.who_rows(band, tile_tribe_id, x, y),
        "who_name": TribePicker.face_of(bands, band, tile_tribe_id)}

## What stands on the improvement of ours at (x, y, branch), `{}` where nothing of ours stands, is being
## built or is falling in: its name, owner, state and reach, who looks after it, and what the job's verbs act on.
func tile_standing_facts(x: int, y: int, branch: String) -> Dictionary:
    if _band_labor == null or _topbar == null:
        return {}
    var improvement := _band_labor.tile_improvement_at(x, y, branch)
    if not store_is_ours(improvement):
        return {}
    var bands: Array = _band_labor.current_player_bands()
    var ladder := HudTileVocab.tile_ladder(_topbar.ladder_rungs())
    var root_key := String(HudTileVocab.root_entry(ladder, branch).get(HudStorageVocab.CATALOG_RUNG_KEY, ""))
    var monument_branch := HudTileVocab.catalog_min_belief(HudTileVocab.first_buildable(ladder, branch)) > HudTileVocab.BELIEF_NONE
    if HudStorageVocab.page_kind(improvement, _is_store_branch(branch), root_key, monument_branch) == HudStorageVocab.PAGE_NONE:
        return {}
    var is_store := float(improvement.get("store_capacity", 0.0)) > 0.0
    var name := _improvement_name(improvement, ladder, branch, x, y)
    var owner_id := int(improvement.get("store_owner_band", HudConst.NO_BAND_ID))
    var owner := HudWorkVocab.STORE_OWNER_NOBODY
    var owned := false
    if bool(improvement.get("has_store_owner", false)) and _band_labor.band_label_for_id(owner_id) != "":
        owner = _band_labor.band_label_for_id(owner_id)
        owned = true
    elif bool(improvement.get("has_owner_tribe", false)):
        owner = TribeRoster.tribe_name_of(bands, int(improvement.get("owner_tribe", -1)), owner)
        owned = owner != HudWorkVocab.STORE_OWNER_NOBODY
    var tribe_id := int(improvement.get("owner_tribe", HudTribeVocab.NO_TRIBE)) \
        if bool(improvement.get("has_owner_tribe", false)) else HudTribeVocab.NO_TRIBE
    var members: Array = TribeRoster.members(bands, tribe_id) if tribe_id != HudTribeVocab.NO_TRIBE else []
    var work := _tribe_work_at(bands, x, y, branch)
    var workers := int(work.get(HudTribeVocab.WORK_WORKERS, 0)) if not work.is_empty() \
        else _band_labor.tile_crew_total(x, y, branch)
    var wants := _bandpanel.work_wants(x, y, branch) if _bandpanel != null else 0
    var building := bool(improvement.get("is_queued", false)) and not HudWorkVocab.is_falling(improvement)
    var state := ""
    if HudWorkVocab.falls_in(improvement):
        state = HudWorkVocab.falls_in_text(improvement)
    elif HudWorkVocab.is_falling(improvement):
        state = HudStorageVocab.state_line(HudStorageVocab.StoreState.BUILDING,
            float(improvement.get("build_fraction", HudStorageVocab.NO_BUILD_FRACTION)), [], true)
    elif building:
        state = HudStorageVocab.state_line(HudStorageVocab.StoreState.BUILDING,
            float(improvement.get("build_fraction", HudStorageVocab.NO_BUILD_FRACTION)), [],
            SourceForecast.build_is_repair(improvement, SourceForecast.BARE_SOURCE_PREFIX))
    var reach := ""
    if bool(improvement.get("open_to_people", false)):
        reach = HudStoresVocab.STORE_PAGE_REACH_TRIBE if bool(improvement.get("has_owner_tribe", false)) \
            else HudStoresVocab.STORE_PAGE_REACH_ALL
    var panel_band := _band_labor.panel_band()
    var keeper := _keeping_band(bands, x, y, branch)
    var looked_after := not work.is_empty() or not keeper.is_empty()
    var chip_members: Array = members
    if not work.is_empty() and chip_members.is_empty():
        chip_members = TribeRoster.members(bands, _tribe_of_work_holder(bands, x, y, branch))
    var owner_band := {}
    if members.is_empty() and bool(improvement.get("has_store_owner", false)):
        owner_band = _band_labor.player_band_by_band_id(owner_id)
    # **NO OWNER**: the job's `Who` says whose it becomes; with people on it it shows `Stop` alone. A
    # standing monument has no store owner on the wire: it gets the pick and `Send workers`.
    var picked := members.is_empty() and owner_band.is_empty()
    var tribe := _reads.tribe_ctx_of(chip_members)
    var ladder_band := keeper if not keeper.is_empty() \
        else (panel_band if not panel_band.is_empty() else _reads.resolve_assign_band())
    var crew := _band_labor.tile_rows_held(x, y, branch)
    if not tribe.is_empty():
        crew = maxi(crew, HudTileVocab.CREW_DEFAULT)
    var sheltered := float(improvement.get("sheltered_weight", 0.0))
    return {
        "x": x, "y": y, "branch": branch, "improvement": improvement, "name": name,
        # The hands on the rows alone: the builders are the site's own count.
        "keeping": _band_labor.tile_crew_total(x, y, branch),
        "owner": owner, "owned": owned, "looked_after": looked_after, "workers": workers, "wants": wants,
        "state": state, "state_warn": HudWorkVocab.falls_in(improvement) or HudWorkVocab.is_falling(improvement),
        "falling": HudWorkVocab.falls_in(improvement), "reach": reach,
        "is_store": is_store, "goods_store": HudWorkVocab.is_goods_store(improvement),
        "held": HudWorkVocab.stored_amount(improvement),
        "capacity": int(roundf(float(improvement.get("store_capacity", 0.0)))),
        "sheltered": HudStoresVocab.STORE_PAGE_SHELTERED_FORMAT % roundi(sheltered) if sheltered > 0.0 else "",
        "can_fetch": _supply != null and not panel_band.is_empty() and _supply.can_fetch(panel_band, x, y, branch),
        "stop_tip": HudStoresVocab.stop_tip(HudWorkVocab.stored_amount(improvement) > 0,
            int(improvement.get("turns_if_unkept", -1))),
        "take_over": picked and is_store, "picker": picked and not looked_after,
        "keeper": keeper, "work": work, "tribe": tribe, "owner_members": members, "owner_band": owner_band,
        "band": ladder_band, "crew": crew,
    }

## Does this branch hold stores: the goods branch, or one a band publishes a storage save or a held store for.
func _is_store_branch(branch: String) -> bool:
    if branch == HudStorageVocab.GOODS_BRANCH:
        return true
    for band_variant in _band_labor.current_player_bands():
        if HudStorageVocab.is_store_branch(band_variant, branch):
            return true
    return false

## Is this improvement our people's? The sim publishes it as `own_people`: a foreign store or monument reads zero of everything else.
func store_is_ours(improvement: Dictionary) -> bool:
    return bool(improvement.get("own_people", false))

## What the improvement is called: a store by its kind, one being raised by the rung it is raised to, else the rung it stands at.
func _improvement_name(improvement: Dictionary, ladder: Array[Dictionary], branch: String, x: int, y: int) -> String:
    # While something is raised the thing goes by its new name.
    var raising := HudStorageVocab.raising_rung(improvement, _topbar.ladder_rungs())
    var name := HudStorageVocab.store_kind_name(improvement) if raising == "" \
        else HudRouteVocab.rung_name_in(_topbar.ladder_rungs(), raising)
    if name == "":
        name = HudTileVocab.standing_rung_name(ladder, branch, improvement, x, y)
    return name

## **THE TILE CARD'S ONE LINE FOR A STORE** that stands or is being built: `{name, value}`, the store's own name the row's key and
## `190 / 200` (with the card's warning mark), or `40%` while it is built, its value. `{}` where there is no store of ours to name.
func store_card_row(x: int, y: int, branch: String) -> Dictionary:
    if _band_labor == null or _topbar == null:
        return {}
    var improvement := _band_labor.tile_improvement_at(x, y, branch)
    if not store_is_ours(improvement):
        return {}
    var ladder := HudTileVocab.tile_ladder(_topbar.ladder_rungs())
    var root_key := String(HudTileVocab.root_entry(ladder, branch).get(HudStorageVocab.CATALOG_RUNG_KEY, ""))
    if HudStorageVocab.page_kind(improvement, _is_store_branch(branch), root_key, false) != HudStorageVocab.PAGE_STORE:
        return {}
    var value := HudWorkVocab.stored_line(improvement, true)
    if value == "":
        var fraction := float(improvement.get("build_fraction", HudStorageVocab.NO_BUILD_FRACTION))
        value = HudStorageVocab.STORE_CARD_PERCENT_FORMAT % HudFormat.progress_percent(fraction)
    return {"name": _improvement_name(improvement, ladder, branch, x, y), "value": value}

## The tribe's published work at (x, y, branch) across every tribe of ours, `{}` for none.
func _tribe_work_at(bands: Array, x: int, y: int, branch: String) -> Dictionary:
    for band_variant in bands:
        for work in TribeRoster.works([band_variant]):
            if work is Dictionary and int(work.get(HudTribeVocab.WORK_X, -1)) == x \
                    and int(work.get(HudTribeVocab.WORK_Y, -1)) == y \
                    and String(work.get(HudTribeVocab.WORK_BRANCH, "")) == branch:
                return work
    return {}

func _tribe_of_work_holder(bands: Array, x: int, y: int, branch: String) -> int:
    for band_variant in bands:
        for work in TribeRoster.works([band_variant]):
            if work is Dictionary and int(work.get(HudTribeVocab.WORK_X, -1)) == x \
                    and int(work.get(HudTribeVocab.WORK_Y, -1)) == y \
                    and String(work.get(HudTribeVocab.WORK_BRANCH, "")) == branch:
                return TribeRoster.tribe_id_of(band_variant)
    return HudTribeVocab.NO_TRIBE

## The first band of ours with its own crew row on the improvement, `{}` when none.
func _keeping_band(bands: Array, x: int, y: int, branch: String) -> Dictionary:
    for band_variant in bands:
        if _band_labor.has_tile_row(band_variant, x, y, branch):
            return band_variant
    return {}

func picked_keeper_band() -> Dictionary:
    var band := _band_labor.player_band_by_entity(page_who_band)
    return band if not band.is_empty() else _reads.resolve_assign_band()

## **WHOM A FIRST BUILD OPENS ON**: the tribe, unless a band already crews this tile branch (its own
## row is then what the sheet edits) or the Band panel is on a member band's own page, which defaults to
## that band. Only a band in a tribe has a tribe to default to.
func _seed_tile_tribe(x: int, y: int, branch: String, resolved: Dictionary) -> void:
    tile_tribe_id = HudTribeVocab.NO_TRIBE
    if tile_tribe_pin != HudTribeVocab.NO_TRIBE:
        tile_tribe_id = tile_tribe_pin
        return
    for band_variant in _band_labor.current_player_bands():
        if band_variant is Dictionary and _band_labor.has_tile_row(band_variant as Dictionary, x, y, branch):
            return
    var drilled := _bandpanel.drilled_member_band() if _bandpanel != null else {}
    if not drilled.is_empty():
        _compose.set_tile_band(int(drilled.get("entity", ComposeState.NO_BAND_ENTITY)))
        return
    tile_tribe_id = TribeRoster.tribe_id_of(resolved)
