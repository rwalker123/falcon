extends RefCounted

## Herds: grazing, the pen, corralling and taming.
##
## One chapter of the `ui_preview` state walk, run in the order `ui_preview.gd`'s `CHAPTERS`
## lists it. **The order is load-bearing** — states render into one long-lived `HudLayer`, so a
## chapter moved is a set of frames changed. See `.claude/rules/client/test-harnesses.md`.

## The checkpoints this chapter owes the walk — assertions made plus frames saved, as a FLOOR.
## See `ui_preview.gd`'s `CHAPTER_EXPECTED_CHECKPOINTS` for what it catches and why it lives here.
const EXPECTED_CHECKPOINTS := 78

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const ForageFx := preload("res://tools/ui_preview/fixtures_forage.gd")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")
const KnowledgeFx := preload("res://tools/ui_preview/fixtures_knowledge.gd")
const Q := preload("res://tools/ui_preview/node_query.gd")
const Readout := preload("res://tools/ui_preview/readouts.gd")
const Spine := preload("res://tools/ui_preview/compose_vocab.gd")
## The test tree's one transcription of the sim's rung derivation: a fixture states its standing
## rung off its own flags through this, and re-stamps after any mutation of them.
const RungFx := preload("res://tools/ui_preview/fixtures_rung.gd")

## The `ui_preview` harness node: the HUD under test, plus `_settle` / `_save` / `_assert_hud`.
var h

const TAME_CAP_WOULD_BE_HERDERS := 30

## The RETIRED pause note's own stem, and any turn estimate at all — the two needles
## `herd_tame_stalled` is judged on. Both are LITERALS: the paused format is deleted (a needle
## recomposed from a live format could only describe whatever the code still says), and the estimate's
## mark is what both count forms open with, so it finds an estimate without naming a count.
const RETIRED_PAUSED_NOTE_NEEDLE := "ease off and it resumes"

const TAME_TURN_ESTIMATE_NEEDLE := "≈"

# The Red Deer pen at its settled escapement point (design doc §7, MEASURED from a sim run): the
# feed the herd demands per turn, and the share of it a broke keeper managed to pay in the starving
# state. `pen_fed_fraction` < 1 ⇒ the herd is shrinking.
const UNDER_HERDED_CORRAL_HERDERS_NEEDED := 2

const UNDER_HERDED_CORRAL_HERDERS_STAFFED := 1

## The faction's PENNING on the two corral-gate frames and on `two_meter_split`. Named because each is
## asserted against the rendered gate reason's percent, so the fixture value and the expected string
## are one number rather than two that can drift. Deliberately DIFFERENT between the two states, so a
## frame quoting the other one's percent fails rather than passing off a shared constant.
const CORRAL_GATE_PENNING := 0.35

const TWO_METER_PENNING := 0.45

## **RETIRED — the CHECKBOX-ART probe pair** (`docs/plan_standing_upkeep.md` §4.7a ①):
## `CHECKBOX_INDICATOR_MIN_CONTRAST` / `_checkbox_indicator_contrast`,
## `CHECKBOX_TICK_COLOUR_TOLERANCE` / `_checkbox_tick_colour_gap` and their `_unit_channel` helper.
##
## They measured pixels of the improvement control's own `CheckBox` — whether the stock `unchecked`
## art (a filled near-black square, drawn for a LIGHT surface) cleared the panel it sat on, and
## whether the ticked chip wore `SIGNAL`. **That control has no checkbox left**: the declaration moved
## to the Work board's `⌃` and every state of it is a `Label`, so both probes would resolve a null
## widget and fail for a reason unrelated to what they were written to catch.
##
## The autopsy they came from lives on `HudStyle.apply_checkbox`, which is untouched.

## The same herd, STRESSED — the "why isn't my Tame progressing?" case. Taming accrues only while the
## herd is Thriving, but the verb is NOT gated on it (a herd's phase swings as you hunt it): the sim
## just PAUSES the meter. Nothing else in the HUD would tell the player, so the drawer must.
func _taming_stalled_herd_fixture() -> Dictionary:
	var fixture := HerdFx.taming_herd_fixture()
	fixture["ecology_phase"] = "stressed"
	return fixture

## `band` with its hunt rows removed - a band that works no herd, so a sheet over any herd stages the
## NEW-source forecast the cap tests below are about (a worked herd states the sim's crew instead).
func _band_without_hunt_rows(band: Dictionary) -> Dictionary:
	var out := band.duplicate(true)
	var kept: Array = []
	for entry in out.get("labor_assignments", []):
		if not (entry is Dictionary) or String((entry as Dictionary).get("kind", "")) != "hunt":
			kept.append(entry)
	out["labor_assignments"] = kept
	return out

func _tame_worker_cap_herd_fixture() -> Dictionary:
	var fixture := HerdFx.taming_herd_fixture()
	fixture["herders_needed"] = 0
	# **THE WOULD-BE CREW HAS TO OUT-RANK THE TAKE-USEFUL for this frame to test the floor at all**,
	# and the number the take side answers QUADRUPLED when the build dip moved onto the crew
	# (`docs/plan_harvest_floor.md` §3.1): a Tame builder now needs ~27 hands to haul the same peak
	# whole-animal drop it needed 7 for. At the old 10 the floor no longer binds and the frame would
	# have been testing the take side under the floor's name.
	fixture["herders_needed_if_managed"] = TAME_CAP_WOULD_BE_HERDERS
	return fixture

## A TAMED herd the band's HUSBANDRY POOL covers — the calm control for the keeping readout. The row
## states the herd's DEMAND (`Keepers: 4`) and says where the hands come from, because maintenance
## left the tile (`docs/plan_standing_upkeep.md` §2.5): no crew is assigned to a herd any more, so
## there is no staffed count to state and none to reconstruct. `herded_fraction` is deliberately left
## STALE at 0.4 (last turn's resolved value) to keep the guard against reading it live.
##
## **ITS TAMING IS COMPLETE, and that is load-bearing.** The keeping is owed only once the rung
## STANDS — while a Tame is going up those hands are the build's, and the sim publishes
## `upkeepWorkersNeeded 0` — so a part-tamed herd carrying a positive keeper demand is a shape no
## server can produce, and the frame would be asserting against it.
func _fully_herded_herd_fixture() -> Dictionary:
	var fixture := HerdFx.taming_herd_fixture()
	fixture["domestication"] = RungFx.DOMESTICATION_COMPLETE
	HerdFx.price_animal_build(fixture)
	HerdFx.set_managed_herders(fixture, 4)
	_set_keeper_upkeep(fixture, 4, POOL_COVERS_IT)
	fixture["herded_fraction"] = 0.4
	return RungFx.stamp_herd(fixture)

## The SAME herd, UNDER-KEPT — its share of the pool did not cover it, so animals are drifting off
## (the shed is the animal web's shortfall penalty). The herd wants 6 keepers' worth and the pool paid
## 4, so the drawer reads the amber `Keepers: 6 — under-herded, the Husbandry pool is short here`
## plus the shed line naming the band's Husbandry role — NEVER the retired "tameness slipping" copy,
## and never the retired per-source `KEEPERS` stepper, which no longer exists.
func _under_herded_herd_fixture() -> Dictionary:
	var fixture := _fully_herded_herd_fixture()
	HerdFx.set_managed_herders(fixture, 6)
	_set_keeper_upkeep(fixture, 6, POOL_SHARE_ON_THE_DEER)
	fixture["herded_fraction"] = 1.0
	return fixture

func _mid_tame_herd_fixture() -> Dictionary:
	var fixture := HerdFx.taming_herd_fixture()
	HerdFx.price_animal_build(fixture)
	HerdFx.set_managed_herders(fixture, 4)
	# **THE COUNT SHIPS ON BOTH SIDES OF COMPLETION NOW** (`docs/plan_standing_upkeep.md` §2.4). It
	# was pinned to `0` here, which was the wire's own answer while an unfinished meter was held to
	# owe no keeping; mid-build it is the MINIMUM VIABLE BUILD CREW, so a fixture still stating zero
	# would stage a source the shipped sim cannot produce and prove the row against it.
	fixture["upkeep_workers_needed"] = MID_TAME_UPKEEP_DEMAND
	fixture["upkeep_demand"] = float(MID_TAME_UPKEEP_DEMAND)
	fixture["upkeep_supplied"] = float(MID_TAME_UPKEEP_DEMAND)
	fixture["upkeep_shortfall"] = 0.0
	fixture["upkeep_neglected"] = false
	return fixture

## `supplied_by` for a herd the pool covers in full — a sentinel above any demand this chapter
## states, so `_set_keeper_upkeep` clamps it to the demand and the shortfall is zero by construction.
const POOL_COVERS_IT := 99

## …and the WORK the pool actually put on the under-kept deer, two short of its six.
const POOL_SHARE_ON_THE_DEER := 4

## What a herd mid-Tame is billed: its whole keeping, answered by its BUILD crew — and, at the
## shipped one-work-unit-per-worker output, the same number in hands. It is what the row's
## `worth N builders` clause quotes, so the fixture states one figure and the assertion composes
## the sentence from it rather than from a literal.
const MID_TAME_UPKEEP_DEMAND := 4

## **THE KEEPING SIDE OF A MANAGED HERD, STATED AS THE SIM STATES IT.** `upkeep_workers_needed` is what
## this herd's keeping is worth in hands and equals `herders_needed` on a rung that STANDS, so the two
## are set together for the reason `set_managed_herders` sets its pair together: half-setting them
## renders a herd that owes keepers to a row and owes nobody to the ⚠. The work figures are the same
## fact in work units (the `animal:pastoral` rung asks 1.0 per keeper-load), so `supplied_by` is this
## herd's SHARE OF THE BAND'S POOL and the shortfall falls out.
func _set_keeper_upkeep(fixture: Dictionary, wanted: int, supplied_by: int) -> void:
	fixture["upkeep_workers_needed"] = wanted
	fixture["upkeep_demand"] = float(wanted)
	fixture["upkeep_supplied"] = float(mini(supplied_by, wanted))
	fixture["upkeep_shortfall"] = float(maxi(wanted - supplied_by, 0))
	fixture["upkeep_neglected"] = fixture["upkeep_shortfall"] > 0.0

## A PREDATOR (Predators Phase 1a): a Grey Wolf Pack — big, wild-ceiling, carnivore. `prey_sense_radius`
## 4 (`> 0`) is BOTH the "this is a predator" signal AND the map ring radius, so the drawer must read
## "Size: Big predator" (not "Big game") and "Wild predator — hunt only" (not "Wild game — hunt only").
func _predator_herd_fixture() -> Dictionary:
	var fixture := HerdFx.herd_fixture()
	fixture["id"] = "predator_wolf_01"
	fixture["label"] = "Grey Wolf Pack (predator_wolf_01)"
	fixture["species"] = "Grey Wolf Pack"
	fixture["size_class"] = "big"
	fixture["husbandry_ceiling"] = "wild"
	fixture["prey_sense_radius"] = 4
	fixture["attack"] = 5.0
	fixture["defense"] = 3.0
	fixture["ferocity"] = 0.8
	fixture["aggression"] = 0.7
	fixture["tile_info"] = HerdFx.compact_herd_tile_fixture()
	return fixture

## Assertion helpers for the Predators component rows. `_danger_component_rows_present` = all four
## component keys emitted; `_danger_verdict_word_present` = the OLD danger vocabulary must be gone (a
## word can't survive the roster); `_danger_row_value` extracts a row's value cell for the bar/% check.
func _danger_component_rows_present(lines: Array) -> bool:
	for key in ["Attack", "Defense", "Fights back", "Aggressive"]:
		if _danger_row_value(lines, key) == "":
			return false
	return true

