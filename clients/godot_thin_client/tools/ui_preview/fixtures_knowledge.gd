extends RefCounted

## THE LADDER'S KNOWLEDGE ROSTER AND ITS PROGRESS ROW, in the shapes the wire carries them
## (`snapshot_ladder_knowledge` / `snapshot_intensification_knowledge`, decoded by
## `native/src/dict/subsistence.rs`). Shared by every harness that needs a knowledge screen or names a
## discovery: `ui_preview`'s `knowledge_panel` / `turn_orb` / `herd_graze_pen` chapters and
## `band_panel_preview`.
##
## ⛔ **THE ROSTER IS THE DECLARATION NOW, AND THAT IS WHY IT IS A FIXTURE AT ALL.** The client used to
## hold the ladder's node list itself (`HudKnowledgeVocab.LADDER_DOMAINS`), so a harness needed no
## roster — it only ever pushed progress. The domain ROWS are built from the wire now: which row a
## knowledge is in (the branch of the rung that TEACHES it), where along that row (that rung's order)
## and whether it is a step or a capability (whether any rung's `unlock_knowledge` names it) all come
## off `intensification_ladder.json` sim-side — as does the SUBJECT AREA the branch's rows are
## gathered under, off that config's `branches` table. **So a harness that pushes no roster renders no ladder
## rows at all**, which is the honest consequence of the panel building itself.
##
## ⛔ **IT IS A TRANSCRIPTION OF THE SHIPPED LADDER, and it is deliberately not derived here.** A
## fixture that recomputed the roster would pass against a producer that had stopped producing one.
## The claim that this transcription MATCHES the config is the sim's
## (`core_sim/src/snapshot/mod.rs::the_published_roster_places_every_knowledge_the_ladder_teaches`);
## what this file is for is proving the CLIENT renders whatever roster arrives.

## The wire keys, spelled once. A typo in one of these is a silent empty row.
const KEY_ID := "knowledge_id"
const KEY_DISPLAY := "display_name"
const KEY_BRANCH := "branch"
const KEY_ORDER := "order"
const KEY_IS_STEP := "is_step"
## …and the SUBJECT AREA of the branch that teaches it, one level above `KEY_BRANCH`.
const KEY_AREA := "area"

## The branch tokens the sim publishes — `RungBranch::as_str`. The first three are also
## `HudKnowledgeVocab.DOMAIN_KEY_LAND` / `_HERDS` / `_ROUTES`; the last two have no client constant
## at all and take `domain_label`'s capitalized fallback, which is the roster driving the panel.
const BRANCH_PLANT := "plant"
const BRANCH_ANIMAL := "animal"
const BRANCH_ROUTE := "route"
const BRANCH_FORESTRY := "forestry"
const BRANCH_EXTRACTION := "extraction"

## The subject-area tokens the shipped `intensification_ladder.json` `branches` table names, and
## `HudKnowledgeVocab.AREA_LABELS`' first three keys. **A transcription, like everything else here.**
const AREA_FOOD := "food"
const AREA_MAKING := "making"
const AREA_WORKS := "works"
const AREA_REACH := "reach"
## The standalone roaming branch (#799): three non-step knowledges under `reach`, no rung chain.
const BRANCH_ROAM := "roam"
const KNOWLEDGE_HERD_LORE := "herd_lore"
const KNOWLEDGE_TRAVOIS := "travois"
const KNOWLEDGE_DRIVES := "drives"
## The standalone stores row (#707/#708): one step knowledge under `food`, taught by rot. Like `roam`
## it is a wire token with no rung; it has no `DOMAIN_BRANCH_LABELS` entry and reads "Stores" off the
## capitalized fallback.
const BRANCH_STORES := "stores"
const KNOWLEDGE_STORAGE := "storage"
## The standalone far-kin row (docs/plan_far_kin.md): a step knowledge under `lore`, branch `rites`, order 2.
const BRANCH_RITES := "rites"
const KNOWLEDGE_MESSENGERS := "messengers"
const BRANCH_RECORDS := "records"
const KNOWLEDGE_WRITING := "writing"
const KNOWLEDGE_RITUAL := "ritual"
## Granaries is taught by the storage pit, a rung of the `food_stores` branch (area `food`).
const BRANCH_FOOD_STORES := "food_stores"
const KNOWLEDGE_GRANARIES := "granaries"
const AREA_LORE := "lore"

