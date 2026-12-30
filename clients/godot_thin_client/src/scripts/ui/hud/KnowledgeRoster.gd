class_name KnowledgeRoster

## **WHAT THE FACTION KNOWS, AS ONE LIST OF NODES** — the knowledge screen's whole derivation
## (`docs/plan_knowledge_screen.md` §2), split out of `KnowledgePanel` so every claim it makes can be
## asserted without rendering anything.
##
## **THAT SPLIT IS THE POINT OF THE FILE.** The pill counts, the greyed `0.0` track, the derived
## *"nothing is using it"* verdict and the launcher's pip all render as perfectly plausible PICTURES
## whatever they say — a screenshot cannot tell a correct `2 unspent` from a wrong one. So the numbers
## are produced HERE, by pure `static` functions over dictionaries, and the harness asks this module
## rather than reading a Label back.
##
## ALL-`static`, NO STATE — the `RungGates` / `SourceForecast` shape.
##
## ---
##
## ## The three node states, and why the third is drawn
##
## `known` · `learning` (0..1) · `not begun`. **A track at `0.0` is SHOWN, GREYED.** The faction
## page's old knowledge block skipped those (`if progress <= 0.0: continue`), and that skip is what
## made the ladder invisible to a new player: a faction that had learned nothing rendered an EMPTY
## zone, so nothing on screen said there was anything to learn. Removing it is half the value of the
## arc, which is why `build_domains` walks the ROSTER rather than the wire's sparse row.
##
## ## "Unspent" is DERIVED, is never persisted, and does not mean "never used"
##
## Nothing in the sim or the client records that a verb was ever exercised, and a persisted latch
## would make a claim that cannot survive a reinstall. So the question asked is the one the shipped
## fields can actually answer — **is anything using this RIGHT NOW** — and the label follows the
## meaning (*"ready to use"*, never *"never used"*).
##
## Arguably it is the better signal anyway: it comes BACK if the player abandons the thing, where a
## latch would go quiet forever after one use.
##
## - **A ladder knowledge** is in use when at least one of the faction's own sources STANDS ON the
##   step it unlocked — `SourceForecast.improvement_is_done`, i.e. the source's `current_rung` at or
##   above that step. At-or-**above** is deliberate: a Field is standing above Tended, and a faction
##   with a field is certainly using its Cultivation.
## - **A craft knowledge** is in use when the faction holds, or is making, something that is made of
##   it — see `craft_is_in_use`.
## - **A knowledge that unlocks nothing cannot be unspent at all.** A capability changes what a source
##   may do rather than unlocking a step, so there is no source that could stand on it, and calling
##   it "unused" would be a sentence about nothing. **That is READ OFF THE ROSTER's `is_step`, not off
##   a declared set here** — the ladder already knows whether any rung waits on a knowledge.
##
## ## Which sources count as the faction's — and why the two webs answer differently
##
## **This is forced by the wire, not chosen.** A forage patch carries `owner` / `has_owner`, so an
## ownership scan of every patch is attributable — the same test `AttentionController`'s under-kept
## rung producer makes. **A herd carries no owner field client-side at all**, so the only way to say
## "ours" is through a band's own hunt assignments, which is exactly why
## `_starving_pen_attention` and `_under_kept_herd_attention` walk assignments instead of
## `world_herds()`. The caller resolves both (`KnowledgePanelController`) and hands the two arrays in.
##
## The consequence worth knowing: a PEN whose keepers were all reassigned drops out of the animal
## scan, so Penning can read unspent while the fence still stands. That is the present-tense reading
## doing its job — nobody is working it — and it is the same blindness every other herd-scoped
## producer in this HUD has.

## The improvement verb each knowledge track gates, read off the LADDER CATALOG (issue #175): the
## first verb-bearing `ladder_rungs` row whose `unlock_knowledge` is `track`. The catalog is what the
## sim gates the rung on, so "using it" here and "allowed" there are one answer by construction, and a
## branch added to the config reaches this screen with no client table to extend.
##
## `IMPROVEMENT_NONE` for a track no verb-bearing rung waits on.
static func unlock_for_track(track: String, catalog: Array) -> String:
	var row := _rung_row_unlocked_by(track, catalog)
	return String(HudRouteVocab.catalog_verb(row)) if not row.is_empty() \
		else SourceForecast.IMPROVEMENT_NONE

static func _rung_row_unlocked_by(track: String, catalog: Array) -> Dictionary:
	for row_variant in catalog:
		if not (row_variant is Dictionary):
			continue
		var row: Dictionary = row_variant
		if HudRouteVocab.catalog_unlock_knowledge(row) == track \
				and HudRouteVocab.catalog_verb(row) != HudRouteVocab.RUNG_CATALOG_NONE:
			return row
	return {}

## The catalog row carrying one verb, `{}` when none does.
static func _rung_row_of_verb(verb: String, catalog: Array) -> Dictionary:
	for row_variant in catalog:
		if row_variant is Dictionary and HudRouteVocab.catalog_verb(row_variant as Dictionary) == verb:
			return row_variant
	return {}

## Whether a verb's source kind is one this screen can COUNT in-use sources for: a patch, a herd or a
## road. Deposit and tile kinds have no pool in the model, so a knowledge gating only those reads as
## untestable rather than as *nothing is using it*.
static func _kind_is_countable(kind: String) -> bool:
	return kind == HudRouteVocab.SOURCE_KIND_PATCH or kind == HudRouteVocab.SOURCE_KIND_HERD \
		or kind == HudRouteVocab.SOURCE_KIND_ROAD or kind == HudRouteVocab.SOURCE_KIND_DEPOSIT \
		or kind == HudRouteVocab.SOURCE_KIND_TILE

