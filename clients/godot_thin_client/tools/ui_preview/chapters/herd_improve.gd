extends RefCounted

## The animal web's improvement rungs and its build dip.
##
## One chapter of the `ui_preview` state walk, run in the order `ui_preview.gd`'s `CHAPTERS`
## lists it. **The order is load-bearing** — states render into one long-lived `HudLayer`, so a
## chapter moved is a set of frames changed. See `.claude/rules/client/test-harnesses.md`.

## The checkpoints this chapter owes the walk — assertions made plus frames saved, as a FLOOR.
## See `ui_preview.gd`'s `CHAPTER_EXPECTED_CHECKPOINTS` for what it catches and why it lives here.
const EXPECTED_CHECKPOINTS := 39

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const CrewFx := preload("res://tools/ui_preview/fixtures_crew.gd")
const ForageFx := preload("res://tools/ui_preview/fixtures_forage.gd")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")
const Readout := preload("res://tools/ui_preview/readouts.gd")
const JobReadout := preload("res://tools/ui_preview/job_readouts.gd")
const JobVocab := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
## The test tree's one transcription of the sim's rung derivation: a fixture states its standing
## rung off its own flags through this, and re-stamps after any mutation of them.
const RungFx := preload("res://tools/ui_preview/fixtures_rung.gd")

## The `ui_preview` harness node: the HUD under test, plus `_settle` / `_save` / `_assert_hud`.
var h

## **WHAT THE PEN WOULD CARRY** — the destination capacity the climbing-floor state is staged at, well
## above the taming herd's own live `K` of 2150 so the two figures on the flag cannot be confused for
## one another. A pen is a different piece of land from the range the herd walks, which is exactly why
## the sim quotes it separately.
const PENNED_DESTINATION_CAPACITY := 3000.0

## …and the same herd on ground that would carry NOTHING once fenced. `0` is a real reading — a pen
## struck on rock — and it is the one the `-1` sentinel exists to keep apart from *no band has queued
## this herd*. Asserted, not rendered: it is a sentence in a hover, not a frame.
const BARREN_DESTINATION_CAPACITY := 0.0

# ---- THE BUILDING HERD: the regime where the dip drops the crew BELOW ONE BODY ------------------
# **THE ANIMAL WEB'S HALF OF THE SAME DEFECT**, and it fails DIFFERENTLY from the plant one, which is
# why it needs its own frame. A hunt take is quantised to whole animals AFTER the crew's collection is
# dipped (`hunt_take` → `quantise_animal_take`), and that rule's `max(1, carryable)` means a crew the
# build drops below one body does NOT simply take a fraction less: it still kills one animal. So the dip
# moves the shape of the take, not merely its size, and a fixture whose
# crew stays above one body the whole way through cannot see it.
#
# Every constant is a SHIPPED one. The species is the roster's heaviest TAMEABLE animal — a Steppe
# Runner (`fauna_config` `body_mass` 120, `husbandry_ceiling` "pastoral") — because the regime needs a
# body heavier than a few hands can carry AND a rung the sheet will actually offer: the heavier
# mammoth is `wild`-ceilinged and can never be tamed, so composing a Tame on one would stage a build
# the sim refuses.
const HERD_DIP_BODY_MASS := 120.0

# `fauna_config` `hunt.provisions_per_biomass` and `labor_config`'s
# the porter carrier's lift (a herd's per-worker haul) — the two rates that turn biomass into this
# sheet's numbers.
const HERD_DIP_PROVISIONS_PER_BIOMASS := 0.02

const HERD_DIP_PER_WORKER_BIOMASS := 40.0

# A migratory herd's own scale (`fauna_config` mammoth/steppe-runner `biomass` 4000–12000). The stock
# sits a WHISKER above half its capacity, which is what puts the food-peak ceiling (0.4 food/turn) far
# below the take and leaves the ⚠ free to fire — while the herd's regrowth there (~112 biomass/turn)
# sits BETWEEN the dipped crew's carry (80) and the undipped one's (160), so the same crew draws this
# herd down while hunting it and does not while gentling it. That is the whole A/B.
const HERD_DIP_CAPACITY := 9000.0

const HERD_DIP_STOCK := 4520.0

# Below the food peak, so the take is judged against a ceiling it can exceed — the only way the
# overdraw flag can testify about anything on this frame.
const HERD_DIP_FLOOR := 0.30

