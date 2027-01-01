extends RefCounted

## Fog of war: what a remembered or unexplored hex may state.
##
## One chapter of the `ui_preview` state walk, run in the order `ui_preview.gd`'s `CHAPTERS`
## lists it. **The order is load-bearing** — states render into one long-lived `HudLayer`, so a
## chapter moved is a set of frames changed. See `.claude/rules/client/test-harnesses.md`.

## The checkpoints this chapter owes the walk — assertions made plus frames saved, as a FLOOR.
## See `ui_preview.gd`'s `CHAPTER_EXPECTED_CHECKPOINTS` for what it catches and why it lives here.
const EXPECTED_CHECKPOINTS := 21

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const TileFx := preload("res://tools/ui_preview/fixtures_tile.gd")
const Readout := preload("res://tools/ui_preview/readouts.gd")
const ForecastFx := preload("res://tools/ui_preview/fixtures_forecast.gd")
const Job := preload("res://tools/ui_preview/job_readouts.gd")
const JobVocab := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")

## The caravan reply the far patch authors (`ForecastFx.WORK_PARTY_FORECAST_PATCH_KEY`) — the plant
## web's twin of `hunt.gd`'s far herd, and every figure one the game can produce. A 21-tile run from an
## apron of 2 walks 19 each way at the shipped one tile a turn; the crew is ONE harvester, so the road
## holds at most one; the first load lands after the walk out, a pack's fill and the walk home
## (19 + ~4 + 19); and what arrives home is below the take at the source.
const FAR_PATCH_WALK_TILES := 19
const FAR_PATCH_WALK_TURNS := 19
const FAR_PATCH_ON_ROAD := 0.7
## Part of the far patch's take rots at the source, waiting to be carried (#706) — the partial register
## of the PER TURN box's rot bullet; `FAR_PATCH_RATE_HOME` is already net of it.
const FAR_PATCH_SPOILED_RATE := 0.05
## What else the far patch's packs carry home per turn (#706) — its hay and its fibre, at the reply's
## HOME rates. The box must read these, never the take at the source.
const FAR_PATCH_FODDER_RATE_HOME := 0.4
const FAR_PATCH_FIBRE_RATE_HOME := 0.1
const FAR_PATCH_FIBRE_ID := "fibre"
const FAR_PATCH_RATE_HOME := 0.12
const FAR_PATCH_FIRST_LOAD := 42

## The `ui_preview` harness node: the HUD under test, plus `_settle` / `_save` / `_assert_hud`.
var h

# The three fog-of-war states MapView tags onto tile_info (mirrors Hud.VISIBILITY_*).
const VIS_UNEXPLORED := "unexplored"

## The retired range refusal's own words (the retired `HudComposeVocab.WORK_RANGE_REFUSAL_FORMAT`, which
## no sheet renders any more) — the needle for a sentence that must not come back on a patch.
const RETIRED_RANGE_REFUSAL_NEEDLE := "beyond this band's work range"

## YOUR OWN scouting expedition standing on an UNEXPLORED hex — the case the fog rule must NOT break.
## The tile carries the party AND a herd; the herd is redacted (nobody can see it), but the party stays.
func _own_expedition_unexplored_tile() -> Dictionary:
	var tile := TileFx.sight_tile_fixture(VIS_UNEXPLORED)
	tile["units"] = [BandFx.expedition_fixture()]
	tile["unit_count"] = 1
	return tile

## A FOREIGN band (faction 1) on a hex in the given sight state. On an unseen hex it must vanish from
## the roster (it is not ours); on a visible hex it lists normally with a neutral dot.
func _foreign_band_tile(visibility_state: String) -> Dictionary:
	var tile := BaseFx.food_tile_fixture()
	tile["visibility_state"] = visibility_state
	tile["units"] = [{
		"id": "Rival Band",
		"entity": 6001,
		"faction": 1,
		"size": 63,
		"pos": [66, 10],
		"activity": "forage",
	}]
	tile["unit_count"] = 1
	return tile

## The ink of the party line reading `text`, transparent where there is none.
func _party_ink(view: BigView, text: String) -> Color:
	var section := view.section(JobVocab.S_PARTY)
	for node in [] if section == null else section.find_children("*", "Label", true, false):
		if (node as Label).text == text:
			return (node as Label).get_theme_color("font_color")
	return Color.TRANSPARENT

