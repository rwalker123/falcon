extends RefCounted

## THE KNOWLEDGE SCREEN — what your people know, what they are learning, and what they have earned and
## are not using (`docs/plan_knowledge_screen.md` §3, §4).
##
## One chapter of the `ui_preview` state walk, run in the order `ui_preview.gd`'s `CHAPTERS` lists it.
## **The order is load-bearing** — states render into one long-lived `HudLayer`, so a chapter moved is
## a set of frames changed. See `.claude/rules/client/test-harnesses.md`.
##
## ---
##
## ## MOST OF THIS CHAPTER IS PNG-LESS, AND THAT IS THE POINT OF IT
##
## Every claim this screen makes renders as a perfectly plausible PICTURE whatever it says. A filter
## pill reading `2`, a greyed row, the clause *"nothing is using it"*, a `3` on the launcher's pip —
## a screenshot cannot tell a correct one from a wrong one, and neither can a reviewer. So the
## derivation is asked of `KnowledgeRoster` directly, with models staged here, and the frames are for
## the LAYOUT alone.
##
## ## THE FIXTURES DERIVE THEIR STANDING RUNG; THEY NEVER STATE IT
##
## `SourceForecast.improvement_is_done` reads one wire field, `current_rung`, so a hand-built source
## that omits it reads as **nothing has been built here** — which is a plausible frame with every
## other assertion green. Every patch and herd below goes through `fixtures_rung.gd`, the whole test
## tree's ONE transcription of the sim's own derivation, off the same flags the row already carries.
## **No fixture in this file spells a rung key.**
##
## ## AND THE OWNERSHIP FIXTURES DO NOT HARD-CODE THE FIELD UNDER TEST
##
## The plant half's ownership test is the patch's own `owner`, and the animal half's is the band's own
## hunt ASSIGNMENTS — a herd carries no owner field client-side. So the rival-patch and rival-herd
## claims are staged by giving a patch a different faction and by leaving a herd off the band's
## assignment list, which is what the shipped scans actually read.

## The checkpoints this chapter owes the walk — assertions made plus frames saved, as a FLOOR.
## See `ui_preview.gd`'s `CHAPTER_EXPECTED_CHECKPOINTS` for what it catches and why it lives here.
const EXPECTED_CHECKPOINTS := 215

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
## The ladder's KNOWLEDGE ROSTER and its progress row, in the wire's own shapes. Shared with the
## `turn_orb` and `herd_graze_pen` chapters, which name a discovery and must call it the same thing.
const KnowledgeFx := preload("res://tools/ui_preview/fixtures_knowledge.gd")
## The rung derivation, shared with `map_preview` / `band_panel_preview` / `snapshot_alias_guard`.
const RungFx := preload("res://tools/ui_preview/fixtures_rung.gd")
const NodeQuery := preload("res://tools/ui_preview/node_query.gd")
const InputProbe := preload("res://tools/ui_preview/input_probe.gd")

## The `ui_preview` harness node: the HUD under test, plus `_settle` / `_save` / `_assert_hud`.
var h

## This chapter's band. Its own entity, so it cannot be confused with the reference band the rest of
## the run uses.
const KNOWLEDGE_BAND_ENTITY := 981
## A rival faction, for the ownership claims. Anything but `HudConst.PLAYER_FACTION_ID`.
const RIVAL_FACTION := 3

## The ladder progresses the mixed model stages. Chosen so that every one of the five filters has a
## DIFFERENT non-zero count — a fixture in which two filters coincide cannot tell them apart.
const PROGRESS_KNOWN := 1.0
## `close`'s threshold is 0.60, so this is comfortably inside it and this one comfortably outside.
const PROGRESS_CLOSE := 0.71
const PROGRESS_EARLY := 0.18

## The craft ladder's published denominator. The client draws no scale of its own, so a fixture that
## omitted this would put every craft meter at zero.
const CRAFT_THRESHOLD := 20.0
const CRAFT_PROGRESS_CLOSE := 16.0

## The three crafts the shipped roster carries, and the one recipe each that this chapter prices.
const CRAFT_TANNING := "tanning"
const CRAFT_WEAVING := "weaving"
const CRAFT_BONE := "bone_working"
const RECIPE_TUNIC := "hide_tunic"
const RECIPE_BASKET := "reed_basket"
const RECIPE_AWL := "bone_awl"
const ITEM_TUNIC := "tunic"
const ITEM_AWL := "awl"
## A recipe whose output is a MATERIAL rather than an item — the `stock` group, the other half of
## "your people are holding something made of it".
const RECIPE_LEATHER := "cure_leather"
const MATERIAL_LEATHER := "leather"

## The turn the walk starts on, and the one it advances to for the "new this turn" pair. Two DIFFERENT
## turns, because the diff is keyed on the turn changing and a re-render inside one turn must not
## re-arm it.
const TURN_FIRST := 40
const TURN_SECOND := 41
## A THIRD turn, for the knowledge-only delta: the diff has to roll on a frame that carries no
## populations section at all, and that needs a turn the diff has not already been rolled on.
const TURN_THIRD := 42

## Pace fixtures. A rate and a band count per shape, and the turns each must read as, derived by hand
## from `ceil((1 - progress) / rate)` with a quotient off a whole number so float rounding cannot move
## the ceiling.
const PRACTICE_RATE_MANY := 0.02
const PRACTITIONERS_MANY := 3
const PRACTICE_RATE_ONE := 0.02
const PRACTICE_RATE_ALONE := 0.06
const PROGRESS_ROADBUILDING := 0.35
const PROGRESS_WOODCRAFT := 0.55
## 0.29 / 0.02, 0.65 / 0.02 and 0.45 / 0.06, each rounded up.
const PACE_TURNS_MANY := 15
const PACE_TURNS_ONE_BAND := 33
const PACE_TURNS_ALONE := 8
## The finished-things count a learning craft reads.
const CRAFT_ITEMS_LEFT := 4
## The step between the progresses of the crowded model's knowledges (small enough that all stay under 1).
const MANY_LEARNING_STEP := 0.03

func run(harness) -> void:
	h = harness
	# ⛔ **THE ROSTER GOES IN FIRST, AND WITHOUT IT THERE IS NO LADDER AT ALL.** The rows are built
	# from the wire now, so this push is what the panel is made of — not a detail of one state.
	h._hud.update_ladder_knowledge(KnowledgeFx.ladder_roster())
	h._hud.update_ladder_rungs(KnowledgeFx.ladder_rungs())
	# …and the SUBJECT AREAS' display order beside it, the same per-world declaration one level up.
	h._hud.update_ladder_areas(KnowledgeFx.ladder_areas())
	_assert_greyed_zero_tracks()
	_assert_the_roster_builds_the_rows()
	_assert_ladder_usage()
	_assert_craft_usage()
	_assert_six_more_webs()
	_assert_pill_counts_are_the_lists()
	_assert_now_sections()
	_assert_pace_lines()
	_assert_copy_coverage()
	_assert_the_areas_gather_the_domains()
	await _assert_source_ownership()
	await _assert_six_more_sources()
	await _assert_new_this_turn()
	await _knowledge_frames()
	await _assert_interaction()
	await _assert_launcher_pip()
	await _assert_late_catalogue_is_not_learned()
	await _assert_loaded_world_is_not_learned()
	await _assert_a_section_arriving_late_on_a_transition_turn_is_learned()
	await _contact_lessons_on_screen()
	await _unit_sizes_on_screen()

# ---- the live panel's parts, found by the metas the panel stamps on them --------------------

func _panel() -> KnowledgePanel:
	return h._hud.knowledge_panel().panel()

## The first node under `root` whose `meta` equals `value` (a string compare), or `null`.
func _find_meta(root: Node, meta: String, value: String) -> Node:
	if root == null:
		return null
	if root.has_meta(meta) and str(root.get_meta(meta)) == value:
		return root
	for child in root.get_children():
		var found: Node = _find_meta(child, meta, value)
		if found != null:
			return found
	return null

## The pressable thing for a knowledge: its token in a domain row, else its row in a list.
func _pressable(key: String) -> Control:
	var panel := _panel()
	if panel == null:
		return null
	var candidates: Array[Node] = panel.find_children("*", "Control", true, false)
	for candidate in candidates:
		var control := candidate as Control
		if control.has_meta(HudKnowledgeVocab.NODE_META) \
				and String(control.get_meta(HudKnowledgeVocab.NODE_META)) == key \
				and control.mouse_filter != Control.MOUSE_FILTER_IGNORE:
			return control
	return _find_meta(panel, HudKnowledgeVocab.ROW_META, key) as Control

func _press_node(key: String) -> bool:
	var control := _pressable(key)
	if control == null:
		return false
	await _click(control)
	return true

func _press_tab(key: StringName) -> bool:
	var tab := _find_meta(_panel(), HudKnowledgeVocab.TAB_META, String(key)) as Control
	if tab == null:
		return false
	await _click(tab)
	return true

func _press_pill(key: StringName) -> bool:
	var pill := _find_meta(_panel(), HudKnowledgeVocab.PILL_META, String(key)) as Control
	if pill == null:
		return false
	await _click(pill)
	return true

func _press_clear() -> bool:
	var clear := _find_meta(_panel(), HudKnowledgeVocab.CLEAR_META, "true") as Control
	if clear == null:
		return false
	await _click(clear)
	return true

## A real left click at a control's own centre, through the viewport. **The control is FREED by the
## press** — every one of these rebuilds the panel — so nothing may touch it after this returns.
func _click(control: Control) -> void:
	var viewport: Viewport = h.get_viewport()
	var point := InputProbe.canvas_to_window(viewport, h.get_window(),
		control.get_global_rect().get_center())
	InputProbe.hover(viewport, point)
	await h.get_tree().process_frame
	InputProbe.press_left(viewport, point)
	await h.get_tree().process_frame
	InputProbe.release_left(viewport, point)
	await h._settle()

## The size the first frame gave the card; every later frame is held to it.
var _card_base := Vector2.ZERO

## ⛔ **THE CARD NEVER CHANGES SIZE**, whatever tab, pill or reading is up. Asserted on EVERY frame
## this chapter saves, so a view that breathes the card fails on its own frame rather than in a
## dedicated test that did not think to open it.
func _frame(frame_name: String) -> void:
	await h._settle()
	var card := _panel().card().size
	if _card_base == Vector2.ZERO:
		_card_base = card
	h._assert_hud("knowledge — `%s` holds the card's size (%s, first frame %s)"
			% [frame_name, str(card), str(_card_base)],
		card.is_equal_approx(_card_base))
	await h._save(frame_name)

# ---- the models the frames and asserts stage ------------------------------------------------

## A practice entry, `{knowledge_id: {practice_per_turn, practitioners}}`, for each shape Pace has.
func _practice_all_shapes() -> Dictionary:
	return {
		"seed_selection": KnowledgeFx.practice_entry(PRACTICE_RATE_MANY, PRACTITIONERS_MANY),
		"penning": KnowledgeFx.practice_entry(0.0, 0),
		"roadbuilding": KnowledgeFx.practice_entry(PRACTICE_RATE_ONE, 1),
		"woodcraft": KnowledgeFx.practice_entry(PRACTICE_RATE_ALONE, 0),
	}

## The tracks the frames stage: the mixed set plus two more learning ladder knowledges, so every Pace
## shape (many bands, paused, one band, no band named) has a node to be read on.
func _tracks_with_pace() -> Dictionary:
	var tracks := _tracks_mixed()
	tracks["roadbuilding"] = PROGRESS_ROADBUILDING
	tracks["woodcraft"] = PROGRESS_WOODCRAFT
	return tracks

## The three crafts, weaving partly learned with a finished-things count and two bands working it.
func _craft_knowledge_with_pace() -> Array:
	return [
		_craft(CRAFT_TANNING, "Tanning", true, CRAFT_THRESHOLD),
		_craft(CRAFT_WEAVING, "Weaving", false, CRAFT_PROGRESS_CLOSE, CRAFT_ITEMS_LEFT, PRACTITIONERS_MANY),
		_craft(CRAFT_BONE, "Bone-working", false, 0.0),
	]

## The ladder ids at distinct progress under the cap's reach, for the Coming along cap.
func _tracks_many_learning() -> Dictionary:
	var tracks := {}
	var step := 0.0
	for track in KnowledgeFx.ladder_track_ids():
		step += MANY_LEARNING_STEP
		tracks[track] = step
	return tracks

# ---- pills, now sections, pace, copy: asserted PNG-less -------------------------------------

## **A PILL'S COUNT AND ITS LIST ARE ONE PREDICATE.** Four filters over the mixed model, each counted,
## listed and grouped, and the three must agree — a count and a list built apart agree on a screenshot
## and disagree in play.
func _assert_pill_counts_are_the_lists() -> void:
	var model := _mixed_model()
	var domains := KnowledgeRoster.build_domains(model)
	var nodes := KnowledgeRoster.flatten(domains)
	var areas := KnowledgeRoster.group_areas(domains, KnowledgeFx.ladder_areas())
	var wanted := {
		HudKnowledgeVocab.FILTER_KNOWN: 3,
		HudKnowledgeVocab.FILTER_LEARNING: 3,
		HudKnowledgeVocab.FILTER_READY: 1,
		HudKnowledgeVocab.FILTER_NEW: 1,
	}
	var counts := KnowledgeRoster.pill_counts(nodes)
	for filter in wanted:
		var counted := KnowledgeRoster.count_matching(nodes, filter)
		var listed := KnowledgeRoster.matching(nodes, filter).size()
		var grouped := 0
		for group in KnowledgeRoster.pill_groups(areas, filter):
			grouped += int((group[HudKnowledgeVocab.DOMAIN_NODES] as Array).size())
		h._assert_hud("knowledge — the `%s` pill counts %d, lists %d, groups %d (wanted %d)"
				% [filter, counted, listed, grouped, int(wanted[filter])],
			counted == int(wanted[filter]) and listed == counted and grouped == counted
				and (not counts.has(filter) or int(counts[filter]) == counted))
	# …and a known node is never `learning`, and `new` implies known.
	var leaked := 0
	for node in nodes:
		if KnowledgeRoster.matches(node, HudKnowledgeVocab.FILTER_LEARNING) \
				and String(node[HudKnowledgeVocab.NODE_STATE]) == HudKnowledgeVocab.NODE_STATE_KNOWN:
			leaked += 1
		if KnowledgeRoster.matches(node, HudKnowledgeVocab.FILTER_NEW) \
				and String(node[HudKnowledgeVocab.NODE_STATE]) != HudKnowledgeVocab.NODE_STATE_KNOWN:
			leaked += 1
	h._assert_hud("knowledge — no known node is `learning` and no unknown node is `new` (%d leaked)" % leaked,
		leaked == 0)

## The Now tab's three sections: LEARNED THIS TURN, COMING ALONG (closest first, capped), READY TO USE.
func _assert_now_sections() -> void:
	var model := _mixed_model()
	var nodes := KnowledgeRoster.flatten(KnowledgeRoster.build_domains(model))
	var sections := KnowledgeRoster.now_sections(nodes)
	h._assert_hud("knowledge — Now: one learned this turn, three coming along, one ready (%d/%d/%d)"
			% [(sections[HudKnowledgeVocab.FILTER_NEW] as Array).size(),
				(sections[HudKnowledgeVocab.FILTER_LEARNING] as Array).size(),
				(sections[HudKnowledgeVocab.FILTER_READY] as Array).size()],
		(sections[HudKnowledgeVocab.FILTER_NEW] as Array).size() == 1
			and (sections[HudKnowledgeVocab.FILTER_LEARNING] as Array).size() == 3
			and (sections[HudKnowledgeVocab.FILTER_READY] as Array).size() == 1)
	var closest: Array = sections[HudKnowledgeVocab.FILTER_LEARNING]
	var sorted := true
	for index in range(1, closest.size()):
		if float(closest[index - 1][HudKnowledgeVocab.NODE_PROGRESS]) \
				< float(closest[index][HudKnowledgeVocab.NODE_PROGRESS]):
			sorted = false
	h._assert_hud("knowledge — Now: coming along runs closest first", sorted)
	# Herding is BOTH new and ready in this model, so the tab counts it once: 3 learning + 1 node that is
	# new and ready = 4 distinct nodes, not 5.
	var herding := KnowledgeRoster.find_node(nodes, "herding")
	h._assert_hud("knowledge — Now: the fixture has a node that is both new and ready",
		KnowledgeRoster.matches(herding, HudKnowledgeVocab.FILTER_NEW)
			and KnowledgeRoster.matches(herding, HudKnowledgeVocab.FILTER_READY))
	h._assert_hud("knowledge — Now: the tab counts DISTINCT nodes, a new-and-ready one once (%d)"
			% KnowledgeRoster.now_count(nodes), KnowledgeRoster.now_count(nodes) == 4)
	# The cap: every ladder knowledge learning at once still lists only COMING_ALONG_CAP.
	var crowded := _model(_tracks_many_learning(), [], [])
	var crowded_nodes := KnowledgeRoster.flatten(KnowledgeRoster.build_domains(crowded))
	var crowded_learning: Array = KnowledgeRoster.now_sections(crowded_nodes)[HudKnowledgeVocab.FILTER_LEARNING]
	h._assert_hud("knowledge — Now: coming along stops at %d however many are learning (%d, of %d learning)"
			% [HudKnowledgeVocab.COMING_ALONG_CAP, crowded_learning.size(),
				KnowledgeRoster.count_matching(crowded_nodes, HudKnowledgeVocab.FILTER_LEARNING)],
		crowded_learning.size() == HudKnowledgeVocab.COMING_ALONG_CAP
			and KnowledgeRoster.count_matching(crowded_nodes, HudKnowledgeVocab.FILTER_LEARNING)
				> HudKnowledgeVocab.COMING_ALONG_CAP)

