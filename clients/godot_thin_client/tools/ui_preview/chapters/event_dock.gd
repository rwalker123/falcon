extends RefCounted

## The event dock: rungs, channels, insets and the pinned alert.
##
## One chapter of the `ui_preview` state walk, run in the order `ui_preview.gd`'s `CHAPTERS`
## lists it. **The order is load-bearing** — states render into one long-lived `HudLayer`, so a
## chapter moved is a set of frames changed. See `.claude/rules/client/test-harnesses.md`.

## The checkpoints this chapter owes the walk — assertions made plus frames saved, as a FLOOR.
## See `ui_preview.gd`'s `CHAPTER_EXPECTED_CHECKPOINTS` for what it catches and why it lives here.
const EXPECTED_CHECKPOINTS := 181

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const WorldFx := preload("res://tools/ui_preview/fixtures_world.gd")

## The `ui_preview` harness node: the HUD under test, plus `_settle` / `_save` / `_assert_hud`.
var h

## Injected for the `event_dock_*` block at the end of the run and freed again. Like the band panel
## it is its OWN CanvasLayer (not part of `HudLayer.tscn`), so it exists only for the states that
## judge it and cannot leak a reserved strip into the other 200-odd frames.
const EVENT_DOCK_SCENE := preload("res://src/ui/EventDockPanel.tscn")

## The CANVAS every frame is composed in, which is NOT the window: `project.godot` stretches
## `canvas_items` from a 1920-wide base with an `expand` aspect, so a control's own geometry is in
## these units while the PNG is in `PREVIEW_CANVAS_SIZE`. The event dock's width cap is a canvas
## number, so the narrow-case assertion has to compare against this one.
const PREVIEW_CANVAS_SIZE_BASE := Vector2i(1920, 1152)


## A pale sand/snow tone for the ONE state that renders the event bar over bright ground. The strip
## overlays live map now, and every other frame in this set puts it on a near-black backdrop, so its
## opacity has never been tested against anything. Not a real terrain sample — the point is a
## worst-case bright field behind the rows, and a screenshot of actual desert would be less extreme.
const BRIGHT_TERRAIN_COLOR := Color(0.90, 0.86, 0.76)




## The largest bar the dock offers, referenced rather than written as a 4 so the state and the
## panel's own `RECENT_COUNT_MAX` cannot drift.
const EVENT_DOCK_MAX_ROWS := EventDockPanel.RECENT_COUNT_MAX

## Sub-pixel slack for the co-edge rect claims. The offset and the panel's reserved size are the SAME
## float, so the two rects meet exactly — but they are read back through two CanvasLayers' global
## transforms, and an equality on a transformed float is a trap. Small enough that a real overlap (a
## whole strip, ≥ `COLLAPSED_SIZE`) can never hide inside it.
const CO_EDGE_RECT_EPSILON := 0.5
## A room far narrower than the events usually get.
const NARROW_PROBE_WIDTH := 480.0

## How many `battle_ended` rows the fixture carries on turn 47 — TWO, deliberately identical apart
## from `seq`. This is the number the old signature de-duplication answered 1 to.
const EVENT_DOCK_DUPLICATE_RAIDS := 2

## How many retained events of one kind the dock is holding — read off its own accumulator, since the
## claim is about DE-DUPLICATION and a rendered row count would also be filtered by the detail floor.
func _preview_event_kind_count(dock: EventDockPanel, kind: String) -> int:
	var count := 0
	for event in dock._events:
		if String(event["kind"]) == kind:
			count += 1
	return count

func _preview_event_channels_all_on(dock: EventDockPanel) -> bool:
	for channel in HudEventVocab.CHANNEL_ORDER:
		if not bool(dock._channels.get(String(channel), false)):
			return false
	return true

## A scratch `narrative.cfg` that EXISTS and carries another panel's section, but no `[events]` —
## the shape every upgrading player's file has on first launch into this build.
func _write_event_prefs_without_section() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("hud_panels", "legend_suppressed", true)
	cfg.save(EventDockPanel.config_path())

func _write_event_prefs_with_channels(channels: Array) -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("hud_panels", "legend_suppressed", true)
	cfg.set_value("events", "channels", channels)
	cfg.save(EventDockPanel.config_path())

## `rendered` reads the label the dock would DRAW (`_row_label`, i.e. after the band substitution)
## rather than the raw one it stored. The band-label assertions have to ask the rendered one — the
## substitution is deliberately a render-time resolution, so a raw read would pass on a dock that
## never re-labels anything.
func _preview_event_label_count(dock: EventDockPanel, label: String, rendered: bool = false) -> int:
	var count := 0
	for event in dock._events:
		var found: String = dock._row_label(event) if rendered else String(event["label"])
		if found == label:
			count += 1
	return count

## The same count over the FILTERED pool — everything the current detail floor and channel toggles
## admit. It is the strongest surface an ignored kind could still leak onto without being drawn, and
## it is asked ONLY beside a positive companion, so "nothing is visible" cannot pass for "the ignored
## row is not visible".
func _preview_visible_label_count(dock: EventDockPanel, label: String) -> int:
	var count := 0
	for event in dock._visible_events():
		if String(event["label"]) == label:
			count += 1
	return count

## What `_preview_event_rung` answers for a label the dock is not holding — a value no rung can take,
## so an absent row fails its claim instead of accidentally matching one.
const EVENT_DOCK_RUNG_ABSENT := ""

## The rung one RETAINED row resolved to. Read off the accumulator, where `_append` stamped it, so the
## claim is about the RUNG ITSELF and not about whichever floor the dock happens to be drawing — a
## row rendered at the wrong importance looks perfectly right in a frame that renders everything.
func _preview_event_rung(dock: EventDockPanel, label: String) -> String:
	for event in dock._events:
		if String(event["label"]) == label:
			return String(event["rung"])
	return EVENT_DOCK_RUNG_ABSENT

## Every `Work tab` link the dock has DRAWN, across the bar and the expanded log. A BUTTON walk rather
## than `_preview_dock_labels`' Label one, deliberately: what is under test is that the row offers a
## PRESS, and a `Label` reading `Work tab` would satisfy any text search while doing nothing at all.
func _preview_dock_work_links(dock: EventDockPanel) -> Array[Button]:
	var found: Array[Button] = []
	var stack: Array[Node] = [dock._rows, dock._log_body]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node == null:
			continue
		for child in node.get_children():
			stack.append(child)
		if node is Button and (node as Button).text == HudEventVocab.WORK_TAB_LINK_TEXT:
			found.append(node as Button)
	return found

## The ink one drawn row's message wears, read off the render: the rung's whole mark on screen.
func _preview_dock_row_ink(dock: EventDockPanel, label: String) -> Color:
	var line := _preview_dock_row_line(dock, label)
	if line == null:
		return EVENT_DOCK_INK_ABSENT
	return (line.get_node("EventMessage") as Label).get_theme_color("font_color")

## What it answers for a row the dock has not DRAWN, so a missing row fails its claim.
const EVENT_DOCK_INK_ABSENT := Color(0.0, 0.0, 0.0, 0.0)

## The `HBoxContainer` of the drawn row whose label column reads `label`, or `null`. Shared by the two
## readers above so they cannot come to disagree about which row they are describing.
func _preview_dock_row_line(dock: EventDockPanel, label: String) -> HBoxContainer:
	var stack: Array[Node] = [dock._rows, dock._log_body]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node == null:
			continue
		for child in node.get_children():
			stack.append(child)
		if not (node is HBoxContainer):
			continue
		for child in node.get_children():
			if child is Label and (child as Label).text == label:
				return node as HBoxContainer
	return null


## ---- A SHORT BAND SHEDS A CREW (`systems::labor::announce_shed_crew`) -------------------------
## The five rows of the shed fixture, spelled out so the assertions compare against strings this
## chapter states rather than against strings recomposed through the code under test.

## **THE SIM'S SHAPE TODAY, and the link's negative case in one row.** `announce_shed_crew` writes the
## SOURCE — `kind=`, `x=`/`y=` — and no `band=`, so this row is Notable and offers no jump: the client
## will not recover a band by reading `foragers at (60, 0)` out of the label.
const SHED_TRIMMED_LINKLESS_LABEL := "foragers at (60, 0) cut to 3 — too few workers"

const SHED_TRIMMED_LINKLESS_DETAIL := "status=trimmed reason=too_few_workers kind=forage x=60 y=0 workers=3 lost=3"

## **THE SAME LINE ONCE THE SIM NAMES THE BAND** — the one token this row needs and does not yet
## carry. Staged here because the client half is what is under test, and stated as the ASK it is:
## `band={id}` on the shed detail, beside the source it already writes.
const SHED_TRIMMED_LINKED_LABEL := "hunters on aurochs-4 cut to 2 — too few workers"

const SHED_TRIMMED_LINKED_DETAIL := "status=trimmed reason=too_few_workers kind=hunt herd=aurochs-4 band=3 workers=2 lost=1"

const SHED_TRIMMED_LINKED_BAND := 3

const SHED_LAPSED_LABEL := "foragers at (58, 4) disbanded — too few workers"

const SHED_LAPSED_DETAIL := "status=lapsed reason=too_few_workers kind=forage x=58 y=4 band=7 workers=2 lost=2"

const SHED_LAPSED_BAND := 7

## The take a commitment narrowed under the crew still standing there (`server.rs handle_assign_labor`).
const SHED_PRUNED_LABEL := "kelp no longer stands here — dropped from the take"

const SHED_PRUNED_DETAIL := "status=pruned reason=not_here role=forage dropped=kelp"

## **THE CRAFTING BENCH LOSING ITS LAST HAND** (`systems::labor::announce_shed_bench`). A third shed
## token, because neither existing one is true: the bench is not *still worked* (`trimmed`) and it is
## not GONE (`lapsed`) — the recipe, the progress, the finished count and the drawn materials all stay
## and re-staffing resumes. It is Notable and recoverable, so it takes `trimmed`'s rung and mark and
## never `lapsed`'s.
##
## **THE KIND IS `craft`, WHICH IS NOT IN `RUNG_BY_KIND`** — so without its `DETAIL_STATUS_STYLE` row
## this line takes `DEFAULT_RUNG` (`RUNG_ROUTINE`) and falls under the dock's own default floor. That
## is what the rung claim below is really testing.
const SHED_STALLED_LABEL := "the bench stalled — too few workers"

const SHED_STALLED_DETAIL := "status=stalled reason=too_few_workers kind=bench workers=0 lost=2 band=5"

const SHED_STALLED_BAND := 5

## **THE BENCH THINNED BUT NOT STOPPED, which is the token the new one must NOT have taken over.**
## `announce_shed_bench` reuses `status=trimmed` with `kind=bench` where hands remain, so this row
## proves the existing entry still serves the craft web rather than the new token being reached for
## on every bench line.
const SHED_BENCH_TRIMMED_LABEL := "crafters cut to 2 — too few workers"

const SHED_BENCH_TRIMMED_DETAIL := "status=trimmed reason=too_few_workers kind=bench workers=2 lost=1 band=5"

## **THE POSITIVE COMPANION, AND THE CLAIMS ABOVE ARE HOLLOW WITHOUT IT.** An ordinary `forage`
## receipt — the same KIND the two trimmed rows ride — with no `status=` token at all. It must stay
## Routine and must NOT reach the default floor, or "the shed rows are visible" would only be saying
## that the dock shows everything.
const SHED_RECEIPT_LABEL := "Ashfoot Forage x4"

## The band ids the linked rows name, sorted, which is what a press of each must hand back. **Both
## craft rows are in it**: a stalled bench and a thinned one are each a labor row the sim changed
## unasked, and a bench is staffed from the Work tab like every other crew.
## **STATED IN SORTED ORDER**, because the claim sorts what it collected before comparing — the dock's
## draw order is the log's, not this list's, and a sorted expectation is what keeps the claim about
## WHICH bands were asked rather than about the order they came back in. Band 5 twice: both craft rows
## name the same band, and a set would have hidden the second one.
const SHED_LINK_BANDS: Array[int] = [SHED_TRIMMED_LINKED_BAND, SHED_STALLED_BAND,
	SHED_STALLED_BAND, SHED_LAPSED_BAND]

## **THE NARROWEST A DRAWN LINK MAY BE, and this is a regression floor rather than a design figure.**
## The link shipped for one build with `clip_text` set — which keeps a `Button`'s text out of its
## minimum size, and beside a label that is `SIZE_EXPAND_FILL` therefore allocated it exactly ZERO
## pixels. Every count-and-press claim below passed on that build; the frame showed no link at all.
## Well under the word at the row's detail type size, and unreachably far above the zero.
const WORK_LINK_MIN_DRAWN_WIDTH := 20.0

## **THE RUNG-DECAY PAIR** (`core_sim::intensification::announce_rung_decay`): a slip and a loss,
## in the sim's own detail shape. The slip's shipped detail names no band. The second slip carries
## `band=` to pin the link the Work tab offers once a band is named.
const SLIP_LABEL := "Field at (44, 24) is slipping — 94%"
const SLIP_DETAIL := "status=slipping rung=forage:field x=44 y=24 progress=94"
## The sim's own shapes (`independence.rs push_band_broke_away_events`, `population.rs` deaths).
const CULTURE_BREAKAWAY_DETAIL := "band=4 from=0 to=1 side=lost cause=culture"
const DEATH_CAUSE_DETAIL := "bracket=working cause=cold"
const SLIP_BANDED_LABEL := "Field at (45, 24) is slipping — 60%"
const SLIP_BANDED_DETAIL := "status=slipping rung=forage:field x=45 y=24 progress=60 band=5"
const SLIP_BANDED_BAND := 5
const SLIP_LOST_LABEL := "Field at (46, 24) lost — back to a tended patch"
const SLIP_LOST_DETAIL := "status=feral reason=untended rung=forage:field x=46 y=24"
## What each line's detail column reads once the label's own facts are dropped: the status alone.
const SLIP_PHRASE := "slipping"
const SLIP_LOST_PHRASE := "feral"

func _event_dock_slip_fixture() -> Array:
	return [
		{"tick": 90, "kind": "forage", "faction": 0,
			"label": SLIP_LABEL, "detail": SLIP_DETAIL, "seq": 1961},
		{"tick": 90, "kind": "forage", "faction": 0,
			"label": SLIP_BANDED_LABEL, "detail": SLIP_BANDED_DETAIL, "seq": 1962},
		{"tick": 90, "kind": "forage", "faction": 0,
			"label": SLIP_LOST_LABEL, "detail": SLIP_LOST_DETAIL, "seq": 1963},
	]

## Every `Label` text on the drawn row whose label column reads `label` (bar or expanded log).
func _row_drawn_texts(dock: EventDockPanel, label: String) -> Array[String]:
	var texts: Array[String] = []
	var line := _preview_dock_row_line(dock, label)
	if line == null:
		return texts
	for child in line.get_children():
		if child is Label:
			texts.append((child as Label).text)
	return texts

## **A RUNG SLIPPING IS ROUTINE, ITS LOSS IS ALERT** (state `event_dock_rung_slipping`). Read at the
## Routine floor so the slip is drawn at all.
const BATTLE_FOCUS_WORLD_LABEL := "A child was born in Ashfoot"
const BATTLE_FOCUS_START_LABEL := "Grey wolves attack the camp"
const BATTLE_FOCUS_ROUND_LABEL := "Round 1 — the camp holds"

## A battle starting changes NOTHING about the dock: the rows are recorded (Alert for the start, Notable for a round) and the
## dock stays collapsed on the player's own floor and channels.
func _battle_focus_states(event_dock: EventDockPanel) -> void:
	event_dock.set_expanded(false)
	event_dock.set_detail_level(HudEventVocab.DEFAULT_DETAIL_LEVEL)
	for channel_variant in HudEventVocab.CHANNEL_ORDER:
		event_dock.set_channel_enabled(String(channel_variant), true)
	event_dock.reset()
	event_dock.ingest_events([
		{"tick": 80, "kind": "born", "faction": 0, "label": BATTLE_FOCUS_WORLD_LABEL, "detail": "", "seq": 9001},
	])
	event_dock.ingest_events([
		{"tick": 80, "kind": HudEventVocab.KIND_BATTLE_STARTED, "faction": 0, "label": BATTLE_FOCUS_START_LABEL, "detail": "", "seq": 9002},
		{"tick": 80, "kind": HudEventVocab.KIND_BATTLE_ROUND, "faction": 0, "label": BATTLE_FOCUS_ROUND_LABEL, "detail": "", "seq": 9003},
	])
	await h._settle()
	await h._save("event_dock_battle_focus")
	h._assert_hud("battle rows: a battle starting does not expand the dock", not event_dock.is_expanded())
	h._assert_hud("battle rows: the world row stays visible beside the battle's rows",
		_preview_visible_label_count(event_dock, BATTLE_FOCUS_WORLD_LABEL) == 1)
	h._assert_hud("battle rows: started is Alert, a round is Notable",
		_preview_event_rung(event_dock, BATTLE_FOCUS_START_LABEL) == HudEventVocab.RUNG_ALERT
			and _preview_event_rung(event_dock, BATTLE_FOCUS_ROUND_LABEL) == HudEventVocab.RUNG_NOTABLE)

