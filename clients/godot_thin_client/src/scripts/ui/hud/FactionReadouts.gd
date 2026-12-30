class_name FactionReadouts
extends RefCounted

## Owns the PLAYER FACTION's per-faction snapshot readouts (docs/plan_hud_decomposition.md): its
## sedentarization, its discovered Wondrous Sites, its intensification-ladder knowledge and its
## Hospitality policy. HudLayer holds one as `_topbar` and delegates the snapshot `update_*`
## handlers to it.
##
## **IT OWNS NO NODES — it is a pure MODEL, and it was `TopBarReadouts` until it stopped being one.**
## It rendered eight Labels in the HUD's top-right block: the Sedentarization meter, the `Pop …`
## demographics line, the `◈ Discoveries N` strip, the `⚒ Your people know:` strip, plus `Turn N` and
## the `Units · Logistics · Sentiment` metrics line. Issue #450 retired that whole block — the
## Band/City dock's FACTION PAGE says all of it better (the PEOPLE bar for the demographics, the
## KNOWLEDGE zone for the other three, the turn orb's own face for `Turn N`) — and the name was
## renamed with it rather than left describing where the data used to be drawn.
##
## **THE INGEST IS THE POINT, AND IT IS WHY THE FILTER LIVES HERE.** All three wire fields are
## per-faction ARRAYS; this is the one place they are filtered to `PLAYER_FACTION_ID` and retained, so
## the faction page reads one answer through `faction_tracks` / `faction_sedentarization` /
## `faction_discovered_sites` rather than walking the arrays again and getting a second opinion about
## whose faction is being reported.
##
## It holds PURE DATA, never `_selection`/`_band_labor`. The gate helpers read this cluster's
## knowledge back through the public `faction_knowledge()`.
##
## **THE DEMOGRAPHICS PATH IS GONE OUTRIGHT, ingest and all** — the faction page's PEOPLE bar sums the
## BANDS and apportions once, so a per-faction total would be a second source of truth for the head
## count. `Main` dispatches the section nowhere and the wire field has no client reader.
##
## THE STOCKPILE PANEL LEFT THIS CLUSTER (issue #381): the left-dock card was retired for the band
## dock's Trade row, which is purely BAND-scoped (a per-turn rate, no faction stock), so no HUD cluster
## reads `faction_inventory` any more and `HudLayer.update_stockpiles` is gone with it. The snapshot key
## still has a consumer — `MapPanel.apply_update` reads it for the scenario description.
## `HudFormat.stockpile_label` went with it: its second reader, the band drawer's accessible-stock
## rows, was retired in the same pass (those rows printed the faction stockpile too).

# The knowledge meter's cell count. It is the FACTION PAGE's resolution now — `FactionRollup` reads
# this const rather than declaring a second one, so the two cannot disagree about what half-learned
# looks like. Its `METER_BAR_CELLS` sibling (the wider Sedentarization meter) went with the top-bar
# strip that was the only thing drawing at that width.
const KNOWLEDGE_METER_CELLS := 5
## ⛔ **`KNOWLEDGE_TRACK_LABELS` IS RETIRED — THE LADDER'S ROSTER RIDES THE WIRE NOW.**
##
## It was a hard-coded `{track: "Name"}` table that doubled as the DECLARED track list, and its two
## jobs are both the wire's now: `ladder_knowledge` carries one row per knowledge the ladder teaches,
## with the player-facing name resolved sim-side, the branch of the rung that teaches it and that
## rung's order. That is what lets the knowledge screen build its own domain rows — and why the route
## branch's Roadbuilding and Paving appear with no client edit, where a table like this one had
## nowhere to put them and the panel went on saying *"All 8"*.
##
## The label is read back through `knowledge_label`; the list through `ladder_knowledge`.