## **THE DISPLAY ORDER THE SIM PUBLISHES** — the config's `areas` list verbatim
## (`SubsistenceSection.ladderAreas`), including the three areas no branch teaches under yet. Those
## three are the point of transcribing the whole list rather than the reachable part of it: an area
## with no domains is never drawn, so a producer that published every area would look identical to
## one that published the right ones unless the fixture carries the empty ones too.
static func ladder_areas() -> Array:
	return [AREA_FOOD, AREA_MAKING, AREA_WORKS, "reach", "lore", "war"]

## The knowledge ids the shipped ladder teaches.
const KNOWLEDGE_CULTIVATION := "cultivation"
const KNOWLEDGE_SEED_SELECTION := "seed_selection"
const KNOWLEDGE_HERDING := "herding"
const KNOWLEDGE_PENNING := "penning"
const KNOWLEDGE_SELECTIVE_BREEDING := "selective_breeding"
const KNOWLEDGE_ROADBUILDING := "roadbuilding"
const KNOWLEDGE_PAVING := "paving"
const KNOWLEDGE_WOODCRAFT := "woodcraft"
const KNOWLEDGE_CONSERVATIONISM := "conservationism"
const KNOWLEDGE_QUARRYING := "quarrying"
## The rung keys the deposit and tile fixtures stand on.
const BRANCH_BELIEF := "belief"
const RUNG_DEADFALL := "forestry:deadfall"
const RUNG_FELLING := "forestry:felling"
const RUNG_COPPICE := "forestry:coppice"
const RUNG_GATHERING := "extraction:gathering"
const RUNG_QUARRY := "extraction:quarry"
const RUNG_GATHERING_GROUND := "belief:gathering_ground"
const RUNG_MONUMENT := "belief:monument"

## **THE ROSTER THE SIM PUBLISHES FOR THE SHIPPED LADDER**, in the rungs' own declaration order.
##
## Read it as: *this knowledge is taught by the rung at `order` on `branch`, and `is_step` says
## whether any rung waits on it.* `selective_breeding` is the shipped `false` — the Ranch tier teaches it and no
## rung is gated by it, which is what puts it under the Herds chain rather than in it.
##
## **`roadbuilding` and `paving` are the proof of the whole arrangement**: they are taught by
## `route:trail` and `route:dirt_road`, they went onto the wire with the ladder's other eight, and the
## panel grows a **Roads** row for them without a line of client code naming either.
##
## ⛔ **ALL TEN, ACROSS ALL FIVE BRANCHES — a transcription missing a branch is the defect, not a
## smaller fixture.** This carried `plant` / `animal` / `route` alone for one slice, so the claims
## built on it described a four-domain screen that no server publishes: the shipped ladder teaches
## **six** domains, `forestry` and `extraction` both sitting under **Making** beside the craft fan.
## A short transcription passes against a producer that has stopped producing the rest, which is the
## one thing this file exists not to do.
## The roster plus the far-kin standalone row, for the one frame that shows it. Kept OUT of
## `ladder_roster` so the area / fold / size assertions that count that roster stay on the shipped
## five-branch shape.
static func ladder_roster_with_messengers() -> Array:
	var roster := ladder_roster()
	roster.append(_row(KNOWLEDGE_MESSENGERS, "Messengers", BRANCH_RITES, 2, true, AREA_LORE))
	return roster

## The roster plus the standalone writing row (#712), branch `records`, area `lore`.
static func ladder_roster_with_writing() -> Array:
	var roster := ladder_roster()
	roster.append(_row(KNOWLEDGE_WRITING, "Writing", BRANCH_RECORDS, 1, false, AREA_LORE))
	return roster

## EVERY knowledge the shipped ladder teaches that has a reading: the shipped roster plus the standalone
## rows and `granaries`, so the help-text and no-breathe assertions walk the whole screen.
static func ladder_roster_complete() -> Array:
	var roster := ladder_roster_with_writing()
	roster.append(_row(KNOWLEDGE_MESSENGERS, "Messengers", BRANCH_RITES, 2, true, AREA_LORE))
	roster.append(_row(KNOWLEDGE_RITUAL, "Ritual", BRANCH_RITES, 1, true, AREA_LORE))
	roster.append(_row(KNOWLEDGE_GRANARIES, "Granaries", BRANCH_FOOD_STORES, 2, true, AREA_FOOD))
	return roster