func _rung_slip_states(event_dock: EventDockPanel) -> void:
	var prior_detail: String = event_dock._detail_level
	event_dock.set_detail_level(HudEventVocab.RUNG_ROUTINE)
	event_dock.reset()
	event_dock.ingest_events(_event_dock_slip_fixture())
	event_dock.set_expanded(true)
	await h._settle()
	await h._save("event_dock_rung_slipping")
	h._assert_hud("a rung SLIPPING is Routine, not Alert (got %s)"
			% _preview_event_rung(event_dock, SLIP_LABEL),
		_preview_event_rung(event_dock, SLIP_LABEL) == HudEventVocab.RUNG_ROUTINE)
	h._assert_hud("…and its row reads in the quiet ink of a receipt",
		_preview_dock_row_ink(event_dock, SLIP_LABEL) == LookStyle.QUIET)
	var links := _preview_dock_link_bands(event_dock)
	h._assert_hud("…a slip naming its band offers the Work tab for THAT band, and the shipped slip, naming none, offers nothing (link bands %s)"
			% str(links),
		links.size() == 1 and int(links[0]) == SLIP_BANDED_BAND)
	# **THE DETAIL COLUMN SAYS ONLY THE STATUS** — the label carries the place and the percent.
	var slip_phrase := EventDockPanel.detail_phrase(SLIP_DETAIL)
	h._assert_hud("…and the slip's detail column carries no raw token (\"%s\", want \"%s\")"
			% [slip_phrase, SLIP_PHRASE],
		slip_phrase == SLIP_PHRASE and _row_drawn_texts(event_dock, SLIP_LABEL).has(SLIP_PHRASE)
			and not _row_drawn_texts(event_dock, SLIP_LABEL).any(
				func(text: String) -> bool: return text.contains("Progress") or text.contains("X ")))
	var lost_phrase := EventDockPanel.detail_phrase(SLIP_LOST_DETAIL)
	h._assert_hud("…nor does the loss's (\"%s\", want \"%s\")" % [lost_phrase, SLIP_LOST_PHRASE],
		lost_phrase == SLIP_LOST_PHRASE)
	h._assert_hud("the TRIM keeps its tile in the detail — the hiding is scoped to the decay pair (\"%s\")"
			% EventDockPanel.detail_phrase(SHED_TRIMMED_LINKLESS_DETAIL),
		EventDockPanel.detail_phrase(SHED_TRIMMED_LINKLESS_DETAIL).contains("60"))
	# **`cause=culture` ON `band_broke_away` IS SAID BY THE LABEL** ("grew too far from our ways"), so
	# the column drops it (issue #702) — while `cause=` stays real content on a death.
	h._assert_hud("a culture break-away's detail renders no raw `cause` token (\"%s\")"
			% EventDockPanel.detail_phrase(CULTURE_BREAKAWAY_DETAIL),
		EventDockPanel.detail_phrase(CULTURE_BREAKAWAY_DETAIL) == "")
	h._assert_hud("…and `cause=cold` on a death still renders (\"%s\")"
			% EventDockPanel.detail_phrase(DEATH_CAUSE_DETAIL),
		EventDockPanel.detail_phrase(DEATH_CAUSE_DETAIL).contains("cold"))
	h._assert_hud("the LOSS beside it stays Alert (got %s)"
			% _preview_event_rung(event_dock, SLIP_LOST_LABEL),
		_preview_event_rung(event_dock, SLIP_LOST_LABEL) == HudEventVocab.RUNG_ALERT)
	h._assert_hud("…in the danger ink",
		_preview_dock_row_ink(event_dock, SLIP_LOST_LABEL) == LookStyle.DANGER)
	event_dock.set_expanded(false)
	event_dock.set_detail_level(prior_detail)
	event_dock.reset()

func _event_dock_shed_fixture() -> Array:
	return [
		{"tick": 84, "kind": "forage", "faction": 0,
			"label": SHED_RECEIPT_LABEL, "detail": "", "seq": 951},
		{"tick": 84, "kind": "forage", "faction": 0,
			"label": SHED_TRIMMED_LINKLESS_LABEL, "detail": SHED_TRIMMED_LINKLESS_DETAIL, "seq": 952},
		{"tick": 84, "kind": "hunt", "faction": 0,
			"label": SHED_TRIMMED_LINKED_LABEL, "detail": SHED_TRIMMED_LINKED_DETAIL, "seq": 953},
		{"tick": 84, "kind": "forage", "faction": 0,
			"label": SHED_LAPSED_LABEL, "detail": SHED_LAPSED_DETAIL, "seq": 954},
		{"tick": 84, "kind": "forage", "faction": 0,
			"label": SHED_PRUNED_LABEL, "detail": SHED_PRUNED_DETAIL, "seq": 955},
		# The two CRAFT rows, in the SAME frame as the four above — the third rung has to be visible
		# beside the other two, or "they read apart" is a claim about a picture nobody took.
		{"tick": 84, "kind": "craft", "faction": 0,
			"label": SHED_STALLED_LABEL, "detail": SHED_STALLED_DETAIL, "seq": 956},
		{"tick": 84, "kind": "craft", "faction": 0,
			"label": SHED_BENCH_TRIMMED_LABEL, "detail": SHED_BENCH_TRIMMED_DETAIL, "seq": 957},
	]


# ---- THE MATERIAL HALF'S TWO KINDS (`docs/plan_standing_upkeep.md` §4.9 item 12) -----------------
#
# **NEITHER KIND HAD A RUNG, AND NEITHER COULD HAVE INHERITED ONE.** `kit_life` splits on a `severity=`
# token the sim resolves off `equipment.json`'s own `life_readout` seams, and `material_shortfall` is
# the line that replaced the retired faction `Gear` row's `⚠ 1 band` → *which band* drill-down. The
# labels and details below are the sim's own, spelled out here so the expectations are not composed
# through the code under test.
const KIT_LIFE_KIND := "kit_life"

## The WARN seam — an item down to about a third of a fresh one. Notable: a thing to know about.
const KIT_LIFE_WARN_LABEL := "Baskets are wearing out"

const KIT_LIFE_WARN_DETAIL := \
	"status=wearing severity=warn item=baskets remaining=0.32 action=craft band=7"

## …and the DANGER seam, deliberately set INSIDE the item's own rebuild time. Alert: an investment
## about to be lost, and the point at which starting a replacement stops being optional.
const KIT_LIFE_DANGER_LABEL := "Spears are wearing out"

const KIT_LIFE_DANGER_DETAIL := \
	"status=wearing severity=danger item=spears remaining=0.08 action=craft band=7"

## The band both kit rows name. It carries no `Work tab` jump — a worn spear is not a labor row the
## sim changed unasked, and its remedy is the bench.
const KIT_LIFE_BAND := 7

## **A GOOD THE STANDING BILLS EAT FASTER THAN IT ARRIVES.** The sim's label names the MATERIAL and
## never the band, which is exactly why the row needs the jump: `band` sits in `DETAIL_KEY_HIDDEN` on
## the premise that the label already said it, and here it does not.
const MATERIAL_SHORT_LABEL := "Hurdles is running out"

const MATERIAL_SHORT_DETAIL := \
	"status=outrunning material=hurdles short=0.03 held=0.40 action=craft band=9"

const MATERIAL_SHORT_BAND := 9

func _event_dock_material_fixture() -> Array:
	return [
		{"tick": 90, "kind": KIT_LIFE_KIND, "faction": 0,
			"label": KIT_LIFE_WARN_LABEL, "detail": KIT_LIFE_WARN_DETAIL, "seq": 961},
		{"tick": 90, "kind": KIT_LIFE_KIND, "faction": 0,
			"label": KIT_LIFE_DANGER_LABEL, "detail": KIT_LIFE_DANGER_DETAIL, "seq": 962},
		{"tick": 90, "kind": "material_shortfall", "faction": 0,
			"label": MATERIAL_SHORT_LABEL, "detail": MATERIAL_SHORT_DETAIL, "seq": 963},
	]

# ---- A DEATH'S RUNG IS ITS BRACKET (issue #614) -------------------------------------------------
#
# `died` was Notable for every bracket, justified entirely on elders ("bands lose elders to cold as a
# matter of course") with an escape hatch that a death which MATTERS announces itself through the
# starvation and morale channels. Temperature mortality announces itself through neither — it is
# food-independent and leaves morale clamped — so a band freezing its workers away filed a Notable
# line the player had every reason to skim.
#
# The labels and details are the sim's own (`systems::population::push_demographic_events`), spelled
# out here rather than composed through the code under test. The `bracket=` tokens are the sim's three
# (`child` / `working` / `elder`) — invent a fourth and the split silently stops matching.
const DIED_KIND := "died"

## An ELDER — still Notable, deliberately, and the half of the old rule that survived. It is the
## CONTROL as much as a case: a split asserted only on the promoted brackets passes on a client that
## promoted the whole kind.
const DIED_ELDER_LABEL := "An elder died of cold in Band 4"

const DIED_ELDER_DETAIL := "band=4 count=1 bracket=elder cause=cold"

## A WORKER — labour lost, whatever killed them. Alert.
const DIED_WORKING_LABEL := "2 workers died of cold in Band 4"

const DIED_WORKING_DETAIL := "band=4 count=2 bracket=working cause=cold"

## A CHILD — the band's next worker. Alert, on the same reasoning.
const DIED_CHILD_LABEL := "A child died of cold in Band 4"

const DIED_CHILD_DETAIL := "band=4 count=1 bracket=child cause=cold"

## A death on HOT ground — the temperature term's other tail, reported as `cause=heat` since the sim
## grew `DeathCause::Heat`. Same kind, same bracket rung as the worker row above; only the cause
## differs, which is what makes the pair a controlled test of the CAUSE vocabulary.
##
## ⛔ **A WORKER, NOT AN ELDER, AND THAT IS FORCED.** Elders always report `cause=age` on a lethal
## tile: the flat old-age term (20 %/turn) outweighs even the elder-weighted temperature ceiling
## (15 %), so `cause=heat` and `cause=cold` can only ever appear on child and worker rows. That is
## pre-existing and correct — an elder fixture here would fail for a reason that has nothing to do
## with this vocabulary.
const DIED_HEAT_LABEL := "3 workers died of heat in Band 4"

const DIED_HEAT_DETAIL := "band=4 count=3 bracket=working cause=heat"

## The word the row's DETAIL must carry, and the spelling it must NOT. Without a `heat` entry in
## `DETAIL_VALUE_LABELS` the generic fallback capitalises the token, so the row reads `Heat` in the
## middle of a sentence — legible, and not English. The pair is the test: asserting only the presence
## of "heat" would be satisfied by "Heat" on a case-insensitive engine, and asserting only the absence
## of "Heat" would be satisfied by a row that dropped the cause entirely.
const DIED_HEAT_CAUSE_PHRASE := "heat"
const DIED_HEAT_CAUSE_MISCASED := "Heat"

## All three brackets in ONE frame, because the whole claim is that they read APART: a split asserted
## one row at a time passes on a client that files every `died` line at one rung. The HEAT row rides
## along for the cause vocabulary — it is a worker like the second row, so the two differ in nothing
## but their `cause=`.
func _event_dock_death_fixture() -> Array:
	return [
		{"tick": 91, "kind": DIED_KIND, "faction": 0,
			"label": DIED_ELDER_LABEL, "detail": DIED_ELDER_DETAIL, "seq": 971},
		{"tick": 91, "kind": DIED_KIND, "faction": 0,
			"label": DIED_WORKING_LABEL, "detail": DIED_WORKING_DETAIL, "seq": 972},
		{"tick": 91, "kind": DIED_KIND, "faction": 0,
			"label": DIED_CHILD_LABEL, "detail": DIED_CHILD_DETAIL, "seq": 973},
		{"tick": 91, "kind": DIED_KIND, "faction": 0,
			"label": DIED_HEAT_LABEL, "detail": DIED_HEAT_DETAIL, "seq": 974},
	]

## Every band a drawn `Work tab` link would ask for, without pressing anything — the presence claim,
## where `_preview_dock_work_links` answers the controls and the press claim spends them.
func _preview_dock_link_bands(dock: EventDockPanel) -> Array[int]:
	var bands: Array[int] = []
	for event in dock._events:
		var band_id := dock._work_tab_link_band(event)
		if band_id != HudConst.NO_BAND_ID:
			bands.append(band_id)
	return bands

## The tick one RETAINED row carries — the stamp `note_system` took off the dock's current turn.
## Read off the accumulator like its label twin, because the claim is about the stamp applied at
## ingest and not about which turn group the log happens to be drawing.
func _preview_event_tick(dock: EventDockPanel, label: String) -> int:
	for event in dock._events:
		if String(event["label"]) == label:
			return int(event["tick"])
	return EVENT_DOCK_TICK_ABSENT

## The two FULL-FRAME fixtures for the current-turn ordering, as `Main._apply_snapshot` sees a frame.
##
## The resync one is the reported failure made concrete: a resync at turn 500 whose newest retained
## event is five turns old. The gap is what makes the two orders answer differently — with the stamp
## taken before the clear, the dock's current turn decays to 495.
##
## The retention window is stated, and it is deliberately NOT `DEFAULT_RETENTION_TURNS`: an unchanged
## value early-outs of `set_retention_turns`, which would leave that step of the sequence inert here.
## It is wide enough that the turn-495 row survives the prune at turn 500 — the premise the first
## assertion checks rather than assumes.
const EVENT_DOCK_TICK_ABSENT := -9999

const EVENT_DOCK_RESYNC_TURN := 500

const EVENT_DOCK_RESYNC_EVENT_TICK := 495

const EVENT_DOCK_RESYNC_RETENTION := 30

const EVENT_DOCK_RESYNC_SEQ := 901

const EVENT_DOCK_RESYNC_LABEL := "The herd moved north"

const EVENT_DOCK_RESYNC_NOTE_LABEL := "Command socket restored"

## The empty-ring frame: a later turn, a ring the retention window has emptied. Nothing is ingested,
## so only the sequence itself can leave the dock knowing what turn it is.
const EVENT_DOCK_EMPTY_RING_TURN := 512

const EVENT_DOCK_EMPTY_RING_NOTE_LABEL := "Resync requested (unapplicable delta)"

func _event_dock_resync_frame() -> Dictionary:
	return {
		"turn": EVENT_DOCK_RESYNC_TURN,
		"command_events_retention_turns": EVENT_DOCK_RESYNC_RETENTION,
		"command_events": [{"tick": EVENT_DOCK_RESYNC_EVENT_TICK, "kind": "migrated", "faction": 0,
			"label": EVENT_DOCK_RESYNC_LABEL, "detail": "", "seq": EVENT_DOCK_RESYNC_SEQ}],
	}

func _event_dock_empty_ring_frame() -> Dictionary:
	return {
		"turn": EVENT_DOCK_EMPTY_RING_TURN,
		"command_events_retention_turns": EVENT_DOCK_RESYNC_RETENTION,
		"command_events": [],
	}

## The rollback fixture pair: two batches REUSING the same `seq` values with different labels, which
## is exactly what a restored `CommandEventLog` replays (its `next_seq` counter is checkpoint state).
const EVENT_DOCK_ROLLBACK_SEQ := 501

const EVENT_DOCK_ROLLBACK_BEFORE_LABEL := "Hunters brought back red deer"

const EVENT_DOCK_ROLLBACK_AFTER_LABEL := "The hunt came home empty"

func _event_dock_rollback_before() -> Array:
	return [{"tick": 60, "kind": "hunt", "faction": 0,
		"label": EVENT_DOCK_ROLLBACK_BEFORE_LABEL, "detail": "", "seq": EVENT_DOCK_ROLLBACK_SEQ}]

func _event_dock_rollback_after() -> Array:
	return [{"tick": 60, "kind": "hunt", "faction": 0,
		"label": EVENT_DOCK_ROLLBACK_AFTER_LABEL, "detail": "", "seq": EVENT_DOCK_ROLLBACK_SEQ}]