# Four hunters carry 3.2 food undipped — one whole 2.4-food body, with change — and 1.6 under the
# build, which is two thirds of a body: the forced-partial branch, and a third of the kill left behind.
const HERD_DIP_CREW := 4

# The crew this herd WOULD owe once managed (`herders_needed_if_managed`); its ownership-gated twin is
# 0, because a herd mid-Tame is not owned yet. Under the composed crew, so the investment rung's cap
# floor is not what the frame ends up measuring.
const HERD_DIP_WOULD_BE_HERDERS := 3

const HERD_DIP_IDLE_WORKERS := 12

## The done-label's RETIRED upkeep clause. It read `· N.NN fodder/turn upkeep` on a Corral and nothing
## on a Tame, and that asymmetry was the claim the pair below made. **The asymmetry is gone and the
## needle now pins its ABSENCE ON BOTH WEBS**: it quoted `pen_upkeep`, the pen's food-unit feed bill,
## and a pen has no such bill — it eats its fenced footprint's grass and the hay carried in, never the
## people's larder. So both faces are the bare rung, and the pair is what would catch the clause
## growing back on one of them.
const UPKEEP_NEEDLE := "upkeep"

## THE BUILDING HERD — a Steppe Runner mid-TAME, at the shipped rates (see the `HERD_DIP_*` block).
## It is the ONLY fixture on either web where the build dip changes the SHAPE of the take rather than
## its size: four hunters carry one whole body, the same four gentling the herd carry two thirds of
## one, and `quantise_animal_take`'s `max(1, carryable)` turns that shortfall into a kill they cannot
## haul home.
##
## It states its terms in the MODERN wire vocabulary (stock, capacity, the per-biomass vector) rather
## than as a legacy per-stance table, so `ForageFx.floorify_ceilings` leaves every number exactly as authored —
## which is what lets the assertions recompose the sim's own take from them.
func _building_herd_fixture() -> Dictionary:
	return RungFx.stamp_herd({
		"id": "game_runner_09", "label": "Steppe Runners (game_runner_09)",
		"species": "Steppe Runners", "size_class": "migratory",
		"huntable": true, "ecology_phase": "thriving",
		# Pastoral ceiling + a part-filled meter: Tame is the rung on offer and it is RUNNING, which is
		# the only shape that can dip a crew at all.
		"husbandry_ceiling": "pastoral",
		"domestication": 0.4,
		"x": 66, "y": 10,
		"biomass": HERD_DIP_STOCK,
		"carrying_capacity": HERD_DIP_CAPACITY,
		"graze_range_radius": 2,
		"provisions_per_biomass": HERD_DIP_PROVISIONS_PER_BIOMASS,
		"per_worker_biomass": HERD_DIP_PER_WORKER_BIOMASS,
		"per_worker_yield": HERD_DIP_PER_WORKER_BIOMASS * HERD_DIP_PROVISIONS_PER_BIOMASS,
		# One body, in food and in biomass — two statements of the same animal, so the whole-animal
		# quantum the sheet divides by cannot disagree with the curve beside it.
		"food_per_animal": HERD_DIP_BODY_MASS * HERD_DIP_PROVISIONS_PER_BIOMASS,
		"body_mass": HERD_DIP_BODY_MASS,
		# The pastoral rung's payoff (its own MSY: the pastoral r over this K, through the hunt rate),
		# so the improvement control states a real deal rather than a zero.
		"pastoral_yield": 3.6,
		"herders_needed": 0,
		"herders_needed_if_managed": HERD_DIP_WOULD_BE_HERDERS,
		"tile_info": HerdFx.plain_herd_tile_info(),
	})

## The band gentling it: standing ON the herd (distance 0 ≤ reach → the LOCAL branch, the only one
## that carries an improvement), `output_multiplier` 1.0 so the rendered numbers ARE the model's, and
## idle hands well clear of the composed crew so the frame measures the dip and not the labor ceiling.
## It hunts the herd already, so the rung's `Cancel` is a real build in flight.
## **STAMPED WITH A `band_id`** (`BandFx.with_band_id`) — a band holding `NO_BAND_ID` asks NOTHING on
## the query channel, so a sheet composed over one renders the crew-take PENDING line in place of its
## whole readout, on a HUD that is behaving correctly. It was the raid forecasts' rule and it is the
## resident take's now, which is what brought this locally-authored band under it.
func _building_herd_band_fixture(improvement: String = SourceForecast.IMPROVEMENT_TAME) -> Dictionary:
	return BandFx.with_band_id({
		"name": "Ravensgate", "id": "Ravensgate", "entity": 846, "faction": 0, "size": 90,
		"current_x": 66, "current_y": 10, "pos": [66, 10],
		"working_age": 30, "idle_workers": HERD_DIP_IDLE_WORKERS,
		"work_range": 2, "max_expedition_party_size": 8,
		"hunt_per_worker_provisions": 0.8,
		"output_multiplier": 1.0,
		"activity": "hunt", "labor_assignments": [{
			"kind": "hunt", "workers": HERD_DIP_CREW, "fauna_id": "game_runner_09",
			"floor": HERD_DIP_FLOOR, "improvement": improvement, "target_x": 66, "target_y": 10,
		}],
	})