## **THE WHOLE ROSTER: every domain that has nodes, each holding its nodes in order.**
##
## ⛔ **THE LADDER ROWS ARE BUILT FROM THE WIRE, NOT FROM A DECLARED LIST.** The sim publishes one
## `ladder_knowledge` row per knowledge the ladder teaches, carrying the BRANCH of the rung that
## teaches it (which row), that rung's ORDER (where along the row) and whether any rung's
## `unlock_knowledge` names it (step, or capability hanging off the bottom). All three are derived
## from `intensification_ladder.json` sim-side, so **a knowledge added to that config appears here
## with no client edit** — which is exactly what the retired hard-coded `LADDER_DOMAINS` could not do,
## and why the route branch's Roadbuilding and Paving had nowhere to show.
##
## `model` is one dictionary rather than ten parameters because every field is needed to answer any
## node's `unspent`, and a caller that could pass some of them would produce a roster whose verdicts
## were silently derived from an empty world. See `MODEL_*` for the keys.
static func build_domains(model: Dictionary) -> Array[Dictionary]:
	var domains: Array[Dictionary] = []
	# **ROW ORDER IS THE ROSTER'S OWN**, i.e. the ladder config's rung order — first branch to
	# teach anything is the first row. Declaring an order here would be one more thing to edit when
	# a branch is added, which is the whole defect this replaced.
	var branch_order: Array[StringName] = []
	var by_branch := {}
	for entry_variant in model.get(MODEL_LADDER_ROSTER, []):
		if not (entry_variant is Dictionary):
			continue
		var entry: Dictionary = entry_variant
		var branch := StringName(String(entry.get(HudKnowledgeVocab.ROSTER_BRANCH, "")))
		if String(branch) == "":
			continue
		if not by_branch.has(branch):
			by_branch[branch] = []
			branch_order.append(branch)
		(by_branch[branch] as Array).append(entry)
	for branch in branch_order:
		var rows: Array = by_branch[branch]
		# **WITHIN A ROW, THE ORDER IS THE TEACHING RUNG'S**, bottom step first, so a row read left to
		# right reads as a progression. A CAPABILITY sorts after every step at the same rung.
		rows.sort_custom(_before_on_the_ladder)
		var nodes: Array[Dictionary] = []
		for row_variant in rows:
			nodes.append(_ladder_node(row_variant as Dictionary, branch, model))
		# **NEVER DRAW AN EMPTY DOMAIN ROW** — a row appears the turn its first branch does, and
		# an empty one teaches the player that a whole area of the game is closed to them when in
		# truth it does not exist yet. A branch reaches `branch_order` only by having a row, so this
		# cannot happen today; it is stated because the guard is the rule.
		if nodes.is_empty():
			continue
		# **A BRANCH WITH NO STEP IN IT HAS NO CHAIN TO DRAW** — the roaming skills (`roam`) are
		# standalone knowledges no rung waits on, so a rail between them would claim an order they
		# do not have. Same rule as the craft row: no steps, a FAN.
		var has_step := false
		for row_variant in rows:
			if bool((row_variant as Dictionary).get(HudKnowledgeVocab.ROSTER_IS_STEP, false)):
				has_step = true
				break
		domains.append({
			HudKnowledgeVocab.DOMAIN_KEY: branch,
			HudKnowledgeVocab.DOMAIN_LABEL: HudKnowledgeVocab.domain_label(branch),
			HudKnowledgeVocab.DOMAIN_SHAPE: HudKnowledgeVocab.DOMAIN_SHAPE_LADDER if has_step \
				else HudKnowledgeVocab.DOMAIN_SHAPE_FAN,
			# **THE AREA IS READ OFF THE ROW, NEVER OFF A TABLE HERE.** Every row of one branch carries
			# the same area — it is a property of the BRANCH, published per row because the roster has
			# no branch table of its own — so the first row answers for all of them. A row whose
			# descriptor named no area answers `AREA_KEY_NONE`, which still groups and still draws.
			HudKnowledgeVocab.DOMAIN_AREA: _area_of(rows.front() as Dictionary),
			HudKnowledgeVocab.DOMAIN_NODES: nodes,
		})
	var crafts: Array[Dictionary] = []
	for track_variant in model.get(MODEL_CRAFT_KNOWLEDGE, []):
		if track_variant is Dictionary:
			crafts.append(_craft_node(track_variant as Dictionary, model))
	if not crafts.is_empty():
		domains.append({
			HudKnowledgeVocab.DOMAIN_KEY: HudKnowledgeVocab.DOMAIN_KEY_CRAFT,
			HudKnowledgeVocab.DOMAIN_LABEL: HudKnowledgeVocab.DOMAIN_CRAFT_LABEL,
			HudKnowledgeVocab.DOMAIN_SHAPE: HudKnowledgeVocab.DOMAIN_SHAPE_FAN,
			# **A DOMAIN WHOSE AREA THE CLIENT NAMES** (unit sizes is the other), because the craft fan is not a ladder
			# branch: no row of the config's `branches` table describes it, so there is nothing on the
			# wire to read. See `HudKnowledgeVocab.CRAFT_FAN_AREA` for why one constant for one
			# client-built domain is not the branch→area table that would be the old bug.
			HudKnowledgeVocab.DOMAIN_AREA: HudKnowledgeVocab.CRAFT_FAN_AREA,
			HudKnowledgeVocab.DOMAIN_NODES: crafts,
		})
	var sizes := unit_size_nodes(model)
	if not sizes.is_empty():
		# **THE SECOND CLIENT-BUILT DOMAIN** (`HudKnowledgeVocab.UNIT_SIZES_AREA`): a chain, bottom
		# size first, because each size is learned after the one below it.
		domains.append({
			HudKnowledgeVocab.DOMAIN_KEY: HudKnowledgeVocab.DOMAIN_KEY_UNIT_SIZES,
			HudKnowledgeVocab.DOMAIN_LABEL: HudKnowledgeVocab.DOMAIN_UNIT_SIZES_LABEL,
			HudKnowledgeVocab.DOMAIN_SHAPE: HudKnowledgeVocab.DOMAIN_SHAPE_LADDER,
			HudKnowledgeVocab.DOMAIN_AREA: HudKnowledgeVocab.UNIT_SIZES_AREA,
			HudKnowledgeVocab.DOMAIN_NODES: sizes,
		})
	return domains

## **THE UNIT SIZES, one node per word of the people's OWN ladder** (`army_learning.ladder`, index =
## level). No word is typed here: a modern-ladder people reads `Platoon` where a decimal one reads
## `Ten`. Empty (no domain, never an empty row) when the section is absent or carries no ladder.
##
## A size is learned by fighting, so it is never unspent-testable and nothing "stands on" it.
static func unit_size_nodes(model: Dictionary) -> Array[Dictionary]:
	var nodes: Array[Dictionary] = []
	var learning_variant: Variant = model.get(MODEL_ARMY_LEARNING, {})
	if not (learning_variant is Dictionary):
		return nodes
	var learning: Dictionary = learning_variant
	var ladder: Array = learning.get("ladder", [])
	if ladder.is_empty():
		return nodes
	var learned_level := int(learning.get("learned_level", 0))
	var next_word := String(learning.get("next_word", ""))
	var per_size := int(learning.get("battles_per_size", 0))
	var to_next := int(learning.get("battles_to_next", 0))
	var city_cap := int(learning.get("guard_cap_city", -1))
	var cap := ArmyReport.cap_sentence([], learning)
	for level in ladder.size():
		var word := String(ladder[level])
		var state := HudKnowledgeVocab.NODE_STATE_NOT_BEGUN
		var progress := 0.0
		if level <= learned_level:
			state = HudKnowledgeVocab.NODE_STATE_KNOWN
			progress = 1.0
		elif level == learned_level + 1 and next_word != "":
			state = HudKnowledgeVocab.NODE_STATE_LEARNING
			if per_size > 0:
				var fought := clampi(per_size - to_next, 0, per_size)
				progress = float(fought) / float(per_size)
		var note := ""
		if level == 0:
			note = HudKnowledgeVocab.UNIT_SIZE_NOTE_SMALLEST_FORMAT % word
		elif level <= city_cap:
			note = HudKnowledgeVocab.UNIT_SIZE_NOTE_GROWN_FORMAT % [word, String(ladder[level - 1])]
		else:
			note = HudKnowledgeVocab.UNIT_SIZE_NOTE_BEYOND_CAP_FORMAT % [word, String(ladder[level - 1])]
		if cap != "":
			note = "%s %s" % [note, cap]
		var size_key: String = HudKnowledgeVocab.UNIT_SIZE_KEY_FORMAT % level
		nodes.append({
			HudKnowledgeVocab.NODE_KEY: size_key,
			HudKnowledgeVocab.NODE_LABEL: word,
			HudKnowledgeVocab.NODE_DOMAIN: HudKnowledgeVocab.DOMAIN_KEY_UNIT_SIZES,
			HudKnowledgeVocab.NODE_STATE: state,
			HudKnowledgeVocab.NODE_PROGRESS: progress,
			HudKnowledgeVocab.NODE_UNLOCKS: SourceForecast.IMPROVEMENT_NONE,
			HudKnowledgeVocab.NODE_IN_USE_COUNT: 0,
			HudKnowledgeVocab.NODE_UNSPENT_TESTABLE: false,
			HudKnowledgeVocab.NODE_UNSPENT: false,
			HudKnowledgeVocab.NODE_NOTE: note,
			HudKnowledgeVocab.NODE_REQS: _requirements(HudKnowledgeVocab.UNIT_SIZE_START_NOTE if level == 0 \
				else HudKnowledgeVocab.UNIT_SIZE_PRACTISE_NOTE, state, progress),
			HudKnowledgeVocab.NODE_VERB: [],
			HudKnowledgeVocab.NODE_HINT: "",
			# A size is learned by fighting, which has no per-turn rate: no pace line.
			HudKnowledgeVocab.NODE_PACE_KIND: HudKnowledgeVocab.PACE_KIND_NONE,
			HudKnowledgeVocab.NODE_NEW: _is_new(size_key, state, model),
			# Sizes are learned by fighting, never taught by contact.
			HudKnowledgeVocab.NODE_CONTACT_LESSON: {},
		})
	return nodes