## The IGNORED-KIND fixture (`HudEventVocab.IGNORED_KINDS`). Each inlet gets its own label, so a leak
## names the inlet that leaked rather than merely the kind.
##
## **The `ingest_events` row is CONSTRUCTED, not quoted**, the way the digit-boundary trap is: today's
## sim emits no `command_echo` — every one of them is minted client-side and arrives through
## `note_system` — but a filter that covered one inlet and not the other would be a trap the moment a
## mod or a later sim wrote the kind onto the wire, so the harness reaches the case the code claims.
const EVENT_DOCK_ECHO_INGEST_LABEL := "Advance 1 turn."

const EVENT_DOCK_ECHO_NOTE_LABEL := "Answered the question."

## The POSITIVE COMPANIONS, in the same batch: a genuine System-channel fault and an ordinary world
## event. Without them every assertion below passes on a dock that ignores everything.
const EVENT_DOCK_SYSTEM_FAULT_LABEL := "Command endpoint unavailable."

const EVENT_DOCK_ECHO_COMPANION_LABEL := "A wolf pack raided the camp"

## The seq the ignored row carries, re-used afterwards by a row that must land — proving the drop
## happened BEFORE the de-duplication rather than after it.
const EVENT_DOCK_ECHO_SEQ := 701

const EVENT_DOCK_ECHO_SEQ_REUSE_LABEL := "A child came of age"

func _event_dock_ignored_kind_fixture() -> Array:
	return [
		{"tick": 63, "kind": HudEventVocab.KIND_COMMAND_ECHO, "faction": 0,
			"label": EVENT_DOCK_ECHO_INGEST_LABEL, "detail": "", "seq": EVENT_DOCK_ECHO_SEQ},
		{"tick": 63, "kind": "battle_ended", "faction": 0,
			"label": EVENT_DOCK_ECHO_COMPANION_LABEL, "detail": "", "seq": 702},
	]

func _event_dock_ignored_seq_reuse_fixture() -> Array:
	return [{"tick": 63, "kind": "came_of_age", "faction": 0,
		"label": EVENT_DOCK_ECHO_SEQ_REUSE_LABEL, "detail": "", "seq": EVENT_DOCK_ECHO_SEQ}]

## Two rows carrying the SENTINEL `seq` of 0 and differing only in label. Keyed on `seq` they would
## collide onto one; routed to the signature fallback they are two.
const EVENT_DOCK_ZERO_SEQ_ROWS := 2

func _event_dock_zero_seq_fixture() -> Array:
	return [
		{"tick": 61, "kind": "forage", "faction": 0, "label": "An unsequenced row", "detail": "", "seq": 0},
		{"tick": 61, "kind": "forage", "faction": 0, "label": "A second unsequenced row", "detail": "", "seq": 0},
	]

## The band-relabel fixture. The roster knows `band=3` as `Ashfell` and `band=30` as `Brackwater`,
## and knows nothing of `band=9`. **The client's names are the SIM's, joined on the durable id** — the
## sim spells a band out from that id (`Band 3`) because an event label is composed with no roster in
## reach, and this map is what turns it back into the band's own name.
##
## **The third row is the DIGIT-BOUNDARY trap, and it is CONSTRUCTED rather than quoted.** The sim
## names exactly one band per label today (`systems::population::push_migration_events` writes
## `"4 left Band 3"`), so no live event reaches the trap — but a plain `String.replace` of `Band 3`
## finds the `Band 3` inside `Band 30` first and corrupts the label to `Band 10`, which is a bug
## waiting for the first label that names two bands (a split or a merge is the obvious next one).
## A fixture that cannot reach the state it claims makes the assertion decorative, so this one
## reaches it. Note the honest limitation it also pins: only the band the `band=` token NAMES is
## substituted — the second band keeps whatever the sim called it.
const EVENT_DOCK_BAND_LABELS := {"3": "Ashfell", "30": "Brackwater"}

## **AND ONE BAND THE ROSTER ANSWERS `""` FOR.** `HudBandLaborState.band_label_for_id` returns the
## empty string for a band it does not hold, and a fixture can publish that straight into the map — so
## the dock must leave the sim's own `Band <id>` standing rather than substituting emptiness and
## deleting the subject out of the sentence.
const EVENT_DOCK_BAND_LABELS_WITH_EMPTY := {"3": "Ashfell", "30": "Brackwater", "9": ""}

const EVENT_DOCK_RELABELLED := "A child came of age in Ashfell"

const EVENT_DOCK_UNKNOWN_BAND_LABEL := "A child came of age in Band 9"

const EVENT_DOCK_DIGIT_BOUNDARY_LABEL := "Four left Ashfell for Band 30"

## Both roles re-labelled in ONE line (arc #527): the sender through `band=`, the destination through
## `destination=`. `Band 3` → `Ashfell` and `band 30` → `Brackwater`, off the same roster.
const EVENT_DOCK_SHIPMENT_RELABELLED := "Ashfell delivered 12 food to Brackwater"

func _event_dock_band_label_fixture() -> Array:
	return [
		{"tick": 62, "kind": "came_of_age", "faction": 0,
			"label": "A child came of age in Band 3", "detail": "band=3 count=1", "seq": 601},
		# A shipment landing (arc #527): the SENDING band in the sim's capitalised spelling
		# (`systems::population::band_label`) and the RECEIVING one in the lower-case spelling
		# `ExpeditionMission::destination_display` falls back to, with both ids in `detail`. One line
		# carrying BOTH tokens is the only shape that can show the two roles resolving separately
		# rather than one overwriting the other.
		{"tick": 62, "kind": "trade_delivered", "faction": 0,
			"label": "Band 3 delivered 12 food to band 30",
			"detail": "status=delivered band=3 destination=30 expedition=7", "seq": 604},
		{"tick": 62, "kind": "came_of_age", "faction": 0,
			"label": "A child came of age in Band 9", "detail": "band=9 count=1", "seq": 602},
		{"tick": 62, "kind": "migrated", "faction": 0,
			"label": "Four left Band 3 for Band 30", "detail": "band=3 count=4 direction=out", "seq": 603},
	]

## The PIN fixture: one Alert, deliberately OLD, under enough newer Notable rows that a 4-row bar
## cannot reach it on chronology alone. That is the whole test — the raid must claim the leading slot
## rather than being pushed off by the receipts that followed it.
func _event_dock_pin_fixture() -> Array:
	return [
		{"tick": 40, "kind": "battle_ended", "faction": 0, "label": "Grey wolves took two from Ashfoot", "detail": "killed=2.000 wounded=1.000 warriors=3 species=Grey Wolf", "seq": 101},
		{"tick": 41, "kind": "came_of_age", "faction": 0, "label": "A child came of age in Ashfoot", "detail": "count=1", "seq": 102},
		{"tick": 42, "kind": "site_discovered", "faction": 0, "label": "The Weeping Arch", "detail": "at=18,31", "seq": 103},
		{"tick": 43, "kind": "died", "faction": 0, "label": "An elder died of cold in Windhollow", "detail": "cause=cold", "seq": 104},
		{"tick": 44, "kind": "migrated", "faction": 0, "label": "Four left Ashfoot for Windhollow", "detail": "count=4 direction=out", "seq": 105},
		{"tick": 45, "kind": "expedition_arrived", "faction": 0, "label": "Expedition reached 24,9 — awaiting orders", "detail": "", "seq": 106},
		{"tick": 46, "kind": "tame", "faction": 0, "label": "The aurochs herd has grown tame", "detail": "", "seq": 107},
	]

## ---- BAND FISSION — a split, and a split REFUSED (issue #511) ---------------------------------
## The split's two rows, spelled out here so the assertions compare against strings the chapter
## states rather than against strings recomposed through the code under test.

## The DEED's label and its detail, in the sim's own shape (`server.rs handle_split_band`): every
## token numeric, so none has to be last. Both halves stand on the parent's tile — a split has no
## destination — so `x`/`y` name the one place the two bands share.
const FOUNDING_LABEL := "Ashfoot split off a new band of 6 workers at (39, 26)"

const FOUNDING_DETAIL := "status=split band=71257 parent=71204 x=39 y=26 workers=6 share=0.375 provisions=12.75"

## The REFUSAL, which is how a worker count the sim will not honour reaches the player.
## `emit_command_failure` writes `"<Kind display> failed"` as the label and the sim's explanation as
## the detail — PROSE, not tokens, which is the case the dock's prose branch exists for. Two
## sentences because `SplitRefusals::explanation` reports EVERY applicable refusal, never the first.
const FOUNDING_REFUSAL_LABEL := "Band founded failed"

const FOUNDING_REFUSAL_DETAIL := "Windhollow cannot split — a new band starts with 4 workers and this one would have 2. the home band would keep 3 workers, below its floor of 5."

func _event_dock_founding_fixture() -> Array:
	return [
		{"tick": 71, "kind": "band_founded", "faction": 0,
			"label": FOUNDING_LABEL, "detail": FOUNDING_DETAIL, "seq": 901},
		{"tick": 71, "kind": "band_founded", "faction": 0,
			"label": FOUNDING_REFUSAL_LABEL, "detail": FOUNDING_REFUSAL_DETAIL, "seq": 902},
	]

## ---- A BAND CHANGES HANDS — `band_founded`'s twin, one step out --------------------------------
## The two halves of ONE handover, in the sim's own shapes
## (`core_sim` `systems::population::push_band_changed_hands_events`). They are staged as two SEPARATE
## ingests rather than one fixture, because the feed is per-faction on the wire
## (`snapshot::campaign::command_events_to_state` keeps only `entry.faction == viewer`) and a frame
## carrying both is a frame no server sends — the two rows are what the two PLAYERS see.
const HANDOVER_KIND := "band_changed_hands"

## The band that moves. Its client-side name matters on one side of the handover and is unreachable
## on the other, which is the whole of the naming claim below.
const HANDOVER_BAND_ID := 4
const HANDOVER_BAND_NAME := "Thornhollow"
const HANDOVER_BAND_LABELS := {"4": HANDOVER_BAND_NAME}

## The people on the other side of every cross-people row below: faction 1, named by the staged
## `faction_names` table (`FACTION_NAMES_FIXTURE`, ingested through `FactionNames.update` exactly as
## `Main` ingests the wire's, and read back through `FactionMark.faction_name`). The rows are asserted
## against THIS literal rather than against the resolver, so a resolver that stopped reading the store
## fails here instead of agreeing with itself. The names are drawn from the sim's own pool
## (`core_sim/src/data/faction_names.json`) and used exactly as published — no article.
const OTHER_PEOPLE_NAME := "Ashkin"
## …and the viewer's own people, faction 0 — the same resolver, the same join.
const OWN_PEOPLE_NAME := "Veldari"
## A third people at a TWO-digit id, which is what makes the digit-boundary claim bite: `Faction 1`
## must never rewrite the head of `Faction 12`.
const TWELFTH_PEOPLE_NAME := "Tamuri"
## An id the table has no row for — the resolver's fallback, which is the sim's own spelling.
const UNNAMED_FACTION_ID := 7
const FACTION_NAMES_FIXTURE := [
	{"faction": 0, "name": OWN_PEOPLE_NAME},
	{"faction": 1, "name": OTHER_PEOPLE_NAME},
	{"faction": 12, "name": TWELFTH_PEOPLE_NAME},
]

## THE GAINING SIDE — the viewer is faction 0 and the band arrives from Faction 1, so `to` is the
## viewer. Its roster now holds the band, so `band=` joins and the row says the client's own name —
## and `from=1` joins the people to its own name the same way.
const HANDOVER_GAINED_SIM_LABEL := "Band 4 joined us from Faction 1"
const HANDOVER_GAINED_LABEL := "Thornhollow joined us from " + OTHER_PEOPLE_NAME
const HANDOVER_GAINED_DETAIL := "band=4 from=1 to=0 side=gained"

## THE LOSING SIDE — the same handover from the other seat, so `from` is the viewer and the band is
## gone from its roster. There is no name left to join, which is why this half keeps the sim's own
## `Band 4` and why that is the CORRECT reading rather than a missing substitution.
const HANDOVER_LOST_SIM_LABEL := "Band 4 left us for Faction 1"
## …with the people it left for named by `to=1`. The `from=0` token is the viewer, said as "us", so it
## has no `Faction 0` span to join and the label carries none.
const HANDOVER_LOST_LABEL := "Band 4 left us for " + OTHER_PEOPLE_NAME
const HANDOVER_LOST_DETAIL := "band=4 from=0 to=1 side=lost"

## The detail column's expected rendering: NOTHING. Every token this kind writes is said by its label
## (`HudEventVocab.DETAIL_KEY_HIDDEN`), and `from`/`to` are raw FACTION ids the client has no name to
## join them to — so a row that rendered them would print `From 1 · To 0` on a player-facing bar.
const HANDOVER_DETAIL_PHRASE := ""

## The non-vacuity control for that: the same detail with ONE token this kind does not write. An empty
## phrase is also what a walk that had stopped running answers, so the claim needs a fragment that must
## still come through.
const HANDOVER_DETAIL_WITH_EXTRA := "band=4 from=1 to=0 side=gained warriors=3"
const HANDOVER_EXTRA_PHRASE := "Warriors 3"

func _event_dock_handover_gained_fixture() -> Array:
	return [
		{"tick": 88, "kind": HANDOVER_KIND, "faction": 0,
			"label": HANDOVER_GAINED_SIM_LABEL, "detail": HANDOVER_GAINED_DETAIL, "seq": 911},
	]

func _event_dock_handover_lost_fixture() -> Array:
	return [
		{"tick": 88, "kind": HANDOVER_KIND, "faction": 0,
			"label": HANDOVER_LOST_SIM_LABEL, "detail": HANDOVER_LOST_DETAIL, "seq": 912},
	]

## ---- A PARTY DEFECTS, AND PEOPLE CROSS TO ANOTHER PEOPLE (issue #512) ------------------------
## The sim's own shapes (`core_sim` `systems::expeditions` / `systems::population::
## push_migration_events`), staged as the TWO SEATS that see them — the feed is per-faction on the
## wire, so a frame carrying both halves of one defection is a frame no server sends.
const DEFECTION_KIND := "party_defected"

## THE LOSING SEAT: a party gone, and people leaving one of its bands for another people. The
## defection line names NO place — no `band=`, no coordinate — so it renders no jump and an empty
## detail phrase: the party is out of contact and the notice says only that it is gone.
const DEFECTION_LOST_LABEL := "Your scouting party has left your control."
const DEFECTION_LOST_DETAIL := "side=lost expedition=4294967311"
const MIGRATED_OUT_SIM_LABEL := "3 left Band 4 to join Faction 1"
const MIGRATED_OUT_LABEL := "3 left Thornhollow to join " + OTHER_PEOPLE_NAME
const MIGRATED_OUT_DETAIL := "band=4 count=3 direction=out to=1"

## THE GAINING SEAT: the same party arriving, and another people's leavers joining a band.
const DEFECTION_GAINED_SIM_LABEL := "A party of 3 from Faction 1 joined Band 4"
const DEFECTION_GAINED_LABEL := "A party of 3 from " + OTHER_PEOPLE_NAME + " joined Thornhollow"
const DEFECTION_GAINED_DETAIL := "band=4 count=3 from=1 side=gained"
const MIGRATED_IN_SIM_LABEL := "2 from Faction 1 joined Band 4"
const MIGRATED_IN_LABEL := "2 from " + OTHER_PEOPLE_NAME + " joined Thornhollow"
const MIGRATED_IN_DETAIL := "band=4 count=2 direction=in from=1"

## THE WARN-OFF LINES' PEOPLE TOKENS (`by=`, `started_by=`, `against=`): the row names the people and prints no raw id. Without
## the vocab change `by=1` printed a "By 1" fragment, `started_by=1` a "Started by 1" one, and the scatter label's
## `Faction 1` (named only by `against=`) was never swapped for the people's name.
func _warn_token_assertions(dock: EventDockPanel) -> void:
	var cases := [
		["they left", "Faction 1 left the land at your demand", "status=left with=1 source=tile:3,3 by=1", "dealing"],
		["we left", "You left the land at the demand of Faction 1", "status=left with=1 source=tile:3,3 by=0", "dealing"],
		["a payment failed", "Faction 1's payment could not set out: the agreement is void",
			"status=payment_failed with=1 source=tile:3,3 by=1", "dealing"],
		["hostility opened", "Faction 1 has attacked you: your peoples are now hostile",
			"status=opened with=1 started_by=1 cause=scatter", "hostility"],
		["a crew scattered", "Ashfell Squad scattered the crew of Faction 1 on the land",
			"status=scattered unit=5 source=tile:3,3 faction=0 against=1 bands=2", "source_scattered"],
	]
	for case in cases:
		var event := {"label": case[1], "detail": case[2], "kind": case[3]}
		var label: String = dock._row_label(event)
		var phrase := EventDockPanel.detail_phrase(case[2], case[3])
		h._assert_hud("%s: the row names the people and no \"Faction N\" remains (\"%s\")" % [case[0], label],
			not label.contains("Faction 1") and (label.contains(OTHER_PEOPLE_NAME) or String(case[0]) == "we left"))
		h._assert_hud("%s: the detail prints no raw people id or by-token (\"%s\")" % [case[0], phrase],
			not phrase.to_lower().contains("by ") and not phrase.to_lower().contains("against")
			and not phrase.contains("Faction") and not phrase.contains(" 1") and phrase != "1")