## The ladder's KNOWLEDGE ROSTER as the wire sent it — an ordered array of
## `{knowledge_id, display_name, branch, order, is_step}`. **Per WORLD, not per faction**, which is the
## whole reason it is a section of its own: a faction that has learned nothing has no progress row at
## all, and a roster carried on that row would leave a new player's screen with nothing on it to say
## there was anything to learn.
var _ladder_knowledge: Array = []
## **THE SUBJECT AREAS' DISPLAY ORDER as the wire sent it** — an ordered array of area tokens
## (`["food", "making", "works", …]`), the roster above's own shape and reason: it is PER WORLD, and
## it declares the order the knowledge screen draws its headings in.
##
## ⛔ **IT RIDES RATHER THAN BEING INFERRED FROM THE ROSTER.** Areas are peers — nothing about `food`
## says it comes before `making` — so first-seen order taken off the rows would reshuffle the whole
## screen whenever a rung was added, which is the defect that made column order unstable before the
## roster carried it.
var _ladder_areas: Array = []
## **WHAT THE PLAYER'S PEOPLE IS LEARNING BY CONTACT** — the `contact_lessons` section as the wire
## sent it (#531): `[{discovery_id, knowledge_id, subject_faction, channel, credit}]`, one row per
## discovery, already filtered sim-side to the viewer's own people. Per TURN, not per world: a delta
## that carries it replaces it whole, and one that omits it leaves it standing.
var _contact_lessons: Array = []
## ⛔ **THE ROUTE BRANCH'S RUNG CATALOG as the wire sent it** — an ordered array of
## `{rung_key, order, display_name, verb, unlock_knowledge, requires_rung, work_cost,
## upkeep_work_per_turn, friction_multiplier, holds_link_to_tiles, grants_sight}`. **Per WORLD, not
## per faction**, the roster above's own shape and reason: it declares what the branch HOLDS, which
## is true of a faction that has never graded a step of it.
##
## It is what lets the tile card's road action open a LADDER rather than one button per verb — a rung
## added to `intensification_ladder.json` appears as a row with no client edit at all.
var _route_rungs: Array = []
## ⛔ **THE TWO DEPOSIT BRANCHES' RUNG CATALOG as the wire sent it** — an ordered array of
## `{rung_key, branch, order, display_name, verb, unlock_knowledge, requires_rung, earns_knowledge,
## work_cost, upkeep_work_per_turn, build_material_cost, build_material_id,
## build_work_per_worker_turn, yield_per_worker_turn, recovery_fraction, regrowth_multiplier,
## min_deposit_capacity}`. **Per WORLD, not per faction**, `_route_rungs`' own shape and reason.
##
## ⛔ **ONE ARRAY CARRIES BOTH LADDERS**, which is why every row states its `branch`: a working climbs
## the branch its MATERIAL belongs to, and `order` is a climb order only WITHIN one branch. A reader
## groups before it walks.
var _deposit_rungs: Array = []
## ⛔ **THE WHOLE LADDER CATALOG as the wire sent it** (`SubsistenceSection.ladderRungs`, issue #175) --
## every rung of every branch, plant / animal / road / deposit / tile alike, each row carrying its
## `branch` and `source_kind`. `_route_rungs` and `_deposit_rungs` above are the FILTERED VIEWS of it
## the road and deposit surfaces already read; a branch whose kind no surface reads yet (a tile
## branch) is retained here and drawn by nothing, which is a real answer rather than a dropped row.
var _ladder_rungs: Array = []
## The branch declarations beside it: `{branch, area, source_kind, label}` in config order.
var _ladder_branches: Array = []
## **WHAT EACH DISCOVERY LETS THE FACTION'S HANDS DO — one sentence per ladder track, and this table
## OUTLIVED THE ANNOUNCEMENT IT WAS WRITTEN FOR.**
##
## It was the body of a one-shot System-channel nudge (`_announce_knowledge_unlock`, retired with its
## `KNOWLEDGE_UNLOCK_LABELS` companion — `docs/plan_knowledge_screen.md` §5). The copy did not go with
## it: **`KnowledgeRoster` reads this table** for the knowledge screen's detail pane, under its *"What
## it lets you do"* head, and `HudKnowledgeVocab` deliberately does not re-author the sentences so the
## screen and any other surface naming a discovery cannot describe it differently.
##
## NOTE: `herding` used to read "The Corral policy is now available on domesticated herds." Both
## halves were wrong after the §4.3 reshuffle — Herding gates **Tame** (rung 2) and it is **Penning**
## that gates Corral (rung 3).
const KNOWLEDGE_UNLOCK_NOTES := {
	"cultivation": "The Cultivate policy is now available on Thriving wild patches.",
	"seed_selection": "The Sow policy is now available — but only on rich, well-watered ground.",
	"worked_land": "Fields can now be sown on fertile ground away from water too.",
	"herding": "The Tame policy is now available on wild herds that can be domesticated.",
	"penning": "The Corral policy is now available on herds you have tamed.",
	# **THE ROUTE BRANCH'S TWO LESSONS.** Each names the verb it opens, in the siblings' voice. They
	# are COPY, not structure: a knowledge with no note here still draws — the panel simply has
	# nothing to say about it — which is what keeps the roster wire-driven.
	"roadbuilding": "The Grade order is now available on trails your traffic has worn in.",
	"paving": "The Pave order is now available on dirt roads you already keep.",
	# The roaming skills (#799): standalone, each a standing effect rather than a new verb.
	"herd_lore": "See where a migrating herd goes next.",
	"travois": "Each worker carries more on the move.",
	"drives": "Hunters take more from a big herd.",
	# Storage (#707/#708): taught by rot, unlocks both stores.
	"storage": "Build a drying rack and storage pits to make food last, and a storehouse to stop goods wearing out.",
	# Ritual (#692): taught by gatherings, unlocks the monument.
	"ritual": "Raise a monument at a gathering ground, a place where your dead lie or bands have met.",
	"messengers": "Bands share food up to 4 tiles apart instead of 3, news passes through one more band, and kin stay in touch about twice as long.",
	# Forestry and extraction (intensification_ladder.json: felling / coppice / quarry rungs'
	# `extraction_payoff.yield_per_worker_turn`, `regrowth_multiplier`; deadfall and surface gathering are the
	# floor rungs they are quoted against).
	"woodcraft": "The Fell order is now available on woods: 2 wood per worker a turn, against 0.3 from deadfall.",
	"conservationism": "The Coppice order is now available on rich woods: 2.5 wood per worker a turn, and the wood grows back twice as fast.",
	"quarrying": "The Quarry order is now available on rich rock: 2.2 stone per worker a turn, against 0.4 from surface gathering.",
	# Granaries: the `food_stores:granary` rung (`store`), which supply_network_config `books_from_rung` puts on the books.
	"granaries": "The Store order is now available on a storage pit, to raise a granary. Each granary you hold goes on your books.",
	# Selective breeding: the pen rung's `knowledge_gains` (regrowth_gain 1.25) lifts EVERY penned herd, not only a ranch.
	"selective_breeding": "Every herd in a pen breeds 1.25 times as fast, a small pen as well as a ranch.",
	# Writing (#712): taught by traffic through the books; lifts the books' room and opens the written medium.
	"writing": "Your people can keep track of 9 granaries and routes instead of 3, so less food goes missing, and their story can be written down.",
}