## Ladder order within one row: by the teaching rung's `order`, and a CAPABILITY after a STEP that
## shares it. The second term is what puts a capability at the end of a chain rather than beside
## a step taught by a rung of the same branch.
static func _before_on_the_ladder(a: Dictionary, b: Dictionary) -> bool:
	var order_a := int(a.get(HudKnowledgeVocab.ROSTER_ORDER, 0))
	var order_b := int(b.get(HudKnowledgeVocab.ROSTER_ORDER, 0))
	if order_a != order_b:
		return order_a < order_b
	return bool(a.get(HudKnowledgeVocab.ROSTER_IS_STEP, false)) \
		and not bool(b.get(HudKnowledgeVocab.ROSTER_IS_STEP, false))

## Every node of every domain, flattened — what the tally and the filter counts are taken over, so
## they cannot be computed off a different list than the one drawn.
static func flatten(domains: Array) -> Array[Dictionary]:
	var nodes: Array[Dictionary] = []
	for domain_variant in domains:
		if not (domain_variant is Dictionary):
			continue
		for node_variant in (domain_variant as Dictionary).get(HudKnowledgeVocab.DOMAIN_NODES, []):
			if node_variant is Dictionary:
				nodes.append(node_variant as Dictionary)
	return nodes

## One roster row's SUBJECT AREA, as the key the grouping buckets on. `AREA_KEY_NONE` for a row that
## carried none, which is a real bucket rather than a dropped row — see `HudKnowledgeVocab`.
static func _area_of(row: Dictionary) -> StringName:
	return StringName(String(row.get(HudKnowledgeVocab.ROSTER_AREA, "")))

## **THE DOMAINS, GATHERED UNDER THEIR SUBJECT AREAS** — `[{key, label, domains: [...]}]`, which is
## what the screen actually draws (`docs/plan_knowledge_rows.md` §5). Domains grow without limit and
## areas do not, so this level is what puts a bound on the thing that grows.
##
## **THE ORDER IS `area_order`'s, AND THAT LIST IS THE WIRE'S** (`FactionReadouts.ladder_areas`, off
## the config's `areas`). Areas are PEERS — nothing about `food` says it precedes `making` — so
## first-seen order off the domains would reshuffle the whole screen whenever a rung was added, the
## same defect that made column order unstable before the roster carried it. An area the domains
## carry but that list does not still draws, after the listed ones, in first-seen order; and
## `AREA_KEY_NONE` is always LAST, whatever either list says about it.
##
## **AN AREA WITH NO DOMAINS IS NEVER DRAWN** — the "never draw an empty domain row" rule one level
## up, and for its reason: an empty heading teaches the player that a whole part of the game is
## closed to them when in truth it does not exist yet. Today's six domains therefore render as three
## headings and not as six. A listed area reaches the output only by having a domain, so the guard
## below cannot fire on the wire's own order; it is stated because **the guard IS the rule**.
static func group_areas(domains: Array, area_order: Array) -> Array[Dictionary]:
	var by_area := {}
	var seen_order: Array[StringName] = []
	for domain_variant in domains:
		if not (domain_variant is Dictionary):
			continue
		var domain: Dictionary = domain_variant
		var area := StringName(String(domain.get(HudKnowledgeVocab.DOMAIN_AREA, "")))
		if not by_area.has(area):
			by_area[area] = []
			seen_order.append(area)
		(by_area[area] as Array).append(domain)
	# The wire's order first, then whatever the domains carried that it never named, then the
	# no-area bucket — which is pulled out of both passes so it cannot land in the middle of the
	# screen just because some branch happened to be listed after it.
	var ordered: Array[StringName] = []
	for area_variant in area_order:
		var area := StringName(String(area_variant))
		if area == HudKnowledgeVocab.AREA_KEY_NONE or ordered.has(area):
			continue
		ordered.append(area)
	for area in seen_order:
		if area == HudKnowledgeVocab.AREA_KEY_NONE or ordered.has(area):
			continue
		ordered.append(area)
	if by_area.has(HudKnowledgeVocab.AREA_KEY_NONE):
		ordered.append(HudKnowledgeVocab.AREA_KEY_NONE)
	var areas: Array[Dictionary] = []
	for area in ordered:
		var held: Array = by_area.get(area, [])
		if held.is_empty():
			continue
		areas.append({
			HudKnowledgeVocab.AREA_KEY: area,
			HudKnowledgeVocab.AREA_LABEL: HudKnowledgeVocab.area_label(area),
			HudKnowledgeVocab.AREA_DOMAINS: held,
		})
	return areas

## Every node of every domain of every area, flattened — **the list the header's tally and the
## filter pills are taken over**, for `flatten`'s own reason: a count computed off a different list
## from the one drawn is a wrong number nobody notices.
static func flatten_areas(areas: Array) -> Array[Dictionary]:
	var nodes: Array[Dictionary] = []
	for area_variant in areas:
		if not (area_variant is Dictionary):
			continue
		nodes.append_array(area_nodes(area_variant as Dictionary))
	return nodes

## ONE area's nodes — what its tab's figures and a pill view's group are counted over. Through
## `flatten`, so an area's figures and the header's are one composition.
static func area_nodes(area: Dictionary) -> Array[Dictionary]:
	return flatten(area.get(HudKnowledgeVocab.AREA_DOMAINS, []))