static func ladder_roster() -> Array:
	return [
		_row(KNOWLEDGE_CULTIVATION, "Cultivation", BRANCH_PLANT, 1, true, AREA_FOOD),
		_row(KNOWLEDGE_SEED_SELECTION, "Seed Selection", BRANCH_PLANT, 2, true, AREA_FOOD),
		_row(KNOWLEDGE_HERDING, "Herding", BRANCH_ANIMAL, 1, true, AREA_FOOD),
		_row(KNOWLEDGE_PENNING, "Penning", BRANCH_ANIMAL, 2, true, AREA_FOOD),
		_row("worked_land", "Worked Land", BRANCH_PLANT, 3, false, AREA_FOOD),
		_row(KNOWLEDGE_SELECTIVE_BREEDING, "Selective Breeding", BRANCH_ANIMAL, 2, false, AREA_FOOD),
		_row(KNOWLEDGE_ROADBUILDING, "Roadbuilding", BRANCH_ROUTE, 2, true, AREA_WORKS),
		_row(KNOWLEDGE_PAVING, "Paving", BRANCH_ROUTE, 3, true, AREA_WORKS),
		_row(KNOWLEDGE_WOODCRAFT, "Woodcraft", BRANCH_FORESTRY, 1, true, AREA_MAKING),
		_row(KNOWLEDGE_CONSERVATIONISM, "Conservationism", BRANCH_FORESTRY, 2, true, AREA_MAKING),
		_row(KNOWLEDGE_QUARRYING, "Quarrying", BRANCH_EXTRACTION, 1, true, AREA_MAKING),
		_row(KNOWLEDGE_HERD_LORE, "Herd Lore", BRANCH_ROAM, 1, false, AREA_REACH),
		_row(KNOWLEDGE_TRAVOIS, "Travois", BRANCH_ROAM, 2, false, AREA_REACH),
		_row(KNOWLEDGE_DRIVES, "Drives", BRANCH_ROAM, 3, false, AREA_REACH),
		_row(KNOWLEDGE_STORAGE, "Storage", BRANCH_STORES, 1, true, AREA_FOOD),
	]

## **THE LADDER CATALOG's verb-bearing rows for the shipped branches** (`ladder_rungs`, issue #175):
## what the client reads to learn WHICH verb a knowledge unlocks and WHICH kind of source it is raised
## on. The four route rungs are all here, floor included, because `catalog_rung_at_or_above` orders a
## road's standing rung against the verb's rung off these rows. A transcription for the same reason
## the roster is: a fixture that derived it would pass against a client reading nothing.
static func ladder_rungs() -> Array:
	return [
		_rung("plant:tended", BRANCH_PLANT, 1, "cultivate", KNOWLEDGE_CULTIVATION, "patch"),
		_rung("plant:farm", BRANCH_PLANT, 2, "sow", KNOWLEDGE_SEED_SELECTION, "patch"),
		_rung("animal:pastoral", BRANCH_ANIMAL, 1, "tame", KNOWLEDGE_HERDING, "herd"),
		_rung("animal:pen", BRANCH_ANIMAL, 2, "corral", KNOWLEDGE_PENNING, "herd"),
		_rung("route:path", BRANCH_ROUTE, 0, "", "", "road"),
		_rung("route:trail", BRANCH_ROUTE, 1, "", "", "road"),
		_rung("route:dirt_road", BRANCH_ROUTE, 2, "grade", KNOWLEDGE_ROADBUILDING, "road"),
		_rung("route:paved_road", BRANCH_ROUTE, 3, "pave", KNOWLEDGE_PAVING, "road"),
		# The deposit branches (felling and quarrying) and the tile branches (monument), keyed
		# `branch:rung` as the shipped catalog keys them. `camp_stores` is a BAND branch, which is not a
		# countable web, so it sits ahead of the storage pit exactly as it does in the shipped catalog.
		_rung(RUNG_DEADFALL, BRANCH_FORESTRY, 1, "", "", "deposit"),
		_rung(RUNG_FELLING, BRANCH_FORESTRY, 2, "fell", KNOWLEDGE_WOODCRAFT, "deposit"),
		_rung(RUNG_COPPICE, BRANCH_FORESTRY, 3, "coppice", KNOWLEDGE_CONSERVATIONISM, "deposit"),
		_rung(RUNG_GATHERING, BRANCH_EXTRACTION, 1, "", "", "deposit"),
		_rung(RUNG_QUARRY, BRANCH_EXTRACTION, 2, "quarry", KNOWLEDGE_QUARRYING, "deposit"),
		_rung("camp_stores:drying_rack", "camp_stores", 2, "rack", KNOWLEDGE_STORAGE, "band"),
		_rung("food_stores:storage_pit", "food_stores", 2, "dig", KNOWLEDGE_STORAGE, "tile"),
		_rung("food_stores:granary", "food_stores", 3, "store", KNOWLEDGE_GRANARIES, "tile"),
		_rung(RUNG_GATHERING_GROUND, BRANCH_BELIEF, 1, "", "", "tile"),
		_rung(RUNG_MONUMENT, BRANCH_BELIEF, 2, "raise", KNOWLEDGE_RITUAL, "tile"),
	]

