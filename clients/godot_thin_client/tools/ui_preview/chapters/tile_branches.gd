extends RefCounted

## TILE-SOURCED BRANCHES -- the client path to start the monument (`belief`) and the storage pit
## (`food_stores`), and every branch the catalog adds with `source_kind == "tile"`
## (`.claude/rules/client/extraction-workings.md` -> "THE TILE-SOURCED BRANCHES").
##
## One chapter of the `ui_preview` state walk, run in the order `ui_preview.gd`'s `CHAPTERS` lists it; it
## is appended LAST so no earlier frame moves.
##
## ⛔ **NOTHING IN THIS CHAPTER IS CLAIMED OF ONE BRANCH ALONE.** The catalog below transcribes both shipped
## branches and every claim is made twice, once per branch, because the property under test is that the
## client reads names, verbs, costs and gates off the catalog -- a client hard-coding `belief` passes the
## monument's claims and fails the pit's.
##
## ⛔ **THE COMMAND LINES ARE ASSERTED AS THE STRINGS THE SERVER PARSES** (`assign_labor <f> <band> tile
## <branch> <x> <y> <n>` and `build <verb> <f> <x> <y>`), composed through the real `Main` builders from
## the payloads the real controls emit -- never through a copy of the grammar.

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const Q := preload("res://tools/ui_preview/node_query.gd")
const ForageFx := preload("res://tools/ui_preview/fixtures_forage.gd")
const DoorQ := preload("res://tools/ui_preview/door_query.gd")
const Readout := preload("res://tools/ui_preview/readouts.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

const BUILD_WORD := "Build"
const JobReadout := preload("res://tools/ui_preview/job_readouts.gd")

## The checkpoints this chapter owes the walk (a FLOOR; see `ui_preview.gd`'s `CHAPTER_EXPECTED_CHECKPOINTS`).
const EXPECTED_CHECKPOINTS := 83

var h

const TILE_X := 33
const TILE_Y := 9
const BELIEF_BRANCH := "belief"
## The sacred-ground strength a tile holding belief carries here (the sim's `belief_weight`; the row is shown
## wherever it is above zero).
const BELIEF_WEIGHT := 0.4
const STORES_BRANCH := "food_stores"
const RITUAL := "ritual"
const STORAGE := "storage"
const RITUAL_LABEL := "Ritual"
const STORAGE_LABEL := "Storage"

## The monument's site requirement and the belief that meets / misses it. `min_belief` is the catalog's
## 1.0; the tile that meets it holds three dead-equivalents, the other none at all.
const MIN_BELIEF := 1.0
const BELIEF_PRESENT := 3.0
const BELIEF_NONE := 0.0
## Some dead, but short of the catalog's minimum.
const BELIEF_FEW := 0.5

## The anchor weight the fixture band holds the tile at: step 3 of 5, the word `hallowed`.
const SACRED_WEIGHT := 0.6

## The crew the step card is asked at: nobody, and two hands.
const CREW_NONE := 0
const CREW_TWO := 2
## A turn past any the harness stages an assign on, so `reconcile_pending` retires every un-acknowledged crew.
const PENDING_RETIRED_TURN := 1000000
const STONE_PILE := 20.0

func _catalog() -> Array:
	return [
		_rung("belief:gathering_ground", BELIEF_BRANCH, 1, "Gathering ground", "a gathering ground",
			"", "", "", 0.0, 0.0, "", 0.0),
		_rung("belief:monument", BELIEF_BRANCH, 2, "Monument", "a monument", "raise", RITUAL,
			"belief:gathering_ground", 120.0, STONE_PILE, "stone", MIN_BELIEF),
		_rung("food_stores:unstored", STORES_BRANCH, 1, "No store", "no store",
			"", "", "", 0.0, 0.0, "", 0.0),
		_rung("food_stores:storage_pit", STORES_BRANCH, 2, "Storage pit", "a storage pit", "dig", STORAGE,
			"food_stores:unstored", 40.0, 0.0, "", 0.0),
	]

## The id made into a title, as the server does (`knowledge_title_from_id`): `food_stores:unstored` -> `Unstored`, `storage_pit` -> `Storage Pit`.
## The rung's `label` is the config's own word (`No store`); a fixture that put the label in `display_name` too could not tell which one a
## reader used.
static func _title_of_key(key: String) -> String:
	var words: PackedStringArray = []
	for word in key.get_slice(":", 1).split("_", false):
		words.append(word.substr(0, 1).to_upper() + word.substr(1))
	return " ".join(words)

func _rung(key: String, branch: String, order: int, display: String, fallback: String, verb: String,
		unlock: String, requires: String, work: float, pile: float, pile_id: String,
		min_belief: float) -> Dictionary:
	return {
		"rung_key": key, "branch": branch, "order": order, "display_name": _title_of_key(key),
		"label": display, "label_fallback": fallback, "verb": verb, "source_kind": "tile",
		"unlock_knowledge": unlock, "requires_rung": requires, "earns_knowledge": "",
		"work_cost": work, "build_material_cost": pile, "build_material_id": pile_id,
		"max_builders": 3, "upkeep_work_per_turn": 0.5 if verb != "" else 0.0,
		"min_belief": min_belief,
	}

func _knowledge_roster() -> Array:
	return [
		{"knowledge_id": RITUAL, "display_name": RITUAL_LABEL, "branch": BELIEF_BRANCH,
			"order": 1, "is_step": true},
		{"knowledge_id": STORAGE, "display_name": STORAGE_LABEL, "branch": STORES_BRANCH,
			"order": 1, "is_step": true},
	]

func _band(crew_on_belief: int, crew_on_pit: int) -> Dictionary:
	var band := BandFx.band_fixture()
	band["current_x"] = TILE_X
	band["current_y"] = TILE_Y
	# The tile is this band's SACRED SITE: the card's belief row only exists on a band's own sacred site.
	band["has_belief_anchor"] = true
	band["belief_anchor_x"] = TILE_X
	band["belief_anchor_y"] = TILE_Y
	band["belief_anchor_weight"] = SACRED_WEIGHT
	var assignments: Array = (band.get("labor_assignments", []) as Array).duplicate()
	if crew_on_belief > 0:
		assignments.append(_tile_assignment(BELIEF_BRANCH, crew_on_belief))
	if crew_on_pit > 0:
		assignments.append(_tile_assignment(STORES_BRANCH, crew_on_pit))
	band["labor_assignments"] = assignments
	return band

## A band HOLDING a tile row on each branch at ZERO staffed (Max 1) -- the sim's state before any build is
## declared, since a tile improvement has no take and the builders are dealt only to a declared build.
func _band_held_unstaffed() -> Dictionary:
	var band := _band(CREW_NONE, CREW_NONE)
	var assignments: Array = (band.get("labor_assignments", []) as Array).duplicate()
	for branch in [BELIEF_BRANCH, STORES_BRANCH]:
		var row := _tile_assignment(branch, CREW_NONE)
		row["max_workers"] = 1
		assignments.append(row)
	band["labor_assignments"] = assignments
	return band

func _tile_assignment(branch: String, workers: int) -> Dictionary:
	return {"kind": "tile", "branch": branch, "target_x": TILE_X, "target_y": TILE_Y,
		"workers": workers, "fauna_id": "", "floor": 0.5, "improvement": "", "kit_id": ""}

## A land fact for the card to carry under the door block's rule.
const HEIGHT_VALUE := 6
const SOURCE_GATHERINGS := 2.0
const SOURCE_MONUMENT := 1.0
## The bar fills `ceil(BELIEF_WEIGHT * pips)` blocks; two of them are shared by the three stocked sources.
const SACRED_COLOURS_MIN := 3

## The card's lines and the context they were produced with, off the real producer.
func _card(tile: Dictionary) -> Dictionary:
	var ctx := DetailFormat.Context.new()
	return {"lines": h._hud._drawer._tile_terrain_lines(tile, ctx), "ctx": ctx}

func _index_of(lines: Array, key: String) -> int:
	for i in range(lines.size()):
		if String(lines[i]).begins_with(key + DetailFormat.DETAIL_KV_SEPARATOR):
			return i
	return -1

## The door block's claims: doors contiguous and first, one dashed rule after them, no `From` row, the Sacred site
## row's bar and hover carrying the sources, and a door/readout sacred row on the right side of the rule.
func _row_order_claims(tile: Dictionary, sacred_is_door: bool, tag: String) -> void:
	var card := _card(tile)
	var lines: Array = card["lines"]
	var ctx: DetailFormat.Context = card["ctx"]
	var rule := lines.find(DetailFormat.BREAKDOWN_DIVIDER_LINE)
	var door_indices: Array = ctx.door_metas.keys()
	# The `Build` row's links are doors inside one line of the block.
	for i in lines.size():
		if String(lines[i]).begins_with(HudLandPanelVocab.BUILD + ":"):
			door_indices.append(i)
	door_indices.sort()
	var contiguous := not door_indices.is_empty()
	for i in range(door_indices.size()):
		contiguous = contiguous and int(door_indices[i]) == i
	h._assert_hud("%s: the door rows are contiguous and first (%s)" % [tag, str(door_indices)], contiguous)
	h._assert_hud("%s: one dashed rule closes the door block and the facts follow it" % tag,
		rule == door_indices.size() and rule < lines.size() - 1)
	h._assert_hud("%s: there is no From row" % tag, _index_of(lines, "From") < 0)
	var sacred := _index_of(lines, DetailFormat.SACRED_GROUND_ROW)
	h._assert_hud("%s: the Sacred site row sits %s the rule" % [tag, "above" if sacred_is_door else "under"],
		sacred >= 0 and ((sacred < rule) if sacred_is_door else (sacred > rule)))
	var run := String(ctx.value_runs.get(sacred, ""))
	var bar_at := run.find(MeterBarArt.PATH_PREFIX)
	var bar_state := MeterBarArt.state_of(run.substr(bar_at, run.find(MeterBarArt.PATH_SUFFIX, bar_at) + MeterBarArt.PATH_SUFFIX.length() - bar_at)) if bar_at >= 0 else {}
	h._assert_hud("%s: its drawn bar carries one stretch per stocked source" % tag,
		int(bar_state.get("stretches", 0)) >= SACRED_COLOURS_MIN)
	h._assert_hud("%s: its hover carries the sources sentence" % tag,
		String(ctx.row_tooltips.get(DetailFormat.SACRED_GROUND_ROW, "")).contains(
			DetailFormat.sacred_sources_sentence(tile)))

func _tile(belief: float) -> Dictionary:
	var tile := {
		"x": TILE_X, "y": TILE_Y, "terrain_label": "Alluvial Plain", "tags_text": "none",
		"visibility_state": "active", "habitability": 0.5, "temperature": 12.0,
		"relative_height": HEIGHT_VALUE,
	}
	if belief > 0.0:
		tile["belief"] = belief
		tile["belief_weight"] = BELIEF_WEIGHT
		# The three stocks the Sacred site bar's filled blocks are coloured by.
		tile["belief_from_deaths"] = belief
		tile["belief_from_gatherings"] = SOURCE_GATHERINGS
		tile["belief_from_monument"] = SOURCE_MONUMENT
	return tile

func _improvement_row(branch: String, rung: String) -> Dictionary:
	return {"tile_x": TILE_X, "tile_y": TILE_Y, "branch": branch, "current_rung": rung,
		"is_queued": false, "build_turns_remaining": -1, "builders_staffed": 0, "builders_cap": 0}

func _knowledge(ritual: float, storage: float) -> void:
	h._hud.update_intensification([{"faction": 0, "knowledges": {RITUAL: ritual, STORAGE: storage}}])

func _stage(band: Dictionary, rows: Array, ritual: float, storage: float) -> void:
	h._hud.update_band_alerts([band])
	h._hud.update_tile_improvements(rows)
	_knowledge(ritual, storage)

func _collect_meta(root: Node, meta: String, out: Array[Control] = []) -> Array[Control]:
	if root == null:
		return out
	if root is Control and (root as Control).has_meta(meta):
		out.append(root as Control)
	for child in root.get_children():
		_collect_meta(child, meta, out)
	return out

## The card row that states a branch, off the CATALOG exactly as the producer reads it (the dead's own
## `Sacred site` row for the belief site term, the branch's display name for the other).
func _row_key(branch: String) -> String:
	# A store of ours that stands is keyed by its own name (`Storage pit  14 / 400`), not by its branch's.
	if branch == STORES_BRANCH and _store_keyed_by_name():
		return PIT_NAME
	var ladder := HudTileVocab.tile_ladder(_catalog())
	return HudTileVocab.readout_row_key(HudTileVocab.first_buildable(ladder, branch),
		h._hud._topbar.ladder_branches())

## Whether the pit's own name is a row's key: an underlined link, or the quiet ink of a row with no door.
func _store_keyed_by_name() -> bool:
	var markup := String(h._hud.tile_detail.text)
	return markup.contains("][u][color=#%s]%s[/color][/u]" % [DetailCardLook.recolor_hex(HudStyle.INK_HEX), PIT_NAME]) \
		or markup.contains("[color=#%s]%s[/color]" % [DetailCardLook.recolor_hex(HudStyle.INK_DIM_HEX), PIT_NAME])

## Is the branch's row on the card at all (door or readout)?
func _row_present(branch: String) -> bool:
	if _build_link(branch) != "":
		return true
	return String(h._hud.tile_detail.text).contains("[color=#%s]%s[/color]" % [
		DetailCardLook.recolor_hex(HudStyle.INK_DIM_HEX), _row_key(branch)])

func _is_door(branch: String) -> bool:
	return _build_link(branch) != "" or DoorQ.is_door(h._hud, _row_key(branch))

func _press_door(branch: String) -> bool:
	var link := _build_link(branch)
	if link != "":
		h._hud.tile_detail.meta_clicked.emit(link)
		return true
	return DoorQ.press(h._hud, _row_key(branch))

## A store nobody has started is a link on the `Build` row: its door meta, `""` where it has a row of its own.
func _build_link(branch: String) -> String:
	var linked := {"food_stores": "a storage pit", "goods_stores": "a storehouse"}
	if not linked.has(branch) or not String(h._hud.tile_detail.text).contains("[u]%s[/u]" % linked[branch]):
		return ""
	return HudDisclosureVocab.door_meta(HudDisclosureVocab.DOOR_KIND_TILE, branch)

## The row's hover (what the greyed amber reason line used to say).
func _reason_text(branch: String) -> String:
	var meta := DoorQ.meta_for(h._hud, _row_key(branch))
	if meta != "":
		return DoorQ.hover_text(h._hud, _row_key(branch))
	return String(h._hud._drawer._land_ctx.row_tooltips.get(_row_key(branch), ""))

func _door_count() -> int:
	return DoorQ.all_metas(h._hud).size()

## Every line the open job draws in the panel.
func _job_text() -> String:
	return " | ".join(JobReadout.lines(h._hud._landpanel.view))

func _close_job() -> void:
	h._hud._jobs.close()

func _job_key(branch: String) -> String:
	return "tile:%d,%d:%s" % [TILE_X, TILE_Y, branch]

## Open the job from the tile card's own door and press its `Build`; returns the command lines the real builders make
## of the emitted payloads, in the order they go out: the no-limit crew line, then the explicit first build.
func _commit_build(branch: String) -> Array:
	if not _is_door(branch):
		return ["<no door>"]
	var sent: Array = []
	var sink := func(payload: Dictionary) -> void: sent.append(["assign", payload])
	var build_sink := func(payload: Dictionary) -> void: sent.append(["build", payload])
	h._hud.assign_labor_requested.connect(sink)
	h._hud.improvement_requested.connect(build_sink)
	_press_door(branch)
	await h._settle()
	await h._settle()
	JobReadout.press(h._hud._landpanel.view, BUILD_WORD)
	await h._settle()
	h._hud.assign_labor_requested.disconnect(sink)
	h._hud.improvement_requested.disconnect(build_sink)
	_close_job()
	await h._settle()
	var lines: Array = []
	for entry in sent:
		lines.append(String((MAIN_SCRIPT.format_assign_labor(entry[1]) as Dictionary).get("line", "")) if entry[0] == "assign" \
			else String((MAIN_SCRIPT.format_improvement(entry[1], h._hud.ladder_rungs()) as Dictionary).get("line", "")))
	return lines

func _site(branch: String, row: Dictionary = {}) -> Dictionary:
	var ladder := HudTileVocab.tile_ladder(_catalog())
	return HudTileVocab.site_of(row, ladder, branch, TILE_X, TILE_Y)

func _track(branch: String, knowledge: Dictionary, crew: int, belief: float,
		store: Array = []) -> Array[Dictionary]:
	var ladder := HudTileVocab.tile_ladder(_catalog())
	var labels := {RITUAL: RITUAL_LABEL, STORAGE: STORAGE_LABEL}
	var band := {DetailFormat.BAND_MATERIAL_STORE_KEY: store}
	return RungLadder.tile_track(_site(branch), ladder, knowledge, labels, crew, _tile(belief),
		SourceForecast.BUILD_CREW_NONE, band)

func _target_row(rows: Array[Dictionary]) -> Dictionary:
	for row in rows:
		if String(row.get(RungLadder.ROW_STATE_KEY, "")) not in [RungLadder.STATE_BANKED, RungLadder.STATE_STANDING]:
			return row
	return {}

func run(harness) -> void:
	h = harness
	h._hud.update_ladder_rungs(_catalog())
	h._hud.update_ladder_branches([
		{"branch": BELIEF_BRANCH, "area": "lore", "source_kind": "tile", "label": "Sacred site"},
		{"branch": STORES_BRANCH, "area": "food", "source_kind": "tile", "label": "Food stores"},
	])
	h._hud.update_ladder_knowledge(_knowledge_roster())
	var band := _band(CREW_NONE, CREW_NONE)

	# ---- THE TILE CARD ROWS ------------------------------------------------------------------------
	# Before either lesson is known, and with no improvement standing, no tile-branch row is a door: the
	# dead are a plain readout and the store has no row at all.
	_stage(band, [], 0.0, 0.0)
	h._show_tile(_tile(BELIEF_PRESENT))
	await h._settle()
	h._assert_hud("before the lessons, the Sacred site row is a plain readout and nothing on the card is a door",
		_row_present(BELIEF_BRANCH) and not _is_door(BELIEF_BRANCH) and _door_count() == 0)
	h._assert_hud("…and the store has no row at all",
		not _row_present(STORES_BRANCH))
	await h._save("tile_branches_hidden")

	# Lessons known: BOTH branches' rows are doors, valued off the catalog (the rung the tile stands at).
	_stage(band, [], 1.0, 1.0)
	h._show_tile(_tile(BELIEF_PRESENT))
	await h._settle()
	h._assert_hud("with both lessons known the card carries one door per tile branch", _door_count() == 2)
	h._assert_hud("…the dead's row is the belief branch's door",
		_row_key(BELIEF_BRANCH) == DetailFormat.SACRED_GROUND_ROW and _is_door(BELIEF_BRANCH))
	h._assert_hud("…a store nobody has started is a link under `Build`, not a row saying there is none",
		_build_link(STORES_BRANCH) != "" and not String(h._hud.tile_detail.text).contains("No store")
			and not String(h._hud.tile_detail.text).contains("Unstored"))
	h._assert_hud("…the retired foot buttons are gone from the scene",
		not _foot_stack_exists())
	_row_order_claims(_tile(BELIEF_PRESENT), true, "a sacred-ground door")
	await h._save("tile_branches_rows")

	# One lesson only: just that branch's row is a door; the other has no row (neither known nor held).
	_stage(band, [], 1.0, 0.0)
	h._show_tile(_tile(BELIEF_PRESENT))
	await h._settle()
	h._assert_hud("with only Ritual known, only the Sacred site row is a door and the store has no row",
		_door_count() == 1 and _is_door(BELIEF_BRANCH) and not _row_present(STORES_BRANCH))
	# …and an improvement already standing shows its row with no lesson at all (the held-here arm).
	_stage(band, [_improvement_row(STORES_BRANCH, "food_stores:storage_pit")], 1.0, 0.0)
	h._show_tile(_tile(BELIEF_PRESENT))
	await h._settle()
	h._assert_hud("a tile already holding a pit shows the store row (a door) without the lesson, valued at the pit",
		_is_door(STORES_BRANCH) and String(h._hud.tile_detail.text).contains("Storage pit"))

	# The site term fails. A tile with no dead has no Sacred site row at all; one with too few keeps the
	# row as a plain readout whose hover carries the reason the greyed amber line used to.
	_stage(band, [], 1.0, 1.0)
	var unanchored := _band(CREW_NONE, CREW_NONE)
	unanchored["has_belief_anchor"] = false
	_stage(unanchored, [], 1.0, 1.0)
	h._show_tile(_tile(BELIEF_NONE))
	await h._settle()
	h._assert_hud("a tile that is no band's sacred site has no Sacred site row at all", not _row_present(BELIEF_BRANCH))
	h._assert_hud("…while the store row on the same tile is untouched by the belief term",
		_is_door(STORES_BRANCH))
	_stage(band, [], 1.0, 1.0)
	h._show_tile(_tile(BELIEF_FEW))
	await h._settle()
	h._assert_hud("a tile with too few dead keeps the Sacred site row as a plain readout, not a door",
		_row_present(BELIEF_BRANCH) and not _is_door(BELIEF_BRANCH))
	h._assert_hud("…and its hover says why in plain words (%s)" % _reason_text(BELIEF_BRANCH),
		_reason_text(BELIEF_BRANCH).contains(HudTileVocab.SITE_FEW_BELIEF_SHORT)
			and _reason_text(BELIEF_BRANCH).contains(HudTileVocab.SITE_BELIEF_HAVE_SOME))
	h._assert_hud("…and pressing nothing opens no job (a readout row carries no door meta)",
		not _press_door(BELIEF_BRANCH))
	_row_order_claims(_tile(BELIEF_FEW), false, "a sacred-ground readout")
	await h._save("tile_branches_site_greyed")
	# ⛔ A refused branch is a readout, but a crew standing on it is still a stated fact: SIGNAL-ink figure + count,
	# outside any url. No sim state produces it (belief never decays and the site term is checked when a crew is
	# put on), so the claim forces ONLY the model's crew on the REAL refused model and drives the real producer.
	var refused: Dictionary = {}
	for model in h._hud._drawercompose.tile.tile_branch_models(h._hud._selection.tile_info()):
		if String(model["branch"]) == BELIEF_BRANCH:
			refused = model.duplicate()
	var refused_ctx := DetailFormat.Context.new()
	var refused_lines: Array[String] = []
	refused["crew"] = CREW_TWO
	h._hud._drawer._append_tile_row(refused_lines, refused_ctx, DetailFormat.sacred_ground_line(h._hud._selection.tile_info(), [_band(CREW_NONE, CREW_NONE)]), refused)
	var refused_markup := DetailFormat.detail_bbcode(refused_lines, refused_ctx)
	h._assert_hud("a refused (readout) branch with a crew states it: the crew in words, outside any url (%s)"
			% refused_markup.substr(0, 40),
		not refused["door"] and refused_ctx.door_metas.is_empty()
			and refused_markup.count(DetailFormat.crew_words(CREW_TWO)) == 1
			and not refused_markup.contains("[url=door:"))
	refused["crew"] = CREW_NONE
	var bare_lines: Array[String] = []
	var bare_ctx := DetailFormat.Context.new()
	h._hud._drawer._append_tile_row(bare_lines, bare_ctx, DetailFormat.sacred_ground_line(h._hud._selection.tile_info(), [_band(CREW_NONE, CREW_NONE)]), refused)
	h._assert_hud("…and a refused readout with no crew carries no mark",
		DetailFormat.detail_bbcode(bare_lines, bare_ctx).count(HudSprites.SPRITE_PATHS["workers"]) == 0)

	# ---- THE JOB AND ITS BUILD ---------------------------------------------------------------------------
	_stage(band, [], 1.0, 1.0)
	h._show_tile(_tile(BELIEF_PRESENT))
	await h._settle()
	var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
	_press_door(BELIEF_BRANCH)
	await h._settle()
	await h._settle()
	h._assert_hud("the Sacred site door opens the job on its branch (%s)" % h._hud._jobs.subject_key(),
		h._hud._jobs.subject_key() == _job_key(BELIEF_BRANCH))
	await h._save("tile_branches_build_job")
	h._assert_hud("the job has no crew stepper and no `Assign crew` (%s)" % _job_text(),
		not _job_text().contains("Assign crew") and not _job_text().contains("Crew")
			and _job_text().to_lower().contains("monument"))
	_close_job()
	await h._settle()
	var lines := await _commit_build(BELIEF_BRANCH)
	h._assert_hud("the monument job sends the no-limit crew line, then the explicit build (%s)" % str(lines),
		lines == ["assign_labor %d %d tile %s %d %d 0" % [HudConst.PLAYER_FACTION_ID, band_id, BELIEF_BRANCH, TILE_X, TILE_Y],
			"build raise %d %d %d" % [HudConst.PLAYER_FACTION_ID, TILE_X, TILE_Y]])
	var pit_lines := await _commit_build(STORES_BRANCH)
	h._assert_hud("the pit job sends the same two lines on its own branch (%s)" % str(pit_lines),
		pit_lines == ["assign_labor %d %d tile %s %d %d 0" % [HudConst.PLAYER_FACTION_ID, band_id, STORES_BRANCH, TILE_X, TILE_Y],
			"build dig %d %d %d" % [HudConst.PLAYER_FACTION_ID, TILE_X, TILE_Y]])

	# ---- THE STEP CARD'S GATES (the producer, one claim per gate per branch) -----------------------
	var learned := {RITUAL: 1.0, STORAGE: 1.0}
	var unlearned := {RITUAL: 0.2, STORAGE: 0.2}
	for branch in [BELIEF_BRANCH, STORES_BRANCH]:
		var lesson_label := RITUAL_LABEL if branch == BELIEF_BRANCH else STORAGE_LABEL
		var lesson_row := _target_row(_track(branch, unlearned, CREW_TWO, BELIEF_PRESENT))
		h._assert_hud("%s: a missing lesson locks the rung and names the lesson (%s)" % [
				branch, lesson_row.get(RungLadder.ROW_FACE_KEY, "")],
			String(lesson_row.get(RungLadder.ROW_STATE_KEY, "")) == RungLadder.STATE_LOCKED
				and String(lesson_row.get(RungLadder.ROW_FACE_KEY, "")).contains(lesson_label))
		var crew_row := _target_row(_track(branch, learned, CREW_NONE, BELIEF_PRESENT))
		h._assert_hud("%s: no crew locks the rung with the crew remedy (%s)" % [
				branch, crew_row.get(RungLadder.ROW_FACE_KEY, "")],
			String(crew_row.get(RungLadder.ROW_STATE_KEY, "")) == RungLadder.STATE_LOCKED
				and String(crew_row.get(RungLadder.ROW_TOOLTIP_KEY, "")).contains(
					HudTileVocab.GATE_LONG_NO_CREW))
		var open_row := _target_row(_track(branch, learned, CREW_TWO, BELIEF_PRESENT,
			[{SourceForecast.MATERIAL_PAYOFF_ID_KEY: "stone",
				SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY: STONE_PILE}]))
		h._assert_hud("%s: lesson + crew + site opens the rung for a press" % branch,
			String(open_row.get(RungLadder.ROW_STATE_KEY, "")) == RungLadder.STATE_OPEN
				and bool(open_row.get(RungLadder.ROW_SELECTABLE_KEY, false)))
	var belief_row := _target_row(_track(BELIEF_BRANCH, learned, CREW_TWO, BELIEF_NONE))
	h._assert_hud("a tile with no dead locks the monument on the site term (%s)" % belief_row.get(
			RungLadder.ROW_FACE_KEY, ""),
		String(belief_row.get(RungLadder.ROW_STATE_KEY, "")) == RungLadder.STATE_LOCKED
			and String(belief_row.get(RungLadder.ROW_FACE_KEY, "")).contains(
				HudTileVocab.SITE_NO_BELIEF_SHORT))
	var pit_row := _target_row(_track(STORES_BRANCH, learned, CREW_TWO, BELIEF_NONE))
	h._assert_hud("…and the pit on the same bare ground is not refused for belief",
		String(pit_row.get(RungLadder.ROW_STATE_KEY, "")) == RungLadder.STATE_OPEN)
	# Stone short: the monument's 20 stone against an EMPTY store is an amber aside, not a refusal.
	var dry_row := _target_row(_track(BELIEF_BRANCH, learned, CREW_TWO, BELIEF_PRESENT, []))
	var amber := false
	for aside in (dry_row.get(RungLadder.ROW_BUILD_ASIDES_KEY, []) as Array):
		if bool((aside as Dictionary).get(RungLadder.RUNG_ASIDE_WARN_KEY, false)):
			amber = true
	h._assert_hud("a dry store stalls the monument: an AMBER aside beside the price, the rung still open",
		amber and String(dry_row.get(RungLadder.ROW_STATE_KEY, "")) == RungLadder.STATE_OPEN)

	h._hud.update_tile_beliefs({})

	await _door_state_claims()
	await _job_rung_claims()
	await _store_reach_claims()
	await _held_rack_claims()

	# Leave the HUD as the next chapter found it.
	_stage(_band(CREW_NONE, CREW_NONE), [], 0.0, 0.0)
	h._hud.update_tile_improvements([])

## Does any of the retired foot-stack containers or buttons exist? Looked for by node name and by meta,
## anywhere under the HUD.
func _foot_stack_exists() -> bool:
	for name in ["ForageAssignControls", "ForestryAssignControls", "ExtractionAssignControls",
			"TileBranchControls", "RoadLadderControls"]:
		if h._hud.find_child(name, true, false) != null:
			return true
	return false

## The hover wash claims, on the Sacred site and store doors (the rows of this chapter's card).
func _door_state_claims() -> void:
	# A pit on the hex, so the store has a row of its own to wash and mark.
	var pit := [_improvement_row(STORES_BRANCH, "food_stores:storage_pit")]
	_stage(_band(CREW_NONE, CREW_NONE), pit, 1.0, 1.0)
	h._show_tile(_tile(BELIEF_PRESENT))
	await h._settle()
	var ancestors := _row_key(BELIEF_BRANCH)
	var stores := _row_key(STORES_BRANCH)
	var meta_a := DoorQ.meta_for(h._hud, ancestors)
	var meta_s := DoorQ.meta_for(h._hud, stores)
	var drawer = h._hud._drawer
	# -- at rest: no wash anywhere
	h._assert_hud("at rest no door row wears a wash",
		DoorQ.washed(h._hud, HudStyle.DOOR_HOVER_WASH_HEX).is_empty())
	DoorQ.assert_marks(h, "tile_branches", [ancestors, stores])
	# -- hover: starts washes that row on BOTH cells and only that row; ended clears it
	h._hud.tile_detail.meta_hover_started.emit(meta_a)
	await h._settle()
	h._assert_hud("hovering a door washes that row, both cells, with the hover wash (and keeps it a frame later)",
		DoorQ.washed(h._hud, HudStyle.DOOR_HOVER_WASH_HEX) == [meta_a]
			and DoorQ.cell_tags(h._hud, ancestors).size() == 2
			and DoorQ.cell_tags(h._hud, ancestors)[0].contains("bg=#" + DetailCardLook.recolor_hex(HudStyle.DOOR_HOVER_WASH_HEX))
			and DoorQ.cell_tags(h._hud, ancestors)[1].contains("bg=#" + DetailCardLook.recolor_hex(HudStyle.DOOR_HOVER_WASH_HEX)))
	h._assert_hud("…and the card is still its two tables (the door block, then the land facts under the rule)",
		String(h._hud.tile_detail.text).count("[table=") == 2)
	await h._save("tile_branches_door_hovered")
	h._hud.tile_detail.meta_hover_ended.emit(meta_a)
	await h._settle()
	h._assert_hud("ending the hover clears the wash",
		DoorQ.washed(h._hud, HudStyle.DOOR_HOVER_WASH_HEX).is_empty())
	# -- churn guard: ended -> started for ONE meta re-renders at most once
	h._hud.tile_detail.meta_hover_started.emit(meta_a)
	var before: int = drawer.land_markup_writes()
	h._hud.tile_detail.meta_hover_ended.emit(meta_a)
	h._hud.tile_detail.meta_hover_started.emit(meta_a)
	await h._settle()
	h._assert_hud("an ended -> started pair for the same door re-renders nothing (%d writes)" % (
			drawer.land_markup_writes() - before),
		drawer.land_markup_writes() - before == 0
			and DoorQ.washed(h._hud, HudStyle.DOOR_HOVER_WASH_HEX) == [meta_a])
	h._hud.tile_detail.meta_hover_ended.emit(meta_a)
	await h._settle()
	# -- a press opens that row's job
	DoorQ.press(h._hud, ancestors)
	await h._settle()
	h._assert_hud("the first door opens its job (%s)" % h._hud._jobs.subject_key(),
		h._hud._jobs.subject_key() == _job_key(BELIEF_BRANCH))
	await h._save("tile_branches_door_selected")
	DoorQ.press(h._hud, stores)
	await h._settle()
	h._assert_hud("the store door opens the store's job, not the first's (%s)" % h._hud._jobs.subject_key(),
		h._hud._jobs.subject_key() == _job_key(STORES_BRANCH))
	_close_job()
	await h._settle()
	# -- standing facts: the crew rides the row, and the hover carries the refusal-free row sentence
	_stage(_band(CREW_TWO, CREW_NONE), pit, 1.0, 1.0)
	h._show_tile(_tile(BELIEF_PRESENT))
	await h._settle()
	h._assert_hud("a crew on the belief branch is counted in words on the Sacred site row (%s)"
			% DoorQ.mark_cell_text(h._hud, ancestors),
		DoorQ.mark_text(h._hud, ancestors) == str(CREW_TWO)
			and DoorQ.mark_state(h._hud, ancestors).get("crewed", false) == true)
	h._assert_hud("…and the store row, with nobody on it, says no crew (`%s`)"
			% DoorQ.mark_cell_text(h._hud, stores),
		DoorQ.mark_text(h._hud, stores) == ""
			and DoorQ.is_door(h._hud, stores)
			and DoorQ.mark_state(h._hud, stores).get("crewed", true) == false)
	await h._save("tile_branches_door_crews")
	_stage(_band(CREW_NONE, CREW_NONE), [], 0.0, 0.0)

## **THE WORK TAB TILE ROW'S ART AND ITS PROGRESS** (issue #709). A queued dig carrying the wire's
## `build_fraction` 0.25 reads 25% on the chip -- asserted on the fill layer's stamped amount and on the chip's
## own label, found by meta, not by a text search of the row -- and the icon slot and the chip wear the
## `HudSprites` art of the branch's built rung. A HELD row with nothing queued offers the rung with the same art.
const QUEUED_BUILD_FRACTION := 0.25
const STORED_FOOD := 14.49
const STORE_CAPACITY := 400.0
const ROW_HOST_POS := Vector2(24.0, 24.0)
const ROW_HOST_WIDTH := 360.0

func _chip_label(chip: Node) -> Label:
	for node in chip.find_children("*", "Label", true, false):
		return node as Label
	return null

func _chip_texture(chip: Node) -> Texture2D:
	for node in chip.find_children("*", "TextureRect", true, false):
		return (node as TextureRect).texture
	return null

## ---- A STORAGE PIT'S CONTENTS AND REACH, ON BOTH SURFACES (issue #711) --------------------------------
const NBSP := "\u00a0"
const STORE_PAIR := "14" + NBSP + "/" + NBSP + "400"
const STORE_LINE := STORE_PAIR + " stored"
const STORE_LINE_SPOILING := STORE_LINE + " · 3 spoiled"
const STORE_LINE_OUT := STORE_LINE + " · out of reach"
## The tile card's form: no `stored`, the rest of the clauses identical.
const CARD_LINE := STORE_PAIR
const CARD_LINE_WARN := STORE_PAIR
const PIT_NAME := "Storage pit"
const SHELF_LIFE_TURNS := 6.0
const OTHER_PEOPLES_BAND_ID_OFFSET := 900
const SPOILED_THIS_TURN := 3.0

func _store_row(owned: bool, owner_id: int, in_reach: bool, spoiled: float) -> Dictionary:
	var row := _improvement_row(STORES_BRANCH, "food_stores:storage_pit")
	row["stored_food"] = STORED_FOOD
	row["store_capacity"] = STORE_CAPACITY
	row["store_spoiled"] = spoiled
	row["has_store_owner"] = owned
	row["store_owner_band"] = owner_id
	row["store_in_reach"] = in_reach
	row["own_people"] = true
	return row

func _store_card_markup(band: Dictionary, row: Dictionary, held: Array) -> String:
	band["held_stores"] = held
	_stage(band, [row], 1.0, 1.0)
	h._show_tile(_tile(BELIEF_PRESENT))
	await h._settle()
	return Readout.art_to_glyph(String(h._hud.tile_detail.text))

func _warn_value(markup: String, value: String) -> bool:
	return markup.contains("[color=#%s]%s" % [DetailCardLook.recolor_hex(HudStyle.WARN_HEX), value])

func _plain_value(markup: String, value: String) -> bool:
	return markup.contains("[color=#%s]%s" % [DetailCardLook.recolor_hex(HudStyle.INK_HEX), value])

# ---- A HELD DRYING RACK KEEPS TWO CLASSES: ONE `held_stores` ROW EACH, ONE LINE --------------------
const RACK_BRANCH := "camp_stores"
const RACK_RUNG := "camp_stores:drying_rack"
const RACK_FLESH_TURNS := 20.0
const RACK_PLANT_TURNS := 30.0
const RACK_HELD_LINE := "meat keeps 20 turns, greens 30"
const RACK_SAVED_FLESH := 1.2
const RACK_SAVED_PLANT := 0.8
const RACK_SAVES_TEXT := "meat 1.2, greens 0.8"
const RACK_FRAME_POSITION := Vector2(500.0, 300.0)
const RACK_FRAME_SCALE := Vector2(2.0, 2.0)

func _held_rack_claims() -> void:
	var band := _band(CREW_NONE, CREW_NONE)
	band["storage_saves"] = []
	band["held_stores"] = [
		{"rung": RACK_RUNG, "keeping": "flesh", "shelf_life_turns": RACK_FLESH_TURNS},
		{"rung": RACK_RUNG, "keeping": "fresh_plant", "shelf_life_turns": RACK_PLANT_TURNS}]
	var unbuilt := {"spoil_ahead": [{"keeping": "flesh", "food": 2.0}], "storage_saves": [
		{"rung": RACK_RUNG, "keeping": "flesh", "food_saved": RACK_SAVED_FLESH, "lesson_known": true},
		{"rung": RACK_RUNG, "keeping": "fresh_plant", "food_saved": RACK_SAVED_PLANT, "lesson_known": true}]}
	h._assert_hud("unbuilt rack: the spoil card's action lists each class's saving, never a sum",
		VitalsIssues.food_issues(unbuilt, []).any(func(i): return (i["actions"] as Array).any(
			func(a): return String(a["label"]).contains("saves " + RACK_SAVES_TEXT))))

func _store_reach_claims() -> void:
	var band := _band(CREW_NONE, CREW_NONE)
	var own_id := int(band["band_id"])
	var band_name := HudFormat.band_name(band)
	# -- the Work tab line: in reach (no clause), out of reach (clause + WARN), unowned (no clause)
	var held := [{"rung": "food_stores:storage_pit", "keeping": "dry", "shelf_life_turns": SHELF_LIFE_TURNS}]
	var near := await _store_card_markup(band, _store_row(true, own_id, true, 0.0), held)
	var near_hover := _reason_text(STORES_BRANCH)
	h._assert_hud("tile card, in reach: `Storage pit  14 / 400`, the store's name the key, not the quiet ink",
		near.contains(PIT_NAME) and _plain_value(near, CARD_LINE) and not near.contains("Food stores")
			and not near.contains("⚠") and not near.contains("out of reach") and not near.contains("stored") and not _warn_value(near, CARD_LINE))
	h._assert_hud("tile card, in reach: the row is still a door", _is_door(STORES_BRANCH))
	await h._save("tile_store_in_reach")
	var far := await _store_card_markup(band, _store_row(true, own_id, false, 0.0), held)
	var far_hover := _reason_text(STORES_BRANCH)
	h._assert_hud("tile card, out of reach: the pair and the words `out of reach`",
		far.contains(PIT_NAME) and far.contains(CARD_LINE_WARN)
			and far.contains(HudSelectionVocab.WARN_WORD_OUT_OF_REACH))
	await h._save("tile_store_out_of_reach")
	var spoiled_card := await _store_card_markup(band, _store_row(true, own_id, true, SPOILED_THIS_TURN), held)
	h._assert_hud("tile card, spoiling in reach: the pair in the quiet ink, the spoiled line on the hover",
		spoiled_card.contains(CARD_LINE_WARN) and _warn_value(spoiled_card, CARD_LINE)
			and not spoiled_card.contains("spoiled") and _reason_text(STORES_BRANCH).contains(HudWorkVocab.STORE_SPOILED_HOVER_FORMAT % 3))
	# -- the hover
	var owner_line := HudWorkVocab.STORE_OWNER_HOVER_FORMAT % band_name
	var near_ok := HudWorkVocab.STORE_IN_REACH_HOVER_FORMAT % band_name
	var far_ok := HudWorkVocab.STORE_OUT_OF_REACH_HOVER_FORMAT % band_name
	var shelf_ok := HudWorkVocab.STORE_SHELF_LIFE_HOVER_FORMAT % int(SHELF_LIFE_TURNS)
	h._assert_hud("hover, in reach: owner, in-reach sentence, shelf life, each its own line (%s)" % near_hover,
		near_hover.contains(owner_line + "\n") and near_hover.contains(near_ok) and near_hover.contains(shelf_ok)
			and not near_hover.contains(far_ok))
	h._assert_hud("hover, out of reach: owner and the too-far sentence, not the in-reach one (%s)" % far_hover,
		far_hover.contains(owner_line) and far_hover.contains(far_ok) and not far_hover.contains(near_ok))
	var no_shelf := await _store_card_markup(band, _store_row(true, own_id, true, 0.0), [])
	var no_shelf_hover := _reason_text(STORES_BRANCH)
	h._assert_hud("hover: no shelf-life sentence where the held_stores row is not published",
		no_shelf.contains(CARD_LINE) and not no_shelf_hover.contains("Dry food keeps")
			and no_shelf_hover.contains(owner_line))
	# -- a store owned by a band that is not the player's, an unowned one, an unpublished one
	var foreign_row := _store_row(true, own_id + OTHER_PEOPLES_BAND_ID_OFFSET, false, 0.0)
	foreign_row["own_people"] = false
	var foreign := await _store_card_markup(band, foreign_row, held)
	var foreign_hover := _reason_text(STORES_BRANCH)
	h._assert_hud("tile card, store owned by a band that is not ours: the rung name only, nothing on the hover",
		_plain_value(foreign, PIT_NAME) and not foreign.contains(CARD_LINE) and not foreign.contains("stored") and not foreign.contains("out of reach")
			and not foreign_hover.contains("Dug by"))
	var orphan := await _store_card_markup(band, _store_row(false, 0, false, 0.0), held)
	h._assert_hud("tile card, store with no owner that holds food is still ours: `Storage pit  14 / 400`",
		orphan.contains(PIT_NAME) and _plain_value(orphan, CARD_LINE) and not orphan.contains("stored"))
	var unpublished := _improvement_row(STORES_BRANCH, "food_stores:storage_pit")
	unpublished["has_store_owner"] = true
	unpublished["store_owner_band"] = own_id
	var bare := await _store_card_markup(band, unpublished, held)
	h._assert_hud("tile card, store with nothing published: the rung name only, never `0 / 0`",
		_plain_value(bare, PIT_NAME) and not bare.contains("0 / 0"))
	# -- a monument row is unchanged beside an out-of-reach pit
	_stage(band, [_improvement_row(BELIEF_BRANCH, "belief:monument"), _store_row(true, own_id, false, 0.0)], 1.0, 1.0)
	h._show_tile(_tile(BELIEF_PRESENT))
	await h._settle()
	var mon := String(h._hud.tile_detail.text)
	h._assert_hud("tile card, monument row: no store clause and no store hover",
		not _reason_text(BELIEF_BRANCH).contains("Dug by") and not mon.contains("Monument ·"))
	_stage(_band(CREW_NONE, CREW_NONE), [], 0.0, 0.0)
	h._hud.update_tile_improvements([])

const SLED_ITEM := "sled"
const KIT_SENTENCE := "⚠ Short 1 worker · no free sled\nFix: make sled — rows carrying their kit are staffed first"
const HANDS_SENTENCE := "⚠ Short 1 worker · no spare hands\nFix: raise this row's Priority · lower another row's Max"

## The job on each store branch, with and without a crew: it opens on that branch and names its rung.
func _job_rung_claims() -> void:
	var rung_names := {BELIEF_BRANCH: "Monument", STORES_BRANCH: "Storage pit"}
	h._hud.update_tile_beliefs({Vector2i(TILE_X, TILE_Y): BELIEF_PRESENT})
	for crewed in [false, true]:
		var band := _band(CREW_TWO if crewed else CREW_NONE, CREW_TWO if crewed else CREW_NONE)
		_stage(band, [], 1.0, 1.0)
		h._show_tile(_tile(BELIEF_PRESENT))
		await h._settle()
		for branch in [BELIEF_BRANCH, STORES_BRANCH]:
			var label := "%s job, %s" % [branch, "crewed" if crewed else "no crew yet"]
			_press_door(branch)
			await h._settle()
			h._assert_hud("%s: the door opens it (%s)" % [label, h._hud._jobs.subject_key()],
				h._hud._jobs.subject_key() == _job_key(branch))
			h._assert_hud("%s: …and it names the branch's own rung (%s)" % [label, _job_text()],
				_job_text().to_lower().contains(String(rung_names[branch]).to_lower()))
			_close_job()
			await h._settle()
	h._hud.update_tile_beliefs({})
	_stage(_band(CREW_NONE, CREW_NONE), [], 0.0, 0.0)