## Every Pace shape, asserted on the composed line.
func _assert_pace_lines() -> void:
	var model := _model(_tracks_with_pace(), [], [])
	model[KnowledgeRoster.MODEL_PRACTICE] = _practice_all_shapes()
	model[KnowledgeRoster.MODEL_CRAFT_KNOWLEDGE] = _craft_knowledge_with_pace()
	var nodes := KnowledgeRoster.flatten(KnowledgeRoster.build_domains(model))
	var many := KnowledgeRoster.find_node(nodes, "seed_selection")
	h._assert_hud("knowledge — pace: many bands (%s)" % HudKnowledgeVocab.pace_line(many),
		HudKnowledgeVocab.pace_line(many)
			== HudKnowledgeVocab.PACE_TURNS_FORMAT % PACE_TURNS_MANY
				+ HudKnowledgeVocab.PACE_BANDS_FORMAT % PRACTITIONERS_MANY)
	var paused := KnowledgeRoster.find_node(nodes, "penning")
	h._assert_hud("knowledge — pace: nothing practising reads Paused (%s)" % HudKnowledgeVocab.pace_line(paused),
		HudKnowledgeVocab.pace_line(paused) == HudKnowledgeVocab.PACE_PAUSED)
	h._assert_hud("knowledge — a paused ROW names the work itself (%s)"
			% HudKnowledgeVocab.row_line(paused, HudKnowledgeVocab.FILTER_LEARNING),
		HudKnowledgeVocab.row_line(paused, HudKnowledgeVocab.FILTER_LEARNING)
			== HudKnowledgeVocab.PACE_PAUSED_ROW_FORMAT % HudKnowledgeVocab.learned_by_tail(paused)
		and not HudKnowledgeVocab.row_line(paused, HudKnowledgeVocab.FILTER_LEARNING).contains("above"))
	var one := KnowledgeRoster.find_node(nodes, "roadbuilding")
	h._assert_hud("knowledge — pace: one band (%s)" % HudKnowledgeVocab.pace_line(one),
		HudKnowledgeVocab.pace_line(one)
			== HudKnowledgeVocab.PACE_TURNS_FORMAT % PACE_TURNS_ONE_BAND + HudKnowledgeVocab.PACE_BAND_ONE)
	var alone := KnowledgeRoster.find_node(nodes, "woodcraft")
	h._assert_hud("knowledge — pace: a rate with no band named says only the turns (%s)"
			% HudKnowledgeVocab.pace_line(alone),
		HudKnowledgeVocab.pace_line(alone) == HudKnowledgeVocab.PACE_TURNS_FORMAT % PACE_TURNS_ALONE)
	var weaving := KnowledgeRoster.find_node(nodes, CRAFT_WEAVING)
	h._assert_hud("knowledge — pace: a craft counts finished things (%s)" % HudKnowledgeVocab.pace_line(weaving),
		HudKnowledgeVocab.pace_line(weaving) == HudKnowledgeVocab.PACE_CRAFT_FORMAT % CRAFT_ITEMS_LEFT
			+ HudKnowledgeVocab.PACE_BANDS_FORMAT % PRACTITIONERS_MANY)
	var known := KnowledgeRoster.find_node(nodes, "cultivation")
	h._assert_hud("knowledge — pace: a known knowledge has none", HudKnowledgeVocab.pace_line(known) == "")

## ⛔ **EVERY KNOWLEDGE ON THE SCREEN READS, AND EVERY ONE THAT CAN BE READY SAYS WHAT TO DO.** The
## whole shipped roster plus the crafts: a note, a learned-by line, and — for each one the unspent
## question can be asked of — a hint. Plus an authored blurb for every area the screen draws.
func _assert_copy_coverage() -> void:
	var model := _model({}, [], [])
	model[KnowledgeRoster.MODEL_LADDER_ROSTER] = KnowledgeFx.ladder_roster_complete()
	model[KnowledgeRoster.MODEL_CRAFT_KNOWLEDGE] = _craft_knowledge_all_known()
	model[KnowledgeRoster.MODEL_RECIPES] = _recipes()
	model[KnowledgeRoster.MODEL_ARMY_LEARNING] = KnowledgeFx.decimal_army_learning()
	var domains := KnowledgeRoster.build_domains(model)
	var nodes := KnowledgeRoster.flatten(domains)
	var no_note: Array[String] = []
	var no_learned_by: Array[String] = []
	var no_hint: Array[String] = []
	for node in nodes:
		var key := String(node[HudKnowledgeVocab.NODE_KEY])
		if String(node[HudKnowledgeVocab.NODE_NOTE]) == "":
			no_note.append(key)
		if HudKnowledgeVocab.learned_by_tail(node) == "":
			no_learned_by.append(key)
		if bool(node[HudKnowledgeVocab.NODE_UNSPENT_TESTABLE]) \
				and String(node[HudKnowledgeVocab.NODE_HINT]) == "":
			no_hint.append(key)
	h._assert_hud("knowledge — every node states what it lets your people do (missing %s)" % str(no_note),
		no_note.is_empty())
	h._assert_hud("knowledge — every node states how it is learned (missing %s)" % str(no_learned_by),
		no_learned_by.is_empty())
	h._assert_hud("knowledge — every node that can be ready to use says what to do (missing %s)" % str(no_hint),
		no_hint.is_empty())
	var no_blurb: Array[String] = []
	var area_keys: Array[StringName] = []
	for area in KnowledgeRoster.group_areas(domains, KnowledgeFx.ladder_areas()):
		area_keys.append(StringName(area[HudKnowledgeVocab.AREA_KEY]))
	for area_key in area_keys:
		if HudKnowledgeVocab.area_blurb(area_key) == "":
			no_blurb.append(String(area_key))
	h._assert_hud("knowledge — every area drawn carries its one-line blurb (%s; missing %s)"
			% [str(area_keys), str(no_blurb)],
		no_blurb.is_empty() and area_keys.size() >= 4)
	h._assert_hud("knowledge — an area with no authored blurb draws none",
		HudKnowledgeVocab.area_blurb(&"nowhere") == "")
	# The retired words stay retired, in every line the roster composes.
	var banned := ["rung", "climb"]
	var offenders: Array[String] = []
	for node in nodes:
		for text in [String(node[HudKnowledgeVocab.NODE_NOTE]), String(node[HudKnowledgeVocab.NODE_HINT]),
				HudKnowledgeVocab.learned_by_tail(node), " ".join(PackedStringArray(node[HudKnowledgeVocab.NODE_VERB]))]:
			for word in banned:
				if text.to_lower().contains(word):
					offenders.append("%s: %s" % [node[HudKnowledgeVocab.NODE_KEY], text])
	h._assert_hud("knowledge — no copy says rung or climb (%s)" % str(offenders), offenders.is_empty())

# ---- the frames -------------------------------------------------------------

## Turns the frame walk rolls the diff over, so a discovery is staged on a real transition.
const TURN_FRAME_SEED := 80
const TURN_FRAME_NEW := 81

func _knowledge_frames() -> void:
	var controller: KnowledgePanelController = h._hud.knowledge_panel()
	controller.reset_world_state()
	_card_base = Vector2.ZERO
	h._hud.update_band_alerts([_band([_hunt_assignment("worked")])])
	h._hud.update_forage_patches([_patch(6, 6, true, false)])
	h._set_world_herds([_herd("worked", RungFx.DOMESTICATION_COMPLETE, true)])
	h._hud.update_crafting_catalogues([], [], _recipes(), _craft_knowledge_untouched())

	# EARLY — one thing learning, nothing known: Now holds a coming-along list and nothing else.
	h._hud.update_overlay(TURN_FRAME_SEED, {})
	h._hud.update_intensification([_wire_tracks({"penning": PROGRESS_EARLY},
		{"penning": KnowledgeFx.practice_entry(PRACTICE_RATE_ALONE, 1)})])
	await h._settle()
	h._hud.open_knowledge_panel()
	await h._settle()
	h._assert_hud("knowledge — opens on the Now tab, with its coming-along list",
		_find_meta(_panel(), HudKnowledgeVocab.SECTION_META, String(HudKnowledgeVocab.FILTER_LEARNING)) != null)
	h._assert_hud("knowledge — early: the ready-to-use pill is disabled at zero",
		(_find_meta(_panel(), HudKnowledgeVocab.PILL_META, String(HudKnowledgeVocab.FILTER_READY)) as Button).disabled)
	await _frame("knowledge_now_early")
	h._hud.close_knowledge_panel()

	# MID — a discovery this turn, three coming along, one ready to use.
	h._hud.update_overlay(TURN_FRAME_NEW, {})
	h._hud.update_crafting_catalogues([], [], _recipes(), _craft_knowledge_with_pace())
	h._hud.update_intensification([_wire_tracks(_tracks_with_pace(), _practice_all_shapes())])
	await h._settle()
	h._hud.open_knowledge_panel()
	await h._settle()
	h._assert_hud("knowledge — mid: the Now tab draws all three sections",
		_find_meta(_panel(), HudKnowledgeVocab.SECTION_META, String(HudKnowledgeVocab.FILTER_NEW)) != null
		and _find_meta(_panel(), HudKnowledgeVocab.SECTION_META, String(HudKnowledgeVocab.FILTER_LEARNING)) != null
		and _find_meta(_panel(), HudKnowledgeVocab.SECTION_META, String(HudKnowledgeVocab.FILTER_READY)) != null)
	_assert_pace_row_unclipped("seed_selection", HudKnowledgeVocab.FILTER_LEARNING)
	await _frame("knowledge_now_mid")
	_assert_art_marks()

	# Every AREA tab, in the roster's order.
	for area_key in _area_keys(controller.areas()):
		var pressed := await _press_tab(area_key)
		h._assert_hud("knowledge — the `%s` tab is on screen" % area_key, pressed)
		h._assert_hud("knowledge — the `%s` tab draws its blurb exactly when one is authored" % area_key,
			(_find_meta(_panel(), HudKnowledgeVocab.BLURB_META, String(area_key)) != null)
				== (HudKnowledgeVocab.area_blurb(area_key) != ""))
		await _frame("knowledge_area_%s" % area_key)

	# Every PILL, then Clear.
	for filter in [HudKnowledgeVocab.FILTER_KNOWN, HudKnowledgeVocab.FILTER_LEARNING,
			HudKnowledgeVocab.FILTER_READY]:
		var pressed_pill := await _press_pill(filter)
		h._assert_hud("knowledge — the `%s` pill opens its list" % filter,
			pressed_pill and _find_meta(_panel(), HudKnowledgeVocab.BLURB_META, String(filter)) != null)
		if filter == HudKnowledgeVocab.FILTER_LEARNING:
			_assert_pace_row_unclipped("seed_selection", filter)
		await _frame("knowledge_pill_%s" % filter)
	var cleared := await _press_clear()
	h._assert_hud("knowledge — Clear returns to the tab (%s)" % str(cleared),
		cleared and _find_meta(_panel(), HudKnowledgeVocab.BLURB_META, String(HudKnowledgeVocab.FILTER_READY)) == null)
	await _frame("knowledge_pill_cleared")

	# The READING, one per shape of what it says.
	await _press_tab(HudKnowledgeVocab.TAB_NOW)
	await _frame("knowledge_reading_none")
	await _reading_frame("seed_selection", "knowledge_reading_pace_bands")
	await _reading_frame("penning", "knowledge_reading_paused")
	await _reading_frame(CRAFT_WEAVING, "knowledge_reading_craft_pace")
	# Storage sits under Food: its reading shows three chips.
	await _press_tab(&"food")
	await _reading_frame("storage", "knowledge_reading_storage")
	await _press_tab(HudKnowledgeVocab.TAB_NOW)
	await _reading_frame("herding", "knowledge_reading_ready")
	await _reading_frame("cultivation", "knowledge_reading_in_use")
	await _reading_frame("woodcraft", "knowledge_reading_pace_alone")
	h._hud.close_knowledge_panel()
	controller.reset_world_state()

## ⛔ A ROW'S PACE TEXT IS THE POINT OF THE ROW: its whole line, `· N bands doing it now` clause included,
## is on screen in at most two lines with nothing elided.
func _assert_pace_row_unclipped(key: String, mode: StringName) -> void:
	var row := _find_meta(_panel(), HudKnowledgeVocab.ROW_META, key)
	var node := KnowledgeRoster.find_node(h._hud.knowledge_panel().nodes(), key)
	var want := HudKnowledgeVocab.row_line(node, mode)
	var shown: Label = null
	for label in row.find_children("*", "Label", true, false):
		if (label as Label).text == want:
			shown = label
	h._assert_hud("knowledge — `%s` row in %s carries its full pace line (`%s`)" % [key, mode, want],
		shown != null and want.contains(HudKnowledgeVocab.PACE_BANDS_FORMAT % PRACTITIONERS_MANY))
	h._assert_hud("knowledge — …wrapped to %d lines at most with none hidden (%d lines, %d visible)"
			% [HudKnowledgeVocab.ROW_LINE_MAX_LINES, shown.get_line_count(), shown.get_visible_line_count()],
		shown.get_line_count() <= HudKnowledgeVocab.ROW_LINE_MAX_LINES
			and shown.get_visible_line_count() == shown.get_line_count())

## Open one knowledge's reading, assert it is the one mounted, save the frame, close it.
func _reading_frame(key: String, frame_name: String) -> void:
	var pressed := await _press_node(key)
	h._assert_hud("knowledge — `%s` can be pressed" % key, pressed)
	var reading := _find_meta(_panel(), HudKnowledgeVocab.READING_META, key)
	h._assert_hud("knowledge — pressing `%s` mounts its own reading" % key, reading != null)
	await _frame(frame_name)
	await _press_node(key)

# ---- interaction: selection, Esc, the orb's hand-over ---------------------------------------

func _assert_interaction() -> void:
	var controller: KnowledgePanelController = h._hud.knowledge_panel()
	h._hud.open_knowledge_panel()
	await h._settle()
	await _press_node("seed_selection")
	h._assert_hud("knowledge — pressing a knowledge opens its reading",
		_find_meta(_panel(), HudKnowledgeVocab.READING_META, "seed_selection") != null and controller.is_detail_open())
	await _press_node("seed_selection")
	h._assert_hud("knowledge — pressing it again closes the reading", not controller.is_detail_open())
	await _press_node("seed_selection")
	await _press_node("penning")
	h._assert_hud("knowledge — a second knowledge MOVES the reading, one at a time",
		_find_meta(_panel(), HudKnowledgeVocab.READING_META, "penning") != null
			and _find_meta(_panel(), HudKnowledgeVocab.READING_META, "seed_selection") == null)
	h._assert_hud("knowledge — Esc closes only the reading", controller.close_detail() and controller.is_open()
		and not controller.is_detail_open())
	h._assert_hud("knowledge — Esc with no reading open claims nothing", not controller.close_detail())
	# Any tab returns from a pill.
	await _press_pill(HudKnowledgeVocab.FILTER_KNOWN)
	await _press_tab(HudKnowledgeVocab.TAB_NOW)
	h._assert_hud("knowledge — a tab press leaves the pill view",
		_find_meta(_panel(), HudKnowledgeVocab.BLURB_META, String(HudKnowledgeVocab.FILTER_KNOWN)) == null)
	await _press_pill(HudKnowledgeVocab.FILTER_KNOWN)
	await _press_pill(HudKnowledgeVocab.FILTER_KNOWN)
	h._assert_hud("knowledge — the pill again returns to the tab",
		_find_meta(_panel(), HudKnowledgeVocab.BLURB_META, String(HudKnowledgeVocab.FILTER_KNOWN)) == null)
	h._assert_hud("knowledge — the card held its size through every press (%s of %s)"
			% [str(_panel().card().size), str(_card_base)],
		_panel().card().size.is_equal_approx(_card_base))

	# The orb's hand-over: a discovery lands on Now, a ready row on the Ready-to-use pill, and a hand-over
	# opens an already-open screen rather than closing it.
	await _press_pill(HudKnowledgeVocab.FILTER_KNOWN)
	controller.open_on_filter(HudKnowledgeVocab.FILTER_NEW)
	await h._settle()
	h._assert_hud("knowledge — a freshly-learned row lands on the Now tab",
		controller.is_open()
			and _find_meta(_panel(), HudKnowledgeVocab.BLURB_META, String(HudKnowledgeVocab.FILTER_KNOWN)) == null
			and _find_meta(_panel(), HudKnowledgeVocab.SECTION_META, String(HudKnowledgeVocab.FILTER_LEARNING)) != null)
	controller.open_on_filter(HudKnowledgeVocab.FILTER_READY)
	await h._settle()
	h._assert_hud("knowledge — an unspent row lands on the Ready-to-use pill",
		controller.is_open()
			and _find_meta(_panel(), HudKnowledgeVocab.BLURB_META, String(HudKnowledgeVocab.FILTER_READY)) != null)
	controller.close()
	await h._settle()