func run(harness) -> void:
	h = harness

	# States 2-fog-a/b/c — the three SIGHT states. The player must always be able to tell "there is
	# nothing here" apart from "I can't see what's here", so the Tile card leads with a `Sight:` row and
	# an unseen hex REPLACES its Occupants roster with a statement instead of rendering an empty one.
	#   2-fog-a  Active      — `Sight: In sight` (cyan), full live card (the `food_tile` state,
	#                          `chapters/land_readouts.gd`).
	#   2-fog-b  Discovered  — a remembered hex that DOES carry a herd: the herd must NOT be listed and
	#                          the Occupants card must read "out of sight · …bands and herds move".
	#                          (MapView fog-gates herds out of tile_info at source; the HUD re-reads the
	#                          same visibility_state flag, so it's honest even fed a leaky dict — which
	#                          is exactly what this fixture is.)
	#   2-fog-c  Unexplored  — never seen: `Sight: Unexplored` + "Nobody has been here."
	h._show_tile(TileFx.sight_tile_fixture(TileFx.VIS_ACTIVE))
	await h._settle()
	await h._save("tile_sight_active")

	h._hud.clear_selection()
	h._show_tile(TileFx.sight_tile_fixture(TileFx.VIS_DISCOVERED))
	await h._settle()
	await h._save("tile_sight_remembered")

	h._hud.clear_selection()
	h._show_tile(TileFx.sight_tile_fixture(VIS_UNEXPLORED))
	await h._settle()
	await h._save("tile_sight_unexplored")
	h._hud.clear_selection()

	# States 2-fog-d/e/f — the UNIT half of the fog rule:
	#     hidden == tile not visible AND unit is not ours.
	#   2-fog-d  YOUR OWN expedition on an UNEXPLORED hex → STILL listed and selectable. This is the
	#            regression guard for the load-bearing exception: the sim excludes expeditions from fog
	#            reveal (discovery is comm-range gated), so your own party ROUTINELY stands on an
	#            Unexplored tile — a plain visibility gate would delete it from the map/roster exactly
	#            while you're using it. The roster also warns that you still can't see anything ELSE there.
	#   2-fog-e  A FOREIGN band on a fogged (Remembered) hex → NOT listed; Occupants reads out-of-sight.
	#   2-fog-f  The same foreign band on a VISIBLE hex → listed normally (neutral dot, no allocation).
	h._show_tile(_own_expedition_unexplored_tile())
	await h._settle()
	await h._save("tile_sight_own_expedition")
	# The big view of the party says nothing else there can be seen.
	await Readout.open_about(h)
	var said := String(Readout.about_drawn(h)["text"])
	h._assert_hud("a party on ground out of sight: the big view says only your own can be seen (%s)"
		% said.replace("\n", " | "), said.contains(HudConst.OCCUPANTS_UNSEEN_OTHERS_HINT))
	Readout.assert_well_formed(h, "party out of sight")
	await h._save("about_party_unseen")
	await Readout.close_about(h)

	# tile_panel_unexplored_own_band — THE SAME HEX with the LAND row lit instead of the auto-picked
	# party, which is where the two FoW rules collide. UNEXPLORED ground yields NO terrain rows at all,
	# so `_render_land_drawer` hides `%TileDetail` and the forage/herd/allocation blocks with it — and
	# the unknown-contents note suppresses itself whenever the roster is non-empty, which on THIS hex
	# it is, because the sim excludes expeditions from fog reveal and your own party stands here. Every
	# child of the drawer hidden at once is a blank capped area under the divider where the land's
	# whole content belongs, and a PNG cannot tell that apart from a drawer that rendered fine — so the
	# claim is asserted on the CONTROL, driven through the real land-row handler.
	h._hud._selectioncard._on_land_row_selected()
	await h._settle()
	# THE PRECONDITIONS, without which the two assertions below pass on a hex that never reached the
	# state: no terrain rows to fall back on, AND a roster that would suppress the note on its own.
	h._assert_hud("precondition: unexplored ground gives the LAND drawer no terrain rows to show",
		not h._hud.tile_detail.visible)
	h._assert_hud("precondition: your own party still lists here, so the note's roster skip is armed",
		not h._hud._selection.roster_units().is_empty())
	h._assert_hud("the LAND drawer on an UNEXPLORED hex holding your own party is not blank",
		h._hud.occupant_detail.visible and h._hud.occupant_detail.text.strip_edges() != "")
	# A needle no other copy on this card can satisfy: the roster's own out-of-sight hint and the
	# remembered note are DIFFERENT sentences, so matching this one cannot be borrowing either.
	h._assert_hud("…stating the UNEXPLORED unknown-contents sentence, and not the remembered one",
		h._hud.occupant_detail.text.contains(HudConst.OCCUPANTS_UNKNOWN_UNEXPLORED)
			and not h._hud.occupant_detail.text.contains(HudConst.OCCUPANTS_UNKNOWN_REMEMBERED))
	await h._save("tile_panel_unexplored_own_band")

	h._hud.clear_selection()
	h._show_tile(_foreign_band_tile(TileFx.VIS_DISCOVERED))
	await h._settle()
	await h._save("tile_sight_foreign_hidden")

	h._hud.clear_selection()
	h._show_tile(_foreign_band_tile(TileFx.VIS_ACTIVE))
	await h._settle()
	await h._save("tile_sight_foreign_visible")
	h._hud.clear_selection()

	# State 2b — the same food tile, single FAR band (~21 tiles away, past its apron of 2).
	# ⛔ **THIS WAS THE OUT-OF-RANGE REFUSAL, AND THE WORK PARTY IS WHAT RETIRED IT**
	# (`docs/plan_civilization_steps.md` §One work party): a far forage crew no longer lapses, it posts
	# a party and walks the take home, so the sheet commits as an ordinary gather and adds the party
	# section. The DEPOSIT sheets went the same way (`workings.gd`'s `workings_far_party`).
	h._hud._band_labor._player_band = BandFx.forage_range_bands()[1]
	h._hud._band_labor._player_bands = []
	h._hud._compose.reset_forage_source()
	h._hud._compose.set_forage_band(-1)
	var far_patch := BaseFx.food_tile_fixture()
	far_patch[ForecastFx.WORK_PARTY_FORECAST_PATCH_KEY] = {
		"posts_a_party": true, "rate_home": FAR_PATCH_RATE_HOME,
		"walk_tiles": FAR_PATCH_WALK_TILES, "walk_turns": FAR_PATCH_WALK_TURNS,
		"hunters_on_the_road": FAR_PATCH_ON_ROAD, "first_load_turn": FAR_PATCH_FIRST_LOAD,
		"spoiled_rate_home": FAR_PATCH_SPOILED_RATE,
		"fodder_rate_home": FAR_PATCH_FODDER_RATE_HOME,
		"materials_rate_home": [{"material_id": FAR_PATCH_FIBRE_ID,
			"amount": FAR_PATCH_FIBRE_RATE_HOME}],
	}
	h._show_tile(far_patch)
	h._job_patch(far_patch)
	await h._settle()
	await h._save("food_forage_far_party")
	var view: BigView = h._hud._jobs.view
	var start := Job.button(view, JobVocab.START)
	h._assert_hud("a patch past the apron is no longer REFUSED — `Start` is live",
		start != null and not start.disabled
			and not Job.has_text(view, RETIRED_RANGE_REFUSAL_NEEDLE))
	var want_patch := HudComposeVocab.WORK_PARTY_AWAY_FORMAT \
		% (HudComposeVocab.WORK_PARTY_TILES_FORMAT % FAR_PATCH_WALK_TILES) \
		+ HudComposeVocab.WORK_PARTY_FIRST_LOAD_CLAUSE_FORMAT \
		% (HudComposeVocab.WORK_PARTY_TURNS_FORMAT % FAR_PATCH_FIRST_LOAD)
	var got_patch := Job.party_lines(view)
	h._assert_hud("…and it states the party's distance and first load in one line — want %s, got %s"
			% [want_patch, str(got_patch)],
		not got_patch.is_empty() and got_patch[0] == want_patch)
	# **WHAT ROTS, UNDER THE NUMBER IT IS ALREADY NET OF** (#706) — the partial register.
	var want_patch_rot := "%s food a turn rots before it is carried home" \
		% SourceForecast.format_magnitude(FAR_PATCH_SPOILED_RATE)
	h._assert_hud("…and a warning line saying what rots before it is carried — want %s, got %s"
			% [want_patch_rot, str(got_patch)],
		got_patch.size() == 2 and got_patch[1] == want_patch_rot
			and _party_ink(view, want_patch_rot) == LookStyle.DANGER)
	# **ITS HAY AND FIBRE ARE THE HOME-ARRIVING RATES** (#706) — the packs carry them with the food.
	var patch_fodder := Job.take_amount(view, JobModel.account_word(SourceForecast.YIELD_ACCOUNT_FODDER))
	var patch_fibre := Job.take_amount(view, JobModel.account_word(FAR_PATCH_FIBRE_ID))
	h._assert_hud("…and its fodder and fibre read the reply's HOME rates (want %s / %s, got %s / %s)"
			% [SourceForecast.format_magnitude(FAR_PATCH_FODDER_RATE_HOME),
				SourceForecast.format_magnitude(FAR_PATCH_FIBRE_RATE_HOME), patch_fodder, patch_fibre],
		patch_fodder == SourceForecast.format_magnitude(FAR_PATCH_FODDER_RATE_HOME)
			and patch_fibre == SourceForecast.format_magnitude(FAR_PATCH_FIBRE_RATE_HOME))
	# **AND ITS FOOD HEADLINE IS THE FIGURE THE COMMITTED ROW PRINTS**, the plant web's half of the
	# one-number rule.
	var patch_food := Job.take_amount(view, JobModel.account_word(SourceForecast.YIELD_ACCOUNT_FOOD))
	h._assert_hud("…with the take's food reading the rate home (want %s, got %s)"
			% [SourceForecast.format_magnitude(FAR_PATCH_RATE_HOME), patch_food],
		patch_food == SourceForecast.format_magnitude(FAR_PATCH_RATE_HOME))
	h._assert_hud("…under the caravan's neutral `%s` title (got \"%s\")"
			% [JobVocab.ONCE_RUNNING, Job.take_title(view)],
		Job.take_title(view) == JobVocab.ONCE_RUNNING)
	# State 2c — TWO bands at DIFFERENT distances from ONE food tile, NEAR band selected (821, 1 tile
	# away ≤ range 2): an ordinary gather with no party section. The band-picker selection — not the
	# tile — drives it.
	h._hud._band_labor._player_bands = BandFx.forage_range_bands()
	h._hud._band_labor._player_band = h._hud._band_labor._player_bands[0]
	h._hud._compose.reset_forage_source()
	h._hud._compose.set_forage_band(-1)
	h._show_tile(BaseFx.food_tile_fixture())
	h._job_patch(BaseFx.food_tile_fixture())
	await h._settle()
	await h._save("food_forage_band_near")
	var near_patch_caption := Job.take_title(h._hud._jobs.view)
	h._assert_hud("inside the apron the forage take still reads `%s` (got \"%s\")"
			% [JobVocab.NEXT_ONE, near_patch_caption],
		near_patch_caption == JobVocab.NEXT_ONE)

	# State 2d — same two bands, FAR band selected via the picker (822, ~21 tiles away): the SAME tile
	# is measured past THAT band's apron, so the sheet asks the caravan forecast — the band picker
	# drives the measure. This tile authors no reply (the sim's `posts_a_party: false`), so the frame is
	# the ordinary gather with a live commit.
	h._hud._compose.set_forage_band(int(BandFx.forage_range_bands()[1]["entity"]))
	h._job_patch(BaseFx.food_tile_fixture())
	await h._settle()
	await h._save("food_forage_band_far")
	# Reset so later states resolve their usual band.
	h._close_job()
	h._hud._band_labor._player_bands = []
	h._hud._compose.reset_forage_source()
	h._hud._compose.set_forage_band(-1)

	# `band_alerts` (`chapters/band_expedition.gd`) overwrote _player_band with alert-fixture bands;
	# re-seed the reference band so the herd assign controls resolve a proper band.
	h._hud._band_labor._player_band = BandFx.band_fixture()
	h._hud._band_labor._player_bands = []
	h._hud._compose.reset_hunt_source()
	h._hud._compose.set_hunt_band(-1)