## THE PEOPLE JOIN, PNG-less — the claims a frame cannot make. The row label is asked directly of the
## dock's own `_row_label`, over rows the fixtures above do not stage:
##   • the viewer's OWN people reads its own name through the same resolver (no shipped label names
##     the viewer's people today — a synthetic row, marked as one);
##   • the join is bounded at a digit, so `Faction 1` never rewrites the head of `Faction 12`;
##   • an id with no row in the table keeps the resolver's fallback, which is the sim's own spelling;
##   • a row whose token names a people its label does not spell is untouched.
func _people_join_assertions(dock: EventDockPanel) -> void:
	var own := dock._row_label({"label": "2 from Faction 0 joined Band 4",
		"detail": "band=4 count=2 direction=in from=0"})
	h._assert_hud("the viewer's own people reads its own name (\"%s\")" % own,
		own == "2 from " + OWN_PEOPLE_NAME + " joined Band 4")
	var twelve := dock._row_label({"label": "2 from Faction 12 joined Band 4",
		"detail": "band=4 count=2 direction=in from=12"})
	h._assert_hud("a two-digit id resolves to its own name (\"%s\")" % twelve,
		twelve == "2 from " + TWELFTH_PEOPLE_NAME + " joined Band 4")
	var wrong_id := dock._row_label({"label": "2 from Faction 12 joined Band 4",
		"detail": "band=4 count=2 direction=in from=1"})
	h._assert_hud("the join is bounded at a digit — `Faction 1` does not rewrite `Faction 12` (\"%s\")" % wrong_id,
		wrong_id == "2 from Faction 12 joined Band 4")
	var unnamed_label := "2 from Faction %d joined Band 4" % UNNAMED_FACTION_ID
	var unnamed := dock._row_label({"label": unnamed_label,
		"detail": "band=4 count=2 direction=in from=%d" % UNNAMED_FACTION_ID})
	h._assert_hud("an id with no name row keeps the resolver's fallback (\"%s\")" % unnamed,
		unnamed == unnamed_label
			and FactionMark.faction_name(UNNAMED_FACTION_ID) == HudTradeVocab.FACTION_NAME_FALLBACK_FORMAT % UNNAMED_FACTION_ID)

func _event_dock_defection_lost_fixture() -> Array:
	return [
		{"tick": 93, "kind": DEFECTION_KIND, "faction": 0,
			"label": DEFECTION_LOST_LABEL, "detail": DEFECTION_LOST_DETAIL, "seq": 921},
		{"tick": 93, "kind": "migrated", "faction": 0,
			"label": MIGRATED_OUT_SIM_LABEL, "detail": MIGRATED_OUT_DETAIL, "seq": 922},
	]

func _event_dock_defection_gained_fixture() -> Array:
	return [
		{"tick": 93, "kind": DEFECTION_KIND, "faction": 0,
			"label": DEFECTION_GAINED_SIM_LABEL, "detail": DEFECTION_GAINED_DETAIL, "seq": 931},
		{"tick": 93, "kind": "migrated", "faction": 0,
			"label": MIGRATED_IN_SIM_LABEL, "detail": MIGRATED_IN_DETAIL, "seq": 932},
	]

## Assert the event bar clears one HUD region — **and that the claim is not vacuous**.
##
## The HUD's regions occupy different vertical bands, so most bar/region pairs share no `y` at all
## and "these two rects do not intersect" is trivially true of them: a BOTTOM bar cannot reach the
## top-bar readouts however wrong its horizontal bound is. A block of such claims passes with the fix
## reverted, which is the failure this guard exists to prevent — so the overlap on the PERPENDICULAR
## axis is required first, and a pair that does not share one fails as VACUOUS rather than passing.
## Every string the dock currently RENDERS — bar rows, log rows, chips, the foot — as flat text.
## The raw-token guard walks this rather than the event records, because the records are supposed to
## hold `key=value`: the claim is about what reaches the screen.
## Does this rendered string carry a trailing-zero decimal — `2.000`, `1.50`? The wire's `{:.3}`
## casualty format produces them and a rendered row must not. Stated as a PROPERTY of any numeric
## word rather than a list of known strings, so a new `{:.N}` field on a future kind is covered
## without an edit here. `is_valid_float` is the precision that matters: without it an endpoint like
## `127.0.0.1:41000` in a system note would read as a padded decimal and fail for nothing.
func _has_padded_decimal(text: String) -> bool:
	for word in text.split(" ", false):
		if word.contains(".") and word.ends_with("0") and word.is_valid_float():
			return true
	return false

## The harness's own backdrop `ColorRect` (the mid-tone ground every frame renders against), found
## by walking rather than held, so the bright-terrain state cannot go stale against a `_ready` edit.
func _preview_backdrop() -> ColorRect:
	for child in h.get_children():
		if not (child is CanvasLayer):
			continue
		for grandchild in child.get_children():
			if grandchild is ColorRect:
				return grandchild as ColorRect
	return null

## Nine points across a rect — the four corners, the four edge midpoints and the centre, each pulled
## `RECT_PROBE_INSET` inside so a sample sits within the rect rather than on its boundary.
##
## The centre alone is not enough for the click-through test: it lands on an event row, which is a
## `PanelContainer` and consumes by default, so the claim passes even with the root and the card set
## to `IGNORE`. The margins and the strip beside the expander are where a press would actually fall
## through, and those are corners and edges.
func _preview_rect_probe_points(rect: Rect2) -> Array[Vector2]:
	var lo := rect.position + Vector2(RECT_PROBE_INSET, RECT_PROBE_INSET)
	var hi := rect.end - Vector2(RECT_PROBE_INSET, RECT_PROBE_INSET)
	var mid := rect.get_center()
	return [
		Vector2(lo.x, lo.y), Vector2(mid.x, lo.y), Vector2(hi.x, lo.y),
		Vector2(lo.x, mid.y), mid, Vector2(hi.x, mid.y),
		Vector2(lo.x, hi.y), Vector2(mid.x, hi.y), Vector2(hi.x, hi.y),
	]

## How far inside a rect a probe point sits. Two canvas px — enough to be unambiguously within the
## rect after the canvas→window scale, small enough to still land in a 4px content margin.
const RECT_PROBE_INSET := 2.0

## Did a left-press at this WINDOW point survive the GUI pass and reach `_unhandled_input`?
##
## `MapView` picks hexes there, so "reaches it" is exactly "would have selected the hex underneath".
## Driven with `Viewport.push_input`, which runs the real dispatch — GUI picking first, unhandled
## after — rather than inspecting hover state, which this harness does not maintain.
func _preview_press_reaches_map(window_point: Vector2) -> bool:
	h._unhandled_press_seen = false
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = window_point
	h.get_viewport().push_input(press)
	await h.get_tree().process_frame
	return h._unhandled_press_seen

## Canvas coordinates → WINDOW coordinates, which is what `Input.warp_mouse` takes. `project.godot`
## stretches `canvas_items` from a 1920 base with an `expand` aspect, so a control's own rect and the
## cursor live in different units and a warp using the raw rect lands somewhere else entirely.
## The arithmetic itself lives in `InputProbe`, which the crafting chapter's gesture probe reads too —
## a second copy is a second chance for two harness claims to disagree about where a point is.
func _canvas_to_window(canvas_point: Vector2) -> Vector2:
	return InputProbe.canvas_to_window(h.get_viewport(), h.get_window(), canvas_point)

## The shared pointer-input layer.
const InputProbe := preload("res://tools/ui_preview/input_probe.gd")

func _preview_dock_labels(dock: EventDockPanel) -> Array[String]:
	var found: Array[String] = []
	var stack: Array[Node] = [dock._rows, dock._log_body]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node == null:
			continue
		for child in node.get_children():
			stack.append(child)
		if node is Label:
			found.append((node as Label).text)
	return found

## ---- THE LONG DETAIL — the phrase that used to set the row's minimum width -------------------
## Taken from the play report: a hunt outcome whose detail carries eight tokens. The row's MAIN label
## has always clipped; the detail beside it did not, so this string WAS the row's minimum width — the
## card grew out of `_root` (a plain `Control`, which does not clip) and the overhang drew over the
## right dock's cards. Spelled out here rather than composed, because the claim is about THIS phrase.
## The sim's own spelling — `expeditions.rs hunt_report_event` writes `format!("The {species} hunt")`,
## and the claim below is about how much of the ROW's width that label and this detail each get, so a
## label invented here would be measuring a fixture rather than the reported case.
const LONG_DETAIL_LABEL := "The Wild Aurochs hunt"

const LONG_DETAIL := "engaged=0.340 fled=0.068 carried_biomass=0 wasted_biomass=0 hunters_killed=0.007 hunters_wounded=0.020 outcome=Fight species=Wild Aurochs"

## A short-detail row beside it, so a cap that trimmed EVERY row is distinguishable from one that
## bites only on the long ones. Without it every claim below passes on a fixed detail column.
## **ITS KEY MUST NOT BE ONE `HudEventVocab.DETAIL_KEY_HIDDEN` SWALLOWS.** The first draft used
## `count=1`, which `detail_phrase` renders as the empty string — so the row drew no detail label at
## all and the claim below was making a statement about a control that was not there.
const SHORT_DETAIL_LABEL := "An elder died of cold in Windhollow"

const SHORT_DETAIL := "cause=cold"

## The bar's own states: a turn, a failed order whose headline is a sentence, a headline said twice.
const BAR_TURN := 7
const BAR_FAILED := "Work the ground failed"
const BAR_TWICE := "Scouts home"
const BAR_OTHER := "Trade done"
const BAR_WHY := "Nobody stands near enough."
const BAR_ROWS := 2

## …and a MEDIUM one, which is the row that pins "not trimmed": long enough that the old hard 210px
## column would have ellipsised it, short enough that a default-width strip can pay for it in full.
## The long row cannot make that claim — see the walk.
const MEDIUM_DETAIL_LABEL := "The Roe Deer hunt"

const MEDIUM_DETAIL := "carried_biomass=12.500 wasted_biomass=1.250 species=Roe Deer"

## **THE ROW THE BUG REPORT WAS ACTUALLY ABOUT, and the one shape the three above cannot stage.** A
## long detail that ALSO carries a `Work tab` link: `_make_event_row` appends that `Button` to the
## same `HBoxContainer` for any row whose `status=` is one `DETAIL_STATUS_WORK_LINK` names and which
## carries a `band=` id, and the link is deliberately NOT `clip_text` (see `_make_work_tab_link`), so
## its whole word sits in the row's minimum BESIDE the detail's cap.
##
## Without it the widest row in this block carries no link, `ROW_FURNITURE_WIDTH` is measured on a
## row that has none, and the overflow this whole section pins stays open for exactly the row that
## reported it. It is the reported line verbatim, with the `band=` token the sim now writes.
const LINKED_LONG_DETAIL_LABEL := "foragers at (44, 18) cut to 1 — too few workers"

const LINKED_LONG_DETAIL := "status=trimmed reason=too_few_workers kind=forage x=44 y=18 band=5 workers=1 lost=1"

func _event_dock_long_detail_fixture() -> Array:
	return [
		{"tick": 91, "kind": "died", "faction": 0,
			"label": SHORT_DETAIL_LABEL, "detail": SHORT_DETAIL, "seq": 1201},
		{"tick": 91, "kind": "hunt", "faction": 0,
			"label": MEDIUM_DETAIL_LABEL, "detail": MEDIUM_DETAIL, "seq": 1202},
		{"tick": 91, "kind": "hunt", "faction": 0,
			"label": LONG_DETAIL_LABEL, "detail": LONG_DETAIL, "seq": 1203},
		{"tick": 91, "kind": "forage", "faction": 0,
			"label": LINKED_LONG_DETAIL_LABEL, "detail": LINKED_LONG_DETAIL, "seq": 1204},
	]




## The `Work tab` link on `row`, or `null`. It is the row's only `Button`, which is a sturdier test
## than an index: the detail phrase may be absent, and then the link sits where the detail would.
func _row_work_link(row: Control) -> Button:
	if row.get_child_count() == 0:
		return null
	for child in row.get_child(0).get_children():
		if child is Button:
			return child as Button
	return null

## How many rows on the bar mount a `Work tab` link.
func _work_link_row_count(dock: EventDockPanel) -> int:
	var count := 0
	for row in dock._rows.get_children():
		if _row_work_link(row as Control) != null:
			count += 1
	return count

## The bar's one `Work tab` link, or `null` — paired with the count above, which is what makes "the
## one" a claim rather than an assumption.
func _first_work_link(dock: EventDockPanel) -> Button:
	for row in dock._rows.get_children():
		var link := _row_work_link(row as Control)
		if link != null:
			return link
	return null