# ---- learning by contact, on the screen ----------------------------------------------------

func _contact_lessons_on_screen() -> void:
	var controller: KnowledgePanelController = h._hud.knowledge_panel()
	FactionNames.update(CONTACT_FACTION_NAMES)
	h._hud.update_ladder_knowledge(KnowledgeFx.ladder_roster())
	h._hud.update_ladder_rungs(KnowledgeFx.ladder_rungs())
	h._hud.update_crafting_catalogues([], [], _recipes(), _craft_knowledge_mixed())
	h._hud.update_intensification([_wire_tracks(_tracks_mixed())])
	h._hud.update_contact_lessons(_contact_lessons())
	controller.open()
	await h._settle()
	var by_key := {}
	for node in controller.nodes():
		by_key[String(node[HudKnowledgeVocab.NODE_KEY])] = node
	var penning: Dictionary = by_key.get(KnowledgeFx.KNOWLEDGE_PENNING, {})
	var expected_penning := _expected_contact_line(
		KnowledgeFx.label_for(KnowledgeFx.KNOWLEDGE_PENNING), HudKnowledgeVocab.CONTACT_CHANNEL_TRADE)
	h._assert_hud("contact — a learning ladder node names its teacher and channel (got `%s`)"
			% HudKnowledgeVocab.contact_line(penning),
		HudKnowledgeVocab.contact_line(penning) == expected_penning)
	h._assert_hud("contact — …and its rate (got `%s`)" % HudKnowledgeVocab.contact_rate(penning),
		HudKnowledgeVocab.contact_rate(penning) == CONTACT_RATE_TEXT)
	h._assert_hud("contact — a learning CRAFT joins by its craft id, by their road",
		HudKnowledgeVocab.contact_line(by_key.get(CRAFT_WEAVING, {})) == _expected_contact_line(
			CONTACT_CRAFT_LABEL, HudKnowledgeVocab.CONTACT_CHANNEL_ROAD))
	h._assert_hud("contact — a NOT-BEGUN node can be taught, by watching",
		HudKnowledgeVocab.contact_line(by_key.get(KnowledgeFx.KNOWLEDGE_PAVING, {})) == _expected_contact_line(
			KnowledgeFx.label_for(KnowledgeFx.KNOWLEDGE_PAVING), HudKnowledgeVocab.CONTACT_CHANNEL_WATCHING))
	h._assert_hud("contact — a KNOWN node never reads as being learned, whatever the list says",
		HudKnowledgeVocab.contact_line(by_key.get(KnowledgeFx.KNOWLEDGE_CULTIVATION, {})) == "")
	h._assert_hud("contact — a node with no lesson says nothing",
		HudKnowledgeVocab.contact_line(by_key.get(CRAFT_BONE, {})) == "")
	var tiny := penning.duplicate()
	var tiny_lesson := _contact_lesson(KnowledgeFx.KNOWLEDGE_PENNING, HudKnowledgeVocab.CONTACT_CHANNEL_WATCHING)
	tiny_lesson[HudKnowledgeVocab.CONTACT_LESSON_CREDIT] = CONTACT_CREDIT_TINY
	tiny[HudKnowledgeVocab.NODE_CONTACT_LESSON] = tiny_lesson
	var tiny_text := HudKnowledgeVocab.contact_rate(tiny)
	var tiny_turns := _turns_in(tiny_text)
	h._assert_hud("contact — a shipped-scale credit reads as a finite turn count (got `%s`)" % tiny_text,
		tiny_turns >= CONTACT_TINY_TURNS_FLOOR and tiny_turns <= CONTACT_TINY_TURNS_FLOOR + 1
			and tiny_text == HudKnowledgeVocab.CONTACT_RATE_FORMAT % tiny_turns)
	var stalled := tiny.duplicate()
	var stalled_lesson := tiny_lesson.duplicate()
	stalled_lesson[HudKnowledgeVocab.CONTACT_LESSON_CREDIT] = 0.0
	stalled[HudKnowledgeVocab.NODE_CONTACT_LESSON] = stalled_lesson
	h._assert_hud("contact — a zero credit draws no rate line", HudKnowledgeVocab.contact_rate(stalled) == "")
	var unassigned := penning.duplicate()
	unassigned[HudKnowledgeVocab.NODE_CONTACT_LESSON] = _contact_lesson(
		KnowledgeFx.KNOWLEDGE_PENNING, CONTACT_CHANNEL_UNASSIGNED)
	h._assert_hud("contact — an unknown channel keeps the WHO and drops only the HOW",
		HudKnowledgeVocab.contact_line(unassigned) == HudKnowledgeVocab.CONTACT_LINE_FORMAT % [
			KnowledgeFx.label_for(KnowledgeFx.KNOWLEDGE_PENNING), CONTACT_SUBJECT_NAME])
	# On the reading: the contact line rides under the checklist, its rate as the tooltip.
	await _press_node(KnowledgeFx.KNOWLEDGE_PENNING)
	var clause := _find_meta(_panel(), HudKnowledgeVocab.CONTACT_META, KnowledgeFx.KNOWLEDGE_PENNING) as Label
	h._assert_hud("contact — the open reading carries the line for its own node",
		clause != null and expected_penning in clause.text)
	h._assert_hud("contact — …with the per-turn rate on the same line",
		clause != null and CONTACT_RATE_TEXT in clause.text)
	await _frame("knowledge_reading_contact")
	await _press_node(KnowledgeFx.KNOWLEDGE_PENNING)
	h._hud.update_contact_lessons([])
	await h._settle()
	h._assert_hud("contact — an empty list clears the line",
		HudKnowledgeVocab.contact_line(KnowledgeRoster.find_node(controller.nodes(),
			KnowledgeFx.KNOWLEDGE_PENNING)) == "")
	FactionNames.reset()
	controller.close()
	await h._settle()

# ---- unit sizes (#986): derived, drawn under War, no pace --------------------------------------

const TURN_SIZES_FIRST := 60
const TURN_SIZES_SECOND := 61

func _unit_sizes_on_screen() -> void:
	var controller: KnowledgePanelController = h._hud.knowledge_panel()
	controller.reset_world_state()
	h._hud.update_ladder_knowledge(KnowledgeFx.ladder_roster())
	h._hud.update_ladder_areas(KnowledgeFx.ladder_areas())
	h._hud.update_army_learning({})
	h._hud.update_overlay(TURN_SIZES_FIRST, {})
	h._hud.update_intensification([_wire_tracks({})])
	await h._settle()
	h._assert_hud("unit sizes — an empty army_learning builds no domain",
		_domain_by_key(controller.domains(), HudKnowledgeVocab.DOMAIN_KEY_UNIT_SIZES).is_empty())
	h._hud.update_army_learning(KnowledgeFx.decimal_army_learning())
	await h._settle()
	var sizes := _domain_by_key(controller.domains(), HudKnowledgeVocab.DOMAIN_KEY_UNIT_SIZES)
	h._assert_hud("unit sizes — the domain is built under War (%s)" % str(sizes.get(HudKnowledgeVocab.DOMAIN_AREA, "")),
		not sizes.is_empty() and sizes.get(HudKnowledgeVocab.DOMAIN_AREA, &"") == &"war"
			and HudKnowledgeVocab.area_label(&"war") == "War")
	h._assert_hud("unit sizes — a chain, not a fan",
		sizes.get(HudKnowledgeVocab.DOMAIN_SHAPE, "") == HudKnowledgeVocab.DOMAIN_SHAPE_LADDER)
	var labels: Array[String] = []
	var states := {}
	for node in sizes.get(HudKnowledgeVocab.DOMAIN_NODES, []):
		labels.append(String(node[HudKnowledgeVocab.NODE_LABEL]))
		states[String(node[HudKnowledgeVocab.NODE_LABEL])] = String(node[HudKnowledgeVocab.NODE_STATE])
		h._assert_hud("unit sizes — %s is never ready to use and has no pace" % node[HudKnowledgeVocab.NODE_LABEL],
			not bool(node[HudKnowledgeVocab.NODE_UNSPENT]) and not bool(node[HudKnowledgeVocab.NODE_UNSPENT_TESTABLE])
				and HudKnowledgeVocab.pace_line(node) == "")
	h._assert_hud("unit sizes — labels are the ladder's own words (%s)" % str(labels),
		labels == ["Squad", "Ten", "Hundred", "Thousand"])
	h._assert_hud("unit sizes — Squad and Ten known, Hundred learning, Thousand not begun (%s)" % str(states),
		states == {"Squad": "known", "Ten": "known", "Hundred": "learning", "Thousand": "not_begun"})
	var hundred := _node_of(sizes, "unit_size_2")
	h._assert_hud("unit sizes — Hundred is a third learned",
		is_equal_approx(float(hundred[HudKnowledgeVocab.NODE_PROGRESS]), 1.0 / 3.0))
	h._assert_hud("unit sizes — the first sight of known sizes is not new (%s)" % str(controller.learned_this_turn().keys()),
		controller.learned_this_turn().is_empty())
	h._assert_hud("unit sizes — the note names the cap off the ladder",
		String(hundred[HudKnowledgeVocab.NODE_NOTE]).begins_with("A guard can grow to a Hundred and hold more than one Ten.")
			and String(hundred[HudKnowledgeVocab.NODE_NOTE]).contains("A tribe's guard grows to a Ten"))
	var thousand := _node_of(sizes, "unit_size_3")
	h._assert_hud("unit sizes — a size beyond the city cap names itself and the size below",
		String(thousand[HudKnowledgeVocab.NODE_NOTE]).begins_with(
			HudKnowledgeVocab.UNIT_SIZE_NOTE_BEYOND_CAP_FORMAT % ["Thousand", "Hundred"]))
	h._assert_hud("unit sizes — learned by fighting battles, naming no count",
		HudKnowledgeVocab.learned_by_tail(hundred) == "fight battles")
	h._hud.update_overlay(TURN_SIZES_SECOND, {})
	h._hud.update_intensification([_wire_tracks({})])
	h._hud.update_army_learning(KnowledgeFx.decimal_army_learning(2, 3))
	await h._settle()
	h._assert_hud("unit sizes — a size learned on a rolled turn is announced, and only it (%s)"
			% str(controller.learned_this_turn().keys()),
		controller.learned_this_turn().size() == 1 and controller.learned_this_turn().has("unit_size_2"))
	# Frames: the War tab and a unit-size reading (a learning one, whose Pace says nothing).
	h._hud.open_knowledge_panel()
	await h._settle()
	await _press_tab(&"war")
	await _frame("knowledge_area_war_sizes")
	await _press_node("unit_size_3")
	h._assert_hud("unit sizes — a unit size reads, with no pace line",
		_find_meta(_panel(), HudKnowledgeVocab.READING_META, "unit_size_3") != null
			and _find_meta(_panel(), HudKnowledgeVocab.PACE_META, "unit_size_3") == null)
	await _frame("knowledge_reading_unit_size")
	# (b) the 8-word modern ladder: its words come off the ladder and the card keeps its size.
	controller.reset_world_state()
	h._hud.update_army_learning(KnowledgeFx.modern_army_learning())
	await h._settle()
	var modern := _domain_by_key(controller.domains(), HudKnowledgeVocab.DOMAIN_KEY_UNIT_SIZES)
	var modern_labels: Array[String] = []
	for node in modern.get(HudKnowledgeVocab.DOMAIN_NODES, []):
		modern_labels.append(String(node[HudKnowledgeVocab.NODE_LABEL]))
	h._assert_hud("unit sizes — a modern people reads Platoon and never Hundred (%s)" % str(modern_labels),
		modern_labels.has("Platoon") and not modern_labels.has("Hundred") and modern_labels.size() == 8)
	await _frame("knowledge_area_war_modern")
	h._hud.close_knowledge_panel()
	h._hud.update_army_learning({})
	controller.reset_world_state()
	await h._settle()



## **THE SIM RESOLVES DISCOVERIES AT THE TURN BOUNDARY, BUT `Main` DISPATCHES THE SECTIONS ONE BY ONE.**
## The intensification section rolls the diff on the new turn before the crafting catalogues arrive,
## so a craft finished at that boundary shows up AFTER the roll, on the same turn. It is still this
## turn's news: staged as seed turn, then a new turn whose ladder refresh rolls first (craft still
## unknown) and whose catalogue lands second with the craft known.
func _assert_a_section_arriving_late_on_a_transition_turn_is_learned() -> void:
	var controller: KnowledgePanelController = h._hud.knowledge_panel()
	h._hud.update_crafting_catalogues([], [], [], [])
	controller.reset_world_state()
	var before := [_craft(CRAFT_TANNING, "Tanning", false, 0.0)]
	var after := [_craft(CRAFT_TANNING, "Tanning", true, CRAFT_THRESHOLD)]
	h._hud.update_overlay(TURN_LATE_SECTION_SEED, {})
	h._hud.update_intensification([_wire_tracks({})])
	h._hud.update_crafting_catalogues([], [], _recipes(), before)
	await h._settle()
	h._hud.update_overlay(TURN_LATE_SECTION, {})
	h._hud.update_intensification([_wire_tracks({"cultivation": PROGRESS_KNOWN})])
	await h._settle()
	h._hud.update_crafting_catalogues([], [], _recipes(), after)
	await h._settle()
	h._assert_hud("knowledge late-section — a craft that becomes known in a section arriving AFTER the roll, on a new turn, is new this turn (%s)"
			% str(controller.learned_this_turn().keys()),
		controller.learned_this_turn().has(CRAFT_TANNING)
		and controller.learned_this_turn().has("cultivation"))
	var tanning := _node_in(controller.nodes(), CRAFT_TANNING)
	h._assert_hud("knowledge late-section — …and its roster node carries the flag",
		bool(tanning.get(HudKnowledgeVocab.NODE_NEW, false)))
	# A second snapshot in the same turn keeps it.
	h._hud.update_crafting_catalogues([], [], _recipes(), after)
	await h._settle()
	h._assert_hud("knowledge late-section — …and a re-render in the same turn keeps it",
		controller.learned_this_turn().has(CRAFT_TANNING))
	h._hud.update_crafting_catalogues([], [], [], [])
	controller.reset_world_state()

# ---- the unit sizes under War (#986) ----------------------------------------

## Turns for the unit-size diff walk. Their own pair so the walk is independent of the ones above.
## The width the HUD renders at, which an 8-word chain must not push the card past.
const SIZES_ROOM := Vector2(1920, 1080)

## One `contact_lessons` row, in the native decoder's own shape.
func _contact_lesson(knowledge_id: String, channel: int) -> Dictionary:
	return {
		"discovery_id": 0,
		HudKnowledgeVocab.CONTACT_LESSON_KNOWLEDGE_ID: knowledge_id,
		HudKnowledgeVocab.CONTACT_LESSON_SUBJECT_FACTION: CONTACT_SUBJECT_FACTION,
		HudKnowledgeVocab.CONTACT_LESSON_CHANNEL: channel,
		HudKnowledgeVocab.CONTACT_LESSON_CREDIT: CONTACT_CREDIT,
	}

## A LEARNING ladder node, a LEARNING craft, a NOT-BEGUN node and a KNOWN one — the last a row the sim
## never sends, staged so the roster's own guard is what keeps it off the screen.
func _contact_lessons() -> Array:
	return [
		_contact_lesson(KnowledgeFx.KNOWLEDGE_PENNING, HudKnowledgeVocab.CONTACT_CHANNEL_TRADE),
		_contact_lesson(CRAFT_WEAVING, HudKnowledgeVocab.CONTACT_CHANNEL_ROAD),
		_contact_lesson(KnowledgeFx.KNOWLEDGE_PAVING, HudKnowledgeVocab.CONTACT_CHANNEL_WATCHING),
		_contact_lesson(KnowledgeFx.KNOWLEDGE_CULTIVATION, HudKnowledgeVocab.CONTACT_CHANNEL_WATCHING),
	]