## True when SOME produced line is EXACTLY `text` (used to pin a specific "Herders: N / M" readout).
func _lines_contain(lines: Array, text: String) -> bool:
	for line in lines:
		if String(line) == text:
			return true
	return false

## True when SOME produced line CONTAINS `text` (used to pin the shed copy / prove the old copy is gone).
## The hover the `Fed` row carries, `""` for none: the producer's own `row_tooltips` entry.
func _fed_row_hover_of(herd: Dictionary) -> String:
	var ctx := DetailFormat.Context.new()
	DetailFormat.herd_summary_lines(herd, h._hud._band_labor.world_herds(),
		SourceForecast.IMPROVEMENT_NONE, SourceForecast.BUILD_CREW_NONE, ctx)
	return String(ctx.row_tooltips.get(DetailFormat.PEN_FEED_ROW, ""))

func _lines_any_contain(lines: Array, text: String) -> bool:
	for line in lines:
		if String(line).contains(text):
			return true
	return false

## Case-insensitive twin, for a RETIRED word that must not come back in ANY spelling. `Starving` and
## `starving` are the same regression, and a needle that only catches one of them is the shape that
## lets a retired face return capitalized.
func _lines_any_contain_ci(lines: Array, text: String) -> bool:
	for line in lines:
		if String(line).to_lower().contains(text.to_lower()):
			return true
	return false

## ONE named row of a produced list — `Husbandry: 🐄 Domesticated 100% ⚠`. The `⚠` is
## also on the shed SENTENCE two lines down, so a whole-list `contains` for it is vacuous: the claim
## is that the RUNG ROW carries it.
func _line_with_key(lines: Array, key: String) -> String:
	for line in lines:
		if String(line).begins_with(key + ": "):
			return String(line)
	return ""

## The RETIRED `At risk:` row, as a literal — the vocabulary no longer holds it, so a needle taken
## from live code could only describe whatever the code now says.
const RETIRED_AT_RISK_ROW_NEEDLE := "At risk"

## …and the probe for a rung row's HOVER, which is the only way to read one back: a drawer is ONE
## `RichTextLabel`, so the remedy rides its BBCode as `[hint=…]` rather than on any node's
## `tooltip_text`. `""` is a herd whose keeping is paid.
const HERD_HOVER_PROBE_ROW := "probe"

func _herd_under_kept_hover(herd: Dictionary,
		improvement: String = SourceForecast.IMPROVEMENT_TAME) -> String:
	var ctx := DetailFormat.Context.new()
	DetailFormat.note_under_kept_hover(ctx, HERD_HOVER_PROBE_ROW, herd,
		HudComposeVocab.BARE_FORECAST_PREFIX, SourceForecast.SOURCE_KIND_HERD, improvement)
	return String(ctx.row_tooltips.get(HERD_HOVER_PROBE_ROW, ""))

func _danger_verdict_word_present(lines: Array) -> bool:
	for line in lines:
		var text := String(line)
		for word in ["Harmless", "Minor", "Dangerous", "Deadly"]:
			if text.contains(word):
				return true
	return false

func _danger_row_value(lines: Array, key: String) -> String:
	# The three components `Danger` is made of are INDENTED under it, so a row is matched on its key
	# with the indent stripped rather than on a bare `begins_with`. `Defense` is not one of them and
	# stands flat, which the empty prefix still finds.
	for prefix in ["%s%s: " % [DetailFormat.DANGER_COMPONENT_INDENT, key], "%s: " % key]:
		for line in lines:
			var text := String(line)
			if text.begins_with(prefix):
				return text.substr(prefix.length())
	return ""

## A PASTORAL-ceiling herd (Grazing 2d-δ): tameable + roams, but never pennable. The drawer keeps the
## domestication (Husbandry) row but shows "Herdable, not pennable" where the Corral rows would sit, and
## the hunt policy picker drops the Corral rung.
func _pastoral_herd_fixture() -> Dictionary:
	var fixture := HerdFx.herd_fixture()
	fixture["husbandry_ceiling"] = "pastoral"
	fixture["domestication"] = 0.6
	HerdFx.price_animal_build(fixture)
	fixture["tile_info"] = HerdFx.compact_herd_tile_fixture()
	return RungFx.stamp_herd(fixture)

## An OVERGRAZING herd: biomass (2100) exceeds the K (1352) its range can sustainably feed, so the
## merged pair reads "Biomass: 2100 / 1352" (current ABOVE max) and the drawer adds the WARN-amber
## "⚠ Overgrazing — range can't sustain this herd" row. The herd is drawing its range down and will
## shrink — the honest biomass > K comparison, both numbers sim-provided.
func _overgrazing_herd_fixture() -> Dictionary:
	var fixture := HerdFx.herd_fixture()
	fixture["domestication"] = 0.0
	HerdFx.price_animal_build(fixture)
	fixture["biomass"] = 2100.0
	fixture["carrying_capacity"] = 1352.0
	fixture["graze_range_radius"] = 1
	fixture["tile_info"] = HerdFx.compact_herd_tile()
	return RungFx.stamp_herd(fixture)

## A SMALL-GAME herd (radius-0 range): it grazes only its own tile, so the drawer reads "Range: 1 tile"
## (singular) and the map draws a single-hex highlight. Biomass below its small K → no overgrazing.
func _small_game_herd_fixture() -> Dictionary:
	var fixture := HerdFx.herd_fixture()
	fixture["id"] = "game_rabbit_03"
	fixture["label"] = "Rabbit Warren (game_rabbit_03)"
	fixture["species"] = "Rabbit Warren"
	fixture["size_class"] = "small"
	fixture["domestication"] = 0.0
	HerdFx.price_animal_build(fixture)
	fixture["biomass"] = 140.0
	fixture["carrying_capacity"] = 190.0
	fixture["graze_range_radius"] = 0
	fixture["tile_info"] = HerdFx.compact_herd_tile()
	return RungFx.stamp_herd(fixture)

## A composing-Corral herd that needs MORE than one keeper (Grazing 2d-δ herder deficit): the take/prepare
## max-useful for the Corral rung is 1 ("one worker suffices to prepare"), but this growing herd needs 2
## keepers EVERY turn to hold its tameness. The STATE dials the band's own hunt assignment on this herd
## down to 1, which is the TAKE crew — **the keeping is a different allocation now**
## (`docs/plan_standing_upkeep.md` §2.2), so the drawer's `Keepers` row reads the herd's demand against
## the keepers on it and the frame's own claim is the compose CAP, which is what it has always
## asserted.
## `herded_fraction` is deliberately left STALE at 0.5 and is read NOWHERE in the render path — the same
## convention `_fully_herded_fixture` / `_under_herded_fixture` carry, and the reason the old
## reconstruct-from-the-fraction reading was retired. The compose
## stepper's cap must be max(take-useful 1, herders_needed 2) = 2, so the `+` reaches 2 and the player can
## staff the maintenance crew — otherwise the corral is lost, an unwinnable trap. A wild herd carries
## `herders_needed 0`, so this floor is a no-op there.
func _under_herded_corral_fixture() -> Dictionary:
	var fixture := HerdFx.corral_ready_herd_fixture()
	# Corral is an INVESTMENT rung, and `_forecast_worker_cap`'s floor reads the ownership-INDEPENDENT
	# `herders_needed_if_managed` for those (`herders_needed` is the extractive rungs' field). The sim
	# exports the two EQUAL on an owned herd, which this one is — so a fixture setting only the first
	# floors the cap at 0 and the frame silently renders "max 1 worker useful", the very cap it exists
	# to disprove. It went unnoticed because the state used to compose Sustain by accident (#357), and
	# it is now caught by the field-pair guard rather than by a reader noticing the wrong number.
	HerdFx.set_managed_herders(fixture, UNDER_HERDED_CORRAL_HERDERS_NEEDED)
	fixture["herded_fraction"] = 0.5
	return fixture

## A DOMESTICATED but DEPLETED herd (biomass below the pen's escapement point, K/2): the pen's
## harvest takes only the biomass standing ABOVE K/2, so `corral_yield` is honestly **0.00** — penning
## this herd would eat 0.14 food/turn and pay nothing until it rebuilds. The zero is the whole point
## of the frame: it must render in full (never blanked or em-dashed) and be EMPHASIZED, because a
## player who pens this herd on a hidden zero has been misled by the UI.
func _depleted_corral_herd_fixture() -> Dictionary:
	var fixture := HerdFx.corral_ready_herd_fixture()
	fixture["biomass"] = 260.0
	fixture["ecology_phase"] = "stressed"
	fixture["corral_progress"] = 0.0
	HerdFx.price_animal_build(fixture)
	# Everything scales off the shrunken herd — including the dip, which is a share of its MSY.
	fixture["per_worker_yield"] = 0.10
	# Override the inherited ceiling table's two rows this frame reads — Sustain (the extractive
	# baseline) and the Corral DIP. The herd's ceilings live only in `hunt_policy_ceilings` now, so
	# a depleted variant must restate them here rather than shadowing them with flat scalars.
	var depleted_ceilings: Dictionary = (fixture["hunt_policy_ceilings"] as Dictionary).duplicate()
	depleted_ceilings["sustain"] = 0.10
	fixture["hunt_policy_ceilings"] = depleted_ceilings
	# The dip is a SHARE of whatever stance is held, so a shrunken herd needs no dip override at all —
	# the 0.05-against-0.10 this used to restate is exactly the inherited 0.256 fraction of the new
	# Sustain ceiling. That the override became unnecessary is the fraction form paying for itself.
	fixture["corral_yield"] = 0.0     # below K/2 → the escapement harvest takes NOTHING
	return fixture

## A SELF-FEEDING pen on lush land (Grazing 2d-γ): a radius-2 fenced footprint (19 tiles) whose grazing
## covers the herd's entire feed, so `pen_pasture_fraction` 1.0 and NO fodder is carried in at all. Its
## `Fed:` row reads **"100% — all pasture"** — the ONE state in the corpus where the land covers the
## pen outright, so the row has no second term and nothing to split. This is the state the Extend-pen
## affordance renders on — a built pen, no ring in flight (`pen_extend_progress` 0), so
## `_build_herd_assign_controls` shows the "Extend pen" button.
func _self_feeding_pen_herd_fixture() -> Dictionary:
	var fixture := HerdFx.domesticated_herd_fixture()
	fixture["pen_radius"] = 2
	fixture["pen_footprint_tiles"] = 19
	fixture["pen_pasture_fraction"] = 1.0
	# The footprint grazes the WHOLE feed, so the keeper carries no fodder in AND owes none: the
	# inherited `fodder_draw` and `pen_fodder_shortfall` are both overridden to 0, the split collapses
	# to `all pasture` and the shortfall clause drops out. **This is the frame that pins "a covered pen
	# says nothing"** — a `needs 0.0 /turn` here would be a bill invented on the one pen in the corpus
	# that owes none, and nothing about the PNG would look wrong.
	fixture["fodder_draw"] = 0.0
	fixture["pen_fodder_shortfall"] = 0.0
	fixture["pen_extend_progress"] = 0.0
	return fixture