func run(harness) -> void:
	h = harness
	# The claims here are about the room left between BOTH columns.
	WorldFx.occupy_right_dock(h._hud, true)
	await h._settle()

	# ---- THE EVENT DOCK (issue #272) ---------------------------------------------------------
	# Its own CanvasLayer, injected here and freed below, so it exists only for the frames that judge
	# it. The reservation is pushed into the HUD by hand — `Main` owns that fan-out and `Main` is
	# never instanced here — so the frames show the HUD reflowing off the reserved strip exactly as
	# it does live.
	h._hud.clear_selection()
	h._hud._selection._selected_tile_info.clear()
	await h._settle()
	var event_dock: EventDockPanel = EVENT_DOCK_SCENE.instantiate()
	h.add_child(event_dock)
	await h.get_tree().process_frame
	# What `Main` wires: the events' height into the HUD's layout, and the layout back to the block.
	var layout: ScreenLayoutController = h._hud.screen_layout()
	var push_height := func(height: float, glass: bool) -> void: h._hud.set_events_extent(height, glass)
	var push_layout := func() -> void: h.MAIN_SCRIPT.forward_screen_layout(layout, null, event_dock)
	event_dock.height_changed.connect(push_height)
	h._hud.screen_layout_changed.connect(push_layout)
	push_height.call(event_dock.drawn_height(), true)
	push_layout.call()

	# **THE DOCK RESERVES NOTHING FROM EITHER SURFACE.** Asserted as the absence of the API rather
	# than as a zero it might publish: a reservation of 0 and no reservation at all look identical
	# from the outside, and the bug this replaces (a full-width `SIDE_TOP` reservation behind a
	# centre-bounded strip, so the map dropped and the ends came back as black bars) was a live
	# reservation, not a zero one. If either member returns, `Main` can be wired back to it by
	# reflex and nothing else here would notice.
	h._assert_hud("the dock publishes no `reservation_changed` — it overlays the map, it does not reserve",
		not event_dock.has_signal("reservation_changed"))
	h._assert_hud("…and no `current_reservation_size` for anything to fan out",
		not event_dock.has_method("current_reservation_size"))

	# THE ROLLBACK REGRESSION. `CommandEventLog` is checkpoint state, so a rollback restores it
	# INCLUDING its `next_seq` counter and the replayed events REUSE sequence numbers the client has
	# already seen. A rollback publishes a FULL frame, which is why `Main` clears the dock on every
	# full snapshot BEFORE applying its events — without that clear the dock suppresses every replayed
	# row as a duplicate `seq` and goes on showing a plausible but stale log, silently. Drive exactly
	# that: a batch, then `reset()` (what the full frame does), then rows REUSING those `seq` values
	# with different labels. The new labels must be what the dock holds.
	event_dock.reset()
	event_dock.ingest_events(_event_dock_rollback_before())
	h._assert_hud("rollback: the pre-rollback batch is held",
		_preview_event_label_count(event_dock, EVENT_DOCK_ROLLBACK_BEFORE_LABEL) == 1)
	event_dock.reset()
	event_dock.ingest_events(_event_dock_rollback_after())
	h._assert_hud("rollback: a replayed event REUSING a seen `seq` is shown, not swallowed as a duplicate",
		_preview_event_label_count(event_dock, EVENT_DOCK_ROLLBACK_AFTER_LABEL) == 1)
	h._assert_hud("rollback: …and the pre-rollback row it replaced is gone, not stacked beside it",
		_preview_event_label_count(event_dock, EVENT_DOCK_ROLLBACK_BEFORE_LABEL) == 0)

	# THE FULL FRAME'S TURN IS THE DOCK'S CURRENT TURN — the ordering twin of the clear above.
	# `reset()` sets `_current_turn = -1` and `set_current_turn` only ever RAISES it, so stamping the
	# turn BEFORE the clear is simply erased: the dock's idea of "now" then decays to the newest
	# RETAINED event's tick — or `-1` on an empty ring, where `_prune()` no-ops entirely — and a
	# client-side `note_system` posted before the next frame is stamped, and grouped in the expanded
	# log, under a turn it did not happen on.
	#
	# **Driven through `Main.apply_event_dock_frame`, the shipped sequence itself.** An assertion that
	# re-typed reset → turn → retention → ingest here would pass on whatever order `Main` chose, which
	# is the only thing under test. Read off `_current_turn` and the stored row's `tick`, never off the
	# rendered rows: the stamp is applied at ingest, and a render-scoped read narrows to whichever turn
	# groups the log happens to be showing.
	h.MAIN_SCRIPT.apply_event_dock_frame(event_dock, _event_dock_resync_frame(), false)
	# The premise first. If the frame's own event were pruned away, "the newest retained event's tick"
	# would be a claim about an empty ring and the turn assertion below would prove nothing.
	h._assert_hud("resync: the full frame's own event is retained",
		_preview_event_label_count(event_dock, EVENT_DOCK_RESYNC_LABEL) == 1)
	h._assert_hud("full snapshot: the dock's current turn is the FRAME's turn, not the newest event's tick",
		event_dock._current_turn == EVENT_DOCK_RESYNC_TURN)
	event_dock.note_system(EVENT_DOCK_RESYNC_NOTE_LABEL)
	h._assert_hud("…so a client note posted after that frame is stamped with the frame's turn",
		_preview_event_tick(event_dock, EVENT_DOCK_RESYNC_NOTE_LABEL) == EVENT_DOCK_RESYNC_TURN)
	# THE EMPTY-RING CASE, which no ingested event can rescue: nothing is appended, so the current turn
	# is whatever the sequence left behind — the frame's turn, or the `-1` that renders as `T—`.
	h.MAIN_SCRIPT.apply_event_dock_frame(event_dock, _event_dock_empty_ring_frame(), false)
	h._assert_hud("full snapshot with an EMPTY ring: the current turn is still the frame's turn",
		event_dock._current_turn == EVENT_DOCK_EMPTY_RING_TURN)
	event_dock.note_system(EVENT_DOCK_EMPTY_RING_NOTE_LABEL)
	h._assert_hud("…and a note on an empty ring is stamped with it, not left unstamped",
		_preview_event_tick(event_dock, EVENT_DOCK_EMPTY_RING_NOTE_LABEL) == EVENT_DOCK_EMPTY_RING_TURN)
	# Hand the retention window back to the shipped default: the frames below print it in the expanded
	# log's footer, and this block's fixture deliberately states a different one to keep the sequence's
	# retention step live rather than early-outing on an unchanged value.
	event_dock.set_retention_turns(EventDockPanel.DEFAULT_RETENTION_TURNS)

	# A `seq` of ZERO is a SENTINEL, not a key: it is the FlatBuffers default and means the row never
	# went through `CommandEventLog::push`. Keyed on, every such row would collide onto one. Two rows
	# that differ only in label must therefore both survive.
	event_dock.reset()
	event_dock.ingest_events(_event_dock_zero_seq_fixture())
	h._assert_hud("seq 0 is a sentinel, not a key: two unsequenced rows do not collide",
		event_dock._events.size() == EVENT_DOCK_ZERO_SEQ_ROWS)

	# THE BAND NAME IS THE CLIENT'S. An event label is composed sim-side with no roster in reach, so it
	# spells the band out from its durable id (`Band 3`); the HUD's roster says that band is `Ashfell`,
	# and the dock must say so too — bounded at a digit boundary, so a `Band 3` fixture cannot rewrite
	# the `Band 30` beside it.
	event_dock.reset()
	event_dock.set_band_labels(EVENT_DOCK_BAND_LABELS)
	event_dock.ingest_events(_event_dock_band_label_fixture())
	h._assert_hud("band label: the sim's id-spelled `Band 3` is re-labelled to the roster's own name",
		_preview_event_label_count(event_dock, EVENT_DOCK_RELABELLED, true) == 1)
	h._assert_hud("band label: an id the roster does not know keeps the sim's own label untouched",
		_preview_event_label_count(event_dock, EVENT_DOCK_UNKNOWN_BAND_LABEL, true) == 1)
	h._assert_hud("band label: the substitution stops at a DIGIT boundary (`Band 3` ≠ `Band 30`)",
		_preview_event_label_count(event_dock, EVENT_DOCK_DIGIT_BOUNDARY_LABEL, true) == 1)
	# **A SHIPMENT'S `destination=` TAKES THE SAME SWAP** (arc #527), and it needed a SECOND spelling
	# rather than a second use of the first: the sim writes a sending band as `Band 3` and a
	# shipment's destination as `band 30` — different case, different producer — so one shared format
	# would have looked right and never fired. Both roles resolve in this one line.
	h._assert_hud("band label: a shipment's `destination=` id is re-labelled too",
		_preview_event_label_count(event_dock, EVENT_DOCK_SHIPMENT_RELABELLED, true) == 1)
	# **AN EMPTY NAME IS NOT A NAME.** `band_label_for_id` answers `""` for a band the roster does not
	# hold, and the map is published wholesale — so the swap has to refuse an empty replacement rather
	# than deleting the band out of the sentence and leaving `A child came of age in `.
	event_dock.reset()
	event_dock.set_band_labels(EVENT_DOCK_BAND_LABELS_WITH_EMPTY)
	event_dock.ingest_events(_event_dock_band_label_fixture())
	h._assert_hud("band label: an EMPTY client name leaves the sim's own label standing",
		_preview_event_label_count(event_dock, EVENT_DOCK_UNKNOWN_BAND_LABEL, true) == 1)
	event_dock.set_band_labels({})

	# THE PREFS FILE THAT EXISTS BUT HAS NO `[events]` SECTION — i.e. every player upgrading into
	# this build, whose `narrative.cfg` already carries the voice register and `[hud_panels]`. This
	# escaped the first pass because the harness pointed the override at a path that did not exist
	# at all, so `ConfigFile.load` failed and `_load_prefs` returned before it ever read a key.
	# `channels` is the ONLY key whose absence cannot be expressed as a plain default: absent means
	# "every channel on", a stored EMPTY array means the player turned them all off, and collapsing
	# those two is what a naive `[]` default would do. Both branches are walked here.
	_write_event_prefs_without_section()
	event_dock._load_prefs()
	h._assert_hud("prefs: an existing file with no [events] section leaves every channel ON",
		_preview_event_channels_all_on(event_dock))
	_write_event_prefs_with_channels([])
	event_dock._load_prefs()
	h._assert_hud("prefs: a STORED empty channel list is all-off, not mistaken for an absent key",
		not _preview_event_channels_all_on(event_dock))
	_write_event_prefs_without_section()
	event_dock._load_prefs()

	# AN IGNORED KIND IS DROPPED AT INGEST, IN BOTH INLETS. `Advance 1 turn.` is the line that
	# produced this rule: a receipt for a button the player pressed a second ago, restated on the
	# notification bar as if it were news. It rides `command_echo` now, which
	# `HudEventVocab.IGNORED_KINDS` names, and the claim is the strong one — never STORED, not merely
	# never shown — so every assertion below reads the dock's own accumulator rather than its rows.
	#
	# THE COMPANIONS ARE THE POINT. A genuine System fault and a world event share the batch, so a
	# dock that simply ignored everything would fail here instead of passing.
	var prior_detail: String = event_dock._detail_level
	event_dock.reset()
	event_dock.ingest_events(_event_dock_ignored_kind_fixture())
	event_dock.note_system(EVENT_DOCK_ECHO_NOTE_LABEL, "", false, HudEventVocab.KIND_COMMAND_ECHO)
	event_dock.note_system(EVENT_DOCK_SYSTEM_FAULT_LABEL, "", true)
	h._assert_hud("ignored kind: the positive companion — a genuine System FAULT is held",
		_preview_event_label_count(event_dock, EVENT_DOCK_SYSTEM_FAULT_LABEL) == 1)
	h._assert_hud("ignored kind: …and so is the world event that shared the batch",
		_preview_event_label_count(event_dock, EVENT_DOCK_ECHO_COMPANION_LABEL) == 1)
	h._assert_hud("ignored kind: nothing of the kind is in the STORED pool at all",
		_preview_event_kind_count(event_dock, HudEventVocab.KIND_COMMAND_ECHO) == 0)
	h._assert_hud("ignored kind: dropped through the `ingest_events` inlet",
		_preview_event_label_count(event_dock, EVENT_DOCK_ECHO_INGEST_LABEL) == 0)
	h._assert_hud("ignored kind: dropped through the `note_system` inlet too — a filter on one is a trap",
		_preview_event_label_count(event_dock, EVENT_DOCK_ECHO_NOTE_LABEL) == 0)
	# …and it consumed no de-duplication slot on the way out: a LATER row reusing the ignored row's
	# `seq` must still land. Filtering after the de-dup would swallow this one.
	event_dock.ingest_events(_event_dock_ignored_seq_reuse_fixture())
	h._assert_hud("ignored kind: it burned no `seq` slot — a later row reusing that seq still lands",
		_preview_event_label_count(event_dock, EVENT_DOCK_ECHO_SEQ_REUSE_LABEL) == 1)
	# THE CONFIGURATION WHERE EVERY OTHER FILTER HAS GIVEN UP: the `Everything` floor with both
	# channels on. A detail-floor or channel-toggle mechanism leaks here; ignoring at ingest cannot.
	event_dock.set_detail_level(HudEventVocab.RUNG_ROUTINE)
	for channel_variant in HudEventVocab.CHANNEL_ORDER:
		event_dock.set_channel_enabled(String(channel_variant), true)
	h._assert_hud("ignored kind: still absent at the `Everything` floor with both channels on",
		_preview_visible_label_count(event_dock, EVENT_DOCK_ECHO_INGEST_LABEL) == 0
			and _preview_visible_label_count(event_dock, EVENT_DOCK_ECHO_NOTE_LABEL) == 0)
	h._assert_hud("ignored kind: …a floor at which the System fault beside it IS visible",
		_preview_visible_label_count(event_dock, EVENT_DOCK_SYSTEM_FAULT_LABEL) == 1)
	event_dock.set_detail_level(prior_detail)

	event_dock.reset()
	event_dock.ingest_events(WorldFx.event_dock_fixture())
	h._assert_hud("seq de-dup: two identical same-turn raids are TWO events, not one",
		_preview_event_kind_count(event_dock, "battle_ended") == EVENT_DOCK_DUPLICATE_RAIDS)
	# And the SIGNATURE fallback still de-dupes a row with no usable `seq`, so a mixed frame cannot
	# duplicate every row every turn. It is a degrade path, not a second mechanism — it carries the
	# old collapse-two-identical-rows bug for exactly the rows that give it no better key.
	var seqless := [{"tick": 47, "kind": "forage", "label": "A row with no seq", "detail": ""}]
	event_dock.ingest_events(seqless)
	event_dock.ingest_events(seqless)
	h._assert_hud("seq de-dup: a row carrying no usable seq still falls back to the signature",
		_preview_event_label_count(event_dock, "A row with no seq") == 1)

	# The client's own System-channel note — the Inspector's console chatter routed onto the dock,
	# in the shape `Inspector._append_command_log` emits it (the LINE is the label; there is no
	# separate detail, or the only words that matter end up at the far end of the bar).
	event_dock.note_system("Command socket lost — reconnecting", "", true)

	# event_dock_rows — THE SHIPPED DEFAULT: 2 rows, the `notable` floor. Opened and
	# closed first, which is what a player does and what marks the alerts read, so this frame shows
	# the plain newest-first bar rather than the pinned one (that is its own state below).
	event_dock.set_expanded(true)
	event_dock.set_expanded(false)
	await h._settle()
	await h._save("event_dock_rows")
	# **THE DEMOGRAPHIC RUNGS SPLIT ON HEAD-COUNT**, and both directions were reported live, so both
	# are pinned. A rung table is one dict entry away from either regression at any time.
	#   • A change to how many people the band HAS must reach the default floor. `born` shipped
	#     Routine — below `DEFAULT_DETAIL_LEVEL` — so a birth never appeared unless the player chose
	#     "Everything": a population counter ticking up while the bar said nothing.
	#   • A bracket TRANSITION must not. `came_of_age` shipped Notable and was reported as too much
	#     noise — it fires constantly while the population never moves, filling the default floor
	#     with rows that answer no question.
	# Asserted as a PAIR: either one alone passes on a table that has collapsed every demographic
	# kind onto the same rung, which is exactly the state both reports were complaining about.
	var default_floor: Array = HudEventVocab.DETAIL_FLOOR[HudEventVocab.DEFAULT_DETAIL_LEVEL]
	for kind in ["born", "died", "migrated"]:
		h._assert_hud("head-count change `%s` passes the DEFAULT detail floor" % kind,
			default_floor.has(String(HudEventVocab.RUNG_BY_KIND[kind])))
	for kind in ["came_of_age", "aged"]:
		h._assert_hud("bracket transition `%s` is BELOW the default floor — it is not news" % kind,
			not default_floor.has(String(HudEventVocab.RUNG_BY_KIND[kind])))

	await _placement_states(event_dock, layout, push_layout)

	# ---- NO RAW WIRE TOKEN EVER REACHES A ROW -------------------------------------------------
	# The defect: rows printed the sim's detail verbatim, so one read `category=settle_site at
	# (64,36)`. Stated as the GENERAL property rather than spot-checking three strings — every Label
	# the dock renders, bar and log, must be free of `=`. The two guards under it are what stop that
	# being vacuous: the walk must have seen labels at all, and the pool must actually CONTAIN a raw
	# `=` for one to have been able to leak.
	event_dock.set_detail_level(HudEventVocab.RUNG_ROUTINE)
	event_dock.set_expanded(true)
	await h._settle()
	var raw_tokens := 0
	for event in event_dock._events:
		if String(event["detail"]).contains("="):
			raw_tokens += 1
	h._assert_hud("precondition: the pool really does hold raw `key=value` details (%d of them)" % raw_tokens,
		raw_tokens > 0)
	var scanned := 0
	var leaked := ""
	for label in _preview_dock_labels(event_dock):
		scanned += 1
		if label.contains("=") and leaked == "":
			leaked = label
	h._assert_hud("precondition: the scan actually walked the rendered rows (%d labels)" % scanned,
		scanned > 0)
	h._assert_hud("no rendered row carries a raw wire token — %d labels scanned, worst offender %s"
			% [scanned, "none" if leaked == "" else "\"%s\"" % leaked],
		leaked == "")

	# **NO RENDERED DETAIL CARRIES A TRAILING-ZERO DECIMAL.** The sim writes casualties with `{:.3}`,
	# which is honest on the wire (a `Scalar` really can be fractional) and DEBUG OUTPUT on a
	# notification bar — `Killed 2.000` is a float where the player is owed a count. Stated as the
	# general property, like the `=` one, and guarded the same way: the pool must actually hold a
	# `.000` for one to have reached the screen.
	# Re-seeded so the casualty rows are on the NEWEST turns and therefore inside the log's window.
	# THIS MATTERS: the pin fixture that ran before this put its raid seven turns back, outside the
	# five the log shows, so the scan walked rows that never had a padded number in them and passed
	# with the trim reverted. The precondition below counts the POOL, so it cannot catch that on its
	# own — the scan has to cover the whole pool too.
	event_dock.reset()
	event_dock.ingest_events(WorldFx.event_dock_fixture())
	await h._settle()
	var padded_wire := 0
	for event in event_dock._events:
		if String(event["detail"]).contains(".000"):
			padded_wire += 1
	h._assert_hud("precondition: the pool really does hold `{:.3}` wire numbers (%d of them)" % padded_wire,
		padded_wire > 0)
	# TWO scans, and the second is what makes the first honest. The rendered labels are what the
	# player actually sees; `detail_phrase` over EVERY retained event is the complete property, and it
	# cannot go vacuous by an event drifting out of the log's five-turn window.
	var padded := ""
	for label in _preview_dock_labels(event_dock):
		if _has_padded_decimal(label) and padded == "":
			padded = label
	for event in event_dock._events:
		var phrase := EventDockPanel.detail_phrase(String(event["detail"]))
		if _has_padded_decimal(phrase) and padded == "":
			padded = phrase
	h._assert_hud("no detail renders with a trailing-zero decimal, on screen or in the pool — worst offender %s"
			% ("none" if padded == "" else "\"%s\"" % padded),
		padded == "")
	# **THE TRIM IS NOT A ROUND**, and this is the assertion that stops someone "simplifying" it into
	# an `int()`. A casualty count reading `2` when the sim said `1.5` is a lie the player cannot
	# detect, so a genuinely fractional value has to survive intact.
	h._assert_hud("a fractional wire number survives UN-ROUNDED (`fled=1.750` -> `%s`)"
			% EventDockPanel.detail_phrase("fled=1.750"),
		EventDockPanel.detail_phrase("fled=1.750") == "Fled 1.75")
	h._assert_hud("…while a whole one loses its padding (`fled=2.000` -> `%s`)"
			% EventDockPanel.detail_phrase("fled=2.000"),
		EventDockPanel.detail_phrase("fled=2.000") == "Fled 2")
	# A bare integer must not be touched — `rstrip("0")` on `100` would answer `1`, which the trim
	# avoids only by returning early when there is no decimal point at all.
	h._assert_hud("…and a whole number with trailing zeros is left ALONE (`warriors=100` -> `%s`)"
			% EventDockPanel.detail_phrase("warriors=100"),
		EventDockPanel.detail_phrase("warriors=100") == "Warriors 100")
	h._assert_hud("the LABEL's own casualty count is not repeated beside it (`killed=3.000 wounded=1.000` -> `%s`)"
			% EventDockPanel.detail_phrase("killed=3.000 wounded=1.000"),
		EventDockPanel.detail_phrase("killed=3.000 wounded=1.000") == "1 wounded")
	# PEOPLE ARE COUNTED WHOLE: a fractional wounded count floors (never rounds up) and hides below one.
	h._assert_hud("wounded people are whole: 1.750 -> `1 wounded`, 0.572 hidden, 2.000 -> `2 wounded`",
		EventDockPanel.detail_phrase("wounded=1.750") == "1 wounded"
		and EventDockPanel.detail_phrase("wounded=0.572") == ""
		and EventDockPanel.detail_phrase("wounded=2.000") == "2 wounded")

	# AN UNKNOWN KEY AND AN UNKNOWN VALUE STILL RENDER AS ENGLISH. The sim adds kinds and tokens with
	# no schema change, so a token with no table row is the COMMON case over time — the generic
	# fallback is what makes a raw identifier on screen impossible by construction rather than by
	# anyone remembering to add a row. Asserted on `detail_phrase` directly: a rendered row would also
	# pass while silently dropping the fragment, which is the other way to get this wrong.
	h._assert_hud("unknown VALUE renders as English (`quarry_state=half_eaten` -> `%s`)"
			% EventDockPanel.detail_phrase("quarry_state=half_eaten"),
		EventDockPanel.detail_phrase("quarry_state=half_eaten") == "Half eaten")
	h._assert_hud("unknown NUMERIC key keeps its key (`spoiled_units=7` -> `%s`)"
			% EventDockPanel.detail_phrase("spoiled_units=7"),
		EventDockPanel.detail_phrase("spoiled_units=7") == "Spoiled units 7")
	h._assert_hud("the reported row renders as prose (`category=settle_site at (64,36)` -> `%s`)"
			% EventDockPanel.detail_phrase("category=settle_site at (64,36)"),
		EventDockPanel.detail_phrase("category=settle_site at (64,36)") == "Settle site · (64, 36)")
	h._assert_hud("a value containing a SPACE survives the token walk (`species=Grey Wolf`)",
		EventDockPanel.detail_phrase("killed=2.000 species=Grey Wolf").ends_with("Grey Wolf"))
	h._assert_hud("keys the LABEL already carries are dropped (`band=3 count=4 direction=out` -> `%s`)"
			% EventDockPanel.detail_phrase("band=3 count=4 direction=out"),
		EventDockPanel.detail_phrase("band=3 count=4 direction=out") == "departed")
	event_dock.set_expanded(false)
	event_dock.set_detail_level(HudEventVocab.RUNG_NOTABLE)
	await h._settle()

	await _pointer_states(event_dock)

	event_dock.set_expanded(false)
	event_dock.set_recent_count(EVENT_DOCK_MAX_ROWS)
	event_dock.set_detail_level(HudEventVocab.RUNG_ALERT)
	event_dock.reset()
	event_dock.ingest_events(_event_dock_founding_fixture())
	await h._settle()
	await h._save("event_dock_band_founded")
	var founding_text := " ".join(_preview_dock_labels(event_dock))
	h._assert_hud("a split reaches the ALERTS-ONLY floor — both the deed and its refusal",
		founding_text.contains(FOUNDING_LABEL) and founding_text.contains(FOUNDING_REFUSAL_LABEL))
	h._assert_hud("the refusal's prose detail is shown as ONE sentence, not as middot-joined words — got \"%s\""
			% EventDockPanel.detail_phrase(FOUNDING_REFUSAL_DETAIL),
		EventDockPanel.detail_phrase(FOUNDING_REFUSAL_DETAIL) == FOUNDING_REFUSAL_DETAIL)
	# …and the token walk is UNTOUCHED by that branch, which is the half a prose-only claim cannot
	# make: a detail that IS the machine contract must still be rendered from it. Every token of a
	# split's detail is numeric — `status=split` aside — so none of them has to be last, and the walk
	# has to reach ALL of them.
	var founded_phrase := EventDockPanel.detail_phrase(FOUNDING_DETAIL)
	h._assert_hud("a split's token detail is still rendered as prose — got \"%s\"" % founded_phrase,
		not founded_phrase.contains("=") and founded_phrase.contains(
			HudEventVocab.DETAIL_PHRASE_SEPARATOR))

	# ---- A SHORT BAND SHEDS A CREW — the rung, and the way to what it cut -----------------------
	# **THE DEFECT THIS BLOCK EXISTS FOR IS AN ABSENCE.** `status=trimmed` and `status=pruned` ride
	# their VERB's kind (`forage` / `hunt`), every one of which is `RUNG_ROUTINE`, and the dock's
	# default floor is `RUNG_NOTABLE` — so a band going 6 → 3 said nothing at all to a player on
	# default settings, which reads as the number the player just set moving on its own.
	#
	# **RENDERED AT THE DEFAULT FLOOR, and the floor is the whole point.** A frame taken at
	# `Everything` would show the plain receipt too and prove nothing; here the rows that must be
	# heard are the rows that are drawn, and the receipt beside them is filtered out. Every floor
	# claim below reads `_visible_events()` rather than the drawn bar, so it is about the FLOOR and
	# not about which surface happens to be open.
	#
	# ⛔ **AND THE LOG IS OPEN, because the bar caps at `RECENT_COUNT_MAX` (4) and this fixture stages
	# SIX status rows.** All three rungs have to be in ONE render — that is the whole claim the glyph
	# assertions make — and collapsed, the two oldest are pushed off the bar, which silently turned
	# `trimmed` and the linked hunt row into rows nobody could sample. Expanded, `_render_bar` draws a
	# single title line and `_log_body` draws every visible event, so there is no double-count either.
	#
	# **THE RUNGS ARE ASSERTED, NOT INFERRED FROM THE PICTURE.** A row drawn at the wrong importance
	# is invisible to a default player and looks perfectly fine in a frame that renders everything, so
	# every claim below reads the stamped rung off the accumulator.
	event_dock.set_recent_count(EVENT_DOCK_MAX_ROWS)
	event_dock.set_detail_level(HudEventVocab.DEFAULT_DETAIL_LEVEL)
	event_dock.reset()
	event_dock.ingest_events(_event_dock_shed_fixture())
	event_dock.set_expanded(true)
	await h._settle()
	await h._save("event_dock_crew_cut")
	h._assert_hud("a crew merely CUT is Notable — the player asked for six and got three, which is no receipt (got %s)"
			% _preview_event_rung(event_dock, SHED_TRIMMED_LINKLESS_LABEL),
		_preview_event_rung(event_dock, SHED_TRIMMED_LINKLESS_LABEL) == HudEventVocab.RUNG_NOTABLE)
	h._assert_hud("a take NARROWED under the crew is Notable too (got %s)"
			% _preview_event_rung(event_dock, SHED_PRUNED_LABEL),
		_preview_event_rung(event_dock, SHED_PRUNED_LABEL) == HudEventVocab.RUNG_NOTABLE)
	h._assert_hud("a row DESTROYED outright stays on the Alert rung it already had (got %s)"
			% _preview_event_rung(event_dock, SHED_LAPSED_LABEL),
		_preview_event_rung(event_dock, SHED_LAPSED_LABEL) == HudEventVocab.RUNG_ALERT)
	h._assert_hud("…and the SAME KIND with no `status=` token is still a Routine receipt (got %s)"
			% _preview_event_rung(event_dock, SHED_RECEIPT_LABEL),
		_preview_event_rung(event_dock, SHED_RECEIPT_LABEL) == HudEventVocab.RUNG_ROUTINE)
	h._assert_hud("the cut reaches the DEFAULT floor, which is the whole defect",
		_preview_visible_label_count(event_dock, SHED_TRIMMED_LINKLESS_LABEL) == 1)
	# ---- …AND THE TWO RUNGS ARE DRAWN APART ----------------------------------------------------
	# **THE SECOND DEFECT ON THIS FRAME, AND IT IS THE OPPOSITE SHAPE OF THE FIRST.** The rungs above
	# were always right; all four rows then drew the SAME `⚠`, so the ladder did real work in
	# filtering and was invisible on the line. Reported from play as *"losing hunts and scouts is an
	# alert but foragers are notable"* — which is not the rule at all, and is exactly the conclusion a
	# player reaches from two identically-drawn rows at two different rungs.
	#
	# **SAMPLED OFF THE RENDER, never recomposed.** The expectation is the vocab's named const and the
	# reading is the drawn `Label`'s text, so this compares the glyph the PLAYER sees against the one
	# the table promises — where composing both sides through `HudEventVocab` would assert only that
	# the table agrees with itself.
	#
	# **THE FRAME ALREADY HELD BOTH ROWS, WHICH IS WHY THE CLAIM CAN BE MADE AT ALL.** A trimmed line
	# and a lapsed line are in one fixture and one render here; a frame with only one of them is green
	# with the fix and green with the defect restored.
	var trimmed_ink := _preview_dock_row_ink(event_dock, SHED_TRIMMED_LINKLESS_LABEL)
	var lapsed_ink := _preview_dock_row_ink(event_dock, SHED_LAPSED_LABEL)
	h._assert_hud("a CUT crew reads in the plain ink and a DESTROYED row in the danger ink, so the two rungs read apart",
		trimmed_ink == LookStyle.INK and lapsed_ink == LookStyle.DANGER)
	h._assert_hud("…a NARROWED take, the same rung as a cut, reads the same",
		_preview_dock_row_ink(event_dock, SHED_PRUNED_LABEL) == trimmed_ink)
	h._assert_hud("a STALLED bench is Notable — recoverable, and nothing destroyed (got %s)"
			% _preview_event_rung(event_dock, SHED_STALLED_LABEL),
		_preview_event_rung(event_dock, SHED_STALLED_LABEL) == HudEventVocab.RUNG_NOTABLE
			and _preview_dock_row_ink(event_dock, SHED_STALLED_LABEL) == LookStyle.INK)
	h._assert_hud("…and it reaches the DEFAULT floor, which `craft` alone would not have",
		_preview_visible_label_count(event_dock, SHED_STALLED_LABEL) == 1)
	h._assert_hud("a bench merely CUT is still a `trimmed` — Notable (got %s)"
			% _preview_event_rung(event_dock, SHED_BENCH_TRIMMED_LABEL),
		_preview_event_rung(event_dock, SHED_BENCH_TRIMMED_LABEL) == HudEventVocab.RUNG_NOTABLE)
	h._assert_hud("…while the plain receipt beside it does not — the floor is still doing its job",
		_preview_visible_label_count(event_dock, SHED_RECEIPT_LABEL) == 0)
	# **THE JUMP TO WHAT WAS CUT.** The link is offered only where the sim NAMED a band, so the two
	# rows carrying `band=` wear one and the row that carries only its source does not — the client
	# does not recover a band by parsing `foragers at (60, 0)` out of a rendered sentence.
	var work_links := _preview_dock_work_links(event_dock)
	h._assert_hud("exactly the %d rows that NAME a band offer the jump (got %d links)"
			% [SHED_LINK_BANDS.size(), work_links.size()],
		work_links.size() == SHED_LINK_BANDS.size())
	var linkless_event := {"detail": SHED_TRIMMED_LINKLESS_DETAIL}
	h._assert_hud("…and the row that names no band offers none, rather than jumping somewhere plausible",
		event_dock._work_tab_link_band(linkless_event) == HudConst.NO_BAND_ID)
	var thinnest_link := 0.0
	for link in work_links:
		thinnest_link = link.size.x if thinnest_link == 0.0 else minf(thinnest_link, link.size.x)
	h._assert_hud("…and each is DRAWN wide enough to read and to hit (thinnest %.0f px)"
			% thinnest_link, thinnest_link >= WORK_LINK_MIN_DRAWN_WIDTH)
	var asked_bands: Array[int] = []
	var link_sink := func(band_id: int) -> void: asked_bands.append(band_id)
	event_dock.band_work_tab_requested.connect(link_sink)
	for link in work_links:
		link.pressed.emit()
	event_dock.band_work_tab_requested.disconnect(link_sink)
	h._assert_hud("pressing each link asks once — %d presses, %d asks"
			% [work_links.size(), asked_bands.size()],
		asked_bands.size() == work_links.size())
	asked_bands.sort()
	h._assert_hud("…each carrying the band ITS OWN row named (asked %s, want %s)"
			% [str(asked_bands), str(SHED_LINK_BANDS)], asked_bands == SHED_LINK_BANDS)


	# ---- THE MATERIAL HALF'S TWO KINDS (`docs/plan_standing_upkeep.md` §4.9 item 12) -------------
	# **A KIT WEARING OUT AND A GOOD RUNNING OUT, ON ONE FRAME.** Both are new to the wire and neither
	# had a rung; the `kit_life` pair is what replaced the retired `Gear` row on both pages, and the
	# `material_shortfall` line is what replaced that row's `⚠ 1 band` → *which band* drill-down.
	#
	# **THE FRAME CARRIES BOTH KIT SEAMS AT ONCE**, because the whole claim is that they read APART: a
	# split asserted one row at a time passes on a client that files every `kit_life` line at one rung.
	event_dock.set_recent_count(EVENT_DOCK_MAX_ROWS)
	event_dock.set_detail_level(HudEventVocab.DEFAULT_DETAIL_LEVEL)
	event_dock.reset()
	event_dock.ingest_events(_event_dock_material_fixture())
	event_dock.set_expanded(true)
	await h._settle()
	await h._save("event_dock_material")
	# **THE SEAM IS THE RUNG, and `severity=` is how the sim states which one was crossed.** The
	# thresholds are `equipment.json`'s own `warn_fraction` / `danger_fraction`, resolved sim-side —
	# ⛔ nothing here invents a number, which is why the fixture carries the WORD and not a fraction.
	h._assert_hud("a kit crossing the WARN seam is Notable — a thing to know, not to stop for (got %s)"
			% _preview_event_rung(event_dock, KIT_LIFE_WARN_LABEL),
		_preview_event_rung(event_dock, KIT_LIFE_WARN_LABEL) == HudEventVocab.RUNG_NOTABLE)
	h._assert_hud("…and one crossing the DANGER seam is an Alert — an investment about to be lost (got %s)"
			% _preview_event_rung(event_dock, KIT_LIFE_DANGER_LABEL),
		_preview_event_rung(event_dock, KIT_LIFE_DANGER_LABEL) == HudEventVocab.RUNG_ALERT)
	# **AND THE TWO ARE DRAWN APART**, which is this table's own rule: the hazard on the Alert, the
	# reduction mark on the Notable. A split that filtered correctly and drew identically is the exact
	# defect the `trimmed`/`lapsed` pair was fixed for one block above.
	h._assert_hud("…so the danger row reads in the danger ink and the warn row does not",
		_preview_dock_row_ink(event_dock, KIT_LIFE_DANGER_LABEL) == LookStyle.DANGER
			and _preview_dock_row_ink(event_dock, KIT_LIFE_WARN_LABEL) == LookStyle.INK)
	h._assert_hud("a kit_life line with no severity token falls back to its KIND's Notable rung",
		String(HudEventVocab.RUNG_BY_KIND[KIT_LIFE_KIND]) == HudEventVocab.RUNG_NOTABLE)
	# **A GOOD RUNNING OUT IS AN ALERT, AND IT REACHES THE BAND.** The sim's label names the material
	# and not the band, and `band` is in `DETAIL_KEY_HIDDEN` on the premise that the label already said
	# it — so without the `Work tab` link this row would name no band at all, and the discovery path
	# the faction `Gear` row owned would simply have been deleted.
	h._assert_hud("a material the standing bills outrun is an Alert (got %s)"
			% _preview_event_rung(event_dock, MATERIAL_SHORT_LABEL),
		_preview_event_rung(event_dock, MATERIAL_SHORT_LABEL) == HudEventVocab.RUNG_ALERT)
	h._assert_hud("…and it reaches the DEFAULT floor rather than waiting to be looked for",
		_preview_visible_label_count(event_dock, MATERIAL_SHORT_LABEL) == 1)
	h._assert_hud("…and carries a jump to the band it is about (band %d)" % MATERIAL_SHORT_BAND,
		_preview_dock_link_bands(event_dock).has(MATERIAL_SHORT_BAND))
	# **THE NEGATIVE: a kit_life row offers NO such jump.** The link means *the sim changed a labor row
	# without being asked, go and look at what is left of it*, and a worn spear is neither — a client
	# that mounted the link on every new kind would have made it mean nothing.
	h._assert_hud("…while a worn kit offers no Work-tab jump, its remedy being the bench",
		not _preview_dock_link_bands(event_dock).has(KIT_LIFE_BAND))

	# State event_dock_death_brackets — **A DEATH'S RUNG IS ITS BRACKET** (issue #614). All three
	# brackets in one frame, at the DEFAULT detail floor, so the promotion is visible as a difference
	# rather than asserted one row at a time: the elder line and the two promoted ones are the same
	# kind, the same turn and the same cause, and only `bracket=` separates them.
	event_dock.set_recent_count(EVENT_DOCK_MAX_ROWS)
	event_dock.set_detail_level(HudEventVocab.DEFAULT_DETAIL_LEVEL)
	event_dock.reset()
	event_dock.ingest_events(_event_dock_death_fixture())
	event_dock.set_expanded(true)
	await h._settle()
	await h._save("event_dock_death_brackets")
	# **THE ELDER HALF IS THE CONTROL.** Without it a promotion of the whole kind passes every other
	# claim here, and the reason the kind was Notable in the first place would have been thrown away
	# silently.
	h._assert_hud("an ELDER death stays Notable — bands lose elders as a matter of course (got %s)"
			% _preview_event_rung(event_dock, DIED_ELDER_LABEL),
		_preview_event_rung(event_dock, DIED_ELDER_LABEL) == HudEventVocab.RUNG_NOTABLE)
	h._assert_hud("…a WORKER death is an Alert — labour lost, whatever killed them (got %s)"
			% _preview_event_rung(event_dock, DIED_WORKING_LABEL),
		_preview_event_rung(event_dock, DIED_WORKING_LABEL) == HudEventVocab.RUNG_ALERT)
	h._assert_hud("…and a CHILD death is too, the band's next worker (got %s)"
			% _preview_event_rung(event_dock, DIED_CHILD_LABEL),
		_preview_event_rung(event_dock, DIED_CHILD_LABEL) == HudEventVocab.RUNG_ALERT)
	# **AND THE PROMOTION IS DRAWN**, this table's own rule: the glyph tracks the rung, so a split that
	# filtered correctly and drew identically would be the `trimmed`/`lapsed` defect all over again.
	h._assert_hud("…so the promoted rows read in the danger ink and the elder row does not",
		_preview_dock_row_ink(event_dock, DIED_WORKING_LABEL) == LookStyle.DANGER
			and _preview_dock_row_ink(event_dock, DIED_ELDER_LABEL) == LookStyle.INK)
	h._assert_hud("a died line with no bracket token falls back to its KIND's Notable rung",
		String(HudEventVocab.RUNG_BY_KIND[DIED_KIND]) == HudEventVocab.RUNG_NOTABLE)
	# **THE OTHER TAIL'S CAUSE.** The temperature term grew a second tail, so a death on hot ground
	# reports `cause=heat` and the row has to say so in the same voice the cold one does — reporting it
	# as `cold` would print "died of cold" over a desert, and rendering the token through the generic
	# fallback prints `Heat` in the middle of a sentence.
	#
	# Asked of `detail_phrase` itself, which is the static renderer the row is built from: the vocabulary
	# entry is the whole mechanism, and a check on the raw detail string would pass on a client that had
	# no entry at all.
	var died_heat_phrase := EventDockPanel.detail_phrase(DIED_HEAT_DETAIL)
	h._assert_hud("a death on hot ground says `heat`, lower-case mid-sentence (\"%s\")" % died_heat_phrase,
		died_heat_phrase.contains(DIED_HEAT_CAUSE_PHRASE) \
			and not died_heat_phrase.contains(DIED_HEAT_CAUSE_MISCASED))
	# …and it is a WORKER row, so it takes the promoted rung like its cold twin — the cause changed,
	# the bracket rule did not.
	h._assert_hud("…and a heat death is filed by its BRACKET, exactly as a cold one is (got %s)"
			% _preview_event_rung(event_dock, DIED_HEAT_LABEL),
		_preview_event_rung(event_dock, DIED_HEAT_LABEL) == HudEventVocab.RUNG_ALERT)

	# ---- A LONG DETAIL IS CUT, NOT ALLOWED TO WIDEN THE ROW -------------------------------------
	# A row's unclipped detail must not set the row's minimum width and push it past the events rect.
	await _long_row_states(event_dock)

	# ---- A BAND CHANGES HANDS — the rung, the floor and the name -------------------------------
	# **THE DEFECT THIS BLOCK EXISTS FOR IS AN ABSENCE.** `band_changed_hands` was missing from
	# `RUNG_BY_KIND`, so it took `DEFAULT_RUNG` (`RUNG_ROUTINE`) — below `DEFAULT_DETAIL_LEVEL` — and a
	# player on default settings was never told that a whole band had walked off to another people.
	# It is `band_founded`'s twin one step out: rare, irreversible, a whole band either way, and NOT
	# player-initiated, so the dock is the only surface that can report it at all.
	#
	# **RENDERED AT THE ALERTS-ONLY FLOOR**, the founding block's own idiom: a frame taken at the
	# default floor would show a row that `notable` admits anyway and prove nothing about the rung.
	# The DEFAULT floor is then asked PNG-less below, which is where the reported defect lives.
	event_dock.set_expanded(false)
	event_dock.set_recent_count(EVENT_DOCK_MAX_ROWS)
	event_dock.set_detail_level(HudEventVocab.RUNG_ALERT)
	# The peoples' NAMES, staged the way `Main` ingests the wire's `faction_names` — and reset at the end
	# of the block, so no later frame names a people off this chapter's table.
	FactionNames.update(FACTION_NAMES_FIXTURE)
	event_dock.set_band_labels(HANDOVER_BAND_LABELS)
	event_dock.reset()
	event_dock.ingest_events(_event_dock_handover_gained_fixture())
	await h._settle()
	await h._save("event_dock_band_changed_hands")
	# The rung itself, read off the accumulator rather than inferred from the picture — a row drawn at
	# the wrong importance looks perfectly right in a frame whose floor admits everything.
	h._assert_hud("a band changing hands is an ALERT, like the founding it mirrors (got %s)"
			% _preview_event_rung(event_dock, HANDOVER_GAINED_SIM_LABEL),
		_preview_event_rung(event_dock, HANDOVER_GAINED_SIM_LABEL) == HudEventVocab.RUNG_ALERT)
	h._assert_hud("…so it reaches the ALERTS-ONLY floor, which is what the frame above shows",
		_preview_visible_label_count(event_dock, HANDOVER_GAINED_SIM_LABEL) == 1)
	# **THE REPORTED DEFECT, IN ITS OWN TERMS.** `_visible_events()` rather than the drawn bar, so the
	# claim is about the FLOOR and not about which surface happens to be open.
	event_dock.set_detail_level(HudEventVocab.DEFAULT_DETAIL_LEVEL)
	await h._settle()
	h._assert_hud("…and it is still there at the DEFAULT floor, where it used to be filtered away",
		_preview_visible_label_count(event_dock, HANDOVER_GAINED_SIM_LABEL) == 1)
	# **THE `band=` JOIN IS THIS KIND'S TOO, and it needs no new rule.** The sim spells the band from
	# its durable id, `BAND_ID_TOKEN_LABELS` is walked on every row, and the gaining faction's roster
	# holds the band — so the row says what the rest of the client calls it.
	h._assert_hud("…and the gaining side says the roster's own name for the band it received",
		_preview_event_label_count(event_dock, HANDOVER_GAINED_LABEL, true) == 1)
	# **NO RAW FACTION ID REACHES THE BAR.** `from=`/`to=` are ids with no client name to join to, and
	# the label already names both peoples, so the detail column says nothing at all.
	var handover_phrase := EventDockPanel.detail_phrase(HANDOVER_GAINED_DETAIL)
	h._assert_hud("a handover's detail column is EMPTY — its label carries every token (\"%s\")"
			% handover_phrase,
		handover_phrase == HANDOVER_DETAIL_PHRASE)
	# …and the walk still RUNS, which an empty phrase alone cannot say.
	h._assert_hud("…while an unrelated token on the same line is still rendered as prose",
		EventDockPanel.detail_phrase(HANDOVER_DETAIL_WITH_EXTRA).contains(HANDOVER_EXTRA_PHRASE))
	# **THE LOSING HALF, staged as the OTHER SEAT sees it** — same handover, same kind, and the band is
	# gone from this viewer's roster, so there is no name to join. The sim's own `Band 4` standing is
	# the correct degradation (`_swap_band_label` refuses an absent name), not a missed substitution.
	event_dock.set_band_labels({})
	event_dock.reset()
	event_dock.ingest_events(_event_dock_handover_lost_fixture())
	await h._settle()
	h._assert_hud("the LOSING side is the same Alert, and keeps the sim's `Band 4` — it has no roster row left (got %s)"
			% _preview_event_rung(event_dock, HANDOVER_LOST_SIM_LABEL),
		_preview_event_rung(event_dock, HANDOVER_LOST_SIM_LABEL) == HudEventVocab.RUNG_ALERT
			and _preview_event_label_count(event_dock, HANDOVER_LOST_LABEL, true) == 1)
	await h._save("event_dock_band_changed_hands_lost")
	_people_join_assertions(event_dock)
	_warn_token_assertions(event_dock)

	# ---- A PARTY DEFECTS (issue #512) — the losing seat, then the gaining one ------------------
	# Rendered at the DEFAULT floor, where the player lives: the defection line is ALERT and must be
	# there; the cross-people `migrated` line is NOTABLE and must be there too.
	event_dock.set_detail_level(HudEventVocab.DEFAULT_DETAIL_LEVEL)
	event_dock.set_band_labels(HANDOVER_BAND_LABELS)
	event_dock.reset()
	event_dock.ingest_events(_event_dock_defection_lost_fixture())
	await h._settle()
	await h._save("event_dock_party_defected_lost")
	h._assert_hud("a party defecting is an ALERT on the side that lost it (got %s)"
			% _preview_event_rung(event_dock, DEFECTION_LOST_LABEL),
		_preview_event_rung(event_dock, DEFECTION_LOST_LABEL) == HudEventVocab.RUNG_ALERT)
	h._assert_hud("…and visible at the default floor",
		_preview_visible_label_count(event_dock, DEFECTION_LOST_LABEL) == 1)
	# **THE LOST LINE NAMES NO PLACE.** No `band=`, no coordinate, so nothing to jump to and nothing
	# in the detail column — `side` and `expedition` are both machine tokens.
	var lost_phrase := EventDockPanel.detail_phrase(DEFECTION_LOST_DETAIL)
	h._assert_hud("the lost defection line's detail column is EMPTY (\"%s\")" % lost_phrase,
		lost_phrase == "")
	h._assert_hud("…and it offers no jump anywhere (link bands %s)"
			% str(_preview_dock_link_bands(event_dock)),
		_preview_dock_link_bands(event_dock).is_empty())
	# The cross-people leavers: the band is the roster's own name, and the people is the name the
	# map's faction marks carry, joined on `to=` exactly as `band=` is.
	h._assert_hud("a cross-people leave reads with the roster's band name (\"%s\")" % MIGRATED_OUT_LABEL,
		_preview_event_label_count(event_dock, MIGRATED_OUT_LABEL, true) == 1)
	var out_phrase := EventDockPanel.detail_phrase(MIGRATED_OUT_DETAIL)
	h._assert_hud("…and its `to=` faction id never reaches the bar (\"%s\")" % out_phrase,
		not out_phrase.contains("To") and not out_phrase.contains("1"))
	event_dock.reset()
	event_dock.ingest_events(_event_dock_defection_gained_fixture())
	await h._settle()
	await h._save("event_dock_party_defected_gained")
	h._assert_hud("the GAINING side is ALERT too — one rung per kind (got %s)"
			% _preview_event_rung(event_dock, DEFECTION_GAINED_SIM_LABEL),
		_preview_event_rung(event_dock, DEFECTION_GAINED_SIM_LABEL) == HudEventVocab.RUNG_ALERT)
	h._assert_hud("…and says the roster's own name for the band the party joined",
		_preview_event_label_count(event_dock, DEFECTION_GAINED_LABEL, true) == 1)
	h._assert_hud("the gained line's detail column is EMPTY — no raw `from=` id (\"%s\")"
			% EventDockPanel.detail_phrase(DEFECTION_GAINED_DETAIL),
		EventDockPanel.detail_phrase(DEFECTION_GAINED_DETAIL) == "")
	h._assert_hud("a cross-people arrival reads with the roster's band name (\"%s\")" % MIGRATED_IN_LABEL,
		_preview_event_label_count(event_dock, MIGRATED_IN_LABEL, true) == 1)
	event_dock.set_band_labels({})
	FactionNames.reset()

	await _rung_slip_states(event_dock)

	await _battle_focus_states(event_dock)
	await _pinned_states(event_dock)
	await _bar_words(event_dock)

	h._hud.screen_layout_changed.disconnect(push_layout)
	event_dock.queue_free()
	h._hud.set_events_extent(0.0, false)
	await h.get_tree().process_frame
	await h._settle()
	WorldFx.occupy_right_dock(h._hud, false)
	await h._settle()