# --- Owned state (moved off HudLayer) ---
# Per-faction intensification knowledge from the latest snapshot: entity → {cultivation, herding, …},
# each 0..1. Backs the faction page's knowledge rows, the knowledge screen's LAND and HERDS rows
# (through `faction_tracks`) and the policy-gate reasons (through `faction_knowledge()`).
var _intensification_knowledge: Dictionary = {}
## Per-faction practice rate on each ladder knowledge, off the SAME progress row: entity →
## `{knowledge_id: {practice_per_turn, practitioners}}` — how much last turn's practice credited
## (0..1 ledger units) and how many bands did it. What the knowledge screen's Pace line is made of.
var _intensification_practice: Dictionary = {}
## The player faction's own sedentarization entry (`{score, …}`) and discovered sites from the
## latest snapshot — RETAINED, not merely rendered, because the Band/City panel's faction page draws
## both in its KNOWLEDGE zone (issue #450) and must read the same answer this strip does.
##
## **THIS CLUSTER IS WHERE THE PLAYER-FACTION FILTER LIVES**, which is the whole reason the page reads
## them from here rather than off the snapshot itself: both wire fields are PER-FACTION arrays, and a
## second walk of them looking for `PLAYER_FACTION_ID` is a second chance to disagree about which
## faction is being reported. Stored as the raw entry / raw array, so what a reader gets is what the
## snapshot said.
var _sedentarization: Dictionary = {}
## The player faction's MOBILITY entry (`{score, skills_points, distance_points}`, issue #800) — the
## roaming counterpart to `_sedentarization`. Unlike that table, a DELTA omits the `mobility` key when it
## is unchanged, and `Main` only calls `update_mobility` when the key is present, so the last value
## persists across such deltas; a world change clears it.
var _mobility: Dictionary = {}
var _discovered_sites: Array = []
## The player faction's own POLICY row (`{faction, hospitality}`) from the campaign section's
## `faction_policies` (issue #512). Retained for the faction page's Hospitality toggle, which reads
## its state here and NOWHERE else — no optimistic copy on the page, so what the checkbox shows is what
## the sim last said. The wire already carries only the viewer's row; the player filter is applied
## anyway, for the same one-place reason as the two caches above. `{}` until a snapshot carries one.
var _faction_policy: Dictionary = {}