## **DOES THIS NODE MATCH THIS PILL (OR THE NEW SECTION)?** One function for the pill's COUNT and for
## the list it opens, which is what stops a pill reading `2` over a list of three — the failure a
## separate count would produce silently, since both look right on their own.
##
## **READY IS KNOWN AND UNSPENT, and NEW implies KNOWN**: only a known node can be either, and a node
## still learning matches `learning` alone.
static func matches(node: Dictionary, filter: StringName) -> bool:
	match filter:
		HudKnowledgeVocab.FILTER_KNOWN:
			return String(node.get(HudKnowledgeVocab.NODE_STATE, "")) == HudKnowledgeVocab.NODE_STATE_KNOWN
		HudKnowledgeVocab.FILTER_LEARNING:
			return String(node.get(HudKnowledgeVocab.NODE_STATE, "")) == HudKnowledgeVocab.NODE_STATE_LEARNING
		HudKnowledgeVocab.FILTER_READY:
			return bool(node.get(HudKnowledgeVocab.NODE_UNSPENT, false))
		HudKnowledgeVocab.FILTER_NEW:
			return bool(node.get(HudKnowledgeVocab.NODE_NEW, false))
		_:
			return false

## How many of `nodes` a filter matches — the number on its pill.
static func count_matching(nodes: Array, filter: StringName) -> int:
	return matching(nodes, filter).size()

## The nodes a filter matches, in the order given.
static func matching(nodes: Array, filter: StringName) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	for node_variant in nodes:
		if node_variant is Dictionary and matches(node_variant as Dictionary, filter):
			found.append(node_variant as Dictionary)
	return found

## **THE NOW TAB'S THREE SECTIONS**, `{new, coming, ready}` over the whole roster. `coming` is capped at
## `COMING_ALONG_CAP`, closest first; the Learning pill is where every one shows. A section with nothing
## in it is an empty array and the panel omits it (Coming along alone states what to do instead).
static func now_sections(nodes: Array) -> Dictionary:
	var coming := by_progress_desc(matching(nodes, HudKnowledgeVocab.FILTER_LEARNING))
	if coming.size() > HudKnowledgeVocab.COMING_ALONG_CAP:
		coming.resize(HudKnowledgeVocab.COMING_ALONG_CAP)
	return {
		HudKnowledgeVocab.FILTER_NEW: matching(nodes, HudKnowledgeVocab.FILTER_NEW),
		HudKnowledgeVocab.FILTER_LEARNING: coming,
		HudKnowledgeVocab.FILTER_READY: matching(nodes, HudKnowledgeVocab.FILTER_READY),
	}

## **THE NOW TAB'S "N TO LOOK AT"**: learning + ready + new, each counted once per list it appears in.
static func now_count(nodes: Array) -> int:
	var distinct := 0
	for node_variant in nodes:
		var node: Dictionary = node_variant
		if matches(node, HudKnowledgeVocab.FILTER_LEARNING) or matches(node, HudKnowledgeVocab.FILTER_READY) \
				or matches(node, HudKnowledgeVocab.FILTER_NEW):
			distinct += 1
	return distinct

## **A PILL'S LIST ACROSS EVERY AREA** — `[{key, label, nodes}]`, one entry per area holding at least
## one match, each sorted by progress descending. An area with no match is not drawn.
static func pill_groups(areas: Array, filter: StringName) -> Array[Dictionary]:
	var groups: Array[Dictionary] = []
	for area_variant in areas:
		if not (area_variant is Dictionary):
			continue
		var area: Dictionary = area_variant
		var held := by_progress_desc(matching(area_nodes(area), filter))
		if held.is_empty():
			continue
		groups.append({
			HudKnowledgeVocab.AREA_KEY: area[HudKnowledgeVocab.AREA_KEY],
			HudKnowledgeVocab.AREA_LABEL: area[HudKnowledgeVocab.AREA_LABEL],
			HudKnowledgeVocab.DOMAIN_NODES: held,
		})
	return groups

## Nodes ordered by progress, highest first. Stable on ties: the roster order breaks them, so two
## renders of one roster list the same rows in the same places.
static func by_progress_desc(nodes: Array) -> Array[Dictionary]:
	var indexed: Array = []
	for index in nodes.size():
		indexed.append([index, nodes[index]])
	indexed.sort_custom(func(a: Array, b: Array) -> bool:
		var pa := float((a[1] as Dictionary).get(HudKnowledgeVocab.NODE_PROGRESS, 0.0))
		var pb := float((b[1] as Dictionary).get(HudKnowledgeVocab.NODE_PROGRESS, 0.0))
		if not is_equal_approx(pa, pb):
			return pa > pb
		return int(a[0]) < int(b[0]))
	var ordered: Array[Dictionary] = []
	for pair in indexed:
		ordered.append(pair[1] as Dictionary)
	return ordered

## **ONE AREA'S TAB FIGURES** — known of total, and whether anything in it is new or ready to use.
static func area_summary(area: Dictionary) -> Dictionary:
	var nodes := area_nodes(area)
	return {
		"known": count_matching(nodes, HudKnowledgeVocab.FILTER_KNOWN),
		"total": nodes.size(),
		"has_new": count_matching(nodes, HudKnowledgeVocab.FILTER_NEW) > 0,
		"has_ready": count_matching(nodes, HudKnowledgeVocab.FILTER_READY) > 0,
	}

## **THE NODE a key names, `{}` when none** — the reading's lookup, and the same list the rows draw.
static func find_node(nodes: Array, key: String) -> Dictionary:
	for node_variant in nodes:
		if node_variant is Dictionary and String((node_variant as Dictionary).get(
				HudKnowledgeVocab.NODE_KEY, "")) == key:
			return node_variant as Dictionary
	return {}

## The header's three pill counts (known, learning, ready) taken over the SAME flattened list the
## screen draws, for `matches`' reason.
static func pill_counts(nodes: Array) -> Dictionary:
	var counts := {}
	for spec in HudKnowledgeVocab.PILLS:
		var key := StringName(spec[HudKnowledgeVocab.FILTER_SPEC_KEY])
		counts[key] = count_matching(nodes, key)
	return counts

# ---- the model the caller hands in ---------------------------------------------------------------
## `{knowledge_id: {practice_per_turn, practitioners}}` — the player faction's practice rate on each
## ladder knowledge last turn, off the progress row (`FactionReadouts.faction_practice`). What the Pace
## line is made of; a knowledge with no entry has no practice.
const MODEL_PRACTICE := "practice"