## ---- AN UNREAD RAID KEEPS THE LEADING SLOT ----------------------------------------------------
## An alert too old for the rows stands first until the log has been opened.
func _pinned_states(event_dock: EventDockPanel) -> void:
	event_dock.set_expanded(false)
	event_dock.set_recent_count(EVENT_DOCK_MAX_ROWS)
	event_dock.set_detail_level(HudEventVocab.RUNG_NOTABLE)
	event_dock.reset()
	event_dock.ingest_events(_event_dock_pin_fixture())
	await h._settle()
	await h._save("event_dock_pinned_alert")
	var alert: String = _event_dock_pin_fixture()[0]["label"]
	var newest: String = _event_dock_pin_fixture().back()["label"]
	h._assert_hud("pinned alert: the unread raid holds the LEADING slot (%s)" % _leading_message(event_dock),
		_leading_message(event_dock) == alert)
	event_dock.set_expanded(true)
	event_dock.set_expanded(false)
	await h._settle()
	h._assert_hud("…and once the log has been opened the newest leads again (%s)" % _leading_message(event_dock),
		_leading_message(event_dock) == newest)

## ---- WHAT A ROW ON THE BAR SAYS -----------------------------------------------------------------
func _bar_words(event_dock: EventDockPanel) -> void:
	event_dock.set_expanded(false)
	event_dock.set_recent_count(BAR_ROWS)
	event_dock.set_detail_level(HudEventVocab.RUNG_ROUTINE)
	event_dock.reset()
	var turn := BAR_TURN
	h.MAIN_SCRIPT.apply_event_dock_frame(event_dock, {"turn": turn, "command_events": [
		{"tick": turn, "kind": "scout", "faction": 0, "label": BAR_OTHER, "detail": BAR_WHY, "seq": 1},
		{"tick": turn, "kind": "hunt", "faction": 0, "label": BAR_FAILED, "detail": BAR_WHY, "seq": 2},
		{"tick": turn, "kind": "scout", "faction": 0, "label": BAR_TWICE, "detail": BAR_WHY, "seq": 3},
		{"tick": turn, "kind": "scout", "faction": 0, "label": BAR_TWICE, "detail": BAR_WHY, "seq": 4},
	]}, false)
	await h._settle()
	var drawn := _bar_labels(event_dock)
	h._assert_hud("two alike in a turn are one line, and the next different one takes the other (%s)" % [drawn],
		drawn == [BAR_TWICE, BAR_FAILED])
	h._assert_hud("…with both still counted behind the rows (%s)" % event_dock._more_count.text,
		event_dock._more_count.text == HudEventVocab.MORE_FORMAT % 2)
	var failed := _preview_dock_row_line(event_dock, BAR_FAILED)
	h._assert_hud("a failed order says why on the bar, however long its headline",
		failed != null and failed.get_node_or_null("EventDetail") != null)
	var short_row := _preview_dock_row_line(event_dock, BAR_TWICE)
	var why := short_row.get_node_or_null("EventDetail") as Label if short_row != null else null
	h._assert_hud("a short headline's detail is drawn whole (%s)" % [why.text if why != null else "-"],
		why != null and why.text == BAR_WHY and why.size.x >= EventDockPanel.natural_label_width(why) - 1.0)
	h.MAIN_SCRIPT.apply_event_dock_frame(event_dock, {"turn": turn + 1}, true)
	await h._settle()
	var tags: Array = event_dock._rows.find_children("EventTurn", "Label", true, false) \
		.filter(func(tag: Label) -> bool: return tag.visible).map(func(tag: Label) -> String: return tag.text)
	h._assert_hud("the turn going up tags last turn's rows with it (%s)" % [tags],
		tags.size() == BAR_ROWS
			and tags.all(func(text: String) -> bool: return text == HudEventVocab.ROW_TURN_FORMAT % turn))
	var last_out: Array = []
	for row: Node in event_dock._rows.find_children("EventTurn", "Label", true, false):
		var line := row.get_parent()
		var detail := line.get_node_or_null("EventDetail")
		last_out.append(detail == null or detail.get_index() < row.get_index())
	h._assert_hud("the turn word goes last, after any detail (%s)" % [last_out],
		not last_out.is_empty() and not last_out.has(false))
	# Alike in headline but not in what they are about: each keeps its own line.
	var base := {"tick": turn, "label": BAR_TWICE, "rung": HudEventVocab.RUNG_NOTABLE, "detail": "band=1"}
	var failed_base := base.duplicate()
	failed_base["label"] = BAR_FAILED
	for case: Array in [
			["another band", base, {"detail": "band=2"}],
			["another source", base, {"detail": "band=1 source=herd:a"}],
			["an alert", base, {"rung": HudEventVocab.RUNG_ALERT}],
			["another reason for a failed order", failed_base, {"detail": "band=1 why"}]]:
		var other: Dictionary = (case[1] as Dictionary).duplicate()
		other.merge(case[2], true)
		var pool: Array[Dictionary] = [case[1], other]
		h._assert_hud("%s is not folded away" % case[0], event_dock._folded(pool).size() == 2)
	var same: Array[Dictionary] = [base, base.duplicate()]
	h._assert_hud("two that say the same are one line", event_dock._folded(same).size() == 1)