## The turn count a `CONTACT_RATE_FORMAT` line states, or `0` when it states none.
func _turns_in(rate_text: String) -> int:
	var digits := ""
	for ch in rate_text:
		if ch >= "0" and ch <= "9":
			digits += ch
		elif digits != "":
			break
	return int(digits) if digits != "" else 0

func _expected_contact_line(knowledge_label: String, channel: int) -> String:
	return (HudKnowledgeVocab.CONTACT_LINE_FORMAT % [knowledge_label, CONTACT_SUBJECT_NAME]) \
		+ HudKnowledgeVocab.CONTACT_CLAUSE_SEPARATOR \
		+ String(HudKnowledgeVocab.CONTACT_CHANNEL_CLAUSES[channel])

## **A TRACK AT `0.0` IS A NODE.** The faction page's old knowledge block skipped those outright
## (`if progress <= 0.0: continue`), and that skip is what made the whole ladder invisible to a new
## player: a faction that had learned nothing rendered an EMPTY zone, so nothing on screen said there
## was anything to learn at all.
##
## Asked of an EMPTY tracks dict, which is what the wire really sends on turn one — the row is sparse,
## so the declared list is what has to be walked.
func _assert_greyed_zero_tracks() -> void:
	# The ROSTER without a progress row — which is exactly what a faction absent from the ledger sees,
	# and the reason the roster carries no faction of its own.
	var domains := KnowledgeRoster.build_domains(
		{KnowledgeRoster.MODEL_LADDER_ROSTER: KnowledgeFx.ladder_roster()})
	var nodes := KnowledgeRoster.flatten(domains)
	var declared := KnowledgeFx.ladder_roster().size()
	h._assert_hud("knowledge — a faction that knows NOTHING still renders every ladder track (%d of %d)"
			% [nodes.size(), declared],
		nodes.size() == declared)
	var not_begun := 0
	for node in nodes:
		if String(node[HudKnowledgeVocab.NODE_STATE]) == HudKnowledgeVocab.NODE_STATE_NOT_BEGUN:
			not_begun += 1
	h._assert_hud("knowledge — …and every one of them is `not begun`, i.e. GREYED rather than absent (%d of %d)"
			% [not_begun, nodes.size()],
		not_begun == nodes.size() and nodes.size() > 0)
	# **NO CRAFT ROW AT ALL when the wire has published no craft vector**, which is the "never draw
	# an empty domain row" rule. Every row's nodes come off the wire now, so this is the general
	# case rather than the craft fan's special one — the craft vector is simply the one this model
	# leaves out.
	var craft_rows := 0
	for domain in domains:
		if StringName(domain[HudKnowledgeVocab.DOMAIN_KEY]) == HudKnowledgeVocab.DOMAIN_KEY_CRAFT:
			craft_rows += 1
	h._assert_hud("knowledge — a domain with no nodes draws NO row (craft rows %d)" % craft_rows,
		craft_rows == 0)

## ⛔ **THE PANEL BUILDS ITSELF FROM THE ROSTER — THIS IS THE CLAIM THE ARC IS ABOUT.**
##
## Land and Herds used to be hard-coded node lists in `HudKnowledgeVocab`, and the reason was that
## their WIRE was hard-coded too: the ladder's knowledges rode as named float fields, so adding one
## meant adding a schema field. That is why the route branch's two lessons had nowhere to appear and
## the header went on saying *"All 8"*.
##
## Four claims, and each fails differently:
##
## 1. **A ROADS ROW EXISTS, carrying Roadbuilding and Paving** — the visible proof, because nothing
##    in the client names either knowledge and no client edit put them there.
## 2. **The row a knowledge lands in is the BRANCH of the rung that teaches it**, so Paving is on
##    Roads and Penning is on Herds.
## 3. **`selective_breeding` is a CAPABILITY and it FALLS OUT** — no rung's `unlock_knowledge` names it, so the
##    roster says `is_step: false` and it cannot be unspent. A client-side declared set is what this
##    replaced, and the difference is that a knowledge which stops gating a rung now stops being a
##    step with nothing to remember to edit.
## 4. ⛔ **REMOVE A KNOWLEDGE FROM THE ROSTER AND THE PANEL DROPS IT, WITH NO CLIENT EDIT.** This is
##    the falsification, run in the direction that needs no config file: if the node survives, the
##    panel is drawing from something other than the wire.
func _assert_the_roster_builds_the_rows() -> void:
	var roster := KnowledgeFx.ladder_roster()
	var domains := KnowledgeRoster.build_domains({KnowledgeRoster.MODEL_LADDER_ROSTER: roster,
		KnowledgeRoster.MODEL_LADDER_RUNGS: KnowledgeFx.ladder_rungs()})
	var roads := _domain_by_key(domains, HudKnowledgeVocab.DOMAIN_KEY_ROUTES)
	h._assert_hud("knowledge — the ROADS row exists, built from the wire's roster alone",
		not roads.is_empty()
			and String(roads[HudKnowledgeVocab.DOMAIN_LABEL])
				== HudKnowledgeVocab.DOMAIN_BRANCH_LABELS[HudKnowledgeVocab.DOMAIN_KEY_ROUTES])
	var road_keys := _node_keys(roads)
	h._assert_hud("knowledge — …and it carries Roadbuilding then Paving, in the teaching rungs' order (%s)"
			% str(road_keys),
		road_keys == [KnowledgeFx.KNOWLEDGE_ROADBUILDING, KnowledgeFx.KNOWLEDGE_PAVING])
	# …and each is NAMED by the sim's own `display_name`, never by a client table.
	h._assert_hud("knowledge — …each named as the roster names it (`%s`)"
			% KnowledgeFx.label_for(KnowledgeFx.KNOWLEDGE_ROADBUILDING),
		_node_label(roads, KnowledgeFx.KNOWLEDGE_ROADBUILDING)
			== KnowledgeFx.label_for(KnowledgeFx.KNOWLEDGE_ROADBUILDING))

	# CLAIM 2 — the branch of the TEACHING rung decides the row. Asserted on a knowledge from each
	# ladder web, so a producer that put everything in one row fails.
	var herds := _domain_by_key(domains, HudKnowledgeVocab.DOMAIN_KEY_HERDS)
	var land := _domain_by_key(domains, HudKnowledgeVocab.DOMAIN_KEY_LAND)
	h._assert_hud("knowledge — a knowledge sits in the row of the branch that TEACHES it",
		_node_keys(land).has(KnowledgeFx.KNOWLEDGE_SEED_SELECTION)
			and _node_keys(herds).has(KnowledgeFx.KNOWLEDGE_PENNING)
			and not _node_keys(land).has(KnowledgeFx.KNOWLEDGE_PENNING))

	# CLAIM 3 — step vs capability, and it is the ROSTER's answer rather than a set in the client.
	var fodder := _node_of(herds, KnowledgeFx.KNOWLEDGE_SELECTIVE_BREEDING)
	var penning := _node_of(herds, KnowledgeFx.KNOWLEDGE_PENNING)
	h._assert_hud("knowledge — `selective_breeding` is a CAPABILITY, so `unspent` cannot be asked of it",
		not fodder.is_empty()
			and not bool(fodder[HudKnowledgeVocab.NODE_UNSPENT_TESTABLE]))
	h._assert_hud("knowledge — …while a STEP beside it in the same row can be asked",
		not penning.is_empty() and bool(penning[HudKnowledgeVocab.NODE_UNSPENT_TESTABLE]))
	h._assert_hud("knowledge — …and the capability sorts LAST along the chain, at the end of its row (%s)"
			% str(_node_keys(herds)),
		_node_keys(herds).back() == KnowledgeFx.KNOWLEDGE_SELECTIVE_BREEDING)

	# ⛔ CLAIM 4 — THE FALSIFICATION. A knowledge dropped from the roster is dropped from the panel,
	# and nothing in the client had to change for that to be true.
	var thinner := KnowledgeRoster.build_domains({
		KnowledgeRoster.MODEL_LADDER_ROSTER:
			KnowledgeFx.ladder_roster_without(KnowledgeFx.KNOWLEDGE_PAVING)})
	var thinner_roads := _domain_by_key(thinner, HudKnowledgeVocab.DOMAIN_KEY_ROUTES)
	h._assert_hud("knowledge — a knowledge REMOVED from the roster leaves the panel, with no client edit (%s)"
			% str(_node_keys(thinner_roads)),
		_node_keys(thinner_roads) == [KnowledgeFx.KNOWLEDGE_ROADBUILDING])
	h._assert_hud("knowledge — …and the tally shrinks with it (%d → %d)"
			% [KnowledgeRoster.flatten(domains).size(), KnowledgeRoster.flatten(thinner).size()],
		KnowledgeRoster.flatten(thinner).size() == KnowledgeRoster.flatten(domains).size() - 1)

## One domain out of a built roster, `{}` when the rows hold none of that branch.
func _domain_by_key(domains: Array, key: StringName) -> Dictionary:
	for domain_variant in domains:
		var domain: Dictionary = domain_variant
		if StringName(domain[HudKnowledgeVocab.DOMAIN_KEY]) == key:
			return domain
	return {}

## A row's node keys, in the order the row draws them.
func _node_keys(domain: Dictionary) -> Array[String]:
	var keys: Array[String] = []
	for node_variant in domain.get(HudKnowledgeVocab.DOMAIN_NODES, []):
		keys.append(String((node_variant as Dictionary)[HudKnowledgeVocab.NODE_KEY]))
	return keys

func _node_of(domain: Dictionary, key: String) -> Dictionary:
	for node_variant in domain.get(HudKnowledgeVocab.DOMAIN_NODES, []):
		var node: Dictionary = node_variant
		if String(node[HudKnowledgeVocab.NODE_KEY]) == key:
			return node
	return {}

func _node_label(domain: Dictionary, key: String) -> String:
	var node := _node_of(domain, key)
	return "" if node.is_empty() else String(node[HudKnowledgeVocab.NODE_LABEL])

# ---- "is a source standing on it" -------------------------------------------

## **THE LADDER HALF OF THE UNSPENT VERDICT, as three pairs.** Each pair is the claim: one half alone
## is satisfied by a rule stuck in one position, and both halves render as a plausible row.
func _assert_ladder_usage() -> void:
	var tracks := _tracks_all_known()

	# PAIR 1 — the plant web. A TENDED patch is standing on what Cultivation unlocked; a WILD one is
	# not. Only the patch's own flags move between the two, and the rung is derived from them.
	var tended := _model(tracks, [_patch(4, 4, true, false)], [])
	var wild := _model(tracks, [_patch(4, 4, false, false)], [])
	_assert_unspent("Cultivation", "cultivation", tended, false)
	_assert_unspent("Cultivation", "cultivation", wild, true)

	# **PAIR 2 — AT OR ABOVE, WHICH IS THE ASSERTION THAT KILLS A PER-VERB-FLAG TEST.** A patch reached
	# by `Sow` carries `is_field` and NO `is_cultivated`, so a test on the done FLAGS would report a
	# faction with a working field as not using its Cultivation. The rung comparison gets it right
	# because `plant:farm` stands above `plant:tended`.
	var field := _model(tracks, [_patch(4, 4, false, true)], [])
	_assert_unspent("Cultivation (a FIELD stands above Tended)", "cultivation", field, false)
	_assert_unspent("Seed Selection (the field IS its own rung)", "seed_selection", field, false)
	# …and the same field leaves Seed Selection unspent the moment it is only TENDED, which is what
	# stops the claim above passing on a rule that answers "in use" for everything.
	_assert_unspent("Seed Selection (a TENDED patch is below Field)", "seed_selection", tended, true)

	# STORAGE: three chips, and a faction with only a storehouse (a tribe's, with nothing else built) is using it.
	var bare := _model(tracks, [], [])
	var storehouse := _model(tracks, [], [])
	storehouse[KnowledgeRoster.MODEL_TILE_IMPROVEMENTS] = [{"tile_x": 3, "tile_y": 3, "branch": "goods_stores",
		"current_rung": "goods_stores:storehouse", "own_people": true, "has_owner_tribe": true}]
	var storage_node := _roster_node(storehouse, "storage")
	h._assert_hud("knowledge — Storage's chips are `Drying rack`, `Storage pit`, `Storehouse` (%s)" % str(storage_node[HudKnowledgeVocab.NODE_VERB]),
		storage_node[HudKnowledgeVocab.NODE_VERB] == ["Drying rack", "Storage pit", "Storehouse"])
	h._assert_hud("knowledge — Storage's note names the storehouse and its hint offers rack, pit or storehouse",
		String(storage_node[HudKnowledgeVocab.NODE_NOTE]) == "Build a drying rack and storage pits to make food last, and a storehouse to stop goods wearing out."
		and String(storage_node[HudKnowledgeVocab.NODE_HINT]) == "Build a drying rack, a storage pit or a storehouse.")
	_assert_unspent("Storage (only a storehouse stands: in use)", "storage", storehouse, false)
	_assert_unspent("Storage (nothing built: ready to use)", "storage", bare, true)
	var multi: Array[String] = []
	for node in KnowledgeRoster.flatten(KnowledgeRoster.build_domains(storehouse)):
		if (node[HudKnowledgeVocab.NODE_VERB] as Array).size() > 1:
			multi.append(String(node[HudKnowledgeVocab.NODE_KEY]))
	h._assert_hud("knowledge — only Storage shows several chips; every other knowledge keeps one (%s)" % str(multi), multi == ["storage"])
	# PAIR 3 — the animal web, whose verbs scan the HERDS rather than the patches. A patch standing on
	# a plant rung must not satisfy an animal knowledge, which is what the pool split is for.
	var penned := _model(tracks, [], [_herd("pen", RungFx.DOMESTICATION_COMPLETE, true)])
	var tamed := _model(tracks, [], [_herd("tame", RungFx.DOMESTICATION_COMPLETE, false)])
	_assert_unspent("Penning", "penning", penned, false)
	_assert_unspent("Penning (a TAMED herd is below the pen)", "penning", tamed, true)
	_assert_unspent("Herding (a pen stands above pastoral)", "herding", penned, false)
	_assert_unspent("Herding (a plant patch is not an animal rung)", "herding", tended, true)

	# **A KNOWLEDGE THAT UNLOCKS NOTHING IS NEVER UNSPENT**, whatever the faction is standing on. It
	# is not a step with a verb — there is no source that could stand on it — so calling it unused
	# would be a sentence about nothing.
	_assert_unspent("Selective Breeding (it unlocks no rung)", "selective_breeding", _model(tracks, [], []), false)

	# **AND ONLY A KNOWN NODE CAN BE UNSPENT.** A track at 18% has nothing standing on it either, and
	# counting that would put every unlearned thing in the launcher's nudge.
	var learning := _model({"cultivation": PROGRESS_EARLY}, [_patch(4, 4, false, false)], [])
	_assert_unspent("Cultivation at 18% (unlearned, so not `unused`)", "cultivation", learning, false)

## **THE CRAFT HALF: is the faction holding, or making, anything made of this craft.**
##
## Four arms, each staged alone so a failure names which one broke, plus the two negatives that stop
## the whole thing passing on a rule that answers "in use" for every craft.
func _assert_craft_usage() -> void:
	var recipes := _recipes()
	# **THE NEGATIVE FIRST, and it is the load-bearing one.** The Production overlay publishes ONE ROW PER
	# RECIPE, ALWAYS — so if "a recipe of this craft exists" were the test it would answer *in use* for
	# every craft on every turn, forever. The recipe book is fully present here and nothing is held.
	var idle := _craft_model(recipes, {}, {}, [])
	_assert_craft_unspent("Tanning (the recipe book is present and nothing is held)", CRAFT_TANNING, idle, true)

	# ARM 1 — an ITEM the band holds. `count`, never `remaining`: a spent batch is REMOVED, so a
	# worn-out tunic and one never made both read `remaining 0`.
	_assert_craft_unspent("Tanning (the band holds a tunic)", CRAFT_TANNING,
		_craft_model(recipes, {ITEM_TUNIC: 1}, {}, []), false)
	# …and a count of ZERO is the same as holding none, which is what the `> 0` test is for.
	_assert_craft_unspent("Tanning (a batch at count 0 owns nothing)", CRAFT_TANNING,
		_craft_model(recipes, {ITEM_TUNIC: 0}, {}, []), true)

	# ARM 2 — a MATERIAL the band holds, off a `stock` recipe. Same craft, different output kind.
	_assert_craft_unspent("Tanning (the band holds cured leather)", CRAFT_TANNING,
		_craft_model(recipes, {}, {MATERIAL_LEATHER: 4.5}, []), false)

	# **ARM 3 — THE BENCH, which is what stops a faction building its first loom reading unspent for
	# the whole time it is being built.** Nothing held at all here.
	_assert_craft_unspent("Weaving (a basket is on the bench)", CRAFT_WEAVING,
		_craft_model(recipes, {}, {}, [RECIPE_BASKET]), false)

	# **THE CROSS-CRAFT NEGATIVE.** Holding an awl must not make Tanning in use — that is the `craft ==`
	# filter, and without it every craft would go in use the moment the band held anything at all.
	var holds_awl := _craft_model(recipes, {ITEM_AWL: 2}, {}, [])
	_assert_craft_unspent("Bone-working (the band holds an awl)", CRAFT_BONE, holds_awl, false)
	_assert_craft_unspent("Tanning (an AWL is not made of hide)", CRAFT_TANNING, holds_awl, true)

