class_name KnowledgePanelController
extends RefCounted

## The KNOWLEDGE SCREEN's controller (`docs/plan_knowledge_screen.md` §3, §4) — it owns the panel
## node, resolves the sources the *"nothing is using it"* verdict is asked of, holds the view state
## (which node is selected, which filter is live) and answers the launcher's PIP count.
##
## Built on the `ProductionController` idiom: `HudLayer` holds one as `_knowledge`, hands it the
## shared `HudBandLaborState` and `FactionReadouts` BY REFERENCE plus a HOST `Node` (a `RefCounted`
## cannot `add_child`), and connects `BandCityPanel.knowledge_requested` to `toggle()`.
##
## **IT EMITS NO COMMANDS, AND THAT IS THE ARC'S WHOLE POINT.** Every other panel controller in this
## HUD turns presses into orders; this one turns them into a reading. Knowledge is earned by practice,
## so there is nothing here to spend and nothing to queue — see `KnowledgePanel`'s docstring.
##
## ---
##
## ## Which sources the verdict is asked of, and why the two webs differ
##
## **This is forced by the wire, and the three webs give three different answers.** A forage patch
## carries `owner` / `has_owner`, so the plant half scans every patch and filters on ownership — the
## same test `AttentionController._under_kept_rung_attention` makes, and the same reason it can run
## outside the band loop. **A herd carries no owner field client-side at all**, so the animal half
## walks the player bands' own HUNT ASSIGNMENTS and resolves each to the live herd, exactly as
## `_starving_pen_attention` and `_under_kept_herd_attention` do — a scan of `world_herds()` would
## count a rival's pen as the player's. **A road carries its KEEPER on the row itself**
## (`has_keeper` / `keeper_band_id`) and has no labor row at all, so the route half joins that band id
## against the player's own roster: the third shape, and the only one where ownership is a band rather
## than a faction.
##
## The live dict is the authority on a herd, never the assignment's launch-time target: herds MIGRATE.
##
## ## "New this turn" is ONE diff over BOTH webs, and it never was `_announce_knowledge_unlock`'s
##
## The ladder tracks and the craft tracks arrive through different ingests, so a diff per ingest would
## make the LAND row's "new" and the CRAFT row's "new" two different rules — and the one that
## drifted would be invisible, since both render as a plausible pill count. One diff over the SAME
## roster the panel draws cannot disagree with what is on screen.
##
## **It deliberately did not reuse `FactionReadouts._announce_knowledge_unlock`'s diff**, which
## answered a different question: that one fired once EVER per faction+track and survived across
## turns, because a nudge repeated is noise. This one is "since the turn ticked", and has to go quiet
## again next turn. **That announcement has since been deleted** — the turn orb's knowledge row
## replaced it — which leaves the diff below as the client's ONLY "a track just completed" detector,
## with nothing beside it to disagree with when it is wrong.
##
## **A KEY THE ROSTER HAS NEVER CARRIED BEFORE CANNOT BE A DISCOVERY.** A fresh connect or a
## rehydrated save arrives with tracks already complete and no prior value to compare them against,
## so a node the diff is meeting for the first time can only seed the baseline — otherwise every
## discovery a returning player ever made would light up as "new this turn".
##
## **AND THE GRAIN OF THAT RULE IS PER KEY, NOT PER PASS**, because a SECTION can arrive later than
## the first pass. `Main._apply_snapshot` dispatches `update_intensification` ahead of
## `update_crafting_catalogues`, so the pass that seeds the baseline sees the ladder tracks and an
## EMPTY craft vector: a "the first PASS learns nothing" rule seeds a baseline with no crafts in it,
## and the next turn tick then reports every craft the faction has known for a hundred turns as newly
## learned. `_seen_keys` answers the question per key instead, so a late-arriving section is folded
## into the baseline when it arrives, whatever pass that is and whatever state it is in.
##
## The TURN still needs an explicit `UNSEEN_TURN` sentinel rather than an empty dictionary, because
## an empty baseline is indistinguishable from a faction that knows nothing.

# --- Collaborators handed in by HudLayer (the SAME instances it holds) ---
var _band_labor: HudBandLaborState = null
var _topbar: FactionReadouts = null
## The HUD CanvasLayer, so this `RefCounted` has a node to parent the panel into.
var _host: Node = null
## The room the card is bounded by — the HUD's `FloatingRoom`. See `ProductionController`.
var _stage: StageController = null

var _panel: KnowledgePanel = null
var _open: bool = false

## VIEW state, and it is deliberately not snapshot state: which node the player is reading and which
## tab or pill they set survive a turn tick, exactly as the crafting ledger's fold state does.
var _selected: String = ""
## The left list's pick: `TAB_NOW`, or an area's own key. **The screen opens on Now.**
var _tab: StringName = HudKnowledgeVocab.TAB_NOW
## The header pill that is on, `PILL_NONE` when none is. While one is on it REPLACES the middle with
## its list across every area; clearing it or picking any tab returns to the tab.
var _pill: StringName = HudKnowledgeVocab.PILL_NONE