## WORLD BOUNDARY (`Main._reset_per_world_state` → `HudLayer.reset_world_state`): drop every top-bar
## cache that belongs to ONE world, then re-render each strip off the now-empty caches.
##
## THE RE-RENDER IS THE POINT, and `_intensification_knowledge` is why this method exists. A freshly
## generated world sends `intensification_knowledge: []`, and `_ingest_intensification` MERGES — an
## empty array writes nothing, so without this the strip kept showing the PREVIOUS game's
## `Herding ✔`.
##
## THE FACTION STOCKPILE IS NO LONGER RESET HERE, and no longer needs to be: it left this cluster with
## the Stockpiles card (issue #381), and the band dock's Trade row that replaced it holds no cached
## stock at all — it renders a per-turn rate straight off the band dict, which every snapshot restates.
##
## Sedentarization and demographics are rebuilt wholesale from each snapshot and so need no cache
## clearing, but they are re-rendered empty here too: they only update when their key is PRESENT, so
## a world change is the one moment stale values could otherwise persist unchallenged.
func reset_world_state() -> void:
	_intensification_knowledge.clear()
	_intensification_practice.clear()
	# The roster is a per-WORLD constant, so a delta never restates it — which means a new world's own
	# roster is the only thing that can replace it, and until that arrives the previous game's ladder
	# would otherwise still be on screen.
	_ladder_knowledge.clear()
	# …and the area order with it, for the identical reason: per WORLD, never restated by a delta, so
	# the previous game's headings would otherwise stand until the new world's own order arrived.
	_ladder_areas.clear()
	# …and the contact lessons, which name the previous world's peoples and must not outlive it.
	_contact_lessons.clear()
	# …and the route branch's catalog for the identical reason: it is a per-WORLD constant, so a delta
	# never restates it, and a road ladder opened before the new world's own catalog lands would draw
	# the previous game's rungs.
	_route_rungs.clear()
	# …and the deposit branches' catalog with it, for the identical reason: it is per WORLD, a delta
	# never restates it, and a ladder opened before the new world's own catalog lands would draw the
	# previous game's rungs.
	_deposit_rungs.clear()
	# …and the unified catalog both of them are views of, for the same reason.
	_ladder_rungs.clear()
	_ladder_branches.clear()
	update_intensification([])
	update_discoveries([])
	update_sedentarization([])
	update_mobility([])
	update_faction_policies([])