## The SAME pen mid-EXTENSION (Grazing 2d-γ): the keeper is fencing the next ring, so
## `_build_herd_assign_controls` replaces the "Extend pen" button with a WARN-amber "Fencing 60%"
## badge. Partial pasture (60%) with the inherited fodder draw covering the rest of a fed pen, so the
## `Fed:` row reads "100% — 60% pasture · 40% fodder".
##
## **THE RING METER IS A WORK PAIR, NOT A FRACTION.** `pen_extend_progress` banks WORK against
## `pen_extend_cost` (both stamped by the sim's accrual seam), so the fixture states the pair and the
## rendered percentage is the client's own division of it. It read `0.6` alone while the field was
## normalized, which is exactly the state that rendered `Fencing 6900%` in play once the sim moved to
## work units — a fixture holding the fraction would have kept the frame looking right.
const PEN_RING_WORK_COST := 70.0

const PEN_RING_WORK_DONE := 42.0        # 42 / 70 == 60%, a clean fraction the PNG shows outright

## …and the percentage that pair IS, stated as the ANSWER rather than re-derived through the division
## under test: an assertion that recomputes the code's own expression passes at any scale factor.
## `Fencing 4200%` (the reported defect's shape) and `Fencing 0%` (an unpriced ring) both fail here.
const PEN_RING_PERCENT := 60

## **THE FOUR `Fed:` ROWS, WRITTEN OUT AS ANSWERS** rather than recomposed from
## `DetailFormat.PEN_FEED_VALUE_FORMAT` and its segments — an assertion that rebuilds the format from
## its own parts passes whatever that format says, including a dangling `·` or a doubled `%`. Each is
## the WHOLE value, so a term appearing in the wrong order, a missing separator or a lost em-dash all
## fail here.
##
## They are asserted TOGETHER, over four line-sets in one block, because what distinguishes them is
## which optional terms are present: a state checked in a frame of its own, chapters away from its
## siblings, is exactly the gap this arc has already lost three defects in.
const PEN_FED_ALL_PASTURE_NEEDLE := "Fed: 100% — all pasture"

const PEN_FED_MIXED_NEEDLE := "Fed: 100% — 88% pasture · 12% fodder"

const PEN_FED_STARVING_NEEDLE := "Fed: ⚠ 47% — 40% pasture · 7% fodder · short 11.3 feed/turn"

const PEN_FED_UNFODDERED_NEEDLE := "Fed: ⚠ 40% — 40% pasture · no fodder · short 12.0 feed/turn"

## **THE CORRAL ROW MEANS THE RUNG AGAIN.** A starving pen's Corral row must read the plain badge and
## its build meter — no fed percentage welded on, and above all not the word "starving", which is the
## whole regression risk of collapsing `corral_built_label` down to the badge. Matched lowercased, so
## a re-introduced "⚠ Starving — 47% fed" fails however it is capitalized.
const CORRAL_BADGE_NEEDLE := "Corral: 🐄 Corralled 100%"

const RETIRED_STARVING_WORD := "starving"

## The word `hay` is retired from the pen's rows outright — fodder is the category and hay one instance
## of it, and the band's own store row already says Fodder. One word for one thing, so a resurrected
## `hay 1.1` or `needs 2.2 hay/turn` fails on ANY of the four states.
const PEN_RETIRED_HAY_WORD := "hay"

## The NEEDS segment's own word, for the negative half of the pair. Matched on the VERB rather than on
## a number, so a covered pen printing `needs 0.0 /turn` fails here however the zero is spelled.
const PEN_SPLIT_NEED_WORD := "feed/turn"

## …and the `more` that only a pen with SOMETHING arriving may say. A pen drawing nothing is not short
## of MORE fodder, so this word separates the two shortfall spellings on its own.
const PEN_SPLIT_MORE_WORD := "more/turn"

const PEN_SPLIT_RETIRED_LARDER_WORD := "larder"

func _extending_pen_herd_fixture() -> Dictionary:
	var fixture := HerdFx.domesticated_herd_fixture()
	fixture["pen_radius"] = 1
	fixture["pen_footprint_tiles"] = 7
	fixture["pen_pasture_fraction"] = 0.6
	# The footprint grazes 60% and the inherited 1.1 fodder draw covers the other 40% of a 2.75-a-turn
	# demand, which is what "fully fed" makes the row's own subtraction (100% − 60%) come out at.
	fixture["pen_extend_progress"] = PEN_RING_WORK_DONE
	fixture["pen_extend_cost"] = PEN_RING_WORK_COST
	return fixture


## ⛔ **THIS CLAIM IS INVERTED, NOT DELETED** (`docs/plan_standing_upkeep.md` §4.9 item 12c). It read
## *"THE BADGE QUOTES THE PAIR, NOT THE NUMERATOR"* — reported from play as `Fencing 6900%`, the ring
## meter having moved from a normalized `0..1` fraction to WORK UNITS while the badge went on scaling
## the raw field by 100 — and it asserted the NUMBER on both the pill and its hover, at both the
## builder and the in-place patch (`_update_extend_pen_control`, a known drift pair).
##
## ⛔ **PAIRED WITH A LIVENESS CLAIM, or it passes on a drawer that renders nothing.** The herd's
## action row still has to draw what it always drew beside them — the standing summary and the
## `Assign …  ▸` button — and a containment test alone cannot tell "the badge retired" from "the whole
## drawer broke". `band_panel_preview` carries the positive half: that the ring is declarable from the
## work row's mark.
func _assert_pen_controls_left_the_tile_card() -> void:
	var host: Node = h._hud._drawercompose._herd_assign_controls
	if host == null:
		h._fail("the herd drawer has no action row at all — nothing to judge")
		return
	var faces: Array[String] = []
	for child in host.get_children():
		if child is Label:
			faces.append((child as Label).text)
		elif child is Button:
			faces.append((child as Button).text)
	# ⛔ **THE PRECONDITION, and without it both negatives below are free.** "No `Fencing` badge" is
	# trivially true of a pen with no ring going up, so the fixture is asserted to really BE
	# mid-extension first — through `pen_extend_fraction`, the one division that meter has ever had.
	var fixture := _extending_pen_herd_fixture()
	h._assert_hud("the pen under test really has a ring mid-flight (%d%% of its work banked)"
			% PEN_RING_PERCENT,
		SourceForecast.pen_ring_is_in_flight(fixture)
			and HudFormat.progress_percent(SourceForecast.pen_extend_fraction(fixture))
				== PEN_RING_PERCENT)
	# THE LIVENESS HALF, so the two negatives below cannot pass on an empty drawer.
	h._assert_hud("the extending pen's herd drawer still draws its action row (%s)" % str(faces),
		not host.get_children().is_empty())
	h._assert_hud("…and the `Fencing N%` badge is gone from it — the ring's build chip dates it now",
		_fencing_badge() == null)
	h._assert_hud("…and so is the `Extend pen` button, which is a `⌃` on the work row's mark now",
		_extend_pen_button() == null)

## The retired WARN-amber pill, still searched for BY ITS OWN WORDS. `PEN_FENCING_LABEL` retired with
## it, so the needle is spelled here: **a retired thing needs a test that it is gone**, and a needle
## reached through a const that no longer exists is a test that cannot fail.
const RETIRED_FENCING_BADGE_NEEDLE := "Fencing"

## …and the retired button, the same way. `PEN_EXTEND_LABEL` is gone too.
const RETIRED_EXTEND_PEN_NEEDLE := "Extend pen"

func _fencing_badge() -> Label:
	var host: Node = h._hud._drawercompose._herd_assign_controls
	if host == null:
		return null
	for child in host.get_children():
		if child is Label and (child as Label).text.begins_with(RETIRED_FENCING_BADGE_NEEDLE):
			return child as Label
	return null

func _extend_pen_button() -> Button:
	var host: Node = h._hud._drawercompose._herd_assign_controls
	if host == null:
		return null
	for child in host.get_children():
		if child is Button and (child as Button).text == RETIRED_EXTEND_PEN_NEEDLE:
			return child as Button
	return null

## A FODDERED pen (Flora roster F3): the pen draws fodder, its own footprint grazes most of the
## feed and its keeper tops the rest up, so it is FULLY FED off BOTH sources — `Fed: 100% — 88%
## pasture · 12% fodder`. This is the state that proves the split is a split: the pen above it
## (`_self_feeding_pen_herd_fixture`, land covering it outright) collapses to `all pasture`, so the
## two shapes are provably different and the second term provably conditional.
##
## **THE 12% IS A SUBTRACTION, NOT A DIVISION.** It is `pen_fed_fraction` (1.00) less
## `pen_pasture_fraction` (0.88) — two shares of the same demand. The gross demand is NOT on the wire,
## so the 1.20 draw below may not be divided by anything to reconstruct one; it exists here only so
## the fixture is a pen a server could actually publish (12% of a 10.0-a-turn demand), and to put the
## draw above `FODDER_FLOW_MIN` so the row says a share rather than `no fodder`.
##
## Fully fed means nothing more is owed: `pen_fodder_shortfall` 0, and the row ends after the split.
## The gap the footprint leaves is the draw itself here — every unit owed arrived — but that gap has
## no key: the wire carries only what is left owed after the draw.
const FODDERED_PEN_PASTURE_FRACTION := 0.88

const FODDERED_PEN_FODDER_DRAW := 1.20

func _foddered_pen_herd_fixture() -> Dictionary:
	var fixture := HerdFx.domesticated_herd_fixture()
	fixture["pen_radius"] = 1
	fixture["pen_footprint_tiles"] = 7
	fixture["pen_pasture_fraction"] = FODDERED_PEN_PASTURE_FRACTION
	fixture["fodder_draw"] = FODDERED_PEN_FODDER_DRAW
	fixture["pen_fodder_shortfall"] = HerdFx.PEN_FODDER_SHORTFALL_NONE
	fixture["pen_extend_progress"] = 0.0
	return fixture