# --- The craft catalogues, forwarded from the same `Main` call the Production overlay is fed by ---
var _recipes: Array = []
var _craft_knowledge: Array = []

## "No snapshot has been observed yet." A real turn is `>= 0` — `HudBandLaborState._current_turn`
## starts at `-1` and the sim's first turn is 0 — so the sentinel has to sit outside that range.
const UNSEEN_TURN := -2
var _diff_turn: int = UNSEEN_TURN
## The knowledge keys that were already known when the CURRENT turn began, and the ones that finished
## during it. Both are `{key: true}` sets.
var _known_at_turn_start: Dictionary = {}
var _learned_this_turn: Dictionary = {}
## Every knowledge key the roster has EVER carried, `{key: true}` — the per-KEY "no prior value"
## test. A key missing from here is a section that has only just arrived (see the class docstring on
## the dispatch order), never something the faction just learned. Never pruned: a track that drops
## out of a later snapshot has still been seen, and meeting it again is not learning it.
var _seen_keys: Dictionary = {}

## The snapshot's `army_learning`, the whole of the Unit sizes domain. Replaced by each snapshot that
## carries it; cleared on a world boundary.
var _army_learning: Dictionary = {}

## How the current `_diff_turn` was ENTERED: `true` by the seed (the first observation of a world, which
## may be a load whose sections arrive one by one), `false` by a turn transition.
var _diff_turn_seeded: bool = false

func setup(host: Node, band_labor: HudBandLaborState, topbar: FactionReadouts,
		stage: StageController) -> void:
	_host = host
	_band_labor = band_labor
	_topbar = topbar
	_stage = stage

## The world's recipe book and each faction's craft knowledge, forwarded from
## `HudLayer.update_crafting_catalogues` — the SAME call `ProductionController.set_catalogues`
## takes. Two readers of one wire field rather than a copy: this panel needs `recipes` for the
## "made of it" join and `craft_knowledge` for the CRAFT row, and re-deriving either would be a
## second answer to a question the Production overlay already asks.
##
## A non-Array is ignored (the last value stands), matching every other catalogue setter — a delta
## carries a section only when it changed, so absence means unchanged and never "the world has none".
func set_catalogues(recipes: Variant, craft_knowledge: Variant) -> void:
	if recipes is Array:
		_recipes = recipes
	if craft_knowledge is Array:
		_craft_knowledge = craft_knowledge
	if is_open():
		render()

## The `army_learning` section, forwarded from `HudLayer.update_army_learning` (the order of battle
## reads the same dictionary). A non-Dictionary is ignored: a delta carries a section only when it changed.
## It only stores and renders: `HudLayer._refresh_knowledge_readouts` drives the diff roll, which is
## the one detector of what was learned this turn.
func set_army_learning(learning: Variant) -> void:
	if not (learning is Dictionary):
		return
	_army_learning = learning
	if is_open():
		render()

## Open the screen, or close it if it is already open — the launch button is a toggle, like every
## other panel this HUD hangs off a header glyph.
func toggle() -> void:
	if is_open():
		# Held BEHIND another surface: the launcher brings it forward rather than closing what is not in view.
		if _stage != null and not _stage.is_showing(HudStageVocab.ID_KNOWLEDGE):
			_stage.bring_forward(HudStageVocab.ID_KNOWLEDGE)
			return
		close()
		return
	open()

## **OPENING CLEARS THE PIP by clearing what the pip counts? NO — it does not, and that is
## deliberate.** §4 says the pip "clears when the screen is opened"; what actually clears an unspent
## count is USING the knowledge, and a pip that went quiet on a look would tell the player they had
## dealt with something they had not. The count is derived fresh every render (`unspent_count`), so it
## goes away exactly when a source starts standing on the discovery — which is the honest trigger and
## the one the state's own definition already gives.
func open() -> void:
	_open = true
	_present()
	render()

## Hand the panel to the stage (appended and shown, or brought forward when already held).
func _present() -> void:
	_ensure_panel()
	_stage.show_work(HudStageVocab.ID_KNOWLEDGE, _panel, HudStageVocab.TITLE_KNOWLEDGE, close)