## **WHAT THERE IS TO LEARN** — the ladder's knowledge roster as the wire sent it
## (`FactionReadouts.ladder_knowledge`), one row per knowledge. **This is the DECLARATION**: the
## domain rows, their order and each node's place along them are read off it, so the panel needs no
## track list of its own.
const MODEL_LADDER_ROSTER := "ladder_roster"
## **THE LADDER CATALOG** (`FactionReadouts.ladder_rungs`, issue #175) -- what says which verb a
## knowledge unlocks and which kind of source that verb is raised on.
const MODEL_LADDER_RUNGS := "ladder_rungs"
## `{track: 0..1}` — the player faction's intensification row, `FactionReadouts.faction_tracks`.
const MODEL_TRACKS := "tracks"
## The player faction's craft rows, already filtered to `PLAYER_FACTION_ID` by whoever ingests them.
const MODEL_CRAFT_KNOWLEDGE := "craft_knowledge"
## The faction's OWN forage patches — filtered on the patch's own `owner`, which the wire carries.
const MODEL_PATCHES := "patches"
## The herds the faction's bands WORK — resolved through their hunt assignments, because a herd
## carries no owner field client-side.
const MODEL_HERDS := "herds"
## The road TILES the faction's own bands KEEP. **A road is the one source with no labor row**, so
## ownership is read straight off the road (`has_keeper` / `keeper_band_id`) rather than through
## assignments the way a herd's is, and rather than through an `owner` field the way a patch's is —
## a third answer to *"is this ours"*, forced by a third wire shape.
const MODEL_ROADS := "roads"
## The live `deposits` rows the faction's bands WORK (an `extract` assignment on the row's tile and
## material), the tile improvements its bands CREW (a `tile` assignment on the row's tile and branch), and
## the faction's owned fields standing on ground with no fresh water. Resolved by the controller.
const MODEL_DEPOSITS := "deposits"
const MODEL_TILE_IMPROVEMENTS := "tile_improvements"
const MODEL_DRY_FIELDS := "dry_fields"
## The world's recipe book (`SubsistenceSection.recipes`), for the craft half's "made of it" join.
const MODEL_RECIPES := "recipes"
## `{item_id: count}` and `{material_id: amount}`, summed over the player's bands.
const MODEL_OWNED_ITEMS := "owned_items"
const MODEL_OWNED_MATERIALS := "owned_materials"
## Recipe ids currently ON a player band's bench.
const MODEL_BENCH_RECIPES := "bench_recipes"
## `{knowledge_key: true}` for whatever finished THIS turn — the caller's diff, never derived here
## (this module is pure and sees one snapshot).
const MODEL_LEARNED_THIS_TURN := "learned_this_turn"
## **THE SUBJECT AREAS' DISPLAY ORDER** as the wire sent it (`FactionReadouts.ladder_areas`), for
## `group_areas`. **Nothing here requires it**: an absent or empty order still groups, it simply
## leaves the headings in the order their branches were first seen — which is why the client half of
## this arc never had to wait on the wire half.
const MODEL_AREA_ORDER := "area_order"
## **WHAT CONTACT IS TEACHING** — the viewer's `contact_lessons` rows as the wire sent them
## (`FactionReadouts.contact_lessons`), one per discovery its people is learning by being around
## another people that knows it (#531). Joined onto a node by knowledge id; absent or empty means no
## node is being taught this way, and every node still draws.
const MODEL_CONTACT_LESSONS := "contact_lessons"
## The player faction's sedentarization entry (`FactionReadouts.faction_sedentarization`), read only for
## `writing`'s `Where, now` (its books reading). Absent or `{}` leaves the generic sentence.
const MODEL_SEDENTARIZATION := "sedentarization"
## The snapshot's `army_learning` (`{ladder, learned_level, next_word, battles_per_size, ...}`), the
## whole of the Unit sizes domain. Absent or `{}` builds no domain.
const MODEL_ARMY_LEARNING := "army_learning"

# ---- the two node builders -----------------------------------------------------------------------

## One node of a ladder row, built from its ROSTER ROW — the wire's declaration of the knowledge —
## crossed with this faction's progress on it.
static func _ladder_node(entry: Dictionary, domain: StringName, model: Dictionary) -> Dictionary:
	var track := String(entry.get(HudKnowledgeVocab.ROSTER_KNOWLEDGE_ID, ""))
	var tracks: Dictionary = model.get(MODEL_TRACKS, {})
	# **THE ROSTER IS WALKED, NOT THE PROGRESS ROW**, so a track the faction has never touched is an
	# absent key that reads `0.0` and becomes a GREYED node — rather than no node at all, which is
	# what the old faction-page block did. It is also why the roster carries no faction: a faction
	# with no progress row at all still has a full screen to look at.
	var progress := clampf(float(tracks.get(track, 0.0)), 0.0, 1.0)
	var state := _state_for(progress, progress >= HudConst.KNOWLEDGE_COMPLETE)
	var catalog: Array = model.get(MODEL_LADDER_RUNGS, [])
	var unlocks := unlock_for_track(track, catalog)
	# ⛔ **STEP OR CAPABILITY IS THE CONFIG'S ANSWER, and `unspent` follows it.** A knowledge no rung
	# waits on has nothing to stand on it, so *"nothing is using it"* would be a sentence about
	# nothing. The client used to declare that set; the roster derives it from the ladder.
	#
	# `testable` is two questions, and the second is the client's: `is_step` is the config's, but
	# `unlocks` comes from inverting `RungGates.RUNG_KNOWLEDGE_TRACKS`. It drives the unspent mark only
	# (no chip says a knowledge "gates nothing" -- the reading says what a lesson does). A new ladder
	# branch needs its verbs in that table, exactly as `grade` / `pave` did.
	var is_step := bool(entry.get(HudKnowledgeVocab.ROSTER_IS_STEP, false))
	var testable := is_step and unlocks != SourceForecast.IMPROVEMENT_NONE \
		and _kind_is_countable(HudRouteVocab.source_kind_of_verb(catalog, unlocks))
	var in_use := ladder_in_use_count(unlocks, model) if testable else 0
	# A CAPABILITY test (see `HudKnowledgeVocab.CAPABILITY_TESTS`) replaces the catalog's answer for the
	# two knowledges it cannot give one for, and makes them askable.
	var capability := String(HudKnowledgeVocab.CAPABILITY_TESTS.get(track, ""))
	if capability != "":
		testable = true
		# A capability that adds to the catalog's own count (a rack, for Storage) keeps it.
		in_use = capability_in_use_count(capability, model) + (in_use if capability == HudKnowledgeVocab.CAPABILITY_STORES else 0)
	# The player-facing name is the SIM's (`display_name`), so no client surface authors a second
	# spelling of a discovery. The raw id is the honest fallback for a row that carried none.
	var label := String(entry.get(HudKnowledgeVocab.ROSTER_DISPLAY_NAME, "")).strip_edges()
	# The practice rate rides the progress row beside the progress itself; a knowledge the faction has
	# not begun has no entry, which reads as no practice at all.
	var practice: Dictionary = (model.get(MODEL_PRACTICE, {}) as Dictionary).get(track, {})
	var where_override := ""
	if track == HudBooksVocab.WRITING_KNOWLEDGE_ID and state == HudKnowledgeVocab.NODE_STATE_KNOWN:
		where_override = HudBooksVocab.where_now(model.get(MODEL_SEDENTARIZATION, {}))
	return {
		HudKnowledgeVocab.NODE_KEY: track,
		HudKnowledgeVocab.NODE_LABEL: label if label != "" else track,
		HudKnowledgeVocab.NODE_DOMAIN: domain,
		HudKnowledgeVocab.NODE_STATE: state,
		HudKnowledgeVocab.NODE_PROGRESS: progress,
		HudKnowledgeVocab.NODE_UNLOCKS: unlocks,
		HudKnowledgeVocab.NODE_IN_USE_COUNT: in_use,
		HudKnowledgeVocab.NODE_UNSPENT_TESTABLE: testable,
		# **ONLY A KNOWN NODE CAN BE UNSPENT.** A track at 40% has nothing standing on it either, and
		# calling that "earned and unused" would put every unlearned thing in the nudge count.
		HudKnowledgeVocab.NODE_UNSPENT: state == HudKnowledgeVocab.NODE_STATE_KNOWN \
			and testable and in_use == 0,
		# The unlock copy is READ from `FactionReadouts`, not re-authored — one sentence per track, so no
		# two surfaces naming a discovery can describe it differently. That table OUTLIVED the one-shot
		# unlock announcement it was written for (retired, §5); this pane is its reader now. **It is
		# COPY, not structure**: a knowledge with no note draws with nothing to say rather than not
		# drawing, which is what keeps the roster wire-driven.
		HudKnowledgeVocab.NODE_NOTE: String(FactionReadouts.KNOWLEDGE_UNLOCK_NOTES.get(track,
			catalog_lesson_note(track, catalog))),
		HudKnowledgeVocab.NODE_REQS: _requirements(
			String(HudKnowledgeVocab.PRACTISE_NOTES.get(track, "")), state, progress),
		HudKnowledgeVocab.NODE_VERB: verb_chips(track, unlocks),
		HudKnowledgeVocab.NODE_HINT: String(HudKnowledgeVocab.READY_HINTS.get(track, "")),
		HudKnowledgeVocab.NODE_PACE_KIND: HudKnowledgeVocab.PACE_KIND_LADDER,
		HudKnowledgeVocab.NODE_PRACTICE_PER_TURN: float(practice.get(HudKnowledgeVocab.PRACTICE_PER_TURN_KEY, 0.0)),
		HudKnowledgeVocab.NODE_PRACTITIONERS: int(practice.get(HudKnowledgeVocab.PRACTITIONERS_KEY, 0)),
		HudKnowledgeVocab.NODE_WHERE_OVERRIDE: where_override,
		HudKnowledgeVocab.NODE_NEW: _is_new(track, state, model),
		HudKnowledgeVocab.NODE_CONTACT_LESSON: contact_lesson_for(track, state, model),
	}