const TAME_STANDING_BUILDERS := 3

func _tame_standing_band_fixture() -> Dictionary:
	var band := BandFx.band_fixture()
	BandFx.CrewFx.staffed = TAME_STANDING_BUILDERS
	band["labor_assignments"] = [{
		"kind": "hunt", "workers": HerdFx.TAMED_HERD_CREW, "fauna_id": HerdFx.taming_herd_fixture()["id"],
		"floor": 0.5, "improvement": "tame", "target_x": 70, "target_y": 17,
		"actual_yield": 0.45, "sustainable_yield": 0.45,
		"workers_needed": HerdFx.TAMED_HERD_CREW, "overdraws": false,
	}]
	return band

func run(harness) -> void:
	h = harness

	# State 442-tame-running — THE ANIMAL WEB's running improvement, the exact twin of
	# `improvement_running_plant`. Same control, same three states, same forecast: the two ladders are
	# one grammar (spec §4), and rendering them together is what proves it.
	h._hud._band_labor._player_band = _tame_standing_band_fixture()
	h._hud._band_labor._player_bands = [_tame_standing_band_fixture()]
	h._hud._compose.reset_hunt_source()
	h._show_herd(HerdFx.taming_herd_fixture())
	var job: BigView = h._job_herd(HerdFx.taming_herd_fixture())
	await h._settle()
	await h._save("improvement_running_animal")
	var taming := HerdFx.taming_herd_fixture()
	# **A RUNNING BUILD IS A STATE, as Cultivate is** (`docs/plan_standing_upkeep.md` §2.4): the rung's
	# row offers its `Cancel` and nothing else.
	var tame_press := JobReadout.improve_button(job, SourceForecast.IMPROVEMENT_TAME)
	h._assert_hud("a running Tame renders the RUNNING state, as Cultivate does",
		tame_press != null and tame_press.text == JobVocab.STOP_BUILDING)
	var tame_row := JobReadout.improve_row(job, _rung_name(SourceForecast.IMPROVEMENT_TAME, taming))
	h._assert_hud("…with no payoff on its row, exactly as the plant web has none",
		tame_row != "" and not tame_row.contains(ForageFx.IMPROVEMENT_PAYOFF_NEEDLE))
	var once_lines := _once_lines(job)
	h._assert_hud("…and the terms in the notes, under this rung's ONCE TAMED key",
		once_lines.size() == 1 and once_lines[0].to_lower().begins_with(String(
			HudComposeVocab.IMPROVEMENT_PAYOFF_ROW_LABELS[SourceForecast.IMPROVEMENT_TAME]).to_lower()))
	h._assert_hud("…as the ONLY payoff line on this web too", once_lines.size() == 1)
	var take_words := JobReadout.take_words(job)
	h._assert_hud("…repeating no magnitude the take already states",
		once_lines.size() == 1 and take_words != ""
			and not _repeats_a_number(once_lines[0], take_words))
	# KNOWN LESSON + A BUILD IN FLIGHT, on the animal web: Herding is complete for this faction, and the
	# BUILDING half that used to survive it retired with the floor's term on the build rate
	# (`docs/plan_standing_upkeep.md` §2.2). The aside goes silent. Both halves, for the reason the
	# plant twin states.
	h._assert_hud("a known lesson is not taught again on the herd's job either",
		not JobReadout.has_text(job, Readout.TEACHING_LESSON_NEEDLE))
	h._assert_hud("…and no BUILD half survives it here either, as on the plant sheet",
		not JobReadout.has_text(job, Readout.TEACHING_BUILD_NEEDLE))
	h._assert_hud("a running Tame keeps the one crew stepper and mounts none on the ladder",
		JobReadout.max_stepper(job) != null
			and JobReadout.steppers(job.section(JobVocab.S_IMPROVE)) == 0)
	# **THE GEAR HALF OF THE ESTIMATE IS THE KIT'S, so its claims live with the kit** — the frames and
	# the saturation assertions are `chapters/compose_rungs.gd`'s `_kit_swap_turn_estimate_states`,
	# which is where a roster carrying the handling kit is staged. Nothing here states a gear term:
	# this chapter's band is on the stalking kit, which arms nobody for a build.
	h._assert_hud("a composed Tame's take states the plain per-turn unit — there is no dip left to key",
		take_words.ends_with(JobVocab.A_TURN))
	h._assert_hud("…over figures that draw no arrow either",
		not take_words.contains(SourceForecast.YIELD_AFTER_GLYPH))
	# **THE HERD FORM, which is the one a shared branch gets wrong.** `unqueue` names a SOURCE, and its
	# two shapes are told apart exactly as the sim's parser tells them apart — two integer tokens are a
	# TILE, one token is a HERD id — so a formatter that reused the tile rule would send coordinates
	# here. The split outlived both of the walk-away forms this probe has had.
	await _assert_job_walk_away(job, "unqueue %d %s" % [HudConst.PLAYER_FACTION_ID,
		String(HerdFx.taming_herd_fixture()["id"])])

	# State 442-tame-done — the animal DONE state, and **THE ONE ASYMMETRY THAT SURVIVES** (spec §4):
	# a fully tamed herd's ◎ Pastoral label carries NO upkeep, because a pastoral herd still grazes.
	# Its Corral twin below does, because a penned one cannot. The next rung's box (🐄 Corral) sits
	# beneath the label, which is what the done state is for.
	var tamed_herd := HerdFx.fully_tamed_herd_fixture()
	h._hud._compose.reset_hunt_source()
	h._show_herd(tamed_herd)
	job = h._job_herd(tamed_herd)
	await h._settle()
	await h._save("improvement_done_animal")
	var pastoral_row := JobReadout.improve_row(job,
		_rung_name(SourceForecast.IMPROVEMENT_TAME, tamed_herd))
	job = h._job_herd(tamed_herd)
	h._assert_hud("a finished Tame is no longer a stop: the ladder starts above what stands",
		pastoral_row == ""
			and JobReadout.improve_button(job, SourceForecast.IMPROVEMENT_TAME) == null)
	var said := _said_outside_the_ladder(job)
	h._assert_hud("…and the job says NO upkeep clause for it (%s)" % said,
		said != "" and not said.contains(UPKEEP_NEEDLE))
	var corral_press := JobReadout.improve_button(job, SourceForecast.IMPROVEMENT_CORRAL)
	h._assert_hud("…with the next rung, Corral, OFFERED beneath it",
		corral_press != null and corral_press.text == JobVocab.IMPROVE_GO)

	# State 442-corral-done — the OTHER half of the pair, and **the two frames now MATCH.** The penned
	# 🐄 label used to end `· N.NN fodder/turn upkeep` while the pastoral ◎ one did not, and that
	# asymmetry was the claim; it quoted `pen_upkeep`, the pen's food-unit feed bill, and there is no
	# such bill — a pen eats its own fenced pasture and the hay its keeper carries in. So neither web's
	# done face carries a running cost, and what a built rung really costs to HOLD is work, stated on
	# the work row's `⌃` tooltip for both alike. The pair is kept, inverted, because it is what catches
	# the clause growing back.
	h._hud._band_labor._player_band = BandFx.band_fixture()
	h._hud._band_labor._player_bands = [BandFx.band_fixture()]
	h._hud._compose.reset_hunt_source()
	h._show_herd(HerdFx.domesticated_herd_fixture())
	job = h._job_herd(HerdFx.domesticated_herd_fixture())
	await h._settle()
	await h._save("improvement_done_penned")
	var penned_row := JobReadout.improve_row(job,
		_rung_name(SourceForecast.IMPROVEMENT_CORRAL, HerdFx.domesticated_herd_fixture()))
	h._assert_hud("a finished Corral is no longer a stop",
		penned_row == ""
			and JobReadout.improve_button(job, SourceForecast.IMPROVEMENT_CORRAL) == null)
	var penned_said := _said_outside_the_ladder(job)
	h._assert_hud("…and the job says NO upkeep clause for it either (%s)" % penned_said,
		penned_said != "" and not penned_said.contains(UPKEEP_NEEDLE))

	# ---- THE BUILDING HERD: THE TAKE THE BUILD DOES **NOT** MOVE ---------------------------------
	# **THE DIP IS RETIRED, AND THIS PAIR IS THE CLAIM THAT REPLACED IT**
	# (`docs/plan_standing_upkeep.md` §2.2). A gentling crew used to be paid
	# `workers x per_worker x build_dip` — one crew doing two jobs, with a fraction standing in for the
	# conflict. A source carries three independent allocations now, so the hunters beside a Tame carry
	# exactly what hunters carry and the build costs the hands standing on it.
	#
	# The two frames are still judged as a PAIR, for the inverse of the old reason: "nothing moved" is
	# only a claim if the same fixture at the same crew is rendered both ways, and every number below
	# is recomposed from the herd's own wire terms rather than written down.
	var dip_herd := ForageFx.floorify(_building_herd_fixture())
	# The wire's mark of a declared build, without which no rung offers its `Cancel`.
	var queued_key := HudComposeVocab.BARE_FORECAST_PREFIX + SourceForecast.FORECAST_IS_QUEUED_KEY
	dip_herd[queued_key] = true
	var prior_dip_band = h._hud._band_labor.player_band()
	var prior_dip_bands = h._hud._band_labor._player_bands
	h._hud._band_labor._player_band = _building_herd_band_fixture()
	h._hud._band_labor._player_bands = [h._hud._band_labor.player_band()]
	var dip_fpa := float(dip_herd["food_per_animal"])
	var dip_ceiling := SourceForecast.escapement_room(dip_herd,
		HudComposeVocab.BARE_FORECAST_PREFIX, HERD_DIP_FLOOR) \
		* float(dip_herd["provisions_per_biomass"])
	var bare_collection := float(HERD_DIP_CREW) * float(dip_herd["per_worker_yield"])
	# A camp kill is bound by the herd's room alone: NEXT turn's ceiling (regrowth lands before the
	# harvest), whatever the crew carries.
	var dip_next_ceiling := float(SourceForecast.herd_axis_rates(dip_herd,
		HERD_DIP_FLOOR)["next_ceiling"])
	var bare_take := HerdFx.hunt_take_oracle(bare_collection, dip_next_ceiling, dip_fpa)
	# THE NEEDLE IS THE ACCOUNT MAGNITUDE THE ROW STATES, spelled through `format_magnitude` exactly as
	# `HudWidgets._yield_reading` spells the number it is aimed at.
	var bare_face := SourceForecast.format_magnitude(float(bare_take["delivered"]))
	h._hud._compose.reset_hunt_source()
	h._show_herd(dip_herd)
	job = h._job_herd(dip_herd)
	# A worked herd states its row's rates; holding the floor dial is what puts the FORECAST up.
	_hold_floor(job, HERD_DIP_FLOOR)
	await h._settle()
	await h._save("herd_build_crew")
	# (1) A BUILD REALLY IS IN FLIGHT — the rung offering its `Cancel`, not a stale verb, which is a
	# different bug wearing the same numbers.
	var dip_press := JobReadout.improve_button(job, SourceForecast.IMPROVEMENT_TAME)
	h._assert_hud("the job is visibly BUILDING — a running Tame, not a stale verb",
		dip_press != null and dip_press.text == JobVocab.STOP_BUILDING)
	# The figure is everyone on the site; the split beside it names the take crew.
	var dip_split := HudWorkVocab.site_crew_words(HERD_DIP_CREW, CrewFx.staffed,
		String(h._hud._jobs.facts()["crew_label"]))
	h._assert_hud("…staffed by the composed TAKE crew (%d), which is the crew the take is priced for"
		% HERD_DIP_CREW, JobReadout.section_text(job, JobVocab.S_CREW).contains(dip_split)
			and JobReadout.hands(job) == HudWorkVocab.site_crew(HERD_DIP_CREW, CrewFx.staffed))
	# (2) **THE TAKE IS THE UNDIPPED ONE.** Four hunters land the whole body they would land with no
	# build running at all — that is what "the build has its own crew" MEANS at the readout.
	var dip_take := JobReadout.take_words(job)
	h._assert_hud("the take is the plain one (%s food/turn) — the build takes nothing off it" % bare_face,
		dip_take.contains(bare_face))
	# (3) **ONE CREW ROW, AND NONE ON THE LADDER** (§3.1): a per-source build control re-added under
	# any label would mount a stepper there.
	h._assert_hud("…and the ladder carries no crew row of its own beneath the verb",
		JobReadout.max_stepper(job) != null
			and JobReadout.steppers(job.section(JobVocab.S_IMPROVE)) == 0)
	# (4) **AND THE CREW ROW CLAIMS NO CARRY PENALTY.** The retired note read
	# "— building this rung, each carries 50% as much"; a job that still said so would be describing
	# arithmetic the sim no longer does.
	var crew_words := JobReadout.crew_text(job)
	h._assert_hud("the crew section states no carry penalty",
		crew_words != "" and not crew_words.contains("%"))

	# State herd_build_crew_none — THE SAME HERD AT THE SAME CREW WITH NO BUILD IN FLIGHT. Under the
	# dip this frame was the control that proved the take had moved; it is now the control that proves
	# it did NOT, which is the same pair asked the opposite question.
	h._hud._jobs.close()
	dip_herd[queued_key] = false
	h._hud._band_labor._player_band = _building_herd_band_fixture(SourceForecast.IMPROVEMENT_NONE)
	h._hud._band_labor._player_bands = [h._hud._band_labor.player_band()]
	h._show_herd(dip_herd)
	job = h._job_herd(dip_herd)
	_hold_floor(job, HERD_DIP_FLOOR)
	await h._settle()
	await h._save("herd_build_crew_none")
	h._assert_hud("…and the ladder offers no `Stop building` with no build running",
		JobReadout.improve_button(job, SourceForecast.IMPROVEMENT_TAME) == null
			or JobReadout.improve_button(job, SourceForecast.IMPROVEMENT_TAME).text != JobVocab.STOP_BUILDING)
	var bare_take_words := JobReadout.take_words(job)
	h._assert_hud("the same crew lands the same %s food/turn with no build running" % bare_face,
		bare_take_words.contains(bare_face))
	# **THE TWO JOBS AGREE ON THE TAKE, WHICH A `contains` PAIR ALONE CANNOT SAY.** Compared as
	# rendered text rather than as two recompositions of one oracle: an implementation that dipped one
	# side would satisfy both `contains` claims above if the dip happened to round to the same face.
	h._assert_hud("…and the two readouts state the SAME take, which is the whole of the claim",
		bare_take_words == dip_take)
	# (5) **THE OVERDRAW GATE IS GONE — the ⚠ is `LaborAssignment.overdraws` and nothing else.** This
	# used to assert that the client's own drawdown walk answered alike with a build and without one;
	# there is no client-side walk left to answer, so the claim is retired rather than restated. What
	# replaced it is `chapters/hunt.gd`'s three-surface agreement block.
	h._hud._band_labor._player_band = prior_dip_band
	h._hud._band_labor._player_bands = prior_dip_bands
	h._hud._compose.reset_hunt_source()   # the states after this one open on their own herd

	# State herd_floor_destination — **THE CLIMBING FLOOR, WITH SOMEWHERE TO CLIMB TO.** The flag has
	# marked a moving threshold with a bare `↑` since the build dip landed; the wire now states the
	# capacity the source will have at the rung the entry was sent to, so the flag can say what the
	# climb ends at instead of only that it is under way (`buildDestinationCapacity`).
	var penned_herd := HerdFx.taming_herd_fixture()
	penned_herd[SourceForecast.FORECAST_BUILD_DESTINATION_KEY] = RungFx.KEY_PEN
	penned_herd[SourceForecast.FORECAST_BUILD_DESTINATION_CAPACITY_KEY] = \
		PENNED_DESTINATION_CAPACITY
	h._hud._band_labor._player_band = _tame_standing_band_fixture()
	h._hud._band_labor._player_bands = [_tame_standing_band_fixture()]
	h._show_herd(penned_herd)
	h._job_herd(penned_herd)
	await h._settle()
	await h._save("herd_floor_destination")
	# **AND THE DRAWER'S OWN COMPANION TO IT.** `What taming is buying` states this herd's LIVE ceiling
	# at the top of the hover; the destination capacity is that same reading at the rung the build is
	# heading for, so it belongs in the clause that already says the ceiling is climbing rather than on
	# a line of its own. The wording carries the sim's one honesty constraint — the figure is struck on
	# TODAY'S land, the rung moving while the ground does not — so it says *as it stands today* and
	# quotes no date.
	var penned_hover := DetailFormat.husbandry_payoff_hover(penned_herd,
		HudComposeVocab.BARE_FORECAST_PREFIX)
	h._assert_hud("the payoff hover names the ceiling the taming is heading for, and the rung",
		penned_hover.contains("Penned would carry ≈30 Red Deer"))
	h._assert_hud("…and states the ground it was struck on rather than promising a future",
		penned_hover.contains("on this ground as it stands today"))
	# **AND THE BREEDING LINE IS A RATE, ROUNDED AS ONE, WEARING ONE `≈`.** It filled a format that
	# carries its own `≈` with `SourceForecast.stock_face`, which carries a second — so every herd this
	# hover has ever appeared on rendered `≈≈`. The doubled glyph is asserted separately from the
	# figure because the two are independent failures of one line.
	h._assert_hud("the payoff hover wears ONE ≈ per figure, never the doubled `≈≈` (got '%s')"
		% penned_hover, not penned_hover.contains("≈≈"))
	# …and the FIGURE. `stock_face` floors its count at one body, which is right for a standing herd
	# and a lie about a per-turn curve: this range's peak regrowth is a QUARTER of a Red Deer a turn
	# and the line read `≈1`. The claim is that the fraction survives — `rate_face` carrying a decimal
	# point is the precondition, since the whole-animal rounding it replaced could not produce one.
	var payoff_prefix := HudComposeVocab.BARE_FORECAST_PREFIX
	var payoff_samples := SourceForecast.regrowth_samples(penned_herd, payoff_prefix)
	var payoff_peak := SourceForecast.regrowth_at(payoff_samples,
		SourceForecast.growth_peak_fraction(payoff_samples))
	var payoff_body := float(penned_herd.get(
		payoff_prefix + SourceForecast.FORECAST_BODY_MASS_KEY, 0.0))
	var breeding_line := DetailFormat.HUSBANDRY_PAYOFF_BREEDING_FORMAT % [
		DetailFormat.animal_rate_face(payoff_peak / payoff_body),
		SourceForecast.herd_display_name(penned_herd)]
	h._assert_hud("…and states the breeding RATE unrounded to whole animals (`%s`)" % breeding_line,
		payoff_body > 0.0 and breeding_line.contains(".")
			and penned_hover.contains(breeding_line))
	# **THE PRECONDITION, THEN THE ABSENCE.** An unqueued herd's row really does carry the `< 0`
	# sentinel — asserted first, or the silence below would pass just as well on a row that carried a
	# real destination the hover simply declined to state.
	var unqueued_herd := ForageFx.floorify(HerdFx.taming_herd_fixture())
	h._assert_hud("the precondition — an unqueued herd's row carries the no-destination sentinel",
		SourceForecast.build_destination_capacity(unqueued_herd,
			HudComposeVocab.BARE_FORECAST_PREFIX) == SourceForecast.NO_BUILD_DESTINATION_CAPACITY)
	var unqueued_hover := DetailFormat.husbandry_payoff_hover(unqueued_herd,
		HudComposeVocab.BARE_FORECAST_PREFIX)
	h._assert_hud("…so the hover keeps the bare climbing line and quotes no ceiling at all (got '%s')"
		% unqueued_hover, unqueued_hover.contains(DetailFormat.HUSBANDRY_PAYOFF_CLIMBING))
	# **AND IT IS THE SENTINEL DOING IT, not the missing rung beside it** — this row names where it is
	# heading and prices that destination at `< 0`, so the capacity's own sentinel is the only thing
	# left to hold the ceiling back. Without this line the pair above passes on a hover that never
	# looked at the capacity at all.
	var unpriced_herd := ForageFx.floorify(HerdFx.taming_herd_fixture())
	unpriced_herd[SourceForecast.FORECAST_BUILD_DESTINATION_KEY] = RungFx.KEY_PEN
	var unpriced_hover := DetailFormat.husbandry_payoff_hover(unpriced_herd,
		HudComposeVocab.BARE_FORECAST_PREFIX)
	h._assert_hud("a NAMED destination the wire prices at the sentinel quotes no ceiling either (got '%s')"
		% unpriced_hover, unpriced_hover.contains(DetailFormat.HUSBANDRY_PAYOFF_CLIMBING))
	# **A DESTINATION THAT WOULD CARRY NOTHING IS STILL A DESTINATION** — the distinction the sentinel
	# is out of range for. A hover that swallowed this as *nothing queued* would hide the one pen the
	# player most needs talking out of.
	var barren_herd := ForageFx.floorify(HerdFx.taming_herd_fixture())
	barren_herd[SourceForecast.FORECAST_BUILD_DESTINATION_KEY] = RungFx.KEY_PEN
	barren_herd[SourceForecast.FORECAST_BUILD_DESTINATION_CAPACITY_KEY] = BARREN_DESTINATION_CAPACITY
	var barren_hover := DetailFormat.husbandry_payoff_hover(barren_herd,
		HudComposeVocab.BARE_FORECAST_PREFIX)
	h._assert_hud("a pen that would carry nothing states its zero, a reading and not an absence (got '%s')"
		% barren_hover, barren_hover.contains("Penned would carry 0 on this ground"))
	h._hud._compose.reset_hunt_source()
	h._hud._jobs.close()