## **OPEN ON A GIVEN FILTER — the entry point the turn orb's knowledge row takes**
## (`docs/plan_knowledge_screen.md` §5). A row that says *"Penning learned"* has to land the player
## on the list holding it — `New this turn` — and the live filter is CONTROLLER state that survives a
## turn tick, so `open()` alone would reopen on whatever the player last set and leave them hunting
## for the discovery the row just named.
##
## **IT OPENS, IT NEVER TOGGLES.** The launcher glyph is a toggle because pressing it is *"show me /
## hide it"*; pressing an attention row is *"take me to this"*, and a press that CLOSED the screen
## because it happened to be open already would answer a question nobody asked. `render()` runs either
## way, so an already-open panel re-draws on the new filter rather than keeping the old one.
##
## The selection depends on the form. The wide one shows the list beside the reading, so the selection is kept:
## a filter is a question about the list, not about the node being read. The tight one covers the list with the
## reading, so the selection is cleared and the asked-for list is what shows.
##
## ⛔ **IT FORCES OPEN, AND ROUTING IT THROUGH THE TOGGLE WOULD BE A BUG.** Now that selection toggles,
## an external open that went through `_on_node_selected` would CLOSE the row in the one case where the
## player already had that exact knowledge open — which is the one case where the orb's row appears to
## do nothing. `_open = true` and the key untouched is the whole contract.
##
## **THE ORB HANDS OVER A FILTER, AND THIS MAPS IT TO A VIEW**: `FILTER_NEW` (the freshly-learned row)
## opens the Now tab, where *Learned this turn* is the first section; `FILTER_READY` opens the
## Ready-to-use pill; `FILTER_KNOWN` and `FILTER_LEARNING` open their pills. A hand-over is a
## RE-PRESENTATION of the screen, so it starts from a clean view either way.
func open_on_filter(filter: StringName) -> void:
	if filter == HudKnowledgeVocab.FILTER_NEW:
		_tab = HudKnowledgeVocab.TAB_NOW
		_pill = HudKnowledgeVocab.PILL_NONE
	else:
		_pill = filter
	_open = true
	_present()
	# A hand-over asks for a LIST, which the tight form can only show with the reading put away.
	if _panel.is_tight():
		_selected = ""
	render()

func close() -> void:
	if _stage != null and _stage.is_open(HudStageVocab.ID_KNOWLEDGE):
		_stage.close(HudStageVocab.ID_KNOWLEDGE)
		return
	_open = false
	if _panel != null and is_instance_valid(_panel):
		_panel.dismiss()

func is_open() -> bool:
	return _open and _panel != null and is_instance_valid(_panel) and _panel.is_open()

## Keep the screen live as tracks advance and sources are improved turn to turn. Called from the same
## per-snapshot seam that refreshes the Band/City dock, so the two surfaces are never a turn apart.
##
## **THE DIFF RUNS WHETHER OR NOT THE PANEL IS OPEN**, because the pip is on the Band/City header and
## has to be right on a turn the player never opened the screen — and because a diff that only ran
## while open would compare against a baseline from whenever it was last looked at.
func refresh_snapshot() -> void:
	_update_learned_this_turn()
	if _open:
		render()

## Rebuild the panel against the live model.
##
## **THE VIEW IS NORMALISED AGAINST THE LIVE ROSTER HERE, so no seam can forget it**: a tab whose area
## has left the roster falls back to Now, and a pill whose count has dropped to nothing is turned off
## (a pill with nothing in it is not clickable, so a view of it would be a list of nothing).
func render() -> void:
	if not _open or _band_labor == null:
		return
	_ensure_panel()
	var grouped := areas()
	var roster := KnowledgeRoster.flatten_areas(grouped)
	if _tab != HudKnowledgeVocab.TAB_NOW and not _has_area(grouped, _tab):
		_tab = HudKnowledgeVocab.TAB_NOW
	if _pill != HudKnowledgeVocab.PILL_NONE and KnowledgeRoster.count_matching(roster, _pill) == 0:
		_pill = HudKnowledgeVocab.PILL_NONE
	_panel.render({
		KnowledgePanel.PAYLOAD_AREAS: grouped,
		KnowledgePanel.PAYLOAD_SELECTED: _selected,
		KnowledgePanel.PAYLOAD_TAB: _tab,
		KnowledgePanel.PAYLOAD_PILL: _pill,
	})

func _has_area(grouped: Array, key: StringName) -> bool:
	for area_variant in grouped:
		if area_variant is Dictionary and StringName(String((area_variant as Dictionary).get(
				HudKnowledgeVocab.AREA_KEY, ""))) == key:
			return true
	return false

## WORLD BOUNDARY (`HudLayer.reset_world_state`). The screen closes and the turn diff is dropped: a
## new world restarts the turn counter and re-teaches every track, so a baseline from the previous
## world would report the new one's first discoveries as already-known — or, worse, the old world's
## as new.
func reset_world_state() -> void:
	close()
	_selected = ""
	_tab = HudKnowledgeVocab.TAB_NOW
	_pill = HudKnowledgeVocab.PILL_NONE
	_diff_turn = UNSEEN_TURN
	_diff_turn_seeded = false
	_known_at_turn_start.clear()
	_learned_this_turn.clear()
	_seen_keys.clear()
	_army_learning = {}