## **WHAT A LESSON DOES, READ FROM THE CATALOG** when the hand-written table above has no sentence for
## it: a lesson named in a rung's `site_relaxations` opens ground for that rung's verb beyond the sites
## it asked for (Worked Land), and one named in its `knowledge_gains` lifts the herds it holds (Selective
## breeding). `""` for a lesson the catalog states no effect for -- the panel then has nothing to say,
## which is the wire-driven roster's own rule. No lesson is named here.
static func catalog_lesson_note(track: String, catalog: Array) -> String:
	for entry_variant in catalog:
		if not (entry_variant is Dictionary):
			continue
		var entry: Dictionary = entry_variant
		for relaxation in entry.get("site_relaxations", []):
			if relaxation is Dictionary and String((relaxation as Dictionary).get("knowledge", "")) == track:
				return HudKnowledgeVocab.LESSON_NOTE_SITE_FORMAT % _rung_noun(entry)
		for gain in entry.get("knowledge_gains", []):
			if gain is Dictionary and String((gain as Dictionary).get("knowledge", "")) == track:
				return HudKnowledgeVocab.LESSON_NOTE_REGROWTH_FORMAT % [
					_rung_noun(entry),
					DetailFormat.format_trimmed(float((gain as Dictionary).get("regrowth_gain", 1.0)),
						HudKnowledgeVocab.LESSON_NOTE_GAIN_DECIMALS)]
	return ""

## A catalog rung's own name, lowercased, for a sentence's middle (`farm`, `pen`).
static func _rung_noun(entry: Dictionary) -> String:
	var label := String(entry.get("label", "")).strip_edges()
	return (label if label != "" else String(entry.get("label_fallback", ""))).to_lower()

static func _craft_node(row: Dictionary, model: Dictionary) -> Dictionary:
	var craft_id := String(row.get(HudCraftingVocab.CRAFT_KNOWLEDGE_CRAFT_ID_KEY, ""))
	var known := bool(row.get(HudCraftingVocab.CRAFT_KNOWLEDGE_KNOWN_KEY, false))
	var display := String(row.get(HudCraftingVocab.CRAFT_KNOWLEDGE_DISPLAY_NAME_KEY, "")).strip_edges()
	if display == "":
		display = craft_id
	var in_use := craft_is_in_use(craft_id, model)
	return {
		HudKnowledgeVocab.NODE_KEY: craft_id,
		HudKnowledgeVocab.NODE_LABEL: display,
		HudKnowledgeVocab.NODE_DOMAIN: HudKnowledgeVocab.DOMAIN_KEY_CRAFT,
		HudKnowledgeVocab.NODE_STATE: _state_for(craft_fraction(row), known),
		HudKnowledgeVocab.NODE_PROGRESS: craft_fraction(row),
		# A craft gates RECIPES rather than a step a source stands on, so it names no improvement verb
		# — but it is still unspent-testable, because "is anything made of it" is answerable.
		HudKnowledgeVocab.NODE_UNLOCKS: SourceForecast.IMPROVEMENT_NONE,
		HudKnowledgeVocab.NODE_IN_USE_COUNT: 1 if in_use else 0,
		HudKnowledgeVocab.NODE_UNSPENT_TESTABLE: true,
		HudKnowledgeVocab.NODE_UNSPENT: known and not in_use,
		HudKnowledgeVocab.NODE_NOTE: craft_unlock_note(craft_id, display, model.get(MODEL_RECIPES, [])),
		HudKnowledgeVocab.NODE_REQS: _requirements(HudKnowledgeVocab.CRAFT_PRACTISE_NOTE,
			_state_for(craft_fraction(row), known), craft_fraction(row)),
		HudKnowledgeVocab.NODE_VERB: [HudKnowledgeVocab.CRAFT_VERB],
		HudKnowledgeVocab.NODE_HINT: craft_hint(craft_id, model.get(MODEL_RECIPES, [])),
		HudKnowledgeVocab.NODE_PACE_KIND: HudKnowledgeVocab.PACE_KIND_CRAFT,
		HudKnowledgeVocab.NODE_ITEMS_TO_LEARN: int(row.get(HudKnowledgeVocab.CRAFT_ITEMS_TO_LEARN_KEY, 0)),
		HudKnowledgeVocab.NODE_PRACTITIONERS: int(row.get(HudKnowledgeVocab.PRACTITIONERS_KEY, 0)),
		HudKnowledgeVocab.NODE_NEW: _is_new(craft_id, _state_for(craft_fraction(row), known), model),
		HudKnowledgeVocab.NODE_CONTACT_LESSON: contact_lesson_for(craft_id,
			_state_for(craft_fraction(row), known), model),
	}

## **ONE LEARNED-BY CHECKLIST** — a list of requirement lines, one today, so a second (a leader, #1001)
## is one more entry and no new layout. A line is done once the knowledge is known; while partly done
## it states its own percent and fills a bar.
static func _requirements(label: String, state: String, progress: float) -> Array[Dictionary]:
	var done := state == HudKnowledgeVocab.NODE_STATE_KNOWN
	var learning := state == HudKnowledgeVocab.NODE_STATE_LEARNING
	var figure := ""
	if done:
		figure = HudKnowledgeVocab.REQ_DONE_FIGURE
	elif learning:
		figure = HudKnowledgeVocab.PERCENT_FORMAT % int(round(progress * 100.0))
	return [{
		HudKnowledgeVocab.REQ_LABEL: label,
		HudKnowledgeVocab.REQ_DONE: done,
		HudKnowledgeVocab.REQ_FIGURE: figure,
		HudKnowledgeVocab.REQ_FRACTION: 1.0 if done else progress,
	}]