# ---- the filter counts ------------------------------------------------------

# ---- ART: a mark with a PNG is drawn, a mark without one falls back with no warning ------------------

## A mark id no PNG will ever be shipped under: the art-less fallback is asserted on it, never on a
## knowledge that merely has no art YET (that claim fails the day the art lands).
const ART_ABSENT_MARK := "knowledge_mark_with_no_art"

func _mark_png_exists(mark: String) -> bool:
	return mark != "" and ResourceLoader.exists(HudSprites.SPRITE_DIR + mark + ".png")

## Every named mark resolves to a texture exactly when its PNG exists (the optional resolver never
## warns: the run's log is grepped for `no texture at` by the caller). At least one existing mark (so the
## drawn path is exercised) must be in the table; the fallback is asked of `ART_ABSENT_MARK`.
func _assert_art_marks() -> void:
	var drawn := 0
	var waiting := 0
	for knowledge in HudKnowledgeVocab.KNOWLEDGE_MARKS:
		var mark := String(HudKnowledgeVocab.KNOWLEDGE_MARKS[knowledge])
		var node := {HudKnowledgeVocab.NODE_KEY: knowledge}
		var has_art := HudKnowledgeVocab.art_for_node(node) != null
		h._assert_hud("knowledge art — %s (%s) draws art iff its PNG exists" % [knowledge, mark],
			has_art == _mark_png_exists(mark))
		if has_art:
			drawn += 1
		else:
			waiting += 1
	# Every knowledge may carry art (the shipped set did, once the last PNG landed), so the fallback is
	# asked of a mark that has no PNG by construction rather than of whichever one is still un-drawn.
	h._assert_hud("knowledge art — some marks drawn (%d; %d waiting on art)" % [drawn, waiting], drawn > 0)
	h._assert_hud("knowledge art — a mark with no PNG resolves to no texture, so the token keeps its letter",
		HudSprites.for_mark_optional(ART_ABSENT_MARK) == null and not _mark_png_exists(ART_ABSENT_MARK))
	h._assert_hud("knowledge art — a unit size takes the warrior mark",
		HudKnowledgeVocab.mark_for_node({HudKnowledgeVocab.NODE_DOMAIN: HudKnowledgeVocab.DOMAIN_KEY_UNIT_SIZES})
			== HudKnowledgeVocab.UNIT_SIZE_MARK)
	h._assert_hud("knowledge art — an unnamed knowledge has no mark and no texture",
		HudKnowledgeVocab.art_for_node({HudKnowledgeVocab.NODE_KEY: "no_such_knowledge"}) == null)
	# The tabs: an icon sits left of the name exactly when its PNG exists.
	var tabs := {HudKnowledgeVocab.TAB_NOW: HudKnowledgeVocab.NOW_MARK}
	for area in HudKnowledgeVocab.AREA_MARKS:
		tabs[area] = HudKnowledgeVocab.AREA_MARKS[area]
	for key in tabs:
		var tab := _find_meta(_panel(), HudKnowledgeVocab.TAB_META, String(key))
		if tab == null:
			continue
		var icon := _find_icon(tab)
		h._assert_hud("knowledge art — the %s tab shows its icon iff `%s.png` exists" % [key, tabs[key]],
			(icon != null) == _mark_png_exists(String(tabs[key])))
		if icon != null:
			h._assert_hud("knowledge art — the %s tab icon carries a texture" % key, icon.texture != null)

func _find_icon(root: Node) -> TextureRect:
	if root is TextureRect and root.has_meta("tab_icon"):
		return root as TextureRect
	for child in root.get_children():
		var found := _find_icon(child)
		if found != null:
			return found
	return null

# ---- the six knowledges that were never askable: deposits, the monument, the books, dry fields ----

## One staged deposit row: the live row a working's `(tile, material)` pair is joined to.
func _deposit(x: int, y: int, material: String, rung: String) -> Dictionary:
	return {"tile_x": x, "tile_y": y, "material": material, "rung": rung}

## One staged `tile_improvements` row.
func _tile_row(x: int, y: int, branch: String, rung: String) -> Dictionary:
	return {"tile_x": x, "tile_y": y, "branch": branch, "current_rung": rung}

## A model over the COMPLETE roster and the catalog that carries the deposit and tile branches, with every
## knowledge known, so only what the faction's sources stand on decides the verdict.
func _six_model() -> Dictionary:
	var model := _model(_complete_tracks(), [], [])
	model[KnowledgeRoster.MODEL_LADDER_ROSTER] = KnowledgeFx.ladder_roster_complete()
	return model

## One knowledge's verdict AND count off a model: it is askable, it is in use with `count` (or ready when
## `count` is 0), and the Ready-to-use list carries it exactly when it is ready.
func _assert_in_use_count(label: String, model: Dictionary, track: String, count: int) -> void:
	var node := _roster_node(model, track)
	h._assert_hud("knowledge six — %s is askable (unspent_testable)" % label,
		bool(node.get(HudKnowledgeVocab.NODE_UNSPENT_TESTABLE, false)))
	h._assert_hud("knowledge six — %s: %s (count %d, wanted %d)"
			% [label, "ready to use" if count == 0 else "in use",
				int(node.get(HudKnowledgeVocab.NODE_IN_USE_COUNT, -1)), count],
		int(node.get(HudKnowledgeVocab.NODE_IN_USE_COUNT, -1)) == count
			and bool(node.get(HudKnowledgeVocab.NODE_UNSPENT, false)) == (count == 0))
	var nodes := KnowledgeRoster.flatten(KnowledgeRoster.build_domains(model))
	var ready_keys: Array[String] = []
	for ready in KnowledgeRoster.matching(nodes, HudKnowledgeVocab.FILTER_READY):
		ready_keys.append(String(ready[HudKnowledgeVocab.NODE_KEY]))
	h._assert_hud("knowledge six — %s %s the Ready-to-use list" % [label, "is on" if count == 0 else "is not on"],
		ready_keys.has(track) == (count == 0))
	if count > 0:
		h._assert_hud("knowledge six — %s reads `%s`" % [label, HudKnowledgeVocab.in_use_line(node)],
			HudKnowledgeVocab.in_use_line(node).begins_with(
				HudKnowledgeVocab.IN_USE_FORMAT % [count, HudKnowledgeVocab.IN_USE_NOUNS[track]]))
	else:
		h._assert_hud("knowledge six — %s says what to do" % label,
			HudKnowledgeVocab.in_use_line(node).contains(String(HudKnowledgeVocab.READY_HINTS[track])))

func _assert_six_more_webs() -> void:
	var model := _six_model()
	# Woodcraft (Fell) and Conservationism (Coppice) share the forestry branch, so ONE felled working
	# stands on Fell and below Coppice: at-or-above is what separates them.
	var felled := model.duplicate()
	felled[KnowledgeRoster.MODEL_DEPOSITS] = [_deposit(3, 3, "wood", KnowledgeFx.RUNG_FELLING)]
	_assert_in_use_count("Woodcraft (a felled working)", felled, "woodcraft", 1)
	_assert_in_use_count("Conservationism (a felled working is BELOW coppice)", felled, "conservationism", 0)
	var coppiced := model.duplicate()
	coppiced[KnowledgeRoster.MODEL_DEPOSITS] = [_deposit(3, 3, "wood", KnowledgeFx.RUNG_COPPICE),
		_deposit(4, 3, "wood", KnowledgeFx.RUNG_FELLING)]
	_assert_in_use_count("Conservationism (one coppiced working of two)", coppiced, "conservationism", 1)
	_assert_in_use_count("Woodcraft (a coppice stands ABOVE fell: both count)", coppiced, "woodcraft", 2)
	var deadfall := model.duplicate()
	deadfall[KnowledgeRoster.MODEL_DEPOSITS] = [_deposit(3, 3, "wood", KnowledgeFx.RUNG_DEADFALL)]
	_assert_in_use_count("Woodcraft (deadfall is below fell)", deadfall, "woodcraft", 0)
	# Quarrying is the EXTRACTION branch: a forestry working never satisfies it.
	var quarried := model.duplicate()
	quarried[KnowledgeRoster.MODEL_DEPOSITS] = [_deposit(5, 5, "stone", KnowledgeFx.RUNG_QUARRY),
		_deposit(6, 5, "stone", KnowledgeFx.RUNG_QUARRY)]
	_assert_in_use_count("Quarrying (two quarried workings)", quarried, "quarrying", 2)
	_assert_in_use_count("Woodcraft (a quarry is another branch)", quarried, "woodcraft", 0)
	var gathered := model.duplicate()
	gathered[KnowledgeRoster.MODEL_DEPOSITS] = [_deposit(5, 5, "stone", KnowledgeFx.RUNG_GATHERING)]
	_assert_in_use_count("Quarrying (surface gathering is below the quarry)", gathered, "quarrying", 0)
	# The monument is a TILE branch, read off `tile_improvements`.
	var raised := model.duplicate()
	raised[KnowledgeRoster.MODEL_TILE_IMPROVEMENTS] = [
		_tile_row(7, 7, KnowledgeFx.BRANCH_BELIEF, KnowledgeFx.RUNG_MONUMENT)]
	_assert_in_use_count("Ritual (a monument stands)", raised, "ritual", 1)
	var ground := model.duplicate()
	ground[KnowledgeRoster.MODEL_TILE_IMPROVEMENTS] = [
		_tile_row(7, 7, KnowledgeFx.BRANCH_BELIEF, KnowledgeFx.RUNG_GATHERING_GROUND)]
	_assert_in_use_count("Ritual (a gathering ground is below the monument)", ground, "ritual", 0)
	# Granaries is the faction's own books.
	var booked := model.duplicate()
	booked[KnowledgeRoster.MODEL_SEDENTARIZATION] = {HudKnowledgeVocab.BOOKS_GRANARIES_KEY: 3}
	_assert_in_use_count("Granaries (three on the books)", booked, "granaries", 3)
	var unbooked := model.duplicate()
	unbooked[KnowledgeRoster.MODEL_SEDENTARIZATION] = {HudKnowledgeVocab.BOOKS_GRANARIES_KEY: 0}
	_assert_in_use_count("Granaries (none on the books)", unbooked, "granaries", 0)
	# Worked Land is the capability test: fields on ground with no fresh water.
	var dry := model.duplicate()
	dry[KnowledgeRoster.MODEL_DRY_FIELDS] = [_patch(8, 8, false, true), _patch(9, 8, false, true)]
	_assert_in_use_count("Worked Land (two dry fields)", dry, "worked_land", 2)
	_assert_in_use_count("Worked Land (no dry field)", model, "worked_land", 0)

## The CONTROLLER's own resolution of the new attributions, through real band labor: a deposit is ours
## only when a band of ours works its `(tile, material)`; a monument only when a band crews it; a field
## counts for Worked Land only on a tile with no fresh water.
func _assert_six_more_sources() -> void:
	var controller: KnowledgePanelController = h._hud.knowledge_panel()
	controller.reset_world_state()
	h._hud.update_ladder_knowledge(KnowledgeFx.ladder_roster_complete())
	h._hud.update_ladder_rungs(KnowledgeFx.ladder_rungs())
	h._hud.update_intensification([_wire_tracks(_complete_tracks())])
	h._hud.update_deposits([_deposit(3, 3, "wood", KnowledgeFx.RUNG_FELLING),
		_deposit(5, 5, "stone", KnowledgeFx.RUNG_QUARRY)])
	h._hud.update_tile_improvements([_tile_row(7, 7, KnowledgeFx.BRANCH_BELIEF, KnowledgeFx.RUNG_MONUMENT)])
	# Nobody works any of it: a standing deposit nobody of ours works is not evidence of anything.
	h._hud.update_band_alerts([_band([])])
	await h._settle()
	_assert_controller_unspent("Woodcraft (a deposit no band of ours works)", "woodcraft", controller, true)
	_assert_controller_unspent("Quarrying (a deposit no band of ours works)", "quarrying", controller, true)
	_assert_controller_unspent("Ritual (a monument no band crews)", "ritual", controller, true)
	h._hud.update_band_alerts([_band([
		{"kind": HudConst.LABOR_KIND_EXTRACT, "target_x": 3, "target_y": 3, "material": "wood", "workers": 2},
		{"kind": HudConst.LABOR_KIND_EXTRACT, "target_x": 5, "target_y": 5, "material": "stone", "workers": 2},
		{"kind": HudConst.LABOR_KIND_TILE, "target_x": 7, "target_y": 7, "branch": KnowledgeFx.BRANCH_BELIEF,
			"workers": 1},
	])])
	await h._settle()
	_assert_controller_unspent("Woodcraft (the band cuts the working)", "woodcraft", controller, false)
	_assert_controller_unspent("Quarrying (the band quarries it)", "quarrying", controller, false)
	_assert_controller_unspent("Ritual (the band crews the monument)", "ritual", controller, false)
	# The MATERIAL is half the working's identity: a band cutting WOOD on a tile does not work its stone.
	h._hud.update_band_alerts([_band([
		{"kind": HudConst.LABOR_KIND_EXTRACT, "target_x": 5, "target_y": 5, "material": "wood", "workers": 2}])])
	await h._settle()
	_assert_controller_unspent("Quarrying (the band's crew is on a different material)", "quarrying",
		controller, true)
	# Worked Land: an owned field on dry ground, then beside fresh water.
	h._hud.update_forage_patches([_patch(8, 8, false, true)])
	var dry_tags := PackedInt32Array()
	dry_tags.resize(WORLD_TILES)
	h._hud.update_tile_terrain_tags(dry_tags, WORLD_WIDTH)
	await h._settle()
	_assert_controller_unspent("Worked Land (a field on dry ground)", "worked_land", controller, false)
	var watered := PackedInt32Array()
	watered.resize(WORLD_TILES)
	watered[8 * WORLD_WIDTH + 8] = HudKnowledgeVocab.TERRAIN_TAG_FRESHWATER
	h._hud.update_tile_terrain_tags(watered, WORLD_WIDTH)
	await h._settle()
	_assert_controller_unspent("Worked Land (the same field beside fresh water)", "worked_land", controller, true)
	# The sim's `tile_is_fresh_watered` is THREE tests: own tile, a river on any edge, a FRESHWATER neighbour.
	# Each is asserted as a pair against the isolated dry field, which counts.
	var neighbour_water := PackedInt32Array()
	neighbour_water.resize(WORLD_TILES)
	neighbour_water[9 * WORLD_WIDTH + 7] = HudKnowledgeVocab.TERRAIN_TAG_FRESHWATER  # (8,8)'s SW neighbour
	h._hud.update_tile_terrain_tags(neighbour_water, WORLD_WIDTH)
	await h._settle()
	_assert_controller_unspent("Worked Land (a dry field with a FRESHWATER neighbour is watered)",
		"worked_land", controller, true)
	h._hud.update_tile_terrain_tags(dry_tags, WORLD_WIDTH, {Vector2i(8, 8): 1})
	await h._settle()
	_assert_controller_unspent("Worked Land (a dry field with a river on one edge is watered)",
		"worked_land", controller, true)
	h._hud.update_tile_terrain_tags(dry_tags, WORLD_WIDTH, {Vector2i(2, 2): 1})
	await h._settle()
	_assert_controller_unspent("Worked Land (an isolated dry field, a river elsewhere, DOES count)",
		"worked_land", controller, false)
	h._hud.update_tile_terrain_tags(PackedInt32Array(), 0)
	await h._settle()
	_assert_controller_unspent("Worked Land (no terrain tags ingested yet: unknown, counts nothing)",
		"worked_land", controller, true)
	h._hud.update_deposits([])
	h._hud.update_tile_improvements([])
	h._hud.update_forage_patches([])
	h._hud.update_band_alerts([_band([])])
	controller.reset_world_state()
	await h._settle()