## **THE LAUNCHER'S PIP.** How many discoveries the faction has earned and nothing is using. Derived
## fresh, never latched — see `open()`.
##
## Answerable with the panel CLOSED and never built, which is the point: the pip is what tells a
## player there is something on a screen they have not opened.
func unspent_count() -> int:
	return unspent_count_of(nodes())

## The same count over a roster the CALLER already built. `HudLayer` asks two questions of one
## snapshot — the pip's number and the orb's row — and building `nodes()` for each is a second walk
## of the faction's patches, herds, kit and bench for one answer. Same expression either way, so the
## two entry points cannot drift.
static func unspent_count_of(roster: Array) -> int:
	return KnowledgeRoster.count_matching(roster, HudKnowledgeVocab.FILTER_READY)

## **THE FLATTENED ROSTER — ONE DERIVATION, THREE READERS.** The rows draw it, the launcher's pip
## counts it, and the orb's knowledge producer is built off it
## (`AttentionController.knowledge_attention`). Exposed rather than re-derived per reader because the
## walk behind it resolves the faction's patches, herds, kit and bench — so a second call is both a
## second cost and a second chance for two surfaces to answer differently about one discovery.
func nodes() -> Array[Dictionary]:
	return KnowledgeRoster.flatten(domains())

## The roster the panel draws and the pip counts, built off one model so the two cannot disagree.
## Public because every assertion in the harness asks it rather than reading a Label back.
func domains() -> Array[Dictionary]:
	return KnowledgeRoster.build_domains(model())

## **THE DOMAINS GATHERED UNDER THEIR SUBJECT AREAS** — what the screen draws, one level above
## `domains()`. The model is built ONCE and both halves read it, so the rows and the heading order
## can never describe different snapshots.
##
## `domains()` and `nodes()` keep working unchanged: the launcher's pip and the orb's producer count
## NODES, and grouping them changes nothing about how many there are.
func areas() -> Array[Dictionary]:
	var live := model()
	return KnowledgeRoster.group_areas(KnowledgeRoster.build_domains(live),
		live.get(KnowledgeRoster.MODEL_AREA_ORDER, []))

## The inputs `KnowledgeRoster` derives from. Public for the harness, which needs to stage a model and
## check the verdict without a HUD.
func model() -> Dictionary:
	var bands := _band_labor.player_bands() if _band_labor != null else []
	return {
		KnowledgeRoster.MODEL_LADDER_ROSTER: _topbar.ladder_knowledge() if _topbar != null else [],
		KnowledgeRoster.MODEL_LADDER_RUNGS: _topbar.ladder_rungs() if _topbar != null else [],
		KnowledgeRoster.MODEL_TRACKS: _topbar.faction_tracks(HudConst.PLAYER_FACTION_ID) \
			if _topbar != null else {},
		KnowledgeRoster.MODEL_PRACTICE: _topbar.faction_practice(HudConst.PLAYER_FACTION_ID) \
			if _topbar != null else {},
		KnowledgeRoster.MODEL_CRAFT_KNOWLEDGE: _player_craft_knowledge(),
		KnowledgeRoster.MODEL_PATCHES: _owned_patches(),
		KnowledgeRoster.MODEL_HERDS: _worked_herds(bands),
		KnowledgeRoster.MODEL_ROADS: _kept_roads(bands),
		KnowledgeRoster.MODEL_DEPOSITS: _worked_deposits(bands),
		KnowledgeRoster.MODEL_TILE_IMPROVEMENTS: _crewed_tile_improvements(bands),
		KnowledgeRoster.MODEL_DRY_FIELDS: _dry_fields(),
		KnowledgeRoster.MODEL_RECIPES: _recipes,
		KnowledgeRoster.MODEL_OWNED_ITEMS: _owned_items(bands),
		KnowledgeRoster.MODEL_OWNED_MATERIALS: _owned_materials(bands),
		KnowledgeRoster.MODEL_BENCH_RECIPES: _bench_recipes(bands),
		KnowledgeRoster.MODEL_LEARNED_THIS_TURN: _learned_this_turn,
		KnowledgeRoster.MODEL_AREA_ORDER: _topbar.ladder_areas() if _topbar != null else [],
		KnowledgeRoster.MODEL_CONTACT_LESSONS: _topbar.contact_lessons() if _topbar != null else [],
		KnowledgeRoster.MODEL_SEDENTARIZATION: _topbar.faction_sedentarization() if _topbar != null else {},
		KnowledgeRoster.MODEL_ARMY_LEARNING: _army_learning,
	}

## The panel node, for the harnesses. `null` until the screen has been opened once.
func panel() -> KnowledgePanel:
	return _panel

## What finished during the current turn — for the harness, and for Slice C's attention producer.
func learned_this_turn() -> Dictionary:
	return _learned_this_turn