## INGEST the player faction's Sedentarization entry. **It renders nothing** — this was a compact
## top-bar text meter until the top-right block was retired (issue #450), and the faction page's
## KNOWLEDGE zone draws it now, off the cache below.
##
## The top bar's own `score < 1.0` hide rule went with the label, deliberately: that was a
## presentation choice for a one-line strip, and `faction_sedentarization()` hands the raw entry over
## so the caller decides what an unsettled faction reads as.
func update_sedentarization(sedentarization_variant: Variant) -> void:
	_sedentarization = {}
	if sedentarization_variant is Array:
		for entry in sedentarization_variant:
			if entry is Dictionary and int(entry.get("faction", -1)) == HudConst.PLAYER_FACTION_ID:
				_sedentarization = entry
				break

## INGEST the player faction's Mobility entry (issue #800). Renders nothing — the faction page's band
## zone draws the Settling block's `Mobility` row off `faction_mobility()`. Same player-faction filter as
## `update_sedentarization`, and for the same one-place reason.
func update_mobility(mobility_variant: Variant) -> void:
	_mobility = {}
	if mobility_variant is Array:
		for entry in mobility_variant:
			if entry is Dictionary and int(entry.get("faction", -1)) == HudConst.PLAYER_FACTION_ID:
				_mobility = entry
				break

## INGEST the player faction's POLICY row (Hospitality, issue #512). **It renders nothing** — the
## faction page's band zone draws the toggle off `faction_policy()`. Rebuilt wholesale like
## `update_sedentarization`: the campaign section whole-diffs this table, so its presence on a frame
## IS the current answer.
func update_faction_policies(policies_variant: Variant) -> void:
	_faction_policy = {}
	if policies_variant is Array:
		for entry in policies_variant:
			if entry is Dictionary and int(entry.get("faction", -1)) == HudConst.PLAYER_FACTION_ID:
				_faction_policy = entry
				break

## INGEST the player faction's discovered Wondrous Sites. **It renders nothing** — this was a
## `◈ Discoveries N` count plus a strip of one mark per distinct site KIND until the top-right block
## was retired (issue #450), and the faction page's KNOWLEDGE zone lists them now, off the cache below.
##
## **THE STRIP'S TWO NUMBERS SURVIVED THE MOVE, and that is the part worth carrying forward**: the
## count is INSTANCES found and the marks were KINDS, so three peaks read `3` behind one mark and the
## pair was regularly misread as disagreeing with itself. The zone states both in full — the head
## counts instances, the rows count kinds — which is what the strip had no room to do. `WonderSprites`
## / `DISCOVERIES_UNKNOWN_GLYPH` and the art-then-emoji-then-fallback precedence went with the strip;
## the zone is a column of text rows and resolves no art.
func update_discoveries(discovered_variant: Variant) -> void:
	var sites: Array = []
	if discovered_variant is Array:
		for entry in discovered_variant:
			if entry is Dictionary and int(entry.get("faction", -1)) == HudConst.PLAYER_FACTION_ID:
				var faction_sites: Variant = entry.get("sites", [])
				if faction_sites is Array:
					sites = faction_sites
				break
	_discovered_sites = sites

## INGEST the intensification tracks, which is now the whole of what this method does. **It renders
## nothing** — it was the `⚒ Your people know:` strip until the top-right block was retired (issue
## #450), and the faction page's KNOWLEDGE zone draws the tracks now, off `faction_tracks`. **And it
## announces nothing** — the one-shot unlock nudge it used to fire is retired
## (`docs/plan_knowledge_screen.md` §5); see `_ingest_intensification` below.
##
## The strip's own two display rules went with it: the `KNOWLEDGE_STRIP_TRACKS_PER_LINE` wrap (a
## content-sized top-bar block cannot autowrap, so a fifth track ran off the right edge) and the
## all-known cyan tint. The zone is one row per track and needs neither.
func update_intensification(intensification_variant: Variant) -> void:
	_ingest_intensification(intensification_variant)