func _bar_labels(event_dock: EventDockPanel) -> Array:
	return event_dock._rows.find_children("EventMessage", "Label", true, false) \
		.map(func(label: Label) -> String: return label.text)

func _leading_message(event_dock: EventDockPanel) -> String:
	var row := event_dock._rows.get_child(0)
	var label := row.find_child("EventMessage", true, false) as Label
	return label.text if label != null else ""

## ---- WHERE THE EVENTS STAND -------------------------------------------------------------------
## The height the collapsed block must have: its rows and the link under them.
func _block_height(rows: int) -> float:
	return EventDockPanel.PAD_TOP + EventDockPanel.ROW_HEIGHT * float(rows + 1)

func _events_pane(layout: ScreenLayoutController) -> bool:
	return layout.glass().has_pane(ScreenLayoutController.EVENTS_PANE)

func _events_left_top(event_dock: EventDockPanel, layout: ScreenLayoutController) -> bool:
	return event_dock._root.position.is_equal_approx(layout.rect(ScreenLayout.ROOM).position)

## The smallest font size any Label or Button under `node` draws at.
func _smallest_type(node: Node) -> int:
	var smallest := 1000
	if node is Label or node is Button:
		smallest = (node as Control).get_theme_font_size("font_size")
	for child in node.get_children():
		smallest = mini(smallest, _smallest_type(child))
	return smallest