# ---- wiring -----------------------------------------------------------------

func _ensure_panel() -> void:
	if _panel != null and is_instance_valid(_panel):
		return
	_panel = KnowledgePanel.new()
	_host.add_child(_panel)
	_panel.closed.connect(close)
	_panel.node_selected.connect(_on_node_selected)
	_panel.pill_selected.connect(_on_pill_selected)
	_panel.pill_cleared.connect(_on_pill_cleared)
	_panel.tab_selected.connect(_on_tab_selected)
	_panel.back_to_list_requested.connect(close_detail)

## **SELECTION IS A TOGGLE, AND IT NEEDS NO NEW STATE** (`docs/plan_knowledge_rows.md` §4).
## `PAYLOAD_SELECTED` is a knowledge key whose EMPTY STRING already means *nothing is selected* — the
## panel mounts the detail block empty for it — so a toggle is "set the key, or set it back to
## empty" and there is nothing to remember about whether a reading is open.
##
## Pressing the OPEN knowledge closes it; pressing a different one MOVES the reading. **Only one is
## ever open**, and that is not fussiness: several at once would make the panel's height a function
## of how much the player had poked at it, on a card centred in its room — so it would grow in BOTH
## directions from the middle of the screen on every click.
func _on_node_selected(key: String) -> void:
	_selected = "" if key == _selected else key
	render()

## Close the open reading, answering whether there WAS one. `false` is what lets `Main`'s ESC chain
## fall through to the pause menu on a screen with nothing selected — the plan says Escape closes the
## reading and says nothing about closing the screen.
func close_detail() -> bool:
	if _selected == "":
		return false
	_selected = ""
	render()
	return true

## Is a reading in view? The ESC chain's claim test. The reading is asked of the SELECTION rather than of the
## panel's tree (a screen that is shut has none, whatever it last rendered), and only the screen in front claims the
## key: behind another tab, or stepped aside for a map pick, Esc belongs to what the player can see.
func is_detail_open() -> bool:
	return is_open() and _selected != "" and _stage.is_showing(HudStageVocab.ID_KNOWLEDGE) \
		and not _stage.is_suspended()

## In the tight form an open reading covers the list, so a press that names a list must put it away
## or it looks like nothing happened. The wide form shows both and keeps the selection.
func _leave_covering_reading() -> bool:
	if _selected == "" or _panel == null or not _panel.is_tight():
		return false
	_selected = ""
	return true

## **A PILL WAS PRESSED**: pressing the one that is on turns it off, which returns to the tab.
func _on_pill_selected(key: StringName) -> void:
	# Out of a reading, the pill already on returns to ITS list rather than turning off.
	if _leave_covering_reading():
		_pill = key
	else:
		_pill = HudKnowledgeVocab.PILL_NONE if _pill == key else key
	render()

## The pill view's own ✕ Clear.
func _on_pill_cleared() -> void:
	_pill = HudKnowledgeVocab.PILL_NONE
	render()

## **A TAB WAS PICKED**, which also ends any pill view — picking a tab always shows that tab.
func _on_tab_selected(key: StringName) -> void:
	_leave_covering_reading()
	_tab = key
	_pill = HudKnowledgeVocab.PILL_NONE
	render()

# ---- the turn diff ----------------------------------------------------------