## Capture the per-faction intensification tracks off the snapshot.
##
## **IT NO LONGER ANNOUNCES ANYTHING, AND THE PREVIOUS VALUE WENT WITH THE ANNOUNCEMENT.** This ingest
## carried the client's only "a track just completed" detector: it compared each track's prior value
## against the new one and posted a one-shot `"<Track> learned"` note to the event dock's System
## channel. The turn orb's freshly-learned row supersedes it (`docs/plan_knowledge_screen.md` §5) — a
## completion is announced there and nowhere else — and two surfaces reporting one event from two
## independently-derived diffs is exactly how they come to disagree about which turn it happened on.
##
## The surviving diff is `KnowledgePanelController`'s, which asks a DIFFERENT question: not
## fire-once-ever per faction+track, but *since the turn ticked*, over BOTH knowledge webs at once and
## off the roster the screen itself draws.
func _ingest_intensification(intensification_variant: Variant) -> void:
	if not (intensification_variant is Array):
		return
	for entry in intensification_variant:
		if not (entry is Dictionary):
			continue
		var row := entry as Dictionary
		var faction := int(row.get("faction", -1))
		if faction < 0:
			continue
		# ⛔ **EVERY TRACK COMES OFF THE ROW'S OWN LIST.** The wire publishes one reading per knowledge
		# the ladder declares — sparse in VALUE, never in MEMBERSHIP — so adding a knowledge to
		# `intensification_ladder.json` needs no edit here and no client-side table of track names.
		# This walked a hard-coded label table until the ladder's knowledges became a list.
		var current := {}
		var knowledges: Variant = row.get("knowledges", {})
		if knowledges is Dictionary:
			for track in (knowledges as Dictionary):
				current[String(track)] = float((knowledges as Dictionary)[track])
		_intensification_knowledge[faction] = current
		# …and the practice rate rides the same row, per knowledge (`HudKnowledgeVocab.PRACTICE_ROW_KEY`).
		_intensification_practice[faction] = row.get(HudKnowledgeVocab.PRACTICE_ROW_KEY, {})

## **INGEST THE LADDER'S KNOWLEDGE ROSTER** — the `ladder_knowledge` section, retained whole.
##
## A per-world constant, so `Main` dispatches it only when it CHANGED and a non-Array leaves the last
## value standing, matching every other catalogue setter in this HUD: absence means unchanged, never
## *"this world has no ladder"*.
##
## It renders nothing here. This cluster is the one place a per-world/per-faction knowledge fact is
## retained, and the knowledge screen reads its domain rows off this.
func update_ladder_knowledge(roster_variant: Variant) -> void:
	if not (roster_variant is Array):
		return
	_ladder_knowledge = roster_variant

## The roster as the wire sent it, BY REFERENCE (this HUD's accessor convention; every reader is
## read-only). `[]` before any snapshot has arrived.
func ladder_knowledge() -> Array:
	return _ladder_knowledge

## **INGEST THE SUBJECT AREAS' DISPLAY ORDER** — the `ladder_areas` section, retained whole.
##
## `update_ladder_knowledge`'s twin in every respect: a per-world constant, dispatched only when it
## CHANGED, and a non-Array leaves the last value standing — absence means unchanged, never *"this
## world has no areas"*. It renders nothing here; the knowledge screen reads its heading order off it.
func update_ladder_areas(areas_variant: Variant) -> void:
	if not (areas_variant is Array):
		return
	_ladder_areas = areas_variant

## The area order as the wire sent it, BY REFERENCE (this HUD's accessor convention; every reader is
## read-only). `[]` before any snapshot has arrived — and an EMPTY order still groups, it simply
## leaves the headings in the order their branches were first seen.
func ladder_areas() -> Array:
	return _ladder_areas

## **INGEST THE CONTACT LESSONS** — the `contact_lessons` section, retained whole. A non-Array leaves
## the last value standing: absence on a delta means unchanged. It renders nothing here; the knowledge
## screen joins it onto its nodes by knowledge id.
func update_contact_lessons(lessons_variant: Variant) -> void:
	if not (lessons_variant is Array):
		return
	_contact_lessons = lessons_variant

## The lessons as the wire sent them, BY REFERENCE (this HUD's accessor convention). `[]` before any
## snapshot carrying them has arrived.
func contact_lessons() -> Array:
	return _contact_lessons