## Every knowledge of the COMPLETE roster at full progress (the default roster omits ritual and granaries).
func _complete_tracks() -> Dictionary:
	return KnowledgeFx.tracks_all_at(PROGRESS_KNOWN, KnowledgeFx.ladder_roster_complete())

## The staged terrain grid the Worked Land test reads: width and tile count.
const WORLD_WIDTH := 10
const WORLD_TILES := 100

## **A RIVAL'S GROUND AND A HERD NOBODY WORKS ARE NOT THE FACTION'S**, asked of the CONTROLLER, which
## is where the two resolutions live — and they are different resolutions, forced by the wire: a patch
## carries `owner`, a herd carries nothing at all client-side.
func _assert_source_ownership() -> void:
	var controller: KnowledgePanelController = h._hud.knowledge_panel()
	var band := _band([_hunt_assignment("worked")])
	h._hud.update_band_alerts([band])
	h._hud.update_intensification([_wire_tracks(_tracks_all_known())])
	# **A TENDED PATCH THE RIVAL OWNS, beside one the player owns, one turn apart** — the pair is the
	# claim: a scan that ignored ownership passes the first half, and one that dropped every patch
	# passes the second.
	h._hud.update_forage_patches([_patch(6, 6, true, false, RIVAL_FACTION)])
	await h._settle()
	_assert_controller_unspent("Cultivation (the tended patch is a RIVAL's)", "cultivation", controller, true)
	h._hud.update_forage_patches([_patch(6, 6, true, false)])
	await h._settle()
	_assert_controller_unspent("Cultivation (…and the player's own tended patch counts)", "cultivation",
		controller, false)

	# **THE HERD HALF IS THE BAND'S OWN HUNT ASSIGNMENTS**, because a herd carries no owner field. The
	# pen the band works counts; an identical pen it does not work is invisible, which is the same
	# blindness every other herd-scoped producer in this HUD has.
	h._set_world_herds([_herd("worked", RungFx.DOMESTICATION_COMPLETE, true),
		_herd("unworked", RungFx.DOMESTICATION_COMPLETE, true)])
	await h._settle()
	_assert_controller_unspent("Penning (the band works a pen)", "penning", controller, false)
	h._hud.update_band_alerts([_band([])])
	await h._settle()
	_assert_controller_unspent("Penning (an unworked pen is not attributable)", "penning",
		controller, true)

# ---- "new this turn" --------------------------------------------------------

## **THE FIRST OBSERVATION LEARNS NOTHING, AND THE SECOND TURN DOES.** A fresh connect or a rehydrated
## save arrives with tracks already complete and no prior value to compare them against, so a diff
## that reported on its first pass would light up every discovery a returning player ever made.
##
## Three claims, and the middle one is what stops the first passing on a diff that never fires:
## nothing on the first observation, the newly-finished track on the next TURN, and nothing again on a
## second snapshot INSIDE that turn.
func _assert_new_this_turn() -> void:
	var controller: KnowledgePanelController = h._hud.knowledge_panel()
	controller.reset_world_state()
	h._hud.update_overlay(TURN_FIRST, {})
	h._hud.update_intensification([_wire_tracks({"cultivation": PROGRESS_KNOWN})])
	h._hud.update_band_alerts([_band([])])
	await h._settle()
	h._assert_hud("knowledge — the FIRST observation reports nothing new (%s)"
			% str(controller.learned_this_turn().keys()),
		controller.learned_this_turn().is_empty())
	h._hud.update_overlay(TURN_SECOND, {})
	h._hud.update_intensification([_wire_tracks({
		"cultivation": PROGRESS_KNOWN, "herding": PROGRESS_KNOWN})])
	h._hud.update_band_alerts([_band([])])
	await h._settle()
	var learned := controller.learned_this_turn()
	h._assert_hud("knowledge — the next TURN reports exactly the track that finished (%s)"
			% str(learned.keys()),
		learned.size() == 1 and learned.has("herding"))
	# A second snapshot inside one turn must not wipe what the turn has already taught — the baseline
	# is the TURN's, not the frame's, and the server re-captures after every command.
	h._hud.update_band_alerts([_band([])])
	await h._settle()
	h._assert_hud("knowledge — a second snapshot in the SAME turn keeps it (%s)"
			% str(controller.learned_this_turn().keys()),
		controller.learned_this_turn().has("herding"))
	# **AND "NEW THIS TURN" IMPLIES KNOWN.** The diff is a set of keys, and a world boundary or a
	# rehydrated save can hand back a roster in which one of them is no longer complete — a node marked
	# new while reading `not begun` is a sentence about nothing. Staged by pushing an EMPTY tracks row
	# with the diff still holding `herding`, which is the exact shape that rendered `New this turn 1`
	# over a faction that knew nothing. The diff itself must SURVIVE, or this passes because the set was
	# cleared rather than because the node was judged.
	h._hud.update_intensification([_wire_tracks({})])
	await h._settle()
	var fresh := KnowledgeRoster.count_matching(
		KnowledgeRoster.flatten(controller.domains()), HudKnowledgeVocab.FILTER_NEW)
	h._assert_hud("knowledge — a track the diff holds but the roster no longer KNOWS is not new (%d)" % fresh,
		fresh == 0)
	h._assert_hud("knowledge — …and the diff itself still holds it, so that is not vacuous (%s)"
			% str(controller.learned_this_turn().keys()),
		controller.learned_this_turn().has("herding"))
	# **AND THE DIFF ROLLS ON A KNOWLEDGE-ONLY DELTA, not just on the populations seam.** `Main`
	# dispatches each section independently and only when it CHANGED, so a turn that finishes a track
	# and moves nobody never reaches `update_band_alerts` — which was the ONE seam `refresh_snapshot`
	# was called from, so the pip moved while the diff (and an open panel's rows) stayed a turn
	# behind. Pushed with NO `update_band_alerts` at all, which is what makes this a claim about the
	# section rather than about the frame. The `update_overlay` beside it is not a convenience: it is
	# what carries the turn, and `Main` dispatches it ahead of every gated section, so the diff has
	# this turn to roll against by the time the knowledge lands.
	h._hud.update_overlay(TURN_THIRD, {})
	h._hud.update_intensification([_wire_tracks({
		"cultivation": PROGRESS_KNOWN, "herding": PROGRESS_KNOWN, "penning": PROGRESS_KNOWN})])
	await h._settle()
	var rolled := controller.learned_this_turn()
	h._assert_hud("knowledge — a knowledge-only delta rolls the DIFF too, not just the pip (%s)"
			% str(rolled.keys()),
		rolled.size() == 1 and rolled.has("penning"))

# ---- the frames -------------------------------------------------------------

## **THE LAUNCHER'S PIP, on a REAL `BandCityPanel`.** A literal would prove nothing: the pip is drawn
## into the button's own rect and the count is retained across a mount rebuild, and both of those are
## the panel's answers.
func _assert_launcher_pip() -> void:
	var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(panel)
	await h.get_tree().process_frame
	h._hud.set_band_city_panel(panel)
	# A model with exactly ONE unspent discovery, staged through the real ingest so the pip's number is
	# the controller's own answer rather than a figure pushed in beside it.
	#
	# **THE SECTIONS GO IN `Main`'s OWN ORDER — knowledge, catalogues, patches, then populations.** A
	# fixture that pushed them any other way would be staging a snapshot no server sends, and this
	# chapter's first cut did exactly that: `update_band_alerts` first, so the pip was computed against
	# the PREVIOUS block's tracks and read 2 where the controller read 1.
	h._hud.update_intensification([_wire_tracks({"cultivation": PROGRESS_KNOWN})])
	h._hud.update_crafting_catalogues([], [], _recipes(), _craft_knowledge_untouched())
	h._hud.update_forage_patches([])
	h._set_world_herds([])
	h._hud.update_band_alerts([_band([])])
	await h._settle()
	var controller: KnowledgePanelController = h._hud.knowledge_panel()
	h._assert_hud("knowledge pip — the controller counts 1 unspent discovery (got %d: %s)"
			% [controller.unspent_count(), str(_unspent_keys(controller))],
		controller.unspent_count() == 1)
	h._assert_hud("knowledge pip — …and the launcher wears that number (got %d)"
			% panel.action_pip(BandCityPanel.ACTION_KNOWLEDGE),
		panel.action_pip(BandCityPanel.ACTION_KNOWLEDGE) == 1)
	# **THE PIP SURVIVES A DOCK CHANGE**, which rebuilds the action mount wholesale and throws every
	# button away. A count that lived only on the node would vanish on a dock flip and come back on
	# the next turn tick — invisible in any frame.
	panel.set_dock(SIDE_BOTTOM)
	await h._settle()
	h._assert_hud("knowledge pip — it survives the mount rebuild a dock change causes (got %d)"
			% panel.action_pip(BandCityPanel.ACTION_KNOWLEDGE),
		panel.action_pip(BandCityPanel.ACTION_KNOWLEDGE) == 1)
	h._assert_hud("knowledge pip — …and the pill is drawn INSIDE the button, so it cannot widen the bar",
		_pip_is_inside_its_button(panel))
	# **THE LAUNCHER'S FACE, IN A FRAME** (issue #581): the cairn is bundled ART on the `Button.icon`
	# seam, so a picture is the only witness that it is centred in the 24x24 box, still reads as a
	# stacked tapered tower at that size, and still has the pip sitting over it. Captured on the
	# SUBJECT-ROW mount a bottom dock takes, then on the collapsed RAIL — the smallest surface the art
	# has to survive, and the one the other two cannot stand in for.
	await h._save("knowledge_launcher_mark")
	panel.set_collapsed(true)
	await h._settle()
	await h._save("knowledge_launcher_mark_rail")
	panel.set_collapsed(false)
	await h._settle()
	# **A DELTA THAT CARRIES KNOWLEDGE AND NO POPULATIONS STILL MOVES THE PIP.** `Main` dispatches each
	# section independently and only when it CHANGED, so a turn that finishes a track and moves nobody
	# skips `update_band_alerts` entirely — and that was the one seam the pip used to be pushed from.
	# Asserted with NOTHING else pushed, which is what makes it a claim about the section rather than
	# about the frame.
	h._hud.update_intensification([_wire_tracks({
		"cultivation": PROGRESS_KNOWN, "herding": PROGRESS_KNOWN})])
	await h._settle()
	h._assert_hud("knowledge pip — a knowledge-only delta moves it with no populations section (got %d)"
			% panel.action_pip(BandCityPanel.ACTION_KNOWLEDGE),
		panel.action_pip(BandCityPanel.ACTION_KNOWLEDGE) == 2)

	# **AND IT CLEARS WHEN A SOURCE STARTS USING THE KNOWLEDGE, never when the screen is looked at.**
	# That is the honest trigger, and it is the one the state's own definition gives. The patch and the
	# populations are both pushed here, i.e. the ordinary turn — so this is the `update_band_alerts`
	# path beside the section-only one above.
	h._hud.update_intensification([_wire_tracks({"cultivation": PROGRESS_KNOWN})])
	h._hud.update_forage_patches([_patch(6, 6, true, false)])
	h._hud.update_band_alerts([_band([])])
	await h._settle()
	h._assert_hud("knowledge pip — a tended patch clears it (got %d)"
			% panel.action_pip(BandCityPanel.ACTION_KNOWLEDGE),
		panel.action_pip(BandCityPanel.ACTION_KNOWLEDGE) == 0)

	# **THE LAUNCH EDGE, driven through the real registry.** The press comes back as
	# `action_invoked(ACTION_KNOWLEDGE)`, is relayed as `knowledge_requested`, and opens the screen.
	panel.set_dock(SIDE_LEFT)
	await h._settle()
	# …and the third mount: a vertical dock hangs the actions on their own BAR under the subject block.
	await h._save("knowledge_launcher_mark_bar")
	panel.action_invoked.emit(BandCityPanel.ACTION_KNOWLEDGE)
	await h._settle()
	h._assert_hud("knowledge launcher — the registry's press OPENS the screen",
		h._hud.knowledge_panel().is_open())
	# …and it is a TOGGLE, like every other panel this HUD hangs off a header glyph.
	panel.action_invoked.emit(BandCityPanel.ACTION_KNOWLEDGE)
	await h._settle()
	h._assert_hud("knowledge launcher — …and pressing it again closes it",
		not h._hud.knowledge_panel().is_open())

	h._hud.set_band_city_panel(null)
	panel.queue_free()
	await h.get_tree().process_frame
	await h._settle()

# ---- the orb's rows open this screen ----------------------------------------

## The two turns the routing block walks, and **it is TWO because a diff needs a baseline it set
## itself.** The blocks between here and `_assert_new_this_turn` push tracks without advancing the
## turn, so the screen's `_known_at_turn_start` is still whatever that block left — measured: it
## already held `herding`, so teaching `herding` on one turn produced NOTHING new and the `new`
## filter counted zero, which would have made a landing on it unfalsifiable. The first turn seeds a
## baseline of one track; the second adds the second, which is then genuinely this turn's.
const TURN_FILTER_ROUTE_SEED := 43

const TURN_FILTER_ROUTE := 44

## **A CRAFT THE FACTION ALREADY KNEW MUST NOT REPORT AS LEARNED — and the real dispatch ORDER is what
## makes that hard.** `Main._apply_snapshot` sends `update_intensification` BEFORE
## `update_crafting_catalogues`, and both reach the diff. So the pass that seeds the baseline sees the
## ladder tracks beside an EMPTY craft vector, and under a "the first PASS learns nothing" rule the
## baseline is sealed with no crafts in it at all. On the next tick every long-known craft is then in
## `known_now` and absent from the baseline: `learned_this_turn` names them, `KnowledgeRoster._is_new`
## marks each node NEW, and the turn orb grows one *"<Craft> learned"* row per craft the faction has
## held for a hundred turns. The rule that actually holds is per KEY — a key the roster has never
## carried before is a section that has only just arrived, whatever pass it arrives on.
##
## **THE SECTIONS GO IN `Main`'s OWN ORDER, and that IS the claim.** Pushing the catalogues first
## would stage a snapshot no server sends, and the block would pass with the guard deleted.
func _assert_late_catalogue_is_not_learned() -> void:
	var controller: KnowledgePanelController = h._hud.knowledge_panel()
	# **THE CRAFT VECTOR IS CLEARED FIRST, AND IT HAS TO BE CLEARED THROUGH THE WIRE.** A catalogue is
	# the last value pushed and outlives `reset_world_state`, which drops the DIFF and not the wire's
	# last section — so this long-lived HUD arrives here still holding the previous block's craft rows,
	# and a seeding pass that can already see the three craft KEYS is not the shape a fresh connect
	# has. Measured: without this the block failed for that reason alone, the fold under test never
	# being reached.
	h._hud.update_crafting_catalogues([], [], [], [])
	controller.reset_world_state()
	# THE SEEDING PASS — the turn, then the ladder tracks, and NO catalogues: exactly what the craft
	# row looks like on the frame the baseline is seeded from.
	h._hud.update_overlay(TURN_LATE_CATALOGUE_SEED, {})
	h._hud.update_intensification([_wire_tracks({"cultivation": PROGRESS_KNOWN})])
	await h._settle()
	# …and the catalogues arriving AFTER it, on the SAME turn, carrying crafts the faction already
	# knows — which is the ordinary case rather than an edge one: a faction that has ever crafted
	# anything reconnects into exactly this.
	h._hud.update_crafting_catalogues([], [], _recipes(), _craft_knowledge_all_known())
	await h._settle()
	# The next TURN, with nothing whatever changed: same tracks, same catalogues, one tick later.
	h._hud.update_overlay(TURN_LATE_CATALOGUE, {})
	h._hud.update_intensification([_wire_tracks({"cultivation": PROGRESS_KNOWN})])
	h._hud.update_crafting_catalogues([], [], _recipes(), _craft_knowledge_all_known())
	await h._settle()
	# **NON-VACUOUS FIRST.** A fixture that staged no known craft at all satisfies both claims below
	# for a reason that has nothing to do with the diff, so the roster is asked whether it is really
	# carrying this craft as KNOWN before it is asked whether the craft is new.
	var nodes := controller.nodes()
	var tanning := _node_in(nodes, CRAFT_TANNING)
	var tanning_state := String(tanning.get(HudKnowledgeVocab.NODE_STATE, "")) \
		if not tanning.is_empty() else "absent from the roster"
	h._assert_hud("knowledge late-catalogue — the fixture really does stage `%s` as KNOWN (%s)"
			% [CRAFT_TANNING, tanning_state],
		tanning_state == HudKnowledgeVocab.NODE_STATE_KNOWN)
	h._assert_hud("knowledge late-catalogue — a craft known before the catalogues ARRIVED is not learned this turn (%s)"
			% str(controller.learned_this_turn().keys()),
		not controller.learned_this_turn().has(CRAFT_TANNING))
	# …and the ROSTER agrees, which is the half the turn orb's row and the `new` pill actually read.
	h._assert_hud("knowledge late-catalogue — …and its roster node does not carry `%s` either"
			% HudKnowledgeVocab.NODE_NEW,
		not bool(tanning.get(HudKnowledgeVocab.NODE_NEW, false)))