## Roll the "new this turn" set forward. See the class docstring for why a key the roster has never
## carried before seeds the baseline and reports nothing, and why that test is per KEY.
##
## ONE walk of the roster answers both questions this pass asks — which keys are KNOWN, and which
## keys are PRESENT at all. Taken off the roster rather than off the two wire vectors, so the diff and
## the rows can never disagree about what "known" means (a craft's `known` flag is not the
## ladder's `>= KNOWLEDGE_COMPLETE`, and re-deriving either here would be a third reading of one
## question); taken off ONE walk, because building it twice is both a second cost and a second chance
## for the two sets to describe different rosters.
func _update_learned_this_turn() -> void:
	var turn := _band_labor.current_turn() if _band_labor != null else UNSEEN_TURN
	var known_now := {}
	var first_seen := {}
	for node in KnowledgeRoster.flatten(KnowledgeRoster.build_domains(_diff_model())):
		var key := String(node[HudKnowledgeVocab.NODE_KEY])
		if String(node.get(HudKnowledgeVocab.NODE_STATE, "")) == HudKnowledgeVocab.NODE_STATE_KNOWN:
			known_now[key] = true
		if not _seen_keys.has(key):
			first_seen[key] = true
			_seen_keys[key] = true
	if _diff_turn == UNSEEN_TURN:
		_known_at_turn_start = known_now
		_learned_this_turn = {}
		_diff_turn = turn
		_diff_turn_seeded = true
		return
	if turn == _diff_turn:
		# **THE RULE: A SEED TURN FOLDS; A TRANSITION TURN STILL ANNOUNCES.** A second pass inside one
		# turn (an optimistic reconcile, a re-render) must not wipe what the turn has taught, so
		# `_learned_this_turn` is never cleared on this path.
		#
		# **ENTERED BY THE SEED, anything that becomes known while the turn number has not moved is a
		# SECTION ARRIVING, never a discovery**, so every known key is folded into the baseline. That
		# fold is over EVERY known key, and restricting it to keys seen for the FIRST time is what
		# shipped the "learned" storm after a load: `Main._apply_snapshot` dispatches the ladder's
		# ROSTER (a per-world constant, line ~752) before the faction's PROGRESS row (~759), and both
		# refresh the readouts, so on the first frame of a loaded world the diff rolled once against a
		# model that declared all seven knowledges and carried progress for none. The progress row
		# landed a moment later on the SAME turn, but by then those keys were no longer first-seen,
		# the fold skipped them, and the next tick announced "Cultivation learned", "Seed Selection
		# learned" and "Herding learned" for tracks finished forty turns ago. A new game hides it: its
		# tracks are all 0.0, so the empty baseline is the truth. Reported from play against
		# `thirdsave.shdw` (turn 71).
		#
		# **ENTERED BY A TRANSITION, a later section is still THIS turn's news.** The sim resolves
		# discoveries at the boundary and `Main` dispatches the sections one by one within the one
		# frame: the ladder and intensification sections roll the diff first, and the crafting
		# catalogues and `army_learning` land after it, on the same turn. A key seen BEFORE this pass,
		# known now and absent from the turn's baseline, is therefore a discovery: it joins
		# `_learned_this_turn` and the baseline. A key seen for the first time still folds silently.
		for key in known_now:
			if not _diff_turn_seeded and not first_seen.has(key) and not _known_at_turn_start.has(key):
				_learned_this_turn[key] = true
			_known_at_turn_start[key] = true
		return
	var fresh := {}
	for key in known_now:
		# A key the roster is carrying for the FIRST time is a section that has just arrived, not a
		# discovery — there is no prior value of it to have changed. The `_known_at_turn_start`
		# assignment below folds it into the baseline, so it is judged normally from here on.
		if first_seen.has(key):
			continue
		if not _known_at_turn_start.has(key):
			fresh[key] = true
	_learned_this_turn = fresh
	_known_at_turn_start = known_now
	_diff_turn = turn
	_diff_turn_seeded = false

## The model WITHOUT the turn diff — what `_known_keys` builds its roster from. It exists to break the
## cycle: `model()` carries `_learned_this_turn`, which is what this pass is computing.
##
## Only `NODE_STATE` is read off the result, and nothing in the source scans can change a state, so
## the empty pools are free rather than a shortcut: a track is known because its meter says so.
func _diff_model() -> Dictionary:
	return {
		# **THE ROSTER IS NOT OPTIONAL HERE.** It is the DECLARATION of what nodes exist, so a diff
		# walked without it would see no ladder nodes at all — and `_seen_keys` would never learn
		# them, which is a diff that can never report a ladder discovery.
		KnowledgeRoster.MODEL_LADDER_ROSTER: _topbar.ladder_knowledge() if _topbar != null else [],
		KnowledgeRoster.MODEL_LADDER_RUNGS: _topbar.ladder_rungs() if _topbar != null else [],
		KnowledgeRoster.MODEL_TRACKS: _topbar.faction_tracks(HudConst.PLAYER_FACTION_ID) \
			if _topbar != null else {},
		KnowledgeRoster.MODEL_CRAFT_KNOWLEDGE: _player_craft_knowledge(),
		# The area order rides here for the reason the roster does — the two model builders describe
		# ONE world — even though the diff walks nodes and never groups them. Grouping changes no
		# node's state, so it can take no part in what finished this turn.
		KnowledgeRoster.MODEL_AREA_ORDER: _topbar.ladder_areas() if _topbar != null else [],
		# The unit sizes are nodes of this roster, so the diff must walk them too.
		KnowledgeRoster.MODEL_ARMY_LEARNING: _army_learning,
	}

# ---- resolving the faction's sources ----------------------------------------

## The road tiles the player's OWN BANDS KEEP. **A road's keeper is a BAND, not a faction**, so the
## join is against the player's own roster — and `has_keeper` is read before the id, because `0` is a
## real `BandId` and the bool is the field that answers.
##
## **A ROAD NOBODY KEEPS IS NOT OURS**, whatever rung it holds: the whole free floor has no keeper, and
## a worn trail on the doorstep is not evidence that anybody has learned Roadbuilding.
func _kept_roads(bands: Array) -> Array:
	var kept: Array = []
	if _band_labor == null:
		return kept
	var ours := {}
	for band_variant in bands:
		if band_variant is Dictionary:
			ours[int((band_variant as Dictionary).get("band_id", HudConst.NO_BAND_ID))] = true
	for road_variant in _band_labor.roads():
		if not (road_variant is Dictionary):
			continue
		var road: Dictionary = road_variant
		if not HudRouteVocab.has_keeper(road):
			continue
		if ours.has(HudRouteVocab.keeper_band_id_of(road)):
			kept.append(road)
	return kept