## **WHAT THIS CLIENT CALLS ONE KNOWLEDGE** — the sim's own `display_name`, so no surface authors a
## second spelling of a discovery's name. `""` for a knowledge the roster does not carry, which is the
## answer a caller must be able to act on rather than a name it can print.
func knowledge_label(track: String) -> String:
	for entry_variant in _ladder_knowledge:
		if not (entry_variant is Dictionary):
			continue
		var entry: Dictionary = entry_variant
		if String(entry.get("knowledge_id", "")) == track:
			return String(entry.get("display_name", ""))
	return ""

## **EVERY LADDER KNOWLEDGE'S NAME, AS ONE LOOKUP** — `{knowledge_id: display_name}`.
##
## `knowledge_label` above answers for ONE id and is the right shape for a surface naming one craft;
## a GATE BUILDER walks a whole branch and would otherwise re-scan the roster per rung. It is a
## PARAMETER wherever it goes (`RungGates.route_gates` takes it), because the gate layer is stateless
## by invariant and must never reach for this cluster.
func knowledge_labels() -> Dictionary:
	var labels := {}
	for entry_variant in _ladder_knowledge:
		if not (entry_variant is Dictionary):
			continue
		var entry: Dictionary = entry_variant
		var id := String(entry.get("knowledge_id", "")).strip_edges()
		if id == "":
			continue
		labels[id] = String(entry.get("display_name", ""))
	return labels

## The `source_kind` a ladder row carries for the road branch and for the deposit branches.
const LADDER_SOURCE_KIND_ROAD := "road"
const LADDER_SOURCE_KIND_DEPOSIT := "deposit"
const LADDER_SOURCE_KIND_KEY := "source_kind"

## ⛔ **INGEST THE UNIFIED LADDER CATALOG** -- the `ladder_rungs` section (issue #175), retained whole,
## then SPLIT BY SOURCE KIND into the road and deposit views the surfaces read. Per WORLD, and a
## non-Array leaves the last value standing, this HUD's catalogue-setter convention.
##
## **A ROW OF AN UNKNOWN KIND IS KEPT, NOT DROPPED**: it lands in `ladder_rungs()` and in neither
## view, so a branch added to the config reaches the wire, the dict and this store with no client edit
## and simply has no surface yet.
func update_ladder_rungs(catalog_variant: Variant) -> void:
	if not (catalog_variant is Array):
		return
	_ladder_rungs = catalog_variant
	update_route_rungs(ladder_rungs_of_kind(LADDER_SOURCE_KIND_ROAD))
	update_deposit_rungs(ladder_rungs_of_kind(LADDER_SOURCE_KIND_DEPOSIT))

## The whole catalog as the wire sent it, BY REFERENCE.
func ladder_rungs() -> Array:
	return _ladder_rungs

## The catalog rows whose branch climbs one kind of source (`"patch"` | `"herd"` | `"road"` |
## `"deposit"` | `"tile"`), in the catalog's own order.
func ladder_rungs_of_kind(source_kind: String) -> Array:
	var rows: Array = []
	for row in _ladder_rungs:
		if row is Dictionary and String((row as Dictionary).get(LADDER_SOURCE_KIND_KEY, "")) == source_kind:
			rows.append(row)
	return rows

## Ingest the branch declarations (`ladder_branches`), retained whole; non-Array leaves the last value.
func update_ladder_branches(branches_variant: Variant) -> void:
	if not (branches_variant is Array):
		return
	_ladder_branches = branches_variant

func ladder_branches() -> Array:
	return _ladder_branches

## ⛔ **INGEST THE ROUTE RUNG CATALOG** — the road view of `ladder_rungs`, retained whole.
##
## **PER WORLD, NOT PER FACTION, and that is why it is a section of its own** — exactly
## `ladder_knowledge`'s shape and for its reason: it declares what the route branch HOLDS, which is
## true before any faction has built a step of it.
##
## A non-Array leaves the last value standing, this HUD's catalogue-setter convention: absence means
## unchanged, never *"this world has no route branch"*. It renders nothing here; the tile card's road
## ladder reads its rows back.
func update_route_rungs(catalog_variant: Variant) -> void:
	if not (catalog_variant is Array):
		return
	_route_rungs = catalog_variant