## **A WORLD THAT ARRIVES ALREADY KNOWING THINGS MUST NOT ANNOUNCE THEM** — the ladder twin of the
## craft block above, and the one that shipped.
##
## Loading a save reloads `Main.tscn`, so every controller here is a NEW object with `_diff_turn` at
## `UNSEEN_TURN`: the first frame of the loaded world is what seeds the baseline, and that frame
## carries tracks the faction finished forty turns ago. `Main._apply_snapshot` sends the ladder's
## ROSTER (a per-world constant, so a load is exactly when it moves) BEFORE the faction's PROGRESS
## row, and BOTH reach the diff — so the baseline was seeded from a model that declared all seven
## knowledges and carried progress for none. `_seen_keys` took the roster, `_known_at_turn_start`
## took nothing, and the progress row landing a moment later on the same turn could not repair it:
## the fold was over keys seen for the FIRST time, and those keys had been spent one refresh earlier.
## The next tick announced *"Cultivation learned"*, *"Seed Selection learned"* and *"Herding
## learned"*. Reported from play.
##
## **THE SECTIONS GO IN `Main`'s OWN ORDER, and that IS the claim** — roster, then progress, both on
## the seeding turn. Pushing them together, or progress first, stages a snapshot no server sends and
## the block passes with the fix reverted.
func _assert_loaded_world_is_not_learned() -> void:
	var controller: KnowledgePanelController = h._hud.knowledge_panel()
	# The craft vector goes out through the wire first, for the reason the block above states: a
	# catalogue outlives `reset_world_state`, and crafts left standing here would be seen by the
	# seeding pass and take no part in the claim.
	h._hud.update_crafting_catalogues([], [], [], [])
	controller.reset_world_state()
	var wire_tracks := {}
	for track in LOADED_WORLD_KNOWN_TRACKS:
		wire_tracks[track] = PROGRESS_KNOWN

	# THE FIRST FRAME OF THE LOADED WORLD, in `Main._apply_snapshot`'s order: the turn, the roster,
	# then the progress row.
	h._hud.update_overlay(TURN_LOADED_WORLD_SEED, {})
	h._hud.update_ladder_knowledge(KnowledgeFx.ladder_roster())
	h._hud.update_ladder_rungs(KnowledgeFx.ladder_rungs())
	h._hud.update_intensification([_wire_tracks(wire_tracks)])
	await h._settle()

	# **NON-VACUOUS FIRST, AND THIS IS THE LEG THE WHOLE BLOCK RESTS ON.** A seeding pass that staged
	# no KNOWN track satisfies "nothing was announced" for a reason that has nothing to do with the
	# diff, so the roster is asked whether it is really carrying all three as KNOWN before it is asked
	# whether any of them is new.
	var seeded := controller.nodes()
	for track in LOADED_WORLD_KNOWN_TRACKS:
		var node := _node_in(seeded, track)
		var state := String(node.get(HudKnowledgeVocab.NODE_STATE, "")) \
			if not node.is_empty() else "absent from the roster"
		h._assert_hud("knowledge loaded-world — the loaded frame really does carry `%s` as KNOWN (%s)"
				% [track, state],
			state == HudKnowledgeVocab.NODE_STATE_KNOWN)

	# THE NEXT TURN, with nothing whatever changed — the tick the player presses after loading.
	h._hud.update_overlay(TURN_LOADED_WORLD, {})
	h._hud.update_intensification([_wire_tracks(wire_tracks)])
	await h._settle()

	var learned := controller.learned_this_turn()
	var roster := controller.nodes()
	for track in LOADED_WORLD_KNOWN_TRACKS:
		h._assert_hud("knowledge loaded-world — `%s` was known before the save and is not learned on the tick after it (%s)"
				% [track, str(learned.keys())],
			not learned.has(track))
		# …and the ROSTER agrees, which is the half the turn orb's row actually reads.
		h._assert_hud("knowledge loaded-world — …and `%s`'s roster node does not carry `%s` either"
				% [track, HudKnowledgeVocab.NODE_NEW],
			not bool(_node_in(roster, track).get(HudKnowledgeVocab.NODE_NEW, false)))
	# **THE ORB IS THE SURFACE THAT ACTUALLY SHOUTED**, so it is asked in its own terms rather than
	# inferred from the roster: this is the array `_push_knowledge_attention` hands the orb.
	var announced := AttentionController.knowledge_attention(roster)
	h._assert_hud("knowledge loaded-world — the turn orb raises NO `learned` row after a load (%d rows)"
			% announced.size(),
		announced.is_empty())

	# **AND THE DIFF IS STILL ALIVE** — a fix that simply stopped announcing would pass every claim
	# above. One more turn, with a track that genuinely completes now, must still be announced.
	var with_penning := wire_tracks.duplicate()
	with_penning[LOADED_WORLD_LEARNED_TRACK] = PROGRESS_KNOWN
	h._hud.update_overlay(TURN_LOADED_WORLD + 1, {})
	h._hud.update_intensification([_wire_tracks(with_penning)])
	await h._settle()
	h._assert_hud("knowledge loaded-world — a track that completes AFTER the load is still announced (%s)"
			% str(controller.learned_this_turn().keys()),
		controller.learned_this_turn().has(LOADED_WORLD_LEARNED_TRACK))

## The pip's rect must sit inside its button's. It is an anchored, mouse-transparent child of a
## `Button` — which is not a `Container`, so it contributes nothing to the parent's minimum size — and
## that is exactly the property wanted: a badge that took layout width would make the action bar's
## minimum a function of a snapshot count.
func _pip_is_inside_its_button(panel: BandCityPanel) -> bool:
	var button: Variant = panel._action_buttons.get(BandCityPanel.ACTION_KNOWLEDGE)
	if not (button is Button):
		return false
	var host: Button = button
	var pill := host.get_node_or_null(NodePath(BandCityPanel.ACTION_PIP_NAME))
	if not (pill is Control):
		return false
	return host.get_global_rect().encloses((pill as Control).get_global_rect())

# ---- the subject areas (`docs/plan_knowledge_rows.md` §5) -------------------

## ⛔ **THE AREA COMES OFF THE CONFIG, NOT OUT OF A CLIENT TABLE — the `LADDER_DOMAINS` claim one
## level up.** `HudKnowledgeVocab` holds the area's WORD and nothing else, so the three things a
## grouping can get wrong are all asked of the roster here: which heading a branch lands under, what
## ORDER the headings take, and which headings are drawn at all.
##
## Five claims, and each fails differently:
##
## 1. **TODAY'S SIX DOMAINS RENDER AS THREE HEADINGS** — the plan's own arithmetic, and the proof
##    that an area with no domains is never drawn. The config names six areas; three of them teach
##    nothing yet and must be absent rather than empty. The six are Land, Herds, **Forestry**,
##    **Extraction**, Craft and Roads — the shipped ladder teaches across FIVE branches, and a claim
##    written against a fixture carrying three of them describes a screen no server sends.
## 2. **THE ORDER IS THE WIRE'S, not first-seen.** `animal` is taught before `route` and `route`
##    before `forestry`, so a first-seen order would answer Food, Works, Making — which is what makes
##    this falsifiable against the shipped roster rather than only against a synthetic one.
## 3. **MAKING GATHERS FORESTRY, EXTRACTION AND THE CRAFT FAN, in that order** — the two branches off
##    the wire's own `area`, then the fan, which is the ONE domain the client places (it is not a
##    ladder branch, so no row of the config's `branches` table describes it). The order is asserted
##    by EQUALITY rather than containment: the fan arriving anywhere but last would mean the grouping
##    had stopped taking the domains in the roster's own order.
## 4. **FALLBACK 1 — a branch whose descriptor names NO area still draws**, under `Other`, and that
##    heading always sorts LAST however the wire's list is arranged.
## 5. **FALLBACK 2 — an area the client has no word for still draws**, under its own capitalized
##    token, exactly as `domain_label` answers for an unlisted branch.
func _assert_the_areas_gather_the_domains() -> void:
	var model := _mixed_model()
	var domains := KnowledgeRoster.build_domains(model)
	var areas := KnowledgeRoster.group_areas(domains, KnowledgeFx.ladder_areas())
	var keys := _area_keys(areas)
	h._assert_hud("knowledge areas — the shipped ladder's %d domains render as %d headings, in the wire's order (%s)"
			% [domains.size(), areas.size(), str(keys)],
		keys == [StringName(KnowledgeFx.AREA_FOOD), StringName(KnowledgeFx.AREA_MAKING),
			StringName(KnowledgeFx.AREA_WORKS), StringName(KnowledgeFx.AREA_REACH)])
	# …REACH gathers the standalone roaming branch (#799), and it is a FAN: no step in it, so no rail
	# between three knowledges that have no order to teach.
	var roam := _domain_by_key(domains, StringName(KnowledgeFx.BRANCH_ROAM))
	h._assert_hud("knowledge areas — `reach` gathers the standalone roam branch as a FAN of 3 (%s, %s)"
			% [str(_domain_keys_of(areas, StringName(KnowledgeFx.AREA_REACH))),
				str(roam.get(HudKnowledgeVocab.DOMAIN_SHAPE, ""))],
		_domain_keys_of(areas, StringName(KnowledgeFx.AREA_REACH)) == [StringName(KnowledgeFx.BRANCH_ROAM)]
			and roam.get(HudKnowledgeVocab.DOMAIN_SHAPE, "") == HudKnowledgeVocab.DOMAIN_SHAPE_FAN
			and (roam.get(HudKnowledgeVocab.DOMAIN_NODES, []) as Array).size() == 3)
	# …and the three the config names but nothing teaches under are ABSENT rather than empty, which
	# is the "never draw an empty domain row" rule one level up.
	var declared := KnowledgeFx.ladder_areas().size()
	h._assert_hud("knowledge areas — an area with no domains is NEVER drawn (%d of %d declared)"
			% [areas.size(), declared],
		areas.size() < declared)
	h._assert_hud("knowledge areas — FOOD gathers the two food branches and the standalone stores row (%s)"
			% str(_domain_keys_of(areas, StringName(KnowledgeFx.AREA_FOOD))),
		_domain_keys_of(areas, StringName(KnowledgeFx.AREA_FOOD))
			== [HudKnowledgeVocab.DOMAIN_KEY_LAND, HudKnowledgeVocab.DOMAIN_KEY_HERDS,
				StringName(KnowledgeFx.BRANCH_STORES)])
	# …and MAKING gathers the two wire-placed branches BEFORE the one domain the client places, which
	# is where an order taken off anything but the roster shows up.
	h._assert_hud("knowledge areas — `%s` gathers Forestry, Extraction and the client-placed CRAFT fan, in that order (%s)"
			% [HudKnowledgeVocab.CRAFT_FAN_AREA,
				str(_domain_keys_of(areas, HudKnowledgeVocab.CRAFT_FAN_AREA))],
		_domain_keys_of(areas, HudKnowledgeVocab.CRAFT_FAN_AREA)
			== [StringName(KnowledgeFx.BRANCH_FORESTRY), StringName(KnowledgeFx.BRANCH_EXTRACTION),
				HudKnowledgeVocab.DOMAIN_KEY_CRAFT])
	# …and the two branches the client has no word for wear `domain_label`'s capitalized fallback,
	# which is the same rule the UNLABELLED AREA takes one level up — and the reason `forestry` and
	# `extraction` need no client edit to reach this screen at all.
	h._assert_hud("knowledge areas — …an unlisted BRANCH is named off the wire token (`%s`)"
			% HudKnowledgeVocab.domain_label(StringName(KnowledgeFx.BRANCH_FORESTRY)),
		HudKnowledgeVocab.domain_label(StringName(KnowledgeFx.BRANCH_FORESTRY))
			== KnowledgeFx.BRANCH_FORESTRY.capitalize())
	# …and each heading wears the client's own word for it.
	h._assert_hud("knowledge areas — each heading is the client's COPY for the wire token (`%s`)"
			% _area_label(areas, StringName(KnowledgeFx.AREA_FOOD)),
		_area_label(areas, StringName(KnowledgeFx.AREA_FOOD))
			== String(HudKnowledgeVocab.AREA_LABELS[StringName(KnowledgeFx.AREA_FOOD)]))

	# **THE ORDER IS THE WIRE'S, and this is where that stops being a coincidence.** Handed NO order
	# at all the grouping falls back on first-seen, which on this same roster answers Food, Works,
	# Making — a different screen. The pair is the claim.
	var unordered := KnowledgeRoster.group_areas(domains, [])
	h._assert_hud("knowledge areas — with NO order on the wire the headings fall back on first-seen (%s)"
			% str(_area_keys(unordered)),
		_area_keys(unordered) == [StringName(KnowledgeFx.AREA_FOOD),
			StringName(KnowledgeFx.AREA_WORKS), StringName(KnowledgeFx.AREA_MAKING),
			StringName(KnowledgeFx.AREA_REACH)])

	# ⛔ THE TWO FALLBACKS, both of which have to DRAW.
	var degenerate := KnowledgeRoster.group_areas(
		KnowledgeRoster.build_domains(_fallback_model()), KnowledgeFx.ladder_areas())
	var degenerate_keys := _area_keys(degenerate)
	h._assert_hud("knowledge areas — FALLBACK 2: an area the client has no word for still draws, capitalized (`%s`)"
			% _area_label(degenerate, StringName(KnowledgeFx.AREA_UNLABELLED)),
		degenerate_keys.has(StringName(KnowledgeFx.AREA_UNLABELLED))
			and _area_label(degenerate, StringName(KnowledgeFx.AREA_UNLABELLED))
				== KnowledgeFx.AREA_UNLABELLED.capitalize())
	h._assert_hud("knowledge areas — FALLBACK 1: a branch naming NO area still draws, under `%s`"
			% HudKnowledgeVocab.AREA_FALLBACK_LABEL,
		degenerate_keys.has(HudKnowledgeVocab.AREA_KEY_NONE)
			and _area_label(degenerate, HudKnowledgeVocab.AREA_KEY_NONE)
				== HudKnowledgeVocab.AREA_FALLBACK_LABEL)
	# …and `Other` sorts LAST, whatever the wire's list says, because it is the bucket for what the
	# config failed to place rather than a subject of its own.
	h._assert_hud("knowledge areas — …and `%s` is always the LAST heading (%s)"
			% [HudKnowledgeVocab.AREA_FALLBACK_LABEL, str(degenerate_keys)],
		degenerate_keys.back() == HudKnowledgeVocab.AREA_KEY_NONE)
	# …and the knowledge itself is REACHABLE under it. A heading drawn over nothing would satisfy
	# every claim above while losing the very node the fallback exists for.
	h._assert_hud("knowledge areas — …carrying the knowledge the incomplete config left unplaced (`%s`)"
			% KnowledgeFx.KNOWLEDGE_UNPLACED,
		not _node_in(KnowledgeRoster.flatten_areas(degenerate),
			KnowledgeFx.KNOWLEDGE_UNPLACED).is_empty())

## The area keys a grouping produced, in the order it drew them.
func _area_keys(areas: Array) -> Array[StringName]:
	var keys: Array[StringName] = []
	for area_variant in areas:
		keys.append(StringName(String((area_variant as Dictionary)[HudKnowledgeVocab.AREA_KEY])))
	return keys

func _area_by_key(areas: Array, area_key: StringName) -> Dictionary:
	for area_variant in areas:
		var area: Dictionary = area_variant
		if StringName(String(area[HudKnowledgeVocab.AREA_KEY])) == area_key:
			return area
	return {}

func _area_label(areas: Array, area_key: StringName) -> String:
	var area := _area_by_key(areas, area_key)
	return "" if area.is_empty() else String(area[HudKnowledgeVocab.AREA_LABEL])

## One area's domain keys, in the order it gathers them.
func _domain_keys_of(areas: Array, area_key: StringName) -> Array[StringName]:
	var keys: Array[StringName] = []
	for domain_variant in _area_by_key(areas, area_key).get(HudKnowledgeVocab.AREA_DOMAINS, []):
		keys.append(StringName(String((domain_variant as Dictionary)[HudKnowledgeVocab.DOMAIN_KEY])))
	return keys

## The mixed model over the roster carrying BOTH degenerate rows, for the fallback claims.
func _fallback_model() -> Dictionary:
	var model := _mixed_model()
	model[KnowledgeRoster.MODEL_LADDER_ROSTER] = KnowledgeFx.ladder_roster_with_fallbacks()
	return model