## **THE DEPOSITS THE FACTION'S OWN BANDS WORK.** A deposit row carries no owner, so — as with a herd — the
## band's own labor is the attribution: an `extract` assignment names a tile and a material, which is the
## working's identity, and that pair is joined to the LIVE `deposits` row. De-duplicated on the pair, since two
## bands may cut one working.
func _worked_deposits(bands: Array) -> Array:
	var worked: Array = []
	var seen := {}
	if _band_labor == null:
		return worked
	for band_variant in bands:
		if not (band_variant is Dictionary):
			continue
		for assignment_variant in HudBandLaborState.labor_assignments_of(band_variant as Dictionary):
			if not (assignment_variant is Dictionary):
				continue
			var assignment: Dictionary = assignment_variant
			if String(assignment.get("kind", "")).to_lower() != HudConst.LABOR_KIND_EXTRACT:
				continue
			var x := int(assignment.get("target_x", -1))
			var y := int(assignment.get("target_y", -1))
			var material := String(assignment.get("material", ""))
			var key := "%d,%d:%s" % [x, y, material]
			if seen.has(key):
				continue
			var deposit := _band_labor.find_deposit(x, y, material)
			if deposit.is_empty():
				continue
			seen[key] = true
			worked.append(deposit)
	return worked

## **THE TILE IMPROVEMENTS THE FACTION'S BANDS CREW** (a monument, a storage pit): the `tile` assignment names
## a tile and a branch, joined to the live `tile_improvements` row. Only a row that has a standing
## improvement joins (a crew on bare ground has no row), de-duplicated on the pair.
func _crewed_tile_improvements(bands: Array) -> Array:
	var crewed: Array = []
	var seen := {}
	if _band_labor == null:
		return crewed
	for band_variant in bands:
		if not (band_variant is Dictionary):
			continue
		for assignment_variant in _band_labor.tile_assignments_of(band_variant as Dictionary):
			var assignment: Dictionary = assignment_variant
			var x := int(assignment.get("target_x", -1))
			var y := int(assignment.get("target_y", -1))
			var branch := String(assignment.get("branch", ""))
			var key := "%d,%d:%s" % [x, y, branch]
			if seen.has(key):
				continue
			var row := _band_labor.tile_improvement_at(x, y, branch)
			if row.is_empty():
				continue
			seen[key] = true
			crewed.append(row)
	return crewed

## The faction's owned FIELDS (a patch standing at-or-above `sow`) on ground with no fresh water (the sim's
## `tile_is_fresh_watered`: own tile, a river edge, or a neighbour) — what Worked Land is used on.
func _dry_fields() -> Array:
	var dry: Array = []
	# No terrain tags ingested yet = water is UNKNOWN, not absent: count nothing rather than every field.
	if _band_labor == null or not _band_labor.has_terrain_tags():
		return dry
	for patch in _owned_patches():
		if not SourceForecast.improvement_is_done(patch, HudComposeVocab.BARE_FORECAST_PREFIX,
				SourceForecast.IMPROVEMENT_SOW):
			continue
		if not _band_labor.tile_has_fresh_water(int(patch.get("x", -1)), int(patch.get("y", -1))):
			dry.append(patch)
	return dry

## The faction's OWN forage patches. **Ownership is the patch's own `owner` field**, which is what
## makes an assignment-free scan attributable and what stops this counting a rival's tended ground.
func _owned_patches() -> Array:
	var owned: Array = []
	if _band_labor == null:
		return owned
	var lookup := _band_labor.forage_patch_lookup()
	for tile_key in lookup:
		var patch_variant: Variant = lookup[tile_key]
		if not (patch_variant is Dictionary):
			continue
		var patch: Dictionary = patch_variant
		if not bool(patch.get("has_owner", false)) \
				or int(patch.get("owner", -1)) != HudConst.PLAYER_FACTION_ID:
			continue
		owned.append(patch)
	return owned