## **THE VERB CHIPS** — one per thing the knowledge lets the people build. An authored list of several (`VERB_CHIPS`, Storage's rack, pit
## and storehouse) wins, since the catalog's first verb names only one; else the catalog verb this knowledge unlocks, capitalized; else the
## authored list for a knowledge whose unlock is not a catalog verb; else none.
static func verb_chips(track: String, unlocks: String) -> Array:
	var authored: Array = HudKnowledgeVocab.VERB_CHIPS.get(track, [])
	if authored.size() > 1:
		return authored.duplicate()
	if unlocks != SourceForecast.IMPROVEMENT_NONE:
		return [unlocks.capitalize()]
	return authored.duplicate()

## **WHAT A READY CRAFT SAYS TO DO** — make its first recipe at the bench, named as the unlock note names it.
static func craft_hint(craft_id: String, recipes: Array) -> String:
	for recipe_variant in recipes:
		if not (recipe_variant is Dictionary):
			continue
		var recipe: Dictionary = recipe_variant
		if String(recipe.get(HudCraftingVocab.RECIPE_CRAFT_KEY, "")) != craft_id:
			continue
		var name := String(recipe.get(HudCraftingVocab.RECIPE_DISPLAY_NAME_KEY, "")).strip_edges().to_lower()
		if name != "":
			return HudKnowledgeVocab.CRAFT_HINT_FORMAT % name
	return HudKnowledgeVocab.CRAFT_HINT_FALLBACK

## **WHAT A CRAFT LETS YOU MAKE**, built from the recipe catalog: `Your people can make: a, b, c, d, +N more.`
## Names are the recipes' `display_name`, de-duplicated (a recipe may come in several material variants), in
## catalog order and capped at `CRAFT_MAKES_NAME_CAP`. A craft no recipe names falls back to the generic line.
static func craft_unlock_note(craft_id: String, display: String, recipes: Array) -> String:
	var names: Array[String] = []
	for recipe_variant in recipes:
		if not (recipe_variant is Dictionary):
			continue
		var recipe: Dictionary = recipe_variant
		if String(recipe.get(HudCraftingVocab.RECIPE_CRAFT_KEY, "")) != craft_id:
			continue
		var name := String(recipe.get(HudCraftingVocab.RECIPE_DISPLAY_NAME_KEY, "")).strip_edges().to_lower()
		if name != "" and not names.has(name):
			names.append(name)
	if names.is_empty():
		return HudKnowledgeVocab.CRAFT_UNLOCK_NOTE_FORMAT % display
	var shown: Array[String] = []
	for index in mini(names.size(), HudKnowledgeVocab.CRAFT_MAKES_NAME_CAP):
		shown.append(names[index])
	var list := HudKnowledgeVocab.CRAFT_MAKES_SEPARATOR.join(shown)
	if names.size() > HudKnowledgeVocab.CRAFT_MAKES_NAME_CAP:
		list += HudKnowledgeVocab.CRAFT_MAKES_SEPARATOR \
			+ HudKnowledgeVocab.CRAFT_MAKES_MORE_FORMAT % (names.size() - HudKnowledgeVocab.CRAFT_MAKES_NAME_CAP)
	return HudKnowledgeVocab.CRAFT_MAKES_FORMAT % list

## **A CRAFT TRACK'S 0..1, AGAINST THE SIM'S OWN DENOMINATOR.** `completion_threshold` rides on the
## wire precisely so the client draws no scale of its own (`CraftKnowledgeState`), and a guessed
## denominator would put this panel's meter and the Production overlay's rail at different fills for one
## track. A `known` craft reads `1.0` whatever its raw progress says — the sim's `known` is the
## authority on completion, not an inequality the client re-derives.
static func craft_fraction(row: Dictionary) -> float:
	if bool(row.get(HudCraftingVocab.CRAFT_KNOWLEDGE_KNOWN_KEY, false)):
		return 1.0
	var threshold := float(row.get(HudCraftingVocab.CRAFT_KNOWLEDGE_THRESHOLD_KEY, 0.0))
	if threshold <= 0.0:
		return 0.0
	return clampf(float(row.get(HudCraftingVocab.CRAFT_KNOWLEDGE_PROGRESS_KEY, 0.0)) / threshold, 0.0, 1.0)

## **THE CONTACT LESSON TEACHING THIS NODE**, or `{}` — the wire row whose `knowledge_id` is `key`.
## The sim already drops a discovery the viewer knows, so the `known` guard only matters for the one
## frame where a delta's progress has landed and its lesson list has not: a node that reads Known
## must never also read *"Learning … from …"*.
static func contact_lesson_for(key: String, state: String, model: Dictionary) -> Dictionary:
	if state == HudKnowledgeVocab.NODE_STATE_KNOWN or key == "":
		return {}
	for lesson_variant in model.get(MODEL_CONTACT_LESSONS, []):
		if lesson_variant is Dictionary and String((lesson_variant as Dictionary).get(
				HudKnowledgeVocab.CONTACT_LESSON_KNOWLEDGE_ID, "")) == key:
			return lesson_variant as Dictionary
	return {}

## **"NEW THIS TURN" IMPLIES KNOWN, and the conjunction is what makes it coherent.** The caller's diff
## is a set of keys that FINISHED during the turn, and within one turn a track cannot un-finish — but a
## world boundary or a rehydrated save can hand back a roster in which a key of that set is no longer
## complete, and a node marked new while reading `not begun` is a sentence about nothing. It showed up
## the moment a fixture pushed an empty tracks row after a completion: the pill read `New this turn 1`
## over a faction that knew nothing at all.
static func _is_new(key: String, state: String, model: Dictionary) -> bool:
	if state != HudKnowledgeVocab.NODE_STATE_KNOWN:
		return false
	return bool((model.get(MODEL_LEARNED_THIS_TURN, {}) as Dictionary).get(key, false))

## `known` is the sim's flag / the `>= KNOWLEDGE_COMPLETE` crossing; everything above zero is being
## learned; zero is untouched. **`not_begun` is a STATE, not an absence** — see the file docstring.
static func _state_for(progress: float, known: bool) -> String:
	if known:
		return HudKnowledgeVocab.NODE_STATE_KNOWN
	if progress > 0.0:
		return HudKnowledgeVocab.NODE_STATE_LEARNING
	return HudKnowledgeVocab.NODE_STATE_NOT_BEGUN

# ---- "is anything using it" -----------------------------------------------------------------------