## The catalog as the wire sent it, BY REFERENCE (this HUD's accessor convention; every reader is
## read-only). `[]` before any snapshot has arrived, which every caller renders as *no ladder to
## show* rather than as a branch with nothing on it.
func route_rungs() -> Array:
	return _route_rungs

## ⛔ **INGEST THE DEPOSIT RUNG CATALOG** — the `deposit_rungs` section, retained whole, exactly as
## `update_route_rungs` retains its own. Per WORLD, and a non-Array leaves the last value standing:
## absence means unchanged, never *"this world has no deposit branches"*.
func update_deposit_rungs(catalog_variant: Variant) -> void:
	if not (catalog_variant is Array):
		return
	_deposit_rungs = catalog_variant

## The deposit catalog as the wire sent it, BY REFERENCE (this HUD's accessor convention; every
## reader is read-only). `[]` before any snapshot has arrived, which every caller renders as *no
## ladder to show* rather than as branches with nothing on them.
func deposit_rungs() -> Array:
	return _deposit_rungs

## A faction's progress (0..1) on one intensification track; 0 when the faction has not begun it
## (the snapshot row is sparse) or no snapshot has arrived yet. PUBLIC because the rung-gate reasons
## (`RungGates.forage_gates` / `hunt_gates`) read this cluster's knowledge back.
func faction_knowledge(faction: int, track: String) -> float:
	return float(faction_tracks(faction).get(track, 0.0))

## The WHOLE `{track: progress}` row for a faction — the value `faction_knowledge` reads one key out
## of, and the shape `RungGates` takes as its `knowledge` parameter. Public so a gate caller threads
## the row in ONCE instead of calling `faction_knowledge` per track (five tracks × two webs), and so
## the map's mark model can be derived against the same value the compose sheet gates on.
##
## Returned BY REFERENCE, matching this HUD's accessor convention. Every reader is read-only; the
## ingest in `_ingest_intensification` is the sole writer.
func faction_tracks(faction: int) -> Dictionary:
	return _intensification_knowledge.get(faction, {})

## A faction's `{knowledge_id: {practice_per_turn, practitioners}}`, the Pace line's inputs. BY REFERENCE,
## like `faction_tracks`; `{}` for a faction with no progress row.
func faction_practice(faction: int) -> Dictionary:
	return _intensification_practice.get(faction, {})

## The PLAYER faction's sedentarization entry (`{score, …}`) as the snapshot sent it, or `{}`
## when it has sent none. Public for the Band/City panel's faction page, whose KNOWLEDGE zone draws
## the same figure this strip does — see `_sedentarization` for why the read belongs here and not on
## the snapshot. Returned BY REFERENCE, this HUD's accessor convention; every reader is read-only.
##
## **NOT gated on the strip's own `score < 1.0` hide rule.** That threshold is a TOP-BAR presentation
## choice — a nearly-zero score is noise on a one-line strip — and a zone with a heading has a
## different answer available to it. The caller decides what an unsettled faction reads as.
func faction_sedentarization() -> Dictionary:
	return _sedentarization

## The PLAYER faction's mobility entry (`{score, skills_points, distance_points}`) as the snapshot sent
## it, or `{}` when it has sent none. Returned BY REFERENCE; every reader is read-only.
func faction_mobility() -> Dictionary:
	return _mobility

## The PLAYER faction's policy row (`{faction, hospitality}`) as the snapshot sent it, or `{}` when it
## has sent none — in which case the faction page renders no toggle rather than guessing a default.
## Returned BY REFERENCE, this HUD's accessor convention; every reader is read-only.
func faction_policy() -> Dictionary:
	return _faction_policy

## The PLAYER faction's discovered Wondrous Sites as the snapshot sent them (`[]` when none). Public
## for the same reason and with the same reference semantics as `faction_sedentarization`.
func faction_discovered_sites() -> Array:
	return _discovered_sites