## The herds the faction's bands WORK, resolved through their own hunt assignments — a herd carries no
## owner field client-side, so this walk IS the ownership test. De-duplicated by herd id: two bands
## may hunt one herd, and a herd counted twice would inflate the "stands on it" count on the detail
## pane without changing any verdict, which is exactly the kind of wrong number nobody notices.
func _worked_herds(bands: Array) -> Array:
	var herds: Array = []
	var seen := {}
	if _band_labor == null:
		return herds
	for band_variant in bands:
		if not (band_variant is Dictionary):
			continue
		for assignment_variant in HudBandLaborState.labor_assignments_of(band_variant as Dictionary):
			if not (assignment_variant is Dictionary):
				continue
			var assignment: Dictionary = assignment_variant
			if String(assignment.get("kind", "")).to_lower() != SourceForecast.LABOR_KIND_HUNT:
				continue
			var herd_id := String(assignment.get("fauna_id", ""))
			if herd_id == "" or seen.has(herd_id):
				continue
			# Herds MIGRATE, so the LIVE dict is the authority on this one — never the assignment's
			# launch-time copy.
			var herd := _band_labor.find_world_herd(herd_id)
			if herd.is_empty():
				continue
			seen[herd_id] = true
			herds.append(herd)
	return herds

## `{item_id: count}` over every player band. **`count`, never `remaining`** — the Production overlay's
## own ownership rule: a batch that runs out of units is REMOVED, so a worn-out item and one never
## made both read `remaining 0`.
func _owned_items(bands: Array) -> Dictionary:
	var owned := {}
	for band_variant in bands:
		if not (band_variant is Dictionary):
			continue
		for batch_variant in (band_variant as Dictionary).get(
				HudCraftingVocab.BAND_EQUIPMENT_BATCHES_KEY, []):
			if not (batch_variant is Dictionary):
				continue
			var batch: Dictionary = batch_variant
			var item_id := String(batch.get(HudCraftingVocab.EQUIPMENT_ITEM_ID_KEY, ""))
			if item_id == "":
				continue
			owned[item_id] = int(owned.get(item_id, 0)) \
				+ int(batch.get(HudCraftingVocab.EQUIPMENT_COUNT_KEY, 0))
	return owned

## `{material_id: amount}` over every player band — the pile a craft's STOCK recipes make, which is
## the other half of "your people are holding something made of it".
func _owned_materials(bands: Array) -> Dictionary:
	var owned := {}
	for band_variant in bands:
		if not (band_variant is Dictionary):
			continue
		for batch_variant in (band_variant as Dictionary).get(
				HudCraftingVocab.BAND_MATERIAL_BATCHES_KEY, []):
			if not (batch_variant is Dictionary):
				continue
			var batch: Dictionary = batch_variant
			var material_id := String(batch.get(HudCraftingVocab.BATCH_MATERIAL_ID_KEY, "")).strip_edges()
			if material_id == "":
				continue
			owned[material_id] = float(owned.get(material_id, 0.0)) \
				+ float(batch.get(HudCraftingVocab.BATCH_AMOUNT_KEY, 0.0))
	return owned

## The recipe ids the player bands' benches are working right now: every order the sim has staffed or
## holds items in flight for (#873 — the bench works several orders at once). An order still waiting
## with nothing drawn contributes nothing here.
func _bench_recipes(bands: Array) -> Array:
	var running: Array = []
	for band_variant in bands:
		if not (band_variant is Dictionary):
			continue
		var bench_variant: Variant = (band_variant as Dictionary).get(
			HudCraftingVocab.BAND_BENCH_KEY, {})
		if not (bench_variant is Dictionary):
			continue
		for order_variant in (bench_variant as Dictionary).get(HudCraftingVocab.BENCH_ORDERS_KEY, []):
			if not (order_variant is Dictionary):
				continue
			var order: Dictionary = order_variant
			var staffed := int(order.get(HudCraftingVocab.ORDER_CREW_AT_TOOL_KEY, 0)) \
				+ int(order.get(HudCraftingVocab.ORDER_CREW_BY_HAND_KEY, 0)) > 0
			if not staffed and not bool(order.get(HudCraftingVocab.ORDER_DRAWN_KEY, false)):
				continue
			var recipe_id := String(order.get(HudCraftingVocab.ORDER_RECIPE_ID_KEY, "")).strip_edges()
			if recipe_id != "" and not running.has(recipe_id):
				running.append(recipe_id)
	return running

## The player's own craft tracks. **The wire now carries the VIEWER's alone** — `craftKnowledge` joined
## the viewer-scoped sections when a published frame became one viewer's view
## (`.claude/rules/core_sim/factions.md` → "Which frame sections are viewer-scoped"), exactly as the
## sedentarization and intensification vectors did. This filter is therefore defence in depth rather
## than the boundary: it is kept because a rail quoting another people's Tanning is a disclosure the
## client should refuse on its own account, not only because the server declines to send it.
func _player_craft_knowledge() -> Array:
	var tracks: Array = []
	for track_variant in _craft_knowledge:
		if not (track_variant is Dictionary):
			continue
		var track: Dictionary = track_variant
		if int(track.get(HudCraftingVocab.CRAFT_KNOWLEDGE_FACTION_KEY, -1)) == HudConst.PLAYER_FACTION_ID:
			tracks.append(track)
	return tracks