## **HOW MANY OF THE FACTION'S SOURCES STAND ON THE STEP `improvement` BUILDS.**
##
## `SourceForecast.improvement_is_done` and nothing else — it reads the wire's `current_rung` against
## the rung the verb builds, which is ONE field for both webs and the same call the compose sheet's
## own "already built" test makes. **Never the per-verb done FLAGS**: those answer "was this exact
## verb run", and a Field reached by `Sow` carries no `is_cultivated`, so a flag test would report a
## faction with a working field as not using its Cultivation.
##
## Which pool is scanned is a property of the VERB (`FORAGE_IMPROVEMENTS` / `HUNT_IMPROVEMENTS` /
## `ROUTE_IMPROVEMENTS`), not a branch here: a plant verb can only be built on a patch, an animal verb
## only on a herd, and a route verb only on a road tile.
##
## ⛔ **THE ROAD ARM ASKS THE SAME QUESTION THROUGH A DIFFERENT FIELD NAME.** A patch and a herd
## publish their standing as `current_rung`; a road publishes its as `rung`. So the road arm makes
## `improvement_is_done`'s own comparison — `rung_at_or_above(standing, the rung this verb builds)` —
## rather than a second rule, which is what keeps *"is anything using this"* one question on three webs.
static func ladder_in_use_count(improvement: String, model: Dictionary) -> int:
	if improvement == SourceForecast.IMPROVEMENT_NONE:
		return 0
	var catalog: Array = model.get(MODEL_LADDER_RUNGS, [])
	var row := _rung_row_of_verb(improvement, catalog)
	var kind := String(row.get(HudRouteVocab.RUNG_CATALOG_SOURCE_KIND, ""))
	if kind == HudRouteVocab.SOURCE_KIND_ROAD:
		return _roads_standing_on(HudRouteVocab.catalog_rung_key(row), model, catalog)
	# The deposit and tile webs compare a row's `rung` to the verb's rung through the catalog, exactly as
	# the road web does: at-or-above, never a flag.
	if kind == HudRouteVocab.SOURCE_KIND_DEPOSIT:
		return _rows_standing_on(model.get(MODEL_DEPOSITS, []), HudRouteVocab.catalog_rung_key(row), catalog)
	if kind == HudRouteVocab.SOURCE_KIND_TILE:
		return _rows_standing_on(model.get(MODEL_TILE_IMPROVEMENTS, []), HudRouteVocab.catalog_rung_key(row),
			catalog, HudTileVocab.ROW_CURRENT_RUNG)
	var pool: Array = []
	if kind == HudRouteVocab.SOURCE_KIND_PATCH:
		pool = model.get(MODEL_PATCHES, [])
	elif kind == HudRouteVocab.SOURCE_KIND_HERD:
		pool = model.get(MODEL_HERDS, [])
	var found := 0
	for source_variant in pool:
		if not (source_variant is Dictionary):
			continue
		if SourceForecast.improvement_is_done(source_variant as Dictionary,
				HudComposeVocab.BARE_FORECAST_PREFIX, improvement):
			found += 1
	return found

## **HOW MANY OF THE FACTION'S OWN ROAD TILES STAND ON THE RUNG `target` (a catalog `rung_key`).**
##
## The caller has already filtered the pool to roads this faction's bands KEEP — that is where
## ownership lives on this web — so the only question left here is the rung, asked at-or-ABOVE for the
## reason every other web asks it that way: a paved road is standing above a dirt road, and a faction
## with a paved road is certainly using its Roadbuilding.
static func _roads_standing_on(target: String, model: Dictionary, catalog: Array) -> int:
	if target == "":
		return 0
	var found := 0
	for road_variant in model.get(MODEL_ROADS, []):
		if not (road_variant is Dictionary):
			continue
		if HudRouteVocab.catalog_rung_at_or_above(catalog,
				HudRouteVocab.rung_of(road_variant as Dictionary), target):
			found += 1
	return found

## How many of the already-attributed `rows` (deposits a band works, tile improvements a band crews) stand
## at-or-above the catalog rung `target`. `rung_field` is the field the row publishes its standing under.
static func _rows_standing_on(rows: Array, target: String, catalog: Array,
		rung_field: String = "rung") -> int:
	if target == "":
		return 0
	var found := 0
	for row_variant in rows:
		if not (row_variant is Dictionary):
			continue
		var standing := String((row_variant as Dictionary).get(rung_field, "")).strip_edges()
		if HudRouteVocab.catalog_rung_at_or_above(catalog, standing, target):
			found += 1
	return found

## The count a CAPABILITY test (`HudKnowledgeVocab.CAPABILITY_TESTS`) states.
static func capability_in_use_count(capability: String, model: Dictionary) -> int:
	match capability:
		HudKnowledgeVocab.CAPABILITY_DRY_FIELDS:
			return (model.get(MODEL_DRY_FIELDS, []) as Array).size()
		HudKnowledgeVocab.CAPABILITY_BOOKS_GRANARIES:
			return int((model.get(MODEL_SEDENTARIZATION, {}) as Dictionary).get(
				HudKnowledgeVocab.BOOKS_GRANARIES_KEY, 0))
		HudKnowledgeVocab.CAPABILITY_STORES:
			var stores := 0
			for row in model.get(MODEL_TILE_IMPROVEMENTS, []):
				if row is Dictionary and bool((row as Dictionary).get("own_people", false)) \
						and HudKnowledgeVocab.STORAGE_STORE_RUNGS.has(
							String((row as Dictionary).get(HudTileVocab.ROW_CURRENT_RUNG, "")).split(HudStorageVocab.RUNG_ID_SEPARATOR)[-1]):
					stores += 1
			return stores
	return 0

## **IS ANYTHING THE FACTION HOLDS, OR IS MAKING, MADE OF THIS CRAFT?**
##
## A craft is the knowledge that lets a bench WORK a material, and every recipe names the craft it
## needs (`RecipeDefState.craft`). So the join is: any recipe of this craft whose OUTPUT the faction
## is carrying, or which is on a bench right now.
##
## **IT IS NOT "does a recipe of this craft exist in the ledger".** The Production overlay publishes ONE
## ROW PER RECIPE, ALWAYS — that is its contract, so a recipe's mere presence is true of every craft
## on every turn and would answer "in use" for all of them forever.
##
## **OWNERSHIP IS `count` / `amount`, NEVER `remaining`** — the Production overlay's own rule: a batch
## that runs out of units is REMOVED, so a worn-out item and one never made both read `remaining 0`,
## and only the count can tell "we have some" from "we have none".
##
## The bench arm is what keeps a faction that has just started its first loom from reading unspent
## the whole time the loom is being built.
static func craft_is_in_use(craft_id: String, model: Dictionary) -> bool:
	if craft_id == "":
		return false
	var owned_items: Dictionary = model.get(MODEL_OWNED_ITEMS, {})
	var owned_materials: Dictionary = model.get(MODEL_OWNED_MATERIALS, {})
	var bench: Array = model.get(MODEL_BENCH_RECIPES, [])
	for recipe_variant in model.get(MODEL_RECIPES, []):
		if not (recipe_variant is Dictionary):
			continue
		var recipe: Dictionary = recipe_variant
		if String(recipe.get(HudCraftingVocab.RECIPE_CRAFT_KEY, "")) != craft_id:
			continue
		if bench.has(String(recipe.get(HudCraftingVocab.RECIPE_ID_KEY, ""))):
			return true
		for output_variant in recipe.get(HudCraftingVocab.RECIPE_OUTPUTS_KEY, []):
			if not (output_variant is Dictionary):
				continue
			var output: Dictionary = output_variant
			# **EXACTLY ONE OF THE TWO IS SET** on a recipe output (`RecipeOutputState`), so both are
			# asked and an unset one is an absent key rather than a zero to compare.
			var item_id := String(output.get(HudCraftingVocab.RECIPE_OUTPUT_EQUIPMENT_ID_KEY, ""))
			if item_id != "" and int(owned_items.get(item_id, 0)) > 0:
				return true
			var material_id := String(output.get(HudCraftingVocab.RECIPE_OUTPUT_MATERIAL_ID_KEY, ""))
			if material_id != "" and float(owned_materials.get(material_id, 0.0)) > 0.0:
				return true
	return false