# ---- assertion helpers ------------------------------------------------------

func _assert_unspent(label: String, track: String, model: Dictionary, wanted: bool) -> void:
	_assert_verdict("knowledge unspent", label, _roster_node(model, track), wanted)

func _assert_craft_unspent(label: String, craft: String, model: Dictionary, wanted: bool) -> void:
	_assert_verdict("knowledge craft", label, _roster_node(model, craft), wanted)

## The controller's OWN model, so the two source resolutions under test are the shipped ones.
func _assert_controller_unspent(label: String, track: String,
		controller: KnowledgePanelController, wanted: bool) -> void:
	var node := {}
	for candidate in KnowledgeRoster.flatten(controller.domains()):
		if String(candidate[HudKnowledgeVocab.NODE_KEY]) == track:
			node = candidate
			break
	_assert_verdict("knowledge sources", label, node, wanted)

## **THE MESSAGE NAMES WHAT WAS FOUND, and its first cut named what was WANTED** — it printed
## `not wanted`, which is the expectation restated, so a failure read `in use (got true)` and said
## nothing at all about the verdict. It also reports an ABSENT node distinguishably: a roster that
## dropped a track answers `false` to every question asked of it, and "the node is missing" and "the
## node says in use" are not the same failure.
func _assert_verdict(category: String, label: String, node: Dictionary, wanted: bool) -> void:
	var found := "no such node" if node.is_empty() \
		else (VERDICT_READY if bool(node[HudKnowledgeVocab.NODE_UNSPENT]) else "in use")
	h._assert_hud("%s — %s: want `%s`, got `%s`" % [category, label,
			VERDICT_READY if wanted else "in use", found],
		not node.is_empty() and bool(node[HudKnowledgeVocab.NODE_UNSPENT]) == wanted)

## Which nodes are unspent, by key — so a count that comes back wrong says WHICH discovery it counted
## rather than only that the number was not 1.
func _unspent_keys(controller: KnowledgePanelController) -> Array[String]:
	var keys: Array[String] = []
	for node in KnowledgeRoster.flatten(controller.domains()):
		if bool(node[HudKnowledgeVocab.NODE_UNSPENT]):
			keys.append(String(node[HudKnowledgeVocab.NODE_KEY]))
	return keys

func _roster_node(model: Dictionary, key: String) -> Dictionary:
	return _node_in(KnowledgeRoster.flatten(KnowledgeRoster.build_domains(model)), key)

## The node carrying this key in a roster the caller has ALREADY flattened. `{}` means the roster is
## not carrying it at all — a different answer from "carrying it, not known", which is why the claims
## that use this print the state they found rather than a bare bool.
func _node_in(roster: Array, key: String) -> Dictionary:
	for node in roster:
		if String(node[HudKnowledgeVocab.NODE_KEY]) == key:
			return node
	return {}

## A `KnowledgeRoster` model. Every field is passed because a partial one produces a roster whose
## verdicts were silently derived from an empty world, which is the shape of a plausible frame with a
## wrong number in it.
func _model(tracks: Dictionary, patches: Array, herds: Array) -> Dictionary:
	return {
		KnowledgeRoster.MODEL_LADDER_ROSTER: KnowledgeFx.ladder_roster(),
		KnowledgeRoster.MODEL_LADDER_RUNGS: KnowledgeFx.ladder_rungs(),
		KnowledgeRoster.MODEL_TRACKS: tracks,
		KnowledgeRoster.MODEL_CRAFT_KNOWLEDGE: [],
		KnowledgeRoster.MODEL_PATCHES: patches,
		KnowledgeRoster.MODEL_HERDS: herds,
		KnowledgeRoster.MODEL_RECIPES: [],
		KnowledgeRoster.MODEL_OWNED_ITEMS: {},
		KnowledgeRoster.MODEL_OWNED_MATERIALS: {},
		KnowledgeRoster.MODEL_BENCH_RECIPES: [],
		KnowledgeRoster.MODEL_LEARNED_THIS_TURN: {},
	}

## A model for the CRAFT half: every craft known, so the verdict turns on what is held rather than on
## whether the track is finished.
func _craft_model(recipes: Array, items: Dictionary, materials: Dictionary,
		bench: Array) -> Dictionary:
	var model := _model({}, [], [])
	model[KnowledgeRoster.MODEL_CRAFT_KNOWLEDGE] = _craft_knowledge_all_known()
	model[KnowledgeRoster.MODEL_RECIPES] = recipes
	model[KnowledgeRoster.MODEL_OWNED_ITEMS] = items
	model[KnowledgeRoster.MODEL_OWNED_MATERIALS] = materials
	model[KnowledgeRoster.MODEL_BENCH_RECIPES] = bench
	return model

## **THE MIXED MODEL: five filters, five DIFFERENT answers.** Two tracks known (one of them with a
## source standing on it, so exactly ONE is unspent), one close, one early, one untouched; the craft
## fan adds a known, a close and an untouched. `herding` is the one marked new this turn.
func _mixed_model() -> Dictionary:
	var model := _model(_tracks_mixed(), [_patch(4, 4, true, false)], [])
	model[KnowledgeRoster.MODEL_CRAFT_KNOWLEDGE] = _craft_knowledge_mixed()
	model[KnowledgeRoster.MODEL_RECIPES] = _recipes()
	model[KnowledgeRoster.MODEL_OWNED_ITEMS] = {ITEM_TUNIC: 1}
	model[KnowledgeRoster.MODEL_LEARNED_THIS_TURN] = {"herding": true}
	return model

## `cultivation` known WITH a tended patch under it (so in use), `herding` known with no herd at all
## (so unspent), `seed_selection` close, `penning` barely begun. Every other track the roster carries
## — `selective_breeding`, the route branch's two and the making branches' three — is untouched, which an
## absent key already says.
func _tracks_mixed() -> Dictionary:
	return {
		"cultivation": PROGRESS_KNOWN,
		"herding": PROGRESS_KNOWN,
		"seed_selection": PROGRESS_CLOSE,
		"penning": PROGRESS_EARLY,
	}

func _tracks_all_known() -> Dictionary:
	return KnowledgeFx.tracks_all_at(PROGRESS_KNOWN)

## The wire's shape for the intensification vector — a per-faction row, which is what
## `FactionReadouts` filters to the player faction.
func _wire_tracks(tracks: Dictionary, practice: Dictionary = {}) -> Dictionary:
	return KnowledgeFx.progress_row(HudConst.PLAYER_FACTION_ID, tracks, practice)

## One craft row, in the wire's own shape. `completion_threshold` rides because the client draws no
## scale of its own — a fixture that omitted it would put every craft meter at zero.
func _craft(craft_id: String, display: String, known: bool, progress: float,
		items_to_learn: int = 0, practitioners: int = 0) -> Dictionary:
	return {
		HudCraftingVocab.CRAFT_KNOWLEDGE_FACTION_KEY: HudConst.PLAYER_FACTION_ID,
		HudCraftingVocab.CRAFT_KNOWLEDGE_CRAFT_ID_KEY: craft_id,
		HudCraftingVocab.CRAFT_KNOWLEDGE_DISPLAY_NAME_KEY: display,
		HudCraftingVocab.CRAFT_KNOWLEDGE_KNOWN_KEY: known,
		HudCraftingVocab.CRAFT_KNOWLEDGE_PROGRESS_KEY: progress,
		HudCraftingVocab.CRAFT_KNOWLEDGE_THRESHOLD_KEY: CRAFT_THRESHOLD,
		HudKnowledgeVocab.CRAFT_ITEMS_TO_LEARN_KEY: items_to_learn,
		HudKnowledgeVocab.PRACTITIONERS_KEY: practitioners,
	}

func _craft_knowledge_all_known() -> Array:
	return [
		_craft(CRAFT_TANNING, "Tanning", true, CRAFT_THRESHOLD),
		_craft(CRAFT_WEAVING, "Weaving", true, CRAFT_THRESHOLD),
		_craft(CRAFT_BONE, "Bone-working", true, CRAFT_THRESHOLD),
	]

## Known / close / untouched, so the craft fan contributes one node to each of three filters.
func _craft_knowledge_mixed() -> Array:
	return [
		_craft(CRAFT_TANNING, "Tanning", true, CRAFT_THRESHOLD),
		_craft(CRAFT_WEAVING, "Weaving", false, CRAFT_PROGRESS_CLOSE),
		_craft(CRAFT_BONE, "Bone-working", false, 0.0),
	]

func _craft_knowledge_untouched() -> Array:
	return [
		_craft(CRAFT_TANNING, "Tanning", false, 0.0),
		_craft(CRAFT_WEAVING, "Weaving", false, 0.0),
		_craft(CRAFT_BONE, "Bone-working", false, 0.0),
	]

## The recipe book, one recipe per craft plus a `stock` recipe whose output is a MATERIAL — the two
## output kinds `RecipeOutputState` admits, exactly one of which is set on any row.
func _recipes() -> Array:
	return [
		_recipe(RECIPE_TUNIC, CRAFT_TANNING, ITEM_TUNIC, ""),
		_recipe(RECIPE_LEATHER, CRAFT_TANNING, "", MATERIAL_LEATHER),
		_recipe(RECIPE_BASKET, CRAFT_WEAVING, "basket", ""),
		_recipe(RECIPE_AWL, CRAFT_BONE, ITEM_AWL, ""),
	]

func _recipe(id: String, craft: String, equipment_id: String, material_id: String) -> Dictionary:
	var output := {}
	if equipment_id != "":
		output[HudCraftingVocab.RECIPE_OUTPUT_EQUIPMENT_ID_KEY] = equipment_id
	if material_id != "":
		output[HudCraftingVocab.RECIPE_OUTPUT_MATERIAL_ID_KEY] = material_id
	return {
		HudCraftingVocab.RECIPE_ID_KEY: id,
		# The wire's `display_name` is the item's own name, which the craft's unlock line lists.
		HudCraftingVocab.RECIPE_DISPLAY_NAME_KEY: (equipment_id if equipment_id != "" else material_id).capitalize(),
		HudCraftingVocab.RECIPE_CRAFT_KEY: craft,
		HudCraftingVocab.RECIPE_OUTPUTS_KEY: [output],
	}

## A forage patch, with its standing rung DERIVED from the two flags it carries. **The rung is never
## typed** — see the class docstring.
func _patch(x: int, y: int, tended: bool, field: bool,
		owner: int = HudConst.PLAYER_FACTION_ID) -> Dictionary:
	return RungFx.stamp_patch({
		"x": x, "y": y,
		"has_owner": true,
		"owner": owner,
		"is_cultivated": tended,
		"is_field": field,
	})

## A herd, rung likewise derived. `domestication` is compared against `DOMESTICATION_COMPLETE` for the
## reason the sim stamps `animal:pastoral` there: taming has no bool of its own, its achievement IS
## its meter.
func _herd(herd_id: String, domestication: float, corralled: bool) -> Dictionary:
	return RungFx.stamp_herd({
		# **`id`, NOT `herd_id`** — `HudBandLaborState.find_world_herd` matches on `id`, so a fixture
		# keyed the other way is invisible to the assignment walk and every animal claim reads
		# "nothing is using it" for a reason that has nothing to do with the code under test.
		"id": herd_id,
		"species": "Aurochs",
		"x": 6, "y": 7,
		"domestication": domestication,
		"corralled": corralled,
	})

## A HUNT assignment — the ONLY way a herd can be attributed to the player client-side, a herd
## carrying no owner field.
func _hunt_assignment(herd_id: String) -> Dictionary:
	return {"kind": SourceForecast.LABOR_KIND_HUNT, "fauna_id": herd_id, "workers": 3}

func _band(assignments: Array) -> Dictionary:
	return BandFx.with_band_id({
		"name": "Elderford", "id": "Elderford",
		"entity": KNOWLEDGE_BAND_ENTITY,
		"faction": HudConst.PLAYER_FACTION_ID,
		"size": 30,
		"pos": [71, 18],
		"current_x": 71,
		"current_y": 18,
		"working_age": 16,
		"idle_workers": 6,
		"turns_of_food": 22.0,
		"morale": 0.8,
		"labor_assignments": assignments,
	})

# ---- writing (#712): the reading's copy and its live books `Where, now` ----------------------------

const WRITING_KEPT_EMPTY := 0
const WRITING_KEPT_WITHIN := 7
const WRITING_KEPT_OVER := 12
const WRITING_ROOM := 9
## 0.25 * (12 - 9) / 12 = 6.25% -> reads "6%".
const WRITING_SHARE_OVER := 0.0625

func _books_entry(kept: int, share: float) -> Dictionary:
	return {"faction": HudConst.PLAYER_FACTION_ID, "score": 40.0, "stage": "soft",
		HudBooksVocab.KEPT_KEY: kept, HudBooksVocab.ROOM_KEY: WRITING_ROOM,
		HudBooksVocab.GRANARIES_KEY: kept, HudBooksVocab.ROUTES_KEY: 0,
		HudBooksVocab.SHARE_KEY: share}

func _knapping_recipes() -> Array:
	var recipes := []
	for name in KNAPPING_RECIPE_NAMES:
		recipes.append({
			HudCraftingVocab.RECIPE_ID_KEY: "knap_" + String(name).to_lower(),
			HudCraftingVocab.RECIPE_DISPLAY_NAME_KEY: name,
			HudCraftingVocab.RECIPE_CRAFT_KEY: CRAFT_KNAPPING,
			HudCraftingVocab.RECIPE_OUTPUTS_KEY: [{HudCraftingVocab.RECIPE_OUTPUT_EQUIPMENT_ID_KEY: "x"}],
		})
	return recipes

const TURN_LATE_SECTION_SEED := 50

const TURN_LATE_SECTION := 51

## The people the contact fixture is learning FROM, and the name the sim minted for it.
const CONTACT_SUBJECT_FACTION := 4

const CONTACT_SUBJECT_NAME := "Red Hill"

## One lesson's per-turn credit, and the tooltip it reads as on Penning: 82% of the track left
## (`_tracks_mixed` has it at `PROGRESS_EARLY`, 0.18) over 0.025 a turn is 32.8, rounded UP to 33.
const CONTACT_CREDIT := 0.025

## The two turns the late-catalogue block walks. **Its own pair**, for the reason the routing block
## has one: the claim is about a baseline this block seeds ITSELF, and a turn the diff has already
## been rolled on would seed it from whatever the previous block left behind.
const TURN_LATE_CATALOGUE_SEED := 45

const TURN_LATE_CATALOGUE := 46

## The loaded-world block's own turn pair, for the same reason the block above has one: it seeds a
## baseline of its OWN, and a turn the diff has already rolled on would seed it from what the
## previous block left. Deliberately far from every other turn in this file, and high — a load
## restores a world mid-campaign, which is the whole premise.
const TURN_LOADED_WORLD_SEED := 71

const TURN_LOADED_WORLD := 72

## The three tracks the reported save (`thirdsave.shdw`, turn 71) carried as long-finished.
const LOADED_WORLD_KNOWN_TRACKS := ["cultivation", "seed_selection", "herding"]

## …and one the save did NOT carry, so the block can prove the diff still WORKS after a load rather
## than merely that it has gone quiet.
const LOADED_WORLD_LEARNED_TRACK := "penning"

const CRAFT_KNAPPING := "knapping"

## Seven knapping recipes: more than `CRAFT_MAKES_NAME_CAP`, so the "+N more" tail is in a frame.
const KNAPPING_RECIPE_NAMES := ["Spear", "Scraper", "Knife", "Blade", "Axe", "Adze", "Awl head"]

## The people the contact fixture is learning FROM is named by this `faction_names` row.
const CONTACT_FACTION_NAMES := [{"faction": CONTACT_SUBJECT_FACTION, "name": CONTACT_SUBJECT_NAME}]
## 82% of the track left (`_tracks_mixed` has Penning at `PROGRESS_EARLY`) over 0.025 a turn is 32.8, rounded UP.
const CONTACT_RATE_TEXT := "~33 turns at this rate"
## A SHIPPED-SCALE credit, which a one-decimal percent printed as `+0.0%`; 0.82 / 0.00025 = 3280 turns,
## asserted as a FLOOR since float rounding may carry the ceiling one past it.
const CONTACT_CREDIT_TINY := 0.00025
const CONTACT_TINY_TURNS_FLOOR := 3280
## A channel code no build has assigned: the line must keep its WHO and drop only its HOW.
const CONTACT_CHANNEL_UNASSIGNED := 99
## The craft the contact fixture teaches, by the display name `_craft_knowledge_mixed` gives it.
const CONTACT_CRAFT_LABEL := "Weaving"
## The word an unspent verdict is reported as in a failure message.
const VERDICT_READY := "ready to use"