func _placement_states(event_dock: EventDockPanel, layout: ScreenLayoutController,
		push_layout: Callable) -> void:
	await h._settle()
	var shipped := EventDockPanel.DEFAULT_RECENT_COUNT
	h._assert_hud("the events stand at the top left of the room (%s)" % str(event_dock._root.position),
		_events_left_top(event_dock, layout) and is_equal_approx(event_dock._root.position.y, 0.0))
	h._assert_hud("…no wider than %.0f (%.0f)" % [ScreenLayout.EVENTS_WIDTH, event_dock._root.size.x],
		is_equal_approx(event_dock._root.size.x, ScreenLayout.EVENTS_WIDTH))
	h._assert_hud("…holding %d rows and the link (%.0f drawn)" % [shipped, event_dock.drawn_height()],
		event_dock._rows.get_child_count() == shipped
			and is_equal_approx(event_dock._root.size.y, _block_height(shipped))
			and is_equal_approx(layout.events_height(), _block_height(shipped)))
	h._assert_hud("…on a glass pane, with no card of their own", _events_pane(layout)
		and event_dock._panel.get_theme_stylebox("panel") is StyleBoxEmpty)
	h._assert_hud("…in the new look's theme, nothing under %d" % LookStyle.NOTE_SIZE,
		event_dock._root.theme == LookStyle.theme()
			and _smallest_type(event_dock._root) >= LookStyle.NOTE_SIZE)
	var held: Array = event_dock._events.duplicate()
	event_dock.reset()
	h._assert_hud("the height does not depend on what there is to say",
		is_equal_approx(event_dock.drawn_height(), _block_height(shipped))
			and is_equal_approx(event_dock._root.size.y, _block_height(shipped)))
	event_dock._events.assign(held)
	event_dock._render()
	await h._settle()

	var events_foot: float = layout.rect(ScreenLayout.EVENTS).end.y
	h._assert_hud("the events take no space from the HUD's layout",
		is_zero_approx(h._hud.layout_root.offset_top) and is_zero_approx(h._hud.layout_root.offset_bottom))
	h._assert_hud("…the floating room starts under them (%.0f, foot %.0f)"
			% [h._hud.floating_room.get_global_rect().position.y, events_foot],
		h._hud.floating_room.get_global_rect().position.y >= events_foot - CO_EDGE_RECT_EPSILON)
	h._assert_hud("…and so does the left column",
		h._hud.left_dock_region.get_theme_constant("margin_top") >= int(events_foot))

	var pool := event_dock._visible_events().size()
	h._assert_hud("the link reads `%s`, with the count of what it holds beyond the rows (\"%s\")"
			% [HudEventVocab.ALL_EVENTS_TEXT, event_dock._more_count.text],
		event_dock._more_button.text == HudEventVocab.ALL_EVENTS_TEXT
			and event_dock._more_count.text == HudEventVocab.MORE_FORMAT % (pool - shipped))
	event_dock._more_button.pressed.emit()
	await h._settle()
	await h._save("event_dock_log")
	var backing := event_dock._panel.get_theme_stylebox("panel") as StyleBoxFlat
	h._assert_hud("pressing it opens the log on solid brown, with no pane behind",
		event_dock.is_expanded() and backing != null and backing.bg_color == LookStyle.BROWN
			and is_equal_approx(backing.bg_color.a, 1.0) and not _events_pane(layout))
	h._assert_hud("…the rows give way to one title line, not a reprint of the newest turn",
		event_dock._rows.get_child_count() == 1 and event_dock._more_button.text == HudEventVocab.CLOSE_TEXT)
	var cap: float = event_dock._viewport_size().y * EventDockPanel.MAX_STRIP_HEIGHT_FRACTION
	h._assert_hud("…drawn inside the cap (%.0f of %.0f) and floating: the layout does not move"
			% [event_dock._root.size.y, cap],
		event_dock._root.size.y <= cap + CO_EDGE_RECT_EPSILON
			and is_equal_approx(layout.events_height(), _block_height(shipped)))
	h._assert_hud("…its controls and rows at %d or above" % LookStyle.NOTE_SIZE,
		_smallest_type(event_dock._root) >= LookStyle.NOTE_SIZE)
	event_dock._more_button.pressed.emit()
	await h._settle()

	# A small screen shows one row whatever the preference.
	var full := layout.rect(ScreenLayout.EVENTS)
	# The HUD's own answer would otherwise come straight back and say this screen is not small.
	h._hud.screen_layout_changed.disconnect(push_layout)
	event_dock.set_layout(full, true)
	await h._settle()
	h._assert_hud("a small screen shows one row (%d)" % event_dock._rows.get_child_count(),
		event_dock._rows.get_child_count() == EventDockPanel.SMALL_ROW_COUNT
			and is_equal_approx(event_dock._root.size.y, _block_height(EventDockPanel.SMALL_ROW_COUNT)))
	event_dock.set_layout(full, false)
	h._hud.screen_layout_changed.connect(push_layout)

	# `R` hides the block and gives the room back.
	event_dock.set_suppressed(true)
	await h._settle()
	h._assert_hud("hidden, the events take no room and leave no pane",
		is_zero_approx(layout.events_height()) and not _events_pane(layout)
			and not event_dock._root.visible
			and is_zero_approx(h._hud.floating_room.get_global_rect().position.y))
	event_dock.set_suppressed(false)
	await h._settle()

	# A docked panel moves them with the room: beside it on the left, under it on top.
	for edge in [SIDE_LEFT, SIDE_TOP]:
		var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
		h.add_child(panel)
		await h.get_tree().process_frame
		panel.set_dock(edge)
		var reserved: float = panel.current_reservation_size()
		var side := "left" if edge == SIDE_LEFT else "top"
		# A top band dock is drawn through by the HUD; the layout is still told its true size.
		h.MAIN_SCRIPT.push_hud_strip(h._hud, &"band_panel", edge, reserved, edge == SIDE_TOP)
		await h._settle()
		await h._save("event_dock_beside_panel_%s" % side)
		h._assert_hud("a panel docked %s moves the events clear of it (%s past %.0f)"
				% [side, str(event_dock._root.position), reserved],
			_events_left_top(event_dock, layout)
				and not event_dock._root.get_global_rect().intersects(panel._root.get_global_rect()))
		h.MAIN_SCRIPT.push_hud_strip(h._hud, &"band_panel", edge, 0.0, false)
		panel.queue_free()
		await h.get_tree().process_frame
		await h._settle()
	h._assert_hud("…and they return to the corner once it has gone", _events_left_top(event_dock, layout))

## ---- WHAT TAKES THE MOUSE ----------------------------------------------------------------------
func _pointer_states(event_dock: EventDockPanel) -> void:
	event_dock.set_expanded(false)
	await h._settle()
	h._assert_hud("precondition: open canvas DOES reach _unhandled_input, so this probe can see a miss",
		await _preview_press_reaches_map(h.MOUSE_PARK_POSITION))
	var row := event_dock._rows.get_child(0) as Control
	var row_rect := row.get_global_rect()
	h._assert_hud("a press on a row is the row's",
		not await _preview_press_reaches_map(_canvas_to_window(row_rect.get_center())))
	h._assert_hud("…and one on the link is the link's",
		not await _preview_press_reaches_map(
			_canvas_to_window(event_dock._more_button.get_global_rect().get_center())))
	event_dock.set_expanded(false)
	await h._settle()
	row_rect = (event_dock._rows.get_child(0) as Control).get_global_rect()
	var bare := Vector2(event_dock._root.get_global_rect().position.x + ScreenLayout.text_inset(false) * 0.5,
		row_rect.get_center().y)
	h._assert_hud("…while the rest of the strip lets the map have the press",
		await _preview_press_reaches_map(_canvas_to_window(bare)))
	event_dock.set_expanded(true)
	await h._settle()
	var leaked_at := Vector2(-1.0, -1.0)
	for point in _preview_rect_probe_points(event_dock._root.get_global_rect()):
		if await _preview_press_reaches_map(_canvas_to_window(point)):
			leaked_at = point
			break
	h._assert_hud("the open log takes every press inside it (%s)"
			% ("all consumed" if leaked_at.x < 0.0 else "leaked at %s" % leaked_at), leaked_at.x < 0.0)

	# The compose sheet still covers the events.
	var band_before: Dictionary = h._hud._band_labor.player_band()
	var bands_before: Array = h._hud._band_labor._player_bands
	h._hud._drawercompose.open_order_sheet(_order_band(), HudOrdersVocab.KIND_FOOD)
	await h._settle()
	await h._save("compose_sheet_over_event_dock")
	var compose_layer: CanvasLayer = h._hud.compose_host()
	h._assert_hud("the compose sheet is drawn above the events (compose %d, events %d)"
			% [compose_layer.layer if compose_layer != null else -1, event_dock.layer],
		compose_layer != null and compose_layer.layer > event_dock.layer
			and h._hud.is_compose_sheet_open())
	h._hud.close_compose_sheet()
	h._hud._band_labor._player_band = band_before
	h._hud._band_labor._player_bands = bands_before
	event_dock.set_expanded(false)
	await h._settle()

## Stands a band with a leader and one food order, so its order sheet can open. Answers its entity.
func _order_band() -> int:
	var band := BandFx.band_fixture()
	band["leader_kind"] = HudOrdersVocab.LEADER_KIND_COUNCIL
	band["leader_name"] = "Orrin"
	band["band_orders"] = [{"kind": HudOrdersVocab.KIND_FOOD, "target": 20,
		"priority": HudWorkVocab.WORK_PRIORITY_NORMAL, "chief_owned": true}]
	h._hud._band_labor._player_band = band
	h._hud._band_labor._player_bands = [band]
	return int(band["entity"])

## ---- A ROW WITH MORE TO SAY THAN IT HAS ROOM FOR ----------------------------------------------
## Every drawn row ends inside the events rect, and its links are drawn whole.
func _assert_rows_within(event_dock: EventDockPanel, what: String) -> void:
	var right := event_dock._root.get_global_rect().end.x + CO_EDGE_RECT_EPSILON
	var holder: Control = event_dock._log_body if event_dock.is_expanded() else event_dock._rows
	var rows := holder.find_children("*", "PanelContainer", true, false)
	var past := 0
	var cut_links := 0
	for row in rows:
		if (row as Control).get_global_rect().end.x > right:
			past += 1
		for link in row.find_children("*", "Button", true, false):
			if (link as Button).size.x + CO_EDGE_RECT_EPSILON < (link as Button).get_combined_minimum_size().x:
				cut_links += 1
	h._assert_hud("%s: %d rows drawn, none past the events rect, every link whole (%d over, %d cut)"
		% [what, rows.size(), past, cut_links], rows.size() > 0 and past == 0 and cut_links == 0)

func _long_row_states(event_dock: EventDockPanel) -> void:
	event_dock.set_expanded(false)
	event_dock.set_recent_count(EVENT_DOCK_MAX_ROWS)
	event_dock.set_detail_level(HudEventVocab.RUNG_ROUTINE)
	event_dock.reset()
	event_dock.ingest_events(_event_dock_long_detail_fixture())
	await h._settle()
	await h._save("event_dock_long_detail")
	_assert_rows_within(event_dock, "long rows")
	h._assert_hud("…one of them carries the `Work tab` link (%d)" % _work_link_row_count(event_dock),
		_work_link_row_count(event_dock) == 1)
	var short_row := _preview_dock_row_line(event_dock, SHORT_DETAIL_LABEL)
	if short_row != null:
		h._assert_hud("a headline that is a sentence has no tail on the bar, and the hover holds it",
			short_row.get_node_or_null("EventDetail") == null
				and (short_row.get_parent() as Control).tooltip_text.contains(event_dock.detail_phrase(SHORT_DETAIL, "died")))
	event_dock.set_expanded(true)
	await h._settle()
	await h._save("event_dock_long_detail_log")
	_assert_rows_within(event_dock, "long rows in the log")
	event_dock.set_expanded(false)
	var full := event_dock._rect()
	event_dock.set_layout(Rect2(full.position, Vector2(NARROW_PROBE_WIDTH, full.size.y)), false)
	await h._settle()
	_assert_rows_within(event_dock, "long rows in a narrow room")
	event_dock.set_layout(full, false)
	await h._settle()