func run(harness) -> void:
	h = harness

	# State 3 — a huntable herd selected on a food tile, WITHIN the band's hunt reach: the "Assign
	# hunters" controls (a "Band:" dropdown naming the actor band, a Hunters −/+ count, the
	# sustain/surplus/deplete/eradicate policy picker, and the local "Hunt Here" button). A
	# Thriving herd shows a neutral ecology readout in the drawer.
	# Push both fixtures as the known-herd roster so the open-ended Attack/Defense bars have a
	# reference to normalize against (Elevation-style) — the mammoth holds the roster max.
	h._set_world_herds([HerdFx.herd_fixture(), HerdFx.deadly_herd_fixture()])
	# A band that works NO herd, so the sheet offers each verb (a worked herd offers `Stop working here`).
	h._hud._band_labor._player_band = _band_without_hunt_rows(BandFx.band_fixture())
	h._show_herd(HerdFx.herd_fixture())
	h._compose_herd(HerdFx.herd_fixture())
	await h._settle()
	await h._save("herd_verbs")
	# THE PAIR. Without a wild herd asserted here, "commits with the herders' verb" is satisfied by a
	# button hard-coded the OTHER way — the same bug with the sides swapped.
	h._assert_hud("a WILD herd is still staffed by HUNTERS and still commits `Hunt Here`",
		Readout.crew_row_label(h._hud._drawercompose._compose_sheet)
				== HudComposeVocab.HUNT_CREW_LABEL.to_upper()
			and Q.compose_commit_button(h._hud._drawercompose._compose_sheet) != null
			and Q.compose_commit_button(h._hud._drawercompose._compose_sheet).text
				== HudComposeVocab.ASSIGN_LOCAL_HUNT_BUTTON)
	# ASSERT the HARMLESS case: the base Red Deer carries no combat components (all default 0), so its
	# component rows all read empty — and crucially NO "Harmless"/"Deadly" verdict word appears (words
	# don't survive the roster). The rows are the raw components, Elevation-style.
	var deer_lines = DetailFormat.herd_summary_lines(HerdFx.herd_fixture(), h._hud._band_labor.world_herds())
	assert(_danger_component_rows_present(deer_lines))
	assert(not _danger_verdict_word_present(deer_lines))
	assert(_danger_row_value(deer_lines, "Fights back").ends_with("0%"))

	# State 3b-danger — a DEADLY-TO-HUNT herd (a mammoth: attack 8, ferocity 0.9, aggression 0). Its
	# component rows read high Attack + high Fights back but EMPTY Aggressive — the "deadly to hunt, no
	# camp threat" story at a glance. Still no verdict word.
	h._show_herd(HerdFx.deadly_herd_fixture())
	await h._settle()
	await h._save("herd_danger")
	var mammoth_lines = DetailFormat.herd_summary_lines(HerdFx.deadly_herd_fixture(), h._hud._band_labor.world_herds())
	assert(_danger_component_rows_present(mammoth_lines))
	assert(not _danger_verdict_word_present(mammoth_lines))
	# Fights back 90%, Aggressive 0% — the split that proves strength ≠ danger.
	assert(_danger_row_value(mammoth_lines, "Fights back").ends_with("90%"))
	assert(_danger_row_value(mammoth_lines, "Aggressive").ends_with("0%"))
	# **THE ANSWER LEADS AND ITS THREE FACTORS INDENT UNDER IT.** `Hunt` is `attack × ferocity` and
	# `Threat` is `attack × aggression`, so exactly three of the four components compose the derived
	# row — Defense is in neither and stays FLAT, above it, with the other facts about what this herd
	# is. Asserting the indent per row rather than the block's order alone: the claim is "Defense does
	# not contribute", and a reordering that indented all four would satisfy any pure ordering test.
	var mammoth_text = "\n".join(mammoth_lines)
	var indent := DetailFormat.DANGER_COMPONENT_INDENT
	h._assert_hud("Danger's three factors are indented under it",
		mammoth_text.contains("%s%s: " % [indent, DetailFormat.DANGER_ATTACK_ROW])
			and mammoth_text.contains("%s%s: " % [indent, DetailFormat.DANGER_FEROCITY_ROW])
			and mammoth_text.contains("%s%s: " % [indent, DetailFormat.DANGER_AGGRESSION_ROW]))
	h._assert_hud("…while Defense stays flat, being in neither product",
		mammoth_text.contains("\n%s: " % DetailFormat.DANGER_DEFENSE_ROW)
			and not mammoth_text.contains("%s%s: " % [indent, DetailFormat.DANGER_DEFENSE_ROW]))
	h._assert_hud("…and the derived row LEADS them rather than trailing four equal-weight inputs",
		mammoth_text.find("%s: " % DetailFormat.DANGER_DERIVED_ROW)
			< mammoth_text.find("%s%s: " % [indent, DetailFormat.DANGER_ATTACK_ROW]))
	# **THE INDENT MUST NOT COLLIDE WITH THE FULL-WIDTH SUB-LINE PREFIX.** `detail_bbcode` routes any
	# line beginning with `MORALE_BREAKDOWN_INDENT` out of the KV table and into a full-width branch,
	# which would leave these bars starting at three different x positions — and a bar that shares no
	# column measures nothing. Both halves asserted: the prefixes cannot collide, AND the row really
	# did render as a table cell, which is the fact the first half exists to protect.
	h._assert_hud("the danger indent cannot be swallowed by the full-width sub-line branch",
		not indent.begins_with(DetailFormat.MORALE_BREAKDOWN_INDENT))
	h._assert_hud("…so an indented factor still renders as a KV table cell, bars in one column",
		DetailFormat.detail_bbcode(mammoth_lines, DetailFormat.Context.new()).contains(
			"[cell][color=#%s]%s%s" % [HudStyle.INK_DIM_HEX, indent, DetailFormat.DANGER_ATTACK_ROW]))

	# State 3b-predator (Predators Phase 1a) — a carnivore (Grey Wolf Pack, prey_sense_radius 4): a
	# predator is a HUNTER, not quarry, so the Size row reads "Big predator" (not "Big game") and the
	# wild-ceiling hint reads "Wild predator — hunt only" (not "Wild game — hunt only").
	h._show_herd(_predator_herd_fixture())
	await h._settle()
	await h._save("herd_predator")
	var wolf_lines = DetailFormat.herd_summary_lines(_predator_herd_fixture(), h._hud._band_labor.world_herds())
	var wolf_text = "\n".join(wolf_lines)
	assert(wolf_text.contains("Big predator"))
	assert(wolf_text.contains("Wild predator — hunt only"))
	assert(not wolf_text.contains("Big game"))
	assert(not wolf_text.contains("Wild game"))
	h._assert_hud("a pack bound for no camp of ours says nothing about it", not wolf_text.contains("Heading for"))
	# …and one that has set off for a camp of ours names it, first on its card.
	var bound := _predator_herd_fixture()
	var camp := BandFx.band_fixture()
	var bands_before: Array = h._hud._band_labor._player_bands
	h._hud._band_labor._player_bands = [camp]
	bound["heading_for_band"] = int(camp["band_id"])
	h._show_herd(bound)
	await h._settle()
	await h._save("herd_predator_heading")
	h._assert_hud("a pack that has set off names the camp on its card",
		h._hud.occupant_detail.text.contains("Heading for %s"
			% HudFormat.band_name(camp)))
	h._hud._band_labor._player_bands = bands_before
	# A HERBIVORE (the deer, prey_sense_radius absent/0) is byte-for-byte unchanged — still "game".
	var deer_size_lines = DetailFormat.herd_summary_lines(HerdFx.herd_fixture(), h._hud._band_labor.world_herds())
	assert("\n".join(deer_size_lines).contains("game"))

	# State 3b — an overhunted herd: the ecology readout warns "⚠ Collapsing" in red.
	h._show_herd(HerdFx.collapsing_herd_fixture())
	await h._settle()
	await h._save("herd_collapsing")

	# State 3b-graze — the ecological carrying-capacity readout (Grazing Phase 2b-iii). A HEALTHY herd:
	# the drawer shows the merged "Herd: 15 / 22 · Thriving" pair (animals standing vs the ceiling the
	# land sets, its ecology phase riding the row) + a separate "Range: 7 tiles" row — with NO
	# overgrazing warning (biomass ≤ K).
	h._show_herd(HerdFx.grazing_healthy_herd_fixture())
	await h._settle()
	await h._save("herd_grazing_healthy")
	# ASSERT THE UNIT, not just that a pair rendered. 1480 biomass ÷ 100 body_mass = 15 animals against
	# 2150 ÷ 100 = 22 — so a row that silently kept counting biomass would read "1480 / 2150" and fail
	# BOTH halves. The phase clause is asserted on the same line because folding the standalone
	# `Ecology` row into this one is the other half of the change; if it split back out, the row would
	# read a bare "15 / 22" and this fails while a plain contains("15 / 22") would not.
	#
	# **`_assert_hud`, NOT a bare `assert`, and deliberately** — the bare form the danger rows above
	# use halts this harness on failure instead of reporting one: a headless run breaks into the
	# debugger and hangs until it is killed, so the failing line is only findable in a stack trace on
	# stderr. Measured while sabotage-checking this very assertion.
	var graze_lines = DetailFormat.herd_summary_lines(
		HerdFx.grazing_healthy_herd_fixture(), h._hud._band_labor.world_herds())
	var graze_text = "\n".join(graze_lines)
	h._assert_hud("the herd's stock row counts ANIMALS against its ceiling, phase riding the row",
		graze_text.contains("Herd: 15 / 22 · Thriving"))
	h._assert_hud("…so neither the biomass number nor its label survives anywhere on the card",
		not graze_text.contains("1480") and not graze_text.contains("Biomass"))
	h._assert_hud("…and no standalone Ecology row does either — the phase is stated once, on the stock",
		not graze_text.contains("Ecology:"))

	# State 3b-overgraze — the same rows, but biomass (2100) > K (1352): the pair reads "Herd: 21 / 14"
	# (current > max) and the WARN-amber "⚠ Overgrazing — range can't sustain this herd" row appears
	# beneath. It shows ONLY when biomass exceeds K — the honest sim-number comparison, not a
	# re-derived ecology model.
	h._show_herd(_overgrazing_herd_fixture())
	await h._settle()
	await h._save("herd_overgrazing")
	# ASSERT THE OVERSHOOT SURVIVES THE UNIT CHANGE. A `current > max` pair is the whole reason this is
	# a pair and not a fill percentage, and dividing both sides by a body could have been written to
	# clamp. 2100 ÷ 100 = 21 against 1352 ÷ 100 = 14 (13.52, rounded) — still the wrong way round.
	var overgraze_text = "\n".join(DetailFormat.herd_summary_lines(
		_overgrazing_herd_fixture(), h._hud._band_labor.world_herds()))
	h._assert_hud("an overgrazed herd still reads current ABOVE max, in animals",
		overgraze_text.contains("Herd: 21 / 14"))
	h._assert_hud("…with the warning that says what the inverted pair costs",
		overgraze_text.contains(DetailFormat.OVERGRAZING_WARNING))

	# State 3b-smallgame — a radius-0 herd (small game grazes only its own tile): "Range: 1 tile"
	# (singular), and the map draws a single-hex highlight rather than a ring.
	h._show_herd(_small_game_herd_fixture())
	await h._settle()
	await h._save("herd_grazing_small_game")

	# State 3c — a domesticated + corralled herd: the drawer shows "Husbandry 🐄 Domesticated"
	# AND "Corral 🐄 Corralled" (SIGNAL tint), the herd end of the intensification ladder — and NO cost
	# row beneath them, a pen billing the food larder for nothing. What it does carry is the `Fed:` row,
	# "100% — 0% pasture · 100% fodder": barren footprint, fodder doing the whole job, nothing owed.
	h._show_herd(HerdFx.domesticated_herd_fixture())
	await h._settle()
	await h._save("herd_domesticated")

	# State 3c-starving — the same pen, UNDERFED (`pen_fed_fraction` 0.47): its pasture grazed 40% and
	# its keeper carried in 7%, so the herd is shrinking every turn and the `Fed:` row says so in red —
	# "⚠ 47% — 40% pasture · 7% fodder · needs 11.3 more/turn". **The Corral row above it is the plain
	# badge**: how fed the herd is was never a fact about how built its fence is, and the two
	# percentages sat on that row unseparated. There is still no cost row — a pen has no bill, only a
	# consequence. Biomass is visibly down.
	h._show_herd(HerdFx.starving_pen_herd_fixture())
	await h._settle()
	await h._save("herd_corral_starving")

	# Keeping readout (`docs/plan_standing_upkeep.md` §2.5) — a managed herd is held out of its band's
	# HUSBANDRY POOL, so the row states this herd's DEMAND and which side of the pool's shortfall it
	# landed on. There is no per-herd keeper crew to count and none to reconstruct from last turn's
	# resolved `herded_fraction`, which is left stale on both fixtures to keep that guard live.
	# COVERED: the pool paid this herd's whole demand → and since issue #545 that renders as NOTHING.
	# The standing `Keepers:` / `Keeping:` pair is retired; a rung being paid for says so by carrying no
	# mark and no `At risk:` row, which is what makes the marked states legible.
	h._show_herd(_fully_herded_herd_fixture())
	await h._settle()
	await h._save("herd_fully_herded")
	var fully_lines = DetailFormat.herd_summary_lines(
		_fully_herded_herd_fixture(), h._hud._band_labor.world_herds())
	# **THE SILENCE IS THE CLAIM, AND IT NEEDS ITS RUNG ROW BESIDE IT** — a producer that had stopped
	# emitting the herd's ladder rows entirely would satisfy every negative here, so the positive is
	# that the Husbandry row IS rendered and is bare.
	h._assert_hud("a covered herd states its rung and nothing else — no mark, no bill, no risk row",
		_lines_any_contain(fully_lines, DetailFormat.HUSBANDRY_BUILT_WORD)
		and not _lines_any_contain(fully_lines, HudSelectionVocab.RUNG_HAZARD_GLYPH)
		and not _lines_any_contain(fully_lines, RETIRED_AT_RISK_ROW_NEEDLE)
		and not _lines_any_contain(fully_lines, "drawn from the band"))
	# …and it registers NO row hover either, which is the other half of "nothing is wrong here": the
	# remedy the `At risk:` row used to carry hangs off the rung row's own `[hint=…]` now, and a card
	# that hung it off every rung would say the ground is slipping wherever it is not.
	h._assert_hud("…and hangs no remedy off its Husbandry row",
		_herd_under_kept_hover(_fully_herded_herd_fixture()) == "")

	# SHORT: the herd wants 6 keepers' worth and the pool paid 4 → the ⚠ on its own Husbandry row, the
	# hover saying what is lost and the head count — NOT the retired "tameness slipping" copy, and NOT the retired per-source `KEEPERS`
	# stepper, which no longer exists to be staffed.
	h._show_herd(_under_herded_herd_fixture())
	await h._settle()
	await h._save("herd_under_herded")
	var under_lines = DetailFormat.herd_summary_lines(
		_under_herded_herd_fixture(), h._hud._band_labor.world_herds())
	# **THE `Keepers:` ROW IS RETIRED and the HAZARD is what carries the news** (issue #545). It
	# stated a standing demand every turn on a herd where nothing was wrong, said the same number the
	# `Keeping:` row beside it said, and neither could be read; what a player needs from a head count
	# is only ever *am I short*, which is the shed sentence and the rung row's own mark.
	h._assert_hud("an under-kept herd prints no sentence about it: the mark and its hover carry the news",
		not _lines_any_contain(under_lines, "drifting off")
		and not _lines_any_contain(under_lines, "Under-herded"))
	# **THE ROW IS THE MARK AND `drifting`** (the mark is stripped in the card's look) — and the remedy on the row's hover
	# is the Husbandry note rather than the Agriculture one. The two
	# webs' pair is asserted together, since one picker answering both is a wrong answer that looks
	# like a right one.
	h._assert_hud("…and the built rung reads `drifting`, with what is lost and the hands wanted on its hover",
		_line_with_key(under_lines, DetailFormat.HUSBANDRY_ROW).ends_with(
			"%s %s" % [HudSelectionVocab.RUNG_HAZARD_GLYPH, HudSelectionVocab.RUNG_UNDER_KEPT_ANIMAL_WORD])
		and not _line_with_key(under_lines, DetailFormat.HUSBANDRY_ROW).contains(
			HudSelectionVocab.RUNG_UNDER_KEPT_PLANT_WORD)
		and _herd_under_kept_hover(_under_herded_herd_fixture())
			== DetailFormat.HERDERS_SHED_HOVER_FORMAT % SourceForecast.keepers_wanted(
				_under_herded_herd_fixture(), HudComposeVocab.BARE_FORECAST_PREFIX))
	h._assert_hud("…and the standing keeper/keeping bill is gone from the drawer entirely",
		not _lines_any_contain(under_lines, "drawn from the band")
		and not _lines_any_contain(under_lines, "the pool covers"))

	# **THE MID-BUILD READING, and it is the one a pooled readout gets wrong.** A herd mid-Tame is
	# billed a non-zero upkeep — its animals are standing there whether or not the rung is finished —
	# and **the band's KEEPING pool is what owes it, at every fullness**
	# (`docs/plan_standing_upkeep.md` §2.4). That was the one thing this state used to say differently:
	# the fullness of the meter decided who paid, so a half-built rung was billed to its build crew and
	# left out of the pool entirely. It is not, and the readout is unchanged by that — what a mid-build
	# herd whose keeping IS covered has to say is still nothing at all.
	#
	# **THE FORK IS THE METER NOW, and that is what this state is really pinning.** It used to be
	# `upkeep_workers_needed == 0`, and this fixture publishes a POSITIVE count — the keepers this
	# meter is worth — so a row still reading the count would print `the pool covers 4 of 4 work` here
	# and restate a bill that is not a decision until it is short.
	h._show_herd(_mid_tame_herd_fixture())
	await h._settle()
	await h._save("herd_keeping_mid_build")
	var mid_tame_lines := DetailFormat.herd_summary_lines(
		_mid_tame_herd_fixture(), h._hud._band_labor.world_herds())
	# **THE MID-BUILD READING IS THE RUNG ROW'S NOW, and it is a PAIR** (issue #545). The retired
	# `Keeping:` sentence said *its own crew pays the rate* on a paid build and *this rung is sliding
	# back* on an unpaid one; a build whose crew banks less than the meter is losing is exactly what
	# the sim answers `-2` for, so the row states `∞` and the `At risk:` row beneath it says what the
	# shortfall costs.
	# Neither is on a herd whose build IS being paid, which is what makes the silence readable.
	h._assert_hud("a herd mid-Tame whose build is paid states no shortfall and no keeper bill",
		not _lines_any_contain(mid_tame_lines, RETIRED_AT_RISK_ROW_NEEDLE)
		and not _lines_any_contain(mid_tame_lines, "the pool covers")
		and not _lines_any_contain(mid_tame_lines, "under-herded"))
	# …and the WARNING half of the same fork, which the row above cannot make: the identical herd with
	# the same demand, its rate going UNPAID. Only the shortfall separates them, so a producer that
	# had stopped reading it renders the same lines in both states and passes whichever is asserted
	# alone.
	var unpaid_tame := _mid_tame_herd_fixture()
	unpaid_tame["upkeep_supplied"] = 0.0
	unpaid_tame["upkeep_shortfall"] = float(MID_TAME_UPKEEP_DEMAND)
	unpaid_tame["upkeep_neglected"] = true
	unpaid_tame["build_turns_remaining"] = SourceForecast.BUILD_TURNS_HOLDS
	var unpaid_lines := DetailFormat.herd_summary_lines(
		unpaid_tame, h._hud._band_labor.world_herds())
	h._assert_hud("…while the same build going UNPAID is marked on its rung row and hangs the remedy",
		_lines_any_contain(unpaid_lines, HudSelectionVocab.RUNG_HAZARD_GLYPH)
		and _herd_under_kept_hover(unpaid_tame).begins_with("Animals")
		and not _lines_any_contain(unpaid_lines, RETIRED_AT_RISK_ROW_NEEDLE)
		and not _lines_any_contain(unpaid_lines, "the pool covers"))

	# A half-tamed herd whose build still has a count of turns says it is shedding all the same.
	var shedding := unpaid_tame.duplicate(true)
	shedding["build_turns_remaining"] = HerdFx.ANIMAL_BUILD_TURNS_REMAINING
	var shedding_row := _line_with_key(DetailFormat.herd_summary_lines(shedding,
		h._hud._band_labor.world_herds()), DetailFormat.HUSBANDRY_ROW)
	h._assert_hud("a half-tamed herd that is shedding reads `drifting` on its row (%s)" % shedding_row,
		shedding_row.contains(HudSelectionVocab.RUNG_UNDER_KEPT_ANIMAL_WORD))

	# State 2d-γ self-feeding pen — a radius-2 pen (19 fenced tiles) on lush land: the fenced footprint
	# grazes the WHOLE feed and no fodder is carried in, so the `Fed:` row reads "100% — all pasture" —
	# no second term and no shortfall. Also carries the "Pen: radius 2 · 19 tiles" footprint row.
	# ⛔ It also showed an "Extend pen" BUTTON here until §4.9 item 12c; the ring is declared from the
	# work row's standing-rung mark now, so this drawer states the pen and offers nothing about its size.
	h._hud._compose.reset_hunt_source()
	h._show_herd(_self_feeding_pen_herd_fixture())
	h._compose_herd(_self_feeding_pen_herd_fixture())
	await h._settle()
	await h._save("herd_pen_self_feeding")

	# State 2d-γ extending pen — the SAME pen mid-extension (42 of 70 work banked toward the ring).
	h._hud._compose.reset_hunt_source()
	h._show_herd(_extending_pen_herd_fixture())
	h._compose_herd(_extending_pen_herd_fixture())
	await h._settle()
	await h._save("herd_pen_extending")
	_assert_pen_controls_left_the_tile_card()

	# State F3 foddered pen — the pen's TWO feed sources, both stated as SHARES of the one demand:
	# "Fed: 100% — 88% pasture · 12% fodder", the 12% being `pen_fed_fraction` less
	# `pen_pasture_fraction`. The state ABOVE it (`herd_pen_self_feeding`, land covering it outright)
	# renders the `all pasture` form, so the two shapes are provably different and the second term
	# provably conditional. **Neither frame quotes a demand**: the gross the shares are shares OF is not
	# on the wire, so it may not be reconstructed by dividing the draw by a ratio.
	h._hud._compose.reset_hunt_source()
	h._show_herd(_foddered_pen_herd_fixture())
	h._compose_herd(_foddered_pen_herd_fixture())
	await h._settle()
	await h._save("herd_pen_foddered")
	# **THE `Fed:` ROW HAS FOUR STATES AND THEY ARE JUDGED IN ONE BLOCK, over four line-sets.** What
	# tells them apart is which optional terms are present — the second share, the `no fodder` stand-in
	# for it, the shortfall clause and its `more` — so each pair of states is the other's control, and
	# checking one in a frame of its own leaves the defect living in the gap between frames. That gap
	# is where this arc has already lost three of them. The needles are the WHOLE value, so a dangling
	# `·`, a doubled `%`, a lost em-dash or a term in the wrong order fails here where no PNG could.
	var all_pasture_lines := DetailFormat.herd_summary_lines(
		_self_feeding_pen_herd_fixture(), h._hud._band_labor.world_herds())
	var mixed_lines := DetailFormat.herd_summary_lines(
		_foddered_pen_herd_fixture(), h._hud._band_labor.world_herds())
	var starving_lines := DetailFormat.herd_summary_lines(
		HerdFx.starving_pen_herd_fixture(), h._hud._band_labor.world_herds())
	var unfoddered_lines := DetailFormat.herd_summary_lines(
		HerdFx.unfoddered_pen_herd_fixture(), h._hud._band_labor.world_herds())
	h._assert_hud("a pen its own land covers reads the fed share and `all pasture`, no second term",
		_lines_any_contain(all_pasture_lines, PEN_FED_ALL_PASTURE_NEEDLE))
	h._assert_hud("…a pen fed from BOTH sources splits the same 100% into pasture and fodder shares",
		_lines_any_contain(mixed_lines, PEN_FED_MIXED_NEEDLE))
	h._assert_hud("…a STARVING pen leads with ⚠, splits what it DID get, and prices the gap in `more`",
		_lines_any_contain(starving_lines, PEN_FED_STARVING_NEEDLE))
	h._assert_hud("…and a pen that drew NOTHING says `no fodder`, and drops the `more` it has no more than",
		_lines_any_contain(unfoddered_lines, PEN_FED_UNFODDERED_NEEDLE))
	# **THE 7% IS `fed − pasture`, AND THIS IS THE ASSERTION THAT SAYS SO.** The gross demand is not on
	# the wire, so the other arithmetic available — `fodder_draw` over a ratio — is forbidden, and the
	# starving fixture is picked so the two ANSWERS differ: 0.47 − 0.40 is 7%, while 1.49 ÷ 21.3 of a
	# synthesized gross is not what any published pair would produce. A division that happened to agree
	# would make this assertion vacuous, which is why the fixture's shares and its draw are set apart.
	h._assert_hud("…and the fodder share is the SUBTRACTION of the two published shares, not a division",
		_lines_any_contain(starving_lines, DetailFormat.PEN_FEED_FODDER_SEGMENT % int(round(
			(HerdFx.PEN_FED_STARVING - HerdFx.PEN_PASTURE_STARVING)
			* HudConst.PROGRESS_PERCENT_SCALE))))
	# **A COVERED PEN SAYS NOTHING ABOUT A NEED**, claimed on the WORD so a `needs 0.0 /turn` fails
	# however the zero rounds, and on the same line-sets as the pens that owe one.
	h._assert_hud("…a fed pen states no NEED at all, where both starving pens state one",
		not _lines_any_contain(all_pasture_lines, PEN_SPLIT_NEED_WORD)
		and not _lines_any_contain(mixed_lines, PEN_SPLIT_NEED_WORD)
		and _lines_any_contain(starving_lines, PEN_SPLIT_NEED_WORD)
		and _lines_any_contain(unfoddered_lines, PEN_SPLIT_NEED_WORD))
	h._assert_hud("…and the remedies ride a starving pen's `Fed` row hover, a fed pen carrying none",
		_fed_row_hover_of(HerdFx.starving_pen_herd_fixture()) == DetailFormat.pen_fed_row_hover(
			HerdFx.starving_pen_herd_fixture())
		and _fed_row_hover_of(HerdFx.unfoddered_pen_herd_fixture()) == DetailFormat.pen_fed_row_hover(
			HerdFx.unfoddered_pen_herd_fixture())
		and _fed_row_hover_of(_self_feeding_pen_herd_fixture()) == ""
		and _fed_row_hover_of(_foddered_pen_herd_fixture()) == "")
	# **THE CORRAL ROW IS THE RUNG AND NOTHING ELSE NOW** — the regression risk of collapsing
	# `corral_built_label` to the badge is that the starving face comes back and welds a fed percentage
	# onto a build meter (`⚠ Starving — 47% fed 100%`). Pinned on the STARVING pens, which are the only
	# fixtures that could reproduce it.
	h._assert_hud("…while a STARVING pen's Corral row states the rung: the badge, its meter, no feed",
		_lines_any_contain(starving_lines, CORRAL_BADGE_NEEDLE)
		and _lines_any_contain(unfoddered_lines, CORRAL_BADGE_NEEDLE)
		and not _lines_any_contain_ci(starving_lines, RETIRED_STARVING_WORD)
		and not _lines_any_contain_ci(unfoddered_lines, RETIRED_STARVING_WORD))
	# **AND THE WORD IS `fodder` ON ALL FOUR** — `hay` is one instance of the category and the rows name
	# the category, as the band's own store row does. A resurrected `larder` term is the older ghost:
	# a pen never draws on the people's food, so no state may price one.
	h._assert_hud("…and no state says `hay` or quotes a larder bill",
		not _lines_any_contain_ci(all_pasture_lines, PEN_RETIRED_HAY_WORD)
		and not _lines_any_contain_ci(mixed_lines, PEN_RETIRED_HAY_WORD)
		and not _lines_any_contain_ci(starving_lines, PEN_RETIRED_HAY_WORD)
		and not _lines_any_contain_ci(unfoddered_lines, PEN_RETIRED_HAY_WORD)
		and not _lines_any_contain(mixed_lines, PEN_SPLIT_RETIRED_LARDER_WORD)
		and not _lines_any_contain(all_pasture_lines, PEN_SPLIT_RETIRED_LARDER_WORD))

	# State 2d-δ wild ceiling — a hunt-only species. NO husbandry track in the drawer (no
	# domestication / corral / pen rows), just the dim "Wild game — hunt only" hint, and the hunt policy
	# picker offers the extractive four with NO Corral rung.
	h._hud._compose.reset_hunt_source()
	h._show_herd(HerdFx.wild_herd_fixture())
	h._compose_herd(HerdFx.wild_herd_fixture())
	await h._settle()
	await h._save("herd_ceiling_wild")

	# State 2d-δ pastoral ceiling — tameable + roams, never pennable. The drawer KEEPS the "Husbandry
	# Domesticating 60%" row but shows "Herdable, not pennable" where the Corral rows would sit; the hunt
	# policy picker again drops the Corral rung.
	h._hud._compose.reset_hunt_source()
	h._show_herd(_pastoral_herd_fixture())
	h._compose_herd(_pastoral_herd_fixture())
	await h._settle()
	await h._save("herd_ceiling_pastoral")

	# ---- Corral: the hunt INVESTMENT rung, gated then ungated -------------------------------------
	# THE PAIR IS ONE A/B: the same FULLY TAMED herd, and the only thing that moves between the two
	# frames is the faction's Penning. That is the whole claim — Corral is gated on PENNING and on
	# nothing else — and it is why Herding is fully known in both.
	#
	# **WHAT MOVES BETWEEN THE HALVES IS NOW THE CONTROL'S EXISTENCE, not its shape.** A gated Corral
	# can only ever be gated on KNOWLEDGE here (the SOURCE half is unreachable — see below), and this
	# sheet renders no control for a knowledge-only gate, so the A/B reads "no control" → "a live box"
	# rather than "a Label" → "a live box". The claim it exists to make is unchanged and, if anything,
	# sharper: the ANIMAL is identical across the two, so Penning alone is what produces the offer.
	#
	# **THE FIXTURE HAD TO CHANGE, not the description** (issue #442). These two frames used to stage a
	# 40%-tamed herd and document a gated Corral wearing its "This herd is 40% tamed" SOURCE reason; on
	# a herd that is not yet tamed the control now offers 🐾 Tame — the next rung — so no Corral gate
	# rendered in either frame and both described a subject they no longer showed. A gated Corral needs
	# Corral to BE the next rung, which needs Tame retired, which needs the herd fully tamed. That is
	# also why the SOURCE half of the gate is no longer reachable in this control at all: the moment it
	# would apply, Tame is what is offered instead, and the remedy is a checkbox rather than a sentence.
	#
	# State 3c-corral-gated — **THE SUPPRESSION RULE'S OWN FRAME, on the animal web**, and the herd is
	# what makes it worth having beside the plant one: the animal is READY and the people are not, so
	# nothing about the source explains the missing control. 🐄 Corral renders NOT AT ALL — the reason
	# it would carry ("Your people know Penning 35% — ♻ hunt a tamed herd to learn it") is the lesson
	# the aside is already stating live, and its remedy names the very hunt this sheet is composing.
	# What DOES render is the ◎ Pastoral DONE label for the rung this herd has climbed, which is what
	# keeps the absence specific rather than the whole control family having vanished.
	h._hud.update_intensification([{"faction": 0, "knowledges": {"cultivation": 1.0, "herding": 1.0, "seed_selection": 0.0, "penning": CORRAL_GATE_PENNING}}])
	h._hud._compose.reset_hunt_source()
	h._show_herd(HerdFx.corral_locked_herd_fixture())
	h._compose_herd(HerdFx.corral_locked_herd_fixture())
	await h._settle()
	await h._save("herd_corral_gated")
	var corral_gated = ForageFx.find_improvement_control(h._hud._drawercompose._compose_sheet,
		SourceForecast.IMPROVEMENT_CORRAL)
	# **THE FAILURE THIS CATCHES IS AN OFFER, not a hidden Label.** Suppressing the reason without
	# suppressing the control leaves an unchecked, live `Pen this herd` box on a
	# faction 35% of the way through Penning — a commitment the sim rejects — so the assertion is
	# ABSENCE, and the DONE label below is what proves the sheet did not simply fail to build.
	h._assert_hud("a Corral blocked ONLY on knowledge renders NO improvement control on this sheet",
		corral_gated == null)
	# The whole reason string, so this is safe to ask of the SHEET AT LARGE where the bare word
	# "Penning" is not (it also appears in the top-bar strip and in a hint's craft clause — exactly how
	# the `two_meter_split` assertion below once passed for the wrong reason). Suppressed must mean it
	# appears NOWHERE, including in the note slot beneath a control.
	h._assert_hud("…and the knowledge reason it would have carried appears nowhere on the sheet",
		not Q.has_label_containing(h._hud._drawercompose._compose_sheet,
			HudFloraVocab.GATE_REASON_PENNING_KNOWLEDGE_FORMAT % [
				HudFormat.progress_percent(CORRAL_GATE_PENNING),
				FoodIcons.for_floor_zone(SourceForecast.FLOOR_ZONE_PEAK)]))
	# …and the removal is a progression rather than a hole, on this web too: the ASIDE is naming the
	# craft this herd's standing rung teaches — penning — in the same frame, live.
	h._assert_hud("…while the aside still names the lesson being earned, so the rung is not silent",
		Readout.teaching_line(h._hud._drawercompose._compose_sheet).contains(
			"penning"))
	# …and the rung it has already climbed reads as the STATE it is, above the one it cannot start.
	h._assert_hud("…beneath the DONE label for the rung this herd has climbed",
		ForageFx.improvement_state(h._hud._drawercompose._compose_sheet,
			HudConst.LABOR_POLICY_TAME) == ForageFx.IMPROVEMENT_STATE_DONE)

	# State 3c-corral-ungated — the SAME herd once Penning is fully known. Nothing about the ANIMAL
	# changed, so if the box does not go live the gate is keyed to something it should not be.
	h._hud.update_intensification([{"faction": 0, "knowledges": {"cultivation": 1.0, "herding": 1.0, "seed_selection": 0.0, "penning": 1.0}}])
	h._hud._compose.reset_hunt_source()
	h._show_herd(HerdFx.corral_locked_herd_fixture())
	h._compose_herd(HerdFx.corral_locked_herd_fixture())
	await h._settle()
	await h._save("herd_corral_ungated")
	var corral_ungated = ForageFx.find_improvement_control(h._hud._drawercompose._compose_sheet,
		SourceForecast.IMPROVEMENT_CORRAL)
	# **BY STATE, NOT BY TYPE** (`docs/plan_standing_upkeep.md` §4.7a ①). Every state of this control
	# is a `Label` now, so the type says nothing; what says the gate cleared is that the state moved
	# from GATED to OFFERED. The gated frame above pins the other half.
	h._assert_hud("Penning alone unlocks Corral — the same herd now OFFERS it",
		corral_ungated != null and String(corral_ungated.get_meta(
			ForageFx.IMPROVEMENT_STATE_META, "")) == ForageFx.IMPROVEMENT_STATE_OFFERED)
	# **AND THE ASIDE STOPS TEACHING IT, in the same breath.** This is the animal half of the A/B the
	# plant web runs on `forage_lesson_known`: nothing about the herd moved between the two frames, so
	# the gated one above naming `penning` and this one naming nothing is the whole claim that the line
	# reads the FACTION and not just the rung. No build is composed here, so no half of the sentence
	# survives — a line, not a blank.
	h._assert_hud("…and the aside stops teaching a craft the faction has finished learning",
		Readout.teaching_line(h._hud._drawercompose._compose_sheet) == "")
	# **RETIRED — the two CHECKBOX-ART probes** (`docs/plan_standing_upkeep.md` §4.7a ①). They measured
	# the offered rung's indicator against the panel (Godot's stock `unchecked` art is a filled
	# near-black square drawn for a LIGHT surface, so it reserved its width and painted nothing) and
	# the ticked chip's hue against `SIGNAL`. There is no box on this control any more — every state
	# is a `Label` — so both would now measure a widget that is not there and fail for the wrong
	# reason. `HudStyle.apply_checkbox` keeps the autopsy for the next `CheckBox` the HUD grows.

	# State 3d-corral — a fully-domesticated, not-yet-penned herd with the pen 40% built: 🐄 Corral is
	# ENABLED and selected, the forecast states the deal ("then +1.50 /turn", the `corral` ceiling row
	# → corral_yield ALONE, stepper capped at the 1 keeper a managed source needs), and the drawer
	# carries the "Corral: Building 40%" row — the herd twin of the tile's "Cultivation N%". The
	# picker's 🐄 Corral button wears the `→ +1.50/turn` PAYOFF (corral_yield), above ◎ Tame's
	# `→ +1.20/turn` and Sustain's `up to +0.90/turn`.
	#
	# **THE ROW USED TO END `− 0.34 feed` AND NO LONGER DOES.** That subtracted the pen's projected
	# food-unit upkeep, and a pen has none: it eats its own fenced pasture and hay. The payoff now
	# stands alone, and this frame is where a dangling `−` or an orphaned `feed` word would show.
	h._hud._compose.reset_hunt_source()
	h._hud._band_labor._player_band = _band_without_hunt_rows(BandFx.band_fixture())
	h._show_herd(HerdFx.corral_ready_herd_fixture())
	h._compose_herd(HerdFx.corral_ready_herd_fixture(), Spine.COMPOSE_COUNT_UNSET, ForageFx.COMPOSE_FLOOR_UNSET, "corral")
	await h._settle()
	await h._save("herd_corral")
	# **THE COMMIT VERB FOLLOWS THE CREW NOUN ON THIS WEB TOO, and it did not.** `_herd_crew_noun` has
	# always resolved Hunters/Herders off the standing rung, and the eyebrow, the stepper and the
	# drawer's open button all followed — but the commit button was HARD-CODED, so an `ASSIGN HERDERS`
	# sheet over a `Herders` stepper committed with `Hunt Here`. Reported from play. Asserted with the
	# stepper beside it, because the claim is that the two agree, not merely that the button changed.
	h._assert_hud("a managed herd's sheet is staffed by HERDERS",
		Readout.crew_row_label(h._hud._drawercompose._compose_sheet)
			== HudComposeVocab.HERD_CREW_LABEL.to_upper())
	h._assert_hud("…and commits with their own verb, not the hunt one",
		Q.compose_commit_button(h._hud._drawercompose._compose_sheet) != null
			and Q.compose_commit_button(h._hud._drawercompose._compose_sheet).text
				== HudComposeVocab.ASSIGN_LOCAL_HERD_BUTTON)
	# **WHAT THE GEAR ADDS PER TURN** (`docs/plan_standing_upkeep.md` §4.8) — the readout that is the
	# ONLY way a player can tell a tool is worth carrying at all: a build's pace is its crew plus this.
	# **The ANIMAL web is where it is judged**, no plant item declaring the stat yet (issue #539), and
	# this herd's keepers carry the shipped handling gear.
	#
	# ⛔ **IT READ `−17 work off this job` AND THE MODEL TURNED OVER UNDER IT.** `buildWorkFromGear` is
	# what the pool'''s kits ADD, not units taken off the pile, so the row states a rate with a `+` and
	# the fixture'''s magnitude was re-minted with the stat (8.5 off a job → 0.5 delivered per worker
	# per turn, so two keepers publish 1.0).
	#
	# Judged as a PAIR with the plant tile beside it, because a line rendered unconditionally would
	# satisfy the positive alone — and the negative is the `> 0` gate's whole contract: a crew that
	# carries nothing that helps must read no line, never `−0 work`.
	var corral_drawer: String = h._hud.occupant_detail.text
	h._assert_hud("a geared animal build states what its keepers ADD to it each turn",
		corral_drawer.contains(HudSelectionVocab.BUILD_GEAR_WORK_ROW_FORMAT
			% DetailFormat.format_work_units(HerdFx.ANIMAL_BUILD_WORK_FROM_GEAR)))
	# **THE TURN COUNT IS THE ROW ITSELF NOW** (issue #545), not an indented line under a meter
	# restating the same job in work units — so the needle is the Corral row's own rendered value, with
	# the meter following the count as context.
	h._assert_hud("…and the Corral row LEADS with the sim's own turn estimate",
		corral_drawer.contains(HudSelectionVocab.RUNG_TURNS_FORMAT % [
			HerdFx.ANIMAL_BUILD_TURNS_REMAINING,
			HudFormat.progress_percent(float(
				HerdFx.corral_ready_herd_fixture().get("corral_progress", 0.0)))]))

	# State 3d-corral-under-herded — the HERDER-DEFICIT cap frame. A composing-Corral herd needs 2
	# keepers every turn to hold its tameness, but the Corral rung's take/prepare max-useful is 1.
	# Auto-max (a policy click arms the compose hunt autofill) fills the crew to the cap, and the claim
	# below is that the cap REACHES the keeper deficit — see the assertion for why it is an inequality.
	#
	# THE STAFFING IS DIALED DOWN FOR THIS STATE ONLY, and it is the TAKE crew that moves: the reference
	# band staffs 4 hunters, which saturates the take and hides the shape this frame is about. The
	# drawer's `Keepers` row is a different allocation entirely and reads 0 here, the reference band
	# keeping nothing. `BandFx.band_fixture()` is restored immediately after the save, since
	# `herd_corral_depleted` and every state downstream document the reference band's 4.
	var under_herded_band := _band_without_hunt_rows(BandFx.band_fixture())
	h._hud._band_labor._player_band = under_herded_band
	h._hud._compose.reset_hunt_source()
	h._show_herd(_under_herded_corral_fixture())
	# The three-line auto-max idiom (`herd_hunt_automax`): open once so the rung is composed, arm the
	# one-shot, then re-open so it is consumed against the COMPOSED Corral. Arming before the first open
	# spends the one-shot on the re-seeded rung instead, and dialing an explicit count would overwrite
	# whatever auto-max produced — the frame must show auto-max REACHING the cap, not advertising it.
	h._compose_herd(_under_herded_corral_fixture(), Spine.COMPOSE_COUNT_UNSET, ForageFx.COMPOSE_FLOOR_UNSET, "corral")
	h._compose_herd(_under_herded_corral_fixture())
	await h._settle()
	await h._save("herd_corral_under_herded")
	# The claim is REACHABILITY, and it is the herder FLOOR that guarantees it: auto-max fills to the
	# cap, and the cap is never below the crew the sim demands. It is no longer EQUAL to that crew,
	# because the cap is now the SELECTED STANCE's take-useful raised to the floor (issue #442) rather
	# than a build verb's 1-worker prep count raised to it — a crew building a pen still hunts, and the
	# stance says how hard. Asserting equality would pin the old overload's arithmetic.
	h._assert_hud("the corral crew the sheet staffs reaches the herder deficit, proving it is reachable",
		Readout.stepper_value(h._hud._drawercompose._compose_sheet) >= UNDER_HERDED_CORRAL_HERDERS_NEEDED)
	# Restore the reference band (4 herders on game_deer_07) for everything downstream.
	h._hud._band_labor._player_band = BandFx.band_fixture()

	# State 3d-corral-depleted — the SAME rung on a herd BELOW the pen's escapement point (K/2). The
	# managed harvest takes only the biomass standing above that point, so the payoff is honestly
	# +0.00 /turn while the pen still costs work to raise and land to feed — a pure loss. The face must
	# SHOW that zero and carry the WARN "⚠ Too depleted to pen" note, never suppress it as missing data.
	h._hud._compose.reset_hunt_source()
	h._show_herd(_depleted_corral_herd_fixture())
	h._compose_herd(_depleted_corral_herd_fixture(), Spine.COMPOSE_COUNT_UNSET, ForageFx.COMPOSE_FLOOR_UNSET, "corral")
	await h._settle()
	await h._save("herd_corral_depleted")
	# **THE WARNING HAS OUTLIVED TWO HOMES FOR THE ZERO IT EXPLAINS** — a deal LINE, then the control's
	# face, now the readout's payoff row — and has stayed on the improvement control's own note slot
	# throughout (the slot the paused-build line uses), because it is a warning about the RUNG. This
	# frame is the only one that produces it, so it is where a silent loss would show. The zero is
	# asserted beside it: a note over a suppressed payoff warns about a number the player cannot see.
	h._assert_hud("…beside a readout row that still states the zero payoff, bare and unsubtracted",
		Readout.improvement_deal_text(h._hud._drawercompose._compose_sheet)
			.contains(SourceForecast.PICKER_FOOD_PRODUCT_FORMAT
				% SourceForecast.format_magnitude(0.0)))
	h._assert_hud("…and the strip's ⚠ carries the `Too depleted to pen` warning the retired control wore",
		(ForageFx.strip_model(h._hud._drawercompose._compose_sheet).get(WorkStrip.M_WARN_LINES, []) as Array)
			.has(HudComposeVocab.IMPROVEMENT_DEAL_DEPLETED_NOTE))
	h._assert_hud("…and the box's own face carries no payoff to state it a second time",
		not ForageFx.improvement_face(h._hud._drawercompose._compose_sheet,
			SourceForecast.IMPROVEMENT_CORRAL).contains(ForageFx.IMPROVEMENT_PAYOFF_NEEDLE))

	# ---- THE INTENSIFICATION LADDER, slice 6b -----------------------------------------------------
	# THE TWO-METER SPLIT (docs/plan_intensification_ladder.md §4.1) — the headline of this slice, and
	# the frame it is judged on. Two meters advance from one action and they are DIFFERENT KINDS of
	# thing; this state puts both on screen at once so the distinction can actually be seen:
	#   • FACTION KNOWLEDGE — the top-bar strip, prefixed "⚒ Your people know:". Herding ✔ known,
	#     Penning still learning at 45%. This is your PEOPLE's craft: faction-wide, permanent, earned
	#     by practice. It appears NOWHERE else — never in the drawer below.
	#   • PER-SOURCE PROGRESS — this herd's own "Husbandry: 🐄 Domesticated" row, down in its drawer.
	#     Local to THIS animal, and it decays if abandoned.
	# The bridge between them is the readout's ASIDE — the teaching line, which names the craft this
	# herd's standing rung is earning, live, on the sheet where the work is composed.
	#
	# **THAT BRIDGE USED TO BE THE GATED 🐄 CORRAL'S REASON LINE, and it is gone from this sheet.** A
	# knowledge-only gate renders no control here at all, so the sheet no longer carries a knowledge
	# PERCENT anywhere — that number lives in the top-bar strip alone, which is the first assertion
	# below. The reason string itself is unchanged and still rendered by every other surface that shows
	# a gate (`RungGates.hunt_gates` is untouched); what is pinned here now is the aside.
	#
	# **THE HERD IS FULLY TAMED, and it has to be** (issue #442). The frame staged a 40%-tamed herd
	# while the bridge line was a rung of the policy picker; the improvement control offers the NEXT
	# rung, so on a part-tamed herd it offers 🐾 Tame and no gate reason renders at all — the frame kept
	# its subject in its comment and lost it on screen. Retiring Tame is what makes Corral the rung on
	# offer, and a Corral gated on Penning is the only shape this bridge has. It also sharpens the
	# contrast the frame exists for: the ANIMAL is ready and the PEOPLE are not, so the two meters are
	# unmistakably about different things.
	h._hud.update_intensification([{"faction": 0, "knowledges": {"cultivation": 1.0, "herding": 1.0, "seed_selection": 0.12, "penning": TWO_METER_PENNING}}])
	h._hud._compose.reset_hunt_source()
	h._show_herd(HerdFx.fully_tamed_herd_fixture())
	h._compose_herd(HerdFx.fully_tamed_herd_fixture())
	await h._settle()
	await h._save("two_meter_split")
	# THE TWO-METER SPLIT'S OWN INVARIANT, asked of the three SPECIFIC controls that carry it. The pair
	# that stood here searched the WHOLE SHEET for the word "Penning" and was matching the Sustain
	# HINT's craft clause, not the gate reason it claimed to test — the shape this sweep exists to
	# remove. Each half below names its own surface, so a regression says which one moved.
	# **THE FACTION HALF IS ASKED OF THE MODEL NOW.** It read the top-bar `⚒ Your people know:` strip,
	# which is retired with the top-right block (issue #450); the craft's surface is the Band/City
	# dock's KNOWLEDGE tab, which this harness does not instantiate. What the split actually claims is
	# that the craft is held FACTION-SCOPED while the animal's own progress is held per-herd, and the
	# cache is where the faction scope now lives — so the pairing below is unweakened, and the leak
	# half (the third assertion) never depended on a strip at all.
	# By EQUALITY against the fixture's own PART-LEARNED value, which is the split itself: the faction
	# is 45% of the way to Penning while THIS animal is fully tamed, so the two meters cannot be
	# confused for one reading. The strip's own test was mere presence (it renders a track at any
	# progress above zero) — the number is the stronger claim and the one the fixture was built for.
	h._assert_hud("the FACTION's craft is held faction-scoped at %d%%, off any one animal" % int(
			TWO_METER_PENNING * HudConst.PROGRESS_PERCENT_SCALE),
		is_equal_approx(h._hud._topbar.faction_knowledge(HudConst.PLAYER_FACTION_ID,
			HudFloraVocab.KNOWLEDGE_TRACK_PENNING), TWO_METER_PENNING))
	h._assert_hud("…and THIS HERD's own progress lives in its own drawer's Husbandry row",
		Q.has_label_containing(h._hud.occupant_detail,
			DetailFormat.rung_badge_markup(DetailFormat.husbandry_built_label())))
	h._assert_hud("…and no knowledge percent leaks into the drawer, where it would read as a stat of the animal",
		not Q.has_label_containing(h._hud.occupant_detail,
			KnowledgeFx.label_for(HudFloraVocab.KNOWLEDGE_TRACK_PENNING)))
	# **THE GATED-CORRAL BRIDGE ASSERTION IS REMOVED, NOT WEAKENED.** It read the gated Corral control's
	# own face — "Your people know Penning 45% — ♻ hunt a tamed herd to learn it" — and the compose
	# sheet renders no control at all for a knowledge-only gate, so its subject no longer occurs here.
	# The suppression itself is pinned on `herd_corral_gated` (absence + the reason nowhere on the
	# sheet); the reason STRING is still `RungGates.hunt_gates`' and still rendered wherever a gate
	# reason is shown outside this sheet.
	#
	# THE BRIDGE, as it now stands — the aside's teaching line, read BY META so neither the hint text
	# nor the top-bar strip can satisfy it. It names the CRAFT and not the percent, which is the honest
	# claim: the sheet is where the lesson is being earned, the strip is where its progress is read.
	h._assert_hud("…and the aside's teaching line is the bridge: the craft this herd's rung teaches",
		Readout.teaching_line(h._hud._drawercompose._compose_sheet).contains(
			"penning"))

	# State 6b-tame — the ◎ Tame affordance itself: a 6th option in the LOCAL hunt picker, beside
	# Sustain/Surplus/Deplete/Eradicate/Corral, ENABLED (Herding is known) and selected on a
	# pen-ceiling herd that is only 40% tamed. Now that the sim exports `pastoralYield`, Tame renders
	# the SAME dip→payoff pair as its three siblings: "Preparing: +<dip> → then +1.20 /turn" (dip from
	# `hunt_policy_ceilings["tame"]`, payoff = pastoral_yield, no feed term — Tame has no running cost).
	# Its picker button wears the `→ +1.20/turn` payoff, above Sustain's `up to +0.90/turn`.
	await h._save("herd_tame")

	# State 6b-tame-stalled — the "why isn't my Tame progressing?" state, **RE-FIXTURED ONTO THE THING
	# THAT ACTUALLY STOPS IT.** It used to stage a non-Thriving herd, because taming was gated on
	# `EcologyPhase::Thriving` and the drawer said so in a WARN line. `docs/plan_harvest_floor.md` §3.2
	# replaced that cliff with a rate — the phase PACES a build now and never stops one — so the herd is
	# still Stressed here (the retired note's own trigger, kept so a regression has something to fire
	# on) and what stalls the build is the FLOOR: dragged to `FLOOR_MAX`, nothing stands above it, the
	# sim's work predicate is false and nothing accrues however fast `learn_multiplier` says the crew
	# would learn. **That floor is the sharpest case on the whole axis**: ×2.00 is the largest
	# multiplier there is, so a sheet that omitted the predicate quoted its FASTEST estimate here.
	h._hud._compose.reset_hunt_source()
	var stalled_herd := _taming_stalled_herd_fixture()
	h._show_herd(stalled_herd)
	h._compose_herd(stalled_herd, Spine.COMPOSE_COUNT_UNSET, SourceForecast.FLOOR_MAX, "tame")
	await h._settle()
	await h._save("herd_tame_stalled")
	var stalled_face := ForageFx.improvement_face(h._hud._drawercompose._compose_sheet,
		SourceForecast.IMPROVEMENT_TAME)
	print("ui_preview: tame stalled  face=%s" % stalled_face)
	# The PRECONDITIONS: the herd really is standing entirely below the composed floor (`_show_herd`
	# floorifies the fixture, so the stock is read back off the DICT the sheet was handed rather than
	# off the authored pair), and the phase the retired note keyed off really is non-Thriving.
	h._assert_hud("nothing stands above a floor at the top of the axis, so the crew is not working the herd",
		SourceForecast.escapement_room(stalled_herd, HudComposeVocab.BARE_FORECAST_PREFIX,
			SourceForecast.FLOOR_MAX) <= SourceForecast.BUILD_NO_ESCAPEMENT_ROOM)
	h._assert_hud("…and the herd is not Thriving, so the retired pause line would have fired",
		String(stalled_herd["ecology_phase"]) != HudFloraVocab.ECOLOGY_PHASE_THRIVING)
	h._assert_hud("a stalled Tame quotes NO turns — not the fastest number on the floor axis",
		not stalled_face.contains(TAME_TURN_ESTIMATE_NEEDLE))
	h._assert_hud("…and states no PAUSE, the phase gating nothing on this web either",
		not Q.has_label_containing(h._hud._drawercompose._compose_sheet, RETIRED_PAUSED_NOTE_NEEDLE))

	# **THE KEEPER CREW IS NOT A TERM IN THE TAKE CAP** (`docs/plan_standing_upkeep.md` §2.2), and this
	# pair is what pins it. The cap used to be FLOORED on a managed herd's `herdersNeeded` (and, for an
	# investment rung on a still-wild herd, on the ownership-independent `herdersNeededIfManaged`),
	# because one crew both hunted the animals and held them. The keeping is a BAND-WIDE POOL now
	# (§2.5) — its own role card, its own hands — so a hunt stepper raised to a keeper count would be
	# staffing the take against a bill the band's Husbandry role owes.
	#
	# **The pair is the claim**: the same herd at the same floor, composed WITH a Tame and WITHOUT one,
	# must cap identically — a verb moves no take-side number any more.
	h._hud.update_intensification([{"faction": 0, "knowledges": {"cultivation": 1.0, "herding": 1.0, "seed_selection": 1.0, "penning": 1.0}}])
	# A band with idle workers comfortably above both caps (Tame 30, Sustain 7), so the stepper is bound by
	# USEFULNESS (the "max N useful here" note), not by the idle-labor ceiling (a different note entirely).
	var tame_cap_band := _band_without_hunt_rows(BandFx.band_fixture())
	tame_cap_band["idle_workers"] = TAME_CAP_WOULD_BE_HERDERS * 2
	tame_cap_band["working_age"] = TAME_CAP_WOULD_BE_HERDERS * 3
	h._hud._band_labor._player_band = tame_cap_band
	h._hud._band_labor._player_bands = [tame_cap_band]
	h._hud._compose.reset_hunt_source()
	h._show_herd(_tame_worker_cap_herd_fixture())
	# Tame is DIALED IN through `_compose_herd`, which survives the source-change re-seed — see its doc.
	# The FLOOR is stated on both halves of the pair, so the only thing differing between them is the
	# verb — an unset floor would let the re-seed pick one and the comparison would be about that.
	h._compose_herd(_tame_worker_cap_herd_fixture(), Spine.COMPOSE_COUNT_UNSET,
		SourceForecast.FLOOR_FOOD_PEAK, "tame")
	await h._settle()
	await h._save("herd_tame_worker_cap")
	var tame_cap := Readout.stepper_value(h._hud._drawercompose._compose_sheet)
	h._assert_hud("a composed Tame staffs a take crew at all (%d)" % tame_cap, tame_cap > 0)
	h._assert_hud("…and it is NOT the would-be herder crew (%d) — that keeping is the band POOL's"
		% TAME_CAP_WOULD_BE_HERDERS, tame_cap != TAME_CAP_WOULD_BE_HERDERS)
	# COMPANION — the SAME herd at the SAME floor with NO verb composed. Its cap must be the identical
	# take-useful count: the take is what the stepper is for, and a build beside it moves nothing.
	h._hud._compose.reset_hunt_source()
	h._show_herd(_tame_worker_cap_herd_fixture())
	h._compose_herd(_tame_worker_cap_herd_fixture(), Spine.COMPOSE_COUNT_UNSET, SourceForecast.FLOOR_FOOD_PEAK)
	await h._settle()
	await h._save("herd_tame_worker_cap_sustain")
	var bare_cap := Readout.stepper_value(h._hud._drawercompose._compose_sheet)
	# The take-useful crew is sized on a RATE (`fauna::hunt_crew_for_take`), which is 3 on this room
	# where the retired whole-animal drop named 7.
	h._assert_hud("an extractive compose staffs its own take-useful crew (3)", bare_cap == 3)
	h._assert_hud("…and the composed Tame staffed the SAME crew, so the verb moves no take-side number",
		tame_cap == bare_cap)

	# State — THE PEN THAT DREW NOTHING, appended last so no frame before it moves. Same 40% pasture as
	# the starving pen above, but its keeper carried in nothing at all (no store), so
	# the `Fed:` row reads "⚠ 40% — 40% pasture · no fodder · needs 12.0 /turn": `no fodder` where the
	# share would sit, and a shortfall clause with no `more` in it, there being no more than nothing.
	# **Its Corral row is the plain "🐄 Corralled 100%" badge**, like every other pen's — the frame that
	# shows a starving pen and a rung row minding its own business in the same picture.
	h._hud._compose.reset_hunt_source()
	h._show_herd(HerdFx.unfoddered_pen_herd_fixture())
	h._compose_herd(HerdFx.unfoddered_pen_herd_fixture())
	await h._settle()
	await h._save("herd_pen_no_fodder")