func _hold_floor(job: BigView, floor: float) -> void:
	job.action_requested.emit(JobModel.action(JobVocab.OP_FLOOR, {"value": floor, "committed": false}), job)

func _rung_name(verb: String, herd: Dictionary) -> String:
	return JobModel.rung_name(verb, herd, HudComposeVocab.BARE_FORECAST_PREFIX)

## The job's `Once <rung>: <payoff>` lines.
func _once_lines(job: BigView) -> Array[String]:
	var out: Array[String] = []
	for line: String in JobReadout.lines(job):
		for label: String in HudComposeVocab.IMPROVEMENT_PAYOFF_ROW_LABELS.values():
			if line.to_lower().begins_with(label.to_lower() + ":"):
				out.append(line)
	return out

## Whether any decimal figure of `terms` is printed in `take` too.
func _repeats_a_number(terms: String, take: String) -> bool:
	var taken := Readout.magnitudes_in(take.replace("+", " ").replace(",", " "))
	for magnitude: String in Readout.magnitudes_in(terms.replace(",", " ")):
		if taken.has(magnitude):
			return true
	return false

## **THE HERD JOB'S WALK-AWAY.** A crew press sends no improvement order at all; the rung's `Cancel`
## is what withdraws, and transmits `want_line`.
func _assert_job_walk_away(job: BigView, want_line: String) -> void:
	var declared: Array[Dictionary] = []
	var withdrawn: Array[Dictionary] = []
	var assigned: Array[Dictionary] = []
	var declare_sink := func(p: Dictionary) -> void: declared.append(p)
	var withdraw_sink := func(p: Dictionary) -> void: withdrawn.append(p)
	var assign_sink := func(p: Dictionary) -> void: assigned.append(p)
	h._hud.improvement_requested.connect(declare_sink)
	h._hud.unqueue_requested.connect(withdraw_sink)
	h._hud.assign_labor_requested.connect(assign_sink)
	var max_step := JobReadout.max_stepper(job)
	if max_step != null:
		(max_step.raise_button if not max_step.raise_button.disabled else max_step.lower_button).pressed.emit()
	await h._settle()
	h._assert_hud("a crew press on the herd's job sends its assignment and no improvement order",
		not assigned.is_empty() and declared.is_empty() and withdrawn.is_empty())
	var cancel := JobReadout.improve_button(job, SourceForecast.IMPROVEMENT_TAME)
	if cancel != null:
		cancel.pressed.emit()
	await h._settle()
	h._hud.improvement_requested.disconnect(declare_sink)
	h._hud.unqueue_requested.disconnect(withdraw_sink)
	h._hud.assign_labor_requested.disconnect(assign_sink)
	var line := "" if withdrawn.is_empty() \
		else String(MAIN_SCRIPT.format_unqueue(withdrawn[0]).get("line", ""))
	h._assert_hud("`Stop building` on the running rung transmits `%s` (got `%s`)" % [want_line, line],
		declared.is_empty() and line == want_line)
	# The assignment's OPTIMISTIC pending entry would tint every later frame's rows.
	h._hud._band_labor._pending_labor.clear()


## Every line and hover of the job but the ladder, whose next rung states its own upkeep.
func _said_outside_the_ladder(job: BigView) -> String:
	var ladder := job.section(JobVocab.S_IMPROVE)
	var seen := PackedStringArray(JobReadout.lines(job) + JobReadout.tooltips(job))
	if ladder != null:
		for own: String in JobReadout.lines(ladder) + JobReadout.tooltips(ladder):
			var at := seen.find(own)
			if at >= 0:
				seen.remove_at(at)
	return " | ".join(seen)