static func _rung(key: String, branch: String, order: int, verb: String, unlock: String,
		source_kind: String) -> Dictionary:
	return {"rung_key": key, "branch": branch, "order": order, "verb": verb,
		"unlock_knowledge": unlock, "source_kind": source_kind}

# ---- the two DEGENERATE rosters, one per FALLBACK ----------------------------------------------
# `docs/plan_knowledge_rows.md` §5. Both states are reachable by an incomplete config edit and both
# have to DRAW: a knowledge that vanishes because a config edit was half-finished is the worst
# failure this screen has, and it is one it has actually shipped.

## **FALLBACK 1: A BRANCH WHOSE DESCRIPTOR NAMES NO AREA.** Its `area` is the wire's own `""`, which
## is what a branch missing from the config's `branches` table publishes.
const BRANCH_UNPLACED := "salvage"
const KNOWLEDGE_UNPLACED := "scavenging"
## **FALLBACK 2: AN AREA THE CLIENT HAS NO WORD FOR.** `husbandry` is a plausible future area token
## and is deliberately absent from `HudKnowledgeVocab.AREA_LABELS`, so the heading falls back to the
## capitalized wire token exactly as an unlisted BRANCH's row name does.
const BRANCH_UNLABELLED := "dairying"
const KNOWLEDGE_UNLABELLED := "milking"
const AREA_UNLABELLED := "husbandry"

## The shipped roster plus one row per fallback — so both draw BESIDE the ordinary headings rather
## than alone, which is what makes "they still draw" a claim about placement and not just presence.
static func ladder_roster_with_fallbacks() -> Array:
	var roster := ladder_roster()
	roster.append(_row(KNOWLEDGE_UNPLACED, "Scavenging", BRANCH_UNPLACED, 1, true, ""))
	roster.append(_row(KNOWLEDGE_UNLABELLED, "Milking", BRANCH_UNLABELLED, 1, true, AREA_UNLABELLED))
	return roster

## The same roster with one knowledge taken out — **the falsification handle for "a knowledge added to
## the config appears with no client edit"**, run in the other direction because a removal is the half
## that can be proved without editing a config file. Nothing in the client names the dropped
## knowledge, so if the panel still draws it, it is drawing from something other than the roster.
static func ladder_roster_without(knowledge: String) -> Array:
	var kept: Array = []
	for row_variant in ladder_roster():
		var row: Dictionary = row_variant
		if String(row[KEY_ID]) != knowledge:
			kept.append(row)
	return kept

## Every knowledge id the roster carries, in its order — what a harness walks when it wants "the whole
## ladder" and must not restate the list.
static func ladder_track_ids(roster: Array = []) -> Array[String]:
	var ids: Array[String] = []
	for row_variant in (roster if not roster.is_empty() else ladder_roster()):
		ids.append(String((row_variant as Dictionary)[KEY_ID]))
	return ids

## What this client calls one knowledge — the roster's own `display_name`, which the sim resolves. A
## harness asserting on a discovery's NAME reads it from here rather than from a table of its own, for
## the reason the client does: one spelling.
static func label_for(knowledge: String) -> String:
	for row_variant in ladder_roster():
		var row: Dictionary = row_variant
		if String(row[KEY_ID]) == knowledge:
			return String(row[KEY_DISPLAY])
	return ""

## **ONE FACTION'S PROGRESS ROW, in the wire's own shape** — a per-faction record whose knowledges ride
## as a `{knowledge_id: 0..1}` map. It is SPARSE IN VALUE and never in membership on the real wire; a
## fixture may pass a partial map, and an absent knowledge reads `0.0`, which is exactly what an
## untouched track does.
static func progress_row(faction: int, tracks: Dictionary, practice: Dictionary = {}) -> Dictionary:
	var knowledges := {}
	for track in tracks:
		knowledges[String(track)] = float(tracks[track])
	var row := {"faction": faction, "knowledges": knowledges}
	if not practice.is_empty():
		row[HudKnowledgeVocab.PRACTICE_ROW_KEY] = practice
	return row

## One knowledge's practice entry: the learning rate a turn and the bands doing the work now.
static func practice_entry(per_turn: float, practitioners: int) -> Dictionary:
	return {
		HudKnowledgeVocab.PRACTICE_PER_TURN_KEY: per_turn,
		HudKnowledgeVocab.PRACTITIONERS_KEY: practitioners,
	}

## Every track on the roster at one value — the "knows everything" / "knows nothing" fixture, taken
## over the roster rather than over a list here so it grows with the ladder.
static func tracks_all_at(progress: float, roster: Array = []) -> Dictionary:
	var tracks := {}
	for track in ladder_track_ids(roster):
		tracks[track] = progress
	return tracks

static func _row(id: String, display: String, branch: String, order: int, is_step: bool,
		area: String) -> Dictionary:
	return {
		KEY_ID: id,
		KEY_DISPLAY: display,
		KEY_BRANCH: branch,
		KEY_ORDER: order,
		KEY_IS_STEP: is_step,
		KEY_AREA: area,
	}

# ---- the unit sizes (`army_learning`, issue #986) -----------------------------------------------

## The decimal ladder's words, in level order (`learned_level` indexes this).
const DECIMAL_LADDER := ["Squad", "Ten", "Hundred", "Thousand"]
## A modern people's 8-word ladder: the longest one a chain has to hold.
const MODERN_LADDER := ["Fireteam", "Squad", "Section", "Platoon", "Company", "Battalion", "Regiment",
	"Brigade"]
const BATTLES_PER_SIZE := 3

## One `army_learning` dictionary in the native decoder's shape.
static func army_learning(ladder: Array, learned_level: int, battles_to_next: int, cap_tribe: int,
		cap_city: int) -> Dictionary:
	var top := learned_level >= ladder.size() - 1
	return {
		"learned_level": learned_level,
		"learned_word": String(ladder[learned_level]),
		"next_word": "" if top else String(ladder[learned_level + 1]),
		"battles_fought": learned_level * BATTLES_PER_SIZE + (BATTLES_PER_SIZE - battles_to_next),
		"battles_to_next": 0 if top else battles_to_next,
		"battles_per_size": BATTLES_PER_SIZE,
		"guard_cap_tribe": cap_tribe,
		"guard_cap_city": cap_city,
		"ladder": ladder.duplicate(),
		"intel_weapons_tiles": 2,
		"intel_wounded_tiles": 1,
		"readiness_fresh_at": 0.8,
		"readiness_worn_at": 0.5,
		"near_breaking_morale": 0.5,
	}

## Decimal ladder, `Squad` and `Ten` known, `Hundred` one battle in (2 to go of 3).
static func decimal_army_learning(learned_level: int = 1, battles_to_next: int = 2) -> Dictionary:
	return army_learning(DECIMAL_LADDER, learned_level, battles_to_next, 1, 2)

## Modern ladder, nothing learned beyond the smallest size.
static func modern_army_learning() -> Dictionary:
	return army_learning(MODERN_LADDER, 0, BATTLES_PER_SIZE, 3, 5)
